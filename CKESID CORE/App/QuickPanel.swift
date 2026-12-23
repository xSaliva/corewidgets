import AppKit
import CoreGraphics
import CoreImage
import Darwin
import IOKit.ps
import SwiftUI
import UniformTypeIdentifiers
import notify

enum QuickPanelMetrics {
    static let spacing: CGFloat = 9
    static let compactWidth: CGFloat = 166
    static let compactHeight: CGFloat = 148
}

enum PanelDisplay: String, CaseIterable, Identifiable, Codable {
    case active, builtIn, primary

    var id: Self { self }

    var title: String {
        switch self {
        case .active: "Follow Active Display"
        case .builtIn: "Built-in Mac Display"
        case .primary: "Main System Display"
        }
    }

    func pinnedScreen(in screens: [NSScreen]) -> NSScreen? {
        switch self {
        case .active: nil
        case .builtIn:
            screens.first { screen in
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                    return false
                }
                return CGDisplayIsBuiltin(number.uint32Value) != 0
            } ?? screens.first
        case .primary: screens.first
        }
    }
}

@MainActor @Observable
final class QuickPanelController: NSObject, NSWindowDelegate, NSMenuDelegate {
    let setupProgress = DeskSetupProgress()
    let smartLayouts = SmartLayoutSettings()
    let pocket = DeskPocket()
    private(set) var showingPocket = false
    private(set) var smartNotice: SmartLayoutNotice?
    @ObservationIgnored private var smartPolicy = SmartLayoutPolicy()
    @ObservationIgnored private var smartCheckpoint: DeskCheckpoint? = {
        guard let data = UserDefaults.standard.data(forKey: DeskPreferenceKey.make("core-smart-layout-checkpoint-v1")), data.count <= 512 * 1024 else { return nil }
        return try? JSONDecoder().decode(DeskCheckpoint.self, from: data)
    }()
    @ObservationIgnored private var smartReviewTask: Task<Void, Never>?
    @ObservationIgnored private var applyingAutomaticDesk = false
    @ObservationIgnored private var smartPowerToken: Int32?
    var canUndoSmartLayout: Bool { smartCheckpoint != nil }
    var automaticLayoutsPaused: Bool { smartPolicy.held != nil }
    var settingsTab = CoreSettingsTab.general
    var shortcutSettingsScene: String?
    let pet = DeskCompanion()
    let shortcuts = DeskShortcuts()
    let deskScenes = DeskSceneLibrary()
    let desktopBar = DesktopBarController()
    @ObservationIgnored weak var desktopMusic: DesktopMusicController?
    @ObservationIgnored var recordDragging = false

    private enum Mode {
        case hidden, compact, hovering, pinned

        var expanded: Bool { self == .hovering || self == .pinned }
    }

    enum Glance: Equatable {
        case sound(Int?, Bool)
        case track(String, Data?)
        case notice(String, String)
        case brightness(Int)
        case activity(NotchActivity)

        /// Shown as a small bar; nil when there is nothing to measure.
        var level: Int? {
            switch self {
            case let .sound(level, muted): muted ? 0 : level ?? 0
            case let .brightness(level): level
            case .track, .notice, .activity: nil
            }
        }

        var title: String {
            switch self {
            case let .sound(level, muted): muted ? "Muted" : level.map { "\($0)%" } ?? "Sound"
            case let .track(title, _): title
            case let .notice(_, text): text
            case let .brightness(level): "\(level)%"
            case let .activity(activity): activity.detail.isEmpty ? activity.title : "\(activity.title), \(activity.detail)"
            }
        }

        /// Volume, brightness and activities drop below the notch as a small island; the rest stay beside it.
        var drops: Bool {
            switch self {
            case .sound, .brightness, .activity: true
            case .track, .notice: false
            }
        }
    }

    /// How far an island reaches below the notch.
    static let dropHeight: CGFloat = 50

    private(set) var glance: Glance?
    private(set) var backdrop = NotchBackdrop(rawValue: UserDefaults.standard.string(forKey: preferenceKey("backdrop")) ?? "") ?? .black
    private(set) var backdropTint = NotchTint(rawValue: UserDefaults.standard.string(forKey: preferenceKey("backdrop-tint")) ?? "") ?? .violet
    private(set) var backdropPicture: NSImage? = NotchBackdrop.storedPicture()
    private(set) var showsGlances = UserDefaults.standard.object(forKey: preferenceKey("glances")) as? Bool ?? true
    private(set) var outputLayouts: OutputLayouts = {
        guard let data = UserDefaults.standard.data(forKey: preferenceKey("output-layouts")),
              let value = try? JSONDecoder().decode(OutputLayouts.self, from: data) else { return OutputLayouts() }
        return value
    }()
    @ObservationIgnored private var glanceTask: Task<Void, Never>?
    private var mode: Mode = .hidden
    private(set) var showsNotchTab = UserDefaults.standard.object(forKey: preferenceKey("notch")) as? Bool ?? true
    private(set) var display = UserDefaults.standard.string(forKey: preferenceKey("display"))
        .flatMap(PanelDisplay.init(rawValue:)) ?? .active
    private(set) var opensOnHover = UserDefaults.standard.object(forKey: preferenceKey("hover")) as? Bool ?? true
    var expanded: Bool { mode.expanded }
    var isPinned: Bool { mode == .pinned }
    private(set) var notch: NotchGeometry?
    private(set) var presets = loadPresets()
    /// CPU, GPU, Calendar and Cleanup tiles are Pro. Without it (for example after the trial) they step aside;
    /// the saved notch keeps them, so they return with Pro.
    var layout: PanelLayout {
        guard !ProStore.shared.isPro else { return presets.layout }
        let free = presets.layout.modules.filter { !$0.needsPro }
        return free.isEmpty && !presets.layout.modules.isEmpty ? PanelLayout([.music, .audio]) : PanelLayout(free)
    }
    var showsMusicAndSound: Bool {
        let modules = layout.modules
        return !editingLayout && !showingPocket && modules.count == 2 && modules.contains(.music) && modules.contains(.audio)
    }
    var panelAppearance: CoreAppearance { showsMusicAndSound ? .dark : model?.appearance ?? .system }

    func applyPanelAppearance() { window?.applyCoreAppearance(panelAppearance) }

    private(set) var editingLayout = false

    private static var layoutKey: String {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_LAYOUT"] {
            return "core-panel-ui-test-\(test)"
        }
        #endif
        return "core-panel-modules"
    }

    private static var presetsKey: String { "\(layoutKey)-presets" }

    private static func loadPresets() -> NotchPresets {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: presetsKey),
           let saved = try? JSONDecoder().decode(NotchPresets.self, from: data) { return saved }
        let legacy = defaults.stringArray(forKey: layoutKey)?.compactMap(Module.init(rawValue:)) ?? Module.instruments
        return NotchPresets(manual: PanelLayout(legacy))
    }

    private static func preferenceKey(_ setting: String) -> String {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_SETTINGS"] {
            return "core-panel-\(setting)-ui-test-\(test)"
        }
        #endif
        return setting == "notch" ? "shows-notch-tab" : "core-panel-\(setting)"
    }

    @ObservationIgnored private weak var model: CoreModel?
    @ObservationIgnored private var window: QuickPanelWindow?
    @ObservationIgnored private var bridgeWindow: QuickPanelWindow?
    @ObservationIgnored private var statusItem: NSStatusItem?
    @ObservationIgnored private var anchorScreen: NSScreen?
    @ObservationIgnored private var anchorX: CGFloat?
    @ObservationIgnored private var openDashboard: ((Module) -> Void)?
    @ObservationIgnored private var pointerTask: Task<Void, Never>?
    @ObservationIgnored private var reentryTask: Task<Void, Never>?
    @ObservationIgnored private var needsNotchReentry = false

    func install(model: CoreModel, openDashboard: @escaping (Module) -> Void) {
        self.openDashboard = openDashboard
        guard window == nil else { return }
        self.model = model
        let manualEdit: () -> Void = { [weak self] in
            guard let self, !applyingAutomaticDesk else { return }
            takeManualControl()
        }
        pet.onUserEdit = manualEdit; desktopBar.onUserEdit = manualEdit
        pocket.draggingChanged = { [weak self] in self?.recordDragging = $0 }
        pocket.pickerFinished = { [weak self] in self?.showPocket() }
        model.onAudioChange = { [weak self] previous, current in
            guard let self else { return }
            if previous.device?.uid != current.device?.uid {
                if previous.device != nil, let name = current.device?.name {
                    presentGlance(.activity(NotchActivity(symbol: "hifispeaker.fill", title: name, detail: "Sound output")))
                }
                scheduleSmartLayoutReview()
            } else if current.current != nil && (previous.volume != current.volume || previous.muted != current.muted) {
                presentGlance(.sound(current.volume.map(Measures.percent), current.muted == true))
            }
        }
        smartLayouts.migrateAudioRules(hasAssignments: !outputLayouts.isEmpty)
        smartLayouts.onChange = { [weak self] in self?.scheduleSmartLayoutReview() }
        pet.refreshPlayback = { [weak model] in model?.services.refreshConnectedMusic() }
        pet.updateFocus(model.focusSession)
        pet.updateFocusPhase(model.focusCycle.progress)
        model.onFocusChange = { [weak self] session in
            self?.pet.updateFocus(session)
            self?.pet.updateFocusPhase(self?.model?.focusCycle.progress)
            self?.scheduleSmartLayoutReview()
            self?.updateBridgeFrame()
        }
        model.focusCycle.onSegmentEnd = { [weak self] ended in
            TimerAlert.ring()
            let note = TimerAlert.notice(for: ended)
            self?.presentGlance(.activity(NotchActivity(symbol: note.0, title: note.1, detail: "Timer", tone: .signal)), lasting: 5)
        }
        MeetingWatch.shared.onChange = { [weak self] in self?.updateBridgeFrame() }
        MeetingWatch.shared.onNotice = { [weak self] activity in self?.showActivity(activity, lasting: 6) }
        MeetingWatch.shared.install(services: model.services)
        if pet.enabled { pet.refreshPlayback?() }
        let services = model.services
        pet.setPlayingSource(services.musicPlaying == true ? services.musicSource.bundleIdentifier : nil)
        services.onPlaybackChange = { [weak self, weak services] playing in
            self?.pet.setPlayingSource(playing ? services?.musicSource.bundleIdentifier : nil)
        }
        model.services.onTrackChange = { [weak self] playback in
            if playback.isPlaying, let title = playback.title { self?.presentGlance(.track(title, playback.artwork)) }
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(playerDidChange),
            name: .init("com.apple.Music.playerInfo"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(playerDidChange),
            name: .init("com.spotify.client.PlaybackStateChanged"), object: nil)

        let panel = makeWindow(title: "CoreWidgets Notch")
        panel.level = .floating
        panel.hasShadow = true
        panel.delegate = self
        panel.dismiss = { [weak self] in self?.close() }
        let hosted = QuickPanelHostingView(rootView: QuickPanelSurface(controller: self, model: model).coreCursor())
        hosted.dragEntered = { [weak self] in self?.showPocketForDrop() }
        hosted.dropURLs = { [weak self] urls in urls.forEach { _ = self?.pocket.add($0) } }
        panel.contentView = hosted
        window = panel

        let bridge = makeWindow(title: "CoreWidgets Notch")
        bridge.level = .statusBar
        bridge.hasShadow = false
        bridge.allowsKey = false
        bridge.acceptsMouseMovedEvents = true
        bridge.usesExplicitFrame = true
        let bridgeView = QuickPanelHostingView(rootView: NotchBridge(controller: self).coreCursor())
        bridgeView.pointerChanged = { [weak self] inside in self?.notchPointerChanged(inside) }
        bridgeView.dragEntered = { [weak self] in self?.showPocketForDrop() }
        bridgeView.dropURLs = { [weak self] urls in urls.forEach { _ = self?.pocket.add($0) } }
        bridge.contentView = bridgeView
        bridgeWindow = bridge
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = CKesidMark.statusImage()
            button.toolTip = "CoreWidgets Layouts"
            button.setAccessibilityLabel("CoreWidgets Layouts")
            button.setAccessibilityIdentifier("corewidgets-menu-bar")
        }
        self.statusItem = statusItem
        let menu = NSMenu(title: "CoreWidgets")
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        NotificationCenter.default.addObserver(self, selector: #selector(displayConfigurationChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(syncCompanion),
                                               name: .init("CoreWidgetsFinishChanged"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reconcileFocus), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(proChanged), name: ProStore.didChange, object: nil)
        showCompactIfAvailable()
        scheduleSmartLayoutReview()
    }

    @objc private func reconcileFocus() { model?.focusCycle.reconcile(); scheduleSmartLayoutReview() }

    deinit {
        if let token = smartPowerToken { notify_cancel(token) }
        smartReviewTask?.cancel()
    }

    @objc private func syncCompanion() {
        let screen = anchorScreen ?? display.pinnedScreen(in: NSScreen.screens) ?? NSScreen.main
        pet.updateAnchor(screen: screen, frame: expanded ? window?.frame : notch?.bridge,
                         enabled: showsNotchTab, finish: finish)
    }

    private func makeWindow(title: String) -> QuickPanelWindow {
        let panel = QuickPanelWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: true)
        panel.title = title
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone, .ignoresCycle]
        return panel
    }

    @objc private func playerDidChange() {
        // Treat the broadcast only as a hint. PanelServices reads the actual, authorized Music process.
        if pet.enabled || (mode == .compact && showsGlances) { model?.services.musicChangedExternally() }
    }

    func setBackdrop(_ value: NotchBackdrop) {
        if value == .picture && backdropPicture == nil { choosePicture(); return }
        backdrop = value
        UserDefaults.standard.set(value.rawValue, forKey: Self.preferenceKey("backdrop"))
    }

    func setBackdropTint(_ value: NotchTint) {
        backdropTint = value
        UserDefaults.standard.set(value.rawValue, forKey: Self.preferenceKey("backdrop-tint"))
        if backdrop != .tint { setBackdrop(.tint) }
    }

    /// Asks for a picture, keeps a smaller copy of it, and uses it behind the notch.
    func choosePicture() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.image]
        open.allowsMultipleSelection = false
        open.message = "Choose a picture for the notch background"
        NSApp.activate(ignoringOtherApps: true)
        guard open.runModal() == .OK, let url = open.url, let image = NotchBackdrop.storePicture(from: url) else { return }
        backdropPicture = image
        setBackdrop(.picture)
    }

    func setShowsGlances(_ value: Bool) {
        showsGlances = value
        UserDefaults.standard.set(value, forKey: Self.preferenceKey("glances"))
        if !value { clearGlance(); updateBridgeFrame() }
    }

    func setOutputLayout(_ id: String?, for uid: String) {
        guard id == nil || presets.all.contains(where: { $0.id == id }) else { return }
        outputLayouts.assign(id, to: uid)
        persistOutputLayouts()
        if id != nil { smartLayouts.setEnabled(true) }
        scheduleSmartLayoutReview()
    }

    private func persistOutputLayouts() {
        if let data = try? JSONEncoder().encode(outputLayouts) {
            UserDefaults.standard.set(data, forKey: Self.preferenceKey("output-layouts"))
        }
    }

    @objc private func proChanged() {
        setMode(mode)
        scheduleSmartLayoutReview()
    }

    func scheduleSmartLayoutReview() {
        smartReviewTask?.cancel()
        smartReviewTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            self?.reviewSmartLayouts()
        }
    }

    private func smartChoice() -> SmartLayoutChoice? {
        guard smartLayouts.preferences.enabled, ProStore.shared.isPro, let model else { return nil }
        var onBattery: Bool?
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? {
            if source == kIOPSBatteryPowerValue { onBattery = true }
            else if source == kIOPSACPowerValue { onBattery = false }
        }
        return .choose(preferences: smartLayouts.preferences,
                       context: .init(focusing: model.focusCycle.progress != nil,
                                      externalDisplay: NSScreen.screens.count > 1, onBattery: onBattery,
                                      audioOutput: model.audio.device?.uid),
                       audioLayout: outputLayouts.preset(for: model.audio.device?.uid, in: presets),
                       available: Set(presets.all.map(\.id)))
    }

    private func reviewSmartLayouts() {
        applyingAutomaticDesk = true
        defer { applyingAutomaticDesk = false }
        smartReviewTask = nil
        let enabled = smartLayouts.preferences.enabled && ProStore.shared.isPro
        if enabled, smartPowerToken == nil {
            var token: Int32 = 0
            if notify_register_dispatch(kIOPSTimeRemainingNotificationKey, &token, .main, { [weak self] _ in
                Task { @MainActor in self?.scheduleSmartLayoutReview() }
            }) == NOTIFY_STATUS_OK { smartPowerToken = token }
        } else if !enabled, let token = smartPowerToken {
            notify_cancel(token); smartPowerToken = nil
        }
        let choice = smartChoice()
        // Recover the original desk even if the app quit while an automatic layout was active.
        if choice == nil, smartPolicy.active == nil, let checkpoint = smartCheckpoint {
            checkpoint.restore(self, keepWindow: true)
            smartCheckpoint = nil; persistSmartCheckpoint()
            smartNotice = .init(title: "Your previous desk is back", detail: "The automatic condition has ended.")
        }
        switch smartPolicy.review(choice) {
        case .none: break
        case let .apply(choice):
            guard let target = deskScenes.arrangement(for: choice.layout) else { return }
            if smartCheckpoint == nil { smartCheckpoint = DeskCheckpoint(self); persistSmartCheckpoint() }
            guard smartCheckpoint != nil else { smartPolicy = .init(); return }
            let memory = deskScenes.memory
            selectPreset(choice.layout, automatic: true)
            deskScenes.restoreMemory(memory)
            var value = target; value.dashboard = nil
            deskScenes.apply(value)
            smartNotice = .init(title: (presets.selected?.name ?? "Your layout") + " applied automatically", detail: choice.reason.title)
        case .restore:
            smartCheckpoint?.restore(self, keepWindow: true)
            smartCheckpoint = nil
            persistSmartCheckpoint()
            smartNotice = .init(title: "Your previous desk is back", detail: "The automatic condition ended. Your saved layouts are unchanged.")
        }
    }

    func undoSmartLayout() {
        guard let checkpoint = smartCheckpoint else { return }
        applyingAutomaticDesk = true
        defer { applyingAutomaticDesk = false }
        smartPolicy.yield(to: smartChoice())
        checkpoint.restore(self, keepWindow: true)
        smartCheckpoint = nil
        persistSmartCheckpoint()
        smartNotice = .init(title: "Previous desk restored", detail: "Automatic changes wait until this condition changes, or you choose Resume.")
    }

    func takeManualControl() {
        guard smartCheckpoint != nil || smartPolicy.active != nil else { return }
        smartPolicy.yield(to: smartChoice())
        smartCheckpoint = nil
        persistSmartCheckpoint()
        smartNotice = .init(title: "Your choice takes priority", detail: "Automatic changes wait until this condition changes, or you choose Resume.")
    }

    func resumeSmartLayouts() { smartPolicy.resume(); scheduleSmartLayoutReview() }
    func dismissSmartNotice() { smartNotice = nil }

    private func persistSmartCheckpoint() {
        let key = DeskPreferenceKey.make("core-smart-layout-checkpoint-v1")
        if let smartCheckpoint, let data = try? JSONEncoder().encode(smartCheckpoint), data.count <= 512 * 1024 {
            UserDefaults.standard.set(data, forKey: key)
        } else { UserDefaults.standard.removeObject(forKey: key) }
    }

    var canShowGlance: Bool { mode == .compact && showsGlances && notch != nil }
    func showVolume(_ value: Double?, muted: Bool) { presentGlance(.sound(value.map(Measures.percent), muted)) }
    func showBrightness(_ value: Double) { presentGlance(.brightness(Measures.percent(value))) }
    func showNotice(_ icon: String, _ text: String) { presentGlance(.notice(icon, text)) }
    func showActivity(_ activity: NotchActivity, lasting seconds: Double = 3.4) { presentGlance(.activity(activity), lasting: seconds) }

    private func presentGlance(_ next: Glance, lasting seconds: Double = 2.6) {
        guard canShowGlance else { return }
        glanceTask?.cancel()
        glance = next
        updateBridgeFrame()
        glanceTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            let dropped = self?.glance?.drops == true
            self?.clearGlance()
            // Let the island fold back up before the window shrinks around it.
            if dropped { try? await Task.sleep(for: .seconds(0.4)) }
            guard self?.glance == nil else { return }
            self?.updateBridgeFrame()
        }
    }

    private func clearGlance() {
        glanceTask?.cancel()
        glanceTask = nil
        glance = nil
    }

    var finish: CoreFinish { model?.finish ?? .graphite }

    /// A running timer stays on the closed notch: time on the left, progress on the right.
    var liveTimer: FocusProgress? {
        guard mode == .compact, showsGlances, let progress = model?.focusCycle.progress, progress.deadline != nil else { return nil }
        return progress
    }

    /// An online meeting about to start: a countdown on the left, Join on the right. It stays while the panel is open,
    /// so that Join does not move away from the pointer when hovering opens the notch.
    var liveMeeting: AgendaEvent? {
        guard mode != .hidden, showsGlances else { return nil }
        return MeetingWatch.shared.current
    }

    func joinMeeting() {
        MeetingWatch.shared.join()
        if expanded { close() }
    }

    var glanceExtension: CGFloat {
        guard glance != nil || liveTimer != nil || liveMeeting != nil, let notch, let screen = anchorScreen else { return 0 }
        return max(0, min(92, notch.bridge.minX - screen.frame.minX, screen.frame.maxX - notch.bridge.maxX))
    }

    func updateBridgeFrame() {
        guard let notch else { return }
        var frame = notch.bridge.insetBy(dx: -glanceExtension, dy: 0)
        if glance?.drops == true {
            frame.origin.y -= Self.dropHeight
            frame.size.height += Self.dropHeight
        }
        bridgeWindow?.setFrame(frame, display: true)
    }

    func setNotchEnabled(_ enabled: Bool) {
        guard showsNotchTab != enabled else { return }
        showsNotchTab = enabled
        UserDefaults.standard.set(enabled, forKey: Self.preferenceKey("notch"))
        if mode == .pinned, let screen = anchorScreen {
            place(on: screen, mode: .pinned)
        } else {
            close()
        }
    }

    func setDisplay(_ value: PanelDisplay) {
        guard display != value else { return }
        display = value
        UserDefaults.standard.set(value.rawValue, forKey: Self.preferenceKey("display"))
        // A manually opened panel follows a newly selected fixed display immediately.
        if mode == .pinned, let screen = display.pinnedScreen(in: NSScreen.screens) {
            place(on: screen, mode: .pinned)
        } else if mode != .pinned {
            close()
        }
    }

    func setOpensOnHover(_ value: Bool) {
        opensOnHover = value
        UserDefaults.standard.set(value, forKey: Self.preferenceKey("hover"))
        if !value {
            cancelPointerTask()
            if mode == .hovering { close() }
        }
    }

    func showForDashboardScreen() {
        show(near: NSApp.keyWindow?.screen ?? NSScreen.main)
    }

    @objc private func toggleFromMenuBar() {
        if expanded {
            close()
        } else {
            showFromMenuBar()
        }
    }

    private func showFromMenuBar() {
        guard let button = statusItem?.button, let buttonWindow = button.window else {
            showForDashboardScreen()
            return
        }
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil)).midX
        show(near: buttonWindow.screen ?? NSScreen.main, centeredAt: anchor)
    }

    @objc private func showAssistant() { openAssistant() }
    @objc private func toggleMirror() { toggleCameraMirror() }

    /// The Ask Claude window, dropping out of the notch.
    func openAssistant() {
        guard let model else { return }
        if expanded { close() }
        let screen = anchorScreen ?? display.pinnedScreen(in: NSScreen.screens) ?? NSScreen.main
        AssistantPanel.shared.show(assistant: model.assistant, finish: finish, notch: showsNotchTab ? notch?.bridge : nil, screen: screen)
    }

    func toggleCameraMirror() {
        let screen = anchorScreen ?? display.pinnedScreen(in: NSScreen.screens) ?? NSScreen.main
        let anchor = expanded ? window?.frame : notch?.bridge
        CameraMirror.shared.toggle(below: anchor, on: screen)
    }

    @objc private func editFromMenuBar() {
        editingLayout = true
        showFromMenuBar()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let header = NSMenuItem(title: "Layouts", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for preset in NotchPreset.builtIn { addPresetItem(preset, to: menu) }
        if !presets.custom.isEmpty {
            menu.addItem(.separator())
            for preset in presets.custom { addPresetItem(preset, to: menu) }
        }
        menu.addItem(.separator())
        addPresetItem(nil, to: menu)
        if canUndoSmartLayout { addMenuItem("Undo automatic layout", action: #selector(undoSmartFromMenu), to: menu) }
        if automaticLayoutsPaused { addMenuItem("Resume automatic layouts", action: #selector(resumeSmartFromMenu), to: menu) }
        menu.addItem(.separator())
        addMenuItem(expanded ? "Close Notch" : "Open Notch", action: #selector(toggleFromMenuBar), to: menu)
        addMenuItem("Ask Claude", action: #selector(showAssistant), to: menu)
        addMenuItem("Camera Mirror", action: #selector(toggleMirror), to: menu).state = CameraMirror.shared.isOpen ? .on : .off
        addMenuItem("Launcher (⌥Space)", action: #selector(showLauncher), to: menu)
        addMenuItem("Clipboard History", action: #selector(showClipboard), to: menu)
        addMenuItem("Busy Apps", action: #selector(showBusyApps), to: menu)
        addMenuItem("Customize Notch…", action: #selector(editFromMenuBar), to: menu)
        menu.addItem(.separator())
        let petItem = addMenuItem("Show Desk Pet", action: #selector(togglePet), to: menu)
        petItem.state = pet.enabled ? .on : .off
        let apps = shortcuts.items(presets.selectedID)
        if !apps.isEmpty {
            let group = NSMenuItem(title: "App Shortcuts", action: nil, keyEquivalent: "")
            let list = NSMenu()
            for app in apps {
                let item = addMenuItem(app.name, action: #selector(openShortcut(_:)), to: list)
                item.representedObject = app.id
            }
            group.submenu = list
            menu.addItem(group)
        }
        let sessions = NSMenuItem(title: "Desk Sessions", action: nil, keyEquivalent: "")
        let actions = NSMenu()
        if let progress = model?.focusCycle.progress {
            addMenuItem(progress.deadline == nil ? "Resume session" : "Pause session", action: #selector(pauseSessionFromMenu), to: actions)
            addMenuItem("End " + (progress.name ?? "Focus") + " session", action: #selector(endSessionFromMenu), to: actions)
        } else {
            for preset in presets.all {
                let duration = model?.deskSessions.recipe(for: preset.id).minutes ?? 25
                let item = addMenuItem(preset.name + " · " + String(duration) + " min", action: #selector(runSessionFromMenu(_:)), to: actions)
                item.representedObject = preset.id
            }
        }
        actions.addItem(.separator())
        addMenuItem("Configure sessions…", action: #selector(configureSessions), to: actions)
        sessions.submenu = actions
        menu.addItem(sessions)
        addMenuItem("Desktop Bar…", action: #selector(showBarSettings), to: menu)
        addMenuItem("Pocket · \(pocket.entries.count) items", action: #selector(showPocketFromMenu), to: menu)
        addMenuItem("Discover CoreWidgets", action: #selector(showGuide), to: menu)
        addMenuItem("Choose a desk setup…", action: #selector(showDeskSetup), to: menu)
        addMenuItem("Open Dashboard", action: #selector(openDashboardFromMenuBar), to: menu)
        #if !COREWIDGETS_LIVE_MUSIC
        if let message = OwnerNews.shared.message { addMenuItem("From Christos: " + message.title, action: #selector(openDashboardFromMenuBar), to: menu) }
        addMenuItem(AppUpdater.shared.menuTitle, action: #selector(checkForUpdates), to: menu)
        #endif
        addMenuItem("Quit CoreWidgets", action: #selector(quitFromMenuBar), to: menu)
    }

    func showDashboardSheet(_ sheet: DashboardSheet) {
        open(.overview)
        model?.dashboardSheet = sheet
    }

    func startDeskSession(_ id: String) {
        guard let model, let preset = presets.all.first(where: { $0.id == id }) else { return }
        let recipe = model.deskSessions.recipe(for: id)
        guard model.startDeskFocus(name: preset.name, recipe: recipe) else { return }
        selectPreset(id)
        if recipe.launchApps {
            let targets = shortcuts.items(id)
            Task { [weak model] in
                var missing: [String] = []
                for app in targets {
                    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) else {
                        missing.append(app.name)
                        continue
                    }
                    let options = NSWorkspace.OpenConfiguration()
                    options.activates = false
                    do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: options) }
                    catch { missing.append(app.name) }
                }
                if let model, !missing.isEmpty {
                    let failures = "Couldn’t open " + missing.joined(separator: ", ") + "."
                    model.deskSessions.notice = [model.deskSessions.notice, failures].compactMap { $0 }.joined(separator: " ")
                }
            }
        }
    }

    @objc private func runSessionFromMenu(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { startDeskSession(id) }
    }
    @objc private func endSessionFromMenu() { model?.endFocus() }
    @objc private func pauseSessionFromMenu() {
        if model?.focusCycle.progress?.deadline == nil { model?.focusCycle.resume() }
        else { model?.focusCycle.pause() }
    }
    @objc private func configureSessions() { showDashboardSheet(.sessions) }
    @objc private func showBarSettings() { showDashboardSheet(.bar) }
    @objc private func showPocketFromMenu() { showPocket() }
    @objc private func showLauncher() { LauncherController.shared.show() }
    @objc private func showClipboard() { LauncherController.shared.show(.clipboard) }
    @objc private func showBusyApps() { LauncherController.shared.show(.apps) }
    @objc private func showGuide() { showDashboardSheet(.discover) }
    @objc private func showDeskSetup() { showDashboardSheet(.setup) }
    @objc private func undoSmartFromMenu() { undoSmartLayout() }
    @objc private func resumeSmartFromMenu() { resumeSmartLayouts() }
    @objc private func togglePet() { pet.setEnabled(!pet.enabled) }

    @objc private func openShortcut(_ sender: NSMenuItem) {
        if let item = shortcuts.items(presets.selectedID).first(where: { $0.id == sender.representedObject as? String }) { shortcuts.launch(item) }
    }

    @objc private func openDashboardFromMenuBar() { open(.overview) }

    #if !COREWIDGETS_LIVE_MUSIC
    @objc private func checkForUpdates() { AppUpdater.shared.check() }
    #endif

    @objc private func quitFromMenuBar() { NSApp.terminate(nil) }

    private func addPresetItem(_ preset: NotchPreset?, to menu: NSMenu) {
        let item = addMenuItem(preset?.name ?? "Manual Layout", action: #selector(applyMenuPreset(_:)), to: menu)
        item.representedObject = preset?.id
        item.state = presets.selectedID == preset?.id ? .on : .off
    }

    @discardableResult
    private func addMenuItem(_ title: String, action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func applyMenuPreset(_ item: NSMenuItem) {
        selectPreset(item.representedObject as? String)
    }

    func toggleFromNotch() {
        if mode == .pinned {
            close()
            return
        }
        show(near: anchorScreen)
    }

    func pinWhileInteracting() {
        if mode == .hovering {
            setMode(.pinned)
            window?.makeKeyAndOrderFront(nil)
        }
    }

    func togglePin() {
        if isPinned {
            setMode(.hovering)
        } else {
            pinWhileInteracting()
        }
    }

    func toggleEditor() {
        showingPocket = false
        pinWhileInteracting()
        editingLayout.toggle()
        setMode(mode)
    }

    func showPocket() {
        showingPocket = true; editingLayout = false
        if !expanded { showFromMenuBar() }
        pinWhileInteracting()
        setMode(.pinned)
        window?.makeKeyAndOrderFront(nil)
    }

    private func showPocketForDrop() {
        guard !showingPocket || !expanded else { return }
        showingPocket = true; editingLayout = false; cancelPointerTask()
        guard let screen = display.pinnedScreen(in: NSScreen.screens) ?? anchorScreen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        place(on: screen, mode: .pinned)
        window?.orderFrontRegardless()
    }

    func togglePocket() {
        if showingPocket { showingPocket = false; setMode(mode) }
        else { showPocket() }
    }

    func restoreDeskPresets(_ value: NotchPresets) { updatePresets { $0 = value } }

    func replaceDeskModules(_ modules: [Module]) { updatePresets { $0.edit(PanelLayout(modules)) } }

    func toggleModule(_ module: Module) {
        if module.needsPro, !layout.modules.contains(module), !ProGate.allows(module == .cleanup ? .cleanup : .instruments) { return }
        takeManualControl()
        var next = layout
        next.toggle(module)
        updatePresets { $0.edit(next) }
    }

    func moveModule(_ module: Module, by offset: Int) {
        takeManualControl()
        var next = layout
        next.move(module, by: offset)
        updatePresets { $0.edit(next) }
    }

    func selectPreset(_ id: String?, automatic: Bool = false) {
        if !automatic { takeManualControl() }
        updatePresets { $0.select(id) }
    }

    func savePreset(_ name: String) {
        takeManualControl()
        updatePresets { $0.saveCurrent(named: name) }
    }

    func renamePreset(_ id: String, to name: String) {
        takeManualControl()
        updatePresets { $0.rename(id, to: name) }
    }

    func updatePreset(_ id: String) {
        takeManualControl()
        updatePresets { $0.replaceModules(in: id) }
    }

    func removePreset(_ id: String) {
        takeManualControl()
        updatePresets { $0.remove(id) }
        deskScenes.remove(id)
        shortcuts.discard(layout: id)
        model?.deskSessions.forget(id)
        outputLayouts.removePreset(id)
        persistOutputLayouts()
        smartLayouts.removeLayout(id)
        scheduleSmartLayoutReview()
    }

    private func updatePresets(_ apply: (inout NotchPresets) -> Void) {
        var next = presets
        apply(&next)
        guard next != presets, let data = try? JSONEncoder().encode(next) else { return }
        let layoutChanged = next.layout != layout
        UserDefaults.standard.set(data, forKey: Self.presetsKey)
        deskScenes.switchScene(from: presets, to: next)
        presets = next
        if layoutChanged { setMode(mode) }
    }

    func open(_ module: Module) {
        close()
        openDashboard?(module)
    }

    func close() {
        reentryTask?.cancel()
        needsNotchReentry = bridgeWindow?.isVisible == true && bridgeWindow?.frame.contains(NSEvent.mouseLocation) == true
        cancelPointerTask()
        editingLayout = false
        showingPocket = false
        showCompactIfAvailable()
        if needsNotchReentry {
            // The panel can disappear under the cursor before its tracking area receives mouseExited.
            reentryTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    guard let self, needsNotchReentry else { return }
                    if bridgeWindow?.frame.contains(NSEvent.mouseLocation) != true {
                        needsNotchReentry = false
                        return
                    }
                }
            }
        }
    }

    func releaseRecord(at point: CGPoint) -> Bool {
        guard ![window, bridgeWindow].compactMap({ $0 }).contains(where: { $0.isVisible && $0.frame.contains(point) }) else { return false }
        return desktopMusic?.detach(at: point) == true
    }

    func placeRecordOnDisplay() {
        guard let bounds = (anchorScreen ?? NSScreen.main)?.visibleFrame else { return }
        _ = desktopMusic?.detach(at: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    private func show(near suggestedScreen: NSScreen?, centeredAt suggestedX: CGFloat? = nil) {
        let screens = NSScreen.screens
        let pinned = display.pinnedScreen(in: screens)
        guard let screen = pinned ?? suggestedScreen ?? screens.first else { return }
        cancelPointerTask()
        place(on: screen, centeredAt: pinned == nil ? suggestedX : nil, mode: .pinned)
        window?.makeKeyAndOrderFront(nil)
    }

    private func place(on screen: NSScreen, centeredAt x: CGFloat? = nil, mode: Mode) {
        anchorScreen = screen
        notch = geometry(on: screen)
        anchorX = notch?.bridge.midX ?? x ?? screen.visibleFrame.midX
        setMode(mode)
    }

    private func showCompactIfAvailable() {
        let screens = NSScreen.screens
        let screen = display == .active ? screens.first { geometry(on: $0) != nil } : display.pinnedScreen(in: screens)
        if showsNotchTab, let screen, geometry(on: screen) != nil {
            place(on: screen, mode: .compact)
        } else {
            anchorScreen = nil
            anchorX = nil
            notch = nil
            setMode(.hidden)
        }
    }

    @objc private func displayConfigurationChanged() {
        scheduleSmartLayoutReview()
        if mode == .pinned, let screen = display.pinnedScreen(in: NSScreen.screens) {
            place(on: screen, mode: .pinned)
        } else {
            close()
        }
    }

    private func geometry(on screen: NSScreen) -> NotchGeometry? {
        guard showsNotchTab else { return nil }
        return NotchGeometry(screen: screen.frame, topInset: screen.safeAreaInsets.top,
                             left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea)
    }

    private func setMode(_ newMode: Mode) {
        defer { syncCompanion() }
        if mode != newMode { cancelPointerTask() }
        if newMode != .compact { clearGlance() }
        mode = newMode
        applyPanelAppearance()
        model?.setQuickPanelVisible(newMode.expanded, modules: layout.modules)
        if notch != nil, newMode != .hidden {
            updateBridgeFrame()
            bridgeWindow?.orderFrontRegardless()
        } else {
            bridgeWindow?.orderOut(nil)
        }
        guard let window, newMode.expanded, let screen = anchorScreen, let anchorX else {
            window?.orderOut(nil)
            return
        }
        let size: CGSize
        if editingLayout {
            size = CGSize(width: 440, height: 366)
        } else if showingPocket {
            size = CGSize(width: 520, height: 322)
        } else if showsMusicAndSound {
            size = MusicAndSound.size
        } else if layout.usesCompactStrip {
            let columns = CGFloat(layout.columns)
            let width = 32 + columns * QuickPanelMetrics.compactWidth + (columns - 1) * QuickPanelMetrics.spacing
            size = CGSize(width: width, height: 68 + QuickPanelMetrics.compactHeight)
        } else {
            let widths: [CGFloat] = [364, 558, 780]
            size = CGSize(width: widths[layout.columns - 1], height: 267)
        }
        let visible = screen.visibleFrame
        let top = notch?.bridge.minY ?? min(visible.maxY, screen.frame.maxY - NSStatusBar.system.thickness)
        let safe = CGRect(x: visible.minX, y: visible.minY, width: visible.width,
                          height: max(0, top - visible.minY))
        let frame = Measures.panelFrame(size: size, under: anchorX, inside: safe, topGap: notch == nil ? 5 : 0)
        window.usesExplicitFrame = notch != nil
        window.setFrame(frame, display: true)
        window.invalidateShadow()
        if newMode == .hovering {
            window.orderFrontRegardless()
            monitorHoverExit()
        }
    }

    private func cancelPointerTask() {
        pointerTask?.cancel()
        pointerTask = nil
    }

    private func notchPointerChanged(_ inside: Bool) {
        if !inside {
            guard bridgeWindow?.frame.contains(NSEvent.mouseLocation) != true else { return }
            needsNotchReentry = false
            if mode == .compact { cancelPointerTask() }
            return
        }
        guard mode == .compact, opensOnHover, !needsNotchReentry,
              pointerTask == nil, NSEvent.pressedMouseButtons == 0 else { return }
        pointerTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(35)) } catch { return }
            guard let self else { return }
            pointerTask = nil
            guard mode == .compact, bridgeWindow?.frame.contains(NSEvent.mouseLocation) == true,
                  NSEvent.pressedMouseButtons == 0 else { return }
            setMode(.hovering)
        }
    }

    private func monitorHoverExit() {
        guard pointerTask == nil else { return }
        pointerTask = Task { [weak self] in
            var outsideSince: ContinuousClock.Instant?
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(50), tolerance: .milliseconds(10)) } catch { return }
                guard let self, mode == .hovering else { return }
                // Check both windows together so crossing their seam never counts as leaving.
                if pointerIsInPanel || recordDragging || NSEvent.pressedMouseButtons != 0 {
                    outsideSince = nil
                } else {
                    let now = ContinuousClock.now
                    if let outsideSince, outsideSince.duration(to: now) >= .milliseconds(140) {
                        close()
                        return
                    }
                    outsideSince = outsideSince ?? now
                }
            }
        }
    }

    private var pointerIsInPanel: Bool {
        let point = NSEvent.mouseLocation
        return [bridgeWindow, window].compactMap { $0 }.contains {
            $0.isVisible && $0.frame.insetBy(dx: -4, dy: -4).contains(point)
        }
    }
}

/// What sits behind the open notch.
enum NotchBackdrop: String, CaseIterable, Identifiable {
    case black, tint, glass, picture
    var id: Self { self }

    var title: String {
        switch self {
        case .black: "Black"
        case .tint: "Color"
        case .glass: "Glass"
        case .picture: "Picture"
        }
    }

    private static var pictureURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "CoreWidgets", directoryHint: .isDirectory).appending(path: "notch-picture.jpg")
    }

    /// Blurs the picture once, as it is saved, so text in the notch stays readable on any photo.
    private static func soften(_ bitmap: NSBitmapImageRep) -> NSBitmapImageRep? {
        guard let input = CIImage(bitmapImageRep: bitmap) else { return nil }
        let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: max(8, Double(bitmap.pixelsWide) / 90)).cropped(to: input.extent)
        guard let image = CIContext().createCGImage(blurred, from: input.extent) else { return nil }
        return NSBitmapImageRep(cgImage: image)
    }

    static func storedPicture() -> NSImage? { pictureURL.flatMap { NSImage(contentsOf: $0) } }

    /// Scales the picture down to at most 1800 points wide and saves it as JPEG, so the original can move or go.
    static func storePicture(from source: URL) -> NSImage? {
        guard let url = pictureURL, let image = NSImage(contentsOf: source),
              let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
        let scale = min(1, 1800 / CGFloat(rep.pixelsWide))
        let size = NSSize(width: CGFloat(rep.pixelsWide) * scale, height: CGFloat(rep.pixelsHigh) * scale)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = soften(bitmap)?.representation(using: .jpeg, properties: [.compressionFactor: 0.86]) else { return nil }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return NSImage(data: data)
    }
}

/// The colors offered for a tinted notch, each a soft two-tone gradient.
enum NotchTint: String, CaseIterable, Identifiable {
    case violet, ocean, forest, ember, rose, gold
    var id: Self { self }
    var title: String { rawValue.capitalized }

    var colors: [Color] {
        switch self {
        case .violet: [Color(.sRGB, red: 0.33, green: 0.2, blue: 0.78), Color(.sRGB, red: 0.75, green: 0.3, blue: 0.75)]
        case .ocean: [Color(.sRGB, red: 0.05, green: 0.3, blue: 0.62), Color(.sRGB, red: 0.1, green: 0.62, blue: 0.78)]
        case .forest: [Color(.sRGB, red: 0.05, green: 0.32, blue: 0.22), Color(.sRGB, red: 0.42, green: 0.48, blue: 0.16)]
        case .ember: [Color(.sRGB, red: 0.7, green: 0.12, blue: 0.14), Color(.sRGB, red: 0.95, green: 0.45, blue: 0.2)]
        case .rose: [Color(.sRGB, red: 0.62, green: 0.18, blue: 0.4), Color(.sRGB, red: 0.95, green: 0.55, blue: 0.6)]
        case .gold: [Color(.sRGB, red: 0.45, green: 0.32, blue: 0.08), Color(.sRGB, red: 0.95, green: 0.75, blue: 0.25)]
        }
    }
}
