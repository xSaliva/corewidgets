import AppKit
import SwiftUI

enum DeskSceneLead: String, Codable, CaseIterable {
    case music, work, laptop

    var title: String {
        switch self {
        case .music: "Music + Sound"
        case .work: "Calendar + Focus"
        case .laptop: "Power + Storage"
        }
    }

    static func suggested(for presets: NotchPresets) -> Self {
        if let id = presets.selectedID, let builtIn = Self(rawValue: id) { return builtIn }
        guard presets.selectedID != nil else { return .music }
        for module in presets.layout.modules {
            switch module {
            case .music, .audio: return .music
            case .calendar: return .work
            case .power, .storage: return .laptop
            default: continue
            }
        }
        return .music
    }
}

struct DeskArrangement: Codable, Equatable {
    var playerEnabled: Bool
    var playerLayout: DesktopMusicLayout
    var playerPosition: String?
    var displayAnchor: DeskDisplayAnchor?
    var artwork: MusicAppearance
    var speech: Bool
    var bar: DesktopBarConfiguration?
    var notchEnabled: Bool?
    var notchDisplay: PanelDisplay?
    var notchArtwork: MusicAppearance?
    var dials: [Module]?
    var pet: DeskPetArrangement?
    var finish: CoreFinish?
    var playerScale: Double?
    var dashboard: DeskWindowPlacement?

    func startingArrangement(for lead: DeskSceneLead) -> Self {
        var copy = self
        if lead == .work {
            copy.playerEnabled = false
            copy.speech = false
        }
        return copy
    }
}

struct DeskWindowPlacement: Codable, Equatable {
    var size: CGSize
    var anchor: DeskDisplayAnchor?

    @MainActor static var window: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue == "dashboard" }
    }
    @MainActor static func current() -> Self? {
        guard let window, let screen = window.screen else { return nil }
        return Self(size: window.frame.size, anchor: DeskDisplayAnchor(display: screen.companionID,
                    origin: window.frame.origin, size: window.frame.size, visible: screen.visibleFrame))
    }
    @MainActor static func resize(_ size: CGSize) {
        guard let window, let screen = window.screen else { return }
        let fitted = fit(size, to: screen.visibleFrame)
        let origin = CGPoint(x: min(max(window.frame.minX, screen.visibleFrame.minX), screen.visibleFrame.maxX - fitted.width),
                             y: min(max(screen.visibleFrame.minY, window.frame.maxY - fitted.height), screen.visibleFrame.maxY - fitted.height))
        window.setFrame(CGRect(origin: origin, size: fitted), display: true)
    }
    @MainActor func apply() {
        guard let window = Self.window, let screen = NSScreen.screens.first(where: { $0.companionID == anchor?.display })
            ?? window.screen ?? NSScreen.screens.first else { return }
        let fitted = Self.fit(size, to: screen.visibleFrame)
        let origin = anchor?.origin(size: fitted, visible: screen.visibleFrame)
            ?? CGPoint(x: screen.visibleFrame.midX - fitted.width / 2, y: screen.visibleFrame.midY - fitted.height / 2)
        window.setFrame(CGRect(origin: origin, size: fitted), display: true)
    }
    private static func fit(_ size: CGSize, to bounds: CGRect) -> CGSize {
        CGSize(width: min(bounds.width, max(840, size.width.isFinite ? size.width : 1080)),
               height: min(bounds.height, max(620, size.height.isFinite ? size.height : 760)))
    }
}

struct DeskPetArrangement: Codable, Equatable {
    var enabled: Bool
    var skin: CompanionSkin
    var size: CompanionSize
    var pace: CompanionPace
    var route: CompanionDestination
    var identity: PetIdentity?
}

struct PersonalDeskFile: Codable {
    var version = 1
    var name: String
    var modules: [Module]
    var arrangement: DeskArrangement
    var lead: DeskSceneLead?
}

struct DeskSceneMemory: Codable, Equatable {
    var leads: [String: DeskSceneLead] = [:]
    var arrangements: [String: DeskArrangement] = [:]
    var baseline: DeskArrangement?
}

struct DeskCheckpoint: Codable {
    let arrangement: DeskArrangement
    let presets: NotchPresets
    let memory: DeskSceneMemory
    let hover: Bool
    let glances: Bool

    @MainActor init?(_ panel: QuickPanelController) {
        guard let current = panel.deskScenes.snapshot() else { return nil }
        arrangement = current; presets = panel.presets; memory = panel.deskScenes.memory
        hover = panel.opensOnHover; glances = panel.showsGlances
    }

    @MainActor func restore(_ panel: QuickPanelController, keepWindow: Bool = false) {
        panel.restoreDeskPresets(presets)
        panel.deskScenes.restoreMemory(memory)
        var value = arrangement
        if keepWindow { value.dashboard = nil }
        panel.deskScenes.apply(value)
        panel.setOpensOnHover(hover); panel.setShowsGlances(glances)
    }
}

@MainActor @Observable
final class DeskSceneLibrary {
    private let storageKey: String
    private var saved: DeskSceneMemory
    @ObservationIgnored private weak var panel: QuickPanelController?
    @ObservationIgnored private weak var model: CoreModel?
    @ObservationIgnored private weak var player: DesktopMusicController?

    init() {
        var key = "core-desk-scenes"
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_SETTINGS"] { key += "-test-" + test }
        #endif
        storageKey = key
        saved = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(DeskSceneMemory.self, from: $0) } ?? DeskSceneMemory()
    }

    func install(panel: QuickPanelController, model: CoreModel, player: DesktopMusicController) {
        self.panel = panel
        self.model = model
        self.player = player
    }

    var remembersDesktop: Bool { saved.baseline != nil }
    var memory: DeskSceneMemory { saved }
    func restoreMemory(_ value: DeskSceneMemory) { if saved != value { saved = value; persist() } }

    func arrangement(for id: String) -> DeskArrangement? {
        if let saved = saved.arrangements[id] { return saved }
        guard let base = saved.baseline ?? snapshot() else { return nil }
        if let starter = DeskStarter(rawValue: id) { return starter.arrangement(from: base, pro: ProStore.shared.isPro) }
        return base.startingArrangement(for: id == "laptop" ? .laptop : .music)
    }

    private func key(_ selection: NotchPresets) -> String { selection.selectedID ?? "manual" }

    func lead(for selection: NotchPresets) -> DeskSceneLead {
        saved.leads[key(selection)] ?? .suggested(for: selection)
    }

    func setLead(_ lead: DeskSceneLead, for selection: NotchPresets) {
        saved.leads[key(selection)] = lead
        persist()
    }

    func rememberDesktop(_ remember: Bool) {
        guard remembersDesktop != remember, let panel, let current = snapshot() else { return }
        let selection = panel.presets
        let id = key(selection)
        if remember {
            saved.baseline = current
            let next = saved.arrangements[id] ?? current.startingArrangement(for: lead(for: selection))
            saved.arrangements[id] = next
            persist()
            apply(next)
        } else if let original = saved.baseline {
            saved.arrangements[id] = current
            saved.baseline = nil
            persist()
            apply(original)
        }
    }

    func switchScene(from old: NotchPresets, to next: NotchPresets) {
        guard let baseline = saved.baseline, key(old) != key(next), let current = snapshot() else { return }
        saved.arrangements[key(old)] = current
        let id = key(next)
        let arrangement: DeskArrangement
        if let remembered = saved.arrangements[id] { arrangement = remembered }
        else if let newID = next.selectedID, !old.all.contains(where: { $0.id == newID }) {
            // Saving a new custom preset captures the arrangement the user just designed.
            arrangement = current
        } else {
            arrangement = baseline.startingArrangement(for: lead(for: next))
        }
        saved.arrangements[id] = arrangement
        persist()
        apply(arrangement)
    }

    func remove(_ id: String) {
        saved.leads.removeValue(forKey: id)
        saved.arrangements.removeValue(forKey: id)
        persist()
    }

    func snapshot() -> DeskArrangement? {
        guard let player, let panel, let model else { return nil }
        let layout = DesktopMusicStore.read(.layout) ?? player.layout
        let position: String? = DesktopMusicStore.read(.position)
        let anchor = position.flatMap { text -> DeskDisplayAnchor? in
            let origin = NSPointFromString(text)
            let size = player.size
            let center = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) else {
                let previous = saved.arrangements[key(panel.presets)]
                return previous?.playerPosition == text ? previous?.displayAnchor : nil
            }
            return DeskDisplayAnchor(display: screen.companionID, origin: origin, size: size, visible: screen.visibleFrame)
        }
        return DeskArrangement(playerEnabled: DesktopMusicStore.read(.enabled) ?? player.enabled,
                               playerLayout: layout, playerPosition: position, displayAnchor: anchor,
                               artwork: DesktopMusicStore.read(.artwork) ?? model.services.desktopMusicAppearance,
                               speech: panel.pet.bubblesEnabled, bar: panel.desktopBar.sceneConfiguration,
                               notchEnabled: panel.showsNotchTab, notchDisplay: panel.display,
                               notchArtwork: model.services.notchMusicAppearance,
                               dials: model.overviewLayout.modules,
                               pet: DeskPetArrangement(enabled: panel.pet.enabled, skin: panel.pet.skin,
                                       size: panel.pet.size, pace: panel.pet.pace, route: panel.pet.selected, identity: panel.pet.identity),
                               finish: model.finish, playerScale: DesktopMusicStore.read(.scale) ?? player.scale,
                               dashboard: DeskWindowPlacement.current())
    }

    func apply(_ arrangement: DeskArrangement) {
        guard let player, let panel, let model else { return }
        if let dashboard = arrangement.dashboard { dashboard.apply() }
        // A drag or appearance change in the companion can precede its file watcher callback.
        player.reloadPreferences()
        if !arrangement.playerEnabled { player.setEnabled(false) }
        player.setLayout(arrangement.playerLayout)
        player.setScale(arrangement.playerScale ?? 1)
        model.services.setMusicAppearance(arrangement.artwork, for: .desktop)
        var position = arrangement.playerPosition
        if let anchor = arrangement.displayAnchor,
           let screen = NSScreen.screens.first(where: { $0.companionID == anchor.display }) {
            position = NSStringFromPoint(anchor.origin(size: player.size, visible: screen.visibleFrame))
        }
        if DesktopMusicStore.read(.position, as: String.self) != position { player.restoreScenePosition(position) }
        if arrangement.playerEnabled { player.setEnabled(true) }
        if let bar = arrangement.bar { panel.desktopBar.restoreConfiguration(bar) }
        if let enabled = arrangement.notchEnabled { panel.setNotchEnabled(enabled) }
        if let display = arrangement.notchDisplay { panel.setDisplay(display) }
        if let artwork = arrangement.notchArtwork { model.services.setMusicAppearance(artwork, for: .notch) }
        if let dials = arrangement.dials { model.restoreDeskDials(dials) }
        if let finish = arrangement.finish { model.setFinish(finish) }
        if let pet = arrangement.pet {
            if let identity = pet.identity { panel.pet.restoreIdentity(identity) }
            panel.pet.setSkin(pet.skin)
            panel.pet.setSize(pet.size)
            panel.pet.setPace(pet.pace)
            // Widget routes refer to local marked areas and must exist on this Mac.
            if case let .widget(id) = pet.route {
                if panel.pet.zones.contains(where: { $0.id == id }) { panel.pet.select(pet.route) }
            } else { panel.pet.select(pet.route) }
            panel.pet.setEnabled(pet.enabled)
        }
        if panel.pet.bubblesEnabled != arrangement.speech { panel.pet.setBubbles(arrangement.speech) }
    }

    func captureCurrent() {
        guard let panel, let current = snapshot() else { return }
        if saved.baseline == nil { saved.baseline = current }
        saved.arrangements[key(panel.presets)] = current
        persist()
    }

    func updateLayoutFromCurrent(_ id: String) {
        guard let panel, panel.presets.custom.contains(where: { $0.id == id }), let current = snapshot() else { return }
        let lead = lead(for: panel.presets)
        panel.updatePreset(id)
        saved.arrangements[id] = current
        saved.leads[id] = lead
        persist()
        apply(current)
    }

    func exported() -> PersonalDeskFile? {
        guard let panel, var current = snapshot() else { return nil }
        current.playerPosition = nil
        return PersonalDeskFile(name: panel.presets.selected?.name ?? "My Desk",
                                modules: panel.layout.modules, arrangement: current, lead: lead(for: panel.presets))
    }

    func importFile(_ data: Data) throws {
        guard data.count <= 128 * 1024 else { throw CoreError("Choose a CoreWidgets layout smaller than 128 KB.") }
        let file = try JSONDecoder().decode(PersonalDeskFile.self, from: data)
        guard file.version == 1, file.modules.count <= Module.panelModules.count,
              file.modules.allSatisfy({ Module.panelModules.contains($0) }), !file.modules.isEmpty,
              file.arrangement.bar?.pins.count ?? 0 <= 32,
              let panel else { throw CoreError("This layout cannot be opened by this version of CoreWidgets.") }
        let base = String(file.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !base.isEmpty else { throw CoreError("The layout needs a name.") }
        var name = base, suffix = 2
        while !panel.presets.canSaveName(name) { name = base + " \(suffix)"; suffix += 1 }
        panel.replaceDeskModules(file.modules)
        panel.savePreset(name)
        if let id = panel.presets.selectedID {
            saved.arrangements[id] = file.arrangement
            saved.leads[id] = file.lead ?? .suggested(for: panel.presets)
        }
        if saved.baseline == nil { saved.baseline = snapshot() }
        persist()
        apply(file.arrangement)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: storageKey) }
    }
}
