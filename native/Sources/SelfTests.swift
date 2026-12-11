import Foundation
import Darwin

func runSelfTests() -> Int32 {
    var failures = 0, checks = 0
    func check(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition { failures += 1; print("FAIL: \(message)") }
    }
    func signal(_ frequencies: [Double], count: Int, rate: Double, harmonics: Bool = true) -> [Float] {
        (0..<count).map { i in
            let t = Double(i) / rate
            var sum = 0.0
            for (voice, f) in frequencies.enumerated() {
                let phase = Double(voice) * 0.27
                sum += sin(2 * .pi * f * t + phase)
                if harmonics {
                    sum += 0.45 * sin(4 * .pi * f * t + phase) + 0.22 * sin(6 * .pi * f * t + phase)
                }
            }
            return Float(sum * 0.35 / Double(frequencies.count))
        }
    }
    let guitar: [Double] = [61.7354, 73.4162, 82.4069, 110, 146.8324, 195.9977, 246.9417, 329.6276, 440, 659.2551, 1318.5102]
    for rate in [44100.0, 48000.0] {
        for frequency in [82.4069, 329.6276] {
            let values = (0..<2048).map { Float(0.07 * sin(2 * .pi * frequency * Double($0) / rate + 0.4) + 0.2) }
            let amplitude = values.withUnsafeBufferPointer { probe_tone_amplitude($0.baseAddress!, UInt32(values.count), rate, frequency) }
            check(abs(amplitude - 0.07) < 0.00001, "fundamental fit preserves amplitude despite phase/DC at \(frequency), \(rate)")
            let partials = (0..<2048).map { i -> Float in
                let phase = 2 * Double.pi * frequency * Double(i) / rate
                return Float(0.07 * sin(phase + 0.4) + 0.15 * sin(2 * phase + 0.7) + 0.2)
            }
            let fitted = partials.withUnsafeBufferPointer { probe_tone_amplitude($0.baseAddress!, UInt32(partials.count), rate, frequency) }
            check(abs(fitted - 0.07) < 0.001, "weighted fundamental fit rejects strong second-harmonic leakage at \(frequency), \(rate)")
        }
    }
    for rate in [44100.0, 48000.0] {
        for n in [2048, 4096] {
            let dsp = probe_dsp_create(UInt32(n))!
            for frequency in guitar {
                let x = signal([frequency], count: n, rate: rate)
                let result = x.withUnsafeBufferPointer { probe_pitch(dsp, $0.baseAddress!, rate, -48) }
                let error = result.frequency > 0 ? abs(1200 * log2(result.frequency / frequency)) : .infinity
                check(error < 3, "MPM \(rate) Hz, N=\(n), f=\(frequency): got \(result.frequency), \(error) cents")
                check(result.clarity > 0.90, "clarity for \(frequency)")
            }
            let quiet = [Float](repeating: 0, count: n)
            let silence = quiet.withUnsafeBufferPointer { probe_pitch(dsp, $0.baseAddress!, rate, -48) }
            check(silence.frequency == 0 && silence.rms_db <= -100, "silence gate")
            let dc = [Float](repeating: 0.25, count: n)
            check(dc.withUnsafeBufferPointer { probe_pitch(dsp, $0.baseAddress!, rate, -48).frequency } == 0, "DC rejected")
            var rng: UInt64 = 123
            let noise: [Float] = (0..<n).map { _ in
                rng = rng &* 6364136223846793005 &+ 1
                return Float(Double(rng >> 32) / Double(UInt32.max) - 0.5) * 0.3
            }
            check(noise.withUnsafeBufferPointer { probe_pitch(dsp, $0.baseAddress!, rate, -48).frequency } == 0, "noise rejected")
            let weak = signal([110], count: n, rate: rate).map { $0 * 0.0001 }
            check(weak.withUnsafeBufferPointer { probe_pitch(dsp, $0.baseAddress!, rate, -48).frequency } == 0, "below-gate signal rejected")
            probe_dsp_destroy(dsp)
        }
        let dsp = probe_dsp_create(8192)!
        let chords: [(String, [Double], Int, Int)] = [
            ("E", [82.4069,123.4708,164.8138,207.6523,246.9417,329.6276], 4, 0),
            ("C", [130.8128,164.8138,195.9977,261.6256,329.6276], 0, 0),
            ("Am", [110,164.8138,220,261.6256,329.6276], 9, 1),
            ("G", [97.9989,123.4708,146.8324,195.9977,293.6648,391.9954], 7, 0),
            ("D", [146.8324,220,293.6648,369.9944], 2, 0),
            ("E5", [82.4069,123.4708,164.8138], 4, 2)]
        for (name, frequencies, root, quality) in chords {
            let x = signal(frequencies, count: 8192, rate: rate)
            let result = x.withUnsafeBufferPointer { probe_chord(dsp, $0.baseAddress!, rate, -48) }
            let chroma = withUnsafeBytes(of: result.chroma) { Array($0.bindMemory(to: Double.self)) }
            print("chord \(Int(rate)) \(name): root=\(result.root), quality=\(result.quality), score=\(result.score), margin=\(result.margin), chroma=\(chroma.map { String(format: "%.2f", $0) }.joined(separator: ","))")
            check(result.root == root && result.quality == quality, "synthetic \(name) at \(rate)")
        }
        for frequency in [82.4069, 110, 220, 440] {
            let x = signal([frequency], count: 8192, rate: rate)
            let result = x.withUnsafeBufferPointer { probe_chord(dsp, $0.baseAddress!, rate, -48) }
            check(result.root == -1, "single note must not become a chord: \(frequency), got \(result.root),\(result.quality)")
        }
        probe_dsp_destroy(dsp)
        // Production streaming path must expose chords independently of single pitch,
        // and must clear old chord names when input closes or calibration restarts.
        let streamed = SignalAnalyzer(rate: rate, window: 2048, gateDB: -48, chords: true)
        var streamTime = 100.0
        func feedChordBlock(_ values: [Float]) {
            let timestamps = values.indices.map { streamTime + Double($0) / rate }
            values.withUnsafeBufferPointer { samples in timestamps.withUnsafeBufferPointer { times in
                streamed.feed(samples: samples.baseAddress!, times: times.baseAddress!, count: values.count)
            } }
            streamTime += Double(values.count) / rate
        }
        feedChordBlock(signal([110,164.8138,220,261.6256,329.6276], count: Int(rate * 0.4), rate: rate))
        let streamingChord = streamed.json["chord"] as? [String: Any] ?? [:]
        check(streamingChord["name"] as? String == "Am", "streaming chord appears in frame at \(rate)")
        feedChordBlock([Float](repeating: 0, count: Int(rate * 0.4)))
        check((streamed.json["chord"] as? [String: Any])?["name"] as? String == "—",
              "silence and closed gate clear old chord at \(rate)")
        feedChordBlock(signal([110,164.8138,220,261.6256,329.6276], count: Int(rate * 0.4), rate: rate))
        check((streamed.json["chord"] as? [String: Any])?["name"] as? String == "Am",
              "a new chord returns after silence at \(rate)")
        streamed.configureGate(manual: -48, automatic: true, margin: 10, recalibrate: true)
        check((streamed.json["chord"] as? [String: Any])?["name"] as? String == "—",
              "noise-floor recalibration immediately clears old chord at \(rate)")
    }
    for delay in [-0.037, 0.025] {
        let matcher = LatencyMatcher()
        for k in 0..<8 {
            let t = 100.0 + Double(k) * 0.8
            matcher.add(Onset(time: t + delay, strength: 10), lane: 1)
            matcher.add(Onset(time: t, strength: 10), lane: 0)
            matcher.advance(now: t + 0.4)
        }
        check(matcher.trials.count == 8, "one-to-one trials")
        check(abs((matcher.summary["median_ms"] as? Double ?? 999) - delay * 1000) < 0.001, "signed latency \(delay)")
        matcher.reset()
        check(matcher.trials.isEmpty && matcher.pending[0].isEmpty && matcher.pending[1].isEmpty, "reset")
        matcher.add(Onset(time: 200, strength: 10), lane: 0)
        matcher.add(Onset(time: 200.4, strength: 10), lane: 1)
        matcher.advance(now: 201)
        check(matcher.trials.isEmpty && matcher.unmatched == 2, "unrelated events rejected")
    }
    let availability = LatencyMatcher()
    availability.add(Onset(time: 10, strength: 10, availableTime: 10.003), lane: 0)
    availability.add(Onset(time: 10.002, strength: 10, availableTime: 10.059), lane: 1)
    availability.advance(now: 11)
    check(abs((availability.summary["median_ms"] as? Double ?? 0) - 56) < 0.001,
          "callback availability uses actual callback clock")
    check(abs((availability.summary["sample_median_ms"] as? Double ?? 0) - 2) < 0.001,
          "sample timestamps stay distinct from callback availability")
    // Exercise actual streaming analyzers with different device rates and chunk sizes.
    let matcher = LatencyMatcher()
    for lane in 0..<2 {
        let rate = lane == 0 ? 44100.0 : 48000.0
        let analyzer = SignalAnalyzer(rate: rate, window: 2048, gateDB: -48, chords: false)
        analyzer.onOnset = { matcher.add($0, lane: lane) }
        var pcm: [Float] = [], times: [Double] = []
        for i in 0..<Int(rate * 2.5) {
            let t = Double(i) / rate
            let shifted = t - 0.3 - (lane == 0 ? 0 : 0.025)
            let phase = shifted >= 0 ? shifted.truncatingRemainder(dividingBy: 0.8) : -1
            let v = phase >= 0 && phase < 0.3 ? sin(2 * .pi * 110 * phase) * exp(-phase * 15) * min(1, phase / 0.001) * 0.4 : 0
            pcm.append(Float(v)); times.append(10 + t)
        }
        let chunk = lane == 0 ? 137 : 256
        for start in stride(from: 0, to: pcm.count, by: chunk) {
            pcm.withUnsafeBufferPointer { s in times.withUnsafeBufferPointer { t in
                analyzer.feed(samples: s.baseAddress! + start, times: t.baseAddress! + start,
                              count: min(chunk, pcm.count - start))
            } }
        }
    }
    matcher.advance(now: 14)
    check(matcher.trials.count == 3, "streaming onset count at independent rates: \(matcher.trials.count)")
    let measured = matcher.summary["median_ms"] as? Double ?? 999
    check(abs(measured - 25) < 1.2, "streaming 44.1/48 kHz latency expected 25 ms, got \(measured)")
    // Sixteenth notes at 60 BPM are 250 ms apart, including repeated low E attacks.
    for rate in [44100.0, 48000.0] {
        for frequency in [82.4069, 329.6276] {
            let fast = SignalAnalyzer(rate: rate, window: 2048, gateDB: -48, chords: false)
            var onsets = 0
            var recognized = Set<Int>()
            var decisionTime = 0.0
            fast.decisionClock = { decisionTime }
            fast.onOnset = { _ in onsets += 1 }
            fast.onPitch = { result in
                if result["recognition_measured"] as? Bool == true,
                   let id = result["onset_id"] as? Int,
                   let f = result["frequency"] as? Double, f > 0,
                   abs(1200 * log2(f / frequency)) < 5 { recognized.insert(id) }
            }
            let count = Int(rate * 2.2)
            for offset in stride(from: 0, to: count, by: 128) {
                let block = min(128, count - offset)
                var pcm = [Float](repeating: 0, count: block)
                var times = [Double](repeating: 0, count: block)
                for i in 0..<block {
                    let t = Double(offset + i) / rate
                    times[i] = t
                    if t >= 0.1 && t < 2.1 {
                        let phase = (t - 0.1).truncatingRemainder(dividingBy: 0.25)
                        if phase < 0.18 {
                            pcm[i] = Float(sin(2 * .pi * frequency * phase) * min(1, phase / 0.001) * exp(-phase * 25) * 0.4)
                        }
                    }
                }
                decisionTime = Double(offset + block) / rate + 0.003
                pcm.withUnsafeBufferPointer { s in times.withUnsafeBufferPointer { t in
                    fast.feed(samples: s.baseAddress!, times: t.baseAddress!, count: block)
                } }
            }
            check(onsets == 8, "eight repeated sixteenth-note onsets at \(rate) Hz / \(frequency) Hz: \(onsets)")
            check(recognized.count == 8, "every sixteenth-note attack gets a measured correct pitch: \(recognized.count)")
        }
    }
    // Re-plucking a ringing string need not create silence or a 5x rise in one
    // millisecond. Use overlapping decays, gentle attacks and uneven strength,
    // and require the production stream to identify each actual attack once.
    for rate in [44100.0, 48000.0] {
        func pluckStream(pitches: [Int], interval: Double, attack: Double,
                         overlapping: Bool, varied: Bool, vibrato: Bool = false,
                         amplitude: Double = 0.16) -> ([Double], [Int: Int]) {
            let analyzer = SignalAnalyzer(rate: rate, window: 2048, gateDB: -48, chords: false)
            var onsets: [Double] = []
            var firstRecognition: [Int: Int] = [:]
            var clock = 0.0
            analyzer.decisionClock = { clock }
            analyzer.onOnset = { onsets.append($0.time) }
            analyzer.onPitch = { event in
                if event["recognition_measured"] as? Bool == true,
                   let id = event["onset_id"] as? Int, firstRecognition[id] == nil {
                    firstRecognition[id] = event["midi"] as? Int ?? -1
                }
            }
            let duration = 0.3 + Double(pitches.count) * interval + 0.3
            let total = Int(rate * duration)
            for offset in stride(from: 0, to: total, by: 128) {
                let length = min(128, total - offset)
                var samples = [Float](repeating: 0, count: length)
                var times = [Double](repeating: 0, count: length)
                for i in 0..<length {
                    let time = Double(offset + i) / rate
                    times[i] = 10 + time
                    var value = 0.0
                    for n in pitches.indices {
                        let phase = time - 0.3 - Double(n) * interval
                        guard phase >= 0, overlapping || phase < interval else { continue }
                        let f = 440 * pow(2, Double(pitches[n] - 69) / 12)
                        let strength = varied && n % 3 == 1 ? 0.65 : 1.0
                        let decay = vibrato ? 1.4 : 0.7
                        // Frequency modulation with a nearly constant envelope is
                        // a sustained gesture, not eight new plucks.
                        let angle = 2 * Double.pi * f * phase + (vibrato ? 0.12 * sin(2 * .pi * 5 * phase) : 0)
                        value += amplitude * strength * min(1, phase / attack) * exp(-phase / decay) *
                            (sin(angle) + 0.45 * sin(2 * angle) + 0.2 * sin(3 * angle))
                    }
                    samples[i] = Float(value)
                }
                clock = 10 + Double(offset + length) / rate + 0.003
                samples.withUnsafeBufferPointer { a in times.withUnsafeBufferPointer { b in
                    analyzer.feed(samples: a.baseAddress!, times: b.baseAddress!, count: length)
                } }
            }
            return (onsets, firstRecognition)
        }
        for midi in [40, 64] {
            for interval in [1.0, 0.5] {
                for gentle in [false, true] {
                    let pitches = [Int](repeating: midi, count: 8)
                    let result = pluckStream(pitches: pitches, interval: interval,
                                             attack: gentle ? 0.008 : 0.003,
                                             overlapping: true, varied: gentle)
                    let matches = (0..<8).filter { index in
                        let due = 10.3 + Double(index) * interval
                        return result.0.contains { abs($0 - due) < 0.035 }
                    }.count
                    check(result.0.count == 8 && matches == 8,
                          "ringing-tail plucks at \(Int(rate))Hz MIDI\(midi), \(interval)s, gentle=\(gentle): \(matches)/8, total \(result.0.count)")
                    check(result.1.count == 8 && result.1.values.allSatisfy { $0 == midi },
                          "every ringing-tail attack confirms its correct pitch once at \(Int(rate))Hz MIDI\(midi) interval=\(interval) gentle=\(gentle), got \(result.1)")
                }
            }
            let sustained = pluckStream(pitches: [midi], interval: 3.5, attack: 0.003,
                                         overlapping: true, varied: false, vibrato: true)
            check(sustained.0.count == 1, "sustained vibrating MIDI\(midi) is not retriggered at \(rate)Hz")
        }
        for pitches in [[60,64,60,64,60,64,60,64], [40,45,40,45,40,45,40,45]] {
            let result = pluckStream(pitches: pitches, interval: 0.5, attack: 0.003,
                                     overlapping: false, varied: false)
            check(result.0.count == 8, "eight alternating eighth-note attacks at \(rate)Hz")
            check((0..<8).allSatisfy { result.1[$0 + 1] == pitches[$0] },
                  "first confirmed pitch belongs to the new alternating note")
        }
        let weak = pluckStream(pitches: [64], interval: 1.0, attack: 0.003,
                                overlapping: true, varied: false, amplitude: 0.0001)
        check(weak.0.isEmpty && weak.1.isEmpty, "below-gate input creates neither attacks nor confirmations")
    }
    check(probe_dsp_create(1234) == nil, "invalid FFT size rejected")
    var gateA = NoiseGate(manualDB: -48, automatic: true, marginDB: 10)
    var gateB = NoiseGate(manualDB: -52, automatic: true, marginDB: 8)
    for i in 0..<210 {
        gateA.observe(db: i < 170 ? -65 : -20, voiced: false, duration: 0.01)
        gateB.observe(db: -50, voiced: false, duration: 0.01)
    }
    check(!gateA.calibrating && !gateB.calibrating, "two-second independent noise calibration finishes")
    check(abs(gateA.effectiveDB + 55) < 0.01 && abs(gateB.effectiveDB + 42) < 0.01,
          "independent robust noise floors and per-input margins")
    let oldFloor = gateA.floorDB
    for _ in 0..<500 { gateA.observe(db: -25, voiced: true, duration: 0.01) }
    check(gateA.floorDB == oldFloor, "held musical tone does not become background noise")
    gateA.configure(manualDB: -61, automatic: false, marginDB: 10, recalibrate: false)
    check(gateA.effectiveDB == -61 && gateB.effectiveDB == -42, "manual A gate leaves B unchanged")
    gateA.configure(manualDB: -61, automatic: true, marginDB: 12, recalibrate: true)
    check(gateA.calibrating && !gateB.calibrating, "recalibration only restarts the selected gate")
    var sustainGate = NoiseGate(manualDB: -40)
    sustainGate.observe(db: -43, voiced: true, duration: 0.01)
    check(!sustainGate.isOpen, "quiet input cannot open the gate through its lower close threshold")
    sustainGate.observe(db: -30, voiced: true, duration: 0.01)
    check(sustainGate.isOpen && sustainGate.closingDB == -46, "attack opens gate with six dB close hysteresis")
    for _ in 0..<40 { sustainGate.observe(db: -43, voiced: true, duration: 0.01) }
    check(sustainGate.isOpen, "sustained tail below open threshold remains eligible for analysis")
    for _ in 0..<5 { sustainGate.observe(db: -70, voiced: false, duration: 0.01) }
    check(sustainGate.isOpen, "brief level dip does not close the gate")
    for _ in 0..<10 { sustainGate.observe(db: -70, voiced: false, duration: 0.01) }
    check(!sustainGate.isOpen, "gate closes after its hold interval")
    sustainGate.configure(manualDB: -3, automatic: false, marginDB: 6, recalibrate: false)
    sustainGate.observe(db: -20, voiced: true, duration: 0.02)
    check(!sustainGate.isOpen && sustainGate.effectiveDB == -3, "minus three dBFS is an absolute strict threshold, not gain")
    check(gateB.closingDB > gateB.floorDB && gateB.closingDB < gateB.effectiveDB,
          "automatic close threshold stays above measured background")
    var adaptiveGate = NoiseGate(manualDB: -48, automatic: true, marginDB: 10)
    for _ in 0..<210 { adaptiveGate.observe(db: -70, voiced: false, duration: 0.01) }
    check(abs(adaptiveGate.effectiveDB + 60) < 0.01, "automatic calibration applies its measured threshold")
    for _ in 0..<400 { adaptiveGate.observe(db: -62, voiced: false, duration: 0.01) }
    check(abs(adaptiveGate.floorDB + 62) < 0.2 && !adaptiveGate.isOpen,
          "automatic floor follows an eight dB background rise below the opening line")
    let beforeSpike = adaptiveGate.floorDB
    for _ in 0..<20 { adaptiveGate.observe(db: -20, voiced: false, duration: 0.01) }
    check(adaptiveGate.floorDB == beforeSpike, "a brief noise spike after long silence is not learned")
    for _ in 0..<20 { adaptiveGate.observe(db: -62, voiced: false, duration: 0.01) }
    adaptiveGate.observe(db: -45, voiced: false, duration: 0.01)
    check(adaptiveGate.isOpen, "larger background step exercises the already-open gate")
    for _ in 0..<450 { adaptiveGate.observe(db: -45, voiced: false, duration: 0.01) }
    check(abs(adaptiveGate.floorDB + 45) < 0.2 && !adaptiveGate.isOpen,
          "persistent unvoiced background raises the shared threshold and closes an open gate")
    let protectedFloor = adaptiveGate.floorDB
    for _ in 0..<400 { adaptiveGate.observe(db: -25, voiced: true, duration: 0.01) }
    check(adaptiveGate.floorDB == protectedFloor && adaptiveGate.isOpen,
          "sustained guitar input does not become background after adaptation")
    for _ in 0..<20 { adaptiveGate.observe(db: -20, voiced: false, duration: 0.01) }
    check(adaptiveGate.floorDB == protectedFloor, "brief unvoiced attack cannot raise the floor")
    for _ in 0..<1000 { adaptiveGate.observe(db: -70, voiced: false, duration: 0.01) }
    check(adaptiveGate.effectiveDB < -58 && !adaptiveGate.isOpen, "gate recovers sensitivity when the room quiets down")
    adaptiveGate.configure(manualDB: -50, automatic: false, marginDB: 10, recalibrate: false)
    for _ in 0..<500 { adaptiveGate.observe(db: -60, voiced: false, duration: 0.01) }
    check(adaptiveGate.effectiveDB == -50, "manual gate stays fixed instead of following background")
    for sustainRate in [44100.0, 48000.0] {
        let sustain = SignalAnalyzer(rate: sustainRate, window: 2048, gateDB: -40, chords: false)
        var tailEvents = 0, tailPitches = 0, newHumEvents = 0, rejectedHum = 0, falseSilence = 0
        var currentTime = 0.0
        sustain.decisionClock = { currentTime }
        sustain.onPitch = { result in
            let time = result["sample_host_seconds"] as? Double ?? 0
            let frequency = result["frequency"] as? Double ?? 0
            if time > 0.45 && time < 0.60 {
                tailEvents += 1
                if abs(frequency - 110) < 1 && result["pitch_stable"] as? Bool == true { tailPitches += 1 }
            }
            if time > 0.75 && time < 0.80 {
                newHumEvents += 1
                if frequency == 0 && result["pitch_rejection"] as? String == "below_open_new_note" { rejectedHum += 1 }
            }
            if time > 0.94 && frequency > 0 { falseSilence += 1 }
        }
        let count = Int(sustainRate * 1.15)
        for offset in stride(from: 0, to: count, by: 256) {
            let block = min(256, count - offset)
            var pcm = [Float](repeating: 0, count: block)
            var times = [Double](repeating: 0, count: block)
            for i in 0..<block {
                let t = Double(offset + i) / sustainRate
                times[i] = t
                if t >= 0.1 && t < 0.65 {
                    pcm[i] = Float(sin(2 * .pi * 110 * t) * (t < 0.3 ? 0.08 : 0.01))
                } else if t >= 0.65 && t < 0.85 {
                    pcm[i] = Float(sin(2 * .pi * 60 * t) * 0.01)
                }
            }
            currentTime = Double(offset + block) / sustainRate + 0.003
            pcm.withUnsafeBufferPointer { s in times.withUnsafeBufferPointer { t in
                sustain.feed(samples: s.baseAddress!, times: t.baseAddress!, count: block)
            } }
        }
        check(tailEvents > 10 && tailEvents == tailPitches, "production analyzer keeps a real quieter 110 Hz tail at \(sustainRate)")
        check(newHumEvents > 0 && newHumEvents == rejectedHum, "lower close threshold rejects a different quiet hum at \(sustainRate)")
        check(falseSilence == 0, "hold interval never fabricates a stale pitch in silence at \(sustainRate)")
        check(!sustain.noiseGate.isOpen, "production gate closes after the tail at \(sustainRate)")
    }
    let timing = SignalAnalyzer(rate: 44100, window: 2048, gateDB: -48, chords: false)
    let timingBase = probe_host_seconds()
    var decisionNow = timingBase
    timing.decisionClock = { decisionNow }
    var timingMeasurements: [[String: Any]] = []
    var measuredIDs = Set<Int>()
    timing.onPitch = { result in
        let id = result["onset_id"] as? Int ?? 0
        if result["recognition_measured"] as? Bool == true && !measuredIDs.contains(id) {
            measuredIDs.insert(id); timingMeasurements.append(result)
        }
    }
    let timingCount = Int(44100 * 0.95)
    for offset in stride(from: 0, to: timingCount, by: 256) {
        let count = min(256, timingCount - offset)
        var pcm = [Float](repeating: 0, count: count)
        var times = [Double](repeating: 0, count: count)
        let blockAvailable = timingBase + Double(offset + count - 1) / 44100 + 0.004
        let availability = [Double](repeating: blockAvailable, count: count)
        decisionNow = blockAvailable + 0.003
        for i in 0..<count {
            let t = Double(offset + i) / 44100
            let phase = t - 0.3
            if phase >= 0 && phase < 0.35 {
                pcm[i] = Float(sin(2 * .pi * 110 * phase) * min(1, phase / 0.001) * 0.4)
            }
            times[i] = timingBase + t
        }
        pcm.withUnsafeBufferPointer { s in times.withUnsafeBufferPointer { t in availability.withUnsafeBufferPointer { a in
            timing.feed(samples: s.baseAddress!, times: t.baseAddress!, count: count, availableTimes: a.baseAddress!)
        } } }
    }
    check(timingMeasurements.count == 1, "one recognition-latency measurement per real onset")
    if let event = timingMeasurements.first {
        let latency = event["recognition_latency_ms"] as? Double ?? -1
        let sampleLatency = event["sample_to_recognition_ms"] as? Double ?? -1
        check(latency >= 10 && latency < 70, "streaming onset-to-decision includes evidence and worker wait: \(latency)")
        check(sampleLatency > latency, "sample timing remains separate from app-availability timing")
        check(abs((event["recognition_host_seconds"] as? Double ?? 0) -
                  (event["onset_available_host_seconds"] as? Double ?? 0) - latency / 1000) < 1e-6,
              "recognition latency uses one monotonic clock")
    }
    let previousCounts = timing.recognitionTimes.count
    timing.configureGate(manual: -48, automatic: false, margin: 10, recalibrate: false)
    check(timing.recognitionTimes.count == previousCounts, "unchanged gate does not reset another lane's measurements")
    timing.configureGate(manual: -60, automatic: false, margin: 10, recalibrate: false)
    check(timing.recognitionTimes.isEmpty, "changed gate starts fresh recognition statistics")
    // Exercise production transport with a full-sized session, not just small demo packets.
    let receiver = socket(AF_INET, SOCK_DGRAM, 0)
    if receiver >= 0 {
        defer { close(receiver) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(receiver, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(receiver, $0, &length) }
        }
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        _ = setsockopt(receiver, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        if bound == 0, let transport = try? LocalTransport(clientPort: UInt16(bigEndian: address.sin_port), token: "test-local-token-12345") {
            let payload = String(repeating: "full-session;", count: 4000)
            check(transport.send(["type": "test", "payload": payload]), "send 52 KB production UDP datagram")
            var bytes = [UInt8](repeating: 0, count: 65536)
            let received = recv(receiver, &bytes, bytes.count, 0)
            var decoded: [String: Any] = [:]
            if received > 0 {
                decoded = (try? JSONSerialization.jsonObject(with: Data(bytes.prefix(received)))) as? [String: Any] ?? [:]
            }
            check(decoded["payload"] as? String == payload, "large telemetry datagram received intact")
            do {
                let folder = "/private/tmp/guitar-recording-path-\(UUID().uuidString)"
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(atPath: folder) }
                let first = folder + "/転がる岩、君に朝が降る.wav"
                let alias = String(first.dropFirst("/private".count)).decomposedStringWithCanonicalMapping
                func samePathBytes(_ value: Any?, _ expected: String) -> Bool {
                    (value as? String)?.utf8.elementsEqual(expected.utf8) ?? false
                }
                let beforeCreation = DiagnosticRecording.canonicalPath(first)
                check(beforeCreation == DiagnosticRecording.canonicalPath(alias), "missing take aliases share a canonical parent")
                let server = try AudioServerProcess(port: UInt16(bigEndian: address.sin_port),
                                                   token: "test-path-token-12345", parent: getpid())
                server.demoAnalyzers = [SignalAnalyzer(rate: 44100, window: 2048, gateDB: -48, chords: false)]
                server.command(["command": "record_start", "request_id": 1, "path": first])
                let firstWriter = server.recording
                check(firstWriter != nil && samePathBytes(server.replies[1]?["wav_path"], first),
                      "record start preserves the requested Unicode bytes in its acknowledgement")
                check(firstWriter?.pathIdentity == beforeCreation && beforeCreation == DiagnosticRecording.canonicalPath(alias),
                      "canonical take identity is stable before and after creation")
                server.sessionID = "mode-switch-recording"
                let originalAnalyzer = server.demoAnalyzers[0]
                server.command(["command": "set_analysis_modes", "request_id": 100,
                                "chords": true, "tuning": true])
                check(server.replies[100]?["type"] as? String == "analysis_modes_updated" &&
                      originalAnalyzer.chordsEnabled && originalAnalyzer.tuningEnabled,
                      "production mode command updates the active analyzer and acknowledges it")
                check(server.recording === firstWriter && server.demoAnalyzers[0] === originalAnalyzer &&
                      server.sessionID == "mode-switch-recording" && server.activeConfig["tuning"] as? Bool == true,
                      "mode command preserves the recording, analyzer and session identity")
                originalAnalyzer.tuningFrames = 256
                server.command(["command": "set_analysis_modes", "request_id": 100,
                                "chords": true, "tuning": true])
                check(originalAnalyzer.tuningFrames == 256,
                      "retried mode command is idempotent and does not reset analysis")
                server.command(["command": "set_analysis_modes", "request_id": 101,
                                "chords": false, "tuning": false])
                check(!originalAnalyzer.chordsEnabled && !originalAnalyzer.tuningEnabled &&
                      server.recording === firstWriter,
                      "leaving auxiliary analysis keeps the active recording")
                server.command(["command": "set_analysis_modes", "request_id": 102, "tuning": true])
                check(server.replies[102]?["type"] as? String == "error" && !originalAnalyzer.tuningEnabled,
                      "an incomplete mode command cannot partially change the analyzer")
                let originalOnset = originalAnalyzer.onsetID, originalTotal = originalAnalyzer.total
                server.command(["command": "set_analysis_modes", "request_id": 103,
                                "chords": false, "tuning": false, "extended_guitar": true])
                check(server.replies[103]?["extended_guitar"] as? Bool == true && originalAnalyzer.extendedGuitarEnabled &&
                      server.recording === firstWriter && server.sessionID == "mode-switch-recording" &&
                      originalAnalyzer.onsetID == originalOnset && originalAnalyzer.total == originalTotal,
                      "GP range command preserves the actual recording/session/sample/attack identities")
                server.command(["command": "set_analysis_modes", "request_id": 104,
                                "chords": true, "tuning": false])
                check(originalAnalyzer.extendedGuitarEnabled && server.replies[104]?["extended_guitar"] as? Bool == true,
                      "legacy mode message without range field preserves the active GP range")
                server.command(["command": "set_analysis_modes", "request_id": 105,
                                "chords": false, "tuning": false, "extended_guitar": false])
                check(!originalAnalyzer.extendedGuitarEnabled && server.activeConfig["extended_guitar"] as? Bool == false,
                      "explicit ordinary-mode command restores the legacy recognition range")
                server.command(["command": "set_analysis_modes", "request_id": 106,
                                "chords": true, "tuning": false, "extended_guitar": "yes"])
                check(server.replies[106]?["type"] as? String == "error" && !originalAnalyzer.chordsEnabled,
                      "invalid range fields cannot partially change the active mode")
                let foreign = folder + "/foreign.wav"
                server.command(["command": "record_stop", "request_id": 2, "path": foreign])
                check(server.replies[2]?["ok"] as? Bool == false && server.recording === firstWriter,
                      "a different real take cannot stop the active writer")
                server.command(["command": "record_stop", "request_id": 3, "path": alias, "reason": "alias_test"])
                check(server.recording == nil && server.replies[3]?["finalized"] as? Bool == true &&
                      samePathBytes(server.replies[3]?["wav_path"], first),
                      "a normalized /tmp alias finalizes a /private/tmp take and keeps its requested Unicode bytes")
                let finishedBytes = try Data(contentsOf: URL(fileURLWithPath: first))
                server.command(["command": "record_stop", "request_id": 4, "path": alias])
                let repeatedBytes = try Data(contentsOf: URL(fileURLWithPath: first))
                check(server.replies[4]?["ok"] as? Bool == true && repeatedBytes == finishedBytes,
                      "repeated alias stop is idempotent and preserves the original WAV")
                let second = String(folder.dropFirst("/private".count)) + "/second.wav"
                server.command(["command": "record_start", "request_id": 5, "path": second])
                let secondWriter = server.recording
                check(secondWriter != nil && server.replies[5]?["wav_path"] as? String == second,
                      "a /tmp start also preserves its requested path")
                server.command(["command": "record_stop", "request_id": 6, "path": first])
                check(server.replies[6]?["ok"] as? Bool == false && server.recording === secondWriter,
                      "an old real take cannot stop a newer active writer")
                server.command(["command": "record_stop", "request_id": 7, "path": folder + "/second.wav"])
                check(server.recording == nil && server.replies[7]?["finalized"] as? Bool == true &&
                      server.replies[7]?["wav_path"] as? String == second,
                      "/private/tmp stop finalizes a /tmp take without changing its acknowledgement path")

                let audioFolder = folder + "/audio-only"
                try FileManager.default.createDirectory(atPath: audioFolder, withIntermediateDirectories: false)
                let audioPath = audioFolder + "/take-001.wav"
                server.command(["command": "record_audio_only", "request_id": 8, "path": audioPath])
                check(server.replies[8]?["ok"] as? Bool == true && server.replies[8]?["active"] as? Bool == true &&
                      server.replies[8]?["audio_only"] as? Bool == true && server.replies[8]?["events_path"] == nil,
                      "player recording acknowledges WAV-only capture")
                var constructedEvent = false
                func diagnosticEvent() -> [String: Any] {
                    constructedEvent = true
                    return ["type": "pitch"]
                }
                server.recordEvent(diagnosticEvent(), index: 0)
                check(!constructedEvent, "player recording skips diagnostic event generation")
                let samples: [Float] = [0.25, -0.5, 0.0]
                let times = samples.indices.map { 1.0 + Double($0) / 44100.0 }
                try samples.withUnsafeBufferPointer { pcm in
                    try times.withUnsafeBufferPointer { clock in
                        try server.recording?.append(samples: pcm.baseAddress!, times: clock.baseAddress!,
                                                     availableTimes: nil, count: pcm.count)
                    }
                }
                server.command(["command": "record_stop", "request_id": 9, "path": audioPath])
                let saved = server.replies[9]
                check(saved?["ok"] as? Bool == true && saved?["finalized"] as? Bool == true &&
                      saved?["audio_only"] as? Bool == true && saved?["frames"] as? UInt64 == UInt64(samples.count) &&
                      saved?["diagnostics"] == nil, "player recording reports successful finalization without diagnostics")
                let wav = try Data(contentsOf: URL(fileURLWithPath: audioPath))
                let pcm = samples.withUnsafeBufferPointer { Data(buffer: $0) }
                let dataChunk = Data("data".utf8) + Data([12, 0, 0, 0]) + pcm
                let entries = try FileManager.default.contentsOfDirectory(atPath: audioFolder)
                check(wav.starts(with: "RIFF".utf8) && Data(wav.dropFirst(48)) == dataChunk &&
                      entries == ["take-001.wav"], "player take contains exact PCM and no sidecars")
                server.command(["command": "record_audio_only", "request_id": 10, "path": audioPath])
                let unchanged = try Data(contentsOf: URL(fileURLWithPath: audioPath))
                check(server.replies[10]?["ok"] as? Bool == false && unchanged == wav,
                      "a new player start cannot overwrite the finalized WAV")
            } catch { check(false, "production recording path identity: \(error)") }
        } else { check(false, "loopback transport creation") }
    } else { check(false, "loopback receiver creation") }
    let onsetSuite = runOnsetDetectorTests()
    checks += onsetSuite.checks; failures += onsetSuite.failures
    let polySuite = runPolyphonyTests()
    checks += polySuite.checks; failures += polySuite.failures
    let windowSuite = runPitchWindowTests()
    checks += windowSuite.checks; failures += windowSuite.failures
    let streamingSuite = runStreamingPitchTests()
    checks += streamingSuite.checks; failures += streamingSuite.failures
    let tuningSuite = runTuningTests()
    checks += tuningSuite.checks; failures += tuningSuite.failures
    let modeSuite = runAnalysisModeTests()
    checks += modeSuite.checks; failures += modeSuite.failures
    let extendedSuite = runExtendedGuitarTests()
    checks += extendedSuite.checks; failures += extendedSuite.failures
    let chordPacketSuite = runGuitarChordPacketTests()
    checks += chordPacketSuite.checks; failures += chordPacketSuite.failures
    let bench = probe_dsp_create(2048)!
    let pcm = signal([82.4069], count: 2048, rate: 44100)
    let start = probe_host_seconds()
    pcm.withUnsafeBufferPointer { s in for _ in 0..<1000 { _ = probe_pitch(bench, s.baseAddress!, 44100, -48) } }
    let elapsed = (probe_host_seconds() - start) * 1000 / 1000
    probe_dsp_destroy(bench)
    print(String(format: "MPM 2048 mean DSP time: %.4f ms (1000 windows; excludes capture and UI)", elapsed))
    print("\(checks - failures)/\(checks) checks passed; \(failures) failures.")
    return failures == 0 ? 0 : 1
}
