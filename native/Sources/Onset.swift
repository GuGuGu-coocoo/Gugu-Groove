import Foundation

struct Onset {
    let time: Double
    let strength: Double
    let availableTime: Double
    let reason: String
    let band: Int
    let energyDB: Double
    let gateDB: Double
    let novelty: Double

    init(time: Double, strength: Double, availableTime: Double? = nil,
         reason: String = "energy", band: Int = -1,
         energyDB: Double = -120, gateDB: Double = -120, novelty: Double = 0) {
        self.time = time; self.strength = strength; self.availableTime = availableTime ?? time
        self.reason = reason; self.band = band; self.energyDB = energyDB
        self.gateDB = gateDB; self.novelty = novelty
    }

    var diagnostics: [String: Any] {
        ["reason": reason, "band": band, "energy_db": energyDB,
         "threshold_db": gateDB, "novelty": novelty]
    }
}

private struct OnsetBand {
    var b0 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    mutating func configure(frequency: Double, rate: Double) {
        let omega = 2 * Double.pi * frequency / rate
        let alpha = sin(omega) / 4.0
        let denominator = 1 + alpha
        b0 = alpha / denominator; b2 = -b0
        a1 = -2 * cos(omega) / denominator; a2 = (1 - alpha) / denominator
        x1 = 0; x2 = 0; y1 = 0; y2 = 0
    }

    mutating func feed(_ x: Double) -> Double {
        let y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
}

struct OnsetDetector {
    static let bandFrequencies: [Double] = [75, 110, 165, 247, 370, 555, 832, 1248, 1872, 2808]
    private static let rapidAttackDefault = true
    private static let bins = 20
    private static let channels = 11
    private static let fallBins = 128
    private static let fallBlock = 16
    private static let fallBlocks = fallBins / fallBlock
    private var filters = [OnsetBand](repeating: OnsetBand(), count: 10)
    private var sums = [Double](repeating: 0, count: channels)
    private var energies = [Double](repeating: 0, count: channels * bins)
    private var energySums = [Double](repeating: 0, count: channels)
    private var baselines = [Double](repeating: 1e-12, count: channels)
    private var peaks = [Double](repeating: 1e-12, count: channels)
    private var delayed = [Double](repeating: 1e-12, count: channels * 6)
    private var current = [Double](repeating: 0, count: channels)
    private var recentFalls = [Double](repeating: 0, count: channels * fallBins)
    private var fallBlockPeaks = [Double](repeating: 0, count: channels * fallBlocks)
    private var fallCursor = 0
    private var crossingHistory = [Double](repeating: 0, count: bins)
    private var crossingSum = 0.0, zeroCrossingRate = 0.0
    private var crossings = 0, previousSample = 0.0
    private var cursor = 0, delayCursor = 0, count = 0, targetCount = 44
    private var fractionalBin = 0.0
    private var configuredRate = 0.0
    private var configuredGateDB = Double.nan
    private var gateEnergy = 0.0
    private var binTime = Double.nan
    private var lastOnset = -Double.infinity
    private var dampingAt = -Double.infinity
    private var dampingLow = Double.infinity
    private var notchSince = -Double.infinity
    private var notchAt = -Double.infinity
    private var quietSince = -Double.infinity
    private var settledSince = -Double.infinity
    private var quietArmed = true
    private var riseArmed = true
    private var selectedBand = -1
    private var lastReason = "warming_up"
    private var lastRise = 0.0
    private var events = 0
    private var belowGateBins = 0
    private var suppressedBins = 0
    private var invalidBins = 0
    private let rapidAttackEnabled = Self.rapidAttackDefault

    mutating func acceptPeriodic(_ event: Onset) {
        lastOnset = event.time; quietArmed = false; riseArmed = false
        dampingAt = -.infinity; dampingLow = .infinity
        notchAt = -.infinity; notchSince = -.infinity; settledSince = -.infinity
        events += 1; selectedBand = -1; lastReason = event.reason; lastRise = event.novelty
    }

    var minimumInterval = 0.060

    private func recentFallPeak(channel: Int, writingBlock: Int) -> Double {
        let firstBin = channel * Self.fallBins + writingBlock * Self.fallBlock
        let firstPeak = channel * Self.fallBlocks
        var peak = 0.0
        for index in firstBin..<(firstBin + Self.fallBlock) { peak = max(peak, recentFalls[index]) }
        for block in 0..<Self.fallBlocks where block != writingBlock {
            peak = max(peak, fallBlockPeaks[firstPeak + block])
        }
        return peak
    }

    private func rapidAttackBrightness(recentEnergy: Double, priorEnergy: Double) -> Bool {
        var recentBands = 0.0, priorBands = 0.0
        for channel in 5..<Self.channels {
            for back in 1...5 {
                let recent = (cursor - back + Self.bins) % Self.bins
                let prior = (cursor - back - 10 + Self.bins) % Self.bins
                recentBands += energies[channel * Self.bins + recent]
                priorBands += energies[channel * Self.bins + prior]
            }
        }
        return recentBands * priorEnergy > 1.6 * priorBands * recentEnergy && recentBands > 0.015 * recentEnergy
    }

    mutating func feed(_ sample: Float, time: Double, availableTime: Double,
                       rate: Double, gateDB: Double) -> Onset? {
        guard rate.isFinite && rate > 0 && gateDB.isFinite else { return nil }
        if configuredRate != rate {
            configuredRate = rate
            for index in filters.indices { filters[index].configure(frequency: Self.bandFrequencies[index], rate: rate) }
            fractionalBin = rate / 1000
            targetCount = max(1, Int(fractionalBin)); fractionalBin -= Double(targetCount)
        }
        if configuredGateDB != gateDB {
            configuredGateDB = gateDB; gateEnergy = pow(10, gateDB / 10)
        }
        if count == 0 { binTime = time }
        let value = sample.isFinite ? Double(sample) : 0
        if !time.isFinite || !availableTime.isFinite || !sample.isFinite { binTime = .nan }
        if (value > 0 && previousSample < 0) || (value < 0 && previousSample > 0) { crossings += 1 }
        previousSample = value
        sums[0] += value * value
        for index in filters.indices {
            let filtered = filters[index].feed(value)
            sums[index + 1] += filtered * filtered
        }
        count += 1
        guard count >= targetCount else { return nil }
        for channel in 0..<Self.channels {
            let offset = channel * Self.bins + cursor
            let binEnergy = sums[channel] / Double(count)
            energySums[channel] += binEnergy - energies[offset]
            energies[offset] = binEnergy; sums[channel] = 0
            current[channel] = max(0, energySums[channel] / Double(Self.bins))
        }
        let binCrossingRate = Double(crossings) / Double(count)
        crossingSum += binCrossingRate - crossingHistory[cursor]
        crossingHistory[cursor] = binCrossingRate
        zeroCrossingRate = max(0, crossingSum / Double(Self.bins)); crossings = 0
        count = 0; cursor = (cursor + 1) % Self.bins
        fractionalBin += rate / 1000
        targetCount = max(1, Int(fractionalBin)); fractionalBin -= Double(targetCount)

        let energy = current[0]
        var shortEnergy = 0.0, priorShortEnergy = 0.0
        for back in 1...5 {
            shortEnergy += energies[(cursor - back + Self.bins) % Self.bins]
            priorShortEnergy += energies[(cursor - back - 10 + Self.bins) % Self.bins]
        }
        shortEnergy /= 5; priorShortEnergy /= 5
        if shortEnergy < peaks[0] * 0.035 {
            if !notchSince.isFinite && priorShortEnergy > peaks[0] * 0.30 { notchSince = binTime }
            if notchSince.isFinite && binTime - notchSince >= 0.008 { notchAt = binTime }
        } else { notchSince = -.infinity }
        if binTime - notchAt > 0.040 { notchAt = -.infinity }
        let rise = energy / max(baselines[0], gateEnergy * 0.1)
        if energy < gateEnergy * 0.55 {
            if !quietSince.isFinite { quietSince = binTime }
            if binTime - quietSince >= 0.010 { quietArmed = true }
        } else { quietSince = -.infinity }
        if rise < 1.10 {
            if !settledSince.isFinite { settledSince = binTime }
            if binTime - settledSince >= 0.012 { riseArmed = true }
        } else { settledSince = -.infinity }

        var bandWinner = -1, bandNovelty = 0.0
        for channel in 1..<Self.channels {
            let level = current[channel]
            let reference = max(baselines[channel], gateEnergy * 0.0004)
            let fast = level / max(delayed[channel * 6 + delayCursor], gateEnergy * 0.0004)
            let novelty = level / reference
            let novelBand = (novelty > 2.2 && fast > 1.35) || (novelty > 2.0 && fast > 1.5)
            if level > max(gateEnergy * 0.01, energy * 0.002) && novelBand &&
               level - delayed[channel * 6 + delayCursor] > peaks[channel] * 0.12 && novelty > bandNovelty {
                bandWinner = channel - 1; bandNovelty = novelty
            }
        }
        var shapeDot = 0.0, shapeCurrent = 0.0, shapeBaseline = 0.0
        var strongestBand = 1
        for channel in 1..<Self.channels {
            shapeDot += current[channel] * baselines[channel]
            shapeCurrent += current[channel] * current[channel]
            shapeBaseline += baselines[channel] * baselines[channel]
            if current[channel] > current[strongestBand] { strongestBand = channel }
        }
        let changedShape = shapeDot * shapeDot < shapeCurrent * shapeBaseline * 0.9801
        let fastRise = energy - delayed[delayCursor]
        let writingBlock = fallCursor / Self.fallBlock
        let startsBlock = fallCursor % Self.fallBlock == 0
        for channel in 0..<Self.channels {
            let delta = current[channel] - delayed[channel * 6 + delayCursor]
            let fall = max(0, -delta)
            let blockIndex = channel * Self.fallBlocks + writingBlock
            recentFalls[channel * Self.fallBins + fallCursor] = fall
            fallBlockPeaks[blockIndex] = startsBlock ? fall : max(fallBlockPeaks[blockIndex], fall)
        }
        fallCursor = (fallCursor + 1) % Self.fallBins
        let recentFall = recentFallPeak(channel: 0, writingBlock: writingBlock)
        let abruptRise = fastRise > recentFall * 1.5
        let rearticulation = rise > 1.25 && fastRise > peaks[0] * 0.20 && fastRise > recentFall * 1.7 &&
            shortEnergy > priorShortEnergy * 3
        let fullAttack = quietArmed || (riseArmed &&
            ((rise > 1.5 && fastRise > peaks[0] * 0.12 && abruptRise) || rearticulation))
        if energy < delayed[delayCursor] * 0.55 && energy < peaks[0] * 0.4 && binTime - lastOnset >= minimumInterval {
            if !dampingAt.isFinite { dampingAt = binTime; dampingLow = energy }
        }
        if dampingAt.isFinite {
            if energy < dampingLow { dampingLow = energy; dampingAt = binTime }
            if energy <= dampingLow * 4 && energy <= peaks[0] * 0.05 { dampingAt = binTime }
            if binTime - dampingAt > 0.060 { dampingAt = -.infinity; dampingLow = .infinity }
        }
        let tail = min(Self.channels - 2, strongestBand + 3)
        let harmonicRecovery = current[tail] * current[tail] >
            current[tail - 1] * current[tail + 1] * 1.02
        var dampingRise = peaks[0] * 0.08
        if dampingLow < peaks[0] * 0.035 { dampingRise = min(dampingRise, dampingLow * 2) }
        let dampedRecovery = (changedShape || harmonicRecovery || notchAt.isFinite) &&
            dampingAt.isFinite && binTime - dampingAt >= 0.004 &&
            energy > dampingLow * 3 && fastRise > dampingRise && zeroCrossingRate < 0.30
        var abruptBandRise = false
        if bandWinner >= 0 {
            let channel = bandWinner + 1
            let bandFall = recentFallPeak(channel: channel, writingBlock: writingBlock)
            let asymmetry = bandNovelty > 2.2 ? 1.25 : 1.5
            abruptBandRise = current[channel] - delayed[channel * 6 + delayCursor] > bandFall * asymmetry
        }
        let spectralAttack = bandWinner >= 0 && zeroCrossingRate < 0.30 && abruptBandRise
        selectedBand = spectralAttack ? bandWinner : -1
        lastRise = spectralAttack ? bandNovelty : rise
        let valid = binTime.isFinite && availableTime.isFinite
        let aboveGate = energy > gateEnergy
        let age = binTime - lastOnset
        let separated = age >= 0.049 || priorShortEnergy < peaks[0] * 0.10
        let ready = age >= minimumInterval ||
            (rapidAttackEnabled && minimumInterval == 0.060 && age >= 0.042 && separated && aboveGate && spectralAttack &&
             rise > 2.0 && shortEnergy > priorShortEnergy * 1.9 && abruptRise && fastRise > peaks[0] * 0.18 &&
             rapidAttackBrightness(recentEnergy: shortEnergy, priorEnergy: priorShortEnergy))
        var result: Onset?
        if valid && aboveGate && ready && (fullAttack || spectralAttack || dampedRecovery) {
            lastOnset = binTime; quietArmed = false; riseArmed = false
            dampingAt = -.infinity; dampingLow = .infinity
            notchAt = -.infinity; notchSince = -.infinity
            settledSince = -.infinity; events += 1
            lastReason = fullAttack ? "energy_rise" : (spectralAttack ? "band_novelty" : "damped_recovery")
            result = Onset(time: binTime, strength: min(100, energy / max(gateEnergy, 1e-12)),
                           availableTime: availableTime, reason: lastReason, band: selectedBand,
                           energyDB: 10 * log10(max(energy, 1e-12)), gateDB: gateDB,
                           novelty: lastRise)
        } else if !valid {
            invalidBins += 1; lastReason = "invalid_timestamp"
        } else if !aboveGate {
            belowGateBins += 1; lastReason = "below_shared_gate"
        } else if !ready {
            suppressedBins += 1; lastReason = "refractory"
        } else {
            lastReason = "no_new_attack"
        }
        for channel in 0..<Self.channels {
            baselines[channel] += (current[channel] - baselines[channel]) * 0.02
            peaks[channel] = max(current[channel], peaks[channel] * 0.998)
            delayed[channel * 6 + delayCursor] = current[channel]
        }
        delayCursor = (delayCursor + 1) % 6
        return result
    }

    var diagnostics: [String: Any] {
        ["threshold_db": configuredGateDB.isFinite ? configuredGateDB : -120,
         "energy_db": 10 * log10(max(current[0], 1e-12)),
         "band_energy_db": current.dropFirst().map { 10 * log10(max($0, 1e-12)) },
         "band_baseline_db": baselines.dropFirst().map { 10 * log10(max($0, 1e-12)) },
         "band_peak_db": peaks.dropFirst().map { 10 * log10(max($0, 1e-12)) },
         "band_centers_hz": Self.bandFrequencies,
         "last_band": selectedBand, "novelty": lastRise, "reason": lastReason,
         "quiet_armed": quietArmed, "rise_armed": riseArmed,
         "zero_crossing_rate": zeroCrossingRate,
         "energy_smoothing_ms": Self.bins, "analysis_hop_ms": 1,
         "minimum_interval_ms": minimumInterval * 1000, "events": events,
         "below_gate_bins": belowGateBins, "refractory_bins": suppressedBins,
         "invalid_bins": invalidBins, "method": "shared_gate_multiband_periodic" ]
    }
}
