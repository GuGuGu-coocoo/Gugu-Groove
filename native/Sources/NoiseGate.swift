import Foundation

struct NoiseGate {
    var manualDB: Double
    var automatic: Bool
    var marginDB: Double
    private(set) var floorDB = -80.0
    private(set) var elapsed = 0.0
    private(set) var calibrating = false
    private(set) var calibrated = false
    private(set) var calibrationID = 0
    private(set) var isOpen = false
    private var belowCloseSeconds = 0.0
    private var unvoicedSeconds = 0.0
    private var lastUnvoicedDB: Double?
    let holdSeconds = 0.12
    private var levels: [Double] = []

    init(manualDB: Double, automatic: Bool = false, marginDB: Double = 10) {
        self.manualDB = manualDB; self.automatic = automatic; self.marginDB = marginDB
        if automatic { calibrate() }
    }

    var effectiveDB: Double { automatic ? min(-12, max(-80, floorDB + marginDB)) : manualDB }
    var closingDB: Double {
        automatic && calibrated ? min(effectiveDB, max(floorDB + 1.5, effectiveDB - 6)) : max(-96, effectiveDB - 6)
    }
    var analysisThresholdDB: Double { isOpen ? -120 : effectiveDB }

    mutating func configure(manualDB: Double, automatic: Bool, marginDB: Double, recalibrate: Bool) {
        let newlyAutomatic = automatic && !self.automatic
        self.manualDB = manualDB; self.automatic = automatic; self.marginDB = marginDB
        isOpen = false; belowCloseSeconds = 0; unvoicedSeconds = 0
        lastUnvoicedDB = nil
        if newlyAutomatic || recalibrate { calibrate() }
        else if !automatic { calibrating = false; levels = [] }
    }

    mutating func calibrate() {
        calibrationID += 1
        elapsed = 0; levels = []; calibrating = true; calibrated = false
        isOpen = false; belowCloseSeconds = 0; unvoicedSeconds = 0
        lastUnvoicedDB = nil
    }

    mutating func observe(db: Double, voiced: Bool, duration: Double) {
        guard db.isFinite else { return }
        let bounded = min(0, max(-120, db))
        if calibrating {
            levels.append(bounded); elapsed += duration
            if elapsed >= 2 {
                floorDB = percentile(levels.sorted(), 0.2)
                levels = []; calibrating = false; calibrated = true
                if !automatic { manualDB = min(-12, max(-80, floorDB + marginDB)) }
            }
        } else if automatic && calibrated {
            if voiced {
                // A held note or its voiced tail must never raise the noise floor.
                unvoicedSeconds = 0
                lastUnvoicedDB = nil
            } else {
                if let previous = lastUnvoicedDB, abs(bounded - previous) <= 3 {
                    unvoicedSeconds = min(1, unvoicedSeconds + duration)
                } else {
                    unvoicedSeconds = 0
                }
                lastUnvoicedDB = bounded
                // Reject brief attacks/spikes, then follow persistent non-tonal noise
                // even if it has risen beyond the old gate or already opened it.
                if bounded <= floorDB {
                    floorDB += (bounded - floorDB) * (1 - exp(-duration / 3))
                } else if unvoicedSeconds >= 0.5 {
                    floorDB += (bounded - floorDB) * (1 - exp(-duration / 0.8))
                }
            }
        }
        if calibrating { isOpen = false; return }
        if !isOpen {
            if bounded >= effectiveDB { isOpen = true; belowCloseSeconds = 0 }
        } else if bounded >= closingDB {
            belowCloseSeconds = 0
        } else {
            belowCloseSeconds += duration
            if belowCloseSeconds >= holdSeconds { isOpen = false; belowCloseSeconds = 0 }
        }
    }

    var json: [String: Any] {
        ["automatic": automatic, "manual_db": manualDB, "effective_db": effectiveDB,
         "noise_floor_db": floorDB, "margin_db": marginDB, "calibrating": calibrating,
         "noise_floor_measured": calibrated,
         "calibration_id": calibrationID,
         "close_db": closingDB, "gate_open": isOpen, "hold_ms": holdSeconds * 1000,
         "calibration_remaining_s": calibrating ? max(0, 2 - elapsed) : 0]
    }
}
