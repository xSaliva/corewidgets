import AppKit
import CoreGraphics
import Observation

/// Built-in display brightness. macOS has no public call for it, so each function is looked up and may be missing.
enum DisplayBrightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static func find<T>(_ name: String, as type: T.Type) -> T? {
        guard let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
              let symbol = dlsym(library, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }
    private static let get = find("DisplayServicesGetBrightness", as: Get.self)
    private static let set = find("DisplayServicesSetBrightness", as: Set.self)

    private static var display: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static func read() -> Double? {
        guard let get, let display else { return nil }
        var value: Float = 0
        guard get(display, &value) == 0, (0...1).contains(value) else { return nil }
        return Double(value)
    }

    static func write(_ value: Double) -> Bool {
        guard let set, let display else { return false }
        return set(display, Float(min(1, max(0, value)))) == 0
    }
}

/// Shows volume and brightness changes in the notch instead of the macOS overlay. Opt-in; needs Accessibility access,
/// because only then can the key press be handled here rather than by macOS. Whenever the notch cannot show the
/// change, the key is passed on untouched and macOS behaves as usual.
@MainActor @Observable
final class NotchControls {
    static let shared = NotchControls()
    private static let key = DeskPreferenceKey.make("core-notch-controls")
    private(set) var wanted = UserDefaults.standard.bool(forKey: key)
    /// Asked for, but macOS has not granted Accessibility access yet.
    private(set) var needsAccess = false
    @ObservationIgnored private weak var panel: QuickPanelController?
    @ObservationIgnored private weak var model: CoreModel?
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var source: CFRunLoopSource?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var handled: Set<Int> = []
    @ObservationIgnored private var target: (volume: Double, at: Date)?

    func install(model: CoreModel, panel: QuickPanelController) {
        guard self.panel == nil else { return }
        self.model = model
        self.panel = panel
        NotificationCenter.default.addObserver(forName: ProStore.didChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NotchControls.shared.update() }
        }
        update()
    }

    func setWanted(_ value: Bool) {
        if value, !ProGate.allows(.notchControls) { return }
        wanted = value
        UserDefaults.standard.set(value, forKey: Self.key)
        if value { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
        update()
    }

    private func update() {
        guard wanted, ProStore.shared.isPro else { stop(); return }
        guard AXIsProcessTrusted() else {
            needsAccess = true
            // Access can be granted at any time; macOS does not announce it.
            if waiting == nil {
                waiting = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(2))
                        guard !Task.isCancelled, let self else { return }
                        if AXIsProcessTrusted() { waiting = nil; update(); return }
                    }
                }
            }
            return
        }
        needsAccess = false
        startTap()
    }

    private func stop() {
        waiting?.cancel()
        waiting = nil
        needsAccess = false
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        handled = []
    }

    private func startTap() {
        guard tap == nil else { return }
        let systemDefined = CGEventMask(1) << 14
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: systemDefined, callback: { _, type, event, _ in
            let consumed = MainActor.assumeIsolated { NotchControls.shared.receive(type, event) }
            return consumed ? nil : Unmanaged.passUnretained(event)
        }, userInfo: nil)
        guard let tap else { needsAccess = true; return }
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// True when the key was handled here and macOS should not see it.
    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type.rawValue == 14, let press = NSEvent(cgEvent: event), press.subtype.rawValue == 8,
              let (key, down) = MediaKey.decode(data1: press.data1) else { return false }
        let code = (press.data1 & 0xFFFF_0000) >> 16
        // A release follows its press: both here, or both to macOS.
        guard down else { return handled.remove(code) != nil }
        let flags = press.modifierFlags
        // ⌥ alone opens Sound or Displays settings; leave it and every other combination to macOS.
        let fine = flags.contains([.shift, .option])
        guard !flags.contains(.command), !flags.contains(.control), fine || !flags.contains(.option),
              apply(key, fine: fine) else { return false }
        handled.insert(code)
        return true
    }

    private func apply(_ key: MediaKey, fine: Bool) -> Bool {
        guard let panel, let model, panel.canShowGlance else { return false }
        switch key {
        case .volumeUp, .volumeDown:
            guard model.audio.adjustable, let current = model.audio.volume else { return false }
            // Held keys arrive faster than the device reports back, so continue from the last value asked for.
            let start = target.flatMap { Date().timeIntervalSince($0.at) < 0.6 ? $0.volume : nil } ?? current
            let next = MediaKey.step(start, up: key == .volumeUp, fine: fine)
            target = (next, .now)
            if key == .volumeUp, model.audio.muted == true { model.toggleMute() }
            model.setVolume(next)
            panel.showVolume(next, muted: key == .volumeDown && model.audio.muted == true)
        case .mute:
            guard model.audio.muteAdjustable, let muted = model.audio.muted else { return false }
            model.toggleMute()
            panel.showVolume(model.audio.volume, muted: !muted)
        case .brightnessUp, .brightnessDown:
            guard let current = DisplayBrightness.read() else { return false }
            let next = MediaKey.step(current, up: key == .brightnessUp, fine: fine)
            guard DisplayBrightness.write(next) else { return false }
            panel.showBrightness(next)
        }
        return true
    }
}

/// Says in the notch when a download has finished. Opt-in; looks only at names and sizes in the Downloads folder.
@MainActor @Observable
final class DownloadWatcher {
    static let shared = DownloadWatcher()
    private static let key = DeskPreferenceKey.make("core-download-notices")
    private(set) var enabled = UserDefaults.standard.bool(forKey: key)
    @ObservationIgnored var onFinish: ((String) -> Void)?
    @ObservationIgnored private var source: DispatchSourceFileSystemObject?
    @ObservationIgnored private var known: Set<String> = []
    @ObservationIgnored private var check: Task<Void, Never>?

    func start() { if enabled { begin() } }

    func setEnabled(_ value: Bool) {
        enabled = value
        UserDefaults.standard.set(value, forKey: Self.key)
        if value { begin() } else { source?.cancel(); source = nil; check?.cancel() }
    }

    private static var folder: URL? { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first }

    nonisolated private static func list(_ folder: URL) -> [String: Int] {
        let keys: [URLResourceKey] = [.fileSizeKey, .isDirectoryKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return Dictionary(urls.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return (url.lastPathComponent, values?.isDirectory == true ? 1 : values?.fileSize ?? 0)
        }) { first, _ in first }
    }

    private func begin() {
        guard source == nil, let folder = Self.folder else { return }
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        known = DownloadListing.finished(Self.list(folder))
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { DownloadWatcher.shared.changed() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    private func changed() {
        check?.cancel()
        check = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1)) // Browsers rename and tidy up in several steps.
            guard !Task.isCancelled, let folder = Self.folder else { return }
            let now = DownloadListing.finished(await Task.detached { Self.list(folder) }.value)
            guard !Task.isCancelled, let self else { return }
            let new = now.subtracting(known)
            known = now
            if new.count == 1, let name = new.first { onFinish?(name) }
            else if new.count > 1 { onFinish?("\(new.count) downloads") }
        }
    }
}
