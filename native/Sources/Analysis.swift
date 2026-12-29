import Foundation

let pitchNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

final class LatencyMatcher {
    var pending: [[Onset]] = [[], []]
    var trials: [[String: Double]] = []
    var unmatched = 0
    let maxLag = 0.20

    func add(_ onset: Onset, lane: Int) { pending[lane].append(onset) }

    func advance(now: Double) {
        // Wait for BOTH possible signs before pairing; one-to-one, mutual nearest.
        while let oldest = ([pending[0].first, pending[1].first].compactMap { $0 }).min(by: { $0.time < $1.time }),
              now - oldest.time > maxLag + 0.08 {
            let lane = pending[0].first?.time == oldest.time ? 0 : 1
            let other = 1 - lane
            let candidates = pending[other].enumerated().filter { abs($0.element.time - oldest.time) <= maxLag }
            guard let match = candidates.min(by: { abs($0.element.time - oldest.time) < abs($1.element.time - oldest.time) }) else {
                pending[lane].removeFirst(); unmatched += 1; continue
            }
            let reverse = pending[lane].enumerated().min {
                abs($0.element.time - match.element.time) < abs($1.element.time - match.element.time)
            }
            guard reverse?.offset == 0 else {
                pending[lane].removeFirst(); unmatched += 1; continue
            }
            let a = lane == 0 ? oldest : match.element
            let b = lane == 1 ? oldest : match.element
            trials.append(["a_time": a.time, "b_time": b.time,
                           "a_available_time": a.availableTime, "b_available_time": b.availableTime,
                           "delta_ms": (b.availableTime - a.availableTime) * 1000,
                           "sample_delta_ms": (b.time - a.time) * 1000,
                           "strength": min(a.strength, b.strength)])
            if trials.count > 200 { trials.removeFirst() }
            pending[lane].removeFirst(); pending[other].remove(at: match.offset)
        }
    }

    func reset() { pending = [[], []]; trials = []; unmatched = 0 }

    var summary: [String: Any] {
        let values = trials.compactMap { $0["delta_ms"] }.sorted()
        guard !values.isEmpty else { return ["count": 0, "unmatched": unmatched] }
        let median = percentile(values, 0.5)
        let deviations = values.map { abs($0 - median) }.sorted()
        let sampleValues = trials.compactMap { $0["sample_delta_ms"] }.sorted()
        return ["count": values.count, "latest_ms": trials.last!["delta_ms"]!, "median_ms": median,
                "p05_ms": percentile(values, 0.05), "p95_ms": percentile(values, 0.95),
                "mad_ms": percentile(deviations, 0.5), "unmatched": unmatched,
                "sample_median_ms": percentile(sampleValues, 0.5),
                "method": "callback_availability_and_timestamped_onset_1ms", "trials": trials]
    }
}

func percentile(_ sorted: [Double], _ q: Double) -> Double {
    guard !sorted.isEmpty else { return 0 }
    let position = Double(sorted.count - 1) * q
    let lower = Int(position), upper = min(sorted.count - 1, Int(ceil(position)))
    return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
}

// MPM keeps precise monophonic tuning; short fresh-attack windows remove old
// ringing samples. Sparse spectral voices independently track simultaneous notes.
final class SignalAnalyzer {
    let rate: Double
    let window: Int
    let hop = 256
    let correctionHorizon = 0.080
    let polyphonicAttackHorizon = 0.160
    let pitchDSP: OpaquePointer
    var tuningDSP: OpaquePointer?
    var tuningEnabled: Bool
    let tuningWindow = 8192
    var tuningFrames = 0, tuningMIDI = -1, tuningStableFrames = 0
    var tuningCents = 0.0
    var tuning: [String: Any] = ["stable": false]
    let attackSizes = [512, 1024, 2048]
    let attackDSPs: [OpaquePointer]
    let fastPolyDSP: OpaquePointer
    let polyDSP: OpaquePointer
    var noiseGate: NoiseGate
    var gateDB: Double { noiseGate.effectiveDB }
    var chordsEnabled: Bool
    private static let silentSpectrum = [Double](repeating: 0, count: Int(PROBE_INPUT_BANDS))
    private var inputBins = [Int32](repeating: 0, count: Int(PROBE_LINE_CAPACITY))
    private let lineSpectrum = probe_line_create()
    var inputBinsEnabled = false
    var inputWaveformEnabled = false
    var inputDisplayEnabled = false
    var extendedGuitarEnabled: Bool
    // Read once per analyzer, outside the audio/analysis hot path.
    let protectedRefitEnabled = true
    let earlyPolyConfirmEnabled = true
    var midiMinimum: Int { extendedGuitarEnabled ? 24 : 40 }
    var candidateCount: Int { extendedGuitarEnabled ? 77 : 49 }
    func containsPolyMIDI(_ midi: Int) -> Bool { midi >= midiMinimum && midi < midiMinimum + candidateCount }
    var ring = [Float](repeating: 0, count: 16384)
    var sampleTimes = [Double](repeating: 0, count: 16384)
    var sampleAvailableTimes = [Double](repeating: 0, count: 16384)
    var causalPitchMIDI = -1, causalPitchFrames = 0
    var causalEpoch = 0
    var causalPitchCents = 0.0
    let recoveryOffsets = Array(stride(from: 0, through: 120, by: 8))
    var recoveryAmplitudes = [Double](repeating: 0, count: 16)
    var lastOnsetMethod = "none"
    var scratch = [Float](repeating: 0, count: 16384)
    var cursor = 0, total = 0, sincePitch = 0
    var onset = OnsetDetector()
    var latest: [String: Any] = [:]
    var chord: [String: Any] = ["name": "—", "score": 0.0, "chroma": [Double](repeating: 0, count: 12)]
    var lastTime = Double.nan
    var discontinuities = 0
    var lastDetectedOnset = Double.nan, lastOnsetAvailable = Double.nan
    var onsetID = 0
    private var voicing: OpaquePointer?
    private var jointDyad: OpaquePointer?
    private var freshDyad: OpaquePointer?
    private var trebleScore: OpaquePointer?
    var recognitionLatency = -1.0, sampleToRecognition = -1.0, recognitionHost = 0.0
    var firstRecognitionHost = 0.0, recognitionRevision = 0, recognitionMIDI = -1
    var recognitionTimes: [Double] = []
    var recognitionIDs: [Int] = []
    var decisionClock: () -> Double = probe_host_seconds
    var awaitingPitch = false
    var pitchAfterOnset = 0.0
    var validPitchFrames = 0, lastPitchMIDI = -1, gateNoteMIDI = -1
    var onOnset: ((Onset) -> Void)?
    var onPitch: (([String: Any]) -> Void)?
    var fastPoly: ProbePoly = ProbePoly()
    var fastObservedHost = 0.0, fastSourceEndFrame = 0
    var slidePairSpan = 0
    private var currentSlidePair: ProbeSlidePair?
    var fastLevels = [Double](repeating: -120, count: 49)
    var attackBaseline = [Double](repeating: -120, count: 49)
    var foregroundMIDI = -1, foregroundFrames = 0, previousForeground = -1
    var preAttackMIDI = -1
    var periodicAttackMIDI = -1
    var attackNotes: [Int] = []
    var componentGrowthFrames = [Int](repeating: 0, count: 49)
    var longGrowthFrames = [Int](repeating: 0, count: 49)
    var longLevels = [Double](repeating: -120, count: 49)
    var longAttackBaseline = [Double](repeating: -120, count: 49)
    var attackedComponents: Set<Int> = []
    var polyNotes: [[String: Any]] = []
    // Direct-partial additions never belong to core pitch/attack decisions.
    var recoveredOutputNotes: [[String: Any]] = []
    var polyFrames = [Int](repeating: 0, count: 49)
    var activeMIDIs: [Int] = []
    var pitchCounter = 0
    var polyDSPMilliseconds = 0.0, fastDSPMilliseconds = 0.0
    var actualPitchWindow = 0
    struct AttackEvidence {
        var onsetID: Int, midi: Int
        var levelDB = -120.0, amplitude = 0.0, peakLevelDB = -120.0, peakAmplitude = 0.0
        var confidence = 0.0, firstObserved = 0.0, lastObserved = 0.0, windowMS = 0.0, supportMS = 0.0
        var harmonicSupport: UInt32 = 0, flags: UInt32 = 0
        var growthHops = 0, lastGrowth = 0.0
        var spectralSupportHops = 0
        var fundamentalGrowth = false
        var actualPartialSupport = false, spectralPeak = false
    }
    var attackEvidence: [Int: AttackEvidence] = [:]
    var partialEvidence: [Int: AttackEvidence] = [:]
    var partialBaseline = [Double](repeating: .nan, count: 49)
    var partialOnsetFrame = -1
    var evidenceObservedUntil = 0.0, highAttackFrequency = 0.0
    var fastMotionFrequency = 0.0, fastMotionTime = -Double.infinity
    var polyphonicAttack = false
    var analysisProfile = "balanced"
    var technique = PortableTechniqueDetector()
    var techniqueFedTotal = 0
    var causalModel: OpaquePointer?
    private var scoreTracker: OpaquePointer?
    private var strictPointsActive = false
    private var scoreEpoch = 0, scoreFed = 0, scoreRevision = 0
    private var scoreObserver: (([String: Any]) -> Void)?
    private var publicOnsetObserver: (([String: Any]) -> Void)?
    private let lowLegatoStream: OpaquePointer?
    var lowLegatoWitnessEnabled: Bool { lowLegatoStream != nil }
    private var lowLegatoEpoch = 1
    private var lowLegatoFedTotal = 0
    private var lastLegatoCaptureFrame: UInt64?
    private let phaseLegato: OpaquePointer?
    var phaseLegatoWitnessEnabled: Bool { phaseLegato != nil }
    private var bendPair: OpaquePointer?
    private var bendPairRevision: Int32 = 0
    private(set) var bendPairArmed = false
    private struct LowLegatoFrame {
        let begin: Double
        let end: Double
        let value: LowLegatoObservation
    }
    private var lowLegatoFrames: [LowLegatoFrame] = []
    private var guitarBank: OpaquePointer?
    private var bankThreshold = 1.0, bankEpoch = 0, bankFedTotal = 0
    private var bankObserver: ((Int, Double, Double, Double, Double) -> Void)?
    var modelEpoch = 0, modelFedTotal = 0, modelEndTotal = 0
    var modelRows: UInt64 = 0
    var modelGridEndFrame = 0.0
    var modelSourceHost = Double.nan
    var modelSilent = true
    var modelLogits = [Float](repeating: -120, count: 88)
    var modelPositiveRows = [Int](repeating: 0, count: 88)
    var modelNegativeRows = [Int](repeating: 0, count: 88)
    var attackModelRows = [Int](repeating: 0, count: 88)
    var modelRejectedMIDIs: [Int] = []
    var modelRawFirstSeen = [Double](repeating: .nan, count: 49)
    var rawPolyFrames = [Int](repeating: 0, count: 49)
    var stableSupportFrames = [Int](repeating: 0, count: 49)
    var outputReliability = GGVoiceReliability()
    var outputSuppressedMIDIs: Set<Int> = []
    private var vibration = GGVibrationState()
    private let verifyVibration = true
    static let emptyModelRefinement: [String: Any] = ["applied": false, "coverage_used": false, "coverage_method": "none", "raw_fit": 0.0, "fit": -1.0, "raw_coverage": -1.0, "coverage": -1.0, "source_host_seconds": 0.0, "window_ms": 0.0, "prior_midis": [Int](), "veto_midi": -1]
    var modelRefinement = SignalAnalyzer.emptyModelRefinement


    // At 60 ms minimum onset spacing only two preceding attacks can remain
    // inside the unchanged 160 ms confirmation horizon. The candidate set is
    // closed when superseded; later voices cannot join the earlier attack.
    struct PendingAttack {
        var onsetID: Int, revision: Int, primary: Int
        var onset: Double, available: Double, firstRecognition: Double
        var recognitionHost: Double, pitchAfterOnset: Double
        var method: String
        var eligible: Set<Int>, attacked: Set<Int>
        var baseline: [Double]
        var evidence: [Int: AttackEvidence], observedUntil: Double
        var partialEvidence: [Int: AttackEvidence]
        var explanatoryMIDIs: [Int]
        var technique: [String: Any], profile: String
        var modelSupported: Set<Int>
        var sharedQualified: Set<Int>
        var modelBase: Int
        var modelSnapshot: [String: Any]
        var changed = false, emitted = false
    }
    var pendingAttacks: [PendingAttack] = []

    init(rate: Double, window: Int, gateDB: Double, chords: Bool,
         automaticGate: Bool = false, gateMargin: Double = 10, tuning: Bool = false, extendedGuitar: Bool = false,
         lowLegatoWitness: Bool = false, phaseLegatoWitness: Bool = false) {
        self.rate = rate; self.window = window; chordsEnabled = chords; tuningEnabled = tuning
        extendedGuitarEnabled = extendedGuitar
        if phaseLegatoWitness, let captureRate = UInt32(exactly: rate) {
            phaseLegato = phase_harmonic_create(captureRate)
        } else {
            phaseLegato = nil
        }
        technique_detector_init(&technique, rate)
        noiseGate = NoiseGate(manualDB: gateDB, automatic: automaticGate, marginDB: gateMargin)
        pitchDSP = probe_dsp_create(UInt32(window))!
        tuningDSP = tuning ? probe_dsp_create(8192)! : nil
        attackDSPs = attackSizes.map { probe_dsp_create(UInt32($0))! }
        fastPolyDSP = probe_dsp_create(2048)!
        polyDSP = probe_dsp_create(4096)!
        causalModel = causal_pitch_tracker_create(rate)
        if lowLegatoWitness, let captureRate = UInt32(exactly: rate) {
            lowLegatoStream = low_legato_stream_create(captureRate)
            if lowLegatoStream != nil {
                // The witness emits at most once per 5 ms, including at 8 kHz.
                lowLegatoFrames.reserveCapacity(Int(ceil(Double(hop) * 200 / rate)))
            }
        } else {
            lowLegatoStream = nil
        }
        for dsp in [pitchDSP, fastPolyDSP, polyDSP] + attackDSPs { probe_dsp_set_extended_guitar(dsp, extendedGuitar) }
        if let dsp = tuningDSP { probe_dsp_set_extended_guitar(dsp, extendedGuitar) }
        probe_poly_prepare(fastPolyDSP, rate); probe_poly_prepare(polyDSP, rate)
        if extendedGuitar { clearSpectralEvidence() }
    }

    deinit {
        score_point_destroy(scoreTracker)
        acoustic_voicing_destroy(voicing)
        joint_dyad_destroy(jointDyad)
        fresh_dyad_destroy(freshDyad)
        treble_score_destroy(trebleScore)
        guitar_attack_bank_destroy(guitarBank)
        low_legato_stream_destroy(lowLegatoStream)
        phase_harmonic_destroy(phaseLegato)
        bend_pair_destroy(bendPair)
        causal_pitch_tracker_destroy(causalModel)
        probe_line_destroy(lineSpectrum)
        probe_dsp_destroy(pitchDSP)
        if let dsp = tuningDSP { probe_dsp_destroy(dsp) }
        for dsp in attackDSPs { probe_dsp_destroy(dsp) }
        probe_dsp_destroy(fastPolyDSP); probe_dsp_destroy(polyDSP)
    }

    func resetCausalModel(at frame: Int) {
        causal_pitch_tracker_reset(causalModel)
        modelEpoch = frame; modelFedTotal = frame; modelEndTotal = frame; modelRows = 0; modelGridEndFrame = 0; modelSourceHost = .nan; modelSilent = true
        modelLogits = [Float](repeating: -120, count: 88)
        modelPositiveRows = [Int](repeating: 0, count: 88); modelNegativeRows = modelPositiveRows; attackModelRows = modelPositiveRows
        modelRejectedMIDIs = []
        modelRawFirstSeen = [Double](repeating: .nan, count: candidateCount)
        modelRefinement = Self.emptyModelRefinement
        latest["causal_model"] = causalModelSnapshot(time: .nan)
    }

    private func resetScoreHistory() {
        score_point_reset(scoreTracker)
        acoustic_voicing_reset(voicing, UInt64(total))
        joint_dyad_reset(jointDyad, UInt64(total))
        fresh_dyad_reset(freshDyad, UInt64(total))
        treble_score_reset(trebleScore, UInt64(total))
        scoreEpoch = total
        scoreFed = total
    }

    private func feedScorePoints(publish: Bool = true) {
        guard let tracker = scoreTracker else { return }
        while scoreFed < total {
            let offset = scoreFed % ring.count
            let n = min(256, total - scoreFed, ring.count - offset)
            var evidence = ScorePointEvidence()
            let emitted = ring.withUnsafeBufferPointer { pcm in
                score_point_feed(tracker, pcm.baseAddress! + offset, Int32(n),
                                 publish && noiseGate.isOpen && !noiseGate.calibrating, &evidence)
            }
            scoreFed += n
            guard publish, emitted, let observer = scoreObserver else { continue }
            let observed = scoreEpoch + Int(evidence.last_frame)
            let origin = observed - Int(evidence.age_frames)
            guard origin >= scoreEpoch, origin <= observed, observed < total, total - origin <= ring.count else { continue }
            observer(["revision": scoreRevision, "discontinuities": discontinuities,
                     "onset_host_seconds": sampleTimes[origin % ring.count],
                     "sample_host_seconds": sampleTimes[observed % ring.count],
                     "available_host_seconds": sampleAvailableTimes[observed % ring.count],
                     "decision_host_seconds": probe_host_seconds(),
                     "matched": Int(evidence.matched), "points": Int(evidence.points),
                     "coverage": Double(evidence.coverage), "strength": Double(evidence.strength),
                     "competing": Double(evidence.competing), "attack": Double(evidence.attack),
                     "fraction": Double(evidence.fraction),
                     "reference_similarity": Double(evidence.reference_similarity), "used": evidence.used])
        }
    }

    private func publishVoicing() {
        guard let voicing = voicing, let observer = scoreObserver else { return }
        var hit = AcousticVoicingHit()
        let found = ring.withUnsafeBufferPointer { pcm in
            acoustic_voicing_poll_game(voicing, pcm.baseAddress!, Int32(pcm.count), UInt64(total),
                                  noiseGate.isOpen && !noiseGate.calibrating, &hit)
        }
        if found {
            let path: String
            switch acoustic_voicing_last_route(voicing) {
            case 5: path = "recovered_dyad"
            case 4: path = "harmonic_attack"
            case 3: path = "single_change"
            case 2: path = "voicing_change"
            default: path = hit.onset_id == 0 ? "spectral_repick" : "acoustic_soft"
            }
            publishVoicingHit(hit, path, observer)
        }
        if let freshDyad = freshDyad, ring.withUnsafeBufferPointer({ pcm in
            fresh_dyad_poll(freshDyad, pcm.baseAddress!, Int32(pcm.count), UInt64(total), noiseGate.isOpen && !noiseGate.calibrating, &hit)
        }) { publishVoicingHit(hit, "fresh_dyad", observer) }
        if let trebleScore = trebleScore, ring.withUnsafeBufferPointer({ pcm in
            treble_score_poll(trebleScore, pcm.baseAddress!, Int32(pcm.count), UInt64(total), noiseGate.isOpen && !noiseGate.calibrating, &hit)
        }) { publishVoicingHit(hit, "treble_single", observer) }
    }

    private func publishVoicingHit(_ hit: AcousticVoicingHit, _ path: String, _ observer: ([String: Any]) -> Void) {
        var hit = hit
        let last = Int(hit.last_frame) % ring.count
        let count = Int(hit.count)
        let midis = withUnsafeBytes(of: &hit.midis) { Array($0.bindMemory(to: Int32.self).prefix(count)) }
        observer(["revision": scoreRevision, "discontinuities": discontinuities, "recognition_path": path,
                  "used": true, "wave_score": Double(hit.score), "onset_id": Int(hit.onset_id), "midis": midis,
                  "onset_host_seconds": sampleTimes[Int(hit.origin) % ring.count],
                  "sample_host_seconds": sampleTimes[last], "available_host_seconds": sampleAvailableTimes[last],
                  "decision_host_seconds": decisionClock()])
    }

    private func publishJointDyad() {
        guard let detector = jointDyad, let observer = scoreObserver else { return }
        var hit = JointDyadHit()
        let found = ring.withUnsafeBufferPointer { pcm in
            joint_dyad_poll(detector, pcm.baseAddress!, Int32(pcm.count), UInt64(total),
                            noiseGate.isOpen && !noiseGate.calibrating, &hit)
        }
        guard found else { return }
        let last = Int(hit.last_frame) % ring.count
        observer(["revision": scoreRevision, "discontinuities": discontinuities, "recognition_path": "joint_dyad",
                  "used": true, "joint_score": Double(hit.joint_score), "joint_raw": Double(hit.raw_score),
                  "window_ms": Int(hit.window_ms), "onset_id": Int(hit.onset_id),
                  "onset_host_seconds": sampleTimes[Int(hit.origin) % ring.count],
                  "sample_host_seconds": sampleTimes[last], "available_host_seconds": sampleAvailableTimes[last],
                  "decision_host_seconds": decisionClock()])
    }

    func setScorePoints(_ midis: [Int32], revision: Int, rootPC: Int32 = -1, upperStringExpert: Bool = false,
                        observer: @escaping ([String: Any]) -> Void) -> Bool {
        guard revision > scoreRevision else { return true }
        let strict = midis.withUnsafeBufferPointer { score_point_game_uses_strict($0.baseAddress, Int32($0.count)) }
        if strict && scoreTracker == nil {
            scoreTracker = score_point_create(rate)
            guard scoreTracker != nil else { return false }
        }
        if !midis.isEmpty && voicing == nil {
            voicing = acoustic_voicing_create(rate)
            guard voicing != nil else { return false }
        }
        if strictPointsActive { feedScorePoints() }

        if strict && !strictPointsActive {
            score_point_reset(scoreTracker)
            // Prime with actual PCM, then mark the new score position. Ring-only
            // warmup cannot emit or credit a note from the previous position.
            scoreEpoch = max(0, total - (4096 + 8 * 256))
            scoreFed = scoreEpoch
            midis.withUnsafeBufferPointer { score_point_target(scoreTracker, $0.baseAddress, Int32($0.count)) }
            feedScorePoints(publish: false)
        }
        if strict {
            midis.withUnsafeBufferPointer { score_point_target(scoreTracker, $0.baseAddress, Int32($0.count)) }
        }
        strictPointsActive = strict
        if midis.count == 2 && freshDyad == nil { freshDyad = fresh_dyad_create(rate) }
        if upperStringExpert && midis.count == 1 && trebleScore == nil {
            trebleScore = treble_score_create(rate)
            guard trebleScore != nil else { return false }
        }
        midis.withUnsafeBufferPointer { notes in
            ring.withUnsafeBufferPointer { pcm in
                fresh_dyad_target(freshDyad, notes.baseAddress, Int32(notes.count), pcm.baseAddress!, Int32(pcm.count), UInt64(total))
                treble_score_target(trebleScore, notes.baseAddress, upperStringExpert ? Int32(notes.count) : 0,
                                    pcm.baseAddress!, Int32(pcm.count), UInt64(total))
            }
        }
        if midis.count == 2 && jointDyad == nil { jointDyad = joint_dyad_create(rate) }
        midis.withUnsafeBufferPointer { joint_dyad_target(jointDyad, $0.baseAddress, Int32($0.count), UInt64(total)) }
        midis.withUnsafeBufferPointer { acoustic_voicing_target(voicing, $0.baseAddress, Int32($0.count), rootPC, UInt64(total)) }
        scoreRevision = revision
        scoreObserver = midis.isEmpty ? nil : observer
        return true
    }

    func observePublicOnsets(_ observer: (([String: Any]) -> Void)?) -> Bool {
        guard let tracker = causalModel else { return false }
        publicOnsetObserver = observer
        guard observer != nil else {
            causal_pitch_tracker_observe_onsets(tracker, nil, nil)
            return true
        }
        causal_pitch_tracker_observe_onsets(tracker, { context, midi, onset, presence, estimate, last in
            guard let context = context else { return }
            let owner = Unmanaged<SignalAnalyzer>.fromOpaque(context).takeUnretainedValue()
            let origin = owner.modelEpoch + Int(estimate), observed = owner.modelEpoch + Int(last)
            guard observed < owner.total, origin <= observed, owner.total - origin <= owner.ring.count else { return }
            owner.publicOnsetObserver?(["midi": Int(midi), "discontinuities": owner.discontinuities, "onset_logit": Double(onset), "presence_logit": Double(presence),
                "gate_open": owner.noiseGate.isOpen && !owner.noiseGate.calibrating,
                "estimated_host_seconds": owner.sampleTimes[origin % owner.ring.count],
                "source_host_seconds": owner.sampleTimes[observed % owner.ring.count],
                "available_host_seconds": owner.sampleAvailableTimes[observed % owner.ring.count],
                "decision_host_seconds": owner.decisionClock()])
        }, Unmanaged.passUnretained(self).toOpaque())
        return true
    }

    func feedCausalModel() {
        guard let tracker = causalModel else { modelFedTotal = total; return }
        // The model receives only samples already consumed by this hop.
        // An invalid clock ends this model epoch without changing the shared gate.
        var cleanStart = modelFedTotal
        for frame in modelFedTotal..<total {
            if !sampleTimes[frame % ring.count].isFinite || !sampleAvailableTimes[frame % ring.count].isFinite { cleanStart = frame + 1 }
        }
        if cleanStart > modelFedTotal { resetCausalModel(at: cleanStart) }
        while modelFedTotal < total {
            let position = modelFedTotal % ring.count, count = min(total - modelFedTotal, ring.count - position)
            ring.withUnsafeBufferPointer { _ = causal_pitch_tracker_feed(tracker, $0.baseAddress! + position, count) }
            modelFedTotal += count
        }
        guard let pointer = causal_pitch_tracker_result(tracker) else { return }
        let row = pointer.pointee
        guard row.rows > modelRows else { return }
        let end = modelEpoch + Int(row.source_last_frame) + 1
        guard end > modelEpoch && end <= total && total - end < ring.count else { modelSourceHost = .nan; return }
        modelRows = row.rows; modelGridEndFrame = row.source_end_frame; modelEndTotal = end; modelSourceHost = sampleTimes[(end - 1) % ring.count]; modelSilent = row.silent
        modelLogits = withUnsafeBytes(of: row.logits) { Array($0.bindMemory(to: Float.self)) }
        for index in 0..<88 {
            let positive = !row.silent && modelLogits[index] >= 0
            modelPositiveRows[index] = positive ? min(100, modelPositiveRows[index] + 1) : 0
            modelNegativeRows[index] = positive ? 0 : min(100, modelNegativeRows[index] + 1)
            if modelSourceHost >= lastDetectedOnset {
                attackModelRows[index] = positive ? min(100, attackModelRows[index] + 1) : 0
            }
        }
    }

    private func resetLowLegato(at frame: Int) {
        guard let stream = lowLegatoStream else { return }
        low_legato_stream_reset(stream, UInt64(frame))
        lowLegatoEpoch += 1
        lowLegatoFedTotal = frame
        lowLegatoFrames.removeAll(keepingCapacity: true)
    }

    private func feedLowLegato(gateWasOpen: Bool) {
        guard let stream = lowLegatoStream else { return }
        // A gate may open on this hop. Begin with the next sample so that a
        // later qualified window cannot reuse PCM acquired under a closed gate.
        let gateOpen = noiseGate.isOpen && !noiseGate.calibrating
        guard gateWasOpen && gateOpen else {
            if gateWasOpen || gateOpen { resetLowLegato(at: total) }
            return
        }
        lowLegatoFrames.removeAll(keepingCapacity: true)
        let context = Unmanaged.passUnretained(self).toOpaque()
        ring.withUnsafeBufferPointer { pcm in
            while lowLegatoFedTotal < total {
                let frame = lowLegatoFedTotal
                let offset = frame % pcm.count
                let count = min(total - frame, pcm.count - offset)
                low_legato_stream_push(stream, pcm.baseAddress! + offset, UInt32(count), UInt64(frame), {
                    context, begin, frontier, observation, qualified in
                    guard qualified, let context, let observation, frontier > begin else { return }
                    let owner = Unmanaged<SignalAnalyzer>.fromOpaque(context).takeUnretainedValue()
                    guard frontier <= UInt64(owner.total), UInt64(owner.total) - begin <= UInt64(owner.ring.count) else { return }
                    // Wire timestamps use the measured final sample, not the
                    // position of the first sample outside the window.
                    let start = owner.sampleTimes[Int(begin) % owner.ring.count]
                    let end = owner.sampleTimes[Int(frontier - 1) % owner.ring.count]
                    guard start.isFinite, end.isFinite, start > 0, start < end, end <= owner.lastTime else { return }
                    owner.lowLegatoFrames.append(LowLegatoFrame(begin: start, end: end, value: observation.pointee))
                }, context)
                lowLegatoFedTotal += count
            }
        }
    }

    private func phaseLegatoObservation(gateWasOpen: Bool, time: Double, decision: Double,
                                        measured: Bool) -> [String: Any]? {
        guard let phaseLegato else { return nil }
        let gateOpen = noiseGate.isOpen && !noiseGate.calibrating
        if gateWasOpen && !gateOpen { phase_harmonic_interrupt(phaseLegato, UInt64(total)) }
        if !gateWasOpen && gateOpen { phase_harmonic_reset(phaseLegato, UInt64(total)) }
        guard gateWasOpen, gateOpen, measured, attackNotes.count == 1, onsetID > 0, partialOnsetFrame >= 0,
              time.isFinite, decision.isFinite, time <= decision + 1e-6 else { return nil }
        var observation = PhaseHarmonicObservation()
        let found = ring.withUnsafeBufferPointer { pcm in
            phase_harmonic_observe(phaseLegato, pcm.baseAddress, UInt32(pcm.count), UInt64(total - 1),
                                   UInt64(partialOnsetFrame), Int32(onsetID), Int32(attackNotes[0]), &observation)
        }
        guard found else { return nil }
        let begin = sampleTimes[Int(observation.begin_frame) % ring.count]
        let end = sampleTimes[Int(observation.end_frame - 1) % ring.count]
        guard begin.isFinite, end.isFinite, begin > 0, begin < end, end <= time else { return nil }
        return ["midi": Int(observation.fit.midi), "fine_midi": observation.fit.fine_midi,
                "votes": Int(observation.fit.votes), "margin": observation.fit.margin,
                "onset": onsetID, "epoch": discontinuities, "origin": attackNotes[0], "frame": observation.end_frame,
                "start_host": begin, "end_host": end, "span_ms": observation.span_ms, "joint": true]
    }

    func setBendPair(_ revision: Int32, _ bases: [Int32]) -> Bool {
        guard revision > bendPairRevision, bases.isEmpty || bases.count == 2 else { return false }
        if !bases.isEmpty {
            guard bases[0] < bases[1], bend_pair_supports(bases[0], bases[1]) else { return false }
            if bendPair == nil, let captureRate = UInt32(exactly: rate) {
                bendPair = bend_pair_create(captureRate)
            }
            guard let bendPair else { return false }
            bend_pair_target(bendPair, bases[0], bases[1])
        }
        bendPairRevision = revision
        bendPairArmed = !bases.isEmpty
        bend_pair_interrupt(bendPair, UInt64(total))
        return true
    }

    private func bendPairObservation(gateWasOpen: Bool, time: Double, available: Double,
                                     decision: Double) -> [String: Any]? {
        guard bendPairArmed, let bendPair else { return nil }
        let gateOpen = noiseGate.isOpen && !noiseGate.calibrating
        if gateWasOpen && !gateOpen { bend_pair_interrupt(bendPair, UInt64(total)) }
        guard gateOpen, onsetID > 0, partialOnsetFrame >= 0, lastDetectedOnset.isFinite, lastDetectedOnset > 0,
              time > 0, available.isFinite, decision.isFinite,
              time <= available + 1e-6, available <= decision + 1e-6 else { return nil }
        var observation = BendPairObservation()
        let found = ring.withUnsafeBufferPointer { pcm in
            bend_pair_observe(bendPair, pcm.baseAddress, UInt32(pcm.count), UInt64(total),
                              UInt64(partialOnsetFrame), Int32(onsetID), &observation)
        }
        guard found, observation.end_frame > 0, observation.end_frame <= UInt64(total),
              UInt64(total) - observation.end_frame < UInt64(ring.count) else { return nil }
        let end = sampleTimes[Int(observation.end_frame - 1) % ring.count]
        guard end.isFinite, end >= lastDetectedOnset, end <= time else { return nil }
        var result: [String: Any] = ["revision": bendPairRevision, "bases": [observation.bases.0, observation.bases.1],
                "pitches": [observation.pitches.0, observation.pitches.1], "onset_id": onsetID,
                "sample_host_seconds": end]
        if observation.linked_count > 0 {
            if observation.linked_only { result["linked_only"] = true }
            let count = min(Int(observation.linked_count), Int(BEND_PAIR_EXPLAINED_LIMIT))
            let midis = withUnsafeBytes(of: observation.linked_midis) {
                Array($0.bindMemory(to: Int32.self).prefix(count))
            }
            result["linked"] = ["prior_onset_id": observation.linked_prior, "prior_base": observation.linked_base,
                                "explained_midis": midis] as [String: Any]
        }
        if observation.moving_sideband > 0 {
            result["moving_sideband"] = Int(observation.moving_sideband)
            if observation.moving_octave > 0 { result["moving_octave"] = Int(observation.moving_octave) }
            if observation.sideband_only { result["sideband_only"] = true }
        }
        if observation.quick_rise { result["quick_rise"] = true }
        if observation.base_attack { result["base_attack"] = true }
        if observation.paired_octave > 0 { result["paired_octave"] = Int(observation.paired_octave) }
        if observation.difference_midi > 0 { result["difference_midi"] = Int(observation.difference_midi) }
        if observation.prior_onset_id > 0 {
            result["prior_onset_id"] = observation.prior_onset_id
            result["prior_base"] = observation.prior_base
            if observation.delayed_lead { result["delayed_lead"] = true }
            if observation.isolated_split { result["isolated_split"] = true }
        }
        if observation.explained_count > 0 {
            let count = min(Int(observation.explained_count), Int(BEND_PAIR_EXPLAINED_LIMIT))
            result["explained_midis"] = withUnsafeBytes(of: observation.explained_midis) {
                Array($0.bindMemory(to: Int32.self).prefix(count))
            }
        }
        return result
    }

    // Replay observers share the live sample clock, but own independent evidence.
    func observeGuitarAttacks(_ threshold: Double, _ observer: @escaping (Int, Double, Double, Double, Double) -> Void) -> Bool {
        guard threshold.isFinite, (0...1).contains(threshold), let bank = guitar_attack_bank_create(rate) else { return false }
        guitar_attack_bank_destroy(guitarBank)
        guitarBank = bank; bankThreshold = threshold; bankObserver = observer
        bankEpoch = total; bankFedTotal = total
        return true
    }

    private func feedGuitarBank(_ bank: OpaquePointer) {
        var clean = bankFedTotal
        for i in bankFedTotal..<total where !sampleTimes[i % ring.count].isFinite || !sampleAvailableTimes[i % ring.count].isFinite {
            clean = i + 1
        }
        if clean != bankFedTotal {
            bankEpoch = clean; bankFedTotal = clean
            guitar_attack_bank_reset(bank)
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        while bankFedTotal < total {
            let offset = bankFedTotal % ring.count, count = min(total - bankFedTotal, ring.count - offset)
            ring.withUnsafeBufferPointer { buffer in
                guitar_attack_bank_feed(bank, buffer.baseAddress! + offset, count, bankThreshold, { context, value in
                    guard let context = context, let e = value?.pointee else { return }
                    let owner = Unmanaged<SignalAnalyzer>.fromOpaque(context).takeUnretainedValue()
                    let origin = owner.bankEpoch + Int(e.estimate_frame), observed = owner.bankEpoch + Int(e.source_last_frame)
                    guard observed < owner.total, origin <= observed, owner.total - origin <= owner.ring.count else { return }
                    owner.bankObserver?(Int(e.midi), e.confidence, owner.sampleTimes[origin % owner.ring.count],
                                        owner.sampleTimes[observed % owner.ring.count], owner.sampleAvailableTimes[observed % owner.ring.count])
                }, context)
            }
            bankFedTotal += count
        }
    }

    func modelAvailable(time: Double) -> Bool {
        modelRows > 0 && modelSourceHost.isFinite && time.isFinite && modelSourceHost <= time && time - modelSourceHost <= 0.040
    }

    func modelSupportsAttack(_ midi: Int, time: Double) -> Bool {
        (21...108).contains(midi) && modelAvailable(time: time) && !modelSilent &&
            modelSourceHost >= lastDetectedOnset && attackModelRows[midi - 21] >= 2 && modelLogits[midi - 21] >= 0
    }

    func modelSupportsUpper(_ midi: Int, base: Int, time: Double) -> Bool {
        guard midi > base, containsPolyMIDI(base), modelSupportsAttack(midi, time: time), modelSupportsAttack(base, time: time),
              modelEndTotal >= 2048, total >= modelEndTotal, total - modelEndTotal + 2048 <= ring.count,
              modelSourceHost - lastDetectedOnset >= 2048 / rate else { return false }
        // A learned octave hypothesis alone also fires on dominant even
        // partials. Keep that ambiguous case collapsed when the lower f0 is
        // more than 6 dB weaker than the upper shared frequency itself.
        let begin = (modelEndTotal - 2048) % ring.count
        copyRing(from: begin, count: 2048)
        return scratch.withUnsafeBufferPointer { samples in
            let lower = probe_tone_amplitude(samples.baseAddress!, 2048, rate, 440 * pow(2, Double(base - 69) / 12))
            let upper = probe_tone_amplitude(samples.baseAddress!, 2048, rate, 440 * pow(2, Double(midi - 69) / 12))
            return lower >= 0.0003 && lower >= upper * 0.5
        }
    }

    func sharedComponentQualified(_ midi: Int, flags: UInt32, candidates: Set<Int>, time: Double) -> Bool {
        if flags & UInt32(PROBE_POLY_SHARED_HARMONICS) == 0 || attackedComponents.contains(midi) { return true }
        let lower = candidates.union(attackedComponents).filter { base in
            guard base < midi, base == recognitionMIDI || base == periodicAttackMIDI || attackedComponents.contains(base) ||
                  attackEvidence[base]?.fundamentalGrowth == true else { return false }
            let ratio = pow(2, Double(midi - base) / 12), harmonic = ratio.rounded()
            return harmonic >= 2 && harmonic <= 8 && abs(1200 * log2(ratio / harmonic)) < 35
        }
        // A shared FFT flag can be caused by an unobserved subharmonic alias.
        // Only an independently supported lower voice makes this ambiguous.
        return lower.isEmpty || lower.contains { modelSupportsUpper(midi, base: $0, time: time) }
    }

    func modelRejectsHarmonic(_ voice: ProbePolyNote, notes: [ProbePolyNote], time: Double) -> Bool {
        let midi = Int(voice.midi)
        guard (21...108).contains(midi),
              containsPolyMIDI(midi), time - modelRawFirstSeen[midi - midiMinimum] >= 0.080,
              modelAvailable(time: time), !modelSilent, modelNegativeRows[midi - 21] >= 3 else { return false }
        return notes.contains { lower in
            let base = Int(lower.midi)
            guard base < midi && (21...108).contains(base) && modelPositiveRows[base - 21] >= 2 else { return false }
            let ratio = pow(2, Double(midi - base) / 12), harmonic = ratio.rounded()
            return harmonic >= 2 && harmonic <= 12 && abs(1200 * log2(ratio / harmonic)) < 35
        }
    }

    func refinePolyphony(_ raw: ProbePoly, count: Int, time: Double) -> ProbePoly {
        modelRefinement = Self.emptyModelRefinement
        modelRefinement["raw_fit"] = raw.explained_ratio
        modelRefinement["source_host_seconds"] = time; modelRefinement["window_ms"] = 1000 * Double(count) / rate
        let values = withUnsafeBytes(of: raw.notes) { Array($0.bindMemory(to: ProbePolyNote.self)) }
        let notes = Array(values.prefix(Int(raw.count)))
        // Track original raw visibility for the separate negative-harmonic
        // filter; refinement never owns this grace timer.
        let rawPresent = Set(notes.map { Int($0.midi) })
        for index in 0..<candidateCount {
            if rawPresent.contains(index + midiMinimum) {
                if !modelRawFirstSeen[index].isFinite { modelRawFirstSeen[index] = time }
                rawPolyFrames[index] += 1
            } else { modelRawFirstSeen[index] = .nan }
            if !rawPresent.contains(index + midiMinimum) { rawPolyFrames[index] = 0 }
        }
        guard modelAvailable(time: time), !modelSilent else { return raw }
        let age = time - lastDetectedOnset
        let attack = age >= 0 && age <= (extendedGuitarEnabled ? polyphonicAttackHorizon : correctionHorizon)
        var prior = (midiMinimum..<(midiMinimum + candidateCount)).filter {
            modelPositiveRows[$0 - 21] >= 2 && (!attack || attackModelRows[$0 - 21] >= 2)
        }
        var independentlyObserved: Set<Int> = []
        var firstIndependentVeto: Int?
        // Raw fallback preserves the old independent counter-evidence contract.
        // Only accepting the actual refit may clear its veto for consumers.
        defer {
            if modelRefinement["applied"] as? Bool != true, let veto = firstIndependentVeto {
                modelRefinement["veto_midi"] = veto
            }
        }
        guard !prior.isEmpty, prior.count <= 8 else { return raw }
        modelRefinement["prior_midis"] = prior
        copyWindow(count)
        for voice in notes where !prior.contains(Int(voice.midi)) && voice.confidence >= 0.5 && voice.level_db >= gateDB - 3 && voice.harmonic_support >= 2 {
            let shadow = prior.contains { lower in
                let ratio = pow(2, Double(Int(voice.midi) - lower) / 12), harmonic = ratio.rounded()
                return harmonic >= 2 && harmonic <= 8 && abs(1200 * log2(ratio / harmonic)) < 35
            }
            if shadow { continue }
            let independent = scratch.withUnsafeBufferPointer { samples -> Bool in
                let center = probe_tone_amplitude(samples.baseAddress!, UInt32(count), rate, voice.frequency)
                let halfBin = rate / Double(count) * 0.5
                let left = probe_tone_amplitude(samples.baseAddress!, UInt32(count), rate, voice.frequency - halfBin)
                let right = probe_tone_amplitude(samples.baseAddress!, UInt32(count), rate, voice.frequency + halfBin)
                return center > max(0.0003, pow(10, raw.rms_db / 20) * 0.035) && center > max(left, right)
            }
            if independent {
                if firstIndependentVeto == nil { firstIndependentVeto = Int(voice.midi) }
                // The existing periodic-growth guard needs an actual pre-onset
                // 2048-sample window. Preserve the old raw-veto path at startup.
                if attack && total < Int(age * rate) + 2048 {
                    modelRefinement["veto_midi"] = Int(voice.midi)
                    modelRefinement["cold_start_raw_fallback"] = true
                    return raw
                }
                if !protectedRefitEnabled { modelRefinement["veto_midi"] = Int(voice.midi); return raw }
                guard prior.count < 8 else { modelRefinement["veto_midi"] = Int(voice.midi); return raw }
                independentlyObserved.insert(Int(voice.midi))
                prior.append(Int(voice.midi))
            }
        }
        var protectedRaw = independentlyObserved
        // Only an existing hard raw veto opens this preservation branch.
        // One positive model row cannot create a voice, but it can preserve
        // a voice already independently measured by the raw dictionary.
        if !independentlyObserved.isEmpty {
            for voice in notes where !prior.contains(Int(voice.midi)) {
                let midi = Int(voice.midi)
                var preserve = (21...108).contains(midi) && modelLogits[midi - 21] >= 0 &&
                    (!attack || modelSourceHost >= lastDetectedOnset)
                if !preserve && voice.harmonic_support == 1 && voice.level_db >= gateDB - 3 {
                    let shadow = prior.contains { lower in
                        let ratio = pow(2, Double(midi - lower) / 12), harmonic = ratio.rounded()
                        return harmonic >= 2 && harmonic <= 8 && abs(1200 * log2(ratio / harmonic)) < 35
                    }
                    if !shadow {
                        preserve = scratch.withUnsafeBufferPointer { samples in
                            let center = probe_tone_amplitude(samples.baseAddress!, UInt32(count), rate, voice.frequency)
                            let halfBin = rate / Double(count) * 0.5
                            let left = probe_tone_amplitude(samples.baseAddress!, UInt32(count), rate, voice.frequency - halfBin)
                            let right = probe_tone_amplitude(samples.baseAddress!, UInt32(count), rate, voice.frequency + halfBin)
                            return center > max(0.0003, pow(10, raw.rms_db / 20) * 0.035) && center > max(left, right)
                        }
                    }
                }
                if preserve {
                    guard prior.count < 8 else { modelRefinement["veto_midi"] = midi; return raw }
                    protectedRaw.insert(midi); prior.append(midi)
                }
            }
        }
        modelRefinement["protected_raw_midis"] = protectedRaw.sorted()
        prior.sort()
        modelRefinement["prior_midis"] = prior
        modelRefinement["independent_acoustic_midis"] = independentlyObserved.sorted()
        let candidates = prior.map(Int32.init)
        let protectedMIDIs = protectedRaw.sorted().map(Int32.init)
        let hypothesis = protectedMIDIs.withUnsafeBufferPointer { fixed in candidates.withUnsafeBufferPointer { midi in
            scratch.withUnsafeBufferPointer { samples in
                probe_polyphonic_refine_protected(polyDSP, samples.baseAddress!, rate, noiseGate.analysisThresholdDB,
                    midi.baseAddress!, UInt32(midi.count), fixed.baseAddress, UInt32(fixed.count))
            }
        } }
        let hypothesisNotes = withUnsafeBytes(of: hypothesis.notes) { Array($0.bindMemory(to: ProbePolyNote.self).prefix(Int(hypothesis.count))) }
        let hypothesisMIDIs = Set(hypothesisNotes.map { Int($0.midi) })
        let protectedEvidencePreserved = notes.filter { protectedRaw.contains(Int($0.midi)) }.allSatisfy { original in
            hypothesisNotes.contains { revised in
                revised.midi == original.midi && revised.amplitude >= original.amplitude * (1 - 1e-12) &&
                revised.confidence >= min(original.confidence, 0.7)
            }
        }
        guard protectedRaw.isSubset(of: hypothesisMIDIs), protectedEvidencePreserved else {
            modelRefinement["veto_midi"] = protectedRaw.subtracting(hypothesisMIDIs).min() ?? independentlyObserved.min() ?? -1
            return raw
        }
        let relativeCounterVeto = protectedMIDIs.withUnsafeBufferPointer { protected in
            withUnsafePointer(to: raw) { original in withUnsafePointer(to: hypothesis) { revised in
                probe_polyphonic_counter_veto(original, revised, protected.baseAddress, UInt32(protected.count))
            } }
        }
        if relativeCounterVeto >= 0 {
            modelRefinement["veto_midi"] = Int(relativeCounterVeto)
            modelRefinement["relative_counter_veto_midi"] = Int(relativeCounterVeto)
            return raw
        }
        modelRefinement["fit"] = hypothesis.explained_ratio
        let fixed = hypothesis.explained_ratio >= 0.90 && raw.explained_ratio - hypothesis.explained_ratio <= 0.03
        if !fixed {
            let rawCandidates = notes.map { $0.midi }
            guard !rawCandidates.isEmpty else { return raw }
            let coverage = candidates.withUnsafeBufferPointer { midi in scratch.withUnsafeBufferPointer { samples in
                probe_polyphonic_coverage(polyDSP, samples.baseAddress!, rate, noiseGate.analysisThresholdDB, midi.baseAddress!, UInt32(midi.count))
            } }
            let rawCoverage = rawCandidates.withUnsafeBufferPointer { midi in scratch.withUnsafeBufferPointer { samples in
                probe_polyphonic_coverage(polyDSP, samples.baseAddress!, rate, noiseGate.analysisThresholdDB, midi.baseAddress!, UInt32(midi.count))
            } }
            modelRefinement["coverage_method"] = "actual_partial_nnls_v1"
            modelRefinement["raw_coverage"] = rawCoverage; modelRefinement["coverage"] = coverage
            guard coverage >= 0.90 && rawCoverage - coverage <= 0.03 else { return raw }
            modelRefinement["coverage_used"] = true
        }
        guard hypothesis.count > 0 else { return raw }
        modelRefinement["applied"] = true
        return hypothesis
    }

    func recoverStableVoices(_ original: [ProbePolyNote], notes: [ProbePolyNote], time: Double) -> [ProbePolyNote] {
        // A voice can alternate between dictionary and direct-partial
        // observations. Continuous stability counts their union; attack
        // polyFrames remain independent and cannot borrow these observations.
        var observed = Set(notes.map { Int($0.midi) })
        for midi in observed { stableSupportFrames[midi - midiMinimum] += 1 }
        defer { for index in 0..<candidateCount where !observed.contains(index + midiMinimum) { stableSupportFrames[index] = 0 } }
        let prior = (modelRefinement["prior_midis"] as? [Int] ?? []).map(Int32.init)
        guard modelRefinement["applied"] as? Bool == true, !prior.isEmpty,
              modelAvailable(time: time), !modelSilent else { return [] }
        copyWindow(4096)
        // This immutable PCM transaction ends before any growth check rewrites scratch.
        probe_poly_frame_begin(polyDSP)
        defer { probe_poly_frame_end(polyDSP) }
        if (modelRefinement["coverage"] as? Double ?? -1) < 0 && !original.isEmpty {
            let raw = original.map { $0.midi }
            let coverage = prior.withUnsafeBufferPointer { midis in scratch.withUnsafeBufferPointer { pcm in
                probe_polyphonic_coverage(polyDSP, pcm.baseAddress!, rate, noiseGate.analysisThresholdDB, midis.baseAddress!, UInt32(midis.count))
            } }
            let rawCoverage = raw.withUnsafeBufferPointer { midis in scratch.withUnsafeBufferPointer { pcm in
                probe_polyphonic_coverage(polyDSP, pcm.baseAddress!, rate, noiseGate.analysisThresholdDB, midis.baseAddress!, UInt32(midis.count))
            } }
            modelRefinement["coverage"] = coverage; modelRefinement["raw_coverage"] = rawCoverage
            modelRefinement["coverage_method"] = "actual_partial_nnls_v1"
        }
        let coverage = modelRefinement["coverage"] as? Double ?? -1, rawCoverage = modelRefinement["raw_coverage"] as? Double ?? -1
        guard coverage >= 0.90, rawCoverage >= 0, rawCoverage - coverage <= 0.03 else { return [] }
        var support = [ProbePartialSupport](repeating: ProbePartialSupport(), count: prior.count)
        let count = prior.withUnsafeBufferPointer { midis in support.withUnsafeMutableBufferPointer { out in scratch.withUnsafeBufferPointer { pcm in
            probe_polyphonic_support(polyDSP, pcm.baseAddress!, rate, noiseGate.analysisThresholdDB, midis.baseAddress!, UInt32(midis.count), out.baseAddress!, UInt32(out.count))
        } } }
        var recovered: [ProbePolyNote] = []
        for voice in support.prefix(Int(count)) {
            let midi = Int(voice.midi)
            guard !notes.contains(where: { Int($0.midi) == midi }), containsPolyMIDI(midi),
                  voice.amplitude_measured, voice.local_peak, voice.spectral_peak, voice.harmonic_support >= 2,
                  voice.relative_rms_amplitude >= 0.035, voice.level_db >= gateDB - 3, modelPositiveRows[midi - 21] >= 2 else { continue }
            let ambiguous = prior.contains { other in
                guard Int(other) != midi else { return false }
                let lower = min(Int(other), midi), upper = max(Int(other), midi)
                let ratio = pow(2, Double(upper - lower) / 12), harmonic = ratio.rounded()
                guard harmonic >= 2, harmonic <= 12, abs(1200 * log2(ratio / harmonic)) < 35 else { return false }
                return scratch.withUnsafeBufferPointer { pcm in
                    let low = probe_tone_amplitude(pcm.baseAddress!, 4096, rate, 440 * pow(2, Double(lower - 69) / 12))
                    let high = probe_tone_amplitude(pcm.baseAddress!, 4096, rate, 440 * pow(2, Double(upper - 69) / 12))
                    return low < 0.0003 || low < high * 0.5
                }
            }
            guard !ambiguous else { continue }
            observed.insert(midi); stableSupportFrames[midi - midiMinimum] += 1
            var note = ProbePolyNote(); note.midi = voice.midi; note.frequency = voice.frequency; note.cents = voice.cents
            note.amplitude = voice.amplitude; note.level_db = voice.level_db; note.harmonic_support = voice.harmonic_support
            recovered.append(note)
        }
        return recovered
    }

    // Union continuity is projected only for packets, frames and chord display.
    // Core readers retain dictionary-only identities and two-long stability.
    func unfilteredContinuousOutputNotes() -> [[String: Any]] {
        var notes = polyNotes.map { observation in
            var voice = observation
            let midi = voice["midi"] as! Int
            voice["stable"] = stableSupportFrames[midi - midiMinimum] >= 2
            return voice
        }
        for voice in recoveredOutputNotes where notes.count < 8 { notes.append(voice) }
        return notes
    }

    // This shared C identity state is output-only, including for chords/frames.
    // Core dictionary voices and attack/pending explanations stay untouched.
    func updateOutputReliability(time: Double) {
        let voices = unfilteredContinuousOutputNotes()
        let observations = voices.map { voice -> GGVoiceReliabilityObservation in
            let midi = voice["midi"] as! Int
            var value = GGVoiceReliabilityObservation()
            value.midi = Int32(midi); value.positive_rows = Int32(modelPositiveRows[midi - 21])
            value.negative_rows = Int32(modelNegativeRows[midi - 21]); value.stable = voice["stable"] as? Bool == true
            value.protected_attack = attackedComponents.contains(midi) || attackNotes.contains(midi)
            value.observed_host_seconds = voice["observed_host_seconds"] as? Double ?? 0
            value.source_end_frame = UInt64(voice["source_end_frame"] as? Int ?? 0)
            return value
        }
        let mask = observations.withUnsafeBufferPointer {
            gg_voice_reliability_mask(&outputReliability, UInt64(modelEpoch), $0.baseAddress,
                Int32($0.count), modelAvailable(time: time), modelSilent, Int32(onsetID), time - lastDetectedOnset)
        }
        outputSuppressedMIDIs = Set(voices.enumerated().compactMap { index, voice in
            mask & (1 << index) != 0 ? voice["midi"] as? Int : nil
        })
    }

    func continuousOutputNotes() -> [[String: Any]] {
        unfilteredContinuousOutputNotes().filter { !outputSuppressedMIDIs.contains($0["midi"] as! Int) }
    }

    private func projectVibration(_ notes: inout [[String: Any]], midi: Int, stable: Bool) -> Bool {
        var voices = GGVibrationVoices()
        if stable { gg_vibration_add(&voices, Int32(midi)) }
        for note in notes where note["stable"] as? Bool == true {
            gg_vibration_add(&voices, Int32(note["midi"] as! Int))
        }
        let active = verifyVibration && extendedGuitarEnabled && !tuningEnabled && noiseGate.isOpen && !noiseGate.calibrating
        ring.withUnsafeBufferPointer {
            gg_vibration_project(&vibration, voices, $0.baseAddress, Int32($0.count), Int32(cursor),
                                 UInt64(max(0, total - modelEpoch)), Int32(rate), Int32(onsetID), active)
        }
        applyVibration(&notes)
        return stable && !gg_vibration_blocked(&vibration, Int32(midi))
    }

    private func applyVibration(_ notes: inout [[String: Any]]) {
        if vibration.withheld.lo == 0 && vibration.withheld.hi == 0 { return }
        for i in notes.indices where gg_vibration_blocked(&vibration, Int32(notes[i]["midi"] as! Int)) {
            notes[i]["stable"] = false
        }
    }

    func causalModelSnapshot(time: Double) -> [String: Any] {
        let available = modelAvailable(time: time)
        return ["available": available, "version": String(cString: causal_pitch_model_version()), "label_offset_ms": 10.0, "rows": modelRows,
                "source_end_frame": modelGridEndFrame, "source_last_frame": modelRows > 0 ? modelEndTotal - modelEpoch - 1 : 0,
                "rejected_harmonic_midis": modelRejectedMIDIs,
                "refinement": modelRefinement,
                "source_end_host_seconds": available ? modelSourceHost : 0, "row_age_ms": available ? max(0, (time - modelSourceHost) * 1000) : -1,
                "silent": modelSilent, "present_midis": available && !modelSilent ? (21...108).filter { modelLogits[$0 - 21] >= 0 } : [],
                "logits": available ? modelLogits : []]
    }

    func resetRecognition() {
        guitar_attack_bank_reset(guitarBank); bankEpoch = total; bankFedTotal = total
        resetLowLegato(at: total)
        phase_harmonic_interrupt(phaseLegato, UInt64(total))
        bend_pair_interrupt(bendPair, UInt64(total))
        lastLegatoCaptureFrame = nil
        lastDetectedOnset = .nan; lastOnsetAvailable = .nan
        causalEpoch = total
        causalPitchMIDI = -1; causalPitchFrames = 0; causalPitchCents = 0; lastOnsetMethod = "none"
        awaitingPitch = false; pitchAfterOnset = 0; validPitchFrames = 0; lastPitchMIDI = -1
        recognitionLatency = -1; sampleToRecognition = -1; recognitionMIDI = -1
        recognitionHost = 0; firstRecognitionHost = 0; recognitionRevision = 0
        gateNoteMIDI = -1; foregroundMIDI = -1; foregroundFrames = 0; previousForeground = -1; preAttackMIDI = -1
        periodicAttackMIDI = -1
        clearSpectralEvidence()
        resetCausalModel(at: total)
        technique_detector_reset(&technique, 0); techniqueFedTotal = total
    }

    func clearSpectralEvidence() {
        gg_voice_reliability_reset(&outputReliability); outputSuppressedMIDIs = []
        latest["lead_observation"] = ["source": "none", "frequency": 0.0,
            "observed_host_seconds": 0.0, "window_ms": 0.0, "source_end_frame": 0] as [String: Any]
        stableSupportFrames = [Int](repeating: 0, count: candidateCount)
        partialEvidence = [:]; partialOnsetFrame = -1
        partialBaseline = [Double](repeating: .nan, count: candidateCount)
        pendingAttacks = []
        modelRejectedMIDIs = []
        attackModelRows = [Int](repeating: 0, count: 88)
        modelRawFirstSeen = [Double](repeating: .nan, count: candidateCount)
        rawPolyFrames = [Int](repeating: 0, count: candidateCount)
        modelRefinement = Self.emptyModelRefinement
        foregroundMIDI = -1; foregroundFrames = 0; previousForeground = -1
        attackNotes = []; polyNotes = []; recoveredOutputNotes = []; activeMIDIs = []
        componentGrowthFrames = [Int](repeating: 0, count: candidateCount); attackedComponents = []
        longGrowthFrames = [Int](repeating: 0, count: candidateCount)
        longLevels = [Double](repeating: -120, count: candidateCount); longAttackBaseline = longLevels
        polyFrames = [Int](repeating: 0, count: candidateCount)
        fastLevels = [Double](repeating: -120, count: candidateCount); attackBaseline = fastLevels
        fastPoly = ProbePoly()
        fastObservedHost = 0; fastSourceEndFrame = 0
        fastPoly.midi_min = Int32(midiMinimum); fastPoly.candidate_count = Int32(candidateCount)
        attackEvidence = [:]; evidenceObservedUntil = 0; highAttackFrequency = 0
        polyphonicAttack = false; analysisProfile = "balanced"
        fastMotionFrequency = 0; fastMotionTime = -.infinity
    }

    func resetHistory() {
        total = 0; cursor = 0; sincePitch = 0; pitchCounter = 0
        resetScoreHistory()
        onset = OnsetDetector(); latest = [:]
        resetRecognition(); clearChord(); resetTuning()
    }

    func configureGate(manual: Double, automatic: Bool, margin: Double, recalibrate: Bool) {
        if noiseGate.manualDB == manual && noiseGate.automatic == automatic &&
           noiseGate.marginDB == margin && !recalibrate { return }
        noiseGate.configure(manualDB: manual, automatic: automatic, marginDB: margin, recalibrate: recalibrate)
        onset = OnsetDetector(); resetRecognition(); recognitionTimes = []; recognitionIDs = []; clearChord(); resetTuning()
    }

    func configureAnalysisModes(chords: Bool, tuning: Bool, extendedGuitar: Bool? = nil) {
        if chordsEnabled != chords || tuningEnabled != tuning || (extendedGuitar ?? extendedGuitarEnabled) != extendedGuitarEnabled {
            resetLowLegato(at: total)
        }
        if let extended = extendedGuitar, extended != extendedGuitarEnabled {
            extendedGuitarEnabled = extended
            // The command is handled by the consumer, never the Core Audio callback.
            // Only dictionary/range evidence is refreshed; ring/gate/onsets/statistics survive.
            for dsp in [pitchDSP, fastPolyDSP, polyDSP] + attackDSPs { probe_dsp_set_extended_guitar(dsp, extended) }
            if let dsp = tuningDSP { probe_dsp_set_extended_guitar(dsp, extended) }
            probe_poly_prepare(fastPolyDSP, rate); probe_poly_prepare(polyDSP, rate)
            clearSpectralEvidence(); clearChord()
        }
        if chordsEnabled != chords {
            chordsEnabled = chords
            clearChord()
        }
        if tuningEnabled != tuning {
            if tuning && tuningDSP == nil {
                tuningDSP = probe_dsp_create(UInt32(tuningWindow))!
                probe_dsp_set_extended_guitar(tuningDSP!, extendedGuitarEnabled)
            }
            tuningEnabled = tuning
            resetTuning()
            latest.removeValue(forKey: "tuning")
        }
    }

    func resetTuning() {
        tuningFrames = 0; tuningMIDI = -1; tuningStableFrames = 0
        tuningCents = 0
        tuning = ["stable": false]
    }

    func updateTuning(time: Double) {
        guard tuningEnabled, let dsp = tuningDSP else { return }
        guard noiseGate.isOpen && !noiseGate.calibrating else { resetTuning(); return }
        tuningFrames += hop
        // Only the tuner pays for this steady, unshortened monophonic window.
        // No foreground/polyphonic override, new attack or recognition statistic.
        guard total >= tuningWindow, tuningFrames >= tuningWindow, pitchCounter % 4 == 0 else { return }
        copyWindow(tuningWindow)
        let start = probe_host_seconds()
        let result = scratch.withUnsafeBufferPointer { probe_pitch(dsp, $0.baseAddress!, rate, noiseGate.analysisThresholdDB) }
        let valid = result.frequency > 0 && result.clarity >= 0.90
        let fractional = valid ? 69 + 12 * log2(result.frequency / 440) : -1
        let midi = valid ? Int(fractional.rounded()) : -1
        let cents = valid ? (fractional - Double(midi)) * 100 : 0
        // A steady MIDI alone is not enough: a mixed/settling window can move
        // tens of cents while retaining the same nearest note and high clarity.
        tuningStableFrames = valid && midi == tuningMIDI && abs(cents - tuningCents) <= 3
            ? tuningStableFrames + 1 : (valid ? 1 : 0)
        tuningMIDI = midi
        tuningCents = cents
        tuning = ["stable": valid && tuningStableFrames >= 3, "midi": midi,
                  "frequency": valid ? result.frequency : 0, "cents": cents,
                  "clarity": result.clarity, "sample_host_seconds": time,
                  "window_ms": Double(tuningWindow) / rate * 1000,
                  "dsp_ms": (probe_host_seconds() - start) * 1000]
    }

    private func copyRing(from start: Int, count: Int, into offset: Int = 0) {
        guard count > 0 else { return }
        let first = min(count, ring.count - start)
        ring.withUnsafeBufferPointer { source in
            scratch.withUnsafeMutableBufferPointer { destination in
                let buffer = destination.baseAddress!.advanced(by: offset)
                buffer.update(from: source.baseAddress!.advanced(by: start), count: first)
                if first < count {
                    buffer.advanced(by: first).update(from: source.baseAddress!, count: count - first)
                }
            }
        }
    }

    func copyWindow(_ count: Int) {
        let available = min(total, count)
        let zeroCount = count - available
        if zeroCount > 0 {
            scratch.withUnsafeMutableBufferPointer { $0.baseAddress!.update(repeating: 0, count: zeroCount) }
        }
        copyRing(from: (cursor - available + ring.count) % ring.count, count: available, into: zeroCount)
    }

    func feed(samples: UnsafePointer<Float>, times: UnsafePointer<Double>, count: Int,
              availableTimes: UnsafePointer<Double>? = nil, framePositions: UnsafePointer<UInt64>? = nil) {
        let samplePeriod = 1 / rate
        for i in 0..<count {
            let time = times[i]
            let available = availableTimes?[i] ?? time
            let sample = samples[i]
            let sampleIsFinite = sample.isFinite
            if lastTime.isFinite && time.isFinite && abs(time - lastTime - samplePeriod) > 0.001 {
                discontinuities += 1; resetHistory()
            }
            if lowLegatoWitnessEnabled || phaseLegatoWitnessEnabled || bendPairArmed {
                let position = framePositions?[i]
                if !sampleIsFinite || !time.isFinite || !available.isFinite || time <= 0 || available + 1e-6 < time {
                    resetLowLegato(at: total + 1)
                    phase_harmonic_interrupt(phaseLegato, UInt64(total + 1))
                    bend_pair_interrupt(bendPair, UInt64(total + 1))
                } else if let position, let previous = lastLegatoCaptureFrame, position != previous &+ 1 {
                    resetLowLegato(at: total)
                    phase_harmonic_interrupt(phaseLegato, UInt64(total))
                    bend_pair_interrupt(bendPair, UInt64(total))
                } else if lastTime.isFinite && (time <= lastTime ||
                    (position == nil && time - lastTime > 1.5 * samplePeriod)) {
                    resetLowLegato(at: total)
                    phase_harmonic_interrupt(phaseLegato, UInt64(total))
                    bend_pair_interrupt(bendPair, UInt64(total))
                }
                lastLegatoCaptureFrame = position
            }
            lastTime = time
            let value = sampleIsFinite ? sample : 0
            sampleTimes[cursor] = time; sampleAvailableTimes[cursor] = available
            ring[cursor] = value; cursor = (cursor + 1) % ring.count
            total += 1; sincePitch += 1
            if let bank = guitarBank, !sampleIsFinite {
                guitar_attack_bank_reset(bank); bankEpoch = total; bankFedTotal = total
            }
            if !noiseGate.calibrating, let event = onset.feed(value, time: time, availableTime: available, rate: rate, gateDB: gateDB) {
                registerOnset(event)
            }
            if total >= 512 && sincePitch >= hop {
                sincePitch = 0; analyzePitch(time: time, availableTime: available)
            }
            if scoreObserver != nil {
                if !sampleIsFinite || !time.isFinite || !available.isFinite {
                    resetScoreHistory()
                } else {
                    if total % 256 == 0 {
                        publishVoicing()
                        publishJointDyad()
                    }
                    if strictPointsActive && (total - scoreEpoch) % 256 == 0 { feedScorePoints() }
                }
            }
        }
    }

    func registerOnset(_ event: Onset) {
        retainPendingAttack(time: event.time)
        lastOnsetMethod = event.reason
        lastDetectedOnset = event.time; awaitingPitch = true
        modelRejectedMIDIs = []
        modelRefinement = Self.emptyModelRefinement
        attackModelRows = [Int](repeating: 0, count: 88)
        lastOnsetAvailable = event.availableTime; onsetID += 1
        recognitionLatency = -1; sampleToRecognition = -1; recognitionMIDI = -1
        firstRecognitionHost = 0; recognitionHost = 0; recognitionRevision = 0
        preAttackMIDI = lastPitchMIDI
        periodicAttackMIDI = -1
        pitchAfterOnset = 0
        attackEvidence = [:]; evidenceObservedUntil = event.time; highAttackFrequency = 0; polyphonicAttack = false
        partialEvidence = [:]; partialBaseline = [Double](repeating: .nan, count: candidateCount)
        fastMotionFrequency = 0; fastMotionTime = -.infinity
        technique_detector_reset(&technique, UInt64(onsetID))
        let currentTime = sampleTimes[(cursor - 1 + ring.count) % ring.count]
        partialOnsetFrame = total - 1 - max(0, Int(((currentTime - event.time) * rate).rounded()))
        if scoreObserver != nil && partialOnsetFrame >= 0 {
            let directAttack = event.reason == "energy_rise" || event.reason == "band_novelty"
            if event.reason == "damped_recovery" {
                acoustic_voicing_recovery(voicing, Int32(onsetID), UInt64(partialOnsetFrame))
            } else {
                acoustic_voicing_attack(voicing, directAttack ? Int32(onsetID) : 0, UInt64(partialOnsetFrame))
            }
            treble_score_attack(trebleScore, Int32(onsetID), UInt64(partialOnsetFrame))
            joint_dyad_attack(jointDyad, directAttack ? Int32(onsetID) : 0, UInt64(partialOnsetFrame))
        }
        let back = min(total, min(ring.count, max(1, Int(floor((currentTime - event.time) * rate + 1.5)))))
        techniqueFedTotal = total - back
        foregroundMIDI = -1; previousForeground = -1; foregroundFrames = 0; attackNotes = []
        componentGrowthFrames = [Int](repeating: 0, count: candidateCount); attackedComponents = []
        if extendedGuitarEnabled {
            longGrowthFrames = [Int](repeating: 0, count: candidateCount)
            longAttackBaseline = longLevels
        }
        attackBaseline = fastLevels
        onOnset?(event)
    }

    func recordRecognitionLatency(_ latency: Double, onset: Int) {
        // A late first confirmation must not make a subsequent current-onset
        // correction overwrite the last (older onset's) statistic.
        if let index = recognitionIDs.firstIndex(of: onset) {
            recognitionTimes[index] = latency
        } else {
            recognitionIDs.append(onset); recognitionTimes.append(latency)
            if recognitionTimes.count > 100 { recognitionTimes.removeFirst(); recognitionIDs.removeFirst() }
        }
    }

    func retainPendingAttack(time: Double) {
        guard extendedGuitarEnabled, noiseGate.isOpen, !noiseGate.calibrating,
              lastDetectedOnset.isFinite, lastOnsetAvailable.isFinite,
              time - lastDetectedOnset > 0, time - lastDetectedOnset <= polyphonicAttackHorizon else { return }
        let eligible = Set((0..<candidateCount).filter {
            !attackedComponents.contains($0 + midiMinimum) &&
                (componentGrowthFrames[$0] >= 3 || longGrowthFrames[$0] >= 3)
        }.map { $0 + midiMinimum })
        guard !eligible.isEmpty else { return }
        if pendingAttacks.count == 2 { pendingAttacks.removeFirst() }
        let frozenModelBase = recognitionMIDI == periodicAttackMIDI ? recognitionMIDI : (eligible.union(attackedComponents).min() ?? -1)
        pendingAttacks.append(PendingAttack(onsetID: onsetID, revision: recognitionRevision,
            primary: recognitionMIDI == periodicAttackMIDI ? recognitionMIDI : -1,
            onset: lastDetectedOnset, available: lastOnsetAvailable, firstRecognition: firstRecognitionHost,
            recognitionHost: recognitionHost, pitchAfterOnset: pitchAfterOnset,
            method: lastOnsetMethod, eligible: eligible, attacked: attackedComponents, baseline: longAttackBaseline,
            evidence: attackEvidence, observedUntil: evidenceObservedUntil,
            partialEvidence: partialEvidence,
            explanatoryMIDIs: continuousExplanations(time: time),
            technique: latest["technique"] as? [String: Any] ?? ["onset_id": onsetID, "label": "unknown", "revision": 0], profile: analysisProfile,
            modelSupported: Set((21...108).filter { modelSupportsUpper($0, base: frozenModelBase, time: time) }),
            sharedQualified: Set(eligible.filter { sharedComponentQualified($0, flags: UInt32(PROBE_POLY_SHARED_HARMONICS), candidates: eligible, time: time) }),
            modelBase: frozenModelBase,
            modelSnapshot: causalModelSnapshot(time: time)))
    }

    func observeAttackVoice(_ voice: ProbePolyNote, time: Double, windowMS: Double, growing: Bool) {
        let midi = Int(voice.midi)
        guard containsPolyMIDI(midi), lastDetectedOnset.isFinite, time >= lastDetectedOnset,
              time - lastDetectedOnset <= (extendedGuitarEnabled ? polyphonicAttackHorizon : correctionHorizon) + 2 * Double(hop) / rate else { return }
        let withinHorizon = time - lastDetectedOnset <= (extendedGuitarEnabled ? polyphonicAttackHorizon : correctionHorizon)
        guard (growing && withinHorizon) || attackEvidence[midi]?.onsetID == onsetID else { return }
        var e = attackEvidence[midi] ?? AttackEvidence(onsetID: onsetID, midi: midi)
        if e.firstObserved == 0 { e.firstObserved = time }
        if time > e.lastObserved { e.supportMS += 1000 * Double(hop) / rate }
        if growing && withinHorizon && time > e.lastGrowth { e.growthHops += 1; e.lastGrowth = time }
        e.lastObserved = time; e.windowMS = windowMS
        e.levelDB = voice.level_db; e.amplitude = voice.amplitude
        if voice.amplitude > e.peakAmplitude { e.peakAmplitude = voice.amplitude; e.peakLevelDB = voice.level_db }
        e.confidence = max(e.confidence, voice.confidence); e.harmonicSupport = max(e.harmonicSupport, voice.harmonic_support); e.flags |= voice.flags
        if !e.fundamentalGrowth && growing && withinHorizon && e.growthHops >= 3 && e.confidence >= 0.7 && e.harmonicSupport >= 2 {
            var independent = voice; independent.flags |= e.flags
            if componentHasPeriodicGrowth(independent, age: time - lastDetectedOnset) {
                let count = 2048, halfBin = rate / 2048 * 0.5
                e.fundamentalGrowth = scratch.withUnsafeBufferPointer { samples in
                    let fresh = probe_tone_amplitude(samples.baseAddress! + count, UInt32(count), rate, voice.frequency)
                    let lower = probe_tone_amplitude(samples.baseAddress! + count, UInt32(count), rate, voice.frequency - halfBin)
                    let upper = probe_tone_amplitude(samples.baseAddress! + count, UInt32(count), rate, voice.frequency + halfBin)
                    return fresh > max(lower, upper) && fresh > pow(10, fastPoly.rms_db / 20) * 0.035
                }
            }
        }
        attackEvidence[midi] = e
    }

    func observePartialCounterevidence(time: Double) {
        let age = time - lastDetectedOnset, count = 2048
        guard extendedGuitarEnabled, age >= 0.010, age <= polyphonicAttackHorizon,
              partialOnsetFrame >= causalEpoch + count, total - partialOnsetFrame + count <= ring.count else { return }
        var support = [ProbePartialSupport](repeating: ProbePartialSupport(), count: candidateCount)
        let length = support.withUnsafeMutableBufferPointer { out in scratch.withUnsafeBufferPointer { samples in
            probe_polyphonic_support(fastPolyDSP, samples.baseAddress!, rate, noiseGate.analysisThresholdDB,
                                     nil, 0, out.baseAddress!, UInt32(out.count))
        } }
        probe_poly_frame_end(fastPolyDSP) // Baseline extraction below rewrites scratch.
        for voice in support.prefix(Int(length)) {
            let midi = Int(voice.midi), index = midi - midiMinimum
            guard containsPolyMIDI(midi), voice.amplitude_measured, voice.local_peak,
                  voice.harmonic_support >= 2, voice.relative_rms_amplitude >= 0.035,
                  voice.level_db >= gateDB - 3 else { continue }
            // Both amplitudes use this fixed nominal f0. The baseline window
            // ends strictly before the onset and never uses NMF coefficients.
            if !partialBaseline[index].isFinite {
                let begin = (partialOnsetFrame - count) % ring.count
                copyRing(from: begin, count: count)
                partialBaseline[index] = scratch.withUnsafeBufferPointer {
                    probe_tone_amplitude($0.baseAddress!, UInt32(count), rate, voice.reference_frequency)
                }
            }
            let old = partialBaseline[index]
            guard voice.amplitude - old > max(0.0003, old * 0.16) else { continue }
            var e = partialEvidence[midi] ?? AttackEvidence(onsetID: onsetID, midi: midi)
            if e.firstObserved == 0 { e.firstObserved = time }
            if time > e.lastObserved { e.growthHops += 1; e.supportMS += 1000 * Double(hop) / rate }
            e.lastObserved = time; e.lastGrowth = time; e.windowMS = 1000 * Double(count) / rate
            e.amplitude = voice.amplitude; e.levelDB = voice.level_db
            if voice.amplitude > e.peakAmplitude { e.peakAmplitude = voice.amplitude; e.peakLevelDB = voice.level_db }
            e.harmonicSupport = max(e.harmonicSupport, voice.harmonic_support); e.spectralPeak = e.spectralPeak || voice.spectral_peak
            if voice.spectral_peak { e.spectralSupportHops += 1 }
            // A persistent coherent sidelobe between two real f0s is still
            // insufficient: observe at least two resolved FFT f0 peaks too.
            e.actualPartialSupport = e.growthHops >= 3 && e.spectralSupportHops >= 2; e.fundamentalGrowth = e.actualPartialSupport
            // Counter-only: do not create confidence or an attack component.
            partialEvidence[midi] = e
        }
    }

    func attackEvidenceJSON(_ evidence: [Int: AttackEvidence], notes: [Int], onset: Int) -> [[String: Any]] {
        let values = notes.compactMap { evidence[$0] }.filter { $0.onsetID == onset }
        let strongest = evidence.values.filter { $0.onsetID == onset }.map { $0.peakAmplitude }.max() ?? 0
        return values.map { e in
            ["onset_id": e.onsetID, "midi": e.midi, "level_db": e.levelDB, "amplitude": e.amplitude,
             "peak_level_db": e.peakLevelDB, "peak_amplitude": e.peakAmplitude,
             "relative_energy": strongest > 0 ? pow(e.peakAmplitude / strongest, 2) : 0,
             "confidence": e.confidence, "harmonic_support": e.harmonicSupport, "flags": e.flags, "growth_hops": e.growthHops, "fundamental_growth": e.fundamentalGrowth,
             "actual_partial_support": e.actualPartialSupport, "spectral_peak": e.spectralPeak,
             "spectral_support_hops": e.spectralSupportHops,
             "source": e.actualPartialSupport ? "actual_partial" : "sparse_template",
             "first_observed_host_seconds": e.firstObserved, "last_observed_host_seconds": e.lastObserved,
             "window_ms": e.windowMS, "support_ms": e.supportMS]
        }
    }

    func continuousExplanations(time: Double) -> [Int] {
        guard modelAvailable(time: time), !modelSilent else { return [] }
        return activeMIDIs.filter { (21...108).contains($0) && modelPositiveRows[$0 - 21] >= 2 }
    }

    func attackCandidateJSON(_ evidence: [Int: AttackEvidence], partial: [Int: AttackEvidence], explanatory: [Int], confirmed: [Int], onset: Int) -> [[String: Any]] {
        var combined = evidence
        for (midi, value) in partial where value.onsetID == onset && value.actualPartialSupport && !confirmed.contains(midi) {
            let old = combined[midi]
            var merged = value
            if let old = old, old.peakAmplitude >= value.peakAmplitude && old.fundamentalGrowth { merged = old }
            if let old = old, old.onsetID == onset && old.fundamentalGrowth {
                // Peak/source choice cannot erase another qualified source's
                // longer support or its first/last actual observation.
                merged.supportMS = max(old.supportMS, value.supportMS)
                merged.firstObserved = min(old.firstObserved, value.firstObserved)
                merged.lastObserved = max(old.lastObserved, value.lastObserved)
            }
            combined[midi] = merged
        }
        let midis = combined.values.filter { e in
            guard e.onsetID == onset else { return false }
            if confirmed.contains(e.midi) { return true }
            let sources = e.actualPartialSupport ? Set(confirmed + explanatory.filter { $0 != e.midi }) : Set(confirmed)
            let shadow = sources.contains { lower in
                let frequency = 440 * pow(2, Double(e.midi - 69) / 12)
                let other = 440 * pow(2, Double(lower - 69) / 12)
                // Direct scans do not establish another source inside the
                // two-bin Hann main lobe of an already confirmed partial.
                let harmonics = e.actualPartialSupport ? 12 : 8
                let mainLobe = rate / 2048 * (e.actualPartialSupport ? 2 : 1)
                if (1...harmonics).contains(where: { abs(frequency - other * Double($0)) < mainLobe }) { return true }
                guard lower < e.midi else { return false }
                let ratio = pow(2, Double(e.midi - lower) / 12), harmonic = ratio.rounded()
                return harmonic >= 2 && harmonic <= 8 && abs(1200 * log2(ratio / harmonic)) < 35
            }
            return e.growthHops >= 3 && (e.confidence >= 0.7 || e.actualPartialSupport) && e.harmonicSupport >= 2 && e.fundamentalGrowth && !shadow
        }.map { $0.midi }.sorted()
        return attackEvidenceJSON(combined, notes: midis, onset: onset)
    }

    func confirmPendingAttacks(_ notes: [ProbePolyNote], time: Double) {
        for slot in pendingAttacks.indices {
            var pending = pendingAttacks[slot]
            let age = time - pending.onset
            guard age >= 4096 / rate, age <= polyphonicAttackHorizon else { continue }
            var confirmed: Set<Int> = []
            for voice in notes {
                let midi = Int(voice.midi), index = midi - midiMinimum
                guard index >= 0, index < candidateCount, pending.eligible.contains(midi),
                      !pending.attacked.contains(midi), rawPolyFrames[index] >= 2,
                      voice.confidence >= 0.5, voice.level_db >= gateDB - 3 else { continue }
                if voice.flags & UInt32(PROBE_POLY_SHARED_HARMONICS) != 0 && !pending.sharedQualified.contains(midi) { continue }
                let old = pow(10, pending.baseline[index] / 20) * sqrt(2)
                guard voice.amplitude - old > max(0.0003, old * 0.16) else { continue }
                if (pending.baseline[index] >= noiseGate.closingDB || voice.flags & UInt32(PROBE_POLY_SHARED_HARMONICS) != 0) &&
                    !componentHasPeriodicGrowth(voice, age: age) { continue }
                confirmed.insert(midi)
            }
            let base = pending.primary >= 0 ? pending.primary : confirmed.min()
            if let fundamental = base, confirmed.union(pending.attacked).allSatisfy({ component in
                let ratio = pow(2, Double(component - fundamental) / 12), harmonic = ratio.rounded()
                return harmonic >= 1 && harmonic <= 8 && abs(1200 * log2(ratio / harmonic)) < 35
            }) {
                confirmed = confirmed.filter { $0 == fundamental || pending.modelBase == fundamental && pending.modelSupported.contains($0) }
            }
            if !confirmed.isEmpty { pending.attacked.formUnion(confirmed); pending.changed = true }
            pendingAttacks[slot] = pending
        }
    }

    func emitPendingAttacks(time: Double) {
        for slot in pendingAttacks.indices {
            var pending = pendingAttacks[slot]
            let final = time - pending.onset >= polyphonicAttackHorizon
            if pending.changed || (final && pending.emitted) {
                let decision = latest["decision_host_seconds"] as? Double ?? .nan
                if pending.firstRecognition == 0 && (!decision.isFinite || decision < pending.available) { continue }
                var revised = latest
                revised["frequency"] = 0.0; revised["midi"] = -1; revised["note"] = "—"
                revised["raw_frequency"] = 0.0; revised["raw_midi"] = -1; revised["raw_cents"] = 0.0
                revised["motion_prediction_cents"] = 0.0; revised["pitch_estimation_method"] = "none"
                revised["lead_observation"] = ["source": "none", "frequency": 0.0,
                    "observed_host_seconds": 0.0, "window_ms": 0.0, "source_end_frame": 0] as [String: Any]
                revised["cents"] = 0.0; revised["clarity"] = 0.0; revised["pitch_stable"] = false
                revised["onset_id"] = pending.onsetID; revised["onset_host_seconds"] = pending.onset
                revised["onset_available_host_seconds"] = pending.available; revised["onset_method"] = pending.method
                revised["onset_notes"] = pending.attacked.sorted()
                if pending.changed { pending.revision += 1 }
                revised["recognition_revision"] = pending.revision; revised["recognition_final"] = final
                revised["recognition_measured"] = true; revised["polyphonic_attack_measured"] = true
                revised["attack_revision_only"] = true
                var modelSnapshot = pending.modelSnapshot
                if let host = modelSnapshot["source_end_host_seconds"] as? Double, modelSnapshot["available"] as? Bool == true {
                    modelSnapshot["row_age_ms"] = max(0, (time - host) * 1000)
                }
                revised["causal_model"] = modelSnapshot
                revised["technique"] = pending.technique; revised["analysis_profile"] = pending.profile
                revised["onset_evidence"] = attackEvidenceJSON(pending.evidence, notes: pending.attacked.sorted(), onset: pending.onsetID)
                revised["onset_candidates"] = attackCandidateJSON(pending.evidence, partial: pending.partialEvidence, explanatory: pending.explanatoryMIDIs, confirmed: pending.attacked.sorted(), onset: pending.onsetID)
                revised["onset_evidence_complete"] = false
                revised["onset_evidence_observed_until_host_seconds"] = pending.observedUntil
                if pending.firstRecognition == 0 {
                    pending.firstRecognition = decision
                    pending.recognitionHost = pending.firstRecognition
                    pending.pitchAfterOnset = (time - pending.onset) * 1000
                    recordRecognitionLatency((pending.recognitionHost - pending.available) * 1000, onset: pending.onsetID)
                }
                revised["first_recognition_host_seconds"] = pending.firstRecognition
                revised["recognition_host_seconds"] = pending.recognitionHost
                revised["recognition_latency_ms"] = (pending.recognitionHost - pending.available) * 1000
                revised["sample_to_recognition_ms"] = (pending.recognitionHost - pending.onset) * 1000
                revised["pitch_after_onset_ms"] = pending.pitchAfterOnset
                onPitch?(revised)
                pending.changed = false; pending.emitted = true
            }
            pendingAttacks[slot] = pending
        }
        pendingAttacks.removeAll { time - $0.onset >= polyphonicAttackHorizon }
    }

    func updatePolyphony(time: Double, preferredMIDI: Int, preferredClarity: Double, directAttack: Bool = false) {
        currentSlidePair = nil
        guard !noiseGate.calibrating && noiseGate.isOpen else {
            gg_voice_reliability_reset(&outputReliability); outputSuppressedMIDIs = []
            pendingAttacks = []
            polyNotes = []; recoveredOutputNotes = []; activeMIDIs = []
            polyFrames = [Int](repeating: 0, count: candidateCount)
            stableSupportFrames = [Int](repeating: 0, count: candidateCount)
            fastLevels = [Double](repeating: -120, count: candidateCount)
            if extendedGuitarEnabled {
                componentGrowthFrames = [Int](repeating: 0, count: candidateCount)
                longGrowthFrames = [Int](repeating: 0, count: candidateCount)
                longLevels = [Double](repeating: -120, count: candidateCount)
                attackedComponents = []; attackNotes = []
            }
            return
        }
        let attackAge = time - lastDetectedOnset
        let attackHorizon = extendedGuitarEnabled ? polyphonicAttackHorizon : correctionHorizon
        let fastAttack = attackAge >= 0 && attackAge <= attackHorizon
        if total >= 2048 && (fastAttack || pitchCounter % 2 == 0) {
            copyWindow(2048)
            let start = probe_host_seconds()
            probe_poly_frame_begin(fastPolyDSP)
            fastPoly = scratch.withUnsafeBufferPointer { probe_polyphonic(fastPolyDSP, $0.baseAddress!, rate, noiseGate.analysisThresholdDB) }
            fastObservedHost = time.isFinite ? time : 0; fastSourceEndFrame = total
            if slidePairSpan != 0 {
                var pair = ProbeSlidePair()
                if probe_poly_slide_pair(fastPolyDSP, slidePairSpan == 12, &pair) { currentSlidePair = pair }
            }
            if fastAttack { observePartialCounterevidence(time: time) }
            probe_poly_frame_end(fastPolyDSP)
            fastDSPMilliseconds = (probe_host_seconds() - start) * 1000
            fastLevels = withUnsafeBytes(of: fastPoly.note_levels) { Array($0.bindMemory(to: Double.self).prefix(candidateCount)) }
            let values = withUnsafeBytes(of: fastPoly.notes) { Array($0.bindMemory(to: ProbePolyNote.self)) }
            if lastDetectedOnset.isFinite && time >= lastDetectedOnset {
                evidenceObservedUntil = time
                for voice in values.prefix(Int(fastPoly.count)) {
                    observeAttackVoice(voice, time: time, windowMS: 1000 * 2048 / rate, growing: false)
                }
            }
            let age = time - lastDetectedOnset
            if age >= 0.010 && age <= attackHorizon {
                var best = -1, bestGrowth = 0.0, preferredGrowth = 0.0
                var growing: Set<Int> = []
                for voice in values.prefix(Int(fastPoly.count)) {
                    let midi = Int(voice.midi), index = midi - Int(fastPoly.midi_min)
                    guard index >= 0 && index < Int(fastPoly.candidate_count) && voice.level_db >= gateDB - 3 && voice.confidence >= 0.5 else { continue }
                    let old = pow(10, attackBaseline[index] / 20) * sqrt(2)
                    let growth = max(0, voice.amplitude - old)
                    // The decaying old string may be loud, but adds no new energy.
                    if growth > max(0.0003, old * 0.16) {
                        if extendedGuitarEnabled && (attackBaseline[index] >= noiseGate.closingDB ||
                            voice.flags & UInt32(PROBE_POLY_SHARED_HARMONICS) != 0) &&
                            !componentHasPeriodicGrowth(voice, age: age) { continue }
                        if extendedGuitarEnabled { growing.insert(midi) }
                        if midi == preferredMIDI { preferredGrowth = growth }
                        if growth > bestGrowth { bestGrowth = growth; best = midi }
                    }
                    observeAttackVoice(voice, time: time, windowMS: 1000 * 2048 / rate,
                                       growing: growing.contains(midi) || (!extendedGuitarEnabled && growth > max(0.0003, old * 0.16)))
                }
                let independent = growing.filter { componentGrowthFrames[$0 - midiMinimum] >= 2 && (attackEvidence[$0]?.fundamentalGrowth ?? false) }.sorted()
                for lower in independent { for upper in independent where upper >= lower + 2 {
                    let ratio = pow(2, Double(upper - lower) / 12), harmonic = ratio.rounded()
                    if !(harmonic >= 2 && harmonic <= 8 && abs(1200 * log2(ratio / harmonic)) < 35) { polyphonicAttack = true }
                } }
                if extendedGuitarEnabled {
                    for index in 0..<candidateCount {
                        componentGrowthFrames[index] = growing.contains(index + midiMinimum) ? componentGrowthFrames[index] + 1 : 0
                    }
                }
                // An independently growing MPM fundamental is stronger evidence
                // than a high partial that the short spectral model split off.
                // A merely ringing old fundamental has no positive growth and
                // cannot use this preference to hide a newly plucked string.
                if containsPolyMIDI(preferredMIDI) && best > preferredMIDI && preferredGrowth >= bestGrowth * 0.20 && preferredGrowth > 0 {
                    let ratio = pow(2, Double(best - preferredMIDI) / 12)
                    let harmonic = ratio.rounded()
                    if harmonic >= 2 && harmonic <= 8 && abs(1200 * log2(ratio / harmonic)) < 35 { best = preferredMIDI }
                }
                // A 2048-point transient can split one stable pitch into an
                // adjacent semitone. When precise periodic evidence disagrees,
                // wait for the longer independent analysis instead of reporting
                // that neighbour as a new attack.
                if containsPolyMIDI(preferredMIDI) && abs(best - preferredMIDI) == 1 && preferredClarity >= 0.95 && !activeMIDIs.contains(best) {
                    best = -1
                }
                if directAttack && containsPolyMIDI(preferredMIDI) { best = preferredMIDI }
                foregroundFrames = best >= 0 && best == previousForeground ? foregroundFrames + 1 : (best >= 0 ? 1 : 0)
                previousForeground = best
                if foregroundFrames >= 3 {
                    foregroundMIDI = best
                    // Legacy single-lead feedback remains unchanged. Extended
                    // guitar additionally confirms each growing chord component
                    // against the independent longer-window analysis below.
                    if !extendedGuitarEnabled { attackNotes = [best] }
                }
            }
            // A nominal template frequency exists even for zero coefficients.
            // Keep a foreground voice only while it is actually still present.
            if foregroundMIDI >= 0 && !values.prefix(Int(fastPoly.count)).contains(where: {
                Int($0.midi) == foregroundMIDI && $0.level_db >= noiseGate.closingDB && $0.confidence >= 0.5
            }) {
                foregroundMIDI = -1
                if !extendedGuitarEnabled { attackNotes = [] }
            }
        }
        let longStride = polyphonicAttack && fastAttack ? 2 : 4
        if total >= 4096 && pitchCounter % longStride == 0 {
            copyWindow(4096)
            let start = probe_host_seconds()
            probe_poly_frame_begin(polyDSP)
            let rawPoly = scratch.withUnsafeBufferPointer { probe_polyphonic(polyDSP, $0.baseAddress!, rate, noiseGate.analysisThresholdDB) }
            let originalNotes = withUnsafeBytes(of: rawPoly.notes) { Array($0.bindMemory(to: ProbePolyNote.self).prefix(Int(rawPoly.count))) }
            let poly = refinePolyphony(rawPoly, count: 4096, time: time)
            probe_poly_frame_end(polyDSP)
            polyDSPMilliseconds = (probe_host_seconds() - start) * 1000
            let values = withUnsafeBytes(of: poly.notes) { Array($0.bindMemory(to: ProbePolyNote.self)) }
            // Negative model evidence only filters the continuous voice set.
            // Attack growth and old-onset confirmation keep the measured set.
            let notes = Array(values.prefix(Int(poly.count)))
            for voice in notes { observeAttackVoice(voice, time: time, windowMS: 1000 * 4096 / rate, growing: false) }
            let present = Set(notes.map { Int($0.midi) })
            if extendedGuitarEnabled {
                longLevels = withUnsafeBytes(of: rawPoly.note_levels) { Array($0.bindMemory(to: Double.self).prefix(candidateCount)) }
                var growing: Set<Int> = []
                if fastAttack {
                    for voice in notes {
                        let index = Int(voice.midi) - midiMinimum
                        guard index >= 0 && index < candidateCount && voice.confidence >= 0.5 && voice.level_db >= gateDB - 3 else { continue }
                        let old = pow(10, longAttackBaseline[index] / 20) * sqrt(2)
                        if voice.amplitude - old > max(0.0003, old * 0.16) &&
                            (modelRefinement["applied"] as? Bool != true || componentHasPeriodicGrowth(voice, age: attackAge)) &&
                            ((longAttackBaseline[index] < noiseGate.closingDB && voice.flags & UInt32(PROBE_POLY_SHARED_HARMONICS) == 0) || componentHasPeriodicGrowth(voice, age: attackAge)) {
                            growing.insert(Int(voice.midi))
                        }
                        observeAttackVoice(voice, time: time, windowMS: 1000 * 4096 / rate, growing: growing.contains(Int(voice.midi)))
                    }
                }
                for index in 0..<candidateCount {
                    longGrowthFrames[index] = growing.contains(index + midiMinimum) ? longGrowthFrames[index] + 1 : 0
                }
            }
            for index in 0..<Int(poly.candidate_count) {
                polyFrames[index] = present.contains(index + Int(poly.midi_min)) ? polyFrames[index] + 1 : 0
            }
            modelRejectedMIDIs = notes.filter { modelRejectsHarmonic($0, notes: notes, time: time) }.map { Int($0.midi) }
            let stableNotes = notes.filter { !modelRejectedMIDIs.contains(Int($0.midi)) }
            let previousCoreMIDIs = Set(polyNotes.compactMap { $0["midi"] as? Int })
            let recovered = recoverStableVoices(originalNotes, notes: stableNotes, time: time).prefix(max(0, 8 - stableNotes.count))
            let recoveredMIDIs = Set(recovered.map { Int($0.midi) })
            let continuousNotes = stableNotes + recovered
            let observedNotes: [[String: Any]] = continuousNotes.map { voice in
                let midi = Int(voice.midi)
                return ["midi": midi, "note": Self.noteName(midi), "frequency": voice.frequency,
                        "cents": voice.cents, "confidence": voice.confidence, "level_db": voice.level_db,
                        "stable": stableSupportFrames[midi - midiMinimum] >= 2,
                        "actual_partial_support": recoveredMIDIs.contains(midi),
                        "source": recoveredMIDIs.contains(midi) ? "causal_model_actual_partial" : "sparse_template",
                        "observed_host_seconds": time.isFinite ? time : 0,
                        "window_ms": 1000 * 4096 / rate, "source_end_frame": total,
                        "harmonic_support": voice.harmonic_support]
            }
            recoveredOutputNotes = observedNotes.filter { $0["actual_partial_support"] as? Bool == true }
            polyNotes = observedNotes.filter { $0["actual_partial_support"] as? Bool != true }.map { observation in
                var voice = observation
                voice["stable"] = previousCoreMIDIs.contains(voice["midi"] as! Int)
                return voice
            }
            activeMIDIs = polyNotes.filter { $0["stable"] as? Bool == true }.map { $0["midi"] as! Int }.sorted()
            if extendedGuitarEnabled && fastAttack && attackAge >= 4096 / rate {
                var confirmed: Set<Int> = []
                for voice in notes {
                    let index = Int(voice.midi) - midiMinimum
                    if index >= 0 && index < candidateCount && (componentGrowthFrames[index] >= 3 || longGrowthFrames[index] >= 3) &&
                        (polyFrames[index] >= 2 || (earlyPolyConfirmEnabled && polyFrames[index] >= 1 && componentGrowthFrames[index] >= 3 &&
                            modelSupportsAttack(Int(voice.midi), time: time) && attackEvidence[Int(voice.midi)]?.fundamentalGrowth == true && voice.frequency > 0 &&
                            Int((69 + 12 * log2(voice.frequency / 440)).rounded()) == Int(voice.midi))) &&
                        voice.confidence >= 0.5 && voice.level_db >= gateDB - 3 &&
                        (modelRefinement["applied"] as? Bool != true || componentHasPeriodicGrowth(voice, age: attackAge)) {
                        confirmed.insert(Int(voice.midi))
                    }
                }
                let preliminary = confirmed
                confirmed = confirmed.filter { midi in
                    guard let voice = notes.first(where: { Int($0.midi) == midi }) else { return false }
                    return sharedComponentQualified(midi, flags: voice.flags, candidates: preliminary, time: time)
                }
                // A lone harmonic family does not prove several strings. In
                // particular, a strong second partial of E3 is not an E4 pluck.
                // Nonharmonic chord components provide separate evidence; pure
                // octave stacks remain acoustically ambiguous and conservative.
                let base = directAttack && preferredClarity >= 0.90 && containsPolyMIDI(preferredMIDI) ? preferredMIDI : confirmed.min()
                if let fundamental = base, confirmed.allSatisfy({ component in
                    let ratio = pow(2, Double(component - fundamental) / 12)
                    let harmonic = ratio.rounded()
                    return harmonic >= 1 && harmonic <= 8 && abs(1200 * log2(ratio / harmonic)) < 35
                }) {
                    confirmed = confirmed.filter { $0 == fundamental || modelSupportsUpper($0, base: fundamental, time: time) }
                }
                attackedComponents.formUnion(confirmed)
                attackNotes = attackedComponents.sorted()
            }
            confirmPendingAttacks(originalNotes, time: time)
            polyDSPMilliseconds = (probe_host_seconds() - start) * 1000
        }
        updateOutputReliability(time: time)
        if chordsEnabled && total >= 4096 && pitchCounter % longStride == 0 { analyzeChord() }
    }

    static func noteName(_ midi: Int) -> String { pitchNames[(midi % 12 + 12) % 12] + String(midi / 12 - 1) }

    func componentHasPeriodicGrowth(_ voice: ProbePolyNote, age: Double) -> Bool {
        let frequency = voice.frequency
        let count = 2048, onsetSamples = Int(age * rate)
        guard frequency > 0, age >= 0, age <= polyphonicAttackHorizon,
              onsetSamples >= count, total >= onsetSamples + count else { return false }
        let before = (cursor - onsetSamples - count + ring.count * 2) % ring.count
        let after = (cursor - count + ring.count) % ring.count
        copyRing(from: before, count: count)
        copyRing(from: after, count: count, into: count)
        return scratch.withUnsafeBufferPointer { samples in
            let old = probe_tone_amplitude(samples.baseAddress!, UInt32(count), rate, frequency)
            let fresh = probe_tone_amplitude(samples.baseAddress! + count, UInt32(count), rate, frequency)
            guard fresh > max(0.0003, old * 1.25) else { return false }
            // A shared partial can receive a new template coefficient while
            // the underlying string is already ringing. Require its second
            // partial to grow too before treating it as another played voice.
            if voice.flags & UInt32(PROBE_POLY_SHARED_HARMONICS) != 0 {
                let oldSecond = probe_tone_amplitude(samples.baseAddress!, UInt32(count), rate, frequency * 2)
                let freshSecond = probe_tone_amplitude(samples.baseAddress! + count, UInt32(count), rate, frequency * 2)
                return freshSecond > max(0.0003, oldSecond * 1.25)
            }
            return true
        }
    }

    func hasPeriodicGrowth(_ pitch: ProbePitch, age: Double) -> Bool {
        guard pitch.frequency > 0, pitch.clarity >= 0.90, age >= 0, age < correctionHorizon,
              age * rate >= Double(actualPitchWindow),
              Double(actualPitchWindow) / rate >= 3 / pitch.frequency else { return false }
        let count = actualPitchWindow, onsetSamples = Int(age * rate)
        guard total >= onsetSamples + count else { return false }
        let before = (cursor - onsetSamples - count + ring.count * 2) % ring.count
        let after = (cursor - count + ring.count) % ring.count
        copyRing(from: before, count: count)
        copyRing(from: after, count: count, into: count)
        let amplitudes = scratch.withUnsafeBufferPointer { values in
            let old = probe_tone_amplitude(values.baseAddress!, UInt32(count), rate, pitch.frequency)
            let fresh = probe_tone_amplitude(values.baseAddress! + count, UInt32(count), rate, pitch.frequency)
            return (old, fresh)
        }
        let (old, fresh) = amplitudes
        let rms = pow(10, pitch.rms_db / 20)
        let midi = Int((69 + 12 * log2(pitch.frequency / 440)).rounded())
        if midi == preAttackMIDI && pitch.clarity >= 0.98 && fresh > rms * 0.35 &&
            fresh > max(0.0003, old * 1.25) && lastOnsetMethod != "periodic_recovery" {
            let halfBin = rate / Double(count) * 0.5
            let localPeak = scratch.withUnsafeBufferPointer { values in
                fresh > max(probe_tone_amplitude(values.baseAddress! + count, UInt32(count), rate, pitch.frequency - halfBin),
                            probe_tone_amplitude(values.baseAddress! + count, UInt32(count), rate, pitch.frequency + halfBin))
            }
            if localPeak { return true }
        }
        // A ringing old fundamental can rise modestly when a new harmonic
        // voice is picked. It needs its own partial or damping evidence below.
        if midi != preAttackMIDI && fresh > rms * 0.10 && fresh > max(0.0003, old * 1.25) {
            if pitch.clarity >= 0.95 { return true }
            // A less periodic new fundamental needs its own local peak as well
            // as independent growth; another voice's leakage is insufficient.
            let halfBin = rate / Double(count) * 0.5
            return scratch.withUnsafeBufferPointer { values in
                let lower = probe_tone_amplitude(values.baseAddress! + count, UInt32(count), rate, pitch.frequency - halfBin)
                let upper = probe_tone_amplitude(values.baseAddress! + count, UInt32(count), rate, pitch.frequency + halfBin)
                return fresh > max(lower, upper)
            }
        }
        guard pitch.clarity >= 0.95 else { return false }
        // Check that each growing partial has its own local peak. Leakage
        // from a nearby high note can also increase a fitted coefficient.
        func partialGrew(_ harmonic: Double) -> Bool {
            let amplitudes = scratch.withUnsafeBufferPointer { values in
                (probe_tone_amplitude(values.baseAddress!, UInt32(count), rate, pitch.frequency * harmonic),
                 probe_tone_amplitude(values.baseAddress! + count, UInt32(count), rate, pitch.frequency * harmonic))
            }
            if amplitudes.1 > max(0.0003, amplitudes.0 * 1.25) && amplitudes.1 > rms * 0.005 {
                let frequency = pitch.frequency * harmonic
                let halfBin = rate / Double(count) * 0.5
                let neighbors = scratch.withUnsafeBufferPointer { values in
                    (probe_tone_amplitude(values.baseAddress! + count, UInt32(count), rate, frequency - halfBin),
                     probe_tone_amplitude(values.baseAddress! + count, UInt32(count), rate, frequency + halfBin))
                }
                return amplitudes.1 > max(neighbors.0, neighbors.1)
            }
            return false
        }
        if partialGrew(3) {
            if partialGrew(5) || partialGrew(7) { return true }
            // New upper strings at 2f and 3f also generate 4f. Recover a damped
            // single-string repick only if f itself fell and is now growing again.
            if !extendedGuitarEnabled && lastOnsetMethod == "damped_recovery" && midi == preAttackMIDI &&
                count >= Int(ceil(8 * rate / pitch.frequency)) && partialGrew(2) && partialGrew(4) {
                let half = count / 2
                let growing = scratch.withUnsafeBufferPointer { values in
                    let early = probe_tone_amplitude(values.baseAddress! + count, UInt32(half), rate, pitch.frequency)
                    let late = probe_tone_amplitude(values.baseAddress! + 2 * count - half, UInt32(half), rate, pitch.frequency)
                    return early < old * 0.70 && late > max(0.0003, early * 1.18) && late > rms * 0.035
                }
                if growing { return true }
            }
        }
        guard fresh > rms * 0.10 else { return false }
        // A softer same-note repick can recover from damping without exceeding
        // the older note. Require a real fall/recovery of this fundamental too.
        let shortCount = max(512, Int(ceil(3 * rate / pitch.frequency)))
        let step = Int((0.008 * rate).rounded()), lookback = 6 * step
        let needed = onsetSamples + lookback + shortCount
        let ratio = pow(2, Double(preAttackMIDI - midi) / 12), harmonic = ratio.rounded()
        let sameComponent = midi == preAttackMIDI || (harmonic >= 2 && harmonic <= 8 && abs(1200 * log2(ratio / harmonic)) < 35)
        guard sameComponent, shortCount <= 2048, needed <= ring.count, total >= needed else { return false }
        var trough = Double.infinity, prior = 0.0, troughOffset = 1
        for offset in [1, 2, 3, 4, 6] {
            let begin = (cursor - onsetSamples - offset * step - shortCount + ring.count * 2) % ring.count
            copyRing(from: begin, count: shortCount)
            let amplitude = scratch.withUnsafeBufferPointer {
                probe_tone_amplitude($0.baseAddress!, UInt32(shortCount), rate, pitch.frequency)
            }
            if offset == 6 { prior = amplitude }
            else if amplitude < trough { trough = amplitude; troughOffset = offset }
        }
        if trough < prior * 0.60 && fresh > max(0.0003, trough * 1.25) { return true }
        // Refine the already-observed trough so a few samples of onset shift
        // cannot skip its minimum between the 8ms history grid points.
        let refinement = Int((0.002 * rate).rounded())
        for side in [-1, 1] {
            let distance = troughOffset * step + side * refinement
            let begin = (cursor - onsetSamples - distance - shortCount + ring.count * 2) % ring.count
            copyRing(from: begin, count: shortCount)
            let amplitude = scratch.withUnsafeBufferPointer {
                probe_tone_amplitude($0.baseAddress!, UInt32(shortCount), rate, pitch.frequency)
            }
            trough = min(trough, amplitude)
        }
        return trough < prior * 0.60 && fresh > max(0.0003, trough * 1.25)
    }

    // A changed pitch alone is not a new attack. Require a stable separated
    // component plus a real fundamental trough and an abrupt recovery in past
    // PCM. The previous confirmed principal stays owned by the envelope paths.
    func periodicRepick(_ pitch: ProbePitch, time: Double) -> Onset? {
        let midi = pitch.frequency > 0 ? Int((69 + 12 * log2(pitch.frequency / 440)).rounded()) : -1
        let cents = pitch.frequency > 0 ? (69 + 12 * log2(pitch.frequency / 440) - Double(midi)) * 100 : 0
        let steady = pitch.clarity >= 0.90 && midi == causalPitchMIDI && abs(cents - causalPitchCents) <= 8
        causalPitchFrames = pitch.clarity >= 0.90 ? (steady ? causalPitchFrames + 1 : 1) : 0
        causalPitchMIDI = midi; causalPitchCents = cents
        guard midi != recognitionMIDI, time.isFinite, midi >= 0, pitch.clarity >= 0.90, causalPitchFrames >= 2,
              activeMIDIs.contains(midi), noiseGate.isOpen, !noiseGate.calibrating,
              lastDetectedOnset.isFinite, time - lastDetectedOnset > onset.minimumInterval + 0.008 else { return nil }
        let count = max(512, Int(ceil(3 * rate / pitch.frequency)))
        let needed = count + Int(ceil(0.120 * rate))
        guard count <= 2048, needed <= ring.count, total - causalEpoch >= needed else { return nil }
        var old = 0.0, trough = Double.infinity, troughIndex = 0
        for index in recoveryOffsets.indices {
            let shift = Int((Double(recoveryOffsets[index]) * rate / 1000).rounded())
            let begin = (cursor - shift - count + ring.count * 2) % ring.count
            copyRing(from: begin, count: count)
            let amplitude = scratch.withUnsafeBufferPointer {
                probe_tone_amplitude($0.baseAddress!, UInt32(count), rate, pitch.frequency)
            }
            if index == 0 && amplitude <= 0.0003 { return nil }
            recoveryAmplitudes[index] = amplitude
            if index >= 12 { old = max(old, amplitude) }
            else if index > 0 && index <= 10 && time - Double(recoveryOffsets[index]) / 1000 > lastDetectedOnset + onset.minimumInterval && amplitude < trough {
                trough = amplitude; troughIndex = index
            }
        }
        let fresh = recoveryAmplitudes[0]
        guard trough < old * 0.60, fresh > max(0.0003, trough * 1.25), troughIndex > 0 else { return nil }
        var rise = 0.0, riseIndex = -1
        for index in 0..<troughIndex {
            let gain = recoveryAmplitudes[index] - recoveryAmplitudes[index + 1]
            if gain > rise { rise = gain; riseIndex = index }
        }
        guard riseIndex >= 0 else { return nil }
        var fall = 0.0
        for index in (riseIndex + 1)..<15 { fall = max(fall, recoveryAmplitudes[index + 1] - recoveryAmplitudes[index]) }
        guard rise > fall * 1.25 else { return nil }
        let begin = (cursor - count + ring.count) % ring.count
        copyRing(from: begin, count: count)
        let halfBin = rate / Double(count) * 0.5
        let localPeak = scratch.withUnsafeBufferPointer {
            fresh > max(probe_tone_amplitude($0.baseAddress!, UInt32(count), rate, pitch.frequency - halfBin),
                        probe_tone_amplitude($0.baseAddress!, UInt32(count), rate, pitch.frequency + halfBin))
        }
        guard localPeak else { return nil }
        // This is a signal estimate, not a chart time. Keep the original
        // sample's callback availability so evidence waiting remains measured.
        let shift = Int((Double(recoveryOffsets[riseIndex]) * rate / 1000).rounded())
        let evidenceIndex = (cursor - shift - 1 + ring.count) % ring.count
        guard sampleTimes[evidenceIndex].isFinite, sampleAvailableTimes[evidenceIndex].isFinite else { return nil }
        return Onset(time: sampleTimes[evidenceIndex], strength: 1,
                     availableTime: sampleAvailableTimes[evidenceIndex], reason: "periodic_recovery",
                     energyDB: pitch.rms_db, gateDB: noiseGate.effectiveDB, novelty: fresh / max(trough, 1e-12))
    }

    func analyzePitch(time: Double, availableTime: Double) {
        let start = probe_host_seconds()
        let legatoGateWasOpen = noiseGate.isOpen && !noiseGate.calibrating
        if let bank = guitarBank { feedGuitarBank(bank) }
        feedCausalModel()
        var result = ProbePitch()
        var usedAttackWindow = false
        var pitchMotion = false
        var motionPredictionCents = 0.0
        actualPitchWindow = window
        var age = time - lastDetectedOnset
        // A high note can be confirmed from a few cycles instead of waiting for
        // a complete low-E window. Never shorten below two-and-a-half cycles.
        if age >= 0 && age < 0.10 {
            let originalCount = min(2048, max(0, Int(age * rate)))
            let highCount = highAttackFrequency >= 300 ? max(512, Int(ceil(4 * rate / highAttackFrequency))) : originalCount
            let count = min(originalCount, highCount)
            func freshPitch(_ count: Int) -> ProbePitch? {
                guard count >= 256, let index = attackSizes.firstIndex(where: { $0 >= count }) else { return nil }
                copyWindow(count)
                let attack = scratch.withUnsafeBufferPointer {
                    probe_pitch_count(attackDSPs[index], $0.baseAddress!, UInt32(count), rate, noiseGate.analysisThresholdDB)
                }
                if attack.frequency > 0 && attack.clarity >= 0.90 && Double(count) / rate >= 2.5 / attack.frequency {
                    return attack
                }
                return nil
            }
            if let attack = freshPitch(count), count == originalCount || abs(1200 * log2(attack.frequency / highAttackFrequency)) < 35 {
                result = attack; actualPitchWindow = count; usedAttackWindow = true
            }
            if !usedAttackWindow && count != originalCount, let attack = freshPitch(originalCount) {
                result = attack; actualPitchWindow = originalCount; usedAttackWindow = true
            }
        }
        if !usedAttackWindow {
            copyWindow(window)
            result = scratch.withUnsafeBufferPointer { probe_pitch(pitchDSP, $0.baseAddress!, rate, noiseGate.analysisThresholdDB) }
        }
        analysisProfile = usedAttackWindow && result.frequency >= 300 ? "high_frequency" : "balanced"
        if age >= 0 && age < 0.10 && usedAttackWindow && result.frequency >= 300 && result.clarity >= 0.95 &&
            recognitionMIDI >= 64 && attackNotes == [recognitionMIDI] {
            highAttackFrequency = result.frequency
        }
        if total >= 4096 && window < 4096 && activeMIDIs.count <= 1 && !polyphonicAttack &&
            (noiseGate.isOpen || result.rms_db >= noiseGate.effectiveDB) &&
            (result.frequency <= 0 || result.frequency < 65) {
            copyWindow(4096)
            let low = scratch.withUnsafeBufferPointer { probe_pitch(polyDSP, $0.baseAddress!, rate, noiseGate.analysisThresholdDB) }
            if low.frequency > 0 && low.frequency < 110 && low.clarity >= 0.95 {
                result = low; actualPitchWindow = 4096; analysisProfile = "low_frequency"
            }
        }
        // A verified fast trajectory may bridge a single estimator dropout.
        // The reference expires after four hops; every output still needs new
        // agreeing 2.5/3- and 4-cycle raw observations. The separately diagnosed
        // endpoint prediction below never feeds back into these references.
        let fastReferenceFresh = fastMotionFrequency > 0 && fastMotionTime >= lastDetectedOnset && time >= fastMotionTime && time - fastMotionTime <= Double(4 * hop) / rate + 1e-9
        let previousMotionFrequency = fastReferenceFresh ? fastMotionFrequency : ((latest["pitch_stable"] as? Bool ?? false) ? (latest["raw_frequency"] as? Double ?? latest["frequency"] as? Double ?? 0) : 0)
        if age >= 0.10 && noiseGate.isOpen && attackNotes.count <= 1 && !polyphonicAttack &&
            previousMotionFrequency > 0 {
            let previous = previousMotionFrequency
            let ordinary = result
            let movement = ordinary.frequency > 0 ? 1200 * log2(ordinary.frequency / previous) : 0
            let referenceCount = max(512, Int(ceil(4 * rate / previous)))
            var count = max(256, Int(ceil(2.5 * rate / previous)))
            func motionPitch(_ count: inout Int) -> ProbePitch? {
                for attempt in 0..<2 {
                    guard count <= 2048, total >= count, let index = attackSizes.firstIndex(where: { $0 >= count }) else { return nil }
                    copyWindow(count)
                    let pitch = scratch.withUnsafeBufferPointer {
                        probe_pitch_count(attackDSPs[index], $0.baseAddress!, UInt32(count), rate, noiseGate.analysisThresholdDB)
                    }
                    guard pitch.frequency > 0, pitch.clarity >= 0.95 else { return nil }
                    if Double(count) / rate >= 2.5 / pitch.frequency { return pitch }
                    // A descending f0 makes the previous-f0 window too short.
                    // Refit once at the actually observed cycle requirement.
                    if attempt == 0 { count = max(count + 1, Int(ceil(2.5 * rate / pitch.frequency))) }
                }
                return nil
            }
            if (abs(movement) > 0.5 || ordinary.clarity < 0.90 || fastReferenceFresh) && referenceCount <= 2048 && total >= referenceCount {
                var moving = motionPitch(&count)
                if moving == nil { count = max(512, Int(ceil(3 * rate / previous))); moving = motionPitch(&count) }
                if let moving = moving, let index = attackSizes.firstIndex(where: { $0 >= referenceCount }) {
                    let step = 1200 * log2(moving.frequency / previous)
                    copyWindow(referenceCount)
                    let reference = scratch.withUnsafeBufferPointer {
                        probe_pitch_count(attackDSPs[index], $0.baseAddress!, UInt32(referenceCount), rate, noiseGate.analysisThresholdDB)
                    }
                    let slope = reference.frequency > 0 ? 1200 * log2(moving.frequency / reference.frequency) : 0
                    let ordinaryAgrees = ordinary.clarity < 0.90 || (ordinary.frequency > 0 && abs(1200 * log2(moving.frequency / ordinary.frequency)) < 300)
                    let steep = abs(step) > 30 && abs(slope) > 20 && step * slope > 0
                    if reference.frequency > 0 && reference.clarity >= 0.90 && abs(step) < 200 &&
                        abs(slope) < 120 && (steep || fastReferenceFresh) && ordinaryAgrees {
                        if steep { fastMotionFrequency = moving.frequency; fastMotionTime = time }
                        if steep && referenceCount > count { motionPredictionCents = max(-50, min(50, 0.75 * slope * Double(count) / Double(referenceCount - count))) }
                        result = moving; actualPitchWindow = count; analysisProfile = "pitch_motion"; pitchMotion = true
                    }
                }
            }
        }
        if !pitchMotion && age >= 0.10 && noiseGate.isOpen && attackNotes.count <= 1 && !polyphonicAttack &&
            (latest["pitch_stable"] as? Bool ?? false), let previous = latest["raw_frequency"] as? Double ?? latest["frequency"] as? Double,
            previous > 0 && result.frequency > 0 && result.clarity >= 0.90 {
            let movement = 1200 * log2(result.frequency / previous)
            let count = max(512, Int(ceil(4 * rate / result.frequency)))
            if abs(movement) > 0.5 && abs(movement) < 300 && count <= 2048 && total >= count,
               let index = attackSizes.firstIndex(where: { $0 >= count }) {
                copyWindow(count)
                let moving = scratch.withUnsafeBufferPointer {
                    probe_pitch_count(attackDSPs[index], $0.baseAddress!, UInt32(count), rate, noiseGate.analysisThresholdDB)
                }
                if moving.frequency > 0 && moving.clarity >= 0.95 && abs(1200 * log2(moving.frequency / result.frequency)) < 300 &&
                    abs(1200 * log2(moving.frequency / previous)) < 160 {
                    result = moving; actualPitchWindow = count; analysisProfile = "pitch_motion"
                    pitchMotion = true
                }
            }
        }
        let wasCalibrating = noiseGate.calibrating
        // A chord may have no single fundamental while separated voices remain
        // stable. They protect noise learning only, never gate opening or attacks.
        // The long-window voices refresh every four hops and clear on resets.
        let polyVoiced = polyNotes.contains {
            ($0["stable"] as? Bool ?? false) && ($0["confidence"] as? Double ?? 0) >= 0.5 &&
                ($0["level_db"] as? Double ?? -120) >= noiseGate.closingDB
        }
        noiseGate.observe(db: result.rms_db, voiced: result.frequency > 0 || polyVoiced, duration: Double(hop) / rate)
        let recoveryStart = probe_host_seconds()
        if availableTime.isFinite, let event = periodicRepick(result, time: time) {
            onset.acceptPeriodic(event)
            registerOnset(event)
            periodicAttackMIDI = causalPitchMIDI
            age = time - event.time
        }
        let recoveryElapsed = (probe_host_seconds() - recoveryStart) * 1000
        let elapsed = (probe_host_seconds() - start) * 1000
        let monoMIDI = result.frequency > 0 && result.clarity >= 0.90 ? Int((69 + 12 * log2(result.frequency / 440)).rounded()) : -1
        let periodicGrowth = hasPeriodicGrowth(result, age: age)
        // Growth is evidence of an attack, not a requirement for its amplitude
        // to keep increasing on every subsequent stable pitch frame.
        if periodicGrowth { periodicAttackMIDI = monoMIDI }
        // Retain strong, independently confirmed periodic evidence while it
        // remains present; a later harmonic residual cannot overwrite it.
        // Bridge lower-clarity stability frames while growth is not yet confirmed.
        // Once confirmed, use the original strong-evidence threshold so a
        // provisional subharmonic cannot keep blocking a later correction.
        let continuationClarity = recognitionMIDI == periodicAttackMIDI ? 0.95 : 0.90
        let periodicContinuation = periodicAttackMIDI >= 0 && monoMIDI == periodicAttackMIDI &&
            result.clarity >= continuationClarity && age >= 0 && age < 0.25
        let directAttack = periodicGrowth || periodicContinuation
        pitchCounter += 1; updatePolyphony(time: time, preferredMIDI: monoMIDI, preferredClarity: result.clarity,
                                         directAttack: directAttack)
        if polyphonicAttack && age >= 0 && age <= polyphonicAttackHorizon { analysisProfile = "polyphonic" }
        if onsetID > 0 && techniqueFedTotal < total {
            while techniqueFedTotal < total {
                let position = techniqueFedTotal % ring.count
                let count = min(total - techniqueFedTotal, ring.count - position)
                ring.withUnsafeBufferPointer { samples in
                    _ = technique_detector_feed(&technique, samples.baseAddress! + position, count)
                }
                techniqueFedTotal += count
            }
        }
        var f = wasCalibrating || noiseGate.calibrating || !noiseGate.isOpen ? 0 : result.frequency
        var foregroundLead = false
        var rejection = noiseGate.calibrating ? "calibrating" : (!noiseGate.isOpen ? "gate_closed" : "aperiodic")
        if noiseGate.calibrating || !noiseGate.isOpen { clearChord() }
        if !noiseGate.isOpen { gateNoteMIDI = -1 }
        if noiseGate.isOpen && !noiseGate.calibrating && containsPolyMIDI(foregroundMIDI) && age >= 0 && age < 0.25 && !directAttack && !pitchMotion {
            let current = f > 0 ? Int((69 + 12 * log2(f / 440)).rounded()) : -1
            if current != foregroundMIDI {
                let index = foregroundMIDI - Int(fastPoly.midi_min)
                let frequencies = withUnsafeBytes(of: fastPoly.frequencies) { Array($0.bindMemory(to: Double.self)) }
                if frequencies[index] > 0 { f = frequencies[index]; foregroundLead = true }
            }
        }
        if f > 0 {
            let candidateMIDI = Int((69 + 12 * log2(f / 440)).rounded())
            if result.rms_db >= noiseGate.effectiveDB || gateNoteMIDI < 0 { gateNoteMIDI = candidateMIDI }
            else if candidateMIDI != gateNoteMIDI { f = 0; rejection = "below_open_new_note" }
        }
        if f > 0 { rejection = "none" }
        let decisionTime = decisionClock()
        var cents = 0.0, midi = -1
        if f > 0 {
            let fractional = 69 + 12 * log2(f / 440)
            midi = Int(fractional.rounded()); cents = (fractional - Double(midi)) * 100
            // Rounded semitone agreement alone is insufficient while a weak
            // first candidate is still moving in frequency.
            let steady = !awaitingPitch || result.clarity >= 0.95 || abs(cents - (latest["raw_cents"] as? Double ?? latest["cents"] as? Double ?? cents)) <= 8
            validPitchFrames = midi == lastPitchMIDI && steady ? validPitchFrames + 1 : 1
            lastPitchMIDI = midi
            let stable = validPitchFrames >= 2 && age >= 2 / f
            // A provisional result may be corrected by actual new spectral
            // evidence. It never creates a second attack or a second statistic.
            let freshWindow = age * rate >= Double(actualPitchWindow) && Double(actualPitchWindow) / rate >= 2 / f
            let newComponent = foregroundMIDI == midi && foregroundFrames >= 3
            let existedBefore = midi == preAttackMIDI || (containsPolyMIDI(midi) && attackBaseline[midi - midiMinimum] >= noiseGate.closingDB)
            let attackEvidence = (freshWindow && (!existedBefore || directAttack)) || newComponent
            let first = awaitingPitch && stable && attackEvidence && (extendedGuitarEnabled || result.clarity >= 0.90)
            let corrected = !awaitingPitch && stable && attackEvidence && recognitionMIDI != midi && age < correctionHorizon
            if (first || corrected) && lastOnsetAvailable.isFinite && decisionTime >= lastOnsetAvailable {
                pitchAfterOnset = max(0, age * 1000); awaitingPitch = false
                recognitionLatency = (decisionTime - lastOnsetAvailable) * 1000
                sampleToRecognition = (decisionTime - lastDetectedOnset) * 1000
                recognitionHost = decisionTime; recognitionMIDI = midi; recognitionRevision += 1
                if periodicGrowth { periodicAttackMIDI = midi }
                if first { firstRecognitionHost = decisionTime }
                recordRecognitionLatency(recognitionLatency, onset: onsetID)
            }
        } else { validPitchFrames = 0; lastPitchMIDI = -1 }
        if directAttack && midi == monoMIDI && recognitionMIDI == midi {
            if !extendedGuitarEnabled { attackNotes = [midi] }
            else if containsPolyMIDI(midi) {
                // Before the first fully post-attack polyphonic window, adjacent
                // MPM estimates are revisions of one voice, not a double stop.
                // Independent voices can still be added by the long-window path.
                if age < min(correctionHorizon, 4096 / rate) && recognitionRevision > 1 {
                    for other in (midi - 2)...(midi + 2) where other != midi && attackedComponents.contains(other) {
                        // A rolled double stop can still contain the first voice.
                        if componentGrowthFrames[other - midiMinimum] < 3 || !activeMIDIs.contains(other) {
                            attackedComponents.remove(other)
                        }
                    }
                }
                attackedComponents.insert(midi)
                attackNotes = attackedComponents.sorted()
            }
        }
        let measuredComponents = extendedGuitarEnabled && !attackNotes.isEmpty && onsetID > 0
        if measuredComponents && firstRecognitionHost == 0 && lastOnsetAvailable.isFinite && decisionTime >= lastOnsetAvailable {
            // A real chord may have no single high-clarity MPM fundamental.
            // Its independently growing, stable components still provide a
            // measured recognition event for this same physical attack.
            pitchAfterOnset = max(0, age * 1000); awaitingPitch = false
            recognitionLatency = (decisionTime - lastOnsetAvailable) * 1000
            sampleToRecognition = (decisionTime - lastDetectedOnset) * 1000
            recognitionHost = decisionTime; firstRecognitionHost = decisionTime
            recognitionMIDI = attackNotes.contains(midi) ? midi : attackNotes[0]
            recognitionRevision += 1
            recordRecognitionLatency(recognitionLatency, onset: onsetID)
        }
        // Bounded causal endpoint prediction is output-only: every recognition,
        // growth, stability and next-hop reference above uses the raw MPM f0.
        let prediction = f > 0 && pitchMotion ? motionPredictionCents : 0
        let outputFrequency = f > 0 ? f * pow(2, prediction / 1200) : 0
        let outputFractional = outputFrequency > 0 ? 69 + 12 * log2(outputFrequency / 440) : -1
        let outputMIDI = outputFrequency > 0 ? Int(outputFractional.rounded()) : -1
        let outputCents = outputFrequency > 0 ? (outputFractional - Double(outputMIDI)) * 100 : 0
        var outputNotes = continuousOutputNotes()
        let outputStable = projectVibration(&outputNotes, midi: outputMIDI, stable: validPitchFrames >= 2 || pitchMotion)
        let outputMIDIs = outputNotes.filter { $0["stable"] as? Bool == true }.map { $0["midi"] as! Int }.sorted()
        latest = ["frequency": outputFrequency, "note": outputMIDI >= 0 ? Self.noteName(outputMIDI) : "—", "midi": outputMIDI, "cents": outputCents,
                  "raw_frequency": f, "raw_midi": midi, "raw_cents": cents,
                  "lead_observation": ["source": f > 0 && time.isFinite ? (foregroundLead ? "fast_polyphonic_foreground" : "mpm") : "none",
                    "frequency": f > 0 && time.isFinite ? f : 0.0,
                    "observed_host_seconds": f > 0 && time.isFinite ? (foregroundLead ? fastObservedHost : time) : 0.0,
                    "window_ms": f > 0 && time.isFinite ? 1000 * Double(foregroundLead ? 2048 : actualPitchWindow) / rate : 0.0,
                    "source_end_frame": f > 0 && time.isFinite ? (foregroundLead ? fastSourceEndFrame : total) : 0] as [String: Any],
                  "motion_prediction_cents": prediction, "pitch_estimation_method": prediction != 0 ? "mpm_motion_endpoint_prediction" : "mpm",
                  "clarity": result.clarity, "rms_db": result.rms_db, "peak": result.peak,
                  "clipping": result.peak >= 0.99, "dsp_ms": elapsed,
                  "window_ms": 1000 * Double(actualPitchWindow) / rate, "hop_ms": 1000 * Double(hop) / rate,
                  "analysis_age_ms": time.isFinite ? max(0, (decisionTime - time) * 1000) : -1,
                  "sample_host_seconds": time.isFinite ? time : 0, "available_host_seconds": availableTime.isFinite ? availableTime : 0,
                  "pitch_after_onset_ms": pitchAfterOnset, "pitch_stable": outputStable,
                  "onset_method": lastOnsetMethod, "onset_id": onsetID, "recognition_latency_ms": recognitionLatency, "sample_to_recognition_ms": sampleToRecognition,
                  "recognition_host_seconds": recognitionHost, "first_recognition_host_seconds": firstRecognitionHost,
                  "recognition_revision": recognitionRevision, "recognition_final": age >= (extendedGuitarEnabled ? polyphonicAttackHorizon : correctionHorizon),
                  "decision_host_seconds": decisionTime,
                  "recognition_measured": recognitionLatency >= 0 && (recognitionMIDI == midi || measuredComponents),
                  "attack_revision_only": false,
                  "polyphonic_attack_measured": measuredComponents,
                  "onset_host_seconds": lastDetectedOnset.isFinite ? lastDetectedOnset : 0,
                  "onset_available_host_seconds": lastOnsetAvailable.isFinite ? lastOnsetAvailable : 0,
                  "timestamp_valid": time.isFinite, "discontinuities": discontinuities,
                  "pitch_rejection": rejection, "noise_gate": noiseGate.json,
                  "notes": outputNotes, "active_midis": outputMIDIs, "onset_notes": attackNotes,
                  "polyphony_count": outputNotes.count, "polyphonic_dsp_ms": polyDSPMilliseconds,
                  "fast_polyphonic_dsp_ms": fastDSPMilliseconds,
                  "polyphonic_window_ms": 1000 * 4096 / rate,
                  "extended_guitar": extendedGuitarEnabled, "poly_midi_min": midiMinimum,
                  "poly_candidate_count": candidateCount]
        latest["analysis_profile"] = analysisProfile
        latest["causal_model"] = causalModelSnapshot(time: time)
        latest["onset_evidence"] = attackEvidenceJSON(attackEvidence, notes: attackNotes, onset: onsetID)
        latest["onset_candidates"] = attackCandidateJSON(attackEvidence, partial: partialEvidence, explanatory: continuousExplanations(time: time), confirmed: attackNotes, onset: onsetID)
        let evidenceHorizon = extendedGuitarEnabled ? polyphonicAttackHorizon : correctionHorizon
        latest["onset_evidence_complete"] = age >= evidenceHorizon && evidenceObservedUntil >= lastDetectedOnset + evidenceHorizon
        latest["onset_evidence_observed_until_host_seconds"] = evidenceObservedUntil
        if let value = technique_detector_result(&technique)?.pointee {
            latest["technique"] = ["onset_id": value.onset_id, "label": String(cString: technique_detector_label(value.label)), "model": TECHNIQUE_DETECTOR_MODEL_VERSION,
                                   "experimental": true, "score_eligible": false,
                                   "confidence": value.confidence, "observed_ms": value.observed_ms, "final": value.final,
                                   "revision": value.revision, "decay_db": value.decay_db, "periodicity": value.periodicity,
                                   "abrupt_drop_db": value.abrupt_drop_db]
        }
        if tuningEnabled {
            updateTuning(time: time)
            latest["tuning"] = tuning
        }
        latest["periodic_recovery_dsp_ms"] = recoveryElapsed
        // Keep latest on the current observation and emit it last. Historical
        // attack evidence is explicitly excluded from continuous-pitch input.
        emitPendingAttacks(time: time)
        var current = latest
        if let pair = currentSlidePair, fastSourceEndFrame == total {
            current["ridge_pair"] = ["midi": [pair.midi.0, pair.midi.1],
                                     "support": [Int(pair.support.0), Int(pair.support.1)],
                                     "rival": pair.rival, "rival_midi": pair.rival_midi,
                                     "phase": pair.phase, "phase_voice": Int(pair.phase_voice),
                                     "window_ms": fastPoly.window_ms,
                                     "end_frame": total] as [String: Any]
        }
        if lowLegatoWitnessEnabled {
            feedLowLegato(gateWasOpen: legatoGateWasOpen)
            current["low_legato_epoch"] = lowLegatoEpoch
            if !lowLegatoFrames.isEmpty && decisionTime.isFinite && time <= decisionTime + 1e-6 {
                current["low_legato_observations"] = lowLegatoFrames.map { frame -> [String: Any] in
                    ["midi": Int(frame.value.midi),
                     "source_begin_host_seconds": frame.begin,
                     "source_end_host_seconds": frame.end,
                     "support": frame.value.support, "margin": frame.value.margin,
                     "periodicity": frame.value.periodicity, "odd_partials": Int(frame.value.odd_partials)]
                }
            }
        }
        if let phase = phaseLegatoObservation(gateWasOpen: legatoGateWasOpen, time: time, decision: decisionTime,
                                               measured: recognitionLatency >= 0 && (recognitionMIDI == midi || measuredComponents)) {
            current["phase_legato"] = phase
        }
        if let pair = bendPairObservation(gateWasOpen: legatoGateWasOpen, time: time, available: availableTime,
                                          decision: decisionTime) {
            current["bend_pair"] = pair
        }
        onPitch?(current)
    }

    func clearChord() {
        guard chord["name"] as? String != "—" || (chord["score"] as? Double ?? 0) != 0 else { return }
        chord = ["name": "—", "score": 0.0, "margin": 0.0, "chroma": [Double](repeating: 0, count: 12)]
    }

    func analyzeChord() {
        guard !noiseGate.calibrating && noiseGate.isOpen else { clearChord(); return }
        var mask: UInt16 = 0
        let notes = continuousOutputNotes()
        let midis = notes.filter { $0["stable"] as? Bool == true }.map { $0["midi"] as! Int }
        for midi in midis { mask |= UInt16(1) << UInt16(midi % 12) }
        let result = probe_chord_classify(mask, Int32(midis.min() ?? -1))
        guard result.root >= 0, let quality = probe_chord_quality_name(result.quality) else { clearChord(); return }
        var chroma = [Double](repeating: 0, count: 12)
        for voice in notes where voice["stable"] as? Bool == true {
            let midi = voice["midi"] as? Int ?? 40
            chroma[midi % 12] += voice["confidence"] as? Double ?? 0
        }
        let maximum = chroma.max() ?? 1
        if maximum > 0 { chroma = chroma.map { $0 / maximum } }
        var remaining = result.alternatives, otherRoot: Int32 = 0
        var alternatives: [String] = []
        while let suffix = probe_chord_take_alternative(&remaining, &otherRoot) {
            alternatives.append(pitchNames[Int(otherRoot)] + String(cString: suffix))
        }
        chord = ["name": pitchNames[Int(result.root)] + String(cString: quality), "alternatives": alternatives,
                 "score": result.score, "margin": result.margin, "ambiguous": result.margin < 0.01,
                 "chroma": chroma, "window_ms": 1000 * 4096 / rate,
                 "dsp_ms": polyDSPMilliseconds, "experimental": true,
                 "method": "separated_pitch_classes"]
    }

    // Use only stable simultaneous voices. Never infer a name from the score
    // or enable the lab's independent chord-analysis mode during gameplay.
    private func inputChordName() -> String {
        guard noiseGate.isOpen, !noiseGate.calibrating,
              let notes = latest["active_midis"] as? [Int], notes.count >= 2 else { return "" }
        var mask: UInt16 = 0
        for midi in notes { mask |= UInt16(1) << UInt16(midi % 12) }
        var root: Int32 = 0
        guard let quality = probe_input_chord(mask, &root) else { return "" }
        return pitchNames[Int(root)] + String(cString: quality)
    }

    var json: [String: Any] {
        var value = latest
        if inputDisplayEnabled {
            var bands = Self.silentSpectrum
            if noiseGate.isOpen && !noiseGate.calibrating {
                let count = probe_input_bins(lineSpectrum, ring, Int32(ring.count), Int32(cursor),
                                             UInt64(total), rate, &inputBins)
                probe_input_bands(inputBins, count, rate, &bands)
                if inputBinsEnabled {
                    value["input_fft_size"] = Int(PROBE_LINE_FFT)
                    value["input_bins"] = Array(inputBins.prefix(Int(count)))
                }
            }
            value["input_spectrum"] = bands
            value["input_chord"] = inputChordName()
        }
        value["extended_guitar"] = extendedGuitarEnabled
        value["poly_midi_min"] = midiMinimum; value["poly_candidate_count"] = candidateCount
        value["chord"] = chordsEnabled ? chord : ["name": "已关闭", "chroma": [Double](repeating: 0, count: 12)]
        var publicNotes = continuousOutputNotes()
        applyVibration(&publicNotes)
        value["polyphony"] = ["notes": publicNotes, "window_ms": 1000 * 4096 / rate,
                              "dsp_ms": polyDSPMilliseconds, "fast_dsp_ms": fastDSPMilliseconds,
                              "method": "sparse_harmonic_nnls", "experimental": true,
                              "midi_min": midiMinimum, "candidate_count": candidateCount,
                              "max_voices": extendedGuitarEnabled ? 8 : 6]
        value["rate"] = rate; value["noise_gate"] = noiseGate.json; value["onset_detector"] = onset.diagnostics
        let sorted = recognitionTimes.sorted()
        value["recognition_stats"] = ["count": sorted.count,
            "median_ms": percentile(sorted, 0.5), "p95_ms": percentile(sorted, 0.95)]
        // The waveform is display-only: sample it at UI frame rate, not at every
        // 256-sample pitch event or in the Core Audio callback.
        if inputDisplayEnabled && inputWaveformEnabled {
            var points = [Int32](repeating: 0, count: Int(PROBE_SCOPE_POINTS))
            probe_input_scope(ring, Int32(ring.count), Int32(cursor), UInt64(total), rate, &points)
            value["waveform_pcm16"] = points
        } else if total >= window {
            let start = (cursor - window + ring.count) % ring.count
            value["waveform"] = stride(from: 0, to: window, by: max(1, window / 180)).map { ring[(start + $0) % ring.count] }
        }
        return value
    }
}
