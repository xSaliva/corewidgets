import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum DesktopBarMode: String, CaseIterable, Codable, Identifiable {
    case desktop, dock
    var id: Self { self }
    var title: String { self == .desktop ? "Desktop" : "Dock" }
}

enum DesktopBarOrientation: String, CaseIterable, Codable, Identifiable {
    case horizontal, vertical
    var id: Self { self }
    var title: String { rawValue.capitalized }
}

enum DesktopBarPlacement: String, CaseIterable, Codable, Identifiable {
    case left, center, right, free
    var id: Self { self }
    var title: String { rawValue.capitalized }
}

enum DesktopBarDisplay: String, CaseIterable, Codable, Identifiable {
    case notch, builtIn, primary
    var id: Self { self }
    var title: String {
        switch self {
        case .notch: "Same as notch"
        case .builtIn: "Built-in Mac display"
        case .primary: "Main system display"
        }
    }
}

enum DesktopBarModule: String, CaseIterable, Codable, Identifiable {
    case apps, clock, music, sound, power, session, smart
    var id: Self { self }
    var title: String { rawValue.capitalized }
    var icon: String {
        switch self {
        case .apps: "square.grid.2x2"
        case .clock: "clock"
        case .music: "music.note"
        case .sound: "speaker.wave.2"
        case .power: "battery.75percent"
        case .session: "timer"
        case .smart: "sparkles"
        }
    }
    var preferredHeight: CGFloat {
        switch self {
        case .apps: 170
        case .clock: 76
        case .music: 110
        case .sound: 82
        case .power: 62
        case .session: 66
        case .smart: 88
        }
    }
    var preferredWidth: CGFloat {
        switch self {
        case .apps: 156
        case .clock: 88
        case .music: 180
        case .sound: 124
        case .power: 75
        case .session: 96
        case .smart: 152
        }
    }
}

struct DesktopBarApp: Identifiable {
    let id: String
    let name: String
    let icon: NSImage
    let isRunning: Bool
    let isPinned: Bool
    let isFrontmost: Bool
}

struct DesktopBarConfiguration: Codable, Equatable {
        var enabled = false
        var mode: DesktopBarMode = .desktop
        var placement: DesktopBarPlacement = .center
        var display: DesktopBarDisplay = .notch
        var modules: [DesktopBarModule] = [.apps, .music, .sound, .clock]
        var pins: [AppShortcut] = []
        var anchor: DeskDisplayAnchor?
        var scale: Double?
        var orientation: DesktopBarOrientation?
    }


@MainActor @Observable final class DesktopBarController: NSObject, NSWindowDelegate {

    private let key: String
    private var settings: DesktopBarConfiguration
    /// The bar is Pro. When a trial ends the saved choice stays, and the bar returns with Pro.
    var enabled: Bool { settings.enabled && ProStore.shared.isPro }
    var mode: DesktopBarMode { settings.mode }
    var placement: DesktopBarPlacement { settings.placement }
    var display: DesktopBarDisplay { settings.display }
    var scale: Double { settings.scale ?? 1 }
    var orientation: DesktopBarOrientation { settings.orientation ?? .horizontal }
    var unscaledLength: CGFloat {
        modules.reduce(CGFloat(114)) { $0 + (orientation == .vertical ? $1.preferredHeight : $1.preferredWidth) }
    }
    var sceneConfiguration: DesktopBarConfiguration { settings }
    var modules: [DesktopBarModule] { settings.modules }
    private(set) var apps: [DesktopBarApp] = []
    private(set) var issue: String?
    @ObservationIgnored private weak var model: CoreModel?
    @ObservationIgnored private weak var quickPanel: QuickPanelController?
    @ObservationIgnored private var window: DesktopBarPanel?
    @ObservationIgnored private var picker: NSOpenPanel?
    @ObservationIgnored var onUserEdit: (() -> Void)?
    @ObservationIgnored private var presentationObservation: NSKeyValueObservation?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var effectiveModules: Set<DesktopBarModule> = []
    @ObservationIgnored private var sleeping = false
    @ObservationIgnored private var locked = false
    @ObservationIgnored private var resizing = false
    @ObservationIgnored private var resizeOrigin: CGPoint?
    @ObservationIgnored private var resizeDisplay: String?
    @ObservationIgnored private var resizeTop: CGFloat?

    override init() {
        #if DEBUG
        let suffix = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_SETTINGS"].map { "-" + $0 } ?? ""
        #else
        let suffix = ""
        #endif
        key = "core-desktop-bar-v1" + suffix
        settings = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(DesktopBarConfiguration.self, from: $0) } ?? DesktopBarConfiguration()
        super.init()
    }

    func install(model: CoreModel, quickPanel: QuickPanelController) {
        guard self.model == nil else { return }
        self.model = model
        self.quickPanel = quickPanel
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(proChanged),
            name: ProStore.didChange, object: nil)
        observeNotchDisplay()
        refreshApps()
        updateWindow()
    }

    func restoreConfiguration(_ value: DesktopBarConfiguration) {
        var next = value
        var seen = Set<DesktopBarModule>()
        next.modules = value.modules.filter { seen.insert($0).inserted }
        var pinned = Set<String>()
        next.pins = Array(value.pins.filter {
            !$0.id.isEmpty && $0.id.count <= 255 && pinned.insert($0.id).inserted
        }.prefix(32)).map { AppShortcut(id: $0.id, name: String($0.name.prefix(80))) }
        if next.modules.isEmpty { next.modules = [.clock] }
        if next.mode == .dock, !next.modules.contains(.apps) { next.modules.insert(.apps, at: 0) }
        next.scale = min(1.6, max(0.65, next.scale ?? 1))
        // A saved or ready-made desk can include the bar; without Pro it stays hidden.
        if !ProStore.shared.isPro { next.enabled = false }
        settings = next
        save()
    }
    func setScale(_ value: Double) {
        guard value.isFinite else { return }
        settings.scale = min(1.6, max(0.65, value))
        save()
    }
    func setOrientation(_ value: DesktopBarOrientation) {
        guard value != orientation else { return }
        let old = window?.frame
        settings.orientation = value
        if let old, let screen = window?.screen {
            settings.anchor = DeskDisplayAnchor(display: screen.companionID, origin: old.origin,
                                               size: size(on: screen), visible: screen.visibleFrame)
            settings.placement = .free
        }
        save()
    }
    func beginResizing() {
        resizing = true
        resizeOrigin = window?.frame.origin
        resizeTop = window?.frame.maxY
        resizeDisplay = window?.screen?.companionID
    }
    func previewScale(_ value: Double) {
        guard value.isFinite else { return }
        settings.scale = min(1.6, max(0.65, value))
        if let origin = resizeOrigin, let screen = NSScreen.screens.first(where: { $0.companionID == resizeDisplay }) {
            settings.placement = .free
            let fitted = size(on: screen)
            let point = orientation == .vertical ? CGPoint(x: origin.x, y: (resizeTop ?? origin.y + fitted.height) - fitted.height) : origin
            settings.anchor = DeskDisplayAnchor(display: screen.companionID, origin: point,
                                               size: fitted, visible: screen.visibleFrame)
        }
        updateWindow()
    }
    func finishResizing() {
        guard resizing else { return }
        resizing = false
        resizeOrigin = nil
        resizeTop = nil
        resizeDisplay = nil
        save()
    }
    func place(at origin: CGPoint, on screen: NSScreen) {
        let size = size(on: screen)
        settings.anchor = DeskDisplayAnchor(display: screen.companionID, origin: origin, size: size, visible: screen.visibleFrame)
        settings.placement = .free
        save()
    }
    func finishDragging() {
        guard let window, let screen = window.screen else { return }
        place(at: window.frame.origin, on: screen)
    }
    var deskFrame: CGRect? { window?.frame }
    func frameOnDesk(on screen: NSScreen) -> CGRect {
        if let window { return window.frame }
        let size = size(on: screen)
        let visible = screen.visibleFrame
        let x: CGFloat
        switch placement {
        case .left: x = visible.minX + 12
        case .right: x = visible.maxX - size.width - 12
        case .center, .free: x = visible.midX - size.width / 2
        }
        let y = orientation == .vertical ? visible.midY - size.height / 2 : visible.minY + 8
        let origin = placement == .free ? settings.anchor?.origin(size: size, visible: visible) : nil
        return CGRect(origin: origin ?? CGPoint(x: x, y: y), size: size)
    }

    func setEnabled(_ value: Bool) {
        if value, !enabled, !ProGate.allows(.desktopBar) { return }
        settings.enabled = value; save()
    }
    func setMode(_ value: DesktopBarMode) {
        settings.mode = value
        if value == .dock, !modules.contains(.apps) { settings.modules.insert(.apps, at: 0) }
        save()
    }
    func setPlacement(_ value: DesktopBarPlacement) { settings.placement = value; save() }
    func setDisplay(_ value: DesktopBarDisplay) {
        guard settings.display != value else { return }
        settings.display = value
        if settings.placement == .free { settings.anchor = nil; settings.placement = .center }
        save()
    }
    func toggle(_ item: DesktopBarModule) {
        if let index = modules.firstIndex(of: item) {
            guard modules.count > 1, !(mode == .dock && item == .apps) else { return }
            settings.modules.remove(at: index)
        } else {
            settings.modules.append(item)
        }
        save()
    }
    func move(_ item: DesktopBarModule, by step: Int) {
        guard let current = modules.firstIndex(of: item) else { return }
        let next = current + step
        guard next != current, modules.indices.contains(next) else { return }
        settings.modules.remove(at: current)
        settings.modules.insert(item, at: next)
        save()
    }
    private func save() {
        onUserEdit?()
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: key) }
        issue = nil
        if enabled && modules.contains(.apps) { refreshApps() }
        updateWindow()
    }

    func pin(_ app: DesktopBarApp) { addPin(id: app.id, name: app.name) }
    func unpin(_ app: DesktopBarApp) {
        settings.pins.removeAll { $0.id == app.id }
        save()
        if !enabled || !modules.contains(.apps) { refreshApps() }
    }
    private func addPin(id: String, name: String) {
        guard !settings.pins.contains(where: { $0.id == id }) else { return }
        settings.pins.append(AppShortcut(id: id, name: name))
        save()
        if !enabled || !modules.contains(.apps) { refreshApps() }
    }

    func chooseApp() {
        if let picker { picker.makeKeyAndOrderFront(nil); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = "Pin App"
        panel.title = "Pin an application to the desktop bar"
        picker = panel
        NSApp.activate()
        panel.begin { [weak self] result in
            guard let self else { return }
            picker = nil
            guard result == .OK, let url = panel.url else { return }
            guard let id = Bundle(url: url)?.bundleIdentifier,
                  NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil else {
                issue = "Choose an installed Mac application."
                return
            }
            addPin(id: id, name: url.deletingPathExtension().lastPathComponent)
        }
    }

    func activate(_ app: DesktopBarApp) {
        issue = nil
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.id)
            .first(where: { !$0.isTerminated })
        if let running { NSApp.yieldActivation(to: running) }
        guard let url = running?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) else {
            issue = app.name + " is unavailable. Reinstall it or unpin it."
            return
        }
        // Launch Services also reopens a window for an app that is running with no open windows.
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, error in
            if error != nil { Task { @MainActor in self?.issue = app.name + " could not be opened." } }
        }
    }

    func openDockSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension"),
              NSWorkspace.shared.open(url) else { issue = "Open Desktop & Dock in System Settings."; return }
    }

    func refreshApps() {
        let ws = NSWorkspace.shared
        let candidates = ws.runningApplications.compactMap { app -> (String, NSRunningApplication)? in
            guard app.activationPolicy == .regular, !app.isTerminated, let id = app.bundleIdentifier else { return nil }
            return (id, app)
        }
        let running = Dictionary(candidates, uniquingKeysWith: { first, second in second.isActive ? second : first })
        let previous = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0.icon) })
        let pinned = Set(settings.pins.map(\.id))
        let other = running.filter { !pinned.contains($0.key) }.map { key, app in
            AppShortcut(id: key, name: app.localizedName ?? key)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        apps = (settings.pins + other).map { item in
            let app = running[item.id]
            let icon = previous[item.id] ?? app?.icon ?? ws.urlForApplication(withBundleIdentifier: item.id).map { ws.icon(forFile: $0.path) }
                ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
            return DesktopBarApp(id: item.id, name: app?.localizedName ?? item.name, icon: icon,
                                 isRunning: app != nil, isPinned: pinned.contains(item.id), isFrontmost: app?.isActive == true)
        }
    }

    private func observeNotchDisplay() {
        guard let quickPanel else { return }
        _ = withObservationTracking { quickPanel.display } onChange: { [weak self] in
            Task { @MainActor in
                self?.observeNotchDisplay()
                self?.updateWindow()
            }
        }
    }

    @objc private func workspaceChanged(_ event: Notification) {
        switch event.name {
        case NSWorkspace.screensDidSleepNotification: sleeping = true
        case NSWorkspace.screensDidWakeNotification: sleeping = false
        case NSWorkspace.sessionDidResignActiveNotification: locked = true
        case NSWorkspace.sessionDidBecomeActiveNotification: locked = false
        default: break
        }
        guard enabled else { return }
        if modules.contains(.apps) { refreshApps() }
        screenChanged()
    }

    @objc private func proChanged() { updateWindow() }

    @objc private func screenChanged() {
        guard enabled else { return }
        updateWindow()
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
            self?.updateWindow()
        }
    }

    private func updateWindow() {
        guard let model, let quickPanel else { return }
        if enabled, presentationObservation == nil {
            presentationObservation = NSApp.observe(\.currentSystemPresentationOptions, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.screenChanged() }
            }
        } else if !enabled {
            presentationObservation = nil
            settleTask?.cancel()
            settleTask = nil
        }
        let screens = NSScreen.screens
        let chosen: NSScreen?
        switch display {
        case .notch: chosen = quickPanel.display.pinnedScreen(in: screens) ?? NSScreen.main ?? screens.first
        case .builtIn: chosen = PanelDisplay.builtIn.pinnedScreen(in: screens)
        case .primary: chosen = screens.first
        }
        let positioned = placement == .free ? screens.first { $0.companionID == settings.anchor?.display } : nil
        guard enabled, !sleeping, !locked, let screen = positioned ?? chosen,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              !PetFullScreen.current().contains(number.uint32Value) else {
            window?.orderOut(nil)
            if !enabled { window = nil }
            setEffective([])
            return
        }
        let panel: DesktopBarPanel
        if let window {
            panel = window
        } else {
            panel = DesktopBarPanel()
            panel.contentView = NSHostingView(rootView: GeometryReader { geometry in
                DesktopBarFace(bar: self, model: model, panel: quickPanel)
                    .frame(width: geometry.size.width / self.scale, height: geometry.size.height / self.scale)
                    .scaleEffect(self.scale, anchor: .topLeading)
            })
            window = panel
        }
        panel.level = mode == .dock ? .floating : NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        let visible = screen.visibleFrame
        let size = size(on: screen)
        let x: CGFloat
        switch placement {
        case .left: x = visible.minX + 12
        case .center, .free: x = visible.midX - size.width / 2
        case .right: x = visible.maxX - size.width - 12
        }
        let origin = placement == .free ? settings.anchor?.origin(size: size, visible: visible) : nil
        let y = orientation == .vertical ? visible.midY - size.height / 2 : visible.minY + 8
        let frame = CGRect(origin: origin ?? CGPoint(x: x.rounded(), y: y.rounded()), size: size)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
        setEffective(Set(modules))
    }

    private func size(on screen: NSScreen) -> CGSize {
        if orientation == .vertical {
            return CGSize(width: 88 * scale, height: min(unscaledLength * scale, max(1, screen.visibleFrame.height - 24)))
        }
        return CGSize(width: min(unscaledLength * scale, max(1, screen.visibleFrame.width - 24)), height: 64 * scale)
    }

    private func setEffective(_ visible: Set<DesktopBarModule>) {
        guard effectiveModules != visible else { return }
        effectiveModules = visible
        model?.setDesktopBarModules(visible)
    }
}

@MainActor private final class DesktopBarPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "CoreWidgets Desktop Bar"
        identifier = NSUserInterfaceItemIdentifier("core-desktop-bar")
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        isMovable = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone, .fullScreenDisallowsTiling]
        setAccessibilityTitle("CoreWidgets Desktop Bar")
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
