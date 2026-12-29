import Foundation
import Darwin
import AVFoundation
import CoreAudio

enum LabError: Error, CustomStringConvertible {
    case message(String)
    var description: String { switch self { case let .message(value): return value } }
}

final class LocalTransport {
    let fd: Int32
    let port: UInt16
    var destination: sockaddr_in
    let token: String
    var receiveBuffer = [UInt8](repeating: 0, count: 65536)

    init(clientPort: UInt16, token: String) throws {
        self.token = token
        let socketFD = socket(AF_INET, SOCK_DGRAM, 0)
        fd = socketFD
        guard socketFD >= 0 else { throw LabError.message("无法创建本机通信端口。") }
        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else { close(fd); throw LabError.message("无法绑定本机通信端口。") }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(socketFD, $0, &length) }
        }
        port = UInt16(bigEndian: local.sin_port)
        destination = local
        destination.sin_port = clientPort.bigEndian
        // macOS defaults to a small UDP send high-water mark (~9 KB). Two real
        // device waveforms and the trial history exceed it. Keep full datagrams.
        var sendBuffer: Int32 = 262144
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &sendBuffer, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
    }

    deinit { close(fd) }

    @discardableResult func send(_ value: [String: Any]) -> Bool {
        var message = value
        message["token"] = token
        guard JSONSerialization.isValidJSONObject(message),
              let data = try? JSONSerialization.data(withJSONObject: message), data.count < 60000 else { return false }
        let sent = data.withUnsafeBytes { bytes in
            withUnsafePointer(to: &destination) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        if sent != data.count {
            fputs("Audio telemetry send failed: bytes=\(data.count), errno=\(errno)\n", stderr)
            return false
        }
        return true
    }

    func receive() -> [String: Any]? {
        let count = recv(fd, &receiveBuffer, receiveBuffer.count, 0)
        guard count > 0,
              let message = try? JSONSerialization.jsonObject(with: Data(receiveBuffer.prefix(count))) as? [String: Any],
              message["token"] as? String == token else { return nil }
        return message
    }
}

final class CaptureLane {
    let device: AudioDevice
    let handle: OpaquePointer
    let analyzer: SignalAnalyzer
    var samples = [Float](repeating: 0, count: 8192)
    var times = [Double](repeating: 0, count: 8192)
    var availableTimes = [Double](repeating: 0, count: 8192)
    var framePositions = [UInt64](repeating: 0, count: 8192)
    let started = probe_host_seconds()
    var previousDiscontinuities = 0
    let channel: Int
    var recording: DiagnosticRecording?
    private var polyphonicWitness: OpaquePointer?
    private var polyphonicWitnessPort: UInt16 = 0

    init(device: AudioDevice, channel: Int, buffer: Int, window: Int, gate: Double, chords: Bool,
         automaticGate: Bool = false, margin: Double = 10, tuning: Bool = false, extendedGuitar: Bool = false,
         lowLegatoWitness: Bool = false, phaseLegatoWitness: Bool = false) throws {
        self.device = device; self.channel = channel
        var error: Int32 = 0
        guard let capture = probe_capture_open(device.id, UInt32(channel), UInt32(buffer), &error) else {
            throw LabError.message("无法打开 \(device.name) 的通道 \(channel + 1)（Core Audio \(error)）。请检查权限、连接和设备占用。")
        }
        handle = capture
        let info = probe_capture_info(capture)
        analyzer = SignalAnalyzer(rate: info.sample_rate, window: window, gateDB: gate, chords: chords,
                                  automaticGate: automaticGate, gateMargin: margin, tuning: tuning, extendedGuitar: extendedGuitar,
                                  lowLegatoWitness: lowLegatoWitness, phaseLegatoWitness: phaseLegatoWitness)
    }

    deinit {
        polyphonic_witness_destroy(polyphonicWitness)
        probe_capture_close(handle)
    }

    func setPolyphonicWitness(port: UInt16) {
        guard port != polyphonicWitnessPort else { return }
        polyphonic_witness_destroy(polyphonicWitness)
        polyphonicWitness = port == 0 ? nil : polyphonic_witness_create(analyzer.rate, port)
        polyphonicWitnessPort = polyphonicWitness == nil ? 0 : port
    }

    func setGroupQueries(_ revision: Int32, _ targets: [PolyphonicGroupQuery]) -> Bool {
        targets.withUnsafeBufferPointer {
            polyphonic_witness_set_queries(polyphonicWitness, revision, $0.baseAddress, $0.count)
        }
    }

    func pollPolyphonicWitness(_ emit: (PolyphonicWitnessEvent) -> Void) {
        guard let witness = polyphonicWitness else { return }
        for _ in 0..<16 {
            var event = PolyphonicWitnessEvent()
            guard polyphonic_witness_poll(witness, probe_host_seconds(), &event) else { break }
            if Int(event.epoch) == analyzer.discontinuities { emit(event) }
        }
    }

    func drain(monitor: MonitorOutput?) {
        // Bounded catch-up, keeping all DSP off the hardware callback thread.
        let capacity = UInt32(samples.count)
        let witnessEnabled = analyzer.lowLegatoWitnessEnabled || analyzer.phaseLegatoWitnessEnabled || analyzer.bendPairArmed
        let needsPositions = monitor != nil || witnessEnabled
        for _ in 0..<8 {
            let count = samples.withUnsafeMutableBufferPointer { sampleBuffer in
                times.withUnsafeMutableBufferPointer { timeBuffer in
                    availableTimes.withUnsafeMutableBufferPointer { availableBuffer in
                        framePositions.withUnsafeMutableBufferPointer { positions in
                            probe_capture_read(handle, sampleBuffer.baseAddress!, timeBuffer.baseAddress!,
                                               availableBuffer.baseAddress!, needsPositions ? positions.baseAddress : nil, capacity)
                        }
                    }
                }
            }
            if count == 0 { break }
            samples.withUnsafeBufferPointer { sampleBuffer in
                times.withUnsafeBufferPointer { timeBuffer in
                    availableTimes.withUnsafeBufferPointer { availableBuffer in
                        if let monitor = monitor {
                            framePositions.withUnsafeBufferPointer { positions in
                                monitor.send(samples: sampleBuffer.baseAddress!, times: timeBuffer.baseAddress!, count: Int(count), rate: analyzer.rate,
                                             firstFrame: 0, positions: positions.baseAddress, availableTimes: availableBuffer.baseAddress)
                            }
                        }
                        if let recording = recording {
                            do {
                                try recording.append(samples: sampleBuffer.baseAddress!, times: timeBuffer.baseAddress!,
                                                     availableTimes: availableBuffer.baseAddress!, count: Int(count))
                            } catch {
                                recordingFailure = String(describing: error)
                                self.recording = nil
                            }
                        }
                        framePositions.withUnsafeBufferPointer { positions in
                            // A group result must not inherit the final gate of an entire capture backlog.
                            // At 128 samples at most one analysis hop can change the shared gate.
                            let stride = polyphonic_witness_has_queries(polyphonicWitness) ? 128 : Int(count)
                            var offset = 0
                            while offset < Int(count) {
                                let n = min(stride, Int(count) - offset)
                                let epoch = analyzer.discontinuities
                                let pcm = sampleBuffer.baseAddress! + offset
                                let stamp = timeBuffer.baseAddress! + offset
                                let arrival = availableBuffer.baseAddress! + offset
                                analyzer.feed(samples: pcm, times: stamp, count: n, availableTimes: arrival,
                                              framePositions: witnessEnabled ? positions.baseAddress! + offset : nil)
                                if let witness = polyphonicWitness, epoch == analyzer.discontinuities {
                                    polyphonic_witness_feed(witness, pcm, stamp, arrival, n, Int32(epoch),
                                        analyzer.noiseGate.isOpen && !analyzer.noiseGate.calibrating)
                                    polyphonic_witness_send_onset(witness, Int32(analyzer.onsetID), analyzer.lastDetectedOnset)
                                }
                                offset += n
                            }
                        }
                    }
                }
            }
        }
    }

    var recordingFailure: String?

    var json: [String: Any] {
        var value = analyzer.json
        let info = probe_capture_info(handle)
        value["device"] = device.name; value["uid"] = device.uid; value["channel"] = channel + 1
        value["buffer_frames"] = info.buffer_frames
        value["buffer_ms"] = Double(info.buffer_frames) / info.sample_rate * 1000
        value["dropped_frames"] = info.dropped_frames
        value["render_errors"] = info.render_errors
        value["invalid_timestamps"] = info.invalid_timestamps
        value["received_frames"] = info.received_frames
        if recording != nil {
            let stats = polyphonic_witness_stats(polyphonicWitness)
            let link: [String: Any] = ["receiver": polyphonicWitness != nil,
                "open_frames": stats.open_frames, "sent_frames": stats.sent_frames,
                "replies": stats.replies, "snapshots": stats.snapshots]
            value["witness_link_v1"] = link
        }
        if analyzer.lowLegatoWitnessEnabled { value["low_legato_witness"] = true }
        if analyzer.phaseLegatoWitnessEnabled { value["phase_legato_witness"] = true }
        value["reported_input_ms"] = device.json["reported_input_ms"]
        return value
    }
}

struct DeviceSnapshot {
    let device: AudioDevice
    let requestedRate: Double
    var ownedRate: Double?
    var ownedBuffer: UInt32?

    func restore() {
        // Restore only settings still equal to ours; preserve another application's change.
        if let rate = ownedRate,
           abs(property(device.id, kAudioDevicePropertyNominalSampleRate, fallback: Double(0)) - rate) < 1,
           abs(device.rate - rate) >= 1 {
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var original = device.rate
            _ = AudioObjectSetPropertyData(device.id, &address, 0, nil, UInt32(MemoryLayout<Double>.size), &original)
        }
        if let buffer = ownedBuffer,
           property(device.id, kAudioDevicePropertyBufferFrameSize, fallback: UInt32(0)) == buffer,
           device.buffer != buffer {
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var original = device.buffer
            _ = AudioObjectSetPropertyData(device.id, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &original)
        }
    }
}

final class AudioServerProcess {
    let transport: LocalTransport
    let parentPID: Int32
    var lanes: [CaptureLane] = [] {
        didSet { updateConsumerCadence() }
    }
    var snapshots: [DeviceSnapshot] = []
    var matcher = LatencyMatcher()
    var timer: DispatchSourceTimer?
    private var fastConsumer = false
    var signalSources: [DispatchSourceSignal] = []
    var lastPing = probe_host_seconds()
    var lastPublish = 0.0
    var lastHealth = 0.0
    var replies: [Int: [String: Any]] = [:]
    var inFlight = Set<Int>()
    var lastWarnings: [String] = []
    var activeConfig: [String: Any] = [:]
    var sessionID = ""
    private var compactPitch = false
    private var scorePointRevision = 0
    var demoAnalyzers: [SignalAnalyzer] = [] {
        didSet { updateConsumerCadence() }
    }
    var demoStart = 0.0
    var demoFrames = 0
    var demoRate = 44100.0
    var recording: DiagnosticRecording?
    var lastRecordingStatus: [String: Any] = ["type": "recording", "active": false, "finalized": false]
    let effects = MonitorEffects()
    var nativeMonitor: NativeMonitorRoute?
    var monitor: MonitorOutput? {
        didSet { updateConsumerCadence() }
    }

    private func updateConsumerCadence() {
        let fast = !lanes.isEmpty || !demoAnalyzers.isEmpty || monitor != nil
        guard fast != fastConsumer, let timer else { return }
        fastConsumer = fast
        // This timer drains capture for recognition and recording, independently
        // of whether the player enables the separate native listening output.
        timer.schedule(deadline: .now(), repeating: .milliseconds(fast ? 1 : 4),
                       leeway: .microseconds(fast ? 200 : 1000))
    }

    init(port: UInt16, token: String, parent: Int32) throws {
        transport = try LocalTransport(clientPort: port, token: token); parentPID = parent
    }

    func run() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in self?.shutdown() }
            source.resume(); signalSources.append(source)
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume(); self.timer = timer
        sendDevices()
        RunLoop.main.run()
    }

    func sendDevices(request: Int? = nil) {
        var message: [String: Any] = ["type": "devices", "port": transport.port,
            "devices": inputDevices().map { $0.json }, "permission": permissionName()]
        if let request = request { message["request_id"] = request }
        transport.send(message)
    }

    func permissionName() -> String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        default: return "not_determined"
        }
    }

    func respond(_ id: Int, _ response: [String: Any]) {
        var reply = response; reply["request_id"] = id
        replies[id] = reply
        if replies.count > 32, let key = replies.keys.min() { replies.removeValue(forKey: key) }
        inFlight.remove(id); transport.send(reply)
    }

    private static func queryNumber(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }

    func command(_ message: [String: Any]) {
        lastPing = probe_host_seconds()
        let cmd = message["command"] as? String ?? ""
        if cmd == "ping" {
            transport.send(["type": "pong", "client_usec": message["client_usec"] ?? 0,
                            "host_seconds": probe_host_seconds()])
            return
        }
        let id = (message["request_id"] as? NSNumber)?.intValue ?? 0
        if let reply = replies[id] { transport.send(reply); return }
        if inFlight.contains(id) { return }
        switch cmd {
        case "scan": sendDevices(request: id)
        case "effects":
            do {
                try effects.configure(message)
                if let capture = lanes.first?.handle, let runtime = probe_capture_monitor(capture) {
                    var error = [CChar](repeating: 0, count: 256)
                    guard effects.configurationJSON.withCString({
                        gg_monitor_configure_json(runtime, $0, &error, error.count)
                    }) != 0 else { throw LabError.message(String(cString: error)) }
                }
                respond(id, ["type": "effects_updated", "ok": true])
            } catch {
                respond(id, ["type": "effects_updated", "ok": false, "message": String(describing: error)])
            }
        case "monitor":
            if message["backend"] as? String == "native" {
                configureNativeMonitor(message, id: id)
                return
            }
            let streamID = message["stream_id"] as? Int ?? 0
            do {
                guard let rawPort = message["port"] as? Int, let port = UInt16(exactly: rawPort) else {
                    throw LabError.message("监听端口无效。")
                }
                if port == 0 {
                    monitor = nil
                    respond(id, ["type": "monitor_updated", "ok": true, "port": 0, "stream_id": 0])
                    return
                }
                guard streamID > 0 && streamID <= Int(Int32.max),
                      let input = lanes.first?.analyzer ?? demoAnalyzers.first else {
                    throw LabError.message("请先开启输入，再开始监听。")
                }
                nativeMonitor?.close()
                nativeMonitor = nil
                monitor = try MonitorOutput(port: port, streamID: UInt32(streamID), effects: effects, rate: input.rate)
                let inputBuffer = lanes.first.map { probe_capture_info($0.handle).buffer_frames } ?? 128
                respond(id, ["type": "monitor_updated", "ok": true, "port": port,
                             "stream_id": streamID, "sample_rate": Int(input.rate.rounded()),
                             "buffer_frames": inputBuffer])
            } catch {
                respond(id, ["type": "monitor_updated", "ok": false, "stream_id": streamID,
                             "message": String(describing: error)])
            }
        case "record_start", "record_audio_only":
            if let writer = recording {
                respond(id, ["type": "recording", "active": false, "finalized": false,
                    "ok": false, "wav_path": message["path"] ?? "", "active_wav_path": writer.wavPath,
                    "error": "已有诊断录音正在进行。"])
                return
            }
            guard let path = message["path"] as? String,
                  let analyzer = lanes.first?.analyzer ?? demoAnalyzers.first else {
                respond(id, ["type": "recording", "active": false, "finalized": false,
                             "ok": false, "wav_path": message["path"] ?? "",
                             "error": "请先开启输入，再开始诊断录音。"])
                return
            }
            do {
                var audioOnly = cmd == "record_audio_only"
                if !audioOnly, let value = message["audio_only"] {
                    guard let flag = value as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
                        throw LabError.message("Invalid audio_only recording flag.")
                    }
                    audioOnly = flag.boolValue
                }
                var metadata: [String: Any] = [:]
                if !audioOnly {
                    metadata = message["metadata"] as? [String: Any] ?? [:]
                    metadata["session_id"] = sessionID
                    metadata["simulation"] = !demoAnalyzers.isEmpty
                    metadata["input"] = lanes.first?.json ?? analyzer.json
                    metadata["config"] = activeConfig
                }
                let writer = try DiagnosticRecording(path: path, rate: analyzer.rate, metadata: metadata,
                                                     audioOnly: audioOnly)
                recording = writer; lanes.first?.recording = writer
                lastRecordingStatus = writer.status
                lastRecordingStatus["ok"] = true
                respond(id, lastRecordingStatus)
            } catch {
                respond(id, ["type": "recording", "active": false, "finalized": false,
                             "ok": false, "wav_path": path, "error": String(describing: error)])
            }
        case "record_stop":
            let target = message["path"] as? String ?? ""
            let targetIdentity = target.isEmpty ? "" : DiagnosticRecording.canonicalPath(target)
            if let writer = recording, !target.isEmpty, writer.pathIdentity != targetIdentity {
                respond(id, ["type": "recording", "active": false, "finalized": false,
                    "ok": false, "wav_path": target, "active_wav_path": writer.wavPath,
                    "error": "已忽略旧录音的停止请求。"])
            } else if recording == nil && !target.isEmpty &&
                        (lastRecordingStatus["wav_path"] as? String).map(DiagnosticRecording.canonicalPath) != targetIdentity {
                respond(id, ["type": "recording", "active": false, "finalized": false,
                    "ok": false, "wav_path": target, "error": "指定录音尚未启动或已不存在。"])
            } else {
                let reason = message["reason"] as? String ?? "complete"
                respond(id, finishRecording(reason: reason, notify: false))
            }
        case "start":
            guard inFlight.isEmpty else { respond(id, ["type": "error", "message": "正在等待麦克风权限，请先完成系统提示。"]); return }
            inFlight.insert(id)
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        if granted { self.begin(message, id: id) }
                        else { self.respond(id, ["type": "error", "message": self.permissionHelp]) }
                    }
                }
            } else if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                begin(message, id: id)
            } else { respond(id, ["type": "error", "message": permissionHelp]) }
        case "stop":
            if !inFlight.isEmpty {
                respond(id, ["type": "error", "message": "请先完成系统麦克风权限提示，再停止或重新开始。"])
            } else { stop(); respond(id, ["type": "stopped"]) }
        case "reset": matcher.reset(); respond(id, ["type": "reset"])
        case "set_group_queries":
            guard message["session_id"] as? String == sessionID, !sessionID.isEmpty,
                  lanes.count == 1, let lane = lanes.first,
                  let revision = Self.queryNumber(message["revision"]).flatMap(Int32.init(exactly:)), revision > 0,
                  let rows = message["targets"] as? [[String: Any]], rows.count <= POLYPHONIC_GROUP_QUERY_LIMIT else {
                respond(id, ["type": "group_queries_updated", "applied": false]); return
            }
            var queries: [PolyphonicGroupQuery] = []
            for row in rows {
                guard let group = Self.queryNumber(row["group"]).flatMap(Int32.init(exactly:)),
                      let due = Self.queryNumber(row["due_host_seconds"]),
                      let previous = Self.queryNumber(row["previous_due_host_seconds"]),
                      let values = row["midis"] as? [Any], (1...2).contains(values.count) else {
                    respond(id, ["type": "group_queries_updated", "applied": false]); return
                }
                let midis = values.compactMap { Self.queryNumber($0).flatMap(Int32.init(exactly:)) }
                guard midis.count == values.count else {
                    respond(id, ["type": "group_queries_updated", "applied": false]); return
                }
                queries.append(PolyphonicGroupQuery(group: group, count: Int32(midis.count), midi0: midis[0],
                    midi1: midis.count == 2 ? midis[1] : 0, previous_due_host_seconds: previous, due_host_seconds: due))
            }
            respond(id, ["type": "group_queries_updated", "revision": revision, "applied": lane.setGroupQueries(revision, queries)])
        case "set_bend_pair":
            guard message["session_id"] as? String == sessionID, !sessionID.isEmpty,
                  let analyzer = lanes.first?.analyzer ?? demoAnalyzers.first,
                  let revision = Self.queryNumber(message["revision"]).flatMap(Int32.init(exactly:)), revision > 0,
                  let raw = message["bases"] as? [Any], raw.isEmpty || raw.count == 2 else {
                respond(id, ["type": "bend_pair_updated", "applied": false]); return
            }
            let bases = raw.compactMap { Self.queryNumber($0).flatMap(Int32.init(exactly:)) }
            respond(id, ["type": "bend_pair_updated", "revision": revision,
                         "applied": bases.count == raw.count && analyzer.setBendPair(revision, bases)])
        case "set_score_points":
            let analyzers = lanes.isEmpty ? demoAnalyzers : lanes.map { $0.analyzer }
            guard message["session_id"] as? String == sessionID, !sessionID.isEmpty, !analyzers.isEmpty else {
                respond(id, ["type": "score_points_updated", "applied": false]); return
            }
            func integer(_ value: Any?) -> Int? {
                guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                      let i = Int32(exactly: n.doubleValue) else { return nil }
                return Int(i)
            }
            guard let revision = integer(message["revision"]), revision > 0 else {
                respond(id, ["type": "error", "message": "Invalid score points revision."]); return
            }
            guard revision > scorePointRevision else {
                respond(id, ["type": "score_points_updated", "applied": false]); return
            }
            guard let raw = message["midis"] as? [Any], raw.count <= 6 else {
                respond(id, ["type": "error", "message": "Invalid score point targets."]); return
            }
            let midis = raw.compactMap(integer)
            guard midis.count == raw.count, Set(midis).count == midis.count,
                  midis.allSatisfy({ (35...95).contains($0) }) else {
                respond(id, ["type": "error", "message": "Invalid score point pitches."]); return
            }
            let rootPC = integer(message["root_pc"]) ?? -1
            guard message["root_pc"] == nil || (integer(message["root_pc"]) != nil && (-1...11).contains(rootPC)) else {
                respond(id, ["type": "error", "message": "Invalid score root."]); return
            }
            let target = midis.map(Int32.init)
            let upperSelection = message["upper_string_expert"] as? NSNumber
            guard message["upper_string_expert"] == nil ||
                  (upperSelection != nil && CFGetTypeID(upperSelection!) == CFBooleanGetTypeID() &&
                   (!upperSelection!.boolValue || midis.count == 1)) else {
                respond(id, ["type": "error", "message": "Invalid upper-string expert selection."]); return
            }
            let slideSpan = integer(message["slide_pair_span"]) ?? -1
            guard message["slide_pair_span"] == nil || slideSpan == 0 || (3...10).contains(slideSpan) || slideSpan == 12 else {
                respond(id, ["type": "error", "message": "Invalid slide pair selection."]); return
            }
            for (index, analyzer) in analyzers.enumerated() {
                guard analyzer.setScorePoints(target, revision: revision, rootPC: Int32(rootPC),
                    upperStringExpert: upperSelection?.boolValue ?? false, observer: { [weak self] observation in
                    guard let self = self else { return }
                    var event = observation
                    event["type"] = "score_points"; event["lane"] = index; event["session_id"] = self.sessionID
                    self.transport.send(event)
                    self.recordEvent(event, index: index)
                }) else {
                    respond(id, ["type": "error", "message": "Score point tracker is unavailable."]); return
                }
                analyzer.slidePairSpan = max(0, slideSpan)
            }
            scorePointRevision = revision
            respond(id, ["type": "score_points_updated", "applied": true])
        case "observe_public_onsets":
            let analyzers = lanes.isEmpty ? demoAnalyzers : lanes.map { $0.analyzer }
            guard let enabled = message["enabled"] as? Bool, !analyzers.isEmpty,
                  analyzers.allSatisfy({ $0.causalModel != nil }) else {
                respond(id, ["type": "error", "message": "Public onset model is unavailable."]); return
            }
            for (index, analyzer) in analyzers.enumerated() {
                let dispatch: ([String: Any]) -> Void = { [weak self] observation in
                    guard let self = self else { return }
                    var event = observation
                    event["type"] = "public_onset_voice"; event["lane"] = index; event["session_id"] = self.sessionID
                    self.transport.send(event)
                    self.recordEvent(event, index: index)
                }
                _ = analyzer.observePublicOnsets(enabled ? dispatch : nil)
            }
            let port = enabled && lanes.count == 1
                ? UInt16(exactly: message["polyphonic_witness_port"] as? Int ?? 0) ?? 0 : 0
            lanes.first?.setPolyphonicWitness(port: port)
            respond(id, ["type": "public_onsets_updated"])
        case "set_analysis_modes":
            let analyzers = lanes.isEmpty ? demoAnalyzers : lanes.map { $0.analyzer }
            guard let chords = message["chords"] as? Bool,
                  let tuning = message["tuning"] as? Bool, !analyzers.isEmpty,
                  message["extended_guitar"] == nil || message["extended_guitar"] is Bool else {
                respond(id, ["type": "error", "message": "当前输入或分析模式参数无效。"]); return
            }
            let extended = message["extended_guitar"] as? Bool
            for analyzer in analyzers {
                analyzer.configureAnalysisModes(chords: chords, tuning: tuning, extendedGuitar: extended)
                if let enabled = message["input_display"] as? Bool { analyzer.inputDisplayEnabled = enabled }
                if let enabled = message["input_waveform"] as? Bool { analyzer.inputWaveformEnabled = enabled }
                if let enabled = message["input_bins"] as? Bool { analyzer.inputBinsEnabled = enabled }
            }
            activeConfig["chords"] = chords; activeConfig["tuning"] = tuning
            activeConfig["extended_guitar"] = analyzers[0].extendedGuitarEnabled
            respond(id, ["type": "analysis_modes_updated", "chords": chords, "tuning": tuning,
                         "extended_guitar": analyzers[0].extendedGuitarEnabled])
        case "gates":
            let analyzers = lanes.isEmpty ? demoAnalyzers : lanes.map { $0.analyzer }
            guard let settings = message["gates"] as? [[String: Any]], settings.count == analyzers.count,
                  !analyzers.isEmpty else {
                respond(id, ["type": "error", "message": "噪声门设置与当前输入数量不一致。"]); return
            }
            var parsed: [(Double, Bool, Double)] = []
            for setting in settings {
                let manual = (setting["gate_db"] as? NSNumber)?.doubleValue ?? -48
                let margin = (setting["margin_db"] as? NSNumber)?.doubleValue ?? 10
                guard manual.isFinite, margin.isFinite, (-80 ... 0).contains(manual), (3 ... 24).contains(margin) else {
                    respond(id, ["type": "error", "message": "噪声门限或自动余量无效。"]); return
                }
                parsed.append((manual, setting["automatic"] as? Bool ?? false, margin))
            }
            let recalibrate = (message["recalibrate_lane"] as? NSNumber)?.intValue ?? -1
            for (index, analyzer) in analyzers.enumerated() {
                let setting = parsed[index]
                analyzer.configureGate(manual: setting.0, automatic: setting.1, margin: setting.2, recalibrate: recalibrate == index)
            }
            matcher.reset(); activeConfig["gates"] = settings
            respond(id, ["type": "gates_updated"])
        case "demo":
            guard inFlight.isEmpty else { return }
            stop(); matcher.reset()
            compactPitch = message["compact_pitch"] as? Bool ?? false
            let lowLegatoWitness = message["low_legato_witness"] as? Bool ?? false
            let phaseLegatoWitness = message["phase_legato_witness"] as? Bool ?? false
            demoRate = (message["rate"] as? NSNumber)?.doubleValue == 48000 ? 48000 : 44100
            demoStart = probe_host_seconds(); demoFrames = 0
            for index in 0..<2 {
                let analyzer = SignalAnalyzer(rate: demoRate, window: 2048, gateDB: -48, chords: false,
                                              tuning: message["tuning"] as? Bool ?? false,
                                              lowLegatoWitness: lowLegatoWitness, phaseLegatoWitness: phaseLegatoWitness)
                analyzer.inputDisplayEnabled = message["input_display"] as? Bool ?? false
                analyzer.inputWaveformEnabled = message["input_waveform"] as? Bool ?? false
                analyzer.inputBinsEnabled = message["input_bins"] as? Bool ?? false
                connectEvents(analyzer, index: index, simulation: true)
                demoAnalyzers.append(analyzer)
            }
            sessionID = UUID().uuidString
            lastWarnings = ["合成演示：B 比 A 晚 25 ms，所有结果来自生成的测试信号，未测量硬件。"]
            activeConfig = ["simulation": true, "rate": demoRate, "window": 2048,
                            "tuning": message["tuning"] as? Bool ?? false]
            if lowLegatoWitness {
                activeConfig["low_legato_witness"] = demoAnalyzers.allSatisfy { $0.lowLegatoWitnessEnabled }
            }
            if phaseLegatoWitness {
                activeConfig["phase_legato_witness"] = demoAnalyzers.allSatisfy { $0.phaseLegatoWitnessEnabled }
            }
            respond(id, ["type": "started", "simulation": true, "warnings": lastWarnings, "session_id": sessionID])
        case "quit": shutdown()
        default: respond(id, ["type": "error", "message": "未知命令。"])
        }
    }

    var permissionHelp: String {
        "麦克风访问未获允许。请到 系统设置 → 隐私与安全性 → 麦克风，允许 Gugu Groove（开发运行时可能显示 Godot 或终端），然后重新打开游戏。"
    }

    func begin(_ message: [String: Any], id: Int) {
        stop()
        compactPitch = message["compact_pitch"] as? Bool ?? false
        do {
            let rate = (message["rate"] as? NSNumber)?.doubleValue ?? 44100
            let buffer = (message["buffer"] as? NSNumber)?.intValue ?? 128
            let window = (message["window"] as? NSNumber)?.intValue ?? 2048
            let gate = (message["gate_db"] as? NSNumber)?.doubleValue ?? -48
            let chords = message["chords"] as? Bool ?? false
            let tuning = message["tuning"] as? Bool ?? false
            let extended = message["extended_guitar"] as? Bool ?? false
            let lowLegatoWitness = message["low_legato_witness"] as? Bool ?? false
            let phaseLegatoWitness = message["phase_legato_witness"] as? Bool ?? false
            guard rate.isFinite, rate > 0, [16, 32, 64, 128, 256, 512].contains(buffer),
                  [1024, 2048, 4096].contains(window), gate.isFinite, (-80 ... 0).contains(gate),
                  message["extended_guitar"] == nil || message["extended_guitar"] is Bool,
                  let requested = message["lanes"] as? [[String: Any]], (1 ... 2).contains(requested.count) else {
                throw LabError.message("输入参数无效。")
            }
            let devices = inputDevices()
            var selected: [(device: AudioDevice, channel: Int, gate: Double, automatic: Bool, margin: Double)] = []
            for lane in requested {
                guard let uid = lane["uid"] as? String,
                      let device = devices.first(where: { $0.uid == uid }),
                      let channel = (lane["channel"] as? NSNumber)?.intValue,
                      (0 ..< device.channels).contains(channel) else {
                    throw LabError.message("所选输入设备已断开或通道无效，请刷新设备。")
                }
                // Other nominal rates can be retained as the actual device
                // configuration; explicit rate changes remain limited to 44.1/48k.
                guard [44100.0, 48000.0].contains(rate) || abs(device.rate - rate) < 1 else {
                    throw LabError.message("输入参数无效。")
                }
                let laneGate = (lane["gate_db"] as? NSNumber)?.doubleValue ?? gate
                let margin = (lane["gate_margin_db"] as? NSNumber)?.doubleValue ?? 10
                guard laneGate.isFinite, margin.isFinite, (-80 ... 0).contains(laneGate), (3 ... 24).contains(margin) else {
                    throw LabError.message("输入噪声门参数无效。")
                }
                selected.append((device, channel, laneGate, lane["auto_gate"] as? Bool ?? false, margin))
            }
            if selected.count == 2 && selected[0].0.id == selected[1].0.id && selected[0].1 == selected[1].1 {
                throw LabError.message("A 和 B 不能选择同一设备的同一通道；单设备测试请关闭 B。")
            }
            lastWarnings = []
            var configured = Set<UInt32>()
            for selection in selected where !configured.contains(selection.device.id) {
                let device = selection.device
                configured.insert(device.id)
                snapshots.append(DeviceSnapshot(device: device, requestedRate: rate))
                if let warning = requestRate(device, rate) { lastWarnings.append(warning) }
                snapshots[snapshots.count - 1].ownedRate = property(device.id, kAudioDevicePropertyNominalSampleRate, fallback: device.rate)
            }
            let refreshed = inputDevices()
            for (index, pair) in selected.enumerated() {
                guard let device = refreshed.first(where: { $0.id == pair.0.id }) else {
                    throw LabError.message("设备在初始化时断开，请重新连接。")
                }
                let snapshotIndex = snapshots.firstIndex(where: { $0.device.id == device.id })!
                defer {
                    snapshots[snapshotIndex].ownedBuffer = property(device.id,
                        kAudioDevicePropertyBufferFrameSize, fallback: device.buffer)
                }
                let lane = try CaptureLane(device: device, channel: pair.1, buffer: buffer,
                                           window: window, gate: pair.gate, chords: chords,
                                           automaticGate: pair.automatic, margin: pair.margin, tuning: tuning, extendedGuitar: extended,
                                           lowLegatoWitness: lowLegatoWitness, phaseLegatoWitness: phaseLegatoWitness)
                lane.analyzer.inputDisplayEnabled = message["input_display"] as? Bool ?? false
                lane.analyzer.inputWaveformEnabled = message["input_waveform"] as? Bool ?? false
                lane.analyzer.inputBinsEnabled = message["input_bins"] as? Bool ?? false
                connectEvents(lane.analyzer, index: index, simulation: false)
                lanes.append(lane)
                let actualBuffer = probe_capture_info(lane.handle).buffer_frames
                if actualBuffer != buffer { lastWarnings.append("\(device.name) 实际使用 \(actualBuffer) 帧缓冲。") }
                if abs(device.rate - rate) >= 1 { lastWarnings.append("\(device.name) 实际采样率 \(Int(device.rate)) Hz。") }
                if lowLegatoWitness && !lane.analyzer.lowLegatoWitnessEnabled {
                    lastWarnings.append("\(device.name) 无法启用低音击勾弦补证。")
                }
                if phaseLegatoWitness && !lane.analyzer.phaseLegatoWitnessEnabled {
                    lastWarnings.append("\(device.name) 无法启用相位连奏补证。")
                }
            }
            matcher.reset(); activeConfig = message; activeConfig.removeValue(forKey: "token")
            activeConfig["extended_guitar"] = extended
            if lowLegatoWitness {
                activeConfig["low_legato_witness"] = lanes.allSatisfy { $0.analyzer.lowLegatoWitnessEnabled }
            }
            if phaseLegatoWitness {
                activeConfig["phase_legato_witness"] = lanes.allSatisfy { $0.analyzer.phaseLegatoWitnessEnabled }
            }
            sessionID = UUID().uuidString
            respond(id, ["type": "started", "warnings": lastWarnings, "session_id": sessionID,
                         "lanes": lanes.map { $0.json }])
        } catch {
            stop(); respond(id, ["type": "error", "message": String(describing: error)])
        }
    }

    func configureNativeMonitor(_ message: [String: Any], id: Int) {
        let streamID = message["stream_id"] as? Int ?? 0
        do {
            guard let enabled = message["enabled"] as? Bool else {
                throw LabError.message("监听参数无效。")
            }
            if !enabled {
                nativeMonitor?.close()
                nativeMonitor = nil
                respond(id, ["type": "monitor_updated", "backend": "native", "ok": true, "stream_id": 0])
                return
            }
            guard streamID > 0 && streamID <= Int(Int32.max), let lane = lanes.first,
                  let device = message["output_device"] as? String,
                  let volume = (message["volume"] as? NSNumber)?.floatValue,
                  volume.isFinite && (0...1).contains(volume),
                  let master = (message["master_volume"] ?? 1) as? NSNumber,
                  CFGetTypeID(master) != CFBooleanGetTypeID(), (0...1).contains(master.doubleValue) else {
                throw LabError.message("请先开启输入，并检查监听设备和音量。")
            }
            let selected = try NativeMonitorRoute.outputDevice(named: device)
            if let output = nativeMonitor, output.streamID == streamID && output.device == selected && output.requestedDevice == device {
                output.setVolume(volume, masterVolume: master.floatValue)
            } else {
                monitor = nil
                nativeMonitor?.close()
                nativeMonitor = nil
                nativeMonitor = try NativeMonitorRoute(capture: lane.handle, streamID: streamID,
                    deviceName: device, volume: volume, masterVolume: master.floatValue,
                    configuration: effects.configurationJSON)
            }
            var result = nativeMonitor!.json
            result["type"] = "monitor_updated"
            result["buffer_frames"] = probe_capture_info(lane.handle).buffer_frames
            respond(id, result)
        } catch {
            respond(id, ["type": "monitor_updated", "backend": "native", "ok": false,
                         "stream_id": streamID, "message": String(describing: error)])
        }
    }

    func stop() {
        scorePointRevision = 0
        nativeMonitor?.close()
        nativeMonitor = nil
        monitor = nil
        if recording != nil { finishRecording(reason: "capture_stopped") }
        lanes.removeAll()
        demoAnalyzers.removeAll()
        for snapshot in snapshots { snapshot.restore() }
        snapshots.removeAll()
    }

    @discardableResult func finishRecording(reason: String, failure: String? = nil, notify: Bool = true) -> [String: Any] {
        guard let writer = recording else { return lastRecordingStatus }
        var diagnostics = writer.capturesDiagnostics ? lanes.first?.json ?? demoAnalyzers.first?.json ?? [:] : [:]
        if let failure = failure { diagnostics["recording_error"] = failure }
        let result = writer.finish(reason: reason, diagnostics: diagnostics)
        recording = nil; lanes.first?.recording = nil
        lastRecordingStatus = result
        if notify { transport.send(result) }
        return result
    }

    func recordEvent(_ value: @autoclosure () -> [String: Any], index: Int) {
        guard index == 0, let writer = recording, writer.capturesDiagnostics else { return }
        do { try writer.appendEvent(value()) }
        catch { finishRecording(reason: "write_error", failure: String(describing: error)) }
    }

    func connectEvents(_ analyzer: SignalAnalyzer, index: Int, simulation: Bool) {
        analyzer.onOnset = { [weak self] onset in
            guard let self = self else { return }
            if self.lanes.count == 2 || self.demoAnalyzers.count == 2 {
                self.matcher.add(onset, lane: index)
            }
            var evidence = onset.diagnostics
            evidence["sample_host_seconds"] = onset.time
            evidence["available_host_seconds"] = onset.availableTime
            evidence["strength"] = onset.strength
            self.transport.send(["type": "onset", "lane": index, "session_id": self.sessionID,
                "simulation": simulation, "onset": evidence])
            self.recordEvent(evidence.merging(["type": "onset"]) { _, latest in latest }, index: index)
        }
        analyzer.onPitch = { [weak self] result in
            guard let self = self else { return }
            var event = result
            event["simulation"] = simulation; event["session_id"] = self.sessionID
            let recordingPitch = index == 0 && self.recording?.capturesDiagnostics == true ? event : nil
            // Scoring consumes the model's support fields. The full vector
            // remains available in recordings and to older telemetry clients.
            if self.compactPitch, var model = event["causal_model"] as? [String: Any] {
                model.removeValue(forKey: "logits")
                event["causal_model"] = model
            }
            self.transport.send(["type": "pitch", "lane": index, "session_id": self.sessionID,
                "simulation": simulation, "pitch": event])
            if let recordingPitch {
                self.recordEvent(["type": "pitch", "pitch": recordingPitch], index: index)
            }
        }
    }

    func shutdown() { stop(); exit(0) }

    func tick() {
        let now = probe_host_seconds()
        for _ in 0..<32 {
            guard let message = transport.receive() else { break }
            command(message)
        }
        if now - lastPing > 15 || (parentPID > 1 && kill(parentPID, 0) != 0 && errno == ESRCH) { shutdown() }
        for (index, lane) in lanes.enumerated() { lane.drain(monitor: index == 0 ? monitor : nil) }
        lanes.first?.pollPolyphonicWitness { evidence in
            var event: [String: Any] = ["lane": 0, "session_id": sessionID, "discontinuities": Int(evidence.epoch),
                "gate_open": true, "source_host_seconds": evidence.sample_host_seconds,
                "available_host_seconds": evidence.available_host_seconds, "decision_host_seconds": evidence.available_host_seconds]
            if evidence.presence_snapshot || evidence.joint_pitch_mask != 0 {
                if evidence.presence_snapshot {
                    event["presence_snapshot"] = true
                    if evidence.wave_midi != 0 {
                        event["wave_midi"] = Int(evidence.wave_midi)
                        event["wave_pick"] = Int(evidence.wave_pick)
                        if evidence.wave_repeat { event["wave_repeat"] = true }
                        let ready = probe_host_seconds()
                        event["available_host_seconds"] = ready
                        event["decision_host_seconds"] = ready
                    }
                    if evidence.corroborated_midi != 0 { event["corroborated_midi"] = Int(evidence.corroborated_midi) }
                }
                event["type"] = "joint_pitch_set"
                if evidence.stream_expert { event["stream_expert"] = true }
                if evidence.rival_inside != 0 { event["rival_inside"] = Int(evidence.rival_inside) }
                event[evidence.presence_snapshot ? "present_midis" : "onset_notes"] = (0..<54).compactMap { index in
                    evidence.joint_pitch_mask & (UInt64(1) << index) != 0 ? index + 35 : nil
                }
                event["onset_host_seconds"] = evidence.estimated_host_seconds
                event["sample_host_seconds"] = evidence.sample_host_seconds
                event["pcm_available_host_seconds"] = evidence.pcm_available_host_seconds
            } else if evidence.roll_count > 0 {
                var packet = evidence
                let voices = (0..<Int(evidence.roll_count)).map { index in
                    polyphonic_witness_roll_voice(&packet, index)
                }
                event["type"] = "slow_roll_witness"
                event["midis"] = voices.map { Int($0.midi) }
                event["voice_sample_host_seconds"] = voices.map(\.source_host_seconds)
                event["sample_host_seconds"] = evidence.sample_host_seconds
                event["pcm_available_host_seconds"] = evidence.pcm_available_host_seconds
            } else if evidence.is_group {
                event["type"] = "group_query_witness"
                event["group"] = Int(evidence.group)
                event["revision"] = Int(evidence.revision)
                event["midis"] = evidence.count == 2 ? [Int(evidence.midi0), Int(evidence.midi1)] : [Int(evidence.midi0)]
                event["origin_host_seconds"] = evidence.count == 2 ? [evidence.origin0, evidence.origin1] : [evidence.origin0]
                event["sample_host_seconds"] = evidence.sample_host_seconds
                event["pcm_available_host_seconds"] = evidence.pcm_available_host_seconds
                event["deadline_host_seconds"] = evidence.deadline_host_seconds
                event["probability"] = Double(evidence.probability)
                event["horizon_ms"] = Int(evidence.horizon_ms)
            } else {
                event["type"] = "polyphonic_witness"
                event["midi"] = Int(evidence.midi)
                event["start_probability"] = Double(evidence.start_probability)
                event["sounding_probability"] = Double(evidence.sounding_probability)
                event["estimated_host_seconds"] = evidence.estimated_host_seconds
                if evidence.is_voice_attack { event["detector"] = "voice_attack" }
            }
            _ = transport.send(event)
            recordEvent(event, index: 0)
        }
        if let failure = lanes.first?.recordingFailure {
            lanes.first?.recordingFailure = nil
            finishRecording(reason: "write_error", failure: failure)
        }
        for lane in lanes {
            if lane.analyzer.discontinuities != lane.previousDiscontinuities {
                lane.previousDiscontinuities = lane.analyzer.discontinuities
                matcher.reset()
            }
        }
        if !demoAnalyzers.isEmpty { feedDemo(now: now) }
        if let output = monitor, output.failed {
            monitor = nil
            transport.send(["type": "monitor_updated", "ok": false, "stream_id": output.streamID,
                            "message": "本机监听数据发送失败。"])
        }
        if lanes.count == 2 || demoAnalyzers.count == 2 { matcher.advance(now: now) }
        if now - lastHealth > 1 {
            lastHealth = now
            if let output = nativeMonitor {
                output.refreshHealth()
                if output.needsReopen, let lane = lanes.first {
                    output.close()
                    nativeMonitor = nil
                    do {
                        nativeMonitor = try NativeMonitorRoute(capture: lane.handle, streamID: output.streamID,
                            deviceName: output.requestedDevice, volume: output.volume, masterVolume: output.masterVolume,
                            configuration: effects.configurationJSON)
                    } catch {
                        transport.send(["type": "monitor_updated", "backend": "native", "ok": false,
                            "stream_id": output.streamID, "message": String(describing: error)])
                    }
                } else if output.failed {
                    output.close()
                    nativeMonitor = nil
                    transport.send(["type": "monitor_updated", "backend": "native", "ok": false,
                                    "stream_id": output.streamID, "message": "监听输出中断，请检查声音输出设备。"])
                }
            }
            for lane in lanes {
                let alive = property(lane.device.id, kAudioDevicePropertyDeviceIsAlive, fallback: UInt32(0))
                let rate = property(lane.device.id, kAudioDevicePropertyNominalSampleRate, fallback: Double(0))
                let buffer = property(lane.device.id, kAudioDevicePropertyBufferFrameSize, fallback: UInt32(0))
                let info = probe_capture_info(lane.handle)
                if alive == 0 || abs(rate - lane.analyzer.rate) > 1 ||
                    buffer != info.buffer_frames ||
                    (now - lane.started > 4 && (info.received_frames == 0 || now - info.last_callback_seconds > 4)) ||
                    info.render_errors > 5 {
                    let reason = alive == 0 ? "device_removed" :
                        abs(rate - lane.analyzer.rate) > 1 ? "sample_rate_changed" :
                        buffer != info.buffer_frames ? "buffer_changed" :
                        info.render_errors > 5 ? "capture_render_failed" : "capture_stalled"
                    let message = "\(lane.device.name) 已断开、采样率或缓冲被更改，或未提供输入。采集已停止，请刷新设备后重试。"
                    let diagnostics: [String: Any] = ["reason": reason, "uid": lane.device.uid,
                        "sample_rate": rate, "buffer_frames": buffer, "render_errors": info.render_errors]
                    stop()
                    transport.send(["type": "error", "message": message, "diagnostics": diagnostics])
                    break
                }
            }
        }
        if now - lastPublish >= 1.0 / 30 {
            lastPublish = now
            let laneJSON: [[String: Any]] = demoAnalyzers.isEmpty ? lanes.map { $0.json } : demoAnalyzers.enumerated().map {
                var value = $0.element.json
                value["device"] = $0.offset == 0 ? "合成吉他 · A" : "合成麦克风 · B（+25 ms）"
                value["simulation"] = true; value["buffer_frames"] = 128
                value["buffer_ms"] = 128 / demoRate * 1000
                return value
            }
            let sent = transport.send(["type": "frame", "active": !lanes.isEmpty || !demoAnalyzers.isEmpty,
                "simulation": !demoAnalyzers.isEmpty, "session_id": sessionID,
                "lanes": laneJSON, "latency": matcher.summary,
                "warnings": lastWarnings, "config": activeConfig, "host_seconds": now,
                "monitor": nativeMonitor?.json ?? [:]])
            if !sent {
                stop()
                transport.send(["type": "error", "message": "仪表数据发送失败，采集已停止。请检查本机通信或重启游戏。"])
            }
        }
    }

    func feedDemo(now: Double) {
        let target = Int((now - demoStart) * demoRate)
        let count = min(4096, target - demoFrames)
        guard count > 0 else { return }
        for lane in 0..<2 {
            var samples = [Float](repeating: 0, count: count)
            var times = [Double](repeating: 0, count: count)
            for i in 0..<count {
                let t = Double(demoFrames + i) / demoRate
                let shifted = t - 0.4 - (lane == 0 ? 0 : 0.025)
                if shifted >= 0 {
                    let phase = shifted.truncatingRemainder(dividingBy: 1.4)
                    if phase < 0.65 {
                        let attack = min(1, phase / 0.001)
                        let envelope = attack * exp(-phase * 7)
                        samples[i] = Float(envelope * (0.35 * sin(2 * .pi * 82.406889 * phase) +
                            0.16 * sin(2 * .pi * 164.813778 * phase) + 0.07 * sin(2 * .pi * 247.220667 * phase)))
                        if lane == 1 { samples[i] *= 0.75 }
                    }
                }
                times[i] = demoStart + t
            }
            samples.withUnsafeBufferPointer { s in times.withUnsafeBufferPointer { t in
                if lane == 0 {
                    monitor?.send(samples: s.baseAddress!, times: t.baseAddress!, count: count, rate: demoRate, firstFrame: UInt64(demoFrames),
                                  positions: nil, availableTimes: nil, available: now)
                }
                if lane == 0, let writer = recording {
                    do { try writer.append(samples: s.baseAddress!, times: t.baseAddress!, availableTimes: nil, count: count) }
                    catch { finishRecording(reason: "write_error", failure: String(describing: error)) }
                }
                demoAnalyzers[lane].feed(samples: s.baseAddress!, times: t.baseAddress!, count: count)
            } }
        }
        demoFrames += count
    }
}
