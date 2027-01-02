import Foundation

extension IntegratedFrame {
    private func notes(_ mask: UInt64) -> [Int] {
        (0..<51).compactMap { mask & (1 << $0) == 0 ? nil : $0 + 38 }
    }

    private func keyed(_ mask: UInt64, _ value: (Int) -> Any) -> [String: Any] {
        var out = [String: Any]()
        for m in notes(mask) { out[String(m)] = value(m - 38) }
        return out
    }

    func attach(to event: inout [String: Any], rate: Double, pitch: Bool) {
        event["integrated_edge"] = Int(edge)
        if blocked {
            event["integrated_blocked"] = true
            return
        }
        if pitch {
            var ids = [String: Int]()
            withUnsafeBytes(of: owner) { bytes in
                for (i, id) in bytes.bindMemory(to: Int32.self).enumerated() where id != 0 {
                    ids[String(i + 38)] = Int(id)
                }
            }
            event["ownership"] = ids
            if have_view && (measured || !previous_blocked) {
                event["u15"] = withUnsafeBytes(of: view) { $0.bindMemory(to: UInt64.self).map(notes) }
            }
        }
        if absent != 0 { event["u23"] = keyed(absent) { _ in true } }
        if pair_count > 0 {
            var keys = [String: Int]()
            withUnsafeBytes(of: pairs) { bytes in
                for key in bytes.bindMemory(to: Int32.self).prefix(Int(pair_count)) { keys[String(key)] = 1 }
            }
            event["u42"] = keys
        }
        if forecast == 0 && extra == 0 { return }
        event["integrated_step"] = 128 / rate
        withUnsafeBytes(of: age) { bytes in
            let ages = bytes.bindMemory(to: Int32.self)
            if forecast != 0 {
                event["u44"] = keyed(forecast) { [Int(ages[$0]), renewed & (1 << $0) != 0] as [Any] }
            }
            if extra != 0 {
                event["u48"] = [keyed(support) { Int(ages[$0]) }, keyed(extra) { _ in 1 }]
            }
        }
    }

    func publish(rate: Double, sample: Double, available: Double, decision: Double,
                 epoch: Int, send: ([String: Any]) -> Void) {
        let full = edge % 512 == 0
        let pulse = edge % 256 != 0 && measured && view.1 != 0 && !previous_blocked
        let snapshot = full || (held != 0 && !previous_blocked)
        guard (full && starts != 0) || pulse || snapshot else { return }
        var base: [String: Any] = ["type": "joint_pitch_set", "gate_open": true, "stream_expert": true,
            "discontinuities": epoch, "sample_host_seconds": sample, "source_host_seconds": sample,
            "onset_host_seconds": sample, "pcm_available_host_seconds": available,
            "available_host_seconds": available, "decision_host_seconds": decision]
        attach(to: &base, rate: rate, pitch: false)
        if full && starts != 0 {
            var attack = base
            attack["onset_host_seconds"] = sample - Double(offset) / rate
            attack["onset_notes"] = notes(starts)
            send(attack)
        }
        if pulse {
            var event = base
            attach(to: &event, rate: rate, pitch: true)
            event["integrated_pulse"] = true
            send(event)
        }
        if snapshot {
            base["presence_snapshot"] = true
            base["present_midis"] = notes(held)
            send(base)
        }
    }
}
