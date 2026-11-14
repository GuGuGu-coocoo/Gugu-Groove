import Foundation

func runAnalysisModeTests() -> (checks: Int, failures: Int) {
    var checks = 0, failures = 0
    func check(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition { failures += 1; print("FAIL analysis mode: \(message)") }
    }
    for rate in [44100.0, 48000.0] {
        let analyzer = SignalAnalyzer(rate: rate, window: 2048, gateDB: -48,
                                      chords: false, automaticGate: true)
        var time = 100.0
        func feed(_ seconds: Double, frequencies: [Double] = []) {
            let count = Int(rate * seconds)
            let values: [Float] = (0..<count).map { index in
                let t = time + Double(index) / rate
                return frequencies.isEmpty ? 0 : Float(frequencies.reduce(0.0) { sum, frequency in
                    sum + sin(2 * .pi * frequency * t) + 0.45 * sin(4 * .pi * frequency * t)
                        + 0.22 * sin(6 * .pi * frequency * t)
                } * 0.20 / Double(frequencies.count))
            }
            let times = values.indices.map { time + Double($0) / rate }
            values.withUnsafeBufferPointer { samples in times.withUnsafeBufferPointer { clock in
                analyzer.feed(samples: samples.baseAddress!, times: clock.baseAddress!, count: count)
            } }
            time += Double(count) / rate
        }
        feed(1)
        let elapsed = analyzer.noiseGate.elapsed
        analyzer.configureAnalysisModes(chords: false, tuning: true)
        check(analyzer.noiseGate.calibrating && analyzer.noiseGate.elapsed == elapsed,
              "switching during initial learning retains its progress at \(rate)")
        feed(1.1)
        check(analyzer.noiseGate.calibrated && !analyzer.noiseGate.calibrating,
              "initial learning finishes without a new two-second interval at \(rate)")
        analyzer.configureAnalysisModes(chords: false, tuning: false)
        let e4 = 440 * pow(2, (64.0 - 69) / 12)
        feed(0.4, frequencies: [e4])
        check(analyzer.noiseGate.isOpen && analyzer.onsetID > 0,
              "production stream has an open shared gate and measured attack at \(rate)")
        let floor = analyzer.noiseGate.floorDB, threshold = analyzer.noiseGate.effectiveDB
        let total = analyzer.total, cursor = analyzer.cursor, onset = analyzer.onsetID
        let recognitionTimes = analyzer.recognitionTimes
        analyzer.configureAnalysisModes(chords: false, tuning: true)
        check(analyzer.noiseGate.calibrated && !analyzer.noiseGate.calibrating &&
              analyzer.noiseGate.isOpen && analyzer.noiseGate.floorDB == floor &&
              analyzer.noiseGate.effectiveDB == threshold,
              "tuner entry preserves learned gate and opening state at \(rate)")
        check(analyzer.total == total && analyzer.cursor == cursor && analyzer.onsetID == onset &&
              analyzer.recognitionTimes == recognitionTimes,
              "mode switch preserves sample history, attack identity and recognition measurements at \(rate)")
        feed(0.65, frequencies: [e4])
        let tuning = analyzer.latest["tuning"] as? [String: Any] ?? [:]
        check(tuning["stable"] as? Bool == true && tuning["midi"] as? Int == 64,
              "tuning works immediately on the retained input stream at \(rate)")
        let dsp = analyzer.tuningDSP
        analyzer.configureAnalysisModes(chords: false, tuning: false)
        check(analyzer.latest["tuning"] == nil && analyzer.tuningFrames == 0 && !analyzer.tuningEnabled,
              "leaving tuner immediately removes stale tuning at \(rate)")
        feed(0.2, frequencies: [e4])
        check(analyzer.latest["tuning"] == nil && analyzer.tuningFrames == 0,
              "ordinary stream performs no steady tuning work at \(rate)")
        analyzer.configureAnalysisModes(chords: false, tuning: true)
        check(analyzer.tuningDSP == dsp, "returning to tuner reuses its DSP allocation at \(rate)")
        analyzer.configureAnalysisModes(chords: true, tuning: false)
        feed(0.4)
        let am = [110.0, 164.8138, 220, 261.6256, 329.6276]
        feed(0.5, frequencies: am)
        check((analyzer.json["chord"] as? [String: Any])?["name"] as? String == "Am",
              "chord mode names fresh separated voices at \(rate)")
        let notes = analyzer.polyNotes.count, active = analyzer.activeMIDIs
        analyzer.configureAnalysisModes(chords: false, tuning: false)
        check(analyzer.chord["name"] as? String == "—" &&
              (analyzer.json["chord"] as? [String: Any])?["name"] as? String == "已关闭",
              "disabling chord naming clears its previous result immediately at \(rate)")
        check(analyzer.polyNotes.count == notes && analyzer.activeMIDIs == active,
              "chord UI mode does not erase polyphonic evidence used by gameplay at \(rate)")
        analyzer.configureAnalysisModes(chords: true, tuning: false)
        feed(0.2, frequencies: am)
        check((analyzer.json["chord"] as? [String: Any])?["name"] as? String == "Am" &&
              !analyzer.noiseGate.calibrating,
              "returning to chord mode works without gate recalibration at \(rate)")
    }
    print("Analysis mode checks: \(checks - failures)/\(checks) passed")
    return (checks, failures)
}
