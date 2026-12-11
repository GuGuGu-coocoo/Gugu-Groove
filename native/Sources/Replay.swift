import Foundation
import Darwin
import CryptoKit

/// Deterministic input replay through the production streaming analyzer. This
/// opens no device and preserves the recording's block clock and capture gaps.
private struct ReplayAudio {
    let rate: Double
    let samples: [Float]
    let nonfinite: Int

    init(path: String) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        func word(_ offset: Int) -> UInt16 {
            UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
        }
        func number(_ offset: Int) -> UInt32 {
            UInt32(data[offset]) | UInt32(data[offset + 1]) << 8 |
                UInt32(data[offset + 2]) << 16 | UInt32(data[offset + 3]) << 24
        }
        guard data.count >= 12, String(data: data[0..<4], encoding: .ascii) == "RIFF",
              String(data: data[8..<12], encoding: .ascii) == "WAVE",
              UInt64(number(4)) + 8 == data.count else {
            throw LabError.message("Replay requires a finalized little-endian RIFF/WAVE file.")
        }
        var format: (UInt16, UInt16, UInt32, UInt16, UInt16)?
        var payload: Range<Int>?
        var position = 12
        while position + 8 <= data.count {
            let size = Int(number(position + 4)), start = position + 8
            guard size <= data.count - start else { throw LabError.message("Truncated WAV chunk.") }
            let name = String(data: data[position..<position + 4], encoding: .ascii)
            if name == "fmt " {
                guard size >= 16 else { throw LabError.message("Invalid WAV format.") }
                format = (word(start), word(start + 2), number(start + 4), word(start + 12), word(start + 14))
            } else if name == "data" { payload = start..<start + size }
            position = start + size + (size & 1)
        }
        guard let (encoding, channels, sampleRate, alignment, bits) = format, let payload = payload,
              channels == 1, (8000...192000).contains(sampleRate), alignment > 0,
              payload.count % Int(alignment) == 0 else {
            throw LabError.message("Replay expects a complete mono WAV at 8–192 kHz.")
        }
        var values = [Float](repeating: 0, count: payload.count / Int(alignment))
        if encoding == 3 && bits == 32 && alignment == 4 {
            values.withUnsafeMutableBytes { destination in
                data.withUnsafeBytes { source in
                    destination.copyMemory(from: UnsafeRawBufferPointer(rebasing: source[payload]))
                }
            }
        } else if encoding == 1 && bits == 16 && alignment == 2 {
            for index in values.indices {
                values[index] = Float(Int16(bitPattern: word(payload.lowerBound + index * 2))) / 32768
            }
        } else if encoding == 1 && bits == 24 && alignment == 3 {
            for index in values.indices {
                let offset = payload.lowerBound + index * 3
                let packed = UInt32(data[offset]) | UInt32(data[offset + 1]) << 8 | UInt32(data[offset + 2]) << 16
                let signed = Int32(bitPattern: packed << 8) >> 8
                // Every signed 24-bit value is represented exactly in Float32.
                values[index] = Float(signed) / 8388608
            }
        } else { throw LabError.message("Replay supports mono Float32, PCM16 and PCM24 WAV.") }
        var invalid = 0
        for index in values.indices where !values[index].isFinite { values[index] = 0; invalid += 1 }
        rate = Double(sampleRate); samples = values; nonfinite = invalid
    }
}

private struct ReplayBlock {
    let frame: Int
    let count: Int
    let sampleStart: Double
    let sampleEnd: Double
    let availableStart: Double
    let availableEnd: Double
}

private struct ReplayTimeline {
    var blocks: [ReplayBlock] = []
    var metadata: [String: Any] = [:]
    var warnings: [String] = []

    init(eventsPath: String?, frames: Int, rate: Double) throws {
        if let path = eventsPath {
            guard let file = fopen(path, "r") else { throw LabError.message("Cannot read replay events: \(path)") }
            defer { fclose(file) }
            var line: UnsafeMutablePointer<CChar>?
            var capacity = 0
            defer { free(line) }
            var lineNumber = 0
            while true {
                let length = getline(&line, &capacity, file)
                if length < 0 { break }
                lineNumber += 1
                try autoreleasepool {
                    guard let line = line else { return }
                    let bytes = Data(bytes: line, count: length)
                    guard let item = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
                        throw LabError.message("Replay event line \(lineNumber) is not an object.")
                    }
                    if item["type"] as? String == "recording_start" { metadata = item["metadata"] as? [String: Any] ?? [:] }
                    guard item["type"] as? String == "audio_block" else { return }
                    guard let offset = item["frame_offset"] as? Int, let count = item["frame_count"] as? Int,
                          let sampleStart = item["sample_host_start"] as? Double,
                          let sampleEnd = item["sample_host_end"] as? Double,
                          let availableStart = item["available_host_start"] as? Double,
                          let availableEnd = item["available_host_end"] as? Double,
                          offset >= 0, count > 0, offset <= frames, count <= frames - offset,
                          sampleStart.isFinite, sampleEnd.isFinite, availableStart.isFinite, availableEnd.isFinite else {
                        throw LabError.message("Invalid recorded audio block at line \(lineNumber).")
                    }
                    blocks.append(ReplayBlock(frame: offset, count: count, sampleStart: sampleStart,
                        sampleEnd: sampleEnd, availableStart: availableStart, availableEnd: availableEnd))
                }
            }
            var expected = 0
            for block in blocks {
                guard block.frame == expected else { throw LabError.message("Recorded file-frame mapping is incomplete or out of order.") }
                expected += block.count
            }
            guard expected == frames else { throw LabError.message("Recorded block frames do not match WAV length.") }
        } else {
            warnings.append("No event sidecar: timestamps are synthetic, not physical capture measurements.")
            for frame in stride(from: 0, to: frames, by: 128) {
                let count = min(128, frames - frame), start = 1000 + Double(frame) / rate
                let available = start + Double(count) / rate
                blocks.append(ReplayBlock(frame: frame, count: count, sampleStart: start,
                    sampleEnd: start + Double(count - 1) / rate, availableStart: available, availableEnd: available))
            }
        }
    }

    func audioSeconds(host: Double, rate: Double) -> Double? {
        var low = 0, high = blocks.count
        while low < high {
            let middle = (low + high) / 2
            if blocks[middle].sampleStart <= host { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return nil }
        let block = blocks[low - 1]
        let frame = Double(block.frame) + (host - block.sampleStart) * rate
        guard frame >= Double(block.frame) - 1, frame <= Double(block.frame + block.count) + rate * 0.001 else { return nil }
        return min(Double(block.frame + block.count - 1), max(Double(block.frame), frame)) / rate
    }
}

private final class ReplayWriter {
    let file: FileHandle
    var pending = Data()
    var error: Error?
    init(path: String) throws {
        guard FileManager.default.createFile(atPath: path, contents: nil) else { throw LabError.message("Cannot create replay output: \(path)") }
        file = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
    }
    func append(_ value: [String: Any]) {
        guard error == nil else { return }
        do {
            pending.append(try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]))
            pending.append(10)
            if pending.count >= 65536 { try flush() }
        } catch { self.error = error }
    }
    func flush() throws {
        guard !pending.isEmpty else { return }
        try file.write(contentsOf: pending); pending.removeAll(keepingCapacity: true)
    }
    func finish() throws { try flush(); try file.close(); if let error = error { throw error } }
}

// A replay command is applied at the first capture-block boundary at or after
// its frame. Array order supplies the monotone native revision, starting at 1.
private struct ReplayScoreTarget: Decodable {
    let frame: Int
    let midis: [Int32]
    let root: Int32
    let upper: Bool
}

func runReplay(arguments: [String]) throws {
    func option(_ key: String) -> String? {
        guard let index = arguments.firstIndex(of: key), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
    guard let wavPath = option("--replay") else { throw LabError.message("--replay requires a WAV path.") }
    let audio = try ReplayAudio(path: wavPath)
    let scorePlanPath = option("--score-plan")
    let pointsOnly = arguments.contains("--score-observations-only")
    if (arguments.contains("--score-plan") || pointsOnly) && scorePlanPath == nil {
        throw LabError.message("--score-plan requires a JSON array of timestamped game target commands.")
    }
    let scorePlan = try scorePlanPath.map {
        try JSONDecoder().decode([ReplayScoreTarget].self, from: Data(contentsOf: URL(fileURLWithPath: $0)))
    } ?? []
    for (index, target) in scorePlan.enumerated() {
        guard target.frame >= 0, target.frame <= audio.samples.count,
              index == 0 || target.frame >= scorePlan[index - 1].frame,
              target.midis.count <= 6, Set(target.midis).count == target.midis.count,
              target.midis.allSatisfy({ (35...95).contains($0) }), (-1...11).contains(target.root),
              !target.upper || target.midis.count == 1
        else { throw LabError.message("Invalid score command at index \(index).") }
    }
    let defaultEvents = URL(fileURLWithPath: wavPath).deletingPathExtension().path + ".events.jsonl"
    let explicitEvents = option("--events")
    let rollBassPath = option("--roll-bass-plan")
    if arguments.contains("--roll-bass-plan") && rollBassPath == nil {
        throw LabError.message("--roll-bass-plan requires a JSON path.")
    }
#if !ROLL_BASS_REPLAY
    if rollBassPath != nil {
        throw LabError.message("--roll-bass-plan requires a build with --with-roll-bass-replay.")
    }
#endif
    let eventsPath = explicitEvents ?? (FileManager.default.fileExists(atPath: defaultEvents) ? defaultEvents : nil)
    var timeline = try ReplayTimeline(eventsPath: eventsPath, frames: audio.samples.count, rate: audio.rate)
    timeline.warnings.append("Analyzer history starts at WAV frame zero; private detector state from before recording was not saved.")
    if eventsPath != nil { timeline.warnings.append("Callback availability is reconstructed from recorded block endpoints and buffer size; physical and transport latency are not measured.") }
    let input = timeline.metadata["input"] as? [String: Any] ?? [:]
    let gate = input["noise_gate"] as? [String: Any] ?? [:]
    let configuration = timeline.metadata["config"] as? [String: Any] ?? [:]
    if arguments.contains("--window") && option("--window").flatMap(Int.init) == nil {
        throw LabError.message("--window requires an integer.")
    }
    for key in ["--gate-db", "--max-seconds"] where arguments.contains(key) {
        guard option(key).flatMap(Double.init) != nil else { throw LabError.message("\(key) requires a number.") }
    }
    let window = option("--window").flatMap(Int.init) ?? (configuration["window"] as? Int ?? 2048)
    let gateDB = option("--gate-db").flatMap(Double.init) ?? (gate["effective_db"] as? Double ?? -48)
    let callbackFrames = max(1, input["buffer_frames"] as? Int ?? 128)
    guard window >= 512, window <= 8192, window.nonzeroBitCount == 1,
          gateDB.isFinite, (-120...0).contains(gateDB) else { throw LabError.message("Invalid replay window or gate.") }
    let chords = arguments.contains("--chords") || arguments.contains("--polyphonic")
    // A take can start after a live mode switch. Older Windows config headers only describe engine startup.
    let recordedExtended = input["extended_guitar"] as? Bool ?? configuration["extended_guitar"] as? Bool ?? false
    let extendedGuitar = arguments.contains("--extended-guitar") || recordedExtended
    let maximumSeconds = option("--max-seconds").flatMap(Double.init) ?? .infinity
    guard maximumSeconds > 0 else { throw LabError.message("--max-seconds must be positive.") }
    let maximumFrames = maximumSeconds.isFinite ? Int(min(Double(audio.samples.count), maximumSeconds * audio.rate)) : audio.samples.count
    let output = option("--output") ?? URL(fileURLWithPath: wavPath).deletingPathExtension().path + ".replay.jsonl"
    func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
    let normalizedOutput = canonicalPath(output)
    let summaryPath = URL(fileURLWithPath: output).deletingPathExtension().path + ".summary.json"
    let protected = [wavPath, eventsPath, rollBassPath, scorePlanPath, timeline.metadata["game_events_path"] as? String].compactMap { $0 }
        .map(canonicalPath)
    guard !protected.contains(normalizedOutput), !protected.contains(canonicalPath(summaryPath)) else {
        throw LabError.message("Replay output cannot replace input audio, events or score plans.")
    }
    let lowLegatoWitness = arguments.contains("--low-legato-witness")
    let phaseLegatoWitness = arguments.contains("--phase-legato-witness")
    let analyzer = SignalAnalyzer(rate: audio.rate, window: window, gateDB: gateDB, chords: chords,
                                  tuning: arguments.contains("--tuning"), extendedGuitar: extendedGuitar,
                                  lowLegatoWitness: lowLegatoWitness, phaseLegatoWitness: phaseLegatoWitness)
    if lowLegatoWitness && !analyzer.lowLegatoWitnessEnabled {
        throw LabError.message("Low legato witness is unavailable at this sample rate.")
    }
    if phaseLegatoWitness && !analyzer.phaseLegatoWitnessEnabled {
        throw LabError.message("Phase legato witness is unavailable at this sample rate.")
    }
#if ROLL_BASS_REPLAY
    let rollBass = try rollBassPath.map { try RollBassReplay(path: $0, frames: audio.samples.count, sampleRate: audio.rate) }
#endif
    let writer = try ReplayWriter(path: output)
    let decodedPCMHash = audio.samples.withUnsafeBytes { bytes -> String in
        let data = bytes.baseAddress.map { Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: $0), count: bytes.count, deallocator: .none) } ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    var decisionAvailable = 0.0, feedStarted = 0.0
    analyzer.decisionClock = { decisionAvailable + max(0, probe_host_seconds() - feedStarted) }
    if arguments.contains("--public-onsets") {
        guard analyzer.observePublicOnsets({ event in
            var record = event
            record["type"] = "public_onset_voice"
            writer.append(record)
        }) else { throw LabError.message("Public onset model unavailable at this sample rate.") }
    }
    if arguments.contains("--guitar-bank-threshold") {
        guard let threshold = option("--guitar-bank-threshold").flatMap(Double.init),
              analyzer.observeGuitarAttacks(threshold, { midi, confidence, origin, observed, available in
                  writer.append(["type": "guitar_bank_attack", "midi": midi, "confidence": confidence,
                                 "estimated_host_seconds": origin, "observed_host_seconds": observed,
                                 "available_host_seconds": available,
                                 "decision_host_seconds": decisionAvailable + max(0, probe_host_seconds() - feedStarted)])
              }) else { throw LabError.message("Invalid guitar bank threshold or unsupported input rate.") }
    }
    var onsets = 0, stable = 0, pitchFrames = 0
    let nonfinite = audio.nonfinite
    var pitchCPU: [Double] = [], polyCPU: [Double] = [], feedCPU: [Double] = [], recognitions: [Double] = []
    var seenConfirmations: Set<Int> = []
    var replayStart: [String: Any] = ["type": "replay_start", "replay": true, "hardware_opened": false,
        "wav_path": wavPath, "events_path": eventsPath ?? NSNull(), "sample_rate": audio.rate,
        "window": window, "gate_db": gateDB, "chords_requested": chords, "extended_guitar": extendedGuitar,
        "decoded_frames": audio.samples.count, "decoded_pcm_sha256": decodedPCMHash, "decoded_pcm_encoding": "float32_le",
        "timing_model": "recorded callback availability plus measured local feed CPU; no OS/transport delay",
        "metadata": timeline.metadata]
    if lowLegatoWitness { replayStart["low_legato_witness"] = true }
    if phaseLegatoWitness { replayStart["phase_legato_witness"] = true }
    if rollBassPath != nil { replayStart["roll_bass_plan"] = true }
    if scorePlanPath != nil { replayStart["score_plan_commands"] = scorePlan.count }
    writer.append(replayStart)
    analyzer.onOnset = { [weak analyzer] event in
        onsets += 1
#if ROLL_BASS_REPLAY
        if let analyzer = analyzer {
            rollBass?.noteOnset(event, id: analyzer.onsetID, epoch: analyzer.discontinuities)
        }
#endif
        if !pointsOnly {
            writer.append(["type": "onset", "sample_host_seconds": event.time,
                "available_host_seconds": event.availableTime, "strength": event.strength,
                "onset_id": onsets,
                "audio_seconds": timeline.audioSeconds(host: event.time, rate: audio.rate) ?? -1])
        }
    }
    analyzer.onPitch = { event in
        pitchFrames += 1
        var pitch = event
        let sampleHost = event["sample_host_seconds"] as? Double ?? 0
        pitch["audio_seconds"] = timeline.audioSeconds(host: sampleHost, rate: audio.rate) ?? -1
        pitch["analysis_age_ms"] = -1
        pitch["replay"] = true
        if let milliseconds = event["dsp_ms"] as? Double, milliseconds.isFinite { pitchCPU.append(milliseconds) }
        if let milliseconds = event["polyphonic_dsp_ms"] as? Double, milliseconds.isFinite, milliseconds >= 0 { polyCPU.append(milliseconds) }
        let onset = event["onset_id"] as? Int ?? -1
        if event["recognition_measured"] as? Bool == true && event["pitch_stable"] as? Bool == true && !seenConfirmations.contains(onset) {
            seenConfirmations.insert(onset); stable += 1
            if let latency = event["recognition_latency_ms"] as? Double, latency.isFinite, latency >= 0 { recognitions.append(latency) }
        }
        if !pointsOnly { writer.append(["type": "pitch", "pitch": pitch]) }
    }
    var times = [Double](repeating: 0, count: 256), availability = [Double](repeating: 0, count: 256)
    let started = probe_host_seconds()
    var targetIndex = 0
    for block in timeline.blocks {
        if block.frame >= maximumFrames { break }
        let blockCount = min(block.count, maximumFrames - block.frame)
        let callbacks = max(1, Int(ceil(Double(block.count) / Double(callbackFrames))))
        for local in stride(from: 0, to: blockCount, by: 256) {
            let count = min(256, blockCount - local)
            for index in 0..<count {
                let frame = local + index
                times[index] = block.sampleStart + Double(frame) / audio.rate
                let callback = min(callbacks - 1, frame / callbackFrames)
                availability[index] = callbacks > 1 ? block.availableStart + (block.availableEnd - block.availableStart) * Double(callback) / Double(callbacks - 1) : block.availableEnd
            }
            decisionAvailable = availability[count - 1]
            feedStarted = probe_host_seconds()
            while targetIndex < scorePlan.count && scorePlan[targetIndex].frame <= block.frame + local {
                let target = scorePlan[targetIndex]
                targetIndex += 1
                guard analyzer.setScorePoints(target.midis, revision: targetIndex, rootPC: target.root,
                                              upperStringExpert: target.upper, observer: { point in
                    var event = point
                    event["type"] = "score_points"
                    writer.append(event)
                }) else { throw LabError.message("Score observer could not install target \(targetIndex).") }
            }
            audio.samples.withUnsafeBufferPointer { samples in
                times.withUnsafeBufferPointer { sampleTimes in
                    availability.withUnsafeBufferPointer { availableTimes in
                        analyzer.feed(samples: samples.baseAddress! + block.frame + local,
                            times: sampleTimes.baseAddress!, count: count, availableTimes: availableTimes.baseAddress!)
                    }
                }
            }
            feedCPU.append((probe_host_seconds() - feedStarted) * 1000)
#if ROLL_BASS_REPLAY
            if let rollBass = rollBass {
                let frame = block.frame + local
                try audio.samples.withUnsafeBufferPointer { samples in
                    try rollBass.consume(samples: samples.baseAddress! + frame, firstFrame: frame, count: count,
                                         times: times, availability: availability, epoch: analyzer.discontinuities,
                                         emit: writer.append)
                }
            }
#endif
            if chords && !pointsOnly {
                let frame = analyzer.json
                var state: [String: Any] = ["type": "polyphony_frame", "sample_host_seconds": times[count - 1],
                    "audio_seconds": Double(block.frame + local + count - 1) / audio.rate]
                for key in ["chord", "polyphony", "polyphonic", "notes", "detected_notes"] where frame[key] != nil { state[key] = frame[key] }
                writer.append(state)
            }
        }
    }
    let elapsed = probe_host_seconds() - started
    if nonfinite > 0 { timeline.warnings.append("\(nonfinite) non-finite samples were zeroed in replay memory; source WAV unchanged.") }
    pitchCPU.sort(); polyCPU.sort(); feedCPU.sort(); recognitions.sort()
    func optionalPercentile(_ values: [Double], _ fraction: Double) -> Any {
        if values.isEmpty { return NSNull() }
        return percentile(values, fraction)
    }
    var summary: [String: Any] = ["type": "replay_summary", "replay": true, "hardware_opened": false,
        "wav_path": wavPath, "events_path": eventsPath ?? NSNull(), "output_events": output,
        "sample_rate": audio.rate, "window": window, "gate_db": gateDB, "frames": maximumFrames,
        "decoded_frames": audio.samples.count, "decoded_pcm_sha256": decodedPCMHash, "decoded_pcm_encoding": "float32_le",
        "extended_guitar": extendedGuitar,
        "audio_seconds": Double(maximumFrames) / audio.rate, "wall_seconds": elapsed,
        "audio_seconds_per_wall_second": Double(maximumFrames) / audio.rate / max(elapsed, 1e-9),
        "onset_count": onsets, "confirmed_onsets": stable, "pitch_frames": pitchFrames,
        "pitch_dsp_median_ms": percentile(pitchCPU, 0.5), "pitch_dsp_p95_ms": percentile(pitchCPU, 0.95),
        "poly_dsp_median_ms": optionalPercentile(polyCPU, 0.5), "poly_dsp_p95_ms": optionalPercentile(polyCPU, 0.95),
        "feed_with_telemetry_median_ms": percentile(feedCPU, 0.5), "feed_with_telemetry_p95_ms": percentile(feedCPU, 0.95),
        "feed_with_telemetry_p99_ms": percentile(feedCPU, 0.99),
        "recognition_median_ms": percentile(recognitions, 0.5), "recognition_p95_ms": percentile(recognitions, 0.95),
        "warnings": timeline.warnings]
    if lowLegatoWitness { summary["low_legato_witness"] = true }
    if phaseLegatoWitness { summary["phase_legato_witness"] = true }
#if ROLL_BASS_REPLAY
    if let rollBass = rollBass { summary["roll_bass"] = rollBass.summary }
#endif
    writer.append(summary); try writer.finish()
    try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: summaryPath), options: .atomic)
    print(String(data: try JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]), encoding: .utf8)!)
}
