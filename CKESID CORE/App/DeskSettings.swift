import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum CoreSettingsTab { case general, pet, shortcuts }

struct PetSettings: View {
    let pet: DeskCompanion
    let finish: CoreFinish
    let notchEnabled: Bool
    let player: DesktopMusicController
    var openFocus: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previewStart: Date?

    private func previewTrick() {
        previewStart = .now
        pet.performTrick()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.095))
                    Canvas { context, size in
                        for x in stride(from: 5.0, to: size.width, by: 6) {
                            for y in stride(from: 5.0, to: size.height, by: 6) {
                                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1, height: 1)), with: .color(.white.opacity(0.19)))
                            }
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 14))
                    TimelineView(.animation(minimumInterval: 0.14, paused: previewStart == nil || reduceMotion)) { clock in
                        let active = previewStart != nil && !pet.napping && !pet.focusing
                        let t = previewStart.map { max(0, clock.date.timeIntervalSince($0)) } ?? 0
                        let step = reduceMotion ? 2 : [0, 1, 2, 2, 1, 0][min(5, Int(t * 5))]
                        let pose: CompanionPose = pet.napping ? .rest : active ? .trick : .walk
                        let art = pet.skin == .custom ? pet.customImage : nil
                        let base = art ?? CompanionArtwork.sprite(pet.skin, step: active ? step : 0, pose: pose, monochrome: finish == .monochrome)
                        let pixels = PetWearables.apply(pet.focusing ? .headphones : pet.outfit, to: base, skin: pet.skin, monochrome: finish == .monochrome)
                        Image(decorative: pixels, scale: 1).interpolation(.none).resizable().scaledToFit()
                            .scaleEffect(x: 1, y: active && art != nil ? 1 - 0.06 * Double(step) : 1, anchor: .bottom)
                            .frame(width: 74, height: 74).offset(y: -5)
                    }
                    .task(id: previewStart) {
                        guard previewStart != nil else { return }
                        do { try await Task.sleep(for: .seconds(1.35)) } catch { return }
                        previewStart = nil
                    }
                }.frame(width: 118, height: 100)
                VStack(alignment: .leading, spacing: 7) {
                    Text(pet.displayName).font(.system(size: 32, weight: .semibold)).tracking(-1.2).lineLimit(1).minimumScaleFactor(0.6)
                    Text(pet.personality.title + " · " + pet.skin.title).font(.caption).foregroundStyle(finish.signal)
                    Text(pet.skin.description)
                        .font(.callout).foregroundStyle(Color(white: 0.80))
                    HStack(spacing: 6) {
                        Circle().fill(pet.enabled ? finish.signal : Color.gray).frame(width: 6, height: 6)
                        Text(pet.status).font(.caption.monospaced()).accessibilityIdentifier("desk-pet-status")
                        Spacer(minLength: 0)
                        Toggle("Show Desk Pet", isOn: Binding(get: { pet.enabled }, set: pet.setEnabled))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(finish.signal)
                            .accessibilityIdentifier("desk-pet-toggle")
                    }
                    HStack(spacing: 8) {
                        Button(action: previewTrick) { Label(pet.skin.trick, systemImage: "sparkles") }
                            .disabled(pet.napping || pet.focusing).accessibilityIdentifier("desk-pet-trick")
                        Button { pet.setNapping(!pet.napping) } label: {
                            Label(pet.napping ? "Wake" : "Nap", systemImage: pet.napping ? "sunrise" : "moon.zzz")
                        }.disabled(!pet.enabled && !pet.napping).accessibilityIdentifier("desk-pet-nap")
                    }.controlSize(.small).buttonStyle(.bordered)
                }
                Spacer()
            }
            .foregroundStyle(.white).padding(18)
            .background(LinearGradient(colors: [Color(red: 0.169, green: 0.176, blue: 0.192), Color(white: 0.11)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(RoundedRectangle(cornerRadius: 18)).padding([.horizontal, .top], 18)
            Form {
                Section("Personal details") {
                    PetNameEditor(name: pet.identity.name, placeholder: pet.skin.title, save: pet.setName)
                    Picker("Personality", selection: Binding(get: { pet.personality }, set: pet.setPersonality)) {
                        ForEach(PetPersonality.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).accessibilityIdentifier("pet-personality")
                    Text(pet.personality.description).font(.caption).foregroundStyle(.secondary)
                }
                Section("Wardrobe") {
                    PetWardrobePicker(pet: pet, monochrome: finish == .monochrome)
                    Text("Your accessory follows every turn and pose.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Dress for the season", isOn: Binding(get: { pet.seasonal }, set: pet.setSeasonal))
                        .accessibilityIdentifier("pet-seasonal")
                    Text("A Santa hat until 6 January and sunglasses in summer, whenever no accessory is chosen.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Focus buddy") {
                    Toggle("Keep me company during focus", isOn: Binding(get: { pet.focusBuddy }, set: pet.setFocusBuddy))
                        .accessibilityIdentifier("pet-focus-buddy")
                    if let end = pet.focusEnd {
                        HStack {
                            Image(systemName: "headphones").foregroundStyle(finish.accent)
                            Text("Quiet until " + end.formatted(date: .omitted, time: .shortened))
                        }.accessibilityIdentifier("pet-focus-status")
                    }
                    Text("During a CoreWidgets focus session, your buddy puts on headphones and pauses walking, dancing and speech. Your chosen accessory returns afterwards. A completed session gets a small celebration; ending it early stays quiet.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Open Focus controls", action: openFocus).accessibilityIdentifier("pet-open-focus")
                        Spacer()
                        Button("Preview celebration", action: pet.previewCelebration)
                            .disabled(!pet.enabled || pet.napping || pet.focusing).accessibilityIdentifier("pet-preview-celebration")
                    }
                    Text("The preview only shows the animation. It doesn’t start or complete a session.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Character & movement") {
                    Text("Your pet steps away during full screen and returns to its route on the desktop.")
                        .font(.caption).foregroundStyle(.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                        ForEach(CompanionSkin.allCases.filter { $0 != .custom || pet.customImage != nil }) { skin in
                            Button { pet.setSkin(skin) } label: {
                                HStack(spacing: 4) {
                                    let image = skin == .custom ? pet.customImage : nil
                                    Image(decorative: image ?? CompanionArtwork.sprite(skin, monochrome: finish == .monochrome), scale: 1)
                                        .interpolation(.none).resizable().scaledToFit().frame(width: 34, height: 26)
                                    Text(skin == .custom ? "Custom" : skin.title).font(.callout)
                                    if !skin.isFree { ProBadge() }
                                }
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: skin == pet.skin ? 0.23 : 0.14)))
                                .overlay { RoundedRectangle(cornerRadius: 8).stroke(skin == pet.skin ? finish.signal : .white.opacity(0.12), lineWidth: 1) }
                                .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("desk-pet-" + skin.rawValue)
                            .accessibilityAddTraits(skin == pet.skin ? .isSelected : [])
                        }
                    }
                    LabeledContent("Custom character") { Button("Import PNG…", action: pet.importArtwork) }
                    Picker("Pet size", selection: Binding(get: { pet.size }, set: pet.setSize)) {
                        ForEach(CompanionSize.allCases) { size in
                            Text(size.rawValue.capitalized).tag(size)
                        }
                    }.pickerStyle(.segmented).accessibilityIdentifier("desk-pet-size")
                    Picker("Walking pace", selection: Binding(get: { pet.pace }, set: pet.setPace)) {
                        ForEach(CompanionPace.allCases) { Text($0.rawValue.capitalized).tag($0) }
                    }.pickerStyle(.segmented)
                }
                Section("Walking route") {
                    Picker("Destination", selection: Binding(get: { pet.selected }, set: pet.select)) {
                        Text("Under the notch").tag(CompanionDestination.notch)
                        Text("Around Live Music").tag(CompanionDestination.liveMusic)
                        Text("Along the Dock").tag(CompanionDestination.dock)
                        ForEach(Array(pet.zones.enumerated()), id: \.element.id) { index, area in
                            Text("Widget area \(index + 1)").tag(CompanionDestination.widget(area.id))
                        }
                    }.accessibilityIdentifier("desk-pet-route")
                    if pet.selected == .dock {
                        LabeledContent("Walking distance") {
                            Slider(value: Binding(get: { max(0.04, pet.dockSpan) }, set: pet.setDockSpan), in: 0.04...1, step: 0.02)
                                .frame(width: 145).accessibilityLabel("Dock walking distance")
                        }
                        Button("Fit to my Dock…", action: pet.fitDock).accessibilityIdentifier("desk-pet-fit-dock")
                        if pet.hasDockFit {
                            Button("Restore automatic route", action: pet.resetDockFit)
                                .accessibilityIdentifier("desk-pet-auto")
                        }
                        Text("Feet follow the visible Dock edge automatically. Fit the route to choose where your pet turns.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if case let .widget(id) = pet.selected {
                        Button("Remove selected area") { pet.remove(id) }
                    } else if pet.selected == .liveMusic && !player.enabled {
                        Button("Show Live Music") { player.setEnabled(true) }
                    } else if pet.selected == .notch && !notchEnabled {
                        Text("Enable Notch in General to use this route.").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Mark a widget on the desktop…", action: pet.markWidget)
                        .disabled(pet.zones.count >= 4).accessibilityIdentifier("desk-pet-mark")
                    Text("Drag around a widget or group. Mark a new area if you move the widgets. You can save four areas.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Pet chatter") {
                    Toggle("Speech bubbles", isOn: Binding(get: { pet.bubblesEnabled }, set: pet.setBubbles))
                        .accessibilityIdentifier("pet-bubbles-toggle")
                    Button("Preview a message", action: pet.previewMessage)
                        .disabled(!pet.canSpeak || !pet.bubblesEnabled)
                        .accessibilityIdentifier("pet-preview-message")
                    if let meal = pet.mealStatus {
                        LabeledContent("Musical meal", value: meal).accessibilityIdentifier("pet-meal-status")
                    }
                    Text(pet.personality.chatter + ", and one musical meal each day. Focus time stays quiet. Play a track in connected Apple Music to feed your pet and see it dance.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let message = pet.message { Text(message).font(.callout) }
            }.formStyle(.grouped)
        }
    }
}

struct PetNameEditor: View {
    let name: String
    let placeholder: String
    let save: (String) -> Void
    @State private var draft = ""

    private func commit() {
        let clean = PetIdentity.cleanName(draft)
        save(clean)
        draft = clean
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField(placeholder, text: $draft).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Pet name").accessibilityIdentifier("pet-name")
                    .onSubmit(commit)
                Button("Save", action: commit).buttonStyle(ControlButton(small: true))
                    .disabled(PetIdentity.cleanName(draft) == name).accessibilityIdentifier("pet-name-save")
            }
            Text("Up to 20 characters. Leave empty to use the character’s name.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.onAppear { draft = name }.onChange(of: name) { _, value in draft = value }
    }
}

private struct PetWardrobePicker: View {
    let pet: DeskCompanion
    let monochrome: Bool
    @Environment(\.coreFinish) private var finish
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(PetWearable.allCases) { item in
                Button { pet.setAccessory(item) } label: {
                    VStack(spacing: 7) {
                        let base = pet.skin == .custom ? pet.customImage ?? CompanionArtwork.sprite(.pip, monochrome: monochrome)
                            : CompanionArtwork.sprite(pet.skin, monochrome: monochrome)
                        Image(decorative: PetWearables.apply(item, to: base, skin: pet.skin, monochrome: monochrome), scale: 1)
                            .resizable().interpolation(.none).scaledToFit().frame(width: 42, height: 42)
                        HStack(spacing: 4) {
                            Text(item.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                            if item != .none { ProBadge() }
                        }
                    }.foregroundStyle(.white).padding(.vertical, 10).frame(maxWidth: .infinity)
                        .background(Color(white: item == pet.accessory ? 0.19 : 0.10), in: RoundedRectangle(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(item == pet.accessory ? finish.signal : .white.opacity(0.14), lineWidth: item == pet.accessory ? 1.5 : 1) }
                }.buttonStyle(.plain).accessibilityLabel(item.title)
                    .accessibilityAddTraits(item == pet.accessory ? .isSelected : [])
                    .accessibilityIdentifier("pet-wear-" + item.rawValue)
            }
        }
    }
}

struct AppShortcut: Codable, Identifiable, Equatable {
    let id: String
    let name: String
}

@MainActor @Observable
final class DeskShortcuts {
    private let key: String
    private var groups: [String: [AppShortcut]]
    var message: String?
    init() {
        #if DEBUG
        let suffix = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_SETTINGS"].map { "-" + $0 } ?? ""
        #else
        let suffix = ""
        #endif
        key = "core-app-shortcuts-v1" + suffix
        groups = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: [AppShortcut]].self, from: $0) } ?? [:]
    }
    func items(_ layout: String?) -> [AppShortcut] { groups[layout ?? "manual"] ?? [] }

    nonisolated static func installedApps() -> [AppShortcut] {
        let files = FileManager.default
        let roots = files.urls(for: .applicationDirectory, in: [.localDomainMask, .systemDomainMask, .userDomainMask])
        var seen = Set<String>()
        return (roots + roots.map { $0.appending(path: "Utilities") }).flatMap {
            (try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        }.compactMap { url -> AppShortcut? in
            guard url.pathExtension == "app", let id = Bundle(url: url)?.bundleIdentifier, seen.insert(id).inserted else { return nil }
            return AppShortcut(id: id, name: url.deletingPathExtension().lastPathComponent)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func choose(for layout: String?) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Add Shortcut"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier, NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil else {
            message = "macOS could not find an installed application at that location."
            return
        }
        add(AppShortcut(id: id, name: url.deletingPathExtension().lastPathComponent), to: layout)
    }

    func add(_ item: AppShortcut, to layout: String?) {
        let current = items(layout)
        guard !current.contains(where: { $0.id == item.id }) else { message = "This app is already in this layout."; return }
        guard current.count < 6 else { return }
        groups[layout ?? "manual"] = current + [item]
        save()
    }

    func remove(_ shortcut: AppShortcut, from layout: String?) {
        groups[layout ?? "manual"] = items(layout).filter { $0.id != shortcut.id }
        save()
    }

    func discard(layout: String) { groups.removeValue(forKey: layout); save() }

    private func save() {
        message = nil
        if let data = try? JSONEncoder().encode(groups) { UserDefaults.standard.set(data, forKey: key) }
    }

    func launch(_ shortcut: AppShortcut) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: shortcut.id) else {
            reportUnavailable(shortcut)
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { Task { @MainActor in self.reportUnavailable(shortcut) } }
        }
    }

    private func reportUnavailable(_ item: AppShortcut) {
        let alert = NSAlert()
        alert.messageText = "Couldn’t open " + item.name
        alert.informativeText = "Check that the application is installed. You can change this shortcut in CoreWidgets Settings."
        alert.runModal()
    }
}

struct ShortcutSettings: View {
    let controller: QuickPanelController
    @State private var layout: String?
    @State private var choosing = false
    var body: some View {
        Form {
            Section {
                Picker("Notch layout", selection: $layout) {
                    Text("Manual Layout").tag(String?.none)
                    ForEach(controller.presets.all) { Text($0.name).tag(Optional($0.id)) }
                }.accessibilityIdentifier("shortcut-layout")
            }
            Section("App shortcuts") {
                let items = controller.shortcuts.items(layout)
                if items.isEmpty {
                    Label("Choose apps to open from this notch layout.", systemImage: "square.grid.2x2")
                        .foregroundStyle(.secondary)
                }
                ForEach(items) { item in
                    HStack {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.id) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24)
                        }
                        Text(item.name)
                        Spacer()
                        Button { controller.shortcuts.remove(item, from: layout) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Remove " + item.name)
                    }
                }
                Button("Add application…") { choosing = true }
                    .disabled(items.count >= 6).accessibilityIdentifier("shortcut-add")
                if let issue = controller.shortcuts.message { Text(issue).font(.caption) }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            layout = controller.shortcutSettingsScene ?? controller.presets.selectedID
            controller.shortcutSettingsScene = nil
        }
        .sheet(isPresented: $choosing) {
            ShortcutPicker(existing: Set(controller.shortcuts.items(layout).map(\.id)), choose: { item in
                controller.shortcuts.add(item, to: layout)
                choosing = false
            }, browse: {
                choosing = false
                Task { @MainActor in
                    await Task.yield()
                    controller.shortcuts.choose(for: layout)
                }
            })
        }
    }
}

private struct ShortcutPicker: View {
    let existing: Set<String>
    let choose: (AppShortcut) -> Void
    let browse: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var installed: [AppShortcut] = []
    @State private var query = ""
    private var matches: [AppShortcut] {
        installed.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Add an application").font(.title2.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Search installed apps", text: $query).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("shortcut-search")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(matches) { item in
                        Button {
                            choose(item)
                        } label: {
                            HStack {
                                Text(item.name)
                                Spacer()
                                Image(systemName: existing.contains(item.id) ? "checkmark" : "plus").foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(existing.contains(item.id))
                        .accessibilityIdentifier("shortcut-pick-" + item.id)
                        Divider()
                    }
                    if matches.isEmpty && !query.isEmpty { Text("No matching applications").foregroundStyle(.secondary).padding(8) }
                }
            }
            Button("Browse other locations…", action: browse)
        }
        .padding(20).frame(width: 370, height: 370)
        .task { installed = await Task.detached(priority: .utility) { DeskShortcuts.installedApps() }.value }
    }
}
