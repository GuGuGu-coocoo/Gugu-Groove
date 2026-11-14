import Foundation

private struct StreamingPitchObservation {
    let time: Double
    let decisionTime: Double
    let midi: Int
    let onsetID: Int
    let measured: Bool
    let revision: Int
    let firstRecognitionTime: Double
    let foreground: [Int]
    let latencyCount: Int
    let hasVoices: Bool
}

// Exercise the production stream, including the shared gate, real onset
// detector, overlapping-window pitch analysis and per-attack statistics. These
// are end-to-end signal fixtures, separate from the single-window DSP tests.
func runStreamingPitchTests() -> (checks: Int, failures: Int) {
    var checks = 0, failures = 0
    let origin = 20.0
    func check(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition { failures += 1; print("FAIL: streaming pitch \(message)") }
    }
    func frequency(_ midi: Int) -> Double { 440 * pow(2, Double(midi - 69) / 12) }
    func pluck(_ time: Double, midi: Int, amplitude: Double, decay: Double, bright: Bool = false) -> Double {
        guard time >= 0 else { return 0 }
        let phase = 2 * Double.pi * frequency(midi) * time
        let waveform = bright
            ? 0.02 * sin(phase) + sin(2 * phase) + 0.9 * sin(3 * phase) + 0.06 * sin(5 * phase)
            : sin(phase) + 0.45 * sin(2 * phase) + 0.20 * sin(3 * phase)
        return amplitude * min(1, time / 0.004) * exp(-time / decay) * waveform
    }
    func stream(rate: Double, seconds: Double, onsetInterval: Double = 0.060,
                signal: (Double) -> Double) -> ([Onset], [StreamingPitchObservation], Int) {
        let analyzer = SignalAnalyzer(rate: rate, window: 2048, gateDB: -48, chords: true)
        analyzer.onset.minimumInterval = onsetInterval
        var clock = origin, onsets: [Onset] = [], observations: [StreamingPitchObservation] = []
        analyzer.decisionClock = { clock }
        analyzer.onOnset = { onsets.append($0) }
        analyzer.onPitch = { event in
            observations.append(StreamingPitchObservation(
                time: (event["sample_host_seconds"] as? Double ?? origin) - origin,
                decisionTime: (event["decision_host_seconds"] as? Double ?? origin) - origin,
                midi: event["midi"] as? Int ?? -1,
                onsetID: event["onset_id"] as? Int ?? 0,
                measured: event["recognition_measured"] as? Bool ?? false,
                revision: event["recognition_revision"] as? Int ?? 0,
                firstRecognitionTime: event["first_recognition_host_seconds"] as? Double ?? 0,
                foreground: event["onset_notes"] as? [Int] ?? [],
                latencyCount: analyzer.recognitionTimes.count,
                hasVoices: !(event["notes"] as? [[String: Any]] ?? []).isEmpty))
        }
        let total = Int(seconds * rate)
        for offset in stride(from: 0, to: total, by: 128) {
            let length = min(128, total - offset)
            var samples = [Float](repeating: 0, count: length)
            var times = [Double](repeating: 0, count: length)
            clock = origin + Double(offset + length) / rate + 0.003
            var availability = [Double](repeating: clock, count: length)
            for index in 0..<length {
                let time = Double(offset + index) / rate
                samples[index] = Float(signal(time)); times[index] = origin + time
            }
            samples.withUnsafeBufferPointer { values in
                times.withUnsafeBufferPointer { stamps in
                    availability.withUnsafeMutableBufferPointer { available in
                        analyzer.feed(samples: values.baseAddress!, times: stamps.baseAddress!,
                                      count: length, availableTimes: available.baseAddress!)
                    }
                }
            }
        }
        let count = analyzer.recognitionTimes.count
        analyzer.onPitch = nil; analyzer.onOnset = nil
        return (onsets, observations, count)
    }
    var timingDescriptions: [String] = []
    for rate in [44100.0, 48000.0] {
        // The old string remains substantially louder than the new string.
        // B3 also shares the old E2's third harmonic, unlike an easy separated
        // two-sine fixture. No chart/expected-note information enters analysis.
        for (oldMIDI, newMIDI) in [(40, 59), (40, 64), (64, 40), (64, 76), (64, 83)] {
            let newStart = 0.913
            let (onsets, events, count) = stream(rate: rate, seconds: 1.5) { time in
                pluck(time - 0.2, midi: oldMIDI, amplitude: 0.38, decay: 2.2) +
                pluck(time - newStart, midi: newMIDI, amplitude: 0.14, decay: 0.8)
            }
            let newOnsetIndex = onsets.firstIndex { abs($0.time - origin - newStart) < 0.075 }
            check(newOnsetIndex != nil,
                  "new MIDI\(newMIDI) under louder MIDI\(oldMIDI) has an onset at\(Int(rate))Hz")
            let newID = newOnsetIndex.map { $0 + 1 } ?? -1
            let newEvents = events.filter { $0.onsetID == newID && $0.time >= newStart }
            let firstMeasured = newEvents.first { $0.measured }
            check(firstMeasured?.midi == newMIDI,
                  "first confirmation is the new MIDI\(newMIDI), not the old MIDI\(oldMIDI), at\(Int(rate))Hz: \(firstMeasured?.midi ?? -1)")
            let correct = newEvents.first { $0.measured && $0.midi == newMIDI }
            check(correct != nil && correct!.decisionTime - newStart < 0.18,
                  "weaker new MIDI\(newMIDI) becomes measured under old MIDI\(oldMIDI) at\(Int(rate))Hz")
            let falselyGrowingOldVoice = newEvents.contains {
                $0.time < newStart + 0.18 && $0.foreground.contains(oldMIDI)
            }
            check(!falselyGrowingOldVoice,
                  "decaying old MIDI\(oldMIDI) is not a new foreground (RMS/peak units) at\(Int(rate))Hz")
            let measuredIDs = Set(events.filter { $0.measured }.map { $0.onsetID })
            check(count == measuredIDs.count,
                  "one latency statistic per measured attack, including revisions at\(Int(rate))Hz")
            let revisions = Dictionary(grouping: events.filter { $0.measured }, by: { $0.onsetID })
            check(revisions.values.allSatisfy { rows in
                Set(rows.map { $0.latencyCount }).count == 1 &&
                Set(rows.map { $0.firstRecognitionTime }).count == 1
            }, "same-onset revisions preserve the first timestamp and statistic count at\(Int(rate))Hz")
        }

        // A real repick can change timbre without making its fundamental
        // louder than the previous tail. Both odd partials now carry the attack.
        let (brightOnsets, brightEvents, _) = stream(rate: rate, seconds: 1.5) { time in
            pluck(time - 0.2, midi: 64, amplitude: 0.38, decay: 2.2) +
            pluck(time - 0.913, midi: 64, amplitude: 0.30, decay: 0.8, bright: true)
        }
        let brightID = brightOnsets.firstIndex { abs($0.time - origin - 0.913) < 0.075 }.map { $0 + 1 } ?? -1
        let brightMeasured = brightEvents.filter { $0.onsetID == brightID && $0.measured }
        check(brightID > 0 && brightMeasured.first?.midi == 64,
              "weak fundamental with newly growing odd harmonics identifies repeated E4 at\(Int(rate))Hz")
        check(Set(brightMeasured.map { $0.firstRecognitionTime }).count == 1 &&
              Set(brightMeasured.map { $0.latencyCount }).count == 1,
              "harmonic recovery retains a single measured attack at\(Int(rate))Hz")

        let (_, quiet, quietCount) = stream(rate: rate, seconds: 0.8) { time in
            pluck(time - 0.1, midi: 40, amplitude: 0.0004, decay: 1) +
            pluck(time - 0.2, midi: 59, amplitude: 0.0004, decay: 1) +
            pluck(time - 0.3, midi: 64, amplitude: 0.0004, decay: 1) +
            0.0001 * sin(2 * .pi * 117 * time)
        }
        check(quietCount == 0 && quiet.allSatisfy { $0.midi < 0 && !$0.measured && !$0.hasVoices && $0.foreground.isEmpty },
              "shared gate suppresses the entire sub-gate mixture at\(Int(rate))Hz")

        // A rolled two-string attack supplies the second note after the first
        // has already become audible. A configured 100ms refractory interval
        // groups this gesture into one attack, exercising an actual correction.
        // Every other stream above and below uses the production 60ms default.
        let (rolledOnsets, rolled, rolledCount) = stream(rate: rate, seconds: 0.6, onsetInterval: 0.1) { time in
            pluck(time - 0.2, midi: 64, amplitude: 0.12, decay: 0.7) +
            pluck(time - 0.228, midi: 40, amplitude: 0.28, decay: 0.7)
        }
        let revised = rolled.filter { $0.measured && $0.revision > 1 }
        check(rolledOnsets.count == 1 && !revised.isEmpty,
              "rolled strings exercise a real correction under one onset at\(Int(rate))Hz")
        check(rolledCount == 1 && Set(rolled.filter { $0.measured }.map { $0.firstRecognitionTime }).count == 1,
              "a real correction retains one statistic and first timestamp at\(Int(rate))Hz")

        for midi in [64, 76, 40] {
            let start = 0.2
            let (_, events, _) = stream(rate: rate, seconds: 0.55) { time in
                pluck(time - start, midi: midi, amplitude: 0.16, decay: 0.7)
            }
            let correct = events.first { $0.measured && $0.midi == midi }
            let limit = midi == 40 ? 0.075 : 0.045
            let latency = correct.map { $0.decisionTime - start } ?? .infinity
            check(latency >= 0 && latency < limit,
                  "isolated MIDI\(midi) confirmed within\(Int(limit * 1000))ms at\(Int(rate))Hz: \(latency * 1000)ms")
            if latency.isFinite { timingDescriptions.append("\(Int(rate))Hz MIDI\(midi)=\(String(format: "%.1f", latency * 1000))ms") }
        }
        for upper in [0.35, 1.2] {
            let (_, events, _) = stream(rate: rate, seconds: 1.2) { time in
                let t = time - 0.2
                guard t >= 0 else { return 0 }
                let phase = 2 * Double.pi * frequency(64) * t
                let envelope = 0.12 * min(1, t / 0.004) * exp(-t / 0.8)
                return envelope * (sin(phase) + upper * sin(2 * phase) + 0.35 * sin(3 * phase))
                    + 0.0015 * sin(2 * .pi * 125 * time)
            }
            let measured = events.filter { $0.measured && $0.time >= 0.2 && $0.time < 0.4 }
            check(measured.first?.midi == 64 && measured.last?.midi == 64,
                  "periodic E4 with strong partials starts and remains E4 at\(Int(rate)), partial=\(upper)")
        }
    }
    print("Streaming pitch checks: \(checks - failures)/\(checks) passed; \(failures) failures")
    print("Streaming synthetic attack-to-decision (128-sample callbacks +3ms availability): \(timingDescriptions.joined(separator: ", "))")
    return (checks, failures)
}
