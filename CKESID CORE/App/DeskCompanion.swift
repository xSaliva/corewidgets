import AppKit
import ImageIO
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class DeskCompanion: NSObject {
    private var preferences: CompanionPreferences
    private(set) var customImage: CGImage?
    private(set) var message: String?
    private(set) var status = "Off"
    var enabled: Bool { preferences.enabled }
    /// Without Pro (for example after the trial) a Pro pet rests and Pip stands in; the choice is kept for later.
    var skin: CompanionSkin { preferences.skin.isFree || ProStore.shared.isPro ? preferences.skin : .pip }
    var pace: CompanionPace { preferences.pace }
    var size: CompanionSize { preferences.size ?? .medium }
    var napping: Bool { preferences.napping == true }
    var identity: PetIdentity { preferences.identity ?? PetIdentity() }
    var displayName: String { identity.displayName(fallback: skin.title) }
    var personality: PetPersonality { identity.personality }
    var accessory: PetWearable { ProStore.shared.isPro ? identity.accessory : .none }
    /// What it wears today: the chosen accessory, or the season's.
    var outfit: PetWearable { ProStore.shared.isPro ? identity.outfit(on: .now) : .none }
    var seasonal: Bool { identity.seasonal }
    var focusBuddy: Bool { identity.focusBuddy }
    private(set) var focusing = false
    private var focusPaused = false
    private var focusBreak = false
    var focusEnd: Date? { focusing ? focusSession?.end : nil }
    var dockSpan: Double {
        guard let host = dockScreen, let edge = PetDockEdge(screen: host.frame, visible: host.visibleFrame) else { return preferences.dockSpan ?? 0.12 }
        let automatic = edge.automaticSpan(screen: host.frame, visible: host.visibleFrame, size: size.points)
        if let fit = preferences.dockFit, (fit.display != host.companionID || fit.vertical != (edge != .bottom)) { return automatic }
        return preferences.dockSpan ?? automatic
    }
    private var dockScreen: NSScreen? {
        let screens = NSScreen.screens
        let fitted = preferences.dockFit.flatMap { fit in screens.first { $0.companionID == fit.display } }
        let preferred = fitted ?? notchDisplay
        if let preferred, screens.contains(preferred),
           hiddenByFullScreen(preferred) || PetDockEdge(screen: preferred.frame, visible: preferred.visibleFrame) != nil {
            return preferred
        }
        return screens.first { PetDockEdge(screen: $0.frame, visible: $0.visibleFrame) != nil }
    }
    var hasDockFit: Bool { preferences.dockFit != nil || preferences.dockSpan != nil }
    var zones: [WidgetBoundary] { preferences.zones }
    var selected: CompanionDestination { preferences.selected }
    var bubblesEnabled: Bool { preferences.bubbles ?? true }
    var canSpeak: Bool { enabled && !napping && !focusing && overlay != nil }
    var mealStatus: String? {
        guard enabled, bubblesEnabled, let meal = preferences.meal, !meal.needsInvitation(.now) else { return nil }
        return meal.hungry(.now) ? "Waiting for music" : "Fed today"
    }
    private let key: String
    @ObservationIgnored private var words = PetMessages()
    @ObservationIgnored private var quoteTask: Task<Void, Never>?
    @ObservationIgnored private var mealTask: Task<Void, Never>?
    @ObservationIgnored private let focusClock = PetFocusClock()
    @ObservationIgnored private var focusSession: FocusSession?
    @ObservationIgnored var onUserEdit: (() -> Void)?
    @ObservationIgnored private var playingSourceIdentifier: String?
    private var playing: Bool { playingSourceIdentifier != nil }
    @ObservationIgnored private var presentationObservation: NSKeyValueObservation?
    @ObservationIgnored private var spaceTransition: Task<Void, Never>?
    @ObservationIgnored private var fullScreenDisplays = Set<CGDirectDisplayID>()
    @ObservationIgnored private var playerWatch: DispatchSourceFileSystemObject?
    @ObservationIgnored private var lastPresentation: Presentation?
    private struct Presentation: Equatable {
        let frame: CGRect
        let route: [CGPoint]
        let size: CGFloat
        let orbit: Bool
        let dockEdge: PetDockEdge?
        let skin: CompanionSkin
        let pace: CompanionPace
        let finish: CoreFinish
        let reducedMotion: Bool
        let personality: PetPersonality
        let accessory: PetWearable
    }
    @ObservationIgnored private var overlay: CompanionPanel?
    @ObservationIgnored private var selectors: [BoundaryPicker] = []
    @ObservationIgnored private var restoreWindows: [NSWindow] = []
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var displaySleeping = false
    @ObservationIgnored private var notchFrame: CGRect?
    @ObservationIgnored private var notchDisplay: NSScreen?
    @ObservationIgnored private var notchEnabled = true
    @ObservationIgnored private var finish: CoreFinish = .graphite

    override init() {
        #if DEBUG
        let suffix = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_SETTINGS"].map { "-" + $0 } ?? ""
        #else
        let suffix = ""
        #endif
        key = "core-desk-companion-v1" + suffix
        preferences = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(CompanionPreferences.self, from: $0) } ?? CompanionPreferences()
        if let data = UserDefaults.standard.data(forKey: key + "-art"),
           let src = CGImageSourceCreateWithData(data as CFData, nil) {
            customImage = CGImageSourceCreateImageAtIndex(src, 0, nil).flatMap(CompanionArtwork.groundedCustom)
        }
        words = UserDefaults.standard.data(forKey: key + "-words").flatMap { try? JSONDecoder().decode(PetMessages.self, from: $0) } ?? PetMessages()
        super.init()
        focusClock.onCompletion = { [weak self] session in self?.completeFocus(session) }
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(dayChanged(_:)), name: name, object: nil)
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["COREWIDGETS_TEST_BACKGROUND_DAY_CHANGE"] == "1" {
            DispatchQueue.global().async {
                NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
            }
        }
        #endif
        if preferences.skin == .custom && customImage == nil { preferences.skin = .pip }
        NotificationCenter.default.addObserver(self, selector: #selector(presentationChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(proChanged),
            name: ProStore.didChange, object: nil)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.didTerminateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.accessibilityDisplayOptionsDidChangeNotification] {
            center.addObserver(self, selector: #selector(environmentChanged(_:)), name: name, object: nil)
        }
    }

    @objc private func environmentChanged(_ note: Notification) {
        if note.name == NSWorkspace.didTerminateApplicationNotification {
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            if let id, id == playingSourceIdentifier { setPlayingSource(nil); return }
            guard id == DesktopMusicStore.playerIdentifier else { return }
        }
        if note.name == NSWorkspace.didActivateApplicationNotification || note.name == NSWorkspace.activeSpaceDidChangeNotification {
            presentationChanged()
            return
        }
        switch note.name {
        case NSWorkspace.screensDidSleepNotification: displaySleeping = true
        case NSWorkspace.screensDidWakeNotification: displaySleeping = false
        case NSWorkspace.sessionDidResignActiveNotification: suspended = true
        case NSWorkspace.sessionDidBecomeActiveNotification: suspended = false
        default: break
        }
        if suspended || displaySleeping { finishPicking(nil) }
        else if enabled && (note.name == NSWorkspace.screensDidWakeNotification || note.name == NSWorkspace.sessionDidBecomeActiveNotification) {
            refreshPlayback?()
        }
        refresh()
    }

    func updateAnchor(screen: NSScreen?, frame: CGRect?, enabled: Bool, finish: CoreFinish) {
        notchDisplay = screen
        notchFrame = frame
        notchEnabled = enabled
        self.finish = finish
        if !selectors.isEmpty, Set(selectors.compactMap { $0.screen?.companionID }) != Set(NSScreen.screens.map(\.companionID)) {
            finishPicking(nil)
        }
        refresh()
    }

    @objc nonisolated private func dayChanged(_ notification: Notification) {
        // Foundation may post the midnight notification on its own dispatch queue.
        Task { @MainActor [weak self] in
            guard let self else { return }
            mealTask?.cancel()
            mealTask = nil
            updateFocus(focusSession)
            refresh()
        }
    }

    func setPlayingSource(_ identifier: String?) {
        guard playingSourceIdentifier != identifier else { return }
        let wasPlaying = playing
        playingSourceIdentifier = identifier
        syncMusic(started: !wasPlaying && playing)
    }

    func setBubbles(_ value: Bool) { preferences.bubbles = value; save() }

    func restoreIdentity(_ value: PetIdentity) {
        var clean = value
        clean.name = PetIdentity.cleanName(value.name)
        guard identity != clean else { return }
        let personalityChanged = personality != clean.personality
        preferences.identity = clean
        if personalityChanged { stopMessages() }
        syncFocusState()
        save()
    }
    func setName(_ value: String) { var next = identity; next.name = value; restoreIdentity(next) }
    func setPersonality(_ value: PetPersonality) { var next = identity; next.personality = value; restoreIdentity(next) }
    func setAccessory(_ value: PetWearable) {
        if value != .none, !ProGate.allows(.pets) { return }
        var next = identity; next.accessory = value; restoreIdentity(next)
    }
    func setSeasonal(_ value: Bool) { var next = identity; next.seasonal = value; restoreIdentity(next); refresh() }
    func setFocusBuddy(_ value: Bool) { var next = identity; next.focusBuddy = value; restoreIdentity(next) }

    func updateFocus(_ session: FocusSession?) {
        if session == nil, let previous = focusSession, previous.end <= .now { completeFocus(previous) }
        focusSession = session
        syncFocusState()
        refresh()
        focusClock.observe(session)
    }

    func updateFocusPhase(_ progress: FocusProgress?) {
        focusPaused = progress?.stage == .focus && progress?.paused == true
        focusBreak = progress?.stage == .rest
        syncFocusState(); refresh()
    }

    private func completeFocus(_ session: FocusSession) {
        guard focusSession == session else { return }
        let wasFocusing = focusing
        var receipt = preferences.focusReceipt ?? PetFocusReceipt()
        let fresh = receipt.consumeCompletion(session, at: .now)
        preferences.focusReceipt = receipt
        persist()
        syncFocusState()
        if wasFocusing, fresh, enabled, !napping, !suspended, !displaySleeping,
           overlay?.celebrate() == true, bubblesEnabled {
            _ = overlay?.say("Nice work. Time for a little stretch.")
        }
        refresh()
    }

    private func syncFocusState() {
        let next = focusBuddy && (focusPaused || focusSession?.isActive(at: .now) == true)
        guard next != focusing else { return }
        focusing = next
        if next { stopMessages() }
        overlay?.setFocusing(next)
    }

    func previewCelebration() {
        guard !focusing, !napping, overlay?.celebrate() == true else {
            message = focusing ? "Your buddy is focusing. Try the preview after the session." : "Show your pet on the desktop to preview its celebration."
            return
        }
        message = nil
    }

    func previewMessage() { _ = showMessage() }

    private func showMessage() -> Bool {
        guard bubblesEnabled, canSpeak, let overlay, !overlay.isFeeding, !overlay.isSpeaking, !overlay.isCelebrating else { return false }
        var deck = words
        guard overlay.say(deck.next()) else { return false }
        words = deck
        if let data = try? JSONEncoder().encode(deck) { UserDefaults.standard.set(data, forKey: key + "-words") }
        return true
    }

    private func syncMusic(started: Bool = false) {
        guard let overlay else { return }
        overlay.setMusic(playing)
        guard playing, canSpeak, bubblesEnabled, !overlay.isFeeding, !overlay.isCelebrating,
              preferences.meal?.hungry(.now) == true else { return }
        if started && overlay.isSpeaking { overlay.dismissBubble() }
        guard !overlay.isSpeaking else { return }
        overlay.feed { [weak self] in
            guard let self else { return }
            var meal = preferences.meal ?? PetMeal()
            meal.finish(at: .now)
            preferences.meal = meal
            persist()
        }
    }

    private func syncMessages() {
        guard canSpeak, bubblesEnabled else { stopMessages(); return }
        if quoteTask == nil {
            quoteTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let interval = self?.personality.interval else { return }
                    let seconds = Int.random(in: interval)
                    do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                    while !Task.isCancelled {
                        guard let shown = self?.showMessage() else { return }
                        if shown { break }
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    }
                }
            }
        }
        if mealTask == nil {
            mealTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let delay = self?.nextMealCheck() else { return }
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    self?.inviteToMeal()
                }
            }
        }
    }

    private func nextMealCheck() -> TimeInterval {
        let now = Date()
        if (preferences.meal ?? PetMeal()).needsInvitation(now) { return 8 }
        return max(8, (Calendar.current.dateInterval(of: .day, for: now)?.end.timeIntervalSince(now) ?? 3600) + 1)
    }

    private func inviteToMeal() {
        guard canSpeak, bubblesEnabled, let overlay, !overlay.isSpeaking, !overlay.isFeeding else { return }
        var meal = preferences.meal ?? PetMeal()
        guard meal.needsInvitation(.now) else { return }
        guard overlay.say(PetMeal.invitation) else { return }
        meal.invite(at: .now)
        preferences.meal = meal
        persist()
    }

    private func stopMessages() {
        quoteTask?.cancel(); quoteTask = nil
        mealTask?.cancel(); mealTask = nil
        overlay?.clearEffects()
    }

    @ObservationIgnored var refreshPlayback: (() -> Void)?
    func setEnabled(_ value: Bool) {
        preferences.enabled = value
        save()
        if value { refreshPlayback?() }
    }
    func setPace(_ value: CompanionPace) { preferences.pace = value; save() }
    func setSize(_ value: CompanionSize) { preferences.size = value; save() }
    func setNapping(_ value: Bool) { preferences.napping = value; save() }
    func performTrick() { overlay?.performTrick() }
    func resetDockFit() {
        preferences.dockFit = nil
        preferences.dockSpan = nil
        save()
    }
    func setDockSpan(_ value: Double) {
        guard value.isFinite else { return }
        if let fit = preferences.dockFit, let host = dockScreen,
           fit.display != host.companionID || fit.vertical != DockFit.isVertical(screen: host.frame, visible: host.visibleFrame) {
            preferences.dockFit = nil
        }
        preferences.dockSpan = min(1, max(0.04, value))
        save()
    }
    func setSkin(_ value: CompanionSkin) {
        if !value.isFree, !ProGate.allows(.pets) { return }
        preferences.skin = value; save()
    }
    func select(_ zone: CompanionDestination) { preferences.selected = zone; save() }

    func remove(_ zone: UUID) {
        preferences.zones.removeAll { $0.id == zone }
        if selected == .widget(zone) { preferences.selected = .notch }
        save()
    }

    func importArtwork() {
        guard ProGate.allows(.pets) else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.png]
        picker.prompt = "Use Artwork"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            let data = try CompanionArtwork.thumbnail(from: url)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let original = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let image = CompanionArtwork.groundedCustom(original) else { throw CocoaError(.fileReadCorruptFile) }
            UserDefaults.standard.set(data, forKey: key + "-art")
            lastPresentation = nil
            customImage = image
            preferences.skin = .custom
            message = nil
            save()
        } catch { message = "Choose a PNG with a visible character." }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(preferences) { UserDefaults.standard.set(data, forKey: key) }
    }

    private func save() { onUserEdit?(); persist(); refresh() }

    func markWidget() { if zones.count < 4 { beginPicking(dock: false) } }
    func fitDock() { beginPicking(dock: true) }

    private func beginPicking(dock: Bool) {
        guard selectors.isEmpty else { return }
        message = nil
        if dock && !NSScreen.screens.contains(where: { DockFit.isVertical(screen: $0.frame, visible: $0.visibleFrame) != nil }) {
            message = "Show the Dock in macOS Settings before fitting a route."
            return
        }
        NSApp.activate()
        restoreWindows = NSApp.orderedWindows.filter { $0.isVisible && $0.styleMask.contains(.titled) }
        restoreWindows.forEach { $0.orderOut(nil) }
        hide()
        for screen in NSScreen.screens {
            if dock, DockFit.isVertical(screen: screen.frame, visible: screen.visibleFrame) == nil { continue }
            let picker = BoundaryPicker(screen: screen, dock: dock) { [weak self] rect in
                guard let self else { return }
                guard let rect else { finishPicking(nil); return }
                if dock {
                    guard let fit = DockFit(selection: rect, screen: screen.frame, visible: screen.visibleFrame, display: screen.companionID, size: size.points) else { return }
                    preferences.dockFit = fit
                    preferences.dockSpan = fit.span
                    finishPicking(nil)
                    save()
                } else if let region = WidgetBoundary(selection: rect, on: screen.visibleFrame, display: screen.companionID) {
                    finishPicking(region)
                }
            }
            selectors.append(picker)
            picker.orderFrontRegardless()
        }
        (selectors.first { $0.frame.contains(NSEvent.mouseLocation) } ?? selectors.first)?.makeKey()
    }

    private func finishPicking(_ zone: WidgetBoundary?) {
        guard !selectors.isEmpty else { return }
        selectors.forEach { $0.orderOut(nil) }
        selectors.removeAll()
        for window in restoreWindows.reversed() { window.orderFront(nil) }
        restoreWindows.first?.makeKey()
        restoreWindows.removeAll()
        if let zone {
            preferences.zones.append(zone)
            preferences.selected = .widget(zone.id)
            save()
        } else { refresh() }
    }

    private func refresh() {
        let followsPlayer = enabled && !suspended && !displaySleeping
        if followsPlayer && playerWatch == nil {
            playerWatch = DesktopMusicStore.watch { [weak self] in self?.refresh() }
        } else if !followsPlayer {
            playerWatch?.cancel()
            playerWatch = nil
        }
        updatePresentationObservation(enabled: followsPlayer)
        guard enabled, !suspended, !displaySleeping, selectors.isEmpty else { hide(); return }
        let screen: NSScreen
        let area: CGRect
        switch selected {
        case .dock:
            guard let host = dockScreen else { hide(fullScreen: !fullScreenDisplays.isEmpty); return }
            screen = host
            area = host.visibleFrame
        case .liveMusic:
            guard DesktopMusicStore.read(.enabled, as: Bool.self) == true,
                  let player: PlayerFootprint = DesktopMusicStore.read(.footprint),
                  NSRunningApplication(processIdentifier: player.pid)?.bundleIdentifier == DesktopMusicStore.playerIdentifier,
                  let host = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: player.frame.midX, y: player.frame.midY)) })
            else { hide(); return }
            screen = host
            area = player.frame
        case let .widget(id):
            guard let zone = zones.first(where: { $0.id == id }),
                  let host = NSScreen.screens.first(where: { $0.companionID == zone.display }) else { hide(); return }
            screen = host
            area = zone.frame(on: screen.visibleFrame)
        case .notch:
            guard notchEnabled, let host = notchDisplay else { hide(); return }
            screen = host
            area = notchFrame ?? CGRect(x: host.visibleFrame.midX - 84, y: host.visibleFrame.maxY, width: 168, height: 0)
        }
        guard !hiddenByFullScreen(screen) else { hide(fullScreen: true); return }
        let dock = selected == .dock
        let orbit = selected != .notch && !dock
        let size = self.size.points
        let edge = dock ? PetDockEdge(screen: screen.frame, visible: screen.visibleFrame) : nil
        let route: CompanionRoute?
        if dock {
            let fit = preferences.dockFit
            let calibrated = fit?.display == screen.companionID && fit?.vertical == DockFit.isVertical(screen: screen.frame, visible: screen.visibleFrame)
            route = CompanionRoute(dockOn: screen.frame, visible: screen.visibleFrame, span: dockSpan, size: size,
                                   center: calibrated ? fit?.center ?? 0.5 : 0.5,
                                   seam: edge == .bottom ? 1 : 1 + 1 / screen.backingScaleFactor)
        } else { route = CompanionRoute(area: area, screen: screen.visibleFrame, orbit: orbit, size: size) }
        guard let route else { hide(); return }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let presentation = Presentation(frame: route.frame, route: route.points, size: size, orbit: orbit, dockEdge: edge,
                                        skin: skin, pace: pace, finish: finish, reducedMotion: reduce,
                                        personality: personality, accessory: outfit)
        if presentation != lastPresentation {
            lastPresentation = presentation
            let panel = overlay ?? CompanionPanel()
            overlay = panel
            panel.onSpeechEnded = { [weak self] in self?.syncMusic() }
            let image = skin == .custom ? customImage : nil
            let frames = CompanionFrames(skin: skin, custom: image, monochrome: finish == .monochrome, accessory: outfit)
            panel.present(route: route, frames: frames, size: size, pace: pace, orbit: orbit, dock: edge,
                          skin: skin, reducedMotion: reduce, monochrome: finish == .monochrome, personality: personality)
        }
        overlay?.setDisplayName(displayName)
        overlay?.setResting(napping)
        overlay?.setFocusing(focusing)
        let wasPlaying = playing
        syncMessages()
        syncMusic(started: !wasPlaying && playing)
        if napping { status = "Napping" }
        else if focusing { status = focusPaused ? "Focus buddy · paused with you" : "Focus buddy · quiet time" }
        else if focusBuddy, focusBreak { status = "Focus buddy · stretch break" }
        else if reduce { status = "Resting · Reduce Motion" }
        else {
            switch selected {
            case .notch: status = "Walking under the notch"
            case .liveMusic: status = "Walking around Live Music"
            case .widget: status = "Walking around widget area"
            case .dock: status = "Walking along the Dock"
            }
        }
    }

    private func hiddenByFullScreen(_ screen: NSScreen) -> Bool {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
        return fullScreenDisplays.contains(number.uint32Value)
    }

    private func updatePresentationObservation(enabled: Bool) {
        if enabled, presentationObservation == nil {
            fullScreenDisplays = PetFullScreen.current()
            presentationObservation = NSApp.observe(\.currentSystemPresentationOptions, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.presentationChanged() }
            }
        } else if !enabled {
            presentationObservation = nil
            spaceTransition?.cancel()
            spaceTransition = nil
            fullScreenDisplays.removeAll()
        }
    }

    @objc private func proChanged() {
        lastPresentation = nil
        refresh()
    }

    @objc private func presentationChanged() {
        guard presentationObservation != nil else { return }
        fullScreenDisplays = PetFullScreen.current()
        refresh()
        // During a Space animation display geometry can still describe the outgoing desktop.
        spaceTransition?.cancel()
        spaceTransition = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
            guard let self, presentationObservation != nil else { return }
            fullScreenDisplays = PetFullScreen.current()
            refresh()
        }
    }

    private func hide(fullScreen: Bool = false) {
        if !enabled { status = "Off" }
        else if fullScreen { status = "Paused in full screen" }
        else if displaySleeping || suspended { status = "Resting" }
        else {
            switch selected {
            case .liveMusic: status = "Waiting for Live Music"
            case .widget: status = "Waiting for widget display"
            case .dock: status = "Waiting for a visible Dock"
            case .notch: status = "Waiting for the notch"
            }
        }
        stopMessages()
        overlay?.stop()
        overlay?.orderOut(nil)
        overlay = nil
        lastPresentation = nil
    }
}

extension NSScreen {
    var companionID: String {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return localizedName }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

@MainActor
private final class BoundaryPicker: NSPanel {
    override var canBecomeKey: Bool { true }
    init(screen: NSScreen, dock: Bool, done: @escaping (CGRect?) -> Void) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        title = "Mark Desktop Widget"
        isOpaque = false
        backgroundColor = .clear
        isMovable = false
        isMovableByWindowBackground = false
        worksWhenModal = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        hasShadow = false
        let surface = BoundarySurface(frame: CGRect(origin: .zero, size: screen.frame.size))
        surface.dock = dock
        surface.setAccessibilityElement(true)
        surface.setAccessibilityRole(.group)
        surface.setAccessibilityLabel("Mark Desktop Widget")
        surface.setAccessibilityIdentifier("widget-boundary-canvas")
        surface.complete = { [weak surface] rect in
            guard let rect, let window = surface?.window else { done(nil); return }
            done(window.convertToScreen(rect))
        }
        contentView = surface
        initialFirstResponder = surface
        setFrame(screen.frame, display: true)
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class BoundarySurface: NSView {
    var dock = false
    var complete: ((CGRect?) -> Void)?
    private var start: CGPoint?
    private var selection: CGRect?
    private var tooSmall = false
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { complete?(nil); return }
        let initial = CGRect(x: bounds.midX - 88, y: bounds.midY - 78, width: 176, height: 156)
        var rect = selection ?? initial
        if event.keyCode == 36 || event.keyCode == 76 {
            complete?(rect)
            return
        }
        let dx: CGFloat, dy: CGFloat
        switch event.keyCode {
        case 123: (dx, dy) = (-8, 0)
        case 124: (dx, dy) = (8, 0)
        case 125: (dx, dy) = (0, -8)
        case 126: (dx, dy) = (0, 8)
        default: super.keyDown(with: event); return
        }
        if event.modifierFlags.contains(.shift) {
            rect.size.width = max(44, min(bounds.maxX - rect.minX, rect.width + dx))
            rect.size.height = max(44, min(bounds.maxY - rect.minY, rect.height + dy))
        } else {
            rect.origin.x = max(0, min(bounds.maxX - rect.width, rect.minX + dx))
            rect.origin.y = max(0, min(bounds.maxY - rect.height, rect.minY + dy))
        }
        selection = rect
        setAccessibilityValue(NSStringFromRect(rect))
        needsDisplay = true
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        start = convert(event.locationInWindow, from: nil)
        setAccessibilityValue("Drawing")
        selection = nil
        tooSmall = false
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let end = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        if let selection { setAccessibilityValue("Selection " + NSStringFromRect(selection)) }
        if let selection, dock ? max(selection.width, selection.height) >= 40 : min(selection.width, selection.height) >= 44 { complete?(selection) }
        else { tooSmall = true; needsDisplay = true }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.30).setFill()
        bounds.fill()
        if let selection {
            NSColor.clear.setFill()
            selection.fill(using: .copy)
            NSColor.white.setStroke()
            let border = NSBezierPath(roundedRect: selection, xRadius: 10, yRadius: 10)
            border.lineWidth = 2
            border.stroke()
        }
        let prompt = tooSmall ? "Select a larger area" : dock ? "Drag between the ends of the Dock" : "Drag around a desktop widget"
        let text = prompt + "  ·  Arrows to move  ·  ⇧ arrows to resize  ·  Return to save  ·  Esc"
        let label = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.white])
        let size = label.size()
        let bubble = CGRect(x: bounds.midX - size.width / 2 - 16, y: bounds.maxY - 96, width: size.width + 32, height: size.height + 18)
        NSColor(white: 0.12, alpha: 0.94).setFill()
        NSBezierPath(roundedRect: bubble, xRadius: 14, yRadius: 14).fill()
        label.draw(at: CGPoint(x: bubble.minX + 16, y: bubble.minY + 9))
    }
}
