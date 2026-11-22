import Foundation
import CoreAudio

/// Control-thread owner of the native output. The capture owns the DSP worker.
final class NativeMonitorRoute {
    let runtime: OpaquePointer
    private var output: OpaquePointer?
    private var outputInfo = ProbeMonitorOutputInfo()
    private(set) var failed = false
    private(set) var volume: Float
    private(set) var masterVolume: Float
    let streamID: Int
    let device: AudioDeviceID
    let requestedDevice: String
    private let started = probe_host_seconds()

    static func outputDevice(named name: String) throws -> AudioDeviceID {
        if name == "Default" {
            let device = property(AudioObjectID(kAudioObjectSystemObject),
                                  kAudioHardwarePropertyDefaultOutputDevice, fallback: AudioDeviceID(0))
            guard device != 0 else { throw LabError.message("声音输出设备不可用。") }
            return device
        }
        let devices = propertyArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices,
                                    type: AudioDeviceID.self)
        guard let device = devices.first(where: {
            deviceString($0, kAudioObjectPropertyName) == name &&
            !propertyArray($0, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput,
                           type: AudioStreamID.self).isEmpty
        }) else { throw LabError.message("所选声音输出设备不可用。") }
        return device
    }

    init(capture: OpaquePointer, streamID: Int, deviceName: String, volume: Float, masterVolume: Float,
         configuration: String) throws {
        guard let runtime = probe_capture_monitor(capture) else {
            throw LabError.message("无法准备原生监听。")
        }
        self.runtime = runtime
        self.volume = volume
        self.masterVolume = masterVolume
        self.streamID = streamID
        self.requestedDevice = deviceName
        self.device = try Self.outputDevice(named: deviceName)
        var message = [CChar](repeating: 0, count: 256)
        guard configuration.withCString({ gg_monitor_configure_json(runtime, $0, &message, message.count) }) != 0 else {
            throw LabError.message(String(cString: message))
        }
        var error: Int32 = 0
        // Capture already negotiated this device's buffer. Do not change it when
        // opening the same endpoint; a different endpoint gets the same hint.
        let buffer = probe_capture_info(capture).buffer_frames
        guard let output = probe_monitor_output_open(runtime, device, buffer, &error) else {
            throw LabError.message("无法打开声音输出设备（Core Audio \(error)）。")
        }
        self.output = output
        self.outputInfo = probe_monitor_output_info(output)
        gg_monitor_set_master_volume(runtime, masterVolume)
        gg_monitor_set_active(runtime, 1, gg_monitor_gain_for_level(volume))
    }

    deinit { close() }

    func close() {
        guard let output = output else { return }
        gg_monitor_set_active(runtime, 0, 0)
        probe_monitor_output_close(output)
        self.output = nil
    }

    func setVolume(_ volume: Float, masterVolume: Float) {
        self.volume = volume
        self.masterVolume = masterVolume
        gg_monitor_set_master_volume(runtime, masterVolume)
        gg_monitor_set_active(runtime, 1, gg_monitor_gain_for_level(volume))
    }

    /// Called with the existing one-second device health check, off the callback.
    func refreshHealth() {
        guard let output = output else { return }
        outputInfo = probe_monitor_output_info(output)
        failed = outputInfo.device_alive == 0 || outputInfo.render_errors > 0 ||
            (probe_host_seconds() - started > 4 && probe_host_seconds() - outputInfo.last_callback_seconds > 4)
    }

    var needsReopen: Bool {
        if requestedDevice == "Default", let current = try? Self.outputDevice(named: "Default"), current != device {
            return true
        }
        let rate = property(device, kAudioDevicePropertyNominalSampleRate, fallback: Double(0))
        return rate > 0 && abs(rate - outputInfo.sample_rate) > 1
    }

    var json: [String: Any] {
        let info = outputInfo
        let stats = gg_monitor_stats(runtime)
        return ["backend": "native", "stream_id": streamID, "ok": !failed,
            "sample_rate": stats.input_rate, "output_sample_rate": info.sample_rate,
            "output_device": requestedDevice, "output_buffer_frames": info.buffer_frames,
            "output_device_latency_frames": info.device_latency_frames,
            "output_stream_latency_frames": info.stream_latency_frames,
            "output_safety_frames": info.safety_offset_frames,
            "output_unit_latency_seconds": info.unit_latency_seconds,
            "input_frames": stats.input_frames, "output_frames": stats.output_frames,
            "processed_frames": stats.processed_frames, "underrun_frames": stats.underrun_frames,
            "dropped_input_frames": stats.dropped_input_frames, "dropped_output_frames": stats.dropped_output_frames,
            "input_queue_frames": stats.input_queue_frames, "output_queue_frames": stats.output_queue_frames,
            "correction_ppm": stats.correction_ppm, "max_process_ms": stats.max_process_ms,
            "requested_frames": stats.requested_frames, "startup_silent_frames": stats.startup_silent_frames,
            "input_effective_rate": stats.input_effective_rate, "output_effective_rate": stats.output_effective_rate,
            "clock_uncertainty_ppm": stats.clock_uncertainty_ppm, "clock_ready": stats.clock_ready != 0,
            "reserve_frames": stats.reserve_frames, "max_ready_delay_ms": stats.max_ready_delay_ms,
            "resampling_filter_delay_ms": stats.resampling_filter_delay_ms,
            "active": stats.active != 0, "realtime_scheduling": stats.realtime_scheduling != 0]
    }
}
