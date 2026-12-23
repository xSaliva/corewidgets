import AppKit
import SwiftUI

enum DeskSurface: String, CaseIterable, Identifiable {
    case notch, music, bar, pet
    var id: Self { self }
    var title: String {
        switch self { case .notch: "Notch"; case .music: "Live Music"; case .bar: "Desktop Bar"; case .pet: "Desk Pet" }
    }
    var icon: String {
        switch self { case .notch: "macbook"; case .music: "opticaldisc"; case .bar: "dock.rectangle"; case .pet: "pawprint" }
    }
}

@MainActor @Observable final class DeskEditHistory {
    private var undo: [DeskCheckpoint] = []
    private var redo: [DeskCheckpoint] = []
    var canUndo: Bool { !undo.isEmpty }
    var canRedo: Bool { !redo.isEmpty }
    func perform(_ panel: QuickPanelController, _ action: () -> Void) {
        panel.takeManualControl()
        if let checkpoint = DeskCheckpoint(panel) {
            undo.append(checkpoint)
            undo = Array(undo.suffix(20)); redo.removeAll()
        }
        action()
    }
    func restore(_ panel: QuickPanelController, undoing: Bool) {
        panel.takeManualControl()
        guard let record = DeskCheckpoint(panel), let next = undoing ? undo.popLast() : redo.popLast() else { return }
        if undoing { redo.append(record) } else { undo.append(record) }
        next.restore(panel)
    }
}

struct MyDeskView: View {
    let model: CoreModel
    let panel: QuickPanelController
    let player: DesktopMusicController
    let history: DeskEditHistory
    @Binding var editing: Bool
    @Binding var surface: DeskSurface
    let add: () -> Void
    @Environment(\.openSettings) private var openSettings
    @State private var selectedDisplay: String?
    @State private var advanced = false
    @State private var showDials = false
    @State private var windowHeight: CGFloat = 760

    private var screen: NSScreen { NSScreen.screens.first { $0.companionID == selectedDisplay } ?? NSScreen.screens.first! }
    private var enabled: Bool { isEnabled(surface) }
    private var active: [DeskSurface] { DeskSurface.allCases.filter(isEnabled) }
    private var selection: Binding<Bool> {
        Binding(get: { enabled }, set: { value in change { setEnabled(value) } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if panel.smartNotice != nil { SmartLayoutNoticeView(panel: panel) }
            if editing {
                HStack(spacing: 10) {
                    Label("Editing " + surface.title, systemImage: surface.icon).font(.system(size: 14, weight: .medium))
                    Spacer()
                    Button { history.restore(panel, undoing: true) } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .disabled(!history.canUndo).keyboardShortcut("z", modifiers: .command).accessibilityLabel("Undo desk change")
                    Button { history.restore(panel, undoing: false) } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                        .disabled(!history.canRedo).keyboardShortcut("z", modifiers: [.command, .shift]).accessibilityLabel("Redo desk change")
                }.buttonStyle(ControlButton(small: true))
            }
            if editing {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        deskPreview(maximumHeight: 350).frame(minWidth: 360)
                        inspector.frame(width: 320)
                    }
                    VStack(alignment: .leading, spacing: 22) {
                        deskPreview(maximumHeight: max(170, min(250, windowHeight - 430)))
                        inspector.frame(maxWidth: .infinity)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 20) {
                    deskPreview(maximumHeight: max(190, min(380, windowHeight - 460)))
                    surfaceCards.frame(width: 208)
                }
            }
            if !editing && history.canUndo {
                Button { history.restore(panel, undoing: true) } label: { Label("Undo last desk change", systemImage: "arrow.uturn.backward") }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Finish.secondary)
                    .accessibilityIdentifier("desk-home-undo")
            }
            if !editing {
            HStack {
                Text("Your Mac at a glance").font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(showDials ? "Done" : "Choose dials") { showDials.toggle() }.buttonStyle(.plain).font(.system(size: 12))
                    .accessibilityIdentifier("overview-customize-dials")
            }
            if showDials {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Choose the four readings you want here. Selecting an existing one swaps its position.")
                        .font(.system(size: 12)).foregroundStyle(Finish.secondary)
                    LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 10) {
                        ForEach(0..<4, id: \.self) { index in
                            Picker("Dial \(index + 1)", selection: Binding(get: { model.overviewLayout.modules[index] }, set: { value in change { model.selectOverviewDial(value, at: index) } })) {
                                ForEach(OverviewLayout.choices) { Text($0.panelTitle).tag($0) }
                            }.accessibilityIdentifier("overview-dial-slot-\(index)")
                        }
                    }
                }.padding(16).background(Finish.surface, in: RoundedRectangle(cornerRadius: 12))
            }
            HStack(spacing: 12) {
                ForEach(model.overviewLayout.modules) { module in
                    Button { panel.open(module) } label: {
                        VStack(spacing: 10) {
                            Dial(module: module, reading: model.reading(module), size: 76, graphite: true)
                            Text(module.panelTitle).font(.system(size: 12, weight: .medium)).foregroundStyle(Finish.secondary)
                        }.frame(maxWidth: .infinity).padding(.vertical, 15)
                    }.buttonStyle(.plain).background(Finish.surface, in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityIdentifier("overview-dial-" + module.rawValue)
                }
            }
            }
        }.tint(Finish.text)
            .onAppear {
                selectedDisplay = screen.companionID
                windowHeight = DeskWindowPlacement.window?.frame.height ?? 760
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { notification in
                guard let window = notification.object as? NSWindow, window.identifier?.rawValue == "dashboard" else { return }
                windowHeight = window.frame.height
            }
            .onChange(of: surface) { _, _ in advanced = false }
    }

    private func deskPreview(maximumHeight: CGFloat) -> some View {
        VStack(spacing: 12) {
            DeskPreview(model: model, panel: panel, player: player, screen: screen,
                        selected: $surface, editing: editing,
                        choose: { surface = $0; editing = true }, commitMove: move)
                .aspectRatio(screen.frame.width / screen.frame.height, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: maximumHeight)
                .accessibilityElement(children: .contain).accessibilityIdentifier("my-desk-preview")
            HStack(spacing: 6) {
                Image(systemName: editing ? "hand.draw" : "display")
                if NSScreen.screens.count > 1 {
                    Picker("Preview display", selection: $selectedDisplay) {
                        ForEach(NSScreen.screens, id: \.companionID) { Text($0.localizedName).tag(Optional($0.companionID)) }
                    }.labelsHidden().fixedSize()
                } else { Text(screen.localizedName) }
                Spacer(minLength: 0)
            }.font(.system(size: 12)).foregroundStyle(Finish.secondary)
            if editing {
                Text(!enabled ? "Turn it on to see it on your desk." : surface == .music || surface == .bar
                     ? "Drag it on the preview, or use the position controls." : "Changes appear on your desk straight away.")
                    .font(.system(size: 12)).foregroundStyle(Finish.secondary)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var surfaceCards: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("On your desk").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if active.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "plus.circle").font(.system(size: 28, weight: .light)).foregroundStyle(model.finish.accent)
                    Text("A little more you.").font(.system(size: 17, weight: .semibold))
                    Text("Start with a player, a useful bar or a little companion.").font(.system(size: 13)).foregroundStyle(Finish.secondary)
                    Button("Explore the Library", action: add).buttonStyle(ControlButton())
                }.padding(16).background(Finish.surface, in: RoundedRectangle(cornerRadius: 14))
            }
            ForEach(active) { item in
                HStack(spacing: 8) {
                    Button { surface = item; editing = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.icon).font(.system(size: 17, weight: .light)).frame(width: 22)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title).font(.system(size: 13, weight: .semibold))
                                Text(status(item)).font(.system(size: 11)).foregroundStyle(Finish.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("desk-edit-" + item.rawValue)
                    Button { change { setEnabled(false, for: item) } } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .medium)).foregroundStyle(Finish.secondary).padding(6)
                    }.buttonStyle(.plain).help("Remove from your desk").accessibilityLabel("Remove " + item.title + " from desk")
                        .accessibilityIdentifier("desk-remove-" + item.rawValue)
                }.padding(11).background(Finish.surface, in: RoundedRectangle(cornerRadius: 12))
            }
            if !active.isEmpty {
                Text("Select an item to edit it. × removes it.")
                    .font(.system(size: 12)).foregroundStyle(Finish.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 3)
            }
        }
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Label(surface.title, systemImage: surface.icon).font(.system(size: 16, weight: .semibold))
                Spacer()
                Toggle("Show " + surface.title, isOn: selection).labelsHidden().toggleStyle(.switch)
                    .accessibilityIdentifier("desk-surface-enabled")
            }
            Divider()
            Group {
                switch surface {
                case .music: musicInspector
                case .bar: barInspector
                case .notch: notchInspector
                case .pet: petInspector
                }
            }.controlSize(.regular)
            if surface == .music || surface == .bar {
                Divider()
                Text("Position").font(.system(size: 13, weight: .semibold))
                HStack(spacing: 12) {
                    nudgeButton("left", icon: "arrow.left", x: -24, y: 0)
                    nudgeButton("up", icon: "arrow.up", x: 0, y: 24)
                    nudgeButton("down", icon: "arrow.down", x: 0, y: -24)
                    nudgeButton("right", icon: "arrow.right", x: 24, y: 0)
                }.disabled(!enabled)
                Button("Center on this display") {
                    let size = surface == .music ? player.size : panel.desktopBar.deskFrame?.size ?? CGSize(width: 560, height: 64)
                    move(surface, origin: CGPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2))
                }.buttonStyle(.link).disabled(!enabled)
            }
            Divider()
            Button("Reset " + surface.title) { resetSurface() }.buttonStyle(.link)
                .accessibilityIdentifier("desk-reset-surface")
            if let issue = player.issue { Text(issue).font(.caption).foregroundStyle(Finish.secondary) }
        }.font(.system(size: 13)).padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Finish.surface, in: RoundedRectangle(cornerRadius: 14))
            .accessibilityElement(children: .contain).accessibilityIdentifier("desk-inspector")
    }

    private func isEnabled(_ item: DeskSurface) -> Bool {
        switch item { case .notch: panel.showsNotchTab; case .music: player.enabled; case .bar: panel.desktopBar.enabled; case .pet: panel.pet.enabled }
    }
    private func setEnabled(_ value: Bool, for item: DeskSurface) {
        switch item { case .notch: panel.setNotchEnabled(value); case .music: player.setEnabled(value); case .bar: panel.desktopBar.setEnabled(value); case .pet: panel.pet.setEnabled(value) }
    }

    private var musicInspector: some View {
        VStack(alignment: .leading, spacing: 18) {
            inspectorField("Layout") {
            Picker("Layout", selection: Binding(get: { player.layout }, set: { value in change { player.setLayout(value) } })) {
                ForEach(DesktopMusicLayout.presentations) { Text($0.title.proSuffix($0.needsPro)).tag($0) }
            }.labelsHidden().frame(maxWidth: .infinity).accessibilityIdentifier("desk-player-layout")
            }
            sizePicker(value: player.scale) { value in change { player.setScale(value) } }
            DisclosureGroup("More options", isExpanded: $advanced) {
                VStack(alignment: .leading, spacing: 12) {
                    if player.layout != .sleeve {
                        Picker("Artwork", selection: Binding(get: { model.services.desktopMusicAppearance.style }, set: { value in change {
                            var appearance = model.services.desktopMusicAppearance; appearance.style = value
                            model.services.setMusicAppearance(appearance, for: .desktop)
                        } })) { ForEach(MusicArtworkStyle.allCases) { Text($0.title).tag($0) } }
                        Toggle("Moving artwork", isOn: Binding(get: { model.services.desktopMusicAppearance.movesArtwork }, set: { value in change {
                            var appearance = model.services.desktopMusicAppearance; appearance.movesArtwork = value
                            model.services.setMusicAppearance(appearance, for: .desktop)
                        } }))
                    }
                    Toggle("Shuffle & repeat", isOn: Binding(get: { model.services.desktopMusicAppearance.showsExtraControls }, set: { value in change {
                        var appearance = model.services.desktopMusicAppearance; appearance.showsExtraControls = value
                        model.services.setMusicAppearance(appearance, for: .desktop)
                    } }))
                    Picker("Visualizer", selection: Binding(get: { model.services.desktopMusicAppearance.visualization }, set: { value in change {
                        var appearance = model.services.desktopMusicAppearance; appearance.visualization = value
                        model.services.setMusicAppearance(appearance, for: .desktop)
                    } })) { ForEach(MusicSignalStyle.allCases) { Text($0.title.proSuffix($0 == .spectrum)).tag($0).disabled($0 == .spectrum && !MusicSpectrum.isSupported) } }
                    Text("Audio spectrum requires macOS 14.2+ and optional System Audio Recording permission. No audio is saved.")
                        .font(.caption).foregroundStyle(Finish.secondary)
                }.padding(.top, 10)
            }.accessibilityIdentifier("desk-more-options")
            if model.services.musicAccess != .connected {
                Button("Connect a music player…") { panel.open(.music) }.buttonStyle(ControlButton())
                Text("Choose Apple Music or Spotify when you’re ready to listen.")
                    .font(.caption).foregroundStyle(Finish.secondary)
            }
        }
    }

    private var barInspector: some View {
        VStack(alignment: .leading, spacing: 18) {
            inspectorField("Orientation") {
            Picker("Orientation", selection: Binding(get: { panel.desktopBar.orientation }, set: { value in change { panel.desktopBar.setOrientation(value) } })) {
                ForEach(DesktopBarOrientation.allCases) { Text($0.title).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).accessibilityIdentifier("desk-bar-orientation")
            }
            DesktopBarScaleControl(bar: panel.desktopBar, identifier: "desk-bar-size", willChange: { change {} })
            VStack(alignment: .leading, spacing: 10) {
                Text("Instruments").font(.system(size: 12, weight: .medium)).foregroundStyle(Finish.secondary)
                ForEach(Array(panel.desktopBar.modules.enumerated()), id: \.element.id) { index, module in
                    HStack(spacing: 8) {
                        Label(module.title, systemImage: module.icon).lineLimit(1)
                        Spacer(minLength: 8)
                        inspectorIcon("Remove " + module.title + " from bar", icon: "minus") { change { panel.desktopBar.toggle(module) } }
                        .disabled(panel.desktopBar.modules.count <= 1 || (panel.desktopBar.mode == .dock && module == .apps))
                        inspectorIcon("Move " + module.title + " earlier", icon: "chevron.up") { change { panel.desktopBar.move(module, by: -1) } }
                            .disabled(index == 0).accessibilityIdentifier("desk-bar-earlier-" + module.rawValue)
                        inspectorIcon("Move " + module.title + " later", icon: "chevron.down") { change { panel.desktopBar.move(module, by: 1) } }
                            .disabled(index == panel.desktopBar.modules.count - 1).accessibilityIdentifier("desk-bar-later-" + module.rawValue)
                    }
                }
                Menu("Add instrument") {
                ForEach(DesktopBarModule.allCases.filter { !panel.desktopBar.modules.contains($0) }) { module in
                    Button(module.title) { change { panel.desktopBar.toggle(module) } }
                }
                }.padding(.top, 4)
            }
            DisclosureGroup("More options", isExpanded: $advanced) {
                VStack(alignment: .leading, spacing: 12) {
            inspectorField("Mode") {
            Picker("Mode", selection: Binding(get: { panel.desktopBar.mode }, set: { value in change { panel.desktopBar.setMode(value) } })) {
                ForEach(DesktopBarMode.allCases) { Text($0.title).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
            }
            inspectorField("Display") {
            Picker("Display", selection: Binding(get: { panel.desktopBar.display }, set: { value in change { panel.desktopBar.setDisplay(value) } })) {
                ForEach(DesktopBarDisplay.allCases) { Text($0.title).tag($0) }
            }.labelsHidden().accessibilityIdentifier("desk-bar-display")
            }
                    Button("Apps & bar behavior…") { model.dashboardSheet = .bar }.buttonStyle(.link)
                }.padding(.top, 10)
            }
        }
    }

    private var notchInspector: some View {
        VStack(alignment: .leading, spacing: 14) {
            inspectorField("Display") {
            Picker("Display", selection: Binding(get: { panel.display }, set: { value in change { panel.setDisplay(value) } })) {
                ForEach(PanelDisplay.allCases) { Text($0.title).tag($0) }
            }.labelsHidden()
            }
            ForEach(Module.panelModules) { module in
                Toggle(module.panelTitle, isOn: Binding(get: { panel.layout.modules.contains(module) }, set: { _ in change { panel.toggleModule(module) } }))
                    .toggleStyle(.checkbox)
            }
            inspectorField("Background") {
                Picker("Background", selection: Binding(get: { panel.backdrop }, set: { panel.setBackdrop($0) })) {
                    ForEach(NotchBackdrop.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .accessibilityIdentifier("notch-backdrop")
                if panel.backdrop == .tint {
                    HStack(spacing: 8) {
                        ForEach(NotchTint.allCases) { tint in
                            Button { panel.setBackdropTint(tint) } label: {
                                Circle().fill(LinearGradient(colors: tint.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 22, height: 22)
                                    .overlay { Circle().strokeBorder(panel.backdropTint == tint ? Finish.text : .clear, lineWidth: 2).padding(-3) }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tint.title)
                            .accessibilityAddTraits(panel.backdropTint == tint ? .isSelected : [])
                        }
                    }
                } else if panel.backdrop == .picture {
                    Button("Choose Picture…") { panel.choosePicture() }.buttonStyle(ControlButton())
                } else if panel.backdrop == .glass {
                    Text("Liquid Glass on macOS 26, frosted glass before it.").font(.caption).foregroundStyle(Finish.secondary)
                }
            }
            DisclosureGroup("More options", isExpanded: $advanced) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Open on hover", isOn: Binding(get: { panel.opensOnHover }, set: { value in change { panel.setOpensOnHover(value) } }))
                        .accessibilityIdentifier("settings-hover")
                    Toggle("Track and volume changes", isOn: Binding(get: { panel.showsGlances }, set: { value in change { panel.setShowsGlances(value) } }))
                        .accessibilityIdentifier("settings-notch-glances")
                    Picker("Music artwork", selection: Binding(get: { model.services.notchMusicAppearance.style }, set: { value in change {
                        var appearance = model.services.notchMusicAppearance; appearance.style = value
                        model.services.setMusicAppearance(appearance, for: .notch)
                    } })) { ForEach(MusicArtworkStyle.allCases) { Text($0.title).tag($0) } }
                    Text("Hover to open. Click to keep the controls open while you use them.")
                        .font(.caption).foregroundStyle(Finish.secondary)
                }.padding(.top, 10)
            }

        }
    }

    private var petInspector: some View {
        VStack(alignment: .leading, spacing: 18) {
            inspectorField("Name") {
                PetNameEditor(name: panel.pet.identity.name, placeholder: panel.pet.skin.title) { value in change { panel.pet.setName(value) } }
            }
            inspectorField("Character") {
            Picker("Character", selection: Binding(get: { panel.pet.skin }, set: { value in change { panel.pet.setSkin(value) } })) {
                ForEach(CompanionSkin.allCases.filter { $0 != .custom || panel.pet.customImage != nil }) { Text($0.title.proSuffix(!$0.isFree)).tag($0) }
            }.labelsHidden()
            }
            inspectorField("Size") {
            Picker("Size", selection: Binding(get: { panel.pet.size }, set: { value in change { panel.pet.setSize(value) } })) {
                ForEach(CompanionSize.allCases) { Text($0.rawValue.capitalized).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
            }
            DisclosureGroup("Personality & accessories", isExpanded: $advanced) {
            VStack(alignment: .leading, spacing: 16) {
            inspectorField("Personality") {
                Picker("Personality", selection: Binding(get: { panel.pet.personality }, set: { value in change { panel.pet.setPersonality(value) } })) {
                    ForEach(PetPersonality.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).accessibilityIdentifier("pet-personality")
                Text(panel.pet.personality.description).font(.caption).foregroundStyle(Finish.secondary)
            }
            inspectorField("Accessory") {
                Picker("Accessory", selection: Binding(get: { panel.pet.accessory }, set: { value in change { panel.pet.setAccessory(value) } })) {
                    ForEach(PetWearable.allCases) { Text($0.title.proSuffix($0 != .none)).tag($0) }
                }.labelsHidden().accessibilityIdentifier("pet-accessory")
                Toggle("Dress for the season", isOn: Binding(get: { panel.pet.seasonal }, set: { value in change { panel.pet.setSeasonal(value) } }))
            }
            }.padding(.top, 10)
            }
            Toggle("Focus buddy", isOn: Binding(get: { panel.pet.focusBuddy }, set: { value in change { panel.pet.setFocusBuddy(value) } }))
                .accessibilityIdentifier("pet-focus-buddy")
            Text(panel.pet.focusing ? "Headphones on. Messages and dancing wait until the session ends." : "Quiet company during a CoreWidgets focus session.")
                .font(.caption).foregroundStyle(Finish.secondary)
            Toggle("Speech bubbles", isOn: Binding(get: { panel.pet.bubblesEnabled }, set: { value in change { panel.pet.setBubbles(value) } }))
            Button("Pet studio & routes…") { panel.settingsTab = .pet; openSettings() }.buttonStyle(.link)
        }
    }

    private func sizePicker(value: Double, set: @escaping (Double) -> Void) -> some View {
        inspectorField("Size") {
        Picker("Size", selection: Binding(get: { value }, set: { value in set(value) })) {
            Text("Small").tag(0.8); Text("Medium").tag(1.0); Text("Large").tag(1.2)
        }.labelsHidden().pickerStyle(.segmented).accessibilityIdentifier("desk-size")
        }
    }

    private func inspectorField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Finish.secondary)
                .fixedSize(horizontal: false, vertical: true)
            content()
        }
    }

    private func inspectorIcon(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium)).frame(width: 28, height: 28)
                .background(Finish.hover, in: RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Finish.line) }
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    private func nudgeButton(_ direction: String, icon: String, x: CGFloat, y: CGFloat) -> some View {
        Button {
            let frame = surface == .music ? player.frameOnDesk(on: screen) : panel.desktopBar.deskFrame
            if let frame { move(surface, origin: CGPoint(x: frame.minX + x, y: frame.minY + y)) }
        } label: {
            Image(systemName: icon).frame(width: 30, height: 30)
                .background(Finish.hover, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Move " + direction).accessibilityLabel("Move " + surface.title + " " + direction)
            .accessibilityIdentifier("desk-move-" + direction)
    }

    private func resetSurface() {
        change {
            switch surface {
            case .music:
                player.setLayout(.vertical)
                player.setScale(1)
                player.restoreScenePosition(nil)
                model.services.setMusicAppearance(MusicAppearance(), for: .desktop)
            case .bar:
                var defaults = DesktopBarConfiguration()
                defaults.enabled = panel.desktopBar.enabled
                panel.desktopBar.restoreConfiguration(defaults)
            case .notch:
                panel.replaceDeskModules([.music, .audio])
                panel.setDisplay(.builtIn)
                model.services.setMusicAppearance(MusicAppearance(), for: .notch)
            case .pet:
                panel.pet.setSkin(.pip)
                panel.pet.setSize(.medium)
                panel.pet.setPace(.stroll)
                panel.pet.select(.dock)
            }
        }
    }

    private func status(_ item: DeskSurface) -> String {
        switch item {
        case .music: player.enabled ? player.layout.title : "Hidden"
        case .bar: panel.desktopBar.enabled ? "\(panel.desktopBar.modules.count) instruments" : "Hidden"
        case .notch: panel.showsNotchTab ? "\(panel.layout.modules.count) instruments" : "Hidden"
        case .pet: panel.pet.enabled ? panel.pet.displayName : "Hidden"
        }
    }
    private func setEnabled(_ value: Bool) {
        switch surface {
        case .notch: panel.setNotchEnabled(value)
        case .music: player.setEnabled(value)
        case .bar: panel.desktopBar.setEnabled(value)
        case .pet: panel.pet.setEnabled(value)
        }
    }
    private func change(_ action: () -> Void) { history.perform(panel, action) }
    private func move(_ item: DeskSurface, origin: CGPoint) {
        change {
            switch item {
            case .music: player.placeOnDesk(at: origin, on: screen)
            case .bar: panel.desktopBar.place(at: origin, on: screen)
            default: break
            }
        }
    }
}
