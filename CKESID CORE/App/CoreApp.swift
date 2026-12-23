import AppKit
import CoreAudio
import CoreServices
import Foundation
import Network
import ServiceManagement
import SwiftUI
import WidgetKit

#if !COREWIDGETS_LIVE_MUSIC
@main
struct CoreApp: App {
    @NSApplicationDelegateAdaptor(CoreLifecycle.self) private var lifecycle
    @State private var model = CoreModel.shared
    @State private var quickPanel = QuickPanelController()
    @State private var desktopMusic = DesktopMusicController()

    var body: some Scene {
        let _ = lifecycle.configure(model: model, quickPanel: quickPanel, desktopMusic: desktopMusic)
        Settings {
            CoreSettings(model: model, quickPanel: quickPanel, desktopMusic: desktopMusic, lifecycle: lifecycle)
                .preferredColorScheme(model.appearance.scheme)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button(AppUpdater.shared.menuTitle) { AppUpdater.shared.check() }
            }
            CommandMenu("Notch") {
                Button("Open Notch") { quickPanel.showForDashboardScreen() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Show Launcher") { LauncherController.shared.show() }
                Menu("Layouts") { NotchPresetPicker(controller: quickPanel) }
                Toggle("Enable Notch", isOn: Binding(
                    get: { quickPanel.showsNotchTab },
                    set: quickPanel.setNotchEnabled
                ))
                Toggle("Desktop Music", isOn: Binding(get: { desktopMusic.enabled }, set: desktopMusic.setEnabled))
                Divider()
                Button("Open Dashboard") { quickPanel.open(.overview) }
            }
            CommandGroup(replacing: .help) {
                Button("Welcome Tour") { quickPanel.showDashboardSheet(.welcome) }
                Button("Discover CoreWidgets") { quickPanel.showDashboardSheet(.discover) }
            }
            CommandMenu("Instruments") {
                ForEach(Array(Module.allCases.enumerated()), id: \.element) { index, module in
                    Button(module.title) { model.select(module) }
                        .keyboardShortcut(index < 9
                            ? KeyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                            : nil)
                }
                Divider()
                Button("Refresh Readings") { Task { await model.refresh() } }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}

@MainActor
final class CoreLifecycle: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static let keepInDockKey = "core-keep-in-dock"

    private weak var model: CoreModel?
    private weak var quickPanel: QuickPanelController?
    private weak var desktopMusic: DesktopMusicController?
    private var dashboardWindow: NSWindow?
    private var launched = false
    private var launchedAtLogin = false
    private var openedDashboard = false
    private var settingsVisible = false
    private var automaticDashboardTask: Task<Void, Never>?
    private var backgroundWidgetActions = 0

    private func connectWidgetExecution() {
        WidgetBackgroundExecution.onBegin = { [weak self] in
            guard let self else { return }
            backgroundWidgetActions += 1
            automaticDashboardTask?.cancel()
            automaticDashboardTask = nil
        }
        WidgetBackgroundExecution.onEnd = { [weak self] in
            guard let self else { return }
            backgroundWidgetActions = max(0, backgroundWidgetActions - 1)
            automaticDashboardTask?.cancel()
            automaticDashboardTask = nil
        }
    }

    private func requestAutomaticDashboard() {
        guard backgroundWidgetActions == 0 else { return }
        automaticDashboardTask?.cancel()
        // AppKit may receive reopen before the background App Intent's perform().
        automaticDashboardTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) }
            catch { return }
            guard let self, backgroundWidgetActions == 0 else { return }
            automaticDashboardTask = nil
            presentDashboard()
        }
    }

    func configure(model: CoreModel, quickPanel: QuickPanelController, desktopMusic: DesktopMusicController) {
        self.model = model
        self.quickPanel = quickPanel
        self.desktopMusic = desktopMusic
        connectWidgetExecution()
        prepareInterface()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        connectWidgetExecution()
        // AppKit delivers this notification while handling the initial open Apple event.
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if launchedAtLogin { NSApp.setActivationPolicy(.accessory) }
        launched = true
        prepareInterface()
    }

    private func prepareInterface() {
        guard launched, let model, let quickPanel else { return }
        model.startObservingAudioOutput()
        PowerWatcher.shared.start()
        PowerWatcher.shared.onNotice = { [weak quickPanel] activity in quickPanel?.showActivity(activity) }
        ProGate.present = { ProWindow.show(highlighting: $0) }
        ProStore.shared.presentTrialEnded = { ProWindow.show() }
        ProStore.shared.start()
        LauncherController.shared.install(panel: quickPanel)
        desktopMusic?.install(model: model)
        quickPanel.desktopMusic = desktopMusic
        if let desktopMusic { quickPanel.deskScenes.install(panel: quickPanel, model: model, player: desktopMusic) }
        model.storageHistory.start()
        quickPanel.desktopBar.install(model: model, quickPanel: quickPanel)
        quickPanel.install(model: model) { [weak self] module in
            self?.model?.select(module)
            self?.presentDashboard()
        }
        NotchControls.shared.install(model: model, panel: quickPanel)
        DownloadWatcher.shared.onFinish = { [weak quickPanel] name in
            quickPanel?.showActivity(NotchActivity(symbol: "arrow.down.circle.fill", title: name, detail: "Downloaded", tone: .signal))
        }
        DownloadWatcher.shared.start()
        HeadphonesWatcher.shared.onNotice = { [weak quickPanel] activity in quickPanel?.showActivity(activity) }
        HeadphonesWatcher.shared.start()
        AppUpdater.shared.onFound = { [weak quickPanel] version in quickPanel?.showNotice("arrow.down.app.fill", "CoreWidgets \(version) is ready") }
        AppUpdater.shared.start()
        OwnerNews.shared.onArrival = { [weak quickPanel] message in
            quickPanel?.showActivity(NotchActivity(symbol: "megaphone.fill", title: message.title, detail: "From Christos · open CoreWidgets to read it", tone: .signal), lasting: 7)
        }
        OwnerNews.shared.start()
        if let arrival = IdeasBoard.shared.takeArrival() {
            Task { [weak quickPanel] in
                try? await Task.sleep(for: .seconds(3))
                quickPanel?.showActivity(NotchActivity(symbol: "hand.thumbsup.fill", title: arrival, detail: "You voted for it. It’s here.", tone: .signal), lasting: 7)
            }
        }
        // A widget can also launch the app in the background.
        openDashboardOnActivation()
    }

    private func presentDashboard() {
        automaticDashboardTask?.cancel()
        automaticDashboardTask = nil
        guard let model, let quickPanel, let desktopMusic else { return }
        openedDashboard = true
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if !NSApp.isActive { NSApp.activate() }
        if let dashboardWindow {
            dashboardWindow.makeKeyAndOrderFront(nil)
        } else {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1080, height: 760),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "CoreWidgets"
            window.identifier = NSUserInterfaceItemIdentifier("dashboard")
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.minSize = CGSize(width: 840, height: 620)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: Dashboard(model: model, quickPanel: quickPanel,
                                                                  desktopMusic: desktopMusic).coreCursor())
            dashboardWindow = window
            #if DEBUG
            let test = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_SETTINGS"]
            #else
            let test: String? = nil
            #endif
            let frameName = "CoreWidgetsDashboard" + (test.map { "-" + $0 } ?? "")
            window.setFrameAutosaveName(frameName)
            if !window.setFrameUsingName(frameName) {
                if test != nil, let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first {
                    window.setFrameOrigin(CGPoint(x: screen.visibleFrame.midX - window.frame.width / 2,
                                                  y: screen.visibleFrame.midY - window.frame.height / 2))
                } else { window.center() }
            }
            window.makeKeyAndOrderFront(nil)
            #if DEBUG
            if test != nil {
                window.isRestorable = false
                let frame = window.frame
                Task { @MainActor [weak window] in
                    try? await Task.sleep(for: .milliseconds(200))
                    window?.setFrame(frame, display: true)
                }
            }
            #endif
        }
        model.setDashboardActive(NSApp.isActive)
        AppUpdater.shared.offerPending()
        if model.lastUpdate == nil { Task { [weak model] in await model?.refresh() } }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        requestAutomaticDashboard()
        return false // This delegate completes the request; AppKit must not also reopen a window.
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        openDashboardOnActivation()
        if dashboardWindow?.isVisible == true { model?.setDashboardActive(true) }
    }

    private func openDashboardOnActivation() {
        if launched, !launchedAtLogin, !openedDashboard, NSApp.isActive { requestAutomaticDashboard() }
    }

    func setSettingsVisible(_ visible: Bool) {
        settingsVisible = visible
        refreshDockPresence()
    }

    func refreshDockPresence() {
        let keepsInDock = openedDashboard && UserDefaults.standard.bool(forKey: Self.keepInDockKey)
        let dashboardOpen = dashboardWindow?.isVisible == true || dashboardWindow?.isMiniaturized == true
        let policy: NSApplication.ActivationPolicy = dashboardOpen || settingsVisible || keepsInDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    func applicationDidResignActive(_ notification: Notification) {
        if dashboardWindow?.isVisible == true { model?.setDashboardActive(false) }
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === dashboardWindow else { return }
        model?.setDashboardActive(false)
        Task { [weak self] in self?.refreshDockPresence() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if urls.contains(where: { $0.scheme == "ckesid-core" && $0.lastPathComponent == "pro" }) {
            ProWindow.show()
            return
        }
        if let module = urls.compactMap(Module.init(link:)).first {
            model?.select(module)
            presentDashboard()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

#endif
