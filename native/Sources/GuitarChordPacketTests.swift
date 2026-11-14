import Foundation

// Actual production streaming packets, not dictionaries with invented attacks.
// The fixture can be consumed by Godot to exercise the cross-language boundary.
func runGuitarChordPacketTests() -> (checks: Int, failures: Int) {
    var checks = 0, failures = 0
    var cases: [[String: Any]] = []
    func check(_ value: Bool, _ label: String) {
        checks += 1
        if !value { failures += 1; print("FAIL native chord packet: \(label)") }
    }
    func tone(midi: Int, time: Double, start: Double, amplitude: Double, voice: Int, strongSecond: Bool = false) -> Double {
        let age = time - start
        if age < 0 { return 0 }
        let envelope = min(1, age / 0.003) * exp(-0.55 * age)
        let frequency = 440 * pow(2, (Double(midi) - 69) / 12)
        let partials = strongSecond ? [0.32, 1.0, 0.10, 0.12, 0.05, 0.03] : [1.0, 0.45, 0.22, 0.12, 0.07, 0.04]
        return partials.enumerated().reduce(0.0) { sum, partial in
            sum + amplitude * envelope * partial.element * sin(2 * .pi * frequency * Double(partial.offset + 1) * age + Double(voice) * 0.27 + Double(partial.offset) * 0.17)
        }
    }
    for rate in [44100.0, 48000.0] {
        let tuning = [40, 45, 50, 55, 59, 64]
        let specifications: [(String, [Int], [Int], [Int], [Int], [Int], Bool)] = [
            ("Em", [40, 47, 52, 55, 59, 64], [], [0, 1, 2, 3, 4, 5], [0, 2, 2, 0, 0, 0], tuning, false),
            ("Drop C#", [37, 44, 49, 53, 56, 61], [], [0, 1, 2, 3, 4, 5], [0, 2, 2, 1, 0, 0], [37, 42, 47, 52, 56, 61], false),
            ("old E2 tail + new D4", [62], [40], [4], [3], tuning, false),
            ("single E3", [52], [], [2], [2], tuning, false),
            ("strong-second E3", [52], [], [2], [2], tuning, true),
            ("wrong F3 is not E4", [53], [], [2], [3], tuning, false)
        ]
        for (label, expected, tails, strings, frets, stringsTuning, strongSecond) in specifications {
            let analyzer = SignalAnalyzer(rate: rate, window: 2048, gateDB: -48, chords: false, extendedGuitar: true)
            let origin = 100.0, attack = tails.isEmpty ? 0.25 : 0.65
            let latency = 0.003 + 128 / rate
            var decision = origin
            analyzer.decisionClock = { decision }
            var packets: [[String: Any]] = []
            analyzer.onPitch = { frame in
                var packet = frame
                packet["session_id"] = "native-chord-\(label)-\(Int(rate))"
                packet["simulation"] = true
                packets.append(packet)
            }
            var voicingHits: [[String: Any]] = []
            if expected.count > 1 {
                check(analyzer.setScorePoints(expected.map(Int32.init), revision: 1, observer: { event in
                    if event["recognition_path"] as? String == "acoustic_soft" { voicingHits.append(event) }
                }), "\(label)/\(Int(rate)) can arm waveform verifier")
            }
            let count = Int(rate * 1.25)
            let samples: [Float] = (0..<count).map { frame in
                let t = Double(frame) / rate
                var sample = 0.0
                for (voice, midi) in expected.enumerated() {
                    sample += tone(midi: midi, time: t, start: attack, amplitude: 0.38 / Double(expected.count), voice: voice,
                                   strongSecond: strongSecond)
                }
                for midi in tails { sample += tone(midi: midi, time: t, start: 0.15, amplitude: 0.20, voice: 1) }
                return Float(sample)
            }
            let times = samples.indices.map { origin + Double($0) / rate }
            let available = times.map { $0 + latency }
            samples.withUnsafeBufferPointer { samples in times.withUnsafeBufferPointer { times in available.withUnsafeBufferPointer { available in
                for offset in stride(from: 0, to: count, by: 128) {
                    let block = min(128, count - offset)
                    decision = origin + Double(offset + block) / rate + latency
                    analyzer.feed(samples: samples.baseAddress! + offset, times: times.baseAddress! + offset,
                                  count: block, availableTimes: available.baseAddress! + offset)
                }
            } } }
            if expected.count > 1 {
                check(voicingHits.count == 1, "\(label)/\(Int(rate)) one waveform verdict for one new attack")
                for hit in voicingHits {
                    let observed = hit["midis"] as? [Int32] ?? []
                    let published = hit["decision_host_seconds"] as? Double ?? 0
                    let acquired = hit["available_host_seconds"] as? Double ?? .infinity
                    check(observed.count >= 2 && Set(observed.map(Int.init)).isSubset(of: Set(expected)) &&
                        hit["onset_id"] as? Int == 1 && acquired <= published && JSONSerialization.isValidJSONObject(hit),
                        "\(label)/\(Int(rate)) actual voices, source ID, delivery clock and JSON transport")
                }
            }
            let attackHost = origin + attack
            let relevant = packets.filter { packet in
                let onset = packet["onset_host_seconds"] as? Double ?? 0
                return abs(onset - attackHost) <= 0.05 && packet["recognition_measured"] as? Bool == true
            }
            let groups = Dictionary(grouping: relevant, by: { $0["onset_id"] as? Int ?? 0 })
            var best: Set<Int> = []
            for group in groups.values {
                let union = group.reduce(into: Set<Int>()) { notes, packet in notes.formUnion(packet["onset_notes"] as? [Int] ?? []) }
                if union.intersection(expected).count > best.intersection(expected).count { best = union }
            }
            check(!relevant.isEmpty, "\(label)/\(Int(rate)) has a measured real onset")
            check(best == Set(expected), "\(label)/\(Int(rate)) actual onset notes expected=\(expected) got=\(best.sorted())")
            check(relevant.allSatisfy { Set($0["onset_notes"] as? [Int] ?? []).isSubset(of: Set(expected)) },
                  "\(label)/\(Int(rate)) never labels old tails or upper partials as fresh attacks")
            if expected.count > 1 {
                check(relevant.contains { Set($0["onset_notes"] as? [Int] ?? []).isSuperset(of: expected) },
                      "\(label)/\(Int(rate)) one actual packet contains the complete chord")
            }
            if !tails.isEmpty {
                check(relevant.contains { Set($0["active_midis"] as? [Int] ?? []).isSuperset(of: tails) },
                      "\(label)/\(Int(rate)) old tail remains audible while excluded from attack evidence")
            }
            cases.append(["name": "\(label) \(Int(rate))", "sample_rate": rate, "attack_host_seconds": attackHost,
                          "expected_midis": expected, "tail_midis": tails, "strings": strings, "frets": frets,
                          "tuning": stringsTuning, "packets": packets])
            let complete = relevant.first { Set($0["onset_notes"] as? [Int] ?? []).isSuperset(of: expected) }
            let evidenceMS = ((complete?["sample_host_seconds"] as? Double ?? attackHost) - attackHost) * 1000
            print(String(format: "Native attack packet %@ %.0fHz: %@, full evidence %.2fms", label, rate,
                         best.sorted().description, evidenceMS))
        }
    }
    if let path = ProcessInfo.processInfo.environment["GUITAR_NATIVE_CHORD_FIXTURE"] {
        do {
            let result: [String: Any] = ["schema_version": 1, "generator": "production SignalAnalyzer streaming self-test",
                                       "hardware_opened": false, "cases": cases]
            let url = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]).write(to: url, options: .atomic)
            print("Native chord packet fixture: \(path)")
        } catch { check(false, "write production packet fixture: \(error)") }
    }
    print("Native chord packet checks: \(checks - failures)/\(checks) passed")
    return (checks, failures)
}
