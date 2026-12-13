import AppKit
import SwiftUI

enum DeskPage: String, CaseIterable {
    case desk, library, layouts
    var title: String { switch self { case .desk: "My Desk"; case .library: "Library"; case .layouts: "Layouts" } }
    var icon: String { switch self { case .desk: "macwindow"; case .library: "square.grid.2x2"; case .layouts: "rectangle.3.group" } }
}

enum DeskLibraryItem: String, CaseIterable, Identifiable {
    case music, notch, bar, pet, audio, power, calendar, clock, cpu, gpu, network, storage, widgets
    var id: Self { self }
    var title: String {
        switch self {
        case .notch: "Notch"; case .bar: "Desktop Bar"; case .pet: "Desk Pet"; case .clock: "Clock"
        case .widgets: "macOS Widgets"
        default: module?.panelTitle ?? "Music"
        }
    }
    var icon: String {
        switch self {
        case .notch: "macbook"; case .bar: "dock.rectangle"; case .pet: "pawprint"; case .clock: "clock"
        case .widgets: "square.grid.2x2"; default: module?.icon ?? "music.note"
        }
    }
    var module: Module? { Module(rawValue: rawValue) }
    /// The Pro feature this choice needs, if any.
    func proFeature(for destination: DeskAddDestination, layout: DesktopMusicLayout) -> ProFeature? {
        if self == .bar || destination == .bar { return .desktopBar }
        if destination == .desktop, layout != .vertical { return .livePlayerStyles }
        if module?.needsPro == true { return .instruments }
        return nil
    }
    var needsPro: Bool { self == .bar || module?.needsPro == true }
    var copy: String {
        switch self {
        case .music: "Your music, within reach. Choose a player that feels like you."
        case .notch: "A quiet home for the controls you reach for most."
        case .bar: "Music, apps and useful controls in one movable bar."
        case .pet: "A little company for your working day."
        case .audio: "Control your Mac’s sound output."
        case .power: "Keep an eye on battery and charging."
        case .calendar: "See what’s next in your day."
        case .clock: "Keep the time close, without the clutter."
        case .cpu, .gpu: "Real activity readings from your Mac."
        case .network: "Your connection and current network activity."
        case .storage: "See how much room is left on your Mac."
        case .widgets: "Add CoreWidgets through the Mac’s own widget gallery."
        }
    }
    var destinations: [DeskAddDestination] {
        switch self {
        case .music: [.desktop, .notch, .bar, .widgets]
        case .notch: [.notch]
        case .bar: [.bar]
        case .pet: [.pet]
        case .audio, .power: [.notch, .bar, .widgets]
        case .clock: [.bar, .widgets]
        case .widgets: [.widgets]
        default: [.notch, .widgets]
        }
    }

    var barModule: DesktopBarModule? {
        switch self { case .music: .music; case .audio: .sound; case .power: .power; case .clock: .clock; default: nil }
    }

    @MainActor func isActive(in destination: DeskAddDestination, panel: QuickPanelController, player: DesktopMusicController) -> Bool {
        switch destination {
        case .desktop: return self == .music && player.enabled
        case .notch:
            return panel.showsNotchTab && (self == .notch || module.map { panel.layout.modules.contains($0) } == true)
        case .bar:
            return panel.desktopBar.enabled && (self == .bar || barModule.map { panel.desktopBar.modules.contains($0) } == true)
        case .pet: return self == .pet && panel.pet.enabled
        case .widgets: return false // WidgetKit placement is managed by macOS, not inferred from app preferences.
        }
    }
}

enum DeskAddDestination: String, Identifiable {
    case desktop, notch, bar, pet, widgets
    var id: Self { self }
    var title: String {
        switch self { case .desktop: "Desktop player"; case .notch: "Notch"; case .bar: "Desktop Bar"; case .pet: "Desktop companion"; case .widgets: "macOS widget" }
    }
    var detail: String {
        switch self {
        case .desktop: "Movable, live and interactive."
        case .notch: "At the top of your display."
        case .bar: "Alongside your apps and controls."
        case .pet: "Walks along your Dock by default."
        case .widgets: "Added through Edit Widgets on your desktop."
        }
    }
    var icon: String {
        switch self { case .desktop: "macwindow"; case .notch: "macbook"; case .bar: "dock.rectangle"; case .pet: "pawprint"; case .widgets: "square.grid.2x2" }
    }
    var surface: DeskSurface? {
        switch self { case .desktop: .music; case .notch: .notch; case .bar: .bar; case .pet: .pet; case .widgets: nil }
    }
}

struct DeskLibraryView: View {
    let model: CoreModel
    let panel: QuickPanelController
    let player: DesktopMusicController
    let choose: (DeskLibraryItem) -> Void
    let edit: (DeskSurface) -> Void
    let open: (Module) -> Void
    @State private var search = ""
    @State private var filter = LibraryFilter.all
    private let favorites: [DeskLibraryItem] = [.music, .notch, .bar, .pet]
    private let instruments: [DeskLibraryItem] = [.audio, .power, .calendar, .clock, .cpu, .gpu, .network, .storage]

    private enum LibraryFilter: String, CaseIterable, Identifiable {
        case all, active, available
        var id: Self { self }
        var title: String { switch self { case .all: "All"; case .active: "Active"; case .available: "To add" } }
    }
    private func locations(_ item: DeskLibraryItem) -> [DeskAddDestination] {
        item.destinations.filter { item.isActive(in: $0, panel: panel, player: player) }
    }
    private func matches(_ item: DeskLibraryItem) -> Bool {
        let textMatches = search.isEmpty || (item.title + " " + item.copy).localizedCaseInsensitiveContains(search)
        let active = !locations(item).isEmpty
        return textMatches && (filter == .all || (filter == .active ? active : !active))
    }
    private func locationText(_ item: DeskLibraryItem) -> String {
        guard !locations(item).isEmpty else { return "Choose where to add it." }
        switch item {
        case .notch: return "\(panel.layout.modules.count) instruments in your notch"
        case .bar: return "\(panel.desktopBar.modules.count) instruments in your bar"
        case .pet: return panel.pet.displayName + " · " + panel.pet.personality.title
        default: return "In " + locations(item).map(\.title).joined(separator: " · ")
        }
    }
    private func customize(_ item: DeskLibraryItem) {
        switch item {
        case .notch: edit(.notch)
        case .bar: edit(.bar)
        case .pet: edit(.pet)
        case .music: open(.music)
        default: choose(item)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(Finish.secondary)
                TextField("Find something for your desk", text: $search).textFieldStyle(.plain)
                    .accessibilityIdentifier("library-search")
                if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Clear search") }
            }.padding(12).background(Finish.surface, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Picker("Show in Library", selection: $filter) {
                    ForEach(LibraryFilter.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 270)
                    .accessibilityIdentifier("library-filter")
                Spacer(minLength: 8)
                Text("\((favorites + instruments).filter { !locations($0).isEmpty }.count) active")
                    .font(.system(size: 12)).foregroundStyle(Finish.secondary)
            }
            if favorites.contains(where: matches) {
                libraryHeading("Your desk essentials", detail: "Edit what’s active, or add something new.")
                LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 14) {
                    ForEach(favorites.filter(matches)) { item in featured(item) }
                }
            }
            if instruments.contains(where: matches) {
                libraryHeading("Instruments", detail: "Choose one, then decide where it belongs.")
                LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 10) {
                    ForEach(instruments.filter(matches)) { item in instrument(item) }
                }
            }
            if filter != .active && (search.isEmpty || matches(.widgets)) {
                HStack(spacing: 14) {
                    Image(systemName: "square.grid.2x2").font(.system(size: 24, weight: .light))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Prefer macOS widgets?").font(.system(size: 14, weight: .semibold))
                        Text("Find CoreWidgets in your Mac’s widget gallery.").font(.system(size: 12)).foregroundStyle(Finish.secondary)
                    }
                    Spacer()
                    Button("How to add") { choose(.widgets) }.buttonStyle(ControlButton())
                        .accessibilityIdentifier("library-widget-guide")
                }.padding(18).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Finish.line) }
            }
            if search.isEmpty && filter == .all {
                HStack {
                    Text("Useful tools").font(.system(size: 13, weight: .medium)).foregroundStyle(Finish.secondary)
                    Spacer()
                    Button("Music controls") { open(.music) }.buttonStyle(ControlButton())
                    Button("Calendar & Focus") { open(.calendar) }.buttonStyle(ControlButton())
                    Button("Pocket") { panel.showPocket() }.buttonStyle(ControlButton()).accessibilityIdentifier("library-pocket")
                    Button("Cleanup") { open(.cleanup) }.buttonStyle(ControlButton())
                }
            }
            if !(favorites + instruments).contains(where: matches) && (filter == .active || !matches(.widgets)) {
                if !search.isEmpty { ContentUnavailableView.search(text: search) }
                else {
                    ContentUnavailableView(filter == .active ? "Nothing active yet" : "Your desk has it all", systemImage: filter == .active ? "macwindow" : "checkmark.circle",
                                           description: Text(filter == .active ? "Choose All to find something for your desk." : "Choose Active to edit what’s already on your desk."))
                }
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("desk-library")
    }
    private func instrument(_ item: DeskLibraryItem) -> some View {
        let active = !locations(item).isEmpty
        let detail = locationText(item)
        let action = active ? "Manage" : "Add"
        let voiceLabel = item.title + ", " + detail + ", " + action
        return HStack(spacing: 12) {
            Button { choose(item) } label: {
                HStack(spacing: 12) {
                    Image(systemName: item.icon).font(.system(size: 20, weight: .light)).frame(width: 28)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Text(item.title).font(.system(size: 14, weight: .medium))
                            if item.needsPro { ProBadge() }
                            if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(model.finish.accent) }
                        }
                        Text(detail).font(.system(size: 11)).foregroundStyle(Finish.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Text(action + "…").font(.system(size: 12, weight: .medium)).foregroundStyle(Finish.secondary).fixedSize()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(voiceLabel)
                .accessibilityIdentifier("library-add-" + item.rawValue)
            if let module = item.module {
                Button { open(module) } label: {
                    Text("Controls").font(.system(size: 12)).foregroundStyle(Finish.secondary).padding(.vertical, 5)
                }.buttonStyle(.plain).help("Open \(item.title) controls")
                    .accessibilityLabel("Open \(item.title) controls").accessibilityIdentifier("library-open-" + item.rawValue)
            }
        }.padding(16).background(Finish.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func libraryHeading(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 19, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 13)).foregroundStyle(Finish.secondary)
        }
    }
    private func featured(_ item: DeskLibraryItem) -> some View {
        let active = !locations(item).isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        Text(item.title).font(.system(size: 19, weight: .semibold))
                        if item.needsPro { ProBadge() }
                    }
                    Text(item.copy).font(.system(size: 13)).foregroundStyle(Finish.secondary).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                thumbnail(item).frame(width: 84, height: 84).accessibilityHidden(true)
            }
            Text(locationText(item)).font(.system(size: 12)).foregroundStyle(Finish.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Label(active ? "Active" : "Not added", systemImage: active ? "checkmark.circle.fill" : "plus.circle")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(active ? model.finish.accent : Finish.secondary)
                    .accessibilityIdentifier("library-status-" + item.rawValue)
                Spacer(minLength: 4)
                if item == .music && active {
                    Button("Add…") { choose(item) }.buttonStyle(ControlButton(small: true))
                        .help("Add music somewhere else").accessibilityLabel("Add Music somewhere else")
                        .accessibilityIdentifier("library-add-music")
                }
                Button { if active { customize(item) } else { choose(item) } } label: {
                    Label(active ? "Edit" : "Add…", systemImage: active ? "slider.horizontal.3" : "plus")
                }.buttonStyle(ControlButton(small: true))
                    .accessibilityLabel((active ? "Edit " : "Add ") + item.title)
                    .accessibilityIdentifier((active ? "library-edit-" : "library-add-") + item.rawValue)
            }
        }.padding(18).frame(maxWidth: .infinity, minHeight: 196, alignment: .topLeading)
            .background(LinearGradient(colors: [Finish.surface, Finish.base], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Finish.line) }
            .accessibilityElement(children: .contain).accessibilityIdentifier("library-card-" + item.rawValue)
    }

    @ViewBuilder private func thumbnail(_ item: DeskLibraryItem) -> some View {
        switch item {
        case .music:
            DeskPlayerStylePreview(artwork: model.services.musicArtwork, layout: .vertical)
        case .pet:
            Image(decorative: CompanionArtwork.sprite(.pip, pose: .hello), scale: 1).resizable().interpolation(.none).scaledToFit()
                .padding(4).background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 16))
        case .notch:
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 13).fill(LinearGradient(colors: [CoreFinish.gray, Color(white: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
                HStack(spacing: 9) {
                    CKesidMark().fill(model.finish.signal).frame(width: 11, height: 11)
                    Image(systemName: "music.note"); Image(systemName: "speaker.wave.2")
                }.font(.system(size: 10)).foregroundStyle(CoreFinish.silver).padding(.horizontal, 10).frame(height: 28)
                    .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9))
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .light)).foregroundStyle(CoreFinish.silver.opacity(0.5)).padding(.top, 58)
            }
        case .bar:
            ZStack {
                RoundedRectangle(cornerRadius: 13).fill(LinearGradient(colors: [CoreFinish.gray, Color(white: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
                HStack(spacing: 9) {
                    CKesidMark().fill(model.finish.signal).frame(width: 11, height: 11)
                    Image(systemName: "music.note"); Image(systemName: "clock")
                }.font(.system(size: 12)).foregroundStyle(CoreFinish.silver).padding(12)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.2)) }
            }
        default: Image(systemName: item.icon).font(.largeTitle)
        }
    }

}

struct DeskAddSheet: View {
    let item: DeskLibraryItem
    let model: CoreModel
    let panel: QuickPanelController
    let player: DesktopMusicController
    let history: DeskEditHistory
    let added: (DeskSurface) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var destination: DeskAddDestination
    @State private var layout: DesktopMusicLayout

    init(item: DeskLibraryItem, model: CoreModel, panel: QuickPanelController, player: DesktopMusicController,
         history: DeskEditHistory, added: @escaping (DeskSurface) -> Void) {
        self.item = item; self.model = model; self.panel = panel; self.player = player; self.history = history; self.added = added
        let active = item.destinations.filter { item.isActive(in: $0, panel: panel, player: player) }
        let initial = item == .music
            ? item.destinations.first { !active.contains($0) }
            : active.first
        _destination = State(initialValue: initial ?? item.destinations[0])
        _layout = State(initialValue: player.layout)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: item.icon).font(.system(size: 26, weight: .light)).foregroundStyle(model.finish.accent)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(item.title).font(.system(size: 25, weight: .semibold)).tracking(-0.6)
                        if item.needsPro { ProBadge() }
                    }
                    Text(item.copy).font(.system(size: 13)).foregroundStyle(Finish.secondary)
                }
                Spacer()
            }
            Divider()
            ScrollView {
            VStack(alignment: .leading, spacing: 18) {
            if item.destinations.count > 1 {
                Text("Where would you like it?").font(.system(size: 15, weight: .semibold))
                LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 10) {
                    ForEach(item.destinations) { place in destinationButton(place) }
                }
            }
            if destination == .widgets { widgetGuide }
            else if item == .music && destination == .desktop { playerStyles }
            else {
                HStack(spacing: 18) {
                    Image(systemName: destination.icon).font(.system(size: 42, weight: .ultraLight)).frame(width: 76)
                    VStack(alignment: .leading, spacing: 7) {
                        Text(destination.title).font(.system(size: 18, weight: .semibold))
                        Text(destination.detail).foregroundStyle(Finish.secondary)
                        Text(activeDestination ? "Already active. Open its editor to make changes." : "You can change its size, appearance and placement in My Desk.")
                            .font(.system(size: 12)).foregroundStyle(Finish.secondary)
                    }
                }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Finish.surface, in: RoundedRectangle(cornerRadius: 14))
            }
            }
            }.scrollBounceBehavior(.basedOnSize)
            HStack {
                if destination != .widgets || item.destinations.count > 1 {
                    Button("Cancel") { dismiss() }.buttonStyle(ControlButton()).keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("desk-add-cancel")
                }
                Spacer()
                if destination == .widgets {
                    Button("Update widget readings") { model.publish(forceReload: true, forceWrite: true) }.buttonStyle(ControlButton())
                    Button("Done") { dismiss() }.buttonStyle(ControlButton(prominent: true)).keyboardShortcut(.defaultAction)
                } else {
                    Button(actionTitle, action: apply).buttonStyle(ControlButton(prominent: true)).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("desk-add-confirm")
                }
            }
        }.padding(26).frame(width: 620, height: min(item.destinations.count > 1 ? 590 : 470, (NSScreen.main?.visibleFrame.height ?? 800) - 90))
            .background(Finish.base).foregroundStyle(Finish.text).environment(\.coreFinish, model.finish)
            .accessibilityElement(children: .contain).accessibilityIdentifier("desk-add-sheet")
    }

    private var actionTitle: String {
        if activeDestination {
            if destination == .desktop { return layout == player.layout ? "Edit player" : "Apply style" }
            return "Edit " + destination.title
        }
        if item == .notch || item == .bar || item == .pet { return "Add to my desk" }
        return destination == .desktop ? (player.enabled ? "Apply to player" : "Add to my desk") : "Add to " + destination.title
    }

    private var activeDestination: Bool { item.isActive(in: destination, panel: panel, player: player) }

    private func destinationButton(_ place: DeskAddDestination) -> some View {
        Button { destination = place } label: {
            HStack(spacing: 10) {
                Image(systemName: place.icon).frame(width: 22)
                VStack(alignment: .leading, spacing: 4) {
                    Text(place.title).font(.system(size: 13, weight: .semibold))
                    Text(item.isActive(in: place, panel: panel, player: player) ? "Active · edit existing" : place.detail)
                        .font(.system(size: 11)).foregroundStyle(item.isActive(in: place, panel: panel, player: player) ? model.finish.accent : Finish.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: destination == place ? "checkmark.circle.fill" : "circle").foregroundStyle(destination == place ? model.finish.accent : Finish.secondary)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading).frame(height: 68)
                .background(Finish.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(destination == place ? model.finish.accent : Finish.line) }
        }.buttonStyle(.plain).accessibilityAddTraits(destination == place ? .isSelected : [])
            .accessibilityIdentifier("desk-add-to-" + place.rawValue)
    }

    private var playerStyles: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose your player").font(.system(size: 15, weight: .semibold))
            HStack(spacing: 10) {
                ForEach(DesktopMusicLayout.presentations) { style in
                    Button { layout = style } label: {
                        VStack(spacing: 10) {
                            MusicPresentationPreview(services: model.services, layout: style)
                                .frame(height: 76)
                            HStack(spacing: 5) {
                                Text(style.title).font(.system(size: 12, weight: .medium))
                                if style.needsPro { ProBadge() }
                            }
                        }.padding(10).frame(maxWidth: .infinity)
                            .background(Finish.surface, in: RoundedRectangle(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(layout == style ? model.finish.accent : Finish.line, lineWidth: layout == style ? 1.5 : 1) }
                    }.buttonStyle(.plain).accessibilityAddTraits(layout == style ? .isSelected : [])
                        .accessibilityIdentifier("desk-add-style-" + style.rawValue)
                }
            }
            Text("Live animation belongs to this desktop player. Music connection is optional until you play.")
                .font(.system(size: 12)).foregroundStyle(Finish.secondary)
        }
    }

    private var widgetGuide: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add it with macOS").font(.system(size: 18, weight: .semibold))
            Text("1. Control-click an empty part of your desktop.\n2. Choose Edit Widgets and search for CoreWidgets.\n3. Pick a widget and drag it onto the desktop.")
                .font(.system(size: 14)).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
            Text("Music and Sound buttons work directly. macOS decides when widget visuals refresh; continuous waveform animation is available in Live Music and the notch.")
                .font(.system(size: 12)).foregroundStyle(Finish.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Finish.surface, in: RoundedRectangle(cornerRadius: 14)).accessibilityElement(children: .contain).accessibilityIdentifier("native-widget-guide")
    }

    private func apply() {
        guard let surface = destination.surface else { return }
        if let feature = item.proFeature(for: destination, layout: layout), !ProGate.allows(feature) { return }
        if activeDestination && (destination != .desktop || layout == player.layout) {
            dismiss()
            added(surface)
            return
        }
        history.perform(panel) {
            switch destination {
            case .desktop:
                let wasEnabled = player.enabled
                player.setLayout(layout)
                if !wasEnabled, DesktopMusicStore.read(.position, as: String.self) == nil,
                   let screen = DeskWindowPlacement.window?.screen ?? NSScreen.main {
                    player.placeOnDesk(at: CGPoint(x: screen.visibleFrame.minX + 24, y: screen.visibleFrame.minY + 24), on: screen)
                }
                player.setEnabled(true)
            case .notch:
                if let module = item.module, !panel.layout.modules.contains(module) { panel.toggleModule(module) }
                panel.setNotchEnabled(true)
            case .bar:
                let module = item.barModule
                if let module, !panel.desktopBar.modules.contains(module) { panel.desktopBar.toggle(module) }
                let wasEnabled = panel.desktopBar.enabled
                panel.desktopBar.setEnabled(true)
                if !wasEnabled, let screen = DeskWindowPlacement.window?.screen ?? NSScreen.main {
                    let frame = panel.desktopBar.frameOnDesk(on: screen)
                    if !frame.intersects(screen.frame) {
                        panel.desktopBar.place(at: CGPoint(x: screen.visibleFrame.midX - frame.width / 2, y: screen.visibleFrame.minY + 18), on: screen)
                    }
                }
            case .pet: panel.pet.setEnabled(true)
            case .widgets: return
            }
        }
        dismiss()
        added(surface)
    }
}

private struct DeskPlayerStylePreview: View {
    let artwork: Data?
    let layout: DesktopMusicLayout
    private var cover: some View {
        Group {
            if let artwork, let image = NSImage(data: artwork) { Image(nsImage: image).resizable().scaledToFill() }
            else { ZStack { CoreFinish.gray; CKesidMark().fill(CoreFinish.silver).padding(12) } }
        }
    }
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(LinearGradient(colors: [Color(white: 0.20), Color(white: 0.07)], startPoint: .topLeading, endPoint: .bottomTrailing))
                if layout == .sleeve {
                    cover.frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                    HStack(spacing: 14) { Image(systemName: "backward.end.fill"); Image(systemName: "play.fill"); Image(systemName: "forward.end.fill") }
                        .font(.system(size: 10)).foregroundStyle(.white).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 10)
                } else {
                    HStack(spacing: 8) {
                        ZStack {
                            ForEach(0..<5) { index in Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1).padding(CGFloat(index) * 3) }
                            cover.frame(width: 36, height: 36).clipShape(Circle())
                            Circle().fill(.black).frame(width: 4, height: 4)
                        }.frame(width: min(66, geometry.size.width * 0.72), height: 66)
                        if layout == .horizontal {
                            VStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.6)).frame(height: 3)
                                HStack(spacing: 6) { Image(systemName: "backward.end.fill"); Image(systemName: "play.fill") }.font(.system(size: 8)).foregroundStyle(.white)
                            }.frame(maxWidth: 40)
                        }
                    }.padding(8)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 12))
        }.accessibilityHidden(true)
    }
}
