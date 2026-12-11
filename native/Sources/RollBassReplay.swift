#if ROLL_BASS_REPLAY
import Foundation

/// Score-conditioned acoustic telemetry for file replay. It does not change the
/// analyzer's pitch stream or consume a gameplay decision.
final class RollBassReplay {
    static let rate = 44_100.0

    private struct Row: Decodable {
        let revision: Int
        let anchor_frame: Int
        let midis: [Int32]
        let activation_frame: Int?
    }

    private struct Plan {
        let row: Row
        let start: Int
        let end: Int
        let anchor: Int
    }

    private final class Bank {
        let pointer: OpaquePointer
        let count: Int
        let bytes: Int
        var lastUsed: Int

        init(midis: [Int32], lastUsed: Int) throws {
            guard let bank = midis.withUnsafeBufferPointer({ gg_roll_bass_bank_create($0.baseAddress, $0.count) })
            else { throw LabError.message("Cannot prepare projected bass kernels.") }
            pointer = bank
            count = gg_roll_bass_bank_candidates(bank)
            bytes = gg_roll_bass_bank_bytes(bank)
            self.lastUsed = lastUsed
        }

        deinit { gg_roll_bass_bank_destroy(pointer) }
    }

    private final class Group {
        let plan: Plan
        let bank: Bank
        let pointer: OpaquePointer
        var remaining: Int

        init(plan: Plan, bank: Bank) throws {
            guard let group = gg_roll_bass_group_create(bank.pointer, UInt64(plan.anchor),
                                                       UInt64(plan.row.activation_frame ?? 0))
            else { throw LabError.message("Cannot initialize projected bass history.") }
            self.plan = plan
            self.bank = bank
            pointer = group
            remaining = bank.count
        }

        deinit { gg_roll_bass_group_destroy(pointer) }
    }

    private let plans: [Plan]
    private let filter: OpaquePointer
    private let bankLimit = 8
    private let groupLimit = 32
    private var banks: [[Int32]: Bank] = [:]
    private var active: [Group] = []
    private var next = 0
    private var lastHost: Double?
    private var resetFrame = 0
    private var recentOnsets: [(onset: Onset, id: Int, epoch: Int)] = []
    private var edges = [GGRollBassEdge](repeating: GGRollBassEdge(), count: 6)
    private var hits = 0
    private var misses = 0
    private var evictions = 0
    private var peakBankBytes = 0
    private var unavailableGroups = 0
    private var setupMilliseconds = 0.0
    private var witnessCount = 0
    private var hopCPU: [Double] = []

    init(path: String, frames: Int, sampleRate: Double) throws {
        guard sampleRate == Self.rate else {
            throw LabError.message("--roll-bass-plan requires 44.1 kHz replay audio.")
        }
        let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        var revisions: Set<Int> = []
        plans = try rows.map { row in
            guard row.revision > 0, revisions.insert(row.revision).inserted,
                  (0..<frames).contains(row.anchor_frame),
                  (2...6).contains(row.midis.count), Set(row.midis).count == row.midis.count,
                  row.midis.allSatisfy({ (0...127).contains($0) }),
                  (0..<frames).contains(row.activation_frame ?? 0) else {
                throw LabError.message("Invalid projected bass score revision \(row.revision).")
            }
            let window = gg_roll_bass_window(UInt64(row.anchor_frame))
            return Plan(row: row, start: Int(window.first_frame), end: Int(window.final_frame),
                        anchor: Int(window.anchor_frame))
        }.sorted { ($0.start, $0.row.revision) < ($1.start, $1.row.revision) }
        guard let handle = gg_roll_bass_filter_create() else {
            throw LabError.message("Cannot initialize projected bass input history.")
        }
        filter = handle
    }

    deinit { gg_roll_bass_filter_destroy(filter) }

    func noteOnset(_ onset: Onset, id: Int, epoch: Int) {
        recentOnsets.removeAll { $0.onset.time < onset.time - 0.25 || $0.epoch != epoch }
        recentOnsets.append((onset, id, epoch))
    }

    private func arm(_ plan: Plan) throws {
        let key = plan.row.midis.sorted()
        guard key.contains(where: { (38...52).contains($0) }) else { return }
        if let bank = banks[key] {
            hits += 1
            bank.lastUsed = next
            if bank.count > 0 { active.append(try Group(plan: plan, bank: bank)) }
            return
        }
        if banks.count == bankLimit {
            let idle = banks.filter { entry in !active.contains { $0.bank === entry.value } }
            guard let victim = idle.min(by: { $0.value.lastUsed < $1.value.lastUsed }) else {
                unavailableGroups += 1
                return
            }
            banks.removeValue(forKey: victim.key)
            evictions += 1
        }
        let start = probe_host_seconds()
        let bank = try Bank(midis: key, lastUsed: next)
        setupMilliseconds += (probe_host_seconds() - start) * 1000
        misses += 1
        banks[key] = bank
        peakBankBytes = max(peakBankBytes, banks.values.reduce(0) { $0 + $1.bytes })
        if bank.count > 0 { active.append(try Group(plan: plan, bank: bank)) }
    }

    func consume(samples: UnsafePointer<Float>, firstFrame: Int, count: Int,
                 times: [Double], availability: [Double], epoch: Int,
                 emit: ([String: Any]) -> Void) throws {
        if let last = lastHost, abs(times[0] - last - 1 / Self.rate) > 0.001 {
            resetFrame = firstFrame
            gg_roll_bass_filter_reset(filter)
            unavailableGroups += active.count
            active.removeAll(keepingCapacity: true)
        }
        for i in 0..<count {
            let frame = firstFrame + i + 1
            guard let history = gg_roll_bass_filter_push(filter, UInt64(frame - 1), samples[i]) else { continue }
            active.removeAll { $0.remaining == 0 || frame > $0.plan.end }
            while next < plans.count && plans[next].start <= frame {
                let plan = plans[next]
                next += 1
                guard active.count < groupLimit, plan.start == frame, plan.start >= resetFrame else {
                    unavailableGroups += 1
                    continue
                }
                try arm(plan)
            }
            if active.isEmpty { continue }
            let available = availability[i]
            let sampleHost = times[i] + 1 / Self.rate
            for group in active {
                let started = probe_host_seconds()
                let observed = edges.withUnsafeMutableBufferPointer {
                    gg_roll_bass_group_observe(group.pointer, UInt64(frame), history, $0.baseAddress)
                }
                hopCPU.append((probe_host_seconds() - started) * 1000)
                guard observed > 0 else { continue }
                group.remaining -= observed
                for edge in edges.prefix(observed) {
                    let estimate = sampleHost - (Double(frame) - edge.estimated_frame) / Self.rate
                    let owner = recentOnsets.filter {
                        $0.epoch == epoch && $0.onset.availableTime <= available + 1e-6 &&
                        $0.onset.time >= estimate - 0.032 && $0.onset.time <= estimate + 0.020
                    }.min { abs($0.onset.time - estimate) < abs($1.onset.time - estimate) }
                    emit(["type": "roll_bass_witness", "midi": Int(edge.midi), "plan_revision": group.plan.row.revision,
                          "owner_onset_id": owner?.id ?? 0, "discontinuities": epoch,
                          "source_end_frame": frame, "sample_host_seconds": sampleHost,
                          "estimated_host_seconds": estimate, "observed_host_seconds": available,
                          "level": Double(edge.level), "cents": Double(edge.cents)])
                    witnessCount += 1
                }
            }
        }
        lastHost = times[count - 1]
    }

    var summary: [String: Any] {
        let timings = hopCPU.sorted()
        return ["witnesses": witnessCount, "cache_hits": hits, "cache_misses": misses, "cache_evictions": evictions,
                "peak_kernel_cache_bytes": peakBankBytes, "unavailable_groups": unavailableGroups,
                "kernel_setup_total_ms": setupMilliseconds, "group_hops": timings.count,
                "group_hop_p50_ms": percentile(timings, 0.5), "group_hop_p95_ms": percentile(timings, 0.95),
                "group_hop_p99_ms": percentile(timings, 0.99)]
    }
}
#endif
