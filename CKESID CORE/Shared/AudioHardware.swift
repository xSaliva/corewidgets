import AudioToolbox
import CoreAudio
import Foundation

struct OutputDevice: Identifiable, Equatable, Sendable {
    let id: AudioDeviceID
    let uid: String
    let name: String
}

struct AudioState: Equatable, Sendable {
    var outputs: [OutputDevice] = []
    var current: AudioDeviceID?
    var volume: Double?
    var muted: Bool?
    var adjustable = false
    var muteAdjustable = false
    var canSwitch = false

    var device: OutputDevice? { outputs.first { $0.id == current } }
}

enum AudioHardware {
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(
        _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var property = property
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let result = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &property, 0, nil, &size, $0)
        }
        return result == noErr ? value : nil
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        let value = read(id, address(selector), nil as Unmanaged<CFString>?) ?? nil
        return value.map { $0.takeRetainedValue() as String }
    }

    private static func writable(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress) -> Bool {
        var property = property
        var flag = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(id, &property, &flag) == noErr && flag.boolValue
    }

    private static func write<T>(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress, _ value: T) throws {
        var property = property
        var value = value
        let status = withUnsafePointer(to: &value) {
            AudioObjectSetPropertyData(id, &property, 0, nil, UInt32(MemoryLayout<T>.size), $0)
        }
        guard status == noErr else { throw CoreError("Core Audio refused the change (\(status)).") }
    }

    private static func list<T>(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress, zero: T) -> [T] {
        var property = property
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &property, 0, nil, &size) == noErr, size > 0 else { return [] }
        var values = Array(repeating: zero, count: Int(size) / MemoryLayout<T>.stride)
        let status = values.withUnsafeMutableBufferPointer {
            AudioObjectGetPropertyData(id, &property, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? Array(values.prefix(Int(size) / MemoryLayout<T>.stride)) : []
    }

    private static var route: AudioObjectPropertyAddress { address(kAudioHardwarePropertyDefaultOutputDevice) }
    private static var mute: AudioObjectPropertyAddress {
        address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
    }

    private static func volumeProperties() -> [AudioObjectPropertyAddress] {
        [address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput),
         address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput)]
    }

    static func observeDefaultOutput(_ listener: @escaping AudioObjectPropertyListenerBlock) {
        var property = route
        AudioObjectAddPropertyListenerBlock(system, &property, .main, listener)
    }

    static func observeOutput(_ id: AudioDeviceID, enabled: Bool, listener: @escaping AudioObjectPropertyListenerBlock) {
        var properties = volumeProperties() + [mute]
        for index in properties.indices where AudioObjectHasProperty(id, &properties[index]) {
            if enabled {
                AudioObjectAddPropertyListenerBlock(id, &properties[index], .main, listener)
            } else {
                AudioObjectRemovePropertyListenerBlock(id, &properties[index], .main, listener)
            }
        }
    }

    private static func volumeControl(_ id: AudioDeviceID) -> (AudioObjectPropertyAddress, Double)? {
        for property in volumeProperties() {
            if let value = read(id, property, Float32.zero), value.isFinite {
                return (property, Measures.clamp(Double(value)))
            }
        }
        return nil
    }

    static func outputs() -> [OutputDevice] {
        list(system, address(kAudioHardwarePropertyDevices), zero: AudioDeviceID.zero).compactMap { id in
            let streams = list(id, address(kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput),
                               zero: AudioStreamID.zero)
            guard !streams.isEmpty,
                  let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return OutputDevice(id: id, uid: uid, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func readState(outputs: [OutputDevice]) -> AudioState {
        let current = read(system, route, AudioDeviceID.zero).flatMap { $0 == 0 ? nil : $0 }
        var state = AudioState(outputs: outputs, current: current, canSwitch: writable(system, route))
        if let current {
            if let (property, value) = volumeControl(current) {
                state.volume = value
                state.adjustable = writable(current, property)
            }
            state.muted = read(current, mute, UInt32.zero).map { $0 != 0 }
            state.muteAdjustable = state.muted != nil && writable(current, mute)
        }
        return state
    }

    private static func confirmCurrent(_ id: AudioDeviceID) throws {
        guard id != 0, read(system, route, AudioDeviceID.zero) == id else {
            throw CoreError("The output changed. Select the current device and try again.")
        }
    }

    static func setVolume(_ fraction: Double, on id: AudioDeviceID) throws {
        try confirmCurrent(id)
        guard fraction.isFinite, let (property, _) = volumeControl(id), writable(id, property) else {
            throw CoreError("This output does not offer volume adjustment.")
        }
        try write(id, property, Float32(Measures.clamp(fraction)))
    }

    static func setMute(_ muted: Bool, on id: AudioDeviceID) throws {
        try confirmCurrent(id)
        guard writable(id, mute) else { throw CoreError("This output does not offer mute.") }
        try write(id, mute, UInt32(muted ? 1 : 0))
    }

    static func select(_ id: AudioDeviceID) throws {
        guard outputs().contains(where: { $0.id == id }), writable(system, route) else {
            throw CoreError("This output cannot be selected.")
        }
        try write(system, route, id)
    }
}
