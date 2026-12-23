import AppKit
import CoreAudio
import CoreServices
import Foundation
import Network
import ServiceManagement
import SwiftUI
import WidgetKit

#if !COREWIDGETS_LIVE_MUSIC
// Settings window and offline privacy policy.

struct CorePrivacyPolicy: View {
    @Environment(\.dismiss) private var dismiss
    private let sections = [
        ("On your Mac", "CoreWidgets runs locally. Sound levels, battery and system readings, focus sessions, Desk Pet choices and window layouts are processed on your Mac. Focus keeps seven days of local daily totals. Automatic layouts use your chosen focus, display, power and audio conditions. The dashboard, Live Music and widgets share local snapshots so each can show the latest available reading."),
        ("Optional permissions", "Calendar access reads event titles and times, and looks for a supported meeting link in the event URL, location or notes. Automation lets you control Apple Music or Spotify and, if you separately enable it, ask Finder to empty the Trash. You can change these permissions in System Settings → Privacy & Security."),
        ("Files and music", "The app reads folders you choose for storage and cache inspection. It remembers an authorized folder locally until you forget it. Pocket keeps up to 20 file references or links on this Mac, without copying file contents. Removing a Pocket item releases its reference and leaves the original file in place. Disk history keeps local capacity readings and totals for watched folders for up to eight days. Track information and a small artwork image can be stored locally for the player and widgets. A picture you choose for the notch background is copied, blurred and kept only on this Mac."),
        ("Retention and contact", "CoreWidgets has no account, tracking SDK or advertising. Clipboard history is off until you turn it on, stays in memory and clears when you quit. If you turn on finished downloads, the app looks at file names and sizes in your Downloads folder. If you turn on volume and brightness keys, it handles only those keys; it does not read what you type. Starting the free trial or activating a code sends a one-way hash that identifies this Mac, and the code, to ckesid.gr. Checking for updates, which you can turn off in Settings, asks ckesid.gr for the latest version and sends nothing about you or your Mac’s contents. Messages from Christos, which you can turn off in Settings, are read from ckesid.gr once a day in the same way. Opening What’s Next reads the current vote from ckesid.gr. If you vote, your choice and a random number made for that round are sent, so that each Mac counts once. If you write an idea, its text is sent and deleted after 12 months. Spotify covers are loaded from Spotify. Preferences and snapshots stay in its local containers until replaced or removed. Emailing support sends the content you choose to Christos Kesidis through your mail provider. Support mail is kept only as needed to answer the request. For a privacy question or a request to delete support correspondence, write to c.kesid@icloud.com.")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Privacy Policy").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(sections, id: \.0) { section in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(section.0).font(.headline).accessibilityAddTraits(.isHeader)
                            Text(section.1).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(22).frame(width: 454, height: min(495, (NSScreen.main?.visibleFrame.height ?? 750) - 120))
    }
}

struct CoreSettings: View {
    let model: CoreModel
    let quickPanel: QuickPanelController
    let desktopMusic: DesktopMusicController
    let lifecycle: CoreLifecycle
    @AppStorage(CoreLifecycle.keepInDockKey) private var keepsInDock = false
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var launcherHotKey = LauncherController.shared.hotKeyEnabled
    @State private var launcherFailed = LauncherController.shared.hotKeyFailed
    @State private var showsPrivacyPolicy = false

    var body: some View {
        TabView(selection: Binding(get: { quickPanel.settingsTab }, set: { quickPanel.settingsTab = $0 })) {
            generalSettings.tabItem { Label("General", systemImage: "gearshape") }.tag(CoreSettingsTab.general)
            PetSettings(pet: quickPanel.pet, finish: model.finish, notchEnabled: quickPanel.showsNotchTab, player: desktopMusic,
                        openFocus: { quickPanel.open(.calendar) })
                .tabItem { Label("Desk Pet", systemImage: "pawprint") }.tag(CoreSettingsTab.pet)
            ShortcutSettings(controller: quickPanel)
                .tabItem { Label("Shortcuts", systemImage: "square.grid.2x2") }.tag(CoreSettingsTab.shortcuts)
        }
        .tint(Finish.text)
        .frame(width: 500, height: min(682, (NSScreen.main?.visibleFrame.height ?? 800) - 100))
        .coreCursor()
        .onAppear {
            refreshLoginStatus()
            lifecycle.setSettingsVisible(true)
        }
        .onDisappear { lifecycle.setSettingsVisible(false) }
        .onChange(of: keepsInDock) { lifecycle.refreshDockPresence() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLoginStatus()
        }
    }

    private var generalSettings: some View {
        Form {
            if ProStore.free, ProStore.forced == nil {
                Section("CoreWidgets") {
                    Text("Every feature is free on every Mac. No code, no trial, no account.")
                        .font(.caption).foregroundStyle(Finish.secondary)
                }
            } else {
            Section("CoreWidgets Pro") {
                let store = ProStore.shared
                LabeledContent(store.ownsPro ? "Unlocked" : store.trialDaysLeft.map(ProCopy.daysLeft) ?? "Free version") {
                    Button(store.ownsPro ? "Details" : store.canStartTrial ? "Try Pro Free…" : "Unlock Pro…") { ProWindow.show() }
                        .accessibilityIdentifier("settings-pro")
                }
                Text(store.ownsPro ? "Every feature is available. Thank you for supporting CoreWidgets."
                     : store.trialActive ? "Every Pro feature is on during your trial. Nothing is charged automatically."
                     : store.canStartTrial ? "Try the Desktop Bar, Studio and Sleeve players, layouts, focus cycles, Pocket, all pets, CPU, GPU, Calendar and cleanup free for 7 days."
                     : "A single purchase adds the Desktop Bar, Studio and Sleeve players, layouts, focus cycles, Pocket, all pets, CPU, GPU, Calendar and cleanup.")
                    .font(.caption).foregroundStyle(Finish.secondary)
            }
            }
            Section("Launcher") {
                Toggle("Open with ⌥Space", isOn: Binding(get: { launcherHotKey }, set: { value in
                    launcherHotKey = value
                    LauncherController.shared.setHotKeyEnabled(value)
                    launcherFailed = LauncherController.shared.hotKeyFailed
                }))
                .accessibilityIdentifier("settings-launcher-hotkey")
                if launcherFailed {
                    Text("Another app already uses ⌥Space. The Launcher still opens from the menu bar.").font(.caption).foregroundStyle(Finish.secondary)
                }
                Toggle("Clipboard history", isOn: Binding(get: { ClipboardHistory.shared.enabled }, set: ClipboardHistory.shared.setEnabled))
                    .accessibilityIdentifier("settings-clipboard")
            }
            Section("Notch") {
                Toggle("Volume and brightness keys", isOn: Binding(get: { NotchControls.shared.wanted }, set: NotchControls.shared.setWanted))
                    .accessibilityIdentifier("settings-notch-controls")
                Text("Shows the change in the notch instead of the macOS overlay. Works on Macs with a notch.")
                    .font(.caption).foregroundStyle(Finish.secondary)
                if NotchControls.shared.needsAccess {
                    LabeledContent("Accessibility access required") {
                        Button("Open Settings") { model.services.openPrivacy("Accessibility") }
                    }
                }
                Toggle("Finished downloads", isOn: Binding(get: { DownloadWatcher.shared.enabled }, set: DownloadWatcher.shared.setEnabled))
                    .accessibilityIdentifier("settings-downloads")
                Toggle("Headphones and battery", isOn: Binding(get: { HeadphonesWatcher.shared.enabled }, set: HeadphonesWatcher.shared.setEnabled))
                    .accessibilityIdentifier("settings-headphones")
                Text("Says when AirPods or other Bluetooth headphones connect, with their battery. macOS asks for Bluetooth access once.")
                    .font(.caption).foregroundStyle(Finish.secondary)
                Toggle("Meeting countdown", isOn: Binding(get: { MeetingWatch.shared.enabled }, set: MeetingWatch.shared.setEnabled))
                    .accessibilityIdentifier("settings-meetings")
                Text("Counts down the last 10 minutes before a Zoom, Meet, Teams or Webex event, with a Join button. Uses the calendars on this Mac.")
                    .font(.caption).foregroundStyle(Finish.secondary)
                if MeetingWatch.shared.enabled {
                    switch model.services.agendaAccess {
                    case .ready: EmptyView()
                    case .denied: LabeledContent("Calendar access is off") { Button("Open Settings") { model.services.openPrivacy("Calendars") } }
                    case .needsConsent, .unavailable:
                        LabeledContent("Calendar not connected") {
                            Button("Allow Calendar Access", action: model.services.requestAgenda).disabled(model.services.agendaBusy)
                        }
                    }
                }
                Toggle("Messages from Christos", isOn: Binding(get: { OwnerNews.shared.enabled }, set: OwnerNews.shared.setEnabled))
                    .accessibilityIdentifier("settings-owner-news")
                Text("Short news about CoreWidgets, such as a new vote. At most one a month.")
                    .font(.caption).foregroundStyle(Finish.secondary)
                Toggle("Sound when a timer ends", isOn: Binding(get: { TimerAlert.playsSound }, set: TimerAlert.setPlaysSound))
                    .accessibilityIdentifier("settings-timer-sound")
            }
            Section("Startup") {
                Toggle("Open at Login", isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: setLaunchAtLogin
                ))
                .accessibilityIdentifier("settings-login")
                Text("Start with the notch when you sign in. Live Music also appears if enabled.")
                    .font(.caption).foregroundStyle(Finish.secondary)
                if loginStatus == .requiresApproval {
                    LabeledContent("Approval required") {
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(Finish.secondary)
                }
            }
            Section("Appearance") {
                Picker("App appearance", selection: Binding(get: { model.appearance }, set: { value in
                    UserDefaults.standard.set(value.rawValue, forKey: "core-appearance")
                    model.setAppearance(value)
                })) { ForEach(CoreAppearance.allCases) { Text($0.title).tag($0) } }
                    .accessibilityIdentifier("settings-appearance")
                Picker("Instrument finish", selection: Binding(get: { model.finish }, set: model.setFinish)) {
                    ForEach(CoreFinish.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("settings-finish")
            }
            Section("Dock") {
                Toggle("Keep in Dock after closing", isOn: $keepsInDock)
                    .accessibilityIdentifier("settings-keep-in-dock")
            }
            Section("Your desk") {
                Button("Open My Desk") { quickPanel.open(.overview) }
                Text("Select an item in My Desk to change its size, position or behavior. Add something new from the Library.")
                    .font(.caption).foregroundStyle(Finish.secondary)
                Text("Live Music stays on the desktop when you quit CoreWidgets. Use × on the player or My Desk to remove it.")
                    .font(.caption).foregroundStyle(Finish.secondary)
            }
            Section("Updates") {
                let updater = AppUpdater.shared
                LabeledContent("Version \(AppUpdater.version)") {
                    Button(updater.menuTitle) { updater.check() }.accessibilityIdentifier("settings-update")
                }
                Toggle("Check for updates every day", isOn: Binding(get: { updater.checksDaily }, set: updater.setChecksDaily))
                    .accessibilityIdentifier("settings-update-daily")
                Toggle("Install updates when CoreWidgets quits", isOn: Binding(get: { updater.installsAutomatically }, set: updater.setInstallsAutomatically))
                    .disabled(!updater.checksDaily)
                    .accessibilityIdentifier("settings-update-install")
            }
            Section("Support") {
                Button("Privacy Policy") { showsPrivacyPolicy = true }
                    .accessibilityIdentifier("settings-privacy-policy")
                Link("Email support", destination: URL(string: "mailto:c.kesid@icloud.com")!)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showsPrivacyPolicy) { CorePrivacyPolicy() }
    }

    private func refreshLoginStatus() {
        loginStatus = SMAppService.mainApp.status
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        loginError = nil
        defer { refreshLoginStatus() }
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            if service.status != .requiresApproval || !enabled { loginError = error.localizedDescription }
        }
    }
}

#endif
