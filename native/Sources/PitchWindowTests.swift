import Foundation

// Exercise the production variable-length MPM path with real (un-padded)
// sample counts. Synthetic windows establish numerical/algorithmic behavior;
// they do not establish guitar capture latency or real-instrument accuracy.
func runPitchWindowTests() -> (checks: Int, failures: Int) {
    var checks = 0, failures = 0
    func check(_ value: Bool, _ label: String) {
        checks += 1
        if !value { failures += 1; print("FAIL: pitch window \(label)") }
    }
    func frequency(_ midi: Int) -> Double { 440 * pow(2,Double(midi-69)/12) }
    func signal(f: Double, rate: Double, count: Int, phase: Double,
                harmonics: [Double], attack: Double = 0, snr: Double = .infinity) -> [Float] {
        var seed: UInt64 = 1987 &+ UInt64((phase * 10000).rounded())
        let nominalRMS = 0.28 * sqrt(harmonics.reduce(0) { $0 + $1*$1 } / 2)
        let noiseScale = nominalRMS * pow(10,-snr/20) * sqrt(12)
        return (0..<count).map { sample in
            let t = Double(sample)/rate
            var value = 0.0
            for (index,level) in harmonics.enumerated() {
                value += level * sin(2 * .pi*f*Double(index+1)*t + phase + Double(index)*0.17)
            }
            let envelope = attack > 0 ? min(1,t/attack) : 1
            seed = seed &* 6364136223846793005 &+ 1
            let noise = (Double(seed>>32)/Double(UInt32.max)-0.5)*noiseScale
            return Float(0.28 * envelope * exp(-t/0.7) * value + noise + 0.037)
        }
    }
    let midiValues = [40,45,50,55,59,64,69,76,88]
    for rate in [44100.0,48000.0] {
        let dsp = probe_dsp_create(2048)!
        let fixtures = midiValues.enumerated().map { index,midi in
            signal(f:frequency(midi),rate:rate,count:2048,phase:Double(index)*0.43,harmonics:[1,0.45,0.2])
        }
        var badLevels = 0, badFrequencies = 0, judged = 0
        for count in 128...2048 {
            let index = count % fixtures.count, f = frequency(midiValues[index]), samples = fixtures[index]
            let result = samples.withUnsafeBufferPointer { probe_pitch_count(dsp,$0.baseAddress!,UInt32(count),rate,-55) }
            let rms = sqrt(samples.prefix(count).reduce(0) { $0 + Double($1)*Double($1) }/Double(count))
            let peak = samples.prefix(count).map { abs(Double($0)) }.max()!
            if !result.rms_db.isFinite || !result.clarity.isFinite || !result.frequency.isFinite ||
               abs(result.rms_db-20*log10(rms)) > 0.001 || abs(result.peak-peak) > 0.000001 { badLevels += 1 }
            if Double(count)/rate >= 2.5/f {
                judged += 1
                if result.frequency <= 0 || result.clarity < 0.90 || abs(1200*log2(result.frequency/f)) > 2 { badFrequencies += 1 }
            }
        }
        check(badLevels == 0,"all 1,921 counts 128...2048 preserve valid-sample RMS/peak at \(rate): \(badLevels) failures")
        check(badFrequencies == 0,"all \(judged) sufficiently long arbitrary counts identify known pitches at \(rate): \(badFrequencies) failures")
        let samples = fixtures[0]
        let full = samples.withUnsafeBufferPointer { probe_pitch(dsp,$0.baseAddress!,rate,-55) }
        let counted = samples.withUnsafeBufferPointer { probe_pitch_count(dsp,$0.baseAddress!,2048,rate,-55) }
        check(full.frequency == counted.frequency && full.clarity == counted.clarity && full.rms_db == counted.rms_db && full.peak == counted.peak,
              "legacy entry equals capacity-count entry at \(rate)")
        let count = Int(ceil(2.5*rate/frequency(40)))
        let exact = samples.withUnsafeBufferPointer { probe_pitch_count(dsp,$0.baseAddress!,UInt32(count),rate,-55) }
        var changedSuffix = samples
        for index in count..<changedSuffix.count { changedSuffix[index] = .nan }
        let suffix = changedSuffix.withUnsafeBufferPointer { probe_pitch_count(dsp,$0.baseAddress!,UInt32(count),rate,-55) }
        check(exact.frequency == suffix.frequency && exact.clarity == suffix.clarity && exact.rms_db == suffix.rms_db && exact.peak == suffix.peak,
              "samples after valid count are not read at \(rate)")
        for invalid in [0,127,2049,UInt32.max] as [UInt32] {
            let result = samples.withUnsafeBufferPointer { probe_pitch_count(dsp,$0.baseAddress!,invalid,rate,-55) }
            check(result.frequency == 0 && result.rms_db == -120,"invalid count \(invalid) rejected")
        }
        let weak = samples.map { $0 * 0.00001 }
        check(weak.withUnsafeBufferPointer { probe_pitch_count(dsp,$0.baseAddress!,UInt32(count),rate,-55).frequency } == 0,
              "valid-count window honors shared gate")
        probe_dsp_destroy(dsp)
    }
    let profiles: [(String,[Double])] = [
        ("fundamental",[1,0.45,0.2]),
        ("strong-second",[0.35,1,0.45,0.2]),
        ("missing-fundamental",[0,1,0.55,0.35,0.2])
    ]
    for cycles in [2.2,2.5] {
        for rate in [44100.0,48000.0] {
            let dsp = probe_dsp_create(2048)!
            for midi in [40,64] {
                let f = frequency(midi), count = Int(ceil(cycles*rate/f))
                for (name,harmonics) in profiles {
                    for attack in [0.0,0.003] {
                        var accepted = 0, wrongMIDI = 0, total = 0, centsErrors: [Double] = []
                        for snr in [Double.infinity,30.0,20.0] {
                            for phaseIndex in 0..<16 {
                                let samples = signal(f:f,rate:rate,count:count,phase:Double(phaseIndex)*2 * .pi/16,
                                                     harmonics:harmonics,attack:attack,snr:snr)
                                let result = samples.withUnsafeBufferPointer { probe_pitch_count(dsp,$0.baseAddress!,UInt32(count),rate,-55) }
                                total += 1
                                if result.frequency > 0 && result.clarity >= 0.90 {
                                    accepted += 1
                                    let cents = abs(1200*log2(result.frequency/f))
                                    centsErrors.append(cents)
                                    if cents > 50 { wrongMIDI += 1 }
                                }
                            }
                        }
                        centsErrors.sort()
                        let p95 = centsErrors.isEmpty ? -1 : centsErrors[Int(Double(centsErrors.count-1)*0.95)]
                        print(String(format:"Count MPM %.1f cycles rate%.0f MIDI%d %@ attack%.0fms: accepted %d/%d, wrong MIDI %d, accepted abs-cents p95 %.3f",cycles,rate,midi,name,attack*1000,accepted,total,wrongMIDI,p95))
                        check(wrongMIDI == 0,"short-window confident octave errors: \(cycles) cycles, \(rate), MIDI\(midi), \(name), attack\(attack)")
                    }
                }
            }
            probe_dsp_destroy(dsp)
        }
    }
    print("Pitch-window checks: \(checks-failures)/\(checks) passed; \(failures) failures; arbitrary-count sweep and synthetic short-cycle stress")
    return (checks,failures)
}
