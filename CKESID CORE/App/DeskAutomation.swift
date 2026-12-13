import Foundation
import Observation

enum DeskStarter: String, CaseIterable, Identifiable {
    case music, work, minimal
    var id: Self { self }
    var title: String { rawValue.capitalized }
    var icon: String { switch self { case .music: "opticaldisc"; case .work: "timer"; case .minimal: "circle.lefthalf.filled" } }
    var subtitle: String {
        switch self {
        case .music: "A little listening room."
        case .work: "Room for your next good idea."
        case .minimal: "Just the essentials."
        }
    }
    var detail: String {
        switch self {
        case .music: "Music + Sound in the notch, a compact live player and a listening bar."
        case .work: "Calendar + Focus in the notch, with your session and clock along the desktop."
        case .minimal: "A small clock and sound bar. The notch and live player stay hidden."
        }
    }
    var modules: [Module] {
        switch self { case .music: [.music, .audio]; case .work: [.calendar, .cpu]; case .minimal: [.audio, .power] }
    }
    var dials: [Module] {
        switch self {
        case .music: [.audio, .power, .cpu, .storage]
        case .work: [.cpu, .network, .power, .storage]
        case .minimal: [.power, .audio, .storage, .cpu]
        }
    }

    // Free versions of the starters: no Desktop Bar and no Pro instruments. Work is a Pro setup.
    var needsPro: Bool { self == .work }
    func modules(pro: Bool) -> [Module] {
        pro ? modules : (self == .minimal ? [.audio, .power] : modules.filter { !$0.needsPro })
    }
    func dials(pro: Bool) -> [Module] {
        guard !pro else { return dials }
        var result = dials.filter { !$0.needsPro }
        for spare in Module.instruments where result.count < 4 && !result.contains(spare) { result.append(spare) }
        return result
    }
    func detail(pro: Bool) -> String {
        guard !pro else { return detail }
        switch self {
        case .music: return "Music + Sound in the notch and a compact live player. CoreWidgets Pro adds a listening bar."
        case .work: return detail + " Part of CoreWidgets Pro."
        case .minimal: return "Sound and battery in a quiet notch. The live player stays hidden. CoreWidgets Pro adds a small clock and sound bar."
        }
    }
    func showsNotch(pro: Bool) -> Bool { self != .minimal || !pro }
}

enum DeskPreferenceKey {
    static func make(_ base: String) -> String {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_SETTINGS"] { return base + "-test-" + test }
        #endif
        return base
    }
}

@MainActor @Observable final class DeskSetupProgress {
    private let defaults: UserDefaults
    private let key: String
    private let existingDesk: Bool
    private(set) var completed: Bool

    init(defaults: UserDefaults = .standard, key: String = DeskPreferenceKey.make("core-desk-setup-v1"), existingDesk: Bool? = nil) {
        self.defaults = defaults
        self.key = key
        self.existingDesk = existingDesk ?? ["core-desk-scenes", "core-panel-modules-presets", "core-overview-dials", "core-desktop-bar-v1"]
            .contains { defaults.object(forKey: $0) != nil }
        completed = defaults.bool(forKey: key)
    }

    var shouldOffer: Bool { !completed && !existingDesk }
    func finish() { completed = true; defaults.set(true, forKey: key) }
}

struct SmartLayoutPreferences: Codable, Equatable {
    var enabled = false
    var focus: String?
    var externalDisplay: String?
    var battery: String?

    enum CodingKeys: String, CodingKey { case enabled, focus, externalDisplay, battery }
    init() {}
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        func layout(_ key: CodingKeys) -> String? {
            guard let value = try? values.decodeIfPresent(String.self, forKey: key), !value.isEmpty, value.count <= 128 else { return nil }
            return value
        }
        focus = layout(.focus); externalDisplay = layout(.externalDisplay); battery = layout(.battery)
    }
}

@MainActor @Observable final class SmartLayoutSettings {
    private let defaults: UserDefaults
    private let key: String
    private(set) var preferences: SmartLayoutPreferences
    @ObservationIgnored var onChange: (() -> Void)?

    init(defaults: UserDefaults = .standard, key: String = DeskPreferenceKey.make("core-smart-layouts-v1")) {
        self.defaults = defaults; self.key = key
        preferences = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(SmartLayoutPreferences.self, from: $0) } ?? .init()
    }

    // A previously chosen audio-output rule keeps working after this upgrade.
    func migrateAudioRules(hasAssignments: Bool) {
        guard defaults.object(forKey: key) == nil, hasAssignments else { return }
        setEnabled(true)
    }
    func setEnabled(_ value: Bool) {
        if value, !ProGate.allows(.layouts) { return }
        update { $0.enabled = value }
    }
    func assign(_ id: String?, to keyPath: WritableKeyPath<SmartLayoutPreferences, String?>) {
        update { $0[keyPath: keyPath] = id }
    }
    func removeLayout(_ id: String) {
        update {
            if $0.focus == id { $0.focus = nil }
            if $0.externalDisplay == id { $0.externalDisplay = nil }
            if $0.battery == id { $0.battery = nil }
        }
    }
    private func update(_ change: (inout SmartLayoutPreferences) -> Void) {
        var next = preferences; change(&next)
        guard next != preferences, let data = try? JSONEncoder().encode(next) else { return }
        preferences = next; defaults.set(data, forKey: key); onChange?()
    }
}

struct SmartLayoutContext: Equatable {
    var focusing = false
    var externalDisplay = false
    var onBattery: Bool?
    var audioOutput: String?
}

enum SmartLayoutReason: Equatable {
    case focus, externalDisplay, audioOutput(String), battery
    var title: String {
        switch self {
        case .focus: "Your focus session is active."
        case .externalDisplay: "An external display is connected."
        case .audioOutput: "Your audio output has a saved layout."
        case .battery: "Your Mac is running on battery."
        }
    }
}

struct SmartLayoutChoice: Equatable {
    let layout: String
    let reason: SmartLayoutReason

    static func choose(preferences: SmartLayoutPreferences, context: SmartLayoutContext,
                       audioLayout: String?, available: Set<String>) -> Self? {
        guard preferences.enabled else { return nil }
        let candidates: [(Bool, String?, SmartLayoutReason)] = [
            (context.focusing, preferences.focus, .focus),
            (context.externalDisplay, preferences.externalDisplay, .externalDisplay),
            (context.audioOutput != nil, audioLayout, .audioOutput(context.audioOutput ?? "")),
            (context.onBattery == true, preferences.battery, .battery)
        ]
        for (matches, layout, reason) in candidates {
            if matches, let layout, available.contains(layout) { return .init(layout: layout, reason: reason) }
        }
        return nil
    }
}

// Runtime only: one active choice, one manual hold, no activity log or polling.
struct SmartLayoutPolicy {
    enum Effect: Equatable { case none, apply(SmartLayoutChoice), restore }
    private(set) var active: SmartLayoutChoice?
    private(set) var held: SmartLayoutChoice?

    mutating func review(_ next: SmartLayoutChoice?) -> Effect {
        if let held {
            if held == next { return .none }
            self.held = nil
        }
        guard next != active else { return .none }
        let previous = active; active = next
        if let next { return .apply(next) }
        return previous == nil ? .none : .restore
    }
    mutating func yield(to choice: SmartLayoutChoice?) { active = nil; held = choice }
    mutating func resume() { held = nil }
}

struct SmartLayoutNotice {
    let title: String
    let detail: String
}
