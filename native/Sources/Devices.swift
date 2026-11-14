import Foundation
import CoreAudio

struct AudioDevice {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let channels: Int
    let rate: Double
    let rates: [Double]
    let rateSettable: Bool
    let buffer: UInt32
    let deviceLatency: UInt32
    let streamLatency: UInt32
    let safety: UInt32
    let transport: String
    let inputKind: String
    let isDefaultInput: Bool?

    var json: [String: Any] {
        ["id": id, "uid": uid, "name": name, "channels": channels,
         "rate": rate, "rates": rates, "rate_settable": rateSettable, "buffer_frames": buffer,
         "device_latency_frames": deviceLatency, "stream_latency_frames": streamLatency,
         "safety_frames": safety,
         "transport": transport, "input_kind": inputKind,
         "is_default_input": isDefaultInput.map { $0 as Any } ?? NSNull(),
         "form_factor": NSNull(),
         "reported_input_ms": 1000 * Double(deviceLatency + streamLatency + safety) / max(1, rate)]
    }
}

func property<T>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector,
                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                 fallback: T) -> T {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                           mElement: kAudioObjectPropertyElementMain)
    var value = fallback
    var size = UInt32(MemoryLayout<T>.size)
    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0)
    }
    return status == noErr ? value : fallback
}

func propertyArray<T>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector,
                      scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                      type: T.Type) -> [T] {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                           mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
    let storage = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
    defer { storage.deallocate() }
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, storage) == noErr else { return [] }
    return Array(UnsafeBufferPointer(start: storage.assumingMemoryBound(to: T.self),
                                    count: Int(size) / MemoryLayout<T>.stride))
}

func deviceString(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
    var result: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr,
          let string = result?.takeRetainedValue() else { return "" }
    return string as String
}

func inputChannelCount(_ id: AudioDeviceID) -> Int {
    var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
        mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
    let storage = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
    defer { storage.deallocate() }
    guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, storage) == noErr else { return 0 }
    let buffers = UnsafeMutableAudioBufferListPointer(storage.assumingMemoryBound(to: AudioBufferList.self))
    return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
}

func nominalRateIsSettable(_ id: AudioDeviceID) -> Bool {
    var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var settable: DarwinBoolean = false
    return AudioObjectIsPropertySettable(id, &address, &settable) == noErr && settable.boolValue
}

func audioDeviceTransport(_ transport: UInt32) -> String {
    switch transport {
    case kAudioDeviceTransportTypeUSB: return "usb"
    case kAudioDeviceTransportTypeBuiltIn: return "builtin"
    case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate,
         kAudioDeviceTransportTypeAutoAggregate: return "virtual"
    case kAudioDeviceTransportTypeUnknown: return "unknown"
    default: return "other"
    }
}

func audioDeviceInputKind(_ terminalTypes: [UInt32]) -> String {
    let kinds = Set(terminalTypes.map { terminal -> String in
        switch terminal {
        case kAudioStreamTerminalTypeLine: return "line"
        case kAudioStreamTerminalTypeMicrophone, kAudioStreamTerminalTypeHeadsetMicrophone,
             kAudioStreamTerminalTypeReceiverMicrophone: return "microphone"
        default: return "unknown"
        }
    })
    // Mixed or unreported stream types do not identify a particular jack.
    guard kinds.count == 1, let kind = kinds.first else { return "unknown" }
    return kind
}

func inputDevices() -> [AudioDevice] {
    let defaultInput: AudioDeviceID = property(AudioObjectID(kAudioObjectSystemObject),
        kAudioHardwarePropertyDefaultInputDevice, fallback: AudioDeviceID(kAudioObjectUnknown))
    return propertyArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices,
                  type: AudioDeviceID.self).compactMap { id in
        let channels = inputChannelCount(id)
        guard channels > 0 else { return nil }
        let ranges = propertyArray(id, kAudioDevicePropertyAvailableNominalSampleRates, type: AudioValueRange.self)
        let rates: [Double] = [44100, 48000].filter { rate in
            ranges.contains { $0.mMinimum <= rate && $0.mMaximum >= rate }
        }
        let streams = propertyArray(id, kAudioDevicePropertyStreams,
                                    scope: kAudioDevicePropertyScopeInput, type: AudioStreamID.self)
        let streamLatency = streams.map {
            property($0, kAudioStreamPropertyLatency, fallback: UInt32(0))
        }.max() ?? 0
        let terminalTypes: [UInt32] = streams.map {
            property($0, kAudioStreamPropertyTerminalType, fallback: UInt32(0))
        }
        return AudioDevice(id: id, uid: deviceString(id, kAudioDevicePropertyDeviceUID),
            name: deviceString(id, kAudioObjectPropertyName), channels: channels,
            rate: property(id, kAudioDevicePropertyNominalSampleRate, fallback: Double(0)), rates: rates,
            rateSettable: nominalRateIsSettable(id),
            buffer: property(id, kAudioDevicePropertyBufferFrameSize, fallback: UInt32(0)),
            deviceLatency: property(id, kAudioDevicePropertyLatency, scope: kAudioDevicePropertyScopeInput, fallback: UInt32(0)),
            streamLatency: streamLatency,
            safety: property(id, kAudioDevicePropertySafetyOffset, scope: kAudioDevicePropertyScopeInput, fallback: UInt32(0)),
            transport: audioDeviceTransport(property(id, kAudioDevicePropertyTransportType, fallback: UInt32(0))),
            inputKind: audioDeviceInputKind(terminalTypes),
            isDefaultInput: defaultInput == kAudioObjectUnknown ? nil : id == defaultInput)
    }
}

func requestRate(_ device: AudioDevice, _ requested: Double) -> String? {
    if abs(device.rate - requested) < 1 { return nil }
    guard device.rateSettable, device.rates.contains(requested) else {
        return "\(device.name) 不支持请求的 \(Int(requested)) Hz，将按设备实际采样率分析。"
    }
    var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var rate = requested
    let status = AudioObjectSetPropertyData(device.id, &address, 0, nil,
                                            UInt32(MemoryLayout<Double>.size), &rate)
    if status != noErr { return "\(device.name) 拒绝更改采样率（\(status)），将读取实际值。" }
    // A rate change is asynchronous. Poll only during setup, never in the callback.
    for _ in 0..<30 {
        if abs(property(device.id, kAudioDevicePropertyNominalSampleRate, fallback: Double(0)) - requested) < 1 {
            return nil
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return "\(device.name) 采样率切换未确认，将读取实际值。"
}
