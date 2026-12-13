import AppKit
import SwiftUI

#if COREWIDGETS_LIVE_MUSIC
@main
struct LiveMusicApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = LiveMusicLifecycle()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class LiveMusicLifecycle: NSObject, NSApplicationDelegate {
    private let player = DesktopMusicController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = CoreModel.shared
        player.install(model: model)
        if player.enabled { model.startObservingAudioOutput() }
    }
}
#endif

enum DesktopMusicLayout: String, CaseIterable, Codable, Identifiable {
    case vertical, horizontal, sleeve

    var id: Self { self }
    var title: String {
        switch self {
        case .vertical: "Mini"
        case .horizontal: "Studio"
        case .sleeve: "Sleeve"
        }
    }

    static var presentations: [Self] { [.horizontal, .sleeve, .vertical] }
    /// Mini is free; Studio and Sleeve are part of CoreWidgets Pro.
    var needsPro: Bool { self != .vertical }
    var detail: String {
        switch self {
        case .horizontal: "Your listening instrument. Music, vinyl and a physical sound dial."
        case .sleeve: "Let the artwork take the stage. Full cover, precise controls."
        case .vertical: "A little room for your music. Everything essential, nothing in the way."
        }
    }

    @MainActor var size: CGSize {
        switch self {
        case .vertical: CGSize(width: 344, height: 170)
        case .horizontal: MusicAndSound.size
        case .sleeve: CGSize(width: 320, height: 386)
        }
    }
}

struct PlayerFootprint: Codable, Equatable {
    let frame: CGRect
    let pid: Int32
}

struct PlayerPlacement: Codable {
    let id: UUID
    let origin: String?

    static func origin(for point: CGPoint, player: CGSize, in bounds: CGRect) -> CGPoint {
        CGPoint(x: min(max(bounds.minX, point.x - player.width / 2), max(bounds.minX, bounds.maxX - player.width)).rounded(),
                y: min(max(bounds.minY, point.y - player.height / 2), max(bounds.minY, bounds.maxY - player.height)).rounded())
    }
}

@MainActor
enum DesktopMusicStore {
    static let playerIdentifier = "gr.ckesidis.core.live-music"
    static let isPlayer = Bundle.main.bundleIdentifier == playerIdentifier

    enum Key: String {
        case enabled, layout, position, artwork, appearance, finish, footprint, scale
        case placement, musicSourceSelection
        /// CoreWidgets Pro status (including an active trial), written by the app for the Live Music helper.
        case pro
    }

    private static let folder: URL? = {
        guard let group = CoreSnapshot.file?.deletingLastPathComponent() else { return nil }
        let folder = group.appending(path: "LiveMusic", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch { return nil }
    }()

    static func read<Value: Decodable>(_ key: Key, as type: Value.Type = Value.self) -> Value? {
        guard let url = folder?.appending(path: key.rawValue), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    @discardableResult
    static func write(_ value: some Encodable, for key: Key) -> Bool {
        guard let url = folder?.appending(path: key.rawValue) else { return false }
        do {
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
            return true
        } catch { return false }
    }

    static func clear(_ key: Key) {
        if let url = folder?.appending(path: key.rawValue) { try? FileManager.default.removeItem(at: url) }
    }

    static func watch(_ changed: @escaping @MainActor @Sendable () -> Void) -> DispatchSourceFileSystemObject? {
        guard let folder else { return nil }
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { changed() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    static func migrate() {
        let defaults = UserDefaults.standard
        if read(.enabled, as: Bool.self) == nil {
            // The previous desktop window never ran after Quit. Continuing after Quit requires its own opt-in.
            write(false, for: .enabled)
        }
        if read(.layout, as: DesktopMusicLayout.self) == nil,
           let raw = defaults.string(forKey: "core-desktop-music-layout"), let layout = DesktopMusicLayout(rawValue: raw) {
            write(layout, for: .layout)
        }
        if read(.position, as: String.self) == nil,
           let position = defaults.string(forKey: "core-desktop-music-position") {
            write(position, for: .position)
        }
        if read(.artwork, as: MusicAppearance.self) == nil {
            write(MusicAppearance.load(for: .desktop), for: .artwork)
        }
        if read(.appearance, as: CoreAppearance.self) == nil,
           let raw = defaults.string(forKey: "core-appearance"), let appearance = CoreAppearance(rawValue: raw) {
            write(appearance, for: .appearance)
        }
    }
}

private enum DesktopMusicCorner: String, CaseIterable {
    case topLeft = "Top Left"
    case topRight = "Top Right"
    case bottomLeft = "Bottom Left"
    case bottomRight = "Bottom Right"

    func origin(in bounds: CGRect, size: CGSize) -> CGPoint {
        let left = self == .topLeft || self == .bottomLeft
        let top = self == .topLeft || self == .topRight
        return CGPoint(x: left ? bounds.minX : bounds.maxX - size.width,
                       y: top ? bounds.maxY - size.height : bounds.minY)
    }
}

@MainActor @Observable
final class DesktopMusicController: NSObject, NSWindowDelegate {
    private(set) var enabled = false
    @ObservationIgnored private var lastPlacement: UUID?
    @ObservationIgnored private var launchPending = false
    private(set) var scale: Double = 1
    var size: CGSize { CGSize(width: layout.size.width * scale, height: layout.size.height * scale) }

    func setScale(_ value: Double) {
        let next = min(1.2, max(0.8, value))
        guard scale != next, DesktopMusicStore.write(next, for: .scale) else { return }
        applyScale(next)
    }

    private func applyScale(_ value: Double) {
        guard scale != value else { return }
        let oldFrame = panel?.frame
        scale = value
        if let panel, let oldFrame, let screen = panel.screen {
            place(panel, at: CGPoint(x: oldFrame.minX, y: oldFrame.maxY - size.height), in: screen.visibleFrame)
            savePosition(panel.frame.origin)
        }
    }

    func frameOnDesk(on screen: NSScreen) -> CGRect {
        if let footprint: PlayerFootprint = DesktopMusicStore.read(.footprint), enabled { return footprint.frame }
        let origin = DesktopMusicStore.read(.position, as: String.self).map(NSPointFromString)
        let bounds = screen.visibleFrame
        let point = origin.flatMap { bounds.contains($0) ? $0 : nil }
            ?? CGPoint(x: bounds.midX - size.width / 2, y: bounds.minY + 24)
        return CGRect(origin: point, size: size)
    }

    func placeOnDesk(at origin: CGPoint, on screen: NSScreen) {
        let point = CGPoint(x: min(max(origin.x, screen.visibleFrame.minX), max(screen.visibleFrame.minX, screen.visibleFrame.maxX - size.width)),
                            y: min(max(origin.y, screen.visibleFrame.minY), max(screen.visibleFrame.minY, screen.visibleFrame.maxY - size.height)))
        restoreScenePosition(NSStringFromPoint(point))
    }

    private(set) var layout = DesktopMusicLayout.vertical
    private(set) var appearance = CoreAppearance.system
    private(set) var finish = CoreFinish.graphite
    private(set) var isVisible = false
    private(set) var issue: String?

    @ObservationIgnored private weak var model: CoreModel?
    @ObservationIgnored private var panel: DesktopMusicWindow?
    @ObservationIgnored private var monitoring: Task<Void, Never>?
    @ObservationIgnored private var preferencesWatch: DispatchSourceFileSystemObject?

    func install(model: CoreModel) {
        guard self.model == nil else { return }
        self.model = model
        lastPlacement = DesktopMusicStore.read(.placement, as: PlayerPlacement.self)?.id
        if DesktopMusicStore.isPlayer {
            NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
                                                   name: NSApplication.didChangeScreenParametersNotification, object: nil)
        } else {
            DesktopMusicStore.migrate()
        }
        preferencesWatch = DesktopMusicStore.watch { [weak self] in self?.reloadPreferences() }
        if !DesktopMusicStore.isPlayer {
            Self.sharePro()
            NotificationCenter.default.addObserver(forName: ProStore.didChange, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { DesktopMusicController.sharePro() }
            }
        }
        reloadPreferences()
    }

    /// Writing the status also wakes the helper's folder watch, which then reapplies its layout.
    private static func sharePro() {
        let value = ProStore.shared.isPro
        if DesktopMusicStore.read(.pro, as: Bool.self) != value { DesktopMusicStore.write(value, for: .pro) }
    }

    func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        guard DesktopMusicStore.write(enabled, for: .enabled) else {
            issue = "Live Music settings couldn’t be saved."
            return
        }
        issue = nil
        reloadPreferences()
    }

    @discardableResult
    func detach(at point: CGPoint) -> Bool {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return false }
        let origin = PlayerPlacement.origin(for: point, player: size, in: screen.visibleFrame)
        guard commitPlacement(NSStringFromPoint(origin)) else { return false }
        if enabled { launchPlayer() } else { setEnabled(true) }
        return enabled
    }

    func restoreScenePosition(_ position: String?) { _ = commitPlacement(position) }

    private func commitPlacement(_ position: String?) -> Bool {
        if let position {
            guard DesktopMusicStore.write(position, for: .position) else { return false }
        } else { DesktopMusicStore.clear(.position) }
        return DesktopMusicStore.write(PlayerPlacement(id: UUID(), origin: position), for: .placement)
    }

    func setLayout(_ layout: DesktopMusicLayout) {
        guard self.layout != layout else { return }
        if layout != .vertical, !ProGate.allows(.livePlayerStyles) { return }
        guard DesktopMusicStore.write(layout, for: .layout) else { return }
        applyLayout(layout)
    }

    func reloadPreferences() {
        let savedScale: Double = DesktopMusicStore.read(.scale) ?? 1
        applyScale(savedScale.isFinite ? min(1.2, max(0.8, savedScale)) : 1)
        if DesktopMusicStore.isPlayer { ProStore.shared.adoptShared(DesktopMusicStore.read(.pro) ?? false) }
        // Studio and Sleeve are Pro. Without it the saved choice is kept and Mini is shown.
        let saved: DesktopMusicLayout = DesktopMusicStore.read(.layout) ?? .vertical
        applyLayout(saved.needsPro && !ProStore.shared.isPro ? .vertical : saved)
        let appearance: CoreAppearance = DesktopMusicStore.read(.appearance) ?? .system
        if self.appearance != appearance { self.appearance = appearance }
        let finish: CoreFinish = DesktopMusicStore.read(.finish) ?? .graphite
        if self.finish != finish { self.finish = finish }
        model?.services.reloadDesktopMusicAppearance()

        let enabled: Bool = DesktopMusicStore.read(.enabled) ?? false
        let musicChanged = self.enabled != enabled
        if musicChanged { self.enabled = enabled }
        if DesktopMusicStore.isPlayer {
            panel?.applyCoreAppearance(panelAppearance)
            if enabled {
                if musicChanged { model?.startObservingAudioOutput() }
                show()
                if let request: PlayerPlacement = DesktopMusicStore.read(.placement), request.id != lastPlacement {
                    lastPlacement = request.id
                    restorePosition(request.origin)
                    panel?.orderFrontRegardless()
                }
            } else if let panel {
                panel.orderOut(nil)
                self.panel = nil
                updateVisibility()
            }
            if !enabled { NSApp.terminate(nil) }
        } else if enabled && musicChanged {
            launchPlayer()
        }
    }

    private static let playerBuildKey = "core-live-music-build"

    private func launchPlayer() {
        guard !launchPending else { return }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: DesktopMusicStore.playerIdentifier)
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let updated = UserDefaults.standard.string(forKey: Self.playerBuildKey) != build
        guard running.isEmpty || updated else { return }
        launchPending = true
        UserDefaults.standard.set(build, forKey: Self.playerBuildKey)
        if !running.isEmpty {
            // The player outlives CoreWidgets, so after an update the old one is still on the desktop. Replace it.
            running.forEach { $0.terminate() }
            Task { [weak self] in
                for _ in 0..<50 where running.contains(where: { !$0.isTerminated }) { try? await Task.sleep(for: .milliseconds(100)) }
                guard let self else { return }
                launchPending = false
                if enabled { launchPlayer() }
            }
            return
        }
        let url = Bundle.main.bundleURL.appending(path: "Contents/Library/LoginItems/CoreWidgets Live Music.app", directoryHint: .isDirectory)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.allowsRunningApplicationSubstitution = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] _, error in
            let failed = error != nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                launchPending = false
                guard failed else { return }
                if self.enabled { self.setEnabled(false) }
                self.issue = "The desktop player couldn’t open."
            }
        }
    }

    private func applyLayout(_ layout: DesktopMusicLayout) {
        guard self.layout != layout else { return }
        let oldFrame = panel?.frame
        self.layout = layout
        panel?.applyCoreAppearance(panelAppearance)
        guard let panel, let oldFrame, let screen = panel.screen ?? NSScreen.screens.first else { return }
        let origin = CGPoint(x: oldFrame.minX, y: oldFrame.maxY - size.height)
        place(panel, at: origin, in: screen.visibleFrame)
        savePosition(panel.frame.origin)
    }

    var panelAppearance: CoreAppearance { layout == .vertical ? appearance : .dark }

    private func show() {
        guard panel == nil, let model else { return }
        let window = DesktopMusicWindow(contentRect: NSRect(origin: .zero, size: size),
                                        styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
        window.title = "Desktop Music"
        window.applyCoreAppearance(panelAppearance)
        window.identifier = NSUserInterfaceItemIdentifier("desktop-music")
        // Keep the player reachable above desktop elements and below ordinary windows.
        window.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.hidesOnDeactivate = false
        window.isMovable = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        let hosting = DesktopMusicHostingView(rootView: GeometryReader { geometry in
            DesktopMusicPlayer(model: model, controller: self).coreCursor()
                .frame(width: self.layout.size.width, height: self.layout.size.height)
                .scaleEffect(self.scale, anchor: .topLeading)
        })
        hosting.setAccessibilityIdentifier("desktop-music-player")
        window.contentView = hosting
        panel = window
        displaysChanged()
        window.orderFrontRegardless()
        model.services.refreshConnectedMusic()
        updateVisibility()
    }

    @objc private func displaysChanged() {
        restorePosition(DesktopMusicStore.read(.position, as: String.self))
    }

    private func restorePosition(_ position: String?) {
        guard let panel, let primary = NSScreen.screens.first else { return }
        let saved = position.map(NSPointFromString)
        let size = self.size
        let savedCenter = saved.map { CGPoint(x: $0.x + size.width / 2, y: $0.y + size.height / 2) }
        let savedScreen = savedCenter.flatMap { center in NSScreen.screens.first { $0.frame.contains(center) } }
        let bounds = (savedScreen ?? primary).visibleFrame
        let defaultOrigin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.minY + 24)
        let origin = (savedScreen == nil ? nil : saved) ?? defaultOrigin
        place(panel, at: origin, in: bounds)
    }

    fileprivate func move(to corner: DesktopMusicCorner) {
        guard let panel, let screen = panel.screen ?? NSScreen.screens.first else { return }
        let bounds = screen.visibleFrame
        let origin = corner.origin(in: bounds.insetBy(dx: 24, dy: 24), size: size)
        place(panel, at: origin, in: bounds)
        savePosition(panel.frame.origin)
    }

    fileprivate func finishDragging() {
        guard let panel, let screen = panel.screen else { return }
        place(panel, at: panel.frame.origin, in: screen.visibleFrame)
        savePosition(panel.frame.origin)
    }

    @ObservationIgnored private var lastFootprint: PlayerFootprint?

    private func place(_ panel: DesktopMusicWindow, at origin: CGPoint, in bounds: CGRect) {
        let size = self.size
        let clamped = CGPoint(
            x: min(max(origin.x, bounds.minX), max(bounds.minX, bounds.maxX - size.width)).rounded(),
            y: min(max(origin.y, bounds.minY), max(bounds.minY, bounds.maxY - size.height)).rounded()
        )
        let frame = CGRect(origin: clamped, size: size)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        let footprint = PlayerFootprint(frame: panel.frame, pid: ProcessInfo.processInfo.processIdentifier)
        if lastFootprint != footprint, DesktopMusicStore.write(footprint, for: .footprint) { lastFootprint = footprint }
    }

    private func savePosition(_ origin: CGPoint) {
        DesktopMusicStore.write(NSStringFromPoint(origin), for: .position)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { updateVisibility() }

    private func updateVisibility() {
        let visible = enabled && panel?.isVisible == true && panel?.occlusionState.contains(.visible) == true
        guard visible != isVisible else { return }
        isVisible = visible
        monitoring?.cancel()
        monitoring = nil
        if visible, let services = model?.services {
            monitoring = Task { [weak services] in
                while !Task.isCancelled, let services {
                    services.refreshConnectedMusic()
                    do { try await Task.sleep(for: .seconds(2.5)) }
                    catch { return }
                }
            }
        }
    }
}

private final class DesktopMusicWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class DesktopMusicHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct DesktopMusicPlayer: View {
    @Environment(\.colorScheme) private var systemScheme
    @State private var sleeveVolume = false
    let model: CoreModel
    let controller: DesktopMusicController

    private var services: PanelServices { model.services }
    private var playback: NowPlaying { services.playback }
    private var connected: Bool { services.musicAccess == .connected }

    private var appearance: MusicAppearance { services.musicAppearance(for: .desktop) }
    private var trackTitle: String { playback.title ?? (connected ? "Nothing playing" : services.musicConnectionLabel) }

    var body: some View {
        let horizontal = controller.layout == .horizontal
        let scheme = controller.panelAppearance.scheme ?? systemScheme
        let shape = RoundedRectangle(cornerRadius: horizontal ? 22 : 28, style: .continuous)
        Group {
            switch controller.layout {
            case .vertical: verticalPlayer
            case .horizontal: horizontalPlayer
            case .sleeve: sleevePlayer
            }
        }
        .frame(width: controller.layout.size.width, height: controller.layout.size.height, alignment: .leading)
        .foregroundStyle(.primary)
        .background {
            if horizontal {
                GraphitePanelSurface(radius: 22)
            } else {
                LinearGradient(colors: scheme == .dark ? [controller.finish.chassis, Color(white: 0.105)] :
                               [Color(white: 0.995), Color(white: 0.955)], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(shape)
        .overlay {
            if !horizontal { shape.strokeBorder(.primary.opacity(0.13)).allowsHitTesting(false) }
        }
        .overlay(alignment: .top) { windowControls }
        .environment(\.coreFinish, controller.finish)
        .environment(\.colorScheme, scheme)
    }

    private var sleevePlayer: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(playback.artist ?? services.musicSource.title)
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if let album = playback.album {
                    Text(album).font(.system(size: 11, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                }
            }
            .padding(.trailing, 136)
            .privacySensitive()
            Spacer(minLength: 24)
            Text(playback.title ?? (connected ? "Nothing playing" : "Connect a player"))
                .font(.system(size: 31, weight: .bold)).tracking(-1.05)
                .lineLimit(3).minimumScaleFactor(0.68)
                .privacySensitive()
            if connected {
                if playback.duration != nil {
                    PlaybackPositionControl(services: services, visible: controller.isVisible, compact: false,
                                            waveWidth: appearance.showsWaveform ? 58 : nil, appearance: appearance)
                } else {
                    HStack {
                        Text(playback.isLiveStream ? "Live Radio" : playback.isPlaying ? "Playing" : "Paused")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        if appearance.showsWaveform {
                            MusicSignalView(services: services, appearance: appearance, visible: controller.isVisible)
                                .frame(width: 64, height: 14)
                        }
                    }
                }
                HStack(spacing: 5) {
                    MusicPlaybackControls(services: services, extra: appearance.showsExtraControls,
                                          identifier: "desktop-music")
                    Spacer(minLength: 0)
                    Button { sleeveVolume.toggle() } label: {
                        Image(systemName: model.audio.muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .frame(width: 28, height: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Output volume")
                    .popover(isPresented: $sleeveVolume) { volume.padding(8).frame(width: 265) }
                }
                if let notice = services.musicNotice { Text(notice).font(.caption).lineLimit(2) }
            } else { MusicTile(services: services, visible: controller.isVisible) }
        }
        .padding(.horizontal, 18).padding(.top, 17).padding(.bottom, 15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .background { AlbumSleeveBackdrop(artwork: playback.artwork) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop-sleeve-layout")
    }

    private var verticalPlayer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                MusicArtworkView(data: playback.artwork, appearance: appearance, width: 58, height: 58,
                                 cornerRadius: 10, playing: playback.isPlaying, visible: controller.isVisible)
                VStack(alignment: .leading, spacing: 5) {
                    Text(trackTitle).font(.system(size: 14, weight: .semibold)).tracking(-0.25)
                        .lineLimit(2).help(trackTitle).privacySensitive()
                    Text(playback.artist ?? services.musicSource.title).font(.system(size: 10))
                        .foregroundStyle(Finish.secondary).lineLimit(1).privacySensitive()
                }
                Spacer(minLength: 0)
                Button { sleeveVolume.toggle() } label: {
                    Image(systemName: model.audio.muted == true ? "speaker.slash.fill" : "speaker.wave.2")
                        .font(.system(size: 12)).frame(width: 24, height: 28).contentShape(Rectangle())
                }.buttonStyle(MusicPressStyle()).accessibilityLabel("Output volume")
                    .popover(isPresented: $sleeveVolume) { volume.padding(8).frame(width: 265) }
            }
            if connected {
                HStack(spacing: 12) {
                    MusicPlaybackControls(services: services, extra: appearance.showsExtraControls, small: true, identifier: "desktop-music")
                    Spacer(minLength: 0)
                    if playback.duration != nil {
                        PlaybackPositionControl(services: services, visible: controller.isVisible,
                                                waveWidth: appearance.showsWaveform ? 36 : nil, appearance: appearance).frame(maxWidth: .infinity)
                    } else {
                        Text(playback.isLiveStream ? "LIVE" : playback.isPlaying ? "Playing" : "Paused")
                            .font(.system(size: 9, weight: .medium)).foregroundStyle(Finish.secondary)
                        if appearance.showsWaveform {
                            MusicSignalView(services: services, appearance: appearance, visible: controller.isVisible)
                                .frame(width: 43, height: 13)
                        }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text(services.musicAccess == .denied ? "Allow playback access." : "Ready when you are.")
                        .font(.system(size: 10)).foregroundStyle(Finish.secondary)
                    Spacer(minLength: 0)
                    Button(services.musicAccess == .denied ? "Allow access…" :
                            !services.musicSourceInstalled && services.musicSource == .spotify ? "Get Spotify" : services.musicConnectionLabel) {
                        if services.musicAccess == .denied { services.openPrivacy("Automation") }
                        else if !services.musicSourceInstalled, services.musicSource == .spotify { services.openMusicDownload() }
                        else { services.connectMusic() }
                    }.buttonStyle(ControlButton(prominent: true, small: true)).disabled(services.musicBusy)
                }
            }
            if let notice = services.musicNotice { Text(notice).font(.system(size: 9)).lineLimit(1) }
        }
        .padding(.horizontal, 15).padding(.top, 37).padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("desktop-mini-layout")
    }

    private var horizontalPlayer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                CoreMark().scaleEffect(0.73).frame(width: 23, height: 23)
                Text("Music + Sound").font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            MusicAndSound(model: model, surface: .desktop, visible: controller.isVisible)
                .accessibilityIdentifier("desktop-horizontal-layout")
        }
        .padding(14)
    }

    private var volume: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(model.audio.muted == true ? "Muted" : model.displayVolume.map { "\(Measures.percent($0))%" } ?? "Volume",
                      systemImage: model.audio.muted == true ? "speaker.slash" : "speaker.wave.2")
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                Spacer()
                Button { model.toggleMute() } label: {
                    Image(systemName: model.audio.muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 26, height: 26)
                }.buttonStyle(MusicPressStyle()).disabled(!model.audio.muteAdjustable)
                    .accessibilityLabel(model.audio.muted == true ? "Unmute Output" : "Mute Output")
                    .accessibilityIdentifier("desktop-music-volume-mute")
            }
            Slider(value: Binding(get: { model.displayVolume ?? 0 }, set: model.setVolume), in: 0...1)
                .labelsHidden().tint(Finish.text).disabled(!model.audio.adjustable)
                .accessibilityLabel("Output Volume").accessibilityIdentifier("desktop-music-volume-slider")
            Picker("Sound Output", selection: Binding(get: { model.audio.current ?? 0 }, set: model.selectOutput)) {
                ForEach(model.audio.outputs) { Text($0.name).tag($0.id) }
            }.labelsHidden().controlSize(.small).disabled(!model.audio.canSwitch)
                .accessibilityLabel("Sound Output").accessibilityIdentifier("desktop-music-output")
            if !model.audio.adjustable {
                Text("Use the volume controls on this output device.").font(.caption).foregroundStyle(Finish.secondary)
            }
        }.padding(12).background(Finish.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private var windowControls: some View {
        HStack(spacing: 4) {
            DesktopMusicDragArea(onEnded: controller.finishDragging)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .coreCursor(.move)
                .accessibilityHidden(true)
            MusicActionMenu(services: services)
            MusicAppearanceMenu(services: services, surface: .desktop,
                                layout: Binding(get: { controller.layout }, set: controller.setLayout))
            Menu {
                ForEach(DesktopMusicCorner.allCases, id: \.self) { corner in
                    Button(corner.rawValue) { controller.move(to: corner) }
                }
            } label: {
                windowIcon("arrow.up.and.down.and.arrow.left.and.right")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Move Desktop Music")
            .accessibilityIdentifier("desktop-music-move")
            .help("Drag the title or choose a corner")
            Button {
                controller.setEnabled(false)
            } label: {
                windowIcon("xmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hide Desktop Music")
            .accessibilityIdentifier("desktop-music-hide")
            .help("Hide Desktop Music")
        }
        .frame(height: 31)
        .padding(.horizontal, 15)
        .padding(.top, 6)
    }

    private func windowIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
    }

}

private struct DesktopMusicDragArea: NSViewRepresentable {
    var onEnded: () -> Void

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ nsView: Handle, context: Context) { nsView.onEnded = onEnded }

    final class Handle: NSView {
        var onEnded: (() -> Void)?
        private var start: (pointer: CGPoint, origin: CGPoint)?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            start = (window.convertPoint(toScreen: event.locationInWindow), window.frame.origin)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, let start else { return }
            let point = window.convertPoint(toScreen: event.locationInWindow)
            window.setFrameOrigin(CGPoint(x: start.origin.x + point.x - start.pointer.x,
                                          y: start.origin.y + point.y - start.pointer.y))
        }

        override func mouseUp(with event: NSEvent) {
            if let start, window?.frame.origin != start.origin { onEnded?() }
            start = nil
        }
    }
}
