import Foundation

func runOnsetDetectorTests() -> (checks: Int, failures: Int) {
    var checks = 0, failures = 0
    func check(_ value: Bool, _ message: String) {
        checks += 1
        if !value { failures += 1; print("FAIL: onset \(message)") }
    }
    func run(_ rate: Double, seconds: Double, gate: Double = -48,
             value: (Double) -> Double) -> [Onset] {
        var detector = OnsetDetector(), found: [Onset] = []
        for index in 0..<Int(seconds * rate) {
            let time = Double(index) / rate
            if let event = detector.feed(Float(value(time)), time: time,
                                         availableTime: time + 0.003, rate: rate, gateDB: gate) {
                found.append(event)
            }
        }
        return found
    }
    func pluck(_ time: Double, frequency: Double, amplitude: Double,
               attack: Double = 0.003, decay: Double = 0.7, harmonics: Bool = false) -> Double {
        guard time >= 0 && time < 8 else { return 0 }
        let envelope = amplitude * min(1, time / attack) * exp(-time / decay)
        var wave = sin(2 * Double.pi * frequency * time)
        if harmonics { wave += 0.45 * sin(4 * .pi * frequency * time) + 0.20 * sin(6 * .pi * frequency * time) }
        return wave * envelope
    }
    func matched(_ onsets: [Onset], starts: [Double], tolerance: Double = 0.060) -> Int {
        var used = Set<Int>(), count = 0
        for start in starts {
            if let index = onsets.indices.first(where: { !used.contains($0) && onsets[$0].time >= start - 0.005 && onsets[$0].time < start + tolerance }) {
                used.insert(index); count += 1
            }
        }
        return count
    }
    for rate in [44100.0, 48000.0] {
        let rapidPicks = run(rate, seconds: 0.65, gate: -55) { time in
            let lowAge = max(0, time - 0.250), highAge = max(0, time - 0.293)
            let low = (1...6).reduce(0.0) { sum, index in
                let harmonic = Double(index)
                return sum + pow(harmonic, -1.5) * sin(2 * .pi * 82.407 * harmonic * lowAge + 0.14 * harmonic)
            }
            let high = (1...7).reduce(0.0) { sum, index in
                let harmonic = Double(index)
                return sum + pow(harmonic, -1.2) * sin(2 * .pi * 220 * harmonic * highAge)
            }
            return 0.1 * min(1, lowAge / 0.004) * exp(-lowAge / 0.25) * low +
                0.12 * min(1, highAge / 0.003) * exp(-highAge / 0.28) * high
        }
        let rapidEnabled = ProcessInfo.processInfo.environment["GUGU_GROOVE_RAPID_ONSET"] != "0"
        let second = rapidPicks.last?.availableTime ?? -1
        check(rapidPicks.count == 2 && second >= 0.293 && (rapidEnabled ? second < 0.307 : second >= 0.310),
              "new bright attack observes the second pick without borrowing the ringing low E at\(Int(rate))")
        for (midi, phaseStep) in [(40, 0.31), (45, 0.73)] {
            let starts = (0..<6).map { 0.25 + Double($0) * 0.125 }
            let events = run(rate, seconds: 1.3, gate: -55) { time in
                var value = 0.0
                let frequency = 440 * pow(2, Double(midi - 69) / 12)
                for (index, start) in starts.enumerated() {
                    let age = time - start
                    guard age >= 0 && age < 0.25 else { continue }
                    var wave = 0.0
                    for harmonic in 1...10 {
                        wave += pow(Double(harmonic), -1.3) * sin(2 * .pi * frequency * Double(harmonic) * age + Double(index) * phaseStep + 0.13 * Double(harmonic))
                    }
                    value += 0.15 * min(1, age / 0.003) * exp(-1.1 * age) * min(1, (0.25 - age) / 0.08) * wave
                }
                return value
            }
            let hits = matched(events, starts: starts)
            check(hits == events.count && (midi != 40 || hits == 6),
                  "overlapping MIDI\(midi) picks preserve real attacks and reject cancellation releases at\(Int(rate)): \(hits)/6 events=\(events.count)")
        }
        for frequency in [82.4069, 329.6276] {
            for interval in [1.0, 0.5, 0.25, 0.125] {
                for gentle in [false, true] {
                    let starts = (0..<8).map { 0.3 + Double($0) * interval }
                    // A new pick on one physical string damps its previous
                    // vibration. The faster fixtures deliberately articulate
                    // each note; the slower ones retain overlapping tails.
                    let events = run(rate, seconds: starts.last! + 0.7) { time in
                        var value = 0.0
                        for (index, start) in starts.enumerated() {
                            value += pluck(time - start, frequency: frequency,
                                amplitude: (gentle && index % 3 == 1 ? 0.104 : 0.16),
                                attack: gentle ? 0.008 : 0.003, harmonics: true) *
                                (interval < 0.5 && time - start >= interval * 0.75 ? 0 : 1)
                        }
                        return value
                    }
                    let hits = matched(events, starts: starts)
                    check(hits == 8 && events.count == 8,
                          "plucks \(Int(rate))Hz f\(frequency) every\(interval)s gentle=\(gentle): \(hits)/8 events=\(events.count)")
                }
            }
            let held = run(rate, seconds: 8) { time in
                let t = max(0, time - 0.3)
                return time >= 0.3 ? 0.2 * min(1, t / 0.008) * exp(-t / 8) *
                    (1 + 0.08 * sin(2 * .pi * 5 * t)) * (sin(2 * .pi * frequency * t + 0.15 * sin(2 * .pi * 5 * t)) + 0.45 * sin(4 * .pi * frequency * t + 0.30 * sin(2 * .pi * 5 * t)) + 0.20 * sin(6 * .pi * frequency * t + 0.45 * sin(2 * .pi * 5 * t))) : 0
            }
            check(held.count == 1, "held vibrato \(frequency)Hz at\(Int(rate)): \(held.count) attacks")
        }
        let dyad = run(rate, seconds: 8) { time in
            let t = time - 0.3
            guard t >= 0 else { return 0 }
            return (sin(2 * .pi * 329.6276 * t) + sin(2 * .pi * 332.0 * t)) *
                0.15 * min(1, t / 0.008) * exp(-t / 8)
        }
        check(dyad.count == 1, "stationary beating dyad at\(Int(rate)): \(dyad.count) attacks")
        for separation in [5.0, 10.0, 20.0, 40.0] {
            let beating = run(rate, seconds: 3) { time in
                let t = time - 0.3
                guard t >= 0 else { return 0 }
                return (sin(2 * .pi * 329.6276 * t) + sin(2 * .pi * (329.6276 + separation) * t)) * 0.12 * min(1, t / 0.008)
            }
            check(beating.count == 1, "stationary dyad \(separation)Hz beating cannot mimic damped re-picks at\(Int(rate)): \(beating.count)")
        }
        for separation in [5.0, 10.0, 20.0] {
            let harmonicDyad = run(rate, seconds: 3) { time in
                let t = time - 0.3
                guard t >= 0 else { return 0 }
                var value = 0.0
                for frequency in [329.6276, 329.6276 + separation] {
                    let phase = 2 * .pi * frequency * t
                    value += sin(phase) + 0.45 * sin(2 * phase) + 0.20 * sin(3 * phase)
                }
                return value * 0.12 * min(1, t / 0.008)
            }
            check(harmonicDyad.count == 1, "stationary harmonic dyad with\(separation)Hz beating at\(Int(rate)): \(harmonicDyad.count)")
        }
        for chord in [[40, 47, 52, 56, 59, 64], [45, 52, 57, 60, 64]] {
            let heldChord = run(rate, seconds: 3) { time in
                let t = time - 0.3
                guard t >= 0 else { return 0 }
                var value = 0.0
                for (index, midi) in chord.enumerated() {
                    let frequency = 440 * pow(2, Double(midi - 69) / 12)
                    let phase = 2 * .pi * frequency * t + Double(index) * 0.31
                    value += sin(phase) + 0.45 * sin(2 * phase) + 0.20 * sin(3 * phase)
                }
                return value * 0.12 / sqrt(Double(chord.count)) * min(1, t / 0.008)
            }
            check(heldChord.count == 1, "held harmonic chord\(chord) has no repeated attacks at\(Int(rate)): \(heldChord.count)")
        }
        for doubling in [false, true] {
            for decay in [false, true] {
                let heldG = run(rate, seconds: 3) { time in
                    let dt = time - 0.3
                    guard dt >= 0 else { return 0 }
                    var value = 0.0
                    for (voice, midi) in [43, 47, 50, 55, 59, 67].enumerated() {
                        for copy in 0..<(doubling ? 2 : 1) {
                            let f = 440 * pow(2, Double(midi - 69) / 12) * (copy == 0 ? 1 : pow(2, 7.0 / 1200))
                            let phase = 2 * Double.pi * f * dt + Double(voice) * 0.31
                            value += sin(phase) + 0.45 * sin(2 * phase) + 0.20 * sin(3 * phase)
                        }
                    }
                    return value * 0.12 / sqrt(6) / (doubling ? 2 : 1) * min(1, dt / 0.008) * (decay ? exp(-dt / 8) : 1)
                }
                check(heldG.count == 1, "held G doubled=\(doubling) decay=\(decay) at\(Int(rate)): \(heldG.count)")
            }
        }
        for interval in [0.5, 0.25, 1.0 / 6.0, 0.125, 1.0 / 12.0] {
            let starts = (0..<8).map { 0.3 + Double($0) * interval }
            let recoveredPicks = run(rate, seconds: starts.last! + 0.3) { time in
                let t = time - starts[0]
                guard t >= 0 else { return 0 }
                var envelope = min(1, t / 0.008)
                for start in starts.dropFirst() where time >= start - 0.028 && time <= start + 0.005 {
                    let gain = time < start - 0.006 ? 1 - 0.96 * (time - start + 0.028) / 0.022 :
                        0.04 + 0.96 * (time - start + 0.006) / 0.011
                    envelope *= gain
                }
                let phase = 2 * .pi * 329.6276 * t
                return 0.16 * envelope * (sin(phase) + 0.45 * sin(2 * phase) + 0.20 * sin(3 * phase))
            }
            check(matched(recoveredPicks, starts: starts, tolerance: 0.04) == 8 && recoveredPicks.count == 8,
                  "damped same-loudness re-picks every\(interval)s at\(Int(rate)): \(recoveredPicks.count)")
        }
        for recovery in 0..<3 {
            let next = 0.790, frequency = 184.9972
            let pick = recovery == 1 ? 0.035 : 0.13, gate = recovery == 0 ? -48.0 : -65.0
            let lateRecovery = run(rate, seconds: 1.2, gate: gate) { time in
                let dt = time - 0.3
                var amplitude = dt >= 0 ? 0.3 * min(1, dt / 0.008) * exp(-dt / 8) : 0
                if time >= 0.7 { amplitude *= max(0.02, 1 - 0.98 * (time - 0.7) / 0.020) }
                var phase = 2 * Double.pi * frequency * dt
                var value = amplitude * (sin(phase) + 0.45 * sin(2 * phase) + 0.20 * sin(3 * phase))
                if recovery != 2 && time >= next {
                    let offset = time - next; phase = 2 * Double.pi * frequency * offset
                    value = pick * min(1, offset / 0.008) * (sin(phase) + 0.45 * sin(2 * phase) + 0.20 * sin(3 * phase))
                }
                return value
            }
            let inWindow = lateRecovery.filter { $0.time >= next - 0.005 && $0.time < next + 0.060 }.count
            check(lateRecovery.count == (recovery == 2 ? 1 : 2) && inWindow == (recovery == 2 ? 0 : 1) &&
                  (recovery != 0 || matched(lateRecovery, starts: [0.3, next]) == 2),
                  "damped recovery case\(recovery) at\(Int(rate)): \(lateRecovery.count)")
        }
        let lowToHigh = [40, 64, 45, 59, 50, 55, 40, 64]
        for interval in [0.5, 0.25, 0.125] {
            let starts = (0..<8).map { 0.3 + Double($0) * interval }
            let sameTimbre = run(rate, seconds: starts.last! + 0.3) { time in
                let t = time - starts[0]
                guard t >= 0 else { return 0 }
                var envelope = min(1, t / 0.006)
                for start in starts.dropFirst() where time >= start - 0.032 && time <= start + 0.006 {
                    let offset = time - start
                    let gain = offset < -0.020 ? 1 - 0.98 * (offset + 0.032) / 0.012 :
                        (offset < -0.004 ? 0.02 : 0.02 + 0.98 * (offset + 0.004) / 0.010)
                    envelope *= gain
                }
                return 0.16 * envelope * sin(2 * .pi * 329.6276 * t)
            }
            check(matched(sameTimbre, starts: starts, tolerance: 0.04) == 8 && sameTimbre.count == 8,
                  "same-timbre sustained damping notch every\(interval)s at\(Int(rate)): \(sameTimbre.count)")
        }
        let starts = (0..<lowToHigh.count).map { 0.3 + Double($0) * 0.5 }
        let mixed = run(rate, seconds: 5) { time in
            var value = 0.0
            for (index, start) in starts.enumerated() {
                let frequency = 440 * pow(2, Double(lowToHigh[index] - 69) / 12)
                value += pluck(time - start, frequency: frequency,
                    amplitude: index == 0 ? 0.40 : 0.13, decay: index == 0 ? 2 : 0.7, harmonics: true)
            }
            return value
        }
        check(matched(mixed, starts: starts) == starts.count,
              "new strings under louder old low-E tail at\(Int(rate)): \(matched(mixed, starts: starts))/8, events=\(mixed.count)")
        let repeatStarts = (0..<64).map { 0.3 + Double($0) * 0.5 }
        let longRepeated = run(rate, seconds: 33) { time in
            var value = 0.0
            for start in repeatStarts where time >= start && time < start + 6 {
                value += pluck(time - start, frequency: 329.6276, amplitude: 0.08,
                               attack: 0.008, decay: 0.7, harmonics: true)
            }
            return value
        }
        check(matched(longRepeated, starts: repeatStarts) == repeatStarts.count,
              "internal threshold cannot drift over64 gentle plucks at\(Int(rate)): \(matched(longRepeated, starts: repeatStarts))/64")
        var random: UInt64 = 231
        let noise = run(rate, seconds: 3) { _ in
            random = random &* 6364136223846793005 &+ 1
            return (Double(random >> 32) / Double(UInt32.max) - 0.5) * 0.0005
        }
        check(noise.isEmpty, "sub-gate background produces no onset at\(Int(rate))")
        let stationaryNoise = run(rate, seconds: 3) { time in
            guard time >= 0.3 else { return 0 }
            random = random &* 6364136223846793005 &+ 1
            return (Double(random >> 32) / Double(UInt32.max) - 0.5) * 0.03
        }
        check(stationaryNoise.count == 1,
              "stationary above-gate noise has one boundary, no repeated attacks at\(Int(rate)): \(stationaryNoise.count)")
        let recovered = run(rate, seconds: 1.2) { time in
            if time < 0.5 { return pluck(time - 0.1, frequency: 82.4069, amplitude: 0.4) }
            return pluck(time - 0.7, frequency: 329.6276, amplitude: 0.01)
        }
        check(recovered.count == 2 && recovered.last!.time < 0.725,
              "quiet resets a loud previous peak before the next gentle note at\(Int(rate)): \(recovered.count)")
        let weak = run(rate, seconds: 2) { time in pluck(time - 0.3, frequency: 329.6276, amplitude: 0.001) }
        check(weak.isEmpty, "sub-gate periodic note produces no onset at\(Int(rate))")
        var detector = OnsetDetector()
        var invalid = 0
        for _ in 0..<Int(rate * 0.1) {
            if detector.feed(0.2, time: .nan, availableTime: .nan, rate: rate, gateDB: -48) != nil { invalid += 1 }
        }
        check(invalid == 0, "invalid input timestamps cannot create measured attacks")
        check(abs((detector.diagnostics["threshold_db"] as? Double ?? 0) + 48) < 1e-9,
              "the effective onset threshold is exactly the shared gate")
    }
    print("Onset detector checks: \(checks - failures)/\(checks) passed; \(failures) failures")
    return (checks, failures)
}
