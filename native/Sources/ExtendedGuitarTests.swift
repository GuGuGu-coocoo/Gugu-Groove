import Foundation

// Generated spectra exercise range/mode contracts. They do not establish
// recognition accuracy for real bent, distorted or sympathetically ringing strings.
func runExtendedGuitarTests() -> (checks: Int, failures: Int) {
    var checks = 0, failures = 0
    func check(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition { failures += 1; print("FAIL extended guitar: \(message)") }
    }
    func mixture(_ notes: [Int], count: Int, rate: Double) -> [Float] {
        (0..<count).map { index in
            let t = Double(index) / rate
            var value = 0.0
            for (voice, note) in notes.enumerated() {
                let frequency = 440 * pow(2, (Double(note) - 69) / 12)
                for (partial, amplitude) in [1.0, 0.45, 0.22, 0.12, 0.07, 0.04].enumerated() {
                    value += amplitude * sin(2 * .pi * frequency * Double(partial + 1) * t + Double(voice) * 0.27 + Double(partial) * 0.17)
                }
            }
            return Float(value * 0.38 / Double(max(1, notes.count)))
        }
    }
    func midis(_ poly: ProbePoly) -> Set<Int> {
        withUnsafeBytes(of: poly.notes) { Set($0.bindMemory(to: ProbePolyNote.self).prefix(Int(poly.count)).map { Int($0.midi) }) }
    }
    for rate in [44100.0, 48000.0] {
        let mono = probe_dsp_create(8192)!
        probe_dsp_set_extended_guitar(mono, true)
        for midi in [24, 25, 30, 35, 37, 89, 94, 100] {
            let x = mixture([midi], count: 8192, rate: rate)
            let result = x.withUnsafeBufferPointer { probe_pitch(mono, $0.baseAddress!, rate, -55) }
            let expected = 440 * pow(2, (Double(midi) - 69) / 12)
            let error = result.frequency > 0 ? abs(1200 * log2(result.frequency / expected)) : 9999
            check(error < 8 && result.clarity >= 0.90, "MPM MIDI \(midi) at \(Int(rate)) (\(result.frequency) Hz / \(error) cents)")
        }
        probe_dsp_destroy(mono)
        let dsp = probe_dsp_create(8192)!
        let normal = mixture([40, 47, 52, 55, 59, 64], count: 8192, rate: rate)
        probe_poly_prepare(dsp, rate)
        let baseline = normal.withUnsafeBufferPointer { probe_polyphonic(dsp, $0.baseAddress!, rate, -55) }
        check(baseline.midi_min == 40 && baseline.candidate_count == 49 && baseline.count <= 6,
              "default dictionary remains bounded 40–88/six voices at \(rate)")
        probe_dsp_set_extended_guitar(dsp, true)
        let prepareStart = probe_host_seconds()
        probe_poly_prepare(dsp, rate)
        let preparationMS = (probe_host_seconds() - prepareStart) * 1000
        let fixtures: [(String, [Int])] = [
            ("low C#2 six strings", [37, 44, 49, 53, 56, 61]),
            ("high 27-fret dyad", [91, 94]), ("36-fret E7", [100]),
            ("seven-string open", [35, 40, 45, 50, 55, 59, 64]),
            ("eight-string open", [30, 35, 40, 45, 50, 55, 59, 64])
        ]
        var elapsed = 0.0
        for (label, notes) in fixtures {
            let x = mixture(notes, count: 8192, rate: rate)
            let start = probe_host_seconds()
            let result = x.withUnsafeBufferPointer { probe_polyphonic(dsp, $0.baseAddress!, rate, -55) }
            elapsed += (probe_host_seconds() - start) * 1000
            check(result.midi_min == 24 && result.candidate_count == 77 && result.count <= 8,
                  "wide dictionary metadata \(label) at \(rate)")
            check(midis(result) == Set(notes), "\(label) at \(Int(rate)) expected=\(notes) got=\(midis(result).sorted())")
        }
        print(String(format: "Extended 8192 at %0.0fHz: prepare %0.2fms; fixture mean %0.3fms (synthetic only)", rate, preparationMS, elapsed / Double(fixtures.count)))
        probe_dsp_set_extended_guitar(dsp, false)
        probe_poly_prepare(dsp, rate)
        let restored = normal.withUnsafeBufferPointer { probe_polyphonic(dsp, $0.baseAddress!, rate, -55) }
        check(restored.midi_min == 40 && restored.candidate_count == 49 && midis(restored) == midis(baseline),
              "returning to ordinary mode reproduces the original dictionary result at \(rate)")
        probe_dsp_destroy(dsp)

        let analyzer = SignalAnalyzer(rate: rate, window: 4096, gateDB: -48, chords: false)
        var time = 100.0
        var decisionTime = time
        analyzer.decisionClock = { decisionTime }
        var hopCosts: [Double] = [], fastCosts: [Double] = [], longCosts: [Double] = []
        analyzer.onPitch = { [weak analyzer] frame in
            guard let analyzer = analyzer else { return }
            if analyzer.extendedGuitarEnabled {
                fastCosts.append(analyzer.fastDSPMilliseconds)
                longCosts.append(frame["polyphonic_dsp_ms"] as? Double ?? 0)
            }
        }
        func feed(_ seconds: Double, notes: [Int]) {
            let count = Int(rate * seconds)
            let samples = notes.isEmpty ? [Float](repeating: 0, count: count) : mixture(notes, count: count, rate: rate)
            let times = samples.indices.map { time + Double($0) / rate }
            samples.withUnsafeBufferPointer { samples in times.withUnsafeBufferPointer { times in
                for offset in stride(from: 0, to: count, by: 256) {
                    let block = min(256, count - offset)
                    decisionTime = time + Double(offset + block) / rate
                    let start = probe_host_seconds()
                    analyzer.feed(samples: samples.baseAddress! + offset, times: times.baseAddress! + offset, count: block)
                    if analyzer.extendedGuitarEnabled { hopCosts.append((probe_host_seconds() - start) * 1000) }
                }
            } }
            time += Double(count) / rate
        }
        feed(0.15, notes: [])
        feed(0.3, notes: [64])
        let total = analyzer.total, cursor = analyzer.cursor, onsetID = analyzer.onsetID
        let gateFloor = analyzer.noiseGate.floorDB, gateThreshold = analyzer.noiseGate.effectiveDB
        let recognition = analyzer.recognitionTimes, onsetTime = analyzer.lastDetectedOnset
        analyzer.configureAnalysisModes(chords: false, tuning: false, extendedGuitar: true)
        check(analyzer.extendedGuitarEnabled && analyzer.midiMinimum == 24 && analyzer.candidateCount == 77,
              "consumer mode command enables wide recognition at \(rate)")
        check(analyzer.total == total && analyzer.cursor == cursor && analyzer.onsetID == onsetID &&
              analyzer.lastDetectedOnset == onsetTime && analyzer.recognitionTimes == recognition,
              "range switch preserves sample/attack/statistic identity at \(rate)")
        check(analyzer.noiseGate.floorDB == gateFloor && analyzer.noiseGate.effectiveDB == gateThreshold,
              "range switch keeps the shared gate at \(rate)")
        analyzer.configureAnalysisModes(chords: true, tuning: false)
        check(analyzer.extendedGuitarEnabled, "legacy command without range field preserves the existing mode at \(rate)")
        feed(0.2, notes: [])
        feed(0.65, notes: [37, 44, 49, 53, 56, 61])
        check(analyzer.activeMIDIs.contains(37), "streaming wide polyphony reaches low C#2 at \(rate): \(analyzer.activeMIDIs)")
        check(analyzer.polyFrames.count == 77 && analyzer.fastPoly.midi_min == 24 && analyzer.fastPoly.candidate_count == 77,
              "real 2048/4096 consumer uses wide candidate indices at \(rate)")
        feed(0.2, notes: [])
        feed(0.45, notes: [94])
        check(analyzer.latest["midi"] as? Int == 94 && analyzer.latest["pitch_stable"] as? Bool == true,
              "streaming MPM identifies high-E + 30 frets at \(rate): \(analyzer.latest["midi"] ?? "missing")")
        feed(0.2, notes: [])
        feed(0.65, notes: [91, 94])
        let stable = Set(analyzer.polyNotes.filter { $0["stable"] as? Bool == true }.compactMap { $0["midi"] as? Int })
        check(stable.isSuperset(of: [91, 94]) && analyzer.activeMIDIs.contains(91) && analyzer.activeMIDIs.contains(94),
              "one streaming attack exposes both high chord voices at \(rate): \(stable.sorted())")
        print(String(format: "Extended consumer %.0fHz: 2048 fast p95 %.3fms / 4096 long p95 %.3fms / 256-sample hop mean %.3fms p95 %.3fms max %.3fms (budget %.3fms)",
                     rate, percentile(fastCosts.sorted(), 0.95), percentile(longCosts.sorted(), 0.95),
                     hopCosts.reduce(0, +) / Double(max(1, hopCosts.count)), percentile(hopCosts.sorted(), 0.95), hopCosts.max() ?? 0, 256000 / rate))
        analyzer.configureAnalysisModes(chords: false, tuning: false, extendedGuitar: false)
        check(!analyzer.extendedGuitarEnabled && analyzer.polyFrames.count == 49 && analyzer.activeMIDIs.isEmpty,
              "menu return restores ordinary range and clears only stale spectral evidence at \(rate)")
    }
    print("Extended guitar checks: \(checks - failures)/\(checks) passed")
    return (checks, failures)
}
