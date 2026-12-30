// Mirror the Windows pitch and joint_pitch_set packets at the same sample edges.
extension IntegratedFrame {
    private func notes(_ bits: UInt64) -> [Int] {
        var result: [Int] = []
        var mask = bits
        while mask != 0 {
            result.append(mask.trailingZeroBitCount + 38)
            mask &= mask - 1
        }
        return result
    }

    func addEvidence(to event: inout [String: Any], rate: Double, pitch: Bool) {
        event["integrated_edge"] = edge
        if blocked { event["integrated_blocked"] = true; return }
        if pitch {
            var ownership: [String: Int32] = [:]
            withUnsafeBytes(of: owner) { bytes in
                for (i, value) in bytes.bindMemory(to: Int32.self).enumerated() where value != 0 {
                    ownership[String(i + 38)] = value
                }
            }
            event["ownership"] = ownership
            if have_view && (measured || !previous_blocked) {
                event["u15"] = [view.0,view.1,view.2,view.3,view.4].map(notes)
            }
        }
        if absent != 0 {
            event["u23"] = Dictionary(uniqueKeysWithValues: notes(absent).map { (String($0), true) })
        }
        if pair_count > 0 {
            var entries: [String: Int] = [:]
            withUnsafeBytes(of: pairs) { bytes in
                for key in bytes.bindMemory(to: Int32.self).prefix(Int(pair_count)) { entries[String(key)] = 1 }
            }
            event["u42"] = entries
        }
        guard forecast != 0 || extra != 0 else { return }
        event["integrated_step"] = 128.0 / rate
        withUnsafeBytes(of: age) { bytes in
            let ages = bytes.bindMemory(to: Int32.self)
            if forecast != 0 {
                var history: [String: [Any]] = [:]
                for m in notes(forecast) {
                    history[String(m)] = [ages[m-38], (renewed >> (m-38)) & 1 != 0]
                }
                event["u44"] = history
            }
            if extra != 0 {
                let tracked = Dictionary(uniqueKeysWithValues: notes(support).map { (String($0), ages[$0-38]) })
                let recent = Dictionary(uniqueKeysWithValues: notes(extra).map { (String($0), Int32(1)) })
                event["u48"] = [tracked, recent]
            }
        }
    }

    func publish(epoch: Int, time: Double, available: Double, decision: Double, rate: Double,
                 emit: ([String: Any]) -> Void) {
        let full = edge % 512 == 0
        let pulse = edge % 256 != 0 && measured && view.1 != 0 && !previous_blocked
        for kind in 0...2 {
            if kind == 0 && (!full || starts == 0) { continue }
            if kind == 1 && !pulse { continue }
            if kind == 2 && !full && (held == 0 || previous_blocked) { continue }
            var event: [String: Any] = [
                "discontinuities": epoch, "gate_open": true, "stream_expert": true,
                "sample_host_seconds": time, "source_host_seconds": time,
                "onset_host_seconds": time - (kind == 0 ? Double(offset) / rate : 0),
                "pcm_available_host_seconds": available, "available_host_seconds": available,
                "decision_host_seconds": decision
            ]
            addEvidence(to: &event, rate: rate, pitch: kind == 1)
            if kind == 0 { event["onset_notes"] = notes(starts) }
            if kind == 1 { event["integrated_pulse"] = true }
            if kind == 2 {
                event["presence_snapshot"] = true
                event["present_midis"] = notes(held)
            }
            emit(event)
        }
    }
}
