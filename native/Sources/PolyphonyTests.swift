import Foundation

// Production C DSP exercised with generated mixtures. These are controlled
// spectral tests, not a substitute for labelled real guitar chord recordings.
func runPolyphonyTests() -> (checks: Int, failures: Int) {
    var checks = 0, failures = 0
    func check(_ value: Bool, _ label: String) {
        checks += 1
        if !value { failures += 1; print("FAIL: polyphonic \(label)") }
    }
    struct Case {
        let name: String
        let notes: [Int]
    }
    let chords = [
        Case(name: "Em six strings", notes: [40,47,52,55,59,64]),
        Case(name: "E six strings", notes: [40,47,52,56,59,64]),
        Case(name: "Am five strings", notes: [45,52,57,60,64]),
        Case(name: "C five strings", notes: [48,52,55,60,64]),
        Case(name: "D four strings", notes: [50,57,62,66]),
        Case(name: "G six strings", notes: [43,47,50,55,62,67]),
        Case(name: "Cmaj7", notes: [48,52,55,59]),
        Case(name: "Dm7", notes: [50,57,60,65]),
        Case(name: "B diminished", notes: [47,50,53,59]),
        Case(name: "semitone low dyad", notes: [40,41]),
        Case(name: "semitone high dyad", notes: [64,65]),
        Case(name: "nonharmonic dyad", notes: [45,59]),
        Case(name: "octave dyad", notes: [40,52])
    ]
    func mixture(notes: [Int], count: Int, rate: Double, variant: Int, cents: Double = 0, amplitude: Double = 0.45) -> [Float] {
        let profiles: [[Double]] = [
            [1,0.45,0.22],
            [1,0.65,0.40,0.28,0.19,0.12],
            [1,0.32,0.17,0.10,0.065,0.04,0.025,0.015]
        ]
        let harmonics = profiles[variant % profiles.count]
        return (0..<count).map { sample in
            let t = Double(sample) / rate
            var value = 0.0
            for (voice, midi) in notes.enumerated() {
                let frequency = 440 * pow(2, (Double(midi) - 69 + cents / 100) / 12)
                let loudness = variant == 1 ? pow(0.78, Double(voice)) : 1.0
                let decay = variant == 2 ? exp(-Double(voice + 1) * 1.1 * t) : 1.0
                for (partial, level) in harmonics.enumerated() {
                    let phase = Double(voice) * (variant == 2 ? 1.41 : 0.27) + Double(partial) * 0.17
                    value += loudness * decay * level * sin(2 * .pi * frequency * Double(partial + 1) * t + phase)
                }
            }
            return Float(value * amplitude / Double(max(1, notes.count)))
        }
    }
    func decoded(_ result: ProbePoly) -> Set<Int> {
        let values = withUnsafeBytes(of: result.notes) { Array($0.bindMemory(to: ProbePolyNote.self)) }
        return Set(values.prefix(Int(result.count)).map { Int($0.midi) })
    }
    var truePositive = 0, falsePositive = 0, falseNegative = 0
    var easyTP = 0, easyFP = 0, easyFN = 0
    var stressTP = 0, stressFP = 0, stressFN = 0, stressCount = 0
    var sampleCount = 0
    for rate in [44100.0, 48000.0] {
        let dsp = probe_dsp_create(4096)!
        probe_poly_prepare(dsp, rate)
        for fixture in chords {
            for variant in 0..<3 {
                let x = mixture(notes: fixture.notes, count: 4096, rate: rate, variant: variant)
                let result = x.withUnsafeBufferPointer { probe_polyphonic(dsp, $0.baseAddress!, rate, -55) }
                let expected = Set(fixture.notes), got = decoded(result)
                let tp = expected.intersection(got).count, fp = got.subtracting(expected).count, fn = expected.subtracting(got).count
                truePositive += tp; falsePositive += fp; falseNegative += fn; sampleCount += 1
                if !fixture.name.contains("semitone low") {
                    easyTP += tp; easyFP += fp; easyFN += fn
                }
                if expected != got { print("poly case \(Int(rate)) \(fixture.name) variant=\(variant): expected=\(fixture.notes) got=\(got.sorted()) fit=\(result.explained_ratio)") }
                check(result.count >= 0 && result.count <= 6 && result.rms_db.isFinite && result.explained_ratio.isFinite,
                      "bounded finite result \(fixture.name)/\(variant)/\(rate)")
            }
        }
        // A strong single note's overtones must not become independent notes.
        for midi in [40,45,50,55,59,64,69,76,79,88] {
            for variant in 0..<3 {
                let x = mixture(notes: [midi], count: 4096, rate: rate, variant: variant)
                let result = x.withUnsafeBufferPointer { probe_polyphonic(dsp, $0.baseAddress!, rate, -55) }
                check(decoded(result) == [midi], "single \(midi), profile \(variant), rate \(rate) avoids false overtones: \(decoded(result).sorted())")
            }
        }
        let silence = [Float](repeating: 0, count: 4096)
        check(silence.withUnsafeBufferPointer { probe_polyphonic(dsp, $0.baseAddress!, rate, -55).count } == 0, "silence clears all notes")
        let weak = mixture(notes: [45,59], count: 4096, rate: rate, variant: 0, amplitude: 0.00001)
        check(weak.withUnsafeBufferPointer { probe_polyphonic(dsp, $0.baseAddress!, rate, -55).count } == 0, "shared gate rejects weak mixture")
        var rng: UInt64 = 321
        let noise: [Float] = (0..<4096).map { _ in
            rng = rng &* 6364136223846793005 &+ 1
            return Float(Double(rng >> 32) / Double(UInt32.max) - 0.5) * 0.4
        }
        check(noise.withUnsafeBufferPointer { probe_polyphonic(dsp, $0.baseAddress!, rate, -55).count } == 0, "broadband noise has no invented pitches")
        let invalid = [Float](repeating: .nan, count: 4096)
        check(invalid.withUnsafeBufferPointer { probe_polyphonic(dsp, $0.baseAddress!, rate, -55).count } == 0, "nonfinite input has no pitches")
        // Deliberately use another spectral envelope, not one of the three
        // clean fixtures. Include mistuning and additive 35 dB SNR noise.
        for notes in [[40],[45],[55],[64],[76],[88], [40,47,52,55,59,64],
                      [45,52,57,60,64], [48,52,55,59], [50,57,60,65],
                      [55,64], [64,65], [45,59]] {
            for cents in [-15.0,0,15] {
                for snr in [Double.infinity,35.0] {
                    var seed: UInt64 = 99281
                    let samples: [Float] = (0..<4096).map { sample in
                        let t = Double(sample) / rate
                        var value = 0.0
                        for (voice, midi) in notes.enumerated() {
                            let f = 440 * pow(2, (Double(midi)-69+cents/100)/12)
                            for harmonic in 1...7 {
                                let h = Double(harmonic)
                                let level = exp(-0.18*(h-1)) / pow(h,0.9)
                                value += level * sin(2 * .pi*f*h*t + Double(voice)*1.3 + h*0.6) * 0.35/Double(notes.count)
                            }
                        }
                        seed = seed &* 6364136223846793005 &+ 1
                        let noise = (Double(seed>>32)/Double(UInt32.max)-0.5) * 0.35 * pow(10,-snr/20) * 3.46
                        return Float(value + noise)
                    }
                    let result = samples.withUnsafeBufferPointer { probe_polyphonic(dsp,$0.baseAddress!,rate,-55) }
                    let expected = Set(notes), got = decoded(result)
                    stressTP += expected.intersection(got).count
                    stressFP += got.subtracting(expected).count
                    stressFN += expected.subtracting(got).count
                    stressCount += 1
                    if notes.count == 1 {
                        check(got == expected, "mistuned/noisy single \(notes[0]), \(cents) cents, SNR \(snr), rate \(rate)")
                    }
                }
            }
        }
        // Candidate amplitudes have physical meaning: scaling the SAME spectrum
        // should scale a note's component amplitude, not merely its rank.
        let one = mixture(notes: [55,64], count: 4096, rate: rate, variant: 0)
        let half = one.map { $0 * 0.5 }
        let full = one.withUnsafeBufferPointer { probe_polyphonic(dsp, $0.baseAddress!, rate, -70) }
        let small = half.withUnsafeBufferPointer { probe_polyphonic(dsp, $0.baseAddress!, rate, -70) }
        let a = withUnsafeBytes(of: full.note_levels) { Array($0.bindMemory(to: Double.self)) }
        let b = withUnsafeBytes(of: small.note_levels) { Array($0.bindMemory(to: Double.self)) }
        check(abs(a[15] - b[15] - 6.0206) < 0.1 && abs(a[24] - b[24] - 6.0206) < 0.1, "component levels follow amplitude across frames")
        probe_dsp_destroy(dsp)
    }
    let precision = Double(truePositive) / Double(max(1, truePositive + falsePositive))
    let recall = Double(truePositive) / Double(max(1, truePositive + falseNegative))
    let f1 = 2 * precision * recall / max(1e-12, precision + recall)
    let easyF1 = Double(2 * easyTP) / Double(max(1, 2 * easyTP + easyFP + easyFN))
    print(String(format: "Polyphonic set benchmark: %d mixtures; TP=%d FP=%d FN=%d precision=%.4f recall=%.4f F1=%.4f; excluding adjacent-low-E dyad F1=%.4f", sampleCount,truePositive,falsePositive,falseNegative,precision,recall,f1,easyF1))
    check(precision >= 0.90 && recall >= 0.86 && f1 >= 0.88, "broad harmonic-mixture precision/recall")
    check(easyF1 >= 0.91, "common guitar voicings and identifiable dyads F1")
    let stressPrecision = Double(stressTP) / Double(max(1,stressTP+stressFP))
    let stressRecall = Double(stressTP) / Double(max(1,stressTP+stressFN))
    let stressF1 = Double(2*stressTP) / Double(max(1,2*stressTP+stressFP+stressFN))
    print(String(format:"Polyphonic mistuning/noise benchmark: %d mixtures; TP=%d FP=%d FN=%d precision=%.4f recall=%.4f F1=%.4f",stressCount,stressTP,stressFP,stressFN,stressPrecision,stressRecall,stressF1))
    check(stressPrecision >= 0.96 && stressRecall >= 0.90 && stressF1 >= 0.94, "mistuning/noise precision/recall")
    // Separate window cost from signal age and end-to-end latency.
    for n in [2048,4096] {
        let dsp = probe_dsp_create(UInt32(n))!
        if n == 2048 {
            // The short path is used for fast foreground changes, not as a
            // complete low-string six-note chord decoder.
            for rate in [44100.0,48000.0] {
                probe_poly_prepare(dsp,rate)
                for midi in [40,45,50,55,59,64,69,76,79,88] {
                    for variant in 0..<3 {
                        let single = mixture(notes:[midi],count:n,rate:rate,variant:variant)
                        let result = single.withUnsafeBufferPointer { probe_polyphonic(dsp,$0.baseAddress!,rate,-55) }
                        check(decoded(result) == [midi], "fast-path single \(midi), profile \(variant), rate \(rate)")
                    }
                }
            }
        }
        probe_poly_prepare(dsp, 44100)
        let x = mixture(notes: [40,47,52,56,59,64], count: n, rate: 44100, variant: 0)
        var times: [Double] = []
        for _ in 0..<100 {
            let start = probe_host_seconds()
            _ = x.withUnsafeBufferPointer { probe_polyphonic(dsp, $0.baseAddress!, 44100, -55) }
            times.append((probe_host_seconds()-start)*1000)
        }
        times.sort()
        print(String(format:"Polyphonic CPU N=%d median=%.4fms p95=%.4fms",n,times[times.count/2],times[Int(Double(times.count-1)*0.95)]))
        check(times[times.count/2] < 3, "bounded CPU cost N=\(n)")
        probe_dsp_destroy(dsp)
    }
    print("Polyphony checks: \(checks - failures)/\(checks) passed; \(failures) failures; synthetic input only")
    return (checks, failures)
}
