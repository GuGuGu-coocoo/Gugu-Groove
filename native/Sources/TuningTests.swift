import Foundation

func runTuningTests() -> (checks: Int, failures: Int) {
    var checks = 0, failures = 0
    func check(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition { failures += 1; print("FAIL tuning: \(message)") }
    }
    for rate in [44100.0, 48000.0] {
        let tuner = SignalAnalyzer(rate: rate, window: 2048, gateDB: -48, chords: false, tuning: true)
        let game = SignalAnalyzer(rate: rate, window: 2048, gateDB: -48, chords: false)
        var time = 100.0
        var fastTuner: [Int] = [], fastGame: [Int] = []
        tuner.onPitch = { fastTuner.append($0["midi"] as? Int ?? -1) }
        game.onPitch = { fastGame.append($0["midi"] as? Int ?? -1) }
        func feed(_ values: [Float]) {
            let times = values.indices.map { time + Double($0) / rate }
            values.withUnsafeBufferPointer { samples in times.withUnsafeBufferPointer { clock in
                tuner.feed(samples: samples.baseAddress!, times: clock.baseAddress!, count: values.count)
                game.feed(samples: samples.baseAddress!, times: clock.baseAddress!, count: values.count)
            } }
            time += Double(values.count) / rate
        }
        for midi in [40, 45, 50, 55, 59, 64, 76, 88] {
            let frequency = 440 * pow(2, (Double(midi) - 69 - 0.08) / 12)
            let values: [Float] = (0..<Int(rate * 0.6)).map { i in
                let t = Double(i) / rate
                return Float(0.06 * (sin(2 * .pi * frequency * t) + 0.45 * sin(4 * .pi * frequency * t))
                             + 0.002 * sin(2 * .pi * 125 * t) + 0.001 * sin(2 * .pi * 250 * t))
            }
            feed(values)
            let result = tuner.latest["tuning"] as? [String: Any] ?? [:]
            check(result["stable"] as? Bool == true && result["midi"] as? Int == midi,
                  "steady note \(midi) at \(rate) with periodic interference")
            check(abs((result["cents"] as? Double ?? 100) + 8) < 3,
                  "fine pitch does not quantize to the note centre: \(midi) at \(rate)")
            feed([Float](repeating: 0, count: Int(rate * 0.35)))
            check((tuner.latest["tuning"] as? [String: Any])?["stable"] as? Bool == false,
                  "shared gate clears steady tuning at \(rate)")
        }
        check(fastTuner == fastGame, "tuning does not replace the fast game MIDI stream at \(rate)")
        check(game.latest["tuning"] == nil && game.tuningDSP == nil, "game allocates/runs no tuner DSP at \(rate)")
        tuner.resetHistory()
        check(tuner.tuningFrames == 0 && tuner.tuning["stable"] as? Bool == false,
              "history reset clears the tuner at \(rate)")
    }
    print("Tuning checks: \(checks - failures)/\(checks) passed")
    return (checks, failures)
}
