import Foundation
import Darwin

/// The analysis consumer queues immutable capture data to a bounded disk writer.
/// Samples are written before the noise gate and pitch analysis as mono float WAV.
final class DiagnosticRecording {
    let wavPath: String
    let pathIdentity: String
    let rate: Double
    let startedHost = probe_host_seconds()
    private let audio: FileHandle
    private let eventsPath: String?
    private let events: FileHandle?
    private let disk = DispatchQueue(label: "GuguGroove.RecordingDisk", qos: .utility)
    private let jobLock = NSLock()
    private static let jobLimit = 2048
    private var pendingJobs = 0
    private var writeFailure: String?
    // The fields below, except submittedFrames and finalized, are owned by disk.
    private var eventBuffer = Data()
    private var submittedFrames: UInt64 = 0
    private var frames: UInt64 = 0
    private var firstSample: Double?
    private var lastSample: Double?
    private var discontinuities = 0
    private var finalized: [String: Any]?

    init(path: String, rate: Double, metadata: [String: Any], audioOnly: Bool = false) throws {
        guard path.hasPrefix("/"), path.lowercased().hasSuffix(".wav"),
              rate.isFinite, (8000 ... 192000).contains(rate) else {
            throw LabError.message("录音路径或实际采样率无效。")
        }
        // The client compares acknowledgement paths byte-for-byte. Foundation
        // may rewrite Unicode or /private/tmp spelling. Resolve identities
        // separately and retain this exact request for I/O and status fields.
        self.wavPath = path
        self.pathIdentity = Self.canonicalPath(path)
        self.eventsPath = audioOnly ? nil : String(path.dropLast(4)) + ".events.jsonl"
        self.rate = rate
        let audioFD = open(self.wavPath, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard audioFD >= 0 else { throw LabError.message("无法创建录音文件，或同名文件已存在。") }
        audio = FileHandle(fileDescriptor: audioFD, closeOnDealloc: true)
        if let eventsPath {
            let eventsFD = open(eventsPath, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            guard eventsFD >= 0 else {
                try? audio.close(); try? FileManager.default.removeItem(atPath: self.wavPath)
                throw LabError.message("无法创建录音诊断文件，或同名文件已存在。")
            }
            events = FileHandle(fileDescriptor: eventsFD, closeOnDealloc: true)
        } else {
            events = nil
        }
        do {
            try audio.write(contentsOf: Self.header(rate: rate, frames: 0))
            if capturesDiagnostics {
                try writeEvent(["type": "recording_start", "host_seconds": startedHost,
                    "sample_rate": rate, "channels": 1, "sample_format": "float32_le",
                    "audio_processing": "raw_before_gate_and_dsp", "metadata": metadata])
            }
        } catch {
            try? audio.close(); try? events?.close()
            try? FileManager.default.removeItem(atPath: self.wavPath)
            if let eventsPath { try? FileManager.default.removeItem(atPath: eventsPath) }
            throw error
        }
    }

    var capturesDiagnostics: Bool { events != nil }

    var status: [String: Any] {
        var result: [String: Any] = ["type": "recording", "active": finalized == nil, "finalized": finalized != nil,
                                     "wav_path": wavPath, "sample_rate": rate,
                                     "channels": 1, "frames": submittedFrames, "duration_seconds": Double(submittedFrames) / rate,
                                     "started_host_seconds": startedHost, "discontinuities": 0]
        if let eventsPath {
            result["events_path"] = eventsPath
        } else {
            result["audio_only"] = true
        }
        return result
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
        // RIFF32 is bounded. Reserve the exact offset before handing the
        // immutable copy into the writer; the capture buffers are reusable.
        guard submittedFrames + UInt64(count) <= UInt64((UInt32.max - 48) / 4) else {
            throw LabError.message("诊断录音超过 WAV 文件大小限制。")
        }
        let start = times[0], end = times[count - 1]
        let availableStart = availableTimes?[0] ?? start
        let availableEnd = availableTimes?[count - 1] ?? end
        let bytes = Data(bytes: samples, count: count * MemoryLayout<Float>.size)
        try enqueue { [self] in
            try audio.write(contentsOf: bytes)
            let offset = frames
            frames += UInt64(count)
            let gap = lastSample.map { start - $0 - 1 / rate } ?? 0
            if gap.isFinite && abs(gap) > 0.001 { discontinuities += 1 }
            if firstSample == nil && start.isFinite { firstSample = start }
            if end.isFinite { lastSample = end }
            guard capturesDiagnostics else { return }
            try writeEvent(["type": "audio_block", "frame_offset": offset, "frame_count": count,
                "sample_host_start": finite(start), "sample_host_end": finite(end),
                "available_host_start": finite(availableStart), "available_host_end": finite(availableEnd),
                "gap_seconds": gap.isFinite ? gap : 0])
        }
        submittedFrames += UInt64(count)
    }

    func appendEvent(_ value: [String: Any]) throws {
        guard capturesDiagnostics, finalized == nil else { return }
        try enqueue { [self] in try writeEvent(value) }
    }

    private func enqueue(_ operation: @escaping () throws -> Void) throws {
        jobLock.lock()
        if let failure = writeFailure {
            jobLock.unlock()
            throw LabError.message(failure)
        }
        guard pendingJobs < Self.jobLimit else {
            jobLock.unlock()
            throw LabError.message("The native recording writer queue filled up. The saved prefix is retained.")
        }
        pendingJobs += 1
        jobLock.unlock()
        disk.async { [self] in
            jobLock.lock()
            let shouldWrite = writeFailure == nil
            jobLock.unlock()
            var errorText: String?
            if shouldWrite {
                do { try operation() }
                catch { errorText = String(describing: error) }
            }
            jobLock.lock()
            if let errorText { writeFailure = errorText }
            pendingJobs -= 1
            jobLock.unlock()
        }
    }

    private func writeEvent(_ value: [String: Any]) throws {
        let bytes = try JSONSerialization.data(withJSONObject: value)
        eventBuffer.append(bytes); eventBuffer.append(10)
        if eventBuffer.count >= 32768 { try flushEvents() }
    }

    func finish(reason: String, diagnostics: [String: Any] = [:]) -> [String: Any] {
        if let result = finalized { return result }
        let endedHost = probe_host_seconds()
        let result = disk.sync { [self] in
            // Serialize the seal after the last accepted sample/event.
            var result = status
            result["active"] = false; result["finalized"] = true
            result["frames"] = frames; result["duration_seconds"] = Double(frames) / rate
            result["reason"] = reason; result["ended_host_seconds"] = endedHost
            result["first_sample_host_seconds"] = firstSample
            result["last_sample_host_seconds"] = lastSample
            result["discontinuities"] = discontinuities
            var evidence = diagnostics
            if let failure = writeFailure { evidence["recording_error"] = failure }
            if capturesDiagnostics { result["diagnostics"] = evidence }
            do {
                try audio.seek(toOffset: 0)
                try audio.write(contentsOf: Self.header(rate: rate, frames: frames))
                try audio.synchronize()
                result["ok"] = evidence["recording_error"] == nil
                if let error = evidence["recording_error"] { result["error"] = error }
                if let events {
                    try writeEvent(result.merging(["type": "recording_end"]) { _, latest in latest })
                    try flushEvents()
                    try events.synchronize()
                }
            } catch {
                result["ok"] = false; result["error"] = String(describing: error)
            }
            try? audio.close(); try? events?.close()
            return result
        }
        finalized = result
        return result
    }

    private func flushEvents() throws {
        guard let events, !eventBuffer.isEmpty else { return }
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
