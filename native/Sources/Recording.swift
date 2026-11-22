import Foundation
import Darwin

/// Diagnostic capture on the consumer thread, never the Core Audio callback.
/// Samples are written before the noise gate and pitch analysis as mono float WAV.
final class DiagnosticRecording {
    let wavPath: String
    let pathIdentity: String
    let eventsPath: String
    let rate: Double
    let startedHost = probe_host_seconds()
    private let audio: FileHandle
    private let events: FileHandle
    private var eventBuffer = Data()
    private(set) var frames: UInt64 = 0
    private var firstSample: Double?
    private var lastSample: Double?
    private var discontinuities = 0
    private var finalized: [String: Any]?

    init(path: String, rate: Double, metadata: [String: Any]) throws {
        guard path.hasPrefix("/"), path.lowercased().hasSuffix(".wav"),
              rate.isFinite, (8000 ... 192000).contains(rate) else {
            throw LabError.message("录音路径或实际采样率无效。")
        }
        // The client compares acknowledgement paths byte-for-byte. Foundation
        // may rewrite Unicode or /private/tmp spelling. Resolve identities
        // separately and retain this exact request for I/O and status fields.
        self.wavPath = path
        self.pathIdentity = Self.canonicalPath(path)
        self.eventsPath = String(path.dropLast(4)) + ".events.jsonl"
        self.rate = rate
        let audioFD = open(self.wavPath, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard audioFD >= 0 else { throw LabError.message("无法创建录音文件，或同名文件已存在。") }
        audio = FileHandle(fileDescriptor: audioFD, closeOnDealloc: true)
        let eventsFD = open(self.eventsPath, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard eventsFD >= 0 else {
            try? audio.close(); try? FileManager.default.removeItem(atPath: self.wavPath)
            throw LabError.message("无法创建录音诊断文件，或同名文件已存在。")
        }
        events = FileHandle(fileDescriptor: eventsFD, closeOnDealloc: true)
        do {
            try audio.write(contentsOf: Self.header(rate: rate, frames: 0))
            try appendEvent(["type": "recording_start", "host_seconds": startedHost,
                "sample_rate": rate, "channels": 1, "sample_format": "float32_le",
                "audio_processing": "raw_before_gate_and_dsp", "metadata": metadata])
        } catch {
            try? audio.close(); try? events.close()
            try? FileManager.default.removeItem(atPath: self.wavPath)
            try? FileManager.default.removeItem(atPath: self.eventsPath)
            throw error
        }
    }

    var status: [String: Any] {
        ["type": "recording", "active": finalized == nil, "finalized": finalized != nil,
         "wav_path": wavPath, "events_path": eventsPath, "sample_rate": rate,
         "channels": 1, "frames": frames, "duration_seconds": Double(frames) / rate,
         "started_host_seconds": startedHost, "discontinuities": discontinuities]
    }

    static func canonicalPath(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        if let resolved = realpath(url.path, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        // The take does not exist at record_start; its session directory does.
        if let parent = realpath(url.deletingLastPathComponent().path, nil) {
            defer { free(parent) }
            return (String(cString: parent) as NSString).appendingPathComponent(url.lastPathComponent)
        }
        return url.path
    }

    func append(samples: UnsafePointer<Float>, times: UnsafePointer<Double>,
                availableTimes: UnsafePointer<Double>?, count: Int) throws {
        guard finalized == nil, count > 0 else { return }
        // RIFF32 is ample for a short calibration; finalize before its size overflows.
        guard frames + UInt64(count) <= UInt64((UInt32.max - 48) / 4) else {
            throw LabError.message("诊断录音超过 WAV 文件大小限制。")
        }
        let start = times[0], end = times[count - 1]
        var gap = 0.0
        if let previous = lastSample, start.isFinite {
            gap = start - previous - 1 / rate
            if abs(gap) > 0.001 { discontinuities += 1 }
        }
        if firstSample == nil && start.isFinite { firstSample = start }
        if end.isFinite { lastSample = end }
        // The synchronous write borrows the consumer's buffer for this call.
        // macOS is little endian, so the float WAV needs no conversion.
        let bytes = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: samples),
                         count: count * MemoryLayout<Float>.size, deallocator: .none)
        try audio.write(contentsOf: bytes)
        let offset = frames
        frames += UInt64(count)
        try appendEvent(["type": "audio_block", "frame_offset": offset, "frame_count": count,
            "sample_host_start": finite(start), "sample_host_end": finite(end),
            "available_host_start": finite(availableTimes?[0] ?? start),
            "available_host_end": finite(availableTimes?[count - 1] ?? end),
            "gap_seconds": gap.isFinite ? gap : 0])
    }

    func appendEvent(_ value: [String: Any]) throws {
        guard finalized == nil else { return }
        // The sidecar preserves event order. Object keys need no collation on the live consumer.
        let bytes = try JSONSerialization.data(withJSONObject: value)
        eventBuffer.append(bytes); eventBuffer.append(10)
        // Bound buffering and batch the small pitch/onset records into fewer writes.
        if eventBuffer.count >= 32768 { try flushEvents() }
    }

    func finish(reason: String, diagnostics: [String: Any] = [:]) -> [String: Any] {
        if let result = finalized { return result }
        var result = status
        result["active"] = false; result["finalized"] = true
        result["reason"] = reason; result["ended_host_seconds"] = probe_host_seconds()
        result["first_sample_host_seconds"] = firstSample
        result["last_sample_host_seconds"] = lastSample
        result["diagnostics"] = diagnostics
        do {
            try audio.seek(toOffset: 0)
            try audio.write(contentsOf: Self.header(rate: rate, frames: frames))
            try audio.synchronize()
            result["ok"] = diagnostics["recording_error"] == nil
            if let error = diagnostics["recording_error"] { result["error"] = error }
            try appendEvent(result.merging(["type": "recording_end"]) { _, latest in latest })
            try flushEvents()
            try events.synchronize()
        } catch {
            result["ok"] = false; result["error"] = String(describing: error)
        }
        try? audio.close(); try? events.close()
        finalized = result
        return result
    }

    private func flushEvents() throws {
        guard !eventBuffer.isEmpty else { return }
        try events.write(contentsOf: eventBuffer)
        eventBuffer.removeAll(keepingCapacity: true)
    }

    private func finite(_ number: Double) -> Any { number.isFinite ? number : NSNull() }

    private static func header(rate: Double, frames: UInt64) -> Data {
        var data = Data()
        func word(_ value: UInt16) { var number = value.littleEndian; withUnsafeBytes(of: &number) { data.append(contentsOf: $0) } }
        func number(_ value: UInt32) { var number = value.littleEndian; withUnsafeBytes(of: &number) { data.append(contentsOf: $0) } }
        data.append(contentsOf: "RIFF".utf8); number(48 + UInt32(frames * 4))
        data.append(contentsOf: "WAVEfmt ".utf8); number(16)
        word(3); word(1); number(UInt32(rate.rounded())); number(UInt32(rate.rounded()) * 4)
        word(4); word(32)
        data.append(contentsOf: "fact".utf8); number(4); number(UInt32(frames))
        data.append(contentsOf: "data".utf8); number(UInt32(frames * 4))
        return data
    }
}
