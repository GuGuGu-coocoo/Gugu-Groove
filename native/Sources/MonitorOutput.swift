import Darwin
import Foundation

/// Processes a private monitor copy on the capture consumer; analysis stays raw.
final class MonitorOutput {
    let streamID: UInt32
    let fd: Int32
    private let effects: MonitorEffects
    private var processed = [Float](repeating: 0, count: Int(GG_MONITOR_MAX_FRAMES))
    private var destination = sockaddr_in()
    private var packet = [UInt8](repeating: 0, count: Int(GG_MONITOR_MAX_PACKET))
    private let startedHost = probe_host_seconds()
    private(set) var failed = false

    init(port: UInt16, streamID: UInt32, effects: MonitorEffects, rate: Double) throws {
        self.effects = effects
        try effects.prepare(rate: rate)
        self.streamID = streamID
        let socketFD = socket(AF_INET, SOCK_DGRAM, 0)
        guard socketFD >= 0 else { throw LabError.message("无法打开本机监听通道。") }
        guard fcntl(socketFD, F_SETFL, O_NONBLOCK) == 0 else {
            close(socketFD)
            throw LabError.message("无法打开本机监听通道。")
        }
        fd = socketFD
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_addr.s_addr = inet_addr("127.0.0.1")
        destination.sin_port = port.bigEndian
    }

    deinit { close(fd) }

    func send(samples: UnsafePointer<Float>, times: UnsafePointer<Double>, count: Int, rate: Double, firstFrame: UInt64,
              positions: UnsafePointer<UInt64>?, availableTimes: UnsafePointer<Double>?,
              available: Double = 0) {
        var offset = 0
        // The capture queue may still hold samples from a muted page.
        while offset < count {
            let captured = times[offset].isFinite ? times[offset] : (availableTimes?[offset] ?? available)
            if captured >= startedHost { break }
            offset += 1
        }
        while offset < count && !failed {
            let first = positions?[offset] ?? firstFrame + UInt64(offset)
            var frames = min(Int(GG_MONITOR_MAX_FRAMES), count - offset)
            if let positions = positions {
                // A single drain may straddle a device gap. Preserve it on the wire.
                for i in 1..<frames where positions[offset + i] != first + UInt64(i) {
                    frames = i
                    break
                }
            }
            let host = availableTimes?[offset + frames - 1] ?? available
            let length = processed.withUnsafeMutableBufferPointer { output in
                effects.process(samples + offset, into: output.baseAddress!, count: frames)
                return gg_monitor_encode(&packet, streamID, UInt32(rate.rounded()), first,
                                         host, output.baseAddress!, UInt32(frames))
            }
            let sent = packet.withUnsafeBytes { bytes in
                withUnsafePointer(to: &destination) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, bytes.baseAddress, length, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            if sent < 0 && (errno == EAGAIN || errno == ENOBUFS) {
                return // A later frame position will report this gap.
            }
            failed = sent != length
            offset += frames
        }
    }
}
