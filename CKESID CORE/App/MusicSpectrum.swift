import AppKit
import CoreAudio
import Foundation
import Observation

@MainActor @Observable
final class MusicSpectrum {
    enum State: String { case idle, starting, listening, quiet, unavailable }
    private(set) var state = State.idle
    private(set) var levels = [Float](repeating: 0, count: SpectrumAnalysis.bandCount)
    @ObservationIgnored private var consumers: Set<UUID> = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var engine: ProcessSpectrumTap?
    @ObservationIgnored private var target: Int32?
    @ObservationIgnored private var source: MusicSource = .appleMusic
    @ObservationIgnored private var exchange = SpectrumExchange()
    @ObservationIgnored private var outputDevice: AudioObjectID = 0
    @ObservationIgnored private var routeCheckedAt: Double = 0
    @ObservationIgnored private var quietSince: Double?
    @ObservationIgnored private var pidCheckedAt: Double = 0
    @ObservationIgnored private var cachedPID: Int32?

    deinit { task?.cancel(); engine?.stop() }

    static var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    var explanation: String {
        guard Self.isSupported else { return "Audio spectrum requires macOS 14.2 or later. Playback motion is available on this Mac." }
        return switch state {
        case .idle: "Audio spectrum is idle."
        case .starting: "Waiting for audio access…"
        case .listening: "Live spectrum from the selected music player."
        case .quiet: "No audible signal. The player may be quiet, protected audio may be silent, or macOS may be blocking System Audio Recording."
        case .unavailable: "Spectrum unavailable. Allow System Audio Recording in Privacy & Security, then try again. Protected audio may be silent."
        }
    }

    func observe(_ id: UUID, active: Bool, source: MusicSource) {
        if active {
            if self.source != source { self.source = source; pidCheckedAt = 0; cachedPID = nil }
            consumers.insert(id)
        } else { consumers.remove(id) }
        if consumers.isEmpty { stop(); return }
        guard Self.isSupported else { state = .unavailable; return }
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
        }
    }

    func retry() {
        stopEngine()
        exchange?.release()
        state = .idle
    }

    private func tick() {
        let uptime = ProcessInfo.processInfo.systemUptime
        if uptime - pidCheckedAt >= 1 || pidCheckedAt == 0 {
            pidCheckedAt = uptime
            cachedPID = NSRunningApplication.runningApplications(withBundleIdentifier: source.bundleIdentifier).first?.processIdentifier
        }
        guard let pid = cachedPID else { stopEngine(); state = .idle; levels = .init(repeating: 0, count: 17); return }
        if target != pid { stopEngine(); target = pid }
        if uptime - routeCheckedAt > 1 {
            routeCheckedAt = uptime
            var device: AudioObjectID = 0
            var size = UInt32(MemoryLayout<AudioObjectID>.size)
            var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr {
                if outputDevice != 0, outputDevice != device { stopEngine() }
                outputDevice = device
            }
        }
        guard let exchange else { state = .unavailable; return }
        let local = engine?.snapshot()
        let frame = exchange.update(target: pid, local: local)
        guard let ownsCapture = frame.ownsCapture else { return }
        if ownsCapture {
            if engine == nil {
                if #available(macOS 14.2, *) {
                    let tap = ProcessSpectrumTap()
                    engine = tap
                    tap.start(pid: pid)
                } else { state = .unavailable }
            }
        } else if engine != nil { stopEngine() }
        if levels != frame.levels { levels = frame.levels }
        var nextState = State(rawValue: frame.status) ?? .starting
        if nextState == .listening, (frame.levels.max() ?? 0) <= 0.02 {
            if quietSince == nil { quietSince = uptime }
            if let quietSince, uptime - quietSince >= 10 { nextState = .quiet }
        } else { quietSince = nil }
        if state != nextState { state = nextState }
    }

    private func stopEngine() { engine?.stop(); engine = nil }
    private func stop() {
        task?.cancel(); task = nil
        stopEngine(); target = nil
        exchange?.release()
        levels = .init(repeating: 0, count: 17)
        state = .idle
        quietSince = nil
    }
}

// A single 4 KB live mailbox, with an expiring capture lease. It holds band levels,
// never PCM. flock is nonblocking and releases automatically if a process exits.
// Both app and helper can display the same spectrum without creating two taps.
private final class SpectrumExchange {
    private let descriptor: Int32
    private let memory: UnsafeMutableRawPointer
    private let pid = getpid()
    init?() {
        guard let folder = CoreSnapshot.file?.deletingLastPathComponent() else { return nil }
        descriptor = open(folder.appending(path: "music-spectrum.frame").path, O_RDWR | O_CREAT | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { return nil }
        guard ftruncate(descriptor, 4096) == 0,
              let address = mmap(nil, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0), address != MAP_FAILED else {
            close(descriptor); return nil
        }
        memory = address
    }
    deinit { munmap(memory, 4096); close(descriptor) }

    struct Frame { var ownsCapture: Bool?; var levels: [Float]; var status: String }
    func update(target: Int32, local: ProcessSpectrumTap.Snapshot?) -> Frame {
        var frame = Frame(ownsCapture: nil, levels: .init(repeating: 0, count: 17), status: "starting")
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return frame }
        defer { flock(descriptor, LOCK_UN) }
        let now = ProcessInfo.processInfo.systemUptime
        let owner = memory.load(fromByteOffset: 0, as: Int32.self)
        let sampleTarget = memory.load(fromByteOffset: 4, as: Int32.self)
        let heartbeat = memory.load(fromByteOffset: 8, as: Double.self)
        let owns = owner == pid || owner == 0 || heartbeat > now || now - heartbeat > 1 || kill(owner, 0) != 0
        frame.ownsCapture = owns
        if owns {
            memory.storeBytes(of: pid, toByteOffset: 0, as: Int32.self)
            memory.storeBytes(of: target, toByteOffset: 4, as: Int32.self)
            memory.storeBytes(of: now, toByteOffset: 8, as: Double.self)
            let status: Int32 = local?.status == "listening" ? 2 : local?.status == "unavailable" ? 3 : 1
            memory.storeBytes(of: status, toByteOffset: 16, as: Int32.self)
            for i in 0..<17 { memory.storeBytes(of: local?.levels[i] ?? 0, toByteOffset: 24 + i * 4, as: Float.self) }
        }
        if owns || sampleTarget == target {
            let status = memory.load(fromByteOffset: 16, as: Int32.self)
            frame.status = status == 2 ? "listening" : status == 3 ? "unavailable" : "starting"
            for i in 0..<17 {
                let value = memory.load(fromByteOffset: 24 + i * 4, as: Float.self)
                frame.levels[i] = value.isFinite ? min(1, max(0, value)) : 0
            }
        }
        return frame
    }
    func release() {
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return }
        defer { flock(descriptor, LOCK_UN) }
        if memory.load(fromByteOffset: 0, as: Int32.self) == pid {
            memory.storeBytes(of: Int32(0), toByteOffset: 0, as: Int32.self)
        }
    }
}

private final class ProcessSpectrumTap: @unchecked Sendable {
    struct Snapshot { var levels: [Float]; var status: String }
    private static let controlQueue = DispatchQueue(label: "gr.ckesidis.core.music-spectrum-control", qos: .utility)
    private var queue: DispatchQueue { Self.controlQueue }
    private let audioQueue = DispatchQueue(label: "gr.ckesidis.core.music-spectrum-audio", qos: .userInitiated)
    private let lock = NSLock()
    private var frame = Snapshot(levels: .init(repeating: 0, count: 17), status: "starting")
    private var tapID: AudioObjectID = 0
    private var deviceID: AudioObjectID = 0
    private var ioProc: AudioDeviceIOProcID?
    private var running = false
    private var analysis = SpectrumAnalysis()
    private var sampleRate: Double = 48_000
    private var lastFrame: Double = 0

    func snapshot() -> Snapshot { lock.lock(); defer { lock.unlock() }; return frame }
    private func publish(_ status: String, levels: [Float]? = nil) {
        lock.lock(); defer { lock.unlock() }
        frame.status = status
        if let levels { frame.levels = levels }
    }

    @available(macOS 14.2, *)
    func start(pid: Int32) {
        queue.async { [self] in
            do { try create(pid: pid) }
            catch { destroy(); publish("unavailable", levels: .init(repeating: 0, count: 17)) }
        }
    }
    func stop() { queue.async { [self] in destroy() } }

    @available(macOS 14.2, *)
    private func create(pid: Int32) throws {
        var process: AudioObjectID = 0
        var processPID = pid
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                            UInt32(MemoryLayout<Int32>.size), &processPID, &size, &process))
        guard process != kAudioObjectUnknown else { throw TapError() }
        let description = CATapDescription(monoMixdownOfProcesses: [process])
        description.name = "CoreWidgets Music Spectrum"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tapID))
        address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription()
        size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format))
        guard format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 32,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0 else { throw TapError() }
        sampleRate = format.mSampleRate
        let configuration: [String: Any] = [
            kAudioAggregateDeviceNameKey: "CoreWidgets Spectrum",
            kAudioAggregateDeviceUIDKey: "gr.ckesidis.core.spectrum." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                              kAudioSubTapDriftCompensationKey: true]]
        ]
        try check(AudioHardwareCreateAggregateDevice(configuration as CFDictionary, &deviceID))
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, deviceID, audioQueue) { [weak self] _, data, _, _, _ in self?.consume(data) })
        try check(AudioDeviceStart(deviceID, ioProc))
        running = true
        publish("listening")
    }

    private func consume(_ input: UnsafePointer<AudioBufferList>) {
        guard let analysis else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let buffer = buffers.first, let bytes = buffer.mData else { return }
        let channels = max(1, Int(buffer.mNumberChannels))
        let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
        let values = bytes.assumingMemoryBound(to: Float.self)
        for i in stride(from: 0, to: count, by: channels) { analysis.append(values[i]) }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastFrame >= 0.05 {
            lastFrame = now
            publish("listening", levels: analysis.levels(sampleRate: sampleRate))
        }
    }
    private func destroy() {
        if running { AudioDeviceStop(deviceID, ioProc); running = false }
        if let ioProc { AudioDeviceDestroyIOProcID(deviceID, ioProc); self.ioProc = nil }
        if deviceID != 0 { AudioHardwareDestroyAggregateDevice(deviceID); deviceID = 0 }
        if tapID != 0 {
            if #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
            tapID = 0
        }
    }
    private func check(_ status: OSStatus) throws { if status != noErr { throw TapError() } }
    private struct TapError: Error {}
}
