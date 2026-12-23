import AppKit
import SwiftUI

struct Dashboard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("core-appearance") private var appearance: CoreAppearance = .system
    @Environment(\.openSettings) private var openSettings
    @AppStorage(DeskLesson.readEditionKey) private var readEdition = 0
    @State private var deskEditing = false
    @State private var selectedSurface: DeskSurface = .music
    @State private var history = DeskEditHistory()
    @State private var adding: DeskLibraryItem?
    @State private var setupMessage: String?
    @Environment(\.scenePhase) private var scenePhase
    let model: CoreModel
    let quickPanel: QuickPanelController
    let desktopMusic: DesktopMusicController

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Finish.line).frame(width: 1)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: model.module == .overview ? 18 : 22) {
                        header
                        if model.deskPage == .layouts {
                            layouts
                        } else if model.deskPage == .library && model.module == .overview {
                            DeskLibraryView(model: model, panel: quickPanel, player: desktopMusic,
                                            choose: { adding = $0 }, edit: { surface in
                                selectedSurface = surface
                                deskEditing = true
                                model.select(.overview)
                            }, open: select)
                        } else {
                        switch model.module {
                        case .overview: overview
                        case .audio: audio
                        case .power: power
                        case .network: network
                        case .storage: storage
                        case .music: music
                        case .calendar:
                            FocusDesk(model: model)
                            Panel { CalendarTile(services: model.services, compact: false) }
                        case .cpu, .gpu: performance
                        case .cleanup: CacheCleanupView(cleanup: model.cacheCleanup)
                        case .weather: Panel { WeatherTile(weather: model.weather, compact: false) }
                        case .reminders: Panel { RemindersTile(reminders: model.reminders, compact: false) }
                        case .timer:
                            Panel { TimerTile(model: model, compact: false) }
                            FocusDesk(model: model)
                        case .assistant: Panel { AssistantTile(assistant: model.assistant, compact: false) }
                        case .month: Panel { MonthTile(compact: false) }
                        case .days: Panel { DaysLeftTile(compact: false) }
                        case .ideas: Panel { IdeasTile(compact: false) }
                        }
                        }
                    }
                    .frame(maxWidth: 960)
                    .padding(.horizontal, 32)
                    .padding(.top, model.module == .overview ? 24 : 34)
                    .padding(.bottom, model.module == .overview ? 15 : 24)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .id(model.deskPage.rawValue + model.module.rawValue)
                .defaultScrollAnchor(.top)
                footer
            }
        }
        .background(Finish.base)
        .foregroundStyle(Finish.text)
        .environment(\.coreFinish, model.finish)
        .sheet(item: Binding(get: { model.dashboardSheet }, set: { model.dashboardSheet = $0 })) { sheet in
            switch sheet {
            case .setup:
                DeskSetupView(model: model, panel: quickPanel, history: history) { starter in
                    setupMessage = starter.title + " desk applied."
                    selectedSurface = starter == .music ? .music : .bar
                    deskEditing = true
                    model.select(.overview)
                }
            case .welcome:
                WelcomeView(model: model, panel: quickPanel, history: history)
            case .discover:
                DiscoverSheet { lesson in
                    switch lesson {
                    case .desk:
                        model.dashboardSheet = nil
                        select(.overview)
                    case .layouts: model.dashboardSheet = .layouts
                    case .sessions: model.dashboardSheet = .sessions
                    case .bar: model.dashboardSheet = .bar
                    case .widgets:
                        model.publish(forceReload: true, forceWrite: true)
                        model.dashboardSheet = nil
                        select(.overview)
                    case .music, .storage:
                        model.dashboardSheet = nil
                        select(lesson == .music ? .music : .storage)
                    case .pet:
                        model.dashboardSheet = nil
                        quickPanel.settingsTab = .pet
                        openSettings()
                    }
                }.onAppear { readEdition = 48 }
                .environment(\.coreFinish, model.finish)
            case .layouts:
                DeskLayoutsView(model: model, panel: quickPanel, history: history)
            case .bar:
                DesktopBarSettings(bar: quickPanel.desktopBar).environment(\.coreFinish, model.finish)
            case .sessions:
                DeskSessionSheet(model: model, panel: quickPanel) { id in
                    model.dashboardSheet = nil
                    quickPanel.shortcutSettingsScene = id
                    quickPanel.settingsTab = .shortcuts
                    openSettings()
                }.environment(\.coreFinish, model.finish)
            }
        }
        .sheet(item: $adding) { item in
            DeskAddSheet(item: item, model: model, panel: quickPanel, player: desktopMusic, history: history) { surface in
                selectedSurface = surface
                deskEditing = true
                model.select(.overview)
            }
        }
        .preferredColorScheme(appearance.scheme)
        .onChange(of: appearance, initial: true) { _, option in model.setAppearance(option) }
        .onAppear {
            if quickPanel.setupProgress.shouldOffer, model.dashboardSheet == nil { model.dashboardSheet = .welcome }
        }
    }

    private var music: some View {
        VStack(alignment: .leading, spacing: 18) {
            studio
            Panel {
                MusicPersonalization(services: model.services, player: desktopMusic, onEdit: quickPanel.takeManualControl)
            }
            HStack {
                Button("Arrange on My Desk") { selectedSurface = .music; deskEditing = true; model.select(.overview) }
                    .buttonStyle(ControlButton())
                Button("Edit notch") { selectedSurface = .notch; deskEditing = true; model.select(.overview) }
                    .buttonStyle(ControlButton())
                Spacer()
                if model.services.musicAccess == .connected {
                    Button("Disconnect", action: model.services.disconnectMusic).buttonStyle(ControlButton())
                }
            }
        }
    }

    private var studio: some View {
        StudioConsole(model: model)
    }

    private var performance: some View {
        let reading = model.reading(model.module)
        let trace = model.activityTraces[model.module] ?? ActivityTrace()
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 24) {
                Dial(module: model.module, reading: reading, size: 128, graphite: true)
                VStack(alignment: .leading, spacing: 7) {
                    Text(reading.detail)
                        .font(.system(size: 24, weight: .semibold)).tracking(-0.8)
                        .accessibilityLabel(reading.detail)
                        .accessibilityIdentifier("performance-reading")
                    if reading.fraction != nil {
                        Text("Current utilization").foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .modifier(StudioChassis())
            Panel {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        SectionLabel(title: "Activity history")
                        Spacer()
                        Text("Last minute").font(.caption).foregroundStyle(Finish.secondary)
                    }
                    ActivityPlot(trace: trace).frame(height: 125)
                    Divider()
                    HStack(spacing: 24) {
                        statistic("Average", value: trace.average)
                        statistic("Peak", value: trace.peak)
                    }
                }
            }
        }
    }

    private func statistic(_ title: String, value: Double?) -> some View {
        HStack {
            Text(title).foregroundStyle(Finish.secondary)
            Text(value.map { "\(Measures.percent($0))%" } ?? "—").monospacedDigit().fontWeight(.semibold)
        }
    }

    private func select(_ module: Module) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { model.select(module) }
    }

    private func show(_ page: DeskPage) {
        model.select(.overview)
        model.deskPage = page
        deskEditing = false
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                CoreMark()
                Text("CoreWidgets").font(.system(size: 14, weight: .semibold))
            }.padding(.leading, 8).padding(.bottom, 24)
                .accessibilityElement(children: .ignore).accessibilityLabel("CoreWidgets")
            ForEach(DeskPage.allCases, id: \.self) { page in
                SidebarItem(title: page.title, icon: page.icon,
                            identifier: page == .desk ? "module-overview" : "sidebar-" + page.rawValue,
                            selected: model.deskPage == page) { show(page) }
            }
            Spacer()
            if let message = OwnerNews.shared.message { OwnerMessageCard(message: message) }
            Button { LauncherController.shared.show() } label: {
                HStack {
                    Label("Launcher", systemImage: "magnifyingglass").font(.system(size: 13, weight: .medium)).fixedSize()
                    Spacer(minLength: 4)
                    if LauncherController.shared.hotKeyEnabled, !LauncherController.shared.hotKeyFailed {
                        Text("⌥Space").font(.system(size: 10)).fixedSize().foregroundStyle(Finish.secondary)
                    }
                }.padding(.vertical, 7).padding(.horizontal, 10).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("dashboard-launcher")
            Button { select(.ideas) } label: {
                Label("Vote for what’s next", systemImage: "hand.thumbsup").lineLimit(1).minimumScaleFactor(0.85)
                    .font(.system(size: 13, weight: .medium)).padding(.vertical, 7).padding(.horizontal, 10)
            }.buttonStyle(.plain).accessibilityIdentifier("dashboard-ideas")
            Button { model.dashboardSheet = .discover } label: {
                Label("Help & tips", systemImage: "questionmark.circle")
                    .font(.system(size: 13, weight: .medium)).padding(.vertical, 7).padding(.horizontal, 10)
            }.buttonStyle(.plain).accessibilityIdentifier("dashboard-discover")
            Button { quickPanel.settingsTab = .general; openSettings() } label: {
                Label("Settings", systemImage: "gearshape")
                    .font(.system(size: 13, weight: .medium)).padding(.vertical, 7).padding(.horizontal, 10)
            }.buttonStyle(.plain).accessibilityIdentifier("dashboard-settings")
        }.padding(.horizontal, 14).padding(.top, 52).padding(.bottom, 22)
            .frame(width: 184).background(Finish.rail)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 13) {
            if model.deskPage == .library && model.module != .overview {
                Button { show(.library) } label: { Label("Library", systemImage: "chevron.left") }
                    .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Finish.secondary)
                    .accessibilityIdentifier("library-back")
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(model.deskPage == .library && model.module != .overview ? model.module.panelTitle : model.deskPage.title)
                        .font(.system(size: 34, weight: .semibold)).tracking(-1.2)
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("section-title")
                    if model.module == .overview {
                        Text(model.deskPage == .desk ? "A space that feels like you." : model.deskPage == .library ? "Find your favorites. Make room for them." : "Your favorite setups, ready when you are.")
                            .font(.system(size: 13)).foregroundStyle(Finish.secondary)
                    }
                }
                Spacer()
                if model.deskPage == .desk {
                    if deskEditing {
                        Button("Done") { deskEditing = false }.buttonStyle(ControlButton(prominent: true))
                            .accessibilityIdentifier("desk-edit")
                    } else {
                        Button { show(.library) } label: { Label("Add to my desk", systemImage: "plus") }
                            .buttonStyle(ControlButton(prominent: true)).accessibilityIdentifier("desk-add")
                    }
                    Menu {
                        Menu("Window size") {
                            Button("Compact") { DeskWindowPlacement.resize(CGSize(width: 900, height: 650)) }
                            Button("Regular") { DeskWindowPlacement.resize(CGSize(width: 1080, height: 760)) }
                            Button("Large") { DeskWindowPlacement.resize(CGSize(width: 1300, height: 900)) }
                        }
                        Button("Save this desk…") { show(.layouts) }
                        Button("Choose a desk setup…") { model.dashboardSheet = .setup }
                        Button("Open Pocket") { quickPanel.showPocket() }
                        Button("Refresh readings") { Task { await model.refresh() } }
                    } label: { Image(systemName: "ellipsis").frame(width: 22, height: 20) }
                        .menuIndicator(.hidden).fixedSize().accessibilityLabel("Desk options").accessibilityIdentifier("desk-options")
                } else if model.module != .overview {
                    Button { Task { await model.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .buttonStyle(ControlButton())
                }
            }
        }.padding(.bottom, 4)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if let time = model.lastUpdate {
                Text("Updated")
                Text(time, style: .time).monospacedDigit()
            } else {
                Text("Reading instruments…")
            }
            Spacer()
            Label("On-device", systemImage: "lock")
        }
        .font(.system(size: 11))
        .foregroundStyle(Finish.secondary)
        .padding(.vertical, 10)
        .padding(.horizontal, 32)
        .background(Finish.base)
        .overlay(alignment: .top) { Rectangle().fill(Finish.line).frame(height: 1) }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 14) {
        if let setupMessage {
            HStack {
                Label(setupMessage, systemImage: "checkmark.circle").font(.system(size: 12))
                Spacer()
                Button("Undo") { history.restore(quickPanel, undoing: true); self.setupMessage = nil }
                    .disabled(!history.canUndo).accessibilityIdentifier("desk-starter-undo")
                Button { self.setupMessage = nil } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Dismiss setup message")
            }.buttonStyle(ControlButton(small: true)).padding(12).background(Finish.surface, in: RoundedRectangle(cornerRadius: 11))
        }
        if !deskEditing {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Start with a feeling.").font(.system(size: 14, weight: .medium))
                    Text("Music, Work or Minimal. Preview a whole desk before you apply it.").font(.system(size: 12)).foregroundStyle(Finish.secondary)
                }
                Spacer()
                Button("Choose a setup") { model.dashboardSheet = .setup }.buttonStyle(ControlButton())
                    .accessibilityIdentifier("desk-open-setup")
            }.padding(15).background(Finish.surface, in: RoundedRectangle(cornerRadius: 12))
        }
        MyDeskView(model: model, panel: quickPanel, player: desktopMusic, history: history,
                   editing: $deskEditing, surface: $selectedSurface, add: { show(.library) })
        }
    }

    private var layouts: some View {
        VStack(alignment: .leading, spacing: 22) {
            DeskLayoutsView(model: model, panel: quickPanel, embedded: true, history: history)
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Desk sessions").font(.system(size: 15, weight: .semibold))
                    Text("Use a layout for a focused stretch of your day.").font(.system(size: 12)).foregroundStyle(Finish.secondary)
                }
                Spacer()
                Button("Set up a session") { model.dashboardSheet = .sessions }.buttonStyle(ControlButton())
                    .accessibilityIdentifier("overview-desk-sessions")
            }.padding(18).background(Finish.surface, in: RoundedRectangle(cornerRadius: 13))
            SmartLayoutsView(model: model, panel: quickPanel)
        }
    }

    private func instrument(_ module: Module, reading: InstrumentReading? = nil,
                            change: ((Double) -> Void)? = nil) -> some View {
        let current = reading ?? model.reading(module)
        return VStack(spacing: 12) {
            Dial(module: module, reading: current, size: 206, change: change)
            if module == .network {
                Text(current.value).font(.system(size: 25, weight: .semibold)).tracking(-0.7)
            }
            Text(current.detail).font(.system(size: 13, weight: .medium)).foregroundStyle(Finish.secondary)
                .multilineTextAlignment(.center).lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 250)
    }

    private var audio: some View {
        HStack(alignment: .top, spacing: 16) {
            audioInstrument
            VStack(spacing: 16) {
                Panel {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionLabel(title: "Output device")
                        if model.audio.outputs.isEmpty {
                            Text("No output devices available").foregroundStyle(Finish.secondary)
                        } else {
                            Picker("Output device", selection: Binding(
                                get: { model.audio.current ?? 0 }, set: model.selectOutput
                            )) {
                                if model.audio.device == nil { Text("Unavailable").tag(UInt32(0)) }
                                ForEach(model.audio.outputs) { Text($0.name).tag($0.id) }
                            }
                            .labelsHidden().accessibilityLabel("Output device")
                            .disabled(!model.audio.canSwitch)
                        }
                        Divider()
                        DetailRow(title: "Volume", value: model.audio.adjustable ? "Adjustable" : "Device-managed")
                        HStack(spacing: 10) {
                            DetailRow(title: "Mute", value: model.audio.muted.map { $0 ? "On" : "Off" } ?? "Unavailable")
                            Button {
                                model.toggleMute()
                            } label: {
                                Image(systemName: model.audio.muted == true ? "speaker.wave.2" : "speaker.slash")
                            }
                            .accessibilityLabel(model.audio.muted == true ? "Unmute output" : "Mute output")
                            .help(model.audio.muted == true ? "Unmute output" : "Mute output")
                            .buttonStyle(ControlButton(prominent: model.audio.muted == true))
                            .disabled(!model.audio.muteAdjustable)
                        }
                    }
                }
                Panel {
                    VStack(alignment: .leading, spacing: 11) {
                        SectionLabel(title: "Device preset")
                        Text("Save the current volume and mute state for this output.")
                            .font(.system(size: 12)).foregroundStyle(Finish.secondary)
                        HStack(spacing: 8) {
                            Button("Save preset") { model.savePreset() }
                                .buttonStyle(ControlButton(prominent: true))
                                .disabled(model.audio.device == nil || model.audio.volume == nil)
                            Button("Recall") { model.recallPreset() }
                                .buttonStyle(ControlButton())
                                .disabled(!model.hasPreset || !model.audio.adjustable)
                        }
                        if let notice = model.audioNotice {
                            Text(notice).font(.system(size: 12)).foregroundStyle(Finish.secondary)
                        }
                    }
                }
            }
        }
    }

    private var audioInstrument: some View {
        let volume = Binding<Double>(get: { model.displayVolume ?? 0 }, set: { model.setVolume($0) })
        let adjust: ((Double) -> Void)? = model.audio.adjustable ? { model.setVolume($0) } : nil
        return Panel {
            VStack(spacing: 12) {
                instrument(.audio, change: adjust)
                if model.audio.adjustable {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker").accessibilityHidden(true)
                        Slider(value: volume, in: 0...1, step: 0.01) { Text("Output volume") }
                            .labelsHidden().accessibilityLabel("Output volume").tint(Finish.text)
                        Image(systemName: "speaker.wave.3").accessibilityHidden(true)
                    }
                    .font(.system(size: 10)).foregroundStyle(Finish.secondary).frame(maxWidth: 248)
                }
            }
        }
    }

    private var power: some View {
        HStack(alignment: .top, spacing: 16) {
            Panel { instrument(.power) }
            Panel {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(title: "Battery")
                    DetailRow(title: "Power source", value: model.battery?.state ?? "Unavailable")
                    DetailRow(title: model.battery?.state == "Charging" ? "Time to full" : "Time remaining",
                              value: model.battery?.minutes.map { "\($0 / 60)h \($0 % 60)m" } ?? "Unavailable")
                    Divider()
                    DetailRow(title: "Charge cycles", value: model.battery?.cycles.map { "\($0)" } ?? "Unavailable")
                    DetailRow(title: "Capacity estimate", value: model.battery?.health.map { "\($0)%" } ?? "Unavailable")
                    DetailRow(title: "Condition", value: model.battery?.condition ?? "Unavailable")
                    Text("Capacity is estimated from nominal and design capacity when macOS exposes both.")
                        .font(.system(size: 12)).foregroundStyle(Finish.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var network: some View {
        VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                Panel { instrument(.network) }
                Panel {
                    VStack(alignment: .leading, spacing: 4) {
                        SectionLabel(title: "Connection").padding(.bottom, 6)
                        DetailRow(title: "Transport", value: model.route?.transport ?? "Checking")
                        DetailRow(title: "Interface", value: model.route?.interface ?? "Unavailable")
                        if model.route?.wifi == true {
                            Divider().padding(.vertical, 4)
                            DetailRow(title: "Channel", value: model.wifi?.channel.map { "\($0)" } ?? "Unavailable")
                            DetailRow(title: "Signal", value: model.wifi?.rssi.map { "\($0) dBm" } ?? "Unavailable")
                            DetailRow(title: "Noise", value: model.wifi?.noise.map { "\($0) dBm" } ?? "Unavailable")
                            DetailRow(title: "Link rate", value: model.wifi?.linkRate.map { "\($0.formatted(.number.precision(.fractionLength(0)))) Mbps" } ?? "Unavailable")
                        }
                    }
                }
            }
            Panel {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 16) {
                        SectionLabel(title: "Interface activity")
                        Spacer()
                        trafficLegend(speed: model.traffic.last?.down, upload: false)
                        trafficLegend(speed: model.traffic.last?.up, upload: true)
                    }
                    TrafficGraph(points: model.traffic)
                    Text(model.route?.interface == nil ? "Activity requires a single identifiable active interface." :
                            "Last 45 samples · includes other apps on this interface.")
                        .font(.system(size: 11)).foregroundStyle(Finish.secondary)
                }
            }
        }
    }

    private func trafficLegend(speed: Double?, upload: Bool) -> some View {
        let value = Measures.speed(speed)
        return Label(value, systemImage: upload ? "arrow.up" : "arrow.down")
            .font(.system(size: 12, weight: .medium)).monospacedDigit()
            .foregroundStyle(upload ? Finish.secondary : Finish.text)
            .accessibilityLabel("\(upload ? "Upload" : "Download"), \(value)")
    }

    private var storage: some View {
        VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                Panel {
                    let capacity = model.volume?.capacity
                    instrument(.storage, reading: .init(
                        value: capacity.map { "\(Measures.percent($0.fraction))%" } ?? "—",
                        detail: model.volume.map { "\($0.title) · Used" } ?? "Capacity unavailable",
                        fraction: capacity?.fraction, notes: []
                    ))
                }
                Panel {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(title: "Local volumes")
                        if let volume = model.volume {
                            Picker("Volume", selection: Binding(get: { volume.url }, set: model.selectVolume)) {
                                ForEach(model.volumes) { Text($0.title).tag($0.url) }
                            }
                            .labelsHidden()
                            .accessibilityLabel("Volume")
                            Divider()
                            CapacityStrip(fraction: volume.capacity.fraction)
                                .frame(height: 13).padding(.vertical, 3)
                            DetailRow(title: "Capacity", value: Measures.bytes(volume.capacity.total))
                            DetailRow(title: "Used", value: Measures.bytes(volume.capacity.used))
                            DetailRow(title: "Available", value: Measures.bytes(volume.capacity.free))
                        } else {
                            Text("No readable volume capacity").foregroundStyle(Finish.secondary)
                        }
                        Text("APFS volumes can share space. Finder may include reclaimable space.")
                            .font(.system(size: 12)).foregroundStyle(Finish.secondary)
                    }
                }
            }
            StorageChangesView(history: model.storageHistory, volume: model.volume)
            Panel {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        SectionLabel(title: "Folder breakdown")
                        Spacer()
                        if model.scanning {
                            ProgressView().controlSize(.small)
                            Button("Cancel") { model.cancelScan() }.buttonStyle(ControlButton())
                        } else {
                            Button { model.chooseFolder() } label: { Label("Choose folder", systemImage: "folder") }
                                .buttonStyle(ControlButton(prominent: true))
                        }
                    }
                    if let folder = model.folder {
                        DetailRow(title: folder.name, value: "\(folder.files) files · \(Measures.bytes(folder.total))")
                        ForEach(folder.counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }, id: \.key) { name, size in
                            HStack {
                                Text(name).frame(width: 145, alignment: .leading)
                                ProgressView(value: Double(size), total: Double(max(1, folder.total))).tint(Finish.text)
                                    .accessibilityHidden(true)
                                Text(Measures.bytes(size)).monospacedDigit().frame(width: 96, alignment: .trailing)
                            }.font(.system(size: 12))
                        }
                        if folder.reachedLimit || folder.skipped > 0 {
                            Text(folder.reachedLimit ?
                                 "Partial scan · 100,000 entry limit reached · \(folder.skipped) unreadable" :
                                 "Partial scan · \(folder.skipped) unreadable entries")
                                .foregroundStyle(Finish.text).font(.system(size: 12))
                        }
                    }
                    Text(model.storageNotice ?? "Read-only. Excludes hidden files, package contents and symbolic links.")
                        .font(.system(size: 12)).foregroundStyle(Finish.secondary)
                }
            }
        }
    }
}

private struct SidebarItem: View {
    @Environment(\.coreFinish) private var finish
    let title: String
    let icon: String
    let identifier: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    init(title: String, icon: String, identifier: String, selected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.identifier = identifier
        self.selected = selected
        self.action = action
    }
    init(module: Module, selected: Bool, action: @escaping () -> Void) {
        self.init(title: module.title, icon: module.icon, identifier: "module-" + module.rawValue, selected: selected, action: action)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .frame(width: 17)
                    .foregroundStyle(selected ? finish.activeInk : Finish.text)
                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .foregroundStyle(selected ? finish.activeInk : Finish.text)
            .background(selected ? finish.activeFill : hovering ? Finish.surface : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

private struct OverviewCard: View {
    let module: Module
    let reading: InstrumentReading
    let action: () -> Void
    @State private var hovering = false

    private var readingSize: CGFloat {
        switch module {
        case .music: 23
        case .network, .calendar, .cleanup: 31
        default: 32
        }
    }

    var body: some View {
        Button(action: action) {
            Panel(padding: 14, lifted: hovering) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(module.panelTitle, systemImage: module.icon).font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Finish.secondary)
                            .accessibilityHidden(true)
                    }
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(reading.value)
                                .font(.system(size: readingSize, weight: .medium))
                                .tracking(module == .music ? -0.55 : -1.5)
                                .monospacedDigit()
                                .lineLimit(module == .music ? 2 : 1)
                                .minimumScaleFactor(0.55)
                            Text(reading.detail)
                                .font(.system(size: 12)).foregroundStyle(Finish.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Dial(module: module, reading: reading, size: 61, compact: true)
                    }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 19))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("overview-dial-\(module.rawValue)")
    }
}

private struct StudioChassis: ViewModifier {
    @Environment(\.coreFinish) private var finish
    func body(content: Content) -> some View {
        let outline = RoundedRectangle(cornerRadius: 20, style: .continuous)
        content
            .padding(21)
            .foregroundStyle(.white)
            .background {
                ZStack {
                    outline.fill(.black)
                    outline.fill(LinearGradient(stops: [
                        .init(color: finish.chassis, location: 0),
                        .init(color: finish.chassis.opacity(0.92), location: 0.48),
                        .init(color: Color(white: 0.058), location: 1)
                    ], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay { outline.strokeBorder(LinearGradient(colors: [.white.opacity(0.32), .black.opacity(0.6)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing)) }
            .environment(\.colorScheme, .dark)
    }
}

private struct StudioConsole: View {
    @Environment(\.coreFinish) private var finish
    let model: CoreModel
    @State private var visible = false

    var body: some View {
        HStack(spacing: 19) {
            source
            Rectangle().fill(.white.opacity(0.13)).frame(width: 1, height: 90)
            output
        }
        .modifier(StudioChassis())
        .background { MusicWindowVisibility(visible: $visible).accessibilityHidden(true) }
        .onDisappear { visible = false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("studio-console")
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 7) {
                CKesidMark().fill(finish.signal).frame(width: 16, height: 13)
                Text("MUSIC + SOUND").foregroundStyle(finish.metal).font(.system(size: 10, weight: .semibold)).tracking(1.5)
                Spacer()
                MusicSourceMenu(services: model.services).labelsHidden().fixedSize().controlSize(.small)
                MusicActionMenu(services: model.services)
            }
            .foregroundStyle(.secondary)
            if model.services.musicAccess == .connected, model.services.playback.title != nil {
                MusicTile(services: model.services, graphite: true, studio: true, surface: .notch, visible: visible)
            } else {
                HStack(spacing: 15) {
                    SpeakerGrille().frame(width: 77, height: 77).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Listening room").font(.system(size: 26, weight: .semibold)).tracking(-1)
                        if model.services.musicAccess == .connected {
                            Button {
                                model.services.command(.toggle)
                            } label: {
                                Label("Play in \(model.services.musicSource.title)", systemImage: "play.fill")
                            }
                            .buttonStyle(ControlButton(prominent: true, small: true)).disabled(model.services.musicBusy)
                            if let notice = model.services.musicNotice { Text(notice).font(.caption) }
                        } else {
                            MusicTile(services: model.services, graphite: true, surface: .notch, visible: visible)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var output: some View {
        let change: ((Double) -> Void)? = model.audio.adjustable ? { model.setVolume($0) } : nil
        return VStack(spacing: 6) {
            Dial(module: .audio, reading: model.reading(.audio), size: 102, graphite: true, change: change)
            Text(model.audio.device?.name ?? "Output unavailable")
                .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).help(model.audio.device?.name ?? "")
        }
        .frame(width: 135)
    }

}

private struct WorkSceneConsole: View {
    @Environment(\.coreFinish) private var finish
    let model: CoreModel
    private var services: PanelServices { model.services }

    var body: some View {
        let boundaries = services.workAgenda.flatMap { [$0.start.addingTimeInterval(-300), $0.start, $0.end] }
        TimelineView(.explicit(([Date.now] + boundaries).sorted())) { context in
            let now = context.date
            let event = AgendaEvent.onDesk(services.workAgenda, at: now)
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 7) {
                        CKesidMark().fill(finish.signal).frame(width: 16, height: 13)
                        Text(event.map { $0.start <= now ? "IN PROGRESS" : "UP NEXT" } ?? "WORK")
                            .font(.system(size: 10, weight: .semibold)).tracking(1.3).foregroundStyle(finish.metal)
                    }
                    Text(event?.title ?? (services.agendaAccess == .ready ? "Room to focus" : "Your workday"))
                        .font(.system(size: 27, weight: .semibold)).tracking(-1)
                        .lineLimit(2).accessibilityIdentifier("scene-work-title")
                    if let event {
                        Text("\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))")
                            .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                        HStack(spacing: 9) {
                            if event.start > now, model.focusCycle.progress == nil {
                                Button("Focus until \(event.start.formatted(date: .omitted, time: .shortened))") {
                                    model.startFocus(until: event.start)
                                }
                                .buttonStyle(ControlButton(prominent: true, small: true))
                                .accessibilityIdentifier("scene-focus-until-event")
                            }
                            if let url = event.meetingURL, event.start.timeIntervalSince(now) <= 300 {
                                Link(destination: url) { Label("Join", systemImage: "video.fill") }
                                    .buttonStyle(ControlButton(prominent: event.start <= now, small: true))
                                    .help("Open meeting on \(url.host ?? "")").accessibilityIdentifier("scene-join-event")
                            }
                        }
                    } else {
                        switch services.agendaAccess {
                        case .ready: Text("No more timed events today.").font(.subheadline).foregroundStyle(.secondary)
                        case .denied:
                            Button("Calendar access settings") { services.openPrivacy("Calendars") }
                                .buttonStyle(ControlButton(small: true))
                        case .needsConsent, .unavailable:
                            Button("Connect Calendar", action: services.requestAgenda)
                                .buttonStyle(ControlButton(small: true)).disabled(services.agendaBusy)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Divider().frame(height: 80)
                VStack(spacing: 8) {
                    Image(systemName: "timer").font(.system(size: 27, weight: .light)).foregroundStyle(finish.metal)
                    FocusDeskButton(model: model)
                }.frame(minWidth: 100)
            }
            .frame(maxWidth: .infinity, minHeight: 95)
            .modifier(StudioChassis())
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scene-work-console")
    }
}

private struct LaptopSceneConsole: View {
    @Environment(\.coreFinish) private var finish
    let model: CoreModel
    let openPower: () -> Void

    var body: some View {
        HStack(spacing: 18) {
            if model.battery?.percent != nil {
                Dial(module: .power, reading: model.reading(.power), size: 94, graphite: true)
            } else {
                Image(systemName: "powerplug").font(.system(size: 38, weight: .light))
                    .frame(width: 78).foregroundStyle(finish.metal)
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    CKesidMark().fill(finish.signal).frame(width: 16, height: 13)
                    Text("LAPTOP").font(.system(size: 10, weight: .semibold)).tracking(1.3).foregroundStyle(finish.metal)
                }
                Text(model.battery?.state ?? "Power")
                    .font(.system(size: 27, weight: .semibold)).tracking(-1).lineLimit(2)
                    .accessibilityIdentifier("scene-laptop-title")
                if let minutes = model.battery?.minutes {
                    Text("\(minutes / 60)h \(minutes % 60)m \(model.battery?.state == "Charging" ? "to full" : "remaining")")
                        .monospacedDigit().foregroundStyle(.secondary)
                } else if let cycles = model.battery?.cycles {
                    Text("\(cycles) charge cycles").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("Battery estimate unavailable").font(.subheadline).foregroundStyle(.secondary)
                }
                Button("Power details", action: openPower).buttonStyle(ControlButton(small: true))
            }
            Spacer()
            if let volume = model.volume {
                VStack(alignment: .trailing, spacing: 4) {
                    SectionLabel(title: "Available")
                    Text(Measures.bytes(volume.capacity.free)).font(.system(size: 20, weight: .medium)).monospacedDigit()
                    Text(volume.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: 130, alignment: .trailing)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 95)
        .modifier(StudioChassis())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scene-laptop-console")
    }
}

private struct ActivityPlot: View {
    @Environment(\.coreFinish) private var finish
    let trace: ActivityTrace

    var body: some View {
        HStack(spacing: 8) {
            Canvas { context, size in
                for ratio in [0.0, 0.5, 1.0] {
                    let y = 1 + (size.height - 2) * ratio
                    var rule = Path()
                    rule.move(to: CGPoint(x: 0, y: y))
                    rule.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(rule, with: .color(Finish.line), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
                guard let latest = trace.points.last?.date else { return }
                let locations = trace.points.map { point in
                    CGPoint(x: 3 + (1 - latest.timeIntervalSince(point.date) / 60) * (size.width - 6),
                            y: 3 + (1 - point.value) * (size.height - 6))
                }
                guard let first = locations.first, let last = locations.last else { return }
                var line = Path()
                line.move(to: first)
                for point in locations.dropFirst() { line.addLine(to: point) }
                var area = line
                area.addLine(to: CGPoint(x: last.x, y: size.height))
                area.addLine(to: CGPoint(x: first.x, y: size.height))
                area.closeSubpath()
                context.fill(area, with: .linearGradient(Gradient(colors: [Finish.text.opacity(0.22), .clear]),
                    startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
                context.stroke(line, with: .color(Finish.text), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                context.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)),
                             with: .color(finish.activeFill))
                context.stroke(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(Finish.text), lineWidth: 0.7)
            }
            VStack(alignment: .trailing) {
                Text("100%")
                Spacer()
                Text("50%")
                Spacer()
                Text("0%")
            }.font(.system(size: 10, design: .monospaced)).foregroundStyle(Finish.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Activity history")
        .accessibilityValue(trace.points.last.map { "Current utilization \(Measures.percent($0.value)) percent" } ?? "No samples")
    }
}

/// Static perforated metal, used in the deck while no cover is available.
private struct SpeakerGrille: View {
    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(white: 0.40), Color(white: 0.10), Color(white: 0.28)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let spacing: CGFloat = 4
                for row in -9...9 {
                    for column in -9...9 {
                        let x = CGFloat(column) * spacing + (row.isMultiple(of: 2) ? 0 : 2)
                        let y = CGFloat(row) * 3.5
                        if hypot(x, y) < size.width * 0.45 {
                            let hole = CGRect(x: center.x + x - 1, y: center.y + y - 1, width: 2, height: 2)
                            context.fill(Path(ellipseIn: hole.offsetBy(dx: 0, dy: 0.7)), with: .color(.white.opacity(0.22)))
                            context.fill(Path(ellipseIn: hole), with: .color(.black.opacity(0.87)))
                        }
                    }
                }
            }
            Circle().strokeBorder(.white.opacity(0.25))
        }
        .shadow(color: .black.opacity(0.55), radius: 4, y: 3)
    }
}

private struct CapacityStrip: View {
    @Environment(\.coreFinish) private var finish
    let fraction: Double
    var body: some View {
        GeometryReader { geometry in
            let shape = RoundedRectangle(cornerRadius: 3)
            ZStack(alignment: .leading) {
                shape.fill(Finish.line)
                Rectangle().fill(finish.activeFill).frame(width: geometry.size.width * Measures.clamp(fraction))
            }
            .mask {
                Canvas { context, size in
                    let segments = max(1, Int(size.width / 7))
                    let step = size.width / CGFloat(segments)
                    for index in 0..<segments {
                        let rect = CGRect(x: CGFloat(index) * step, y: 0, width: max(1, step - 2), height: size.height)
                        context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(.white))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A message from Christos in the sidebar, until it is closed.
struct OwnerMessageCard: View {
    let message: OwnerMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("From Christos").font(.system(size: 10, weight: .medium)).foregroundStyle(Finish.secondary)
                Spacer(minLength: 4)
                Button { OwnerNews.shared.dismiss() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Finish.secondary).accessibilityLabel("Close message").accessibilityIdentifier("owner-message-close")
            }
            Text(message.title).font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Text(message.text).font(.system(size: 11)).foregroundStyle(Finish.secondary).fixedSize(horizontal: false, vertical: true)
            if let link = message.link {
                Link("Open", destination: link).font(.system(size: 11, weight: .semibold)).accessibilityIdentifier("owner-message-open")
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Finish.text.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .padding(.bottom, 6)
    }
}
