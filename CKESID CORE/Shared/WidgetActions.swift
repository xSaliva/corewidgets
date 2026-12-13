import AppIntents
import WidgetKit

@MainActor
enum WidgetBackgroundExecution {
    static var onBegin: (() -> Void)?
    static var onEnd: (() -> Void)?
    static func begin() { onBegin?() }
    static func end() { onEnd?() }
}

enum MusicWidgetKinds {
    static let sleeve = "core.music.sleeve"
    static let all = ["core.music", sleeve]

    static func reload() {
        for kind in all { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }
}

enum WidgetPerformanceKind: String, AppEnum {
    case cpu, gpu

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Performance reading"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.cpu: "CPU", .gpu: "GPU"]
}

struct RefreshPerformanceWidget: AppIntent {
    static let title: LocalizedStringResource = "Refresh CPU or GPU"
    static let isDiscoverable = false

    @Parameter(title: "Reading") var kind: WidgetPerformanceKind

    init() {}
    init(_ kind: WidgetPerformanceKind) { self.kind = kind }

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetBackgroundExecution.begin()
        defer { WidgetBackgroundExecution.end() }
        WidgetCenter.shared.reloadTimelines(ofKind: "core.\(kind.rawValue)")
        return .result()
    }
}

@available(macOS 27.0, *)
struct ScanCacheWidget: AppIntent {
    static let title: LocalizedStringResource = "Scan Selected Cache"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    static let supportedModes: IntentModes = .background
    static let allowedExecutionTargets: IntentExecutionTargets = .main

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetBackgroundExecution.begin()
        defer { WidgetBackgroundExecution.end() }
        try await scan()
        return .result()
    }

    @MainActor
    private func scan() async throws {
        #if WIDGET_EXTENSION
        throw CoreError("Open CoreWidgets to use your authorized cache folder.")
        #else
        try await CoreModel.shared.cacheCleanup.scan()
        #endif
    }
}

@available(macOS 27.0, *)
struct EmptyTrashWidget: AppIntent {
    static let title: LocalizedStringResource = "Empty Trash"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    static let supportedModes: IntentModes = .background
    static let allowedExecutionTargets: IntentExecutionTargets = .main

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetBackgroundExecution.begin()
        defer { WidgetBackgroundExecution.end() }
        try await empty()
        return .result()
    }

    @MainActor
    private func empty() async throws {
        #if WIDGET_EXTENSION
        throw CoreError("Open CoreWidgets to use your Finder authorization.")
        #else
        try await CoreModel.shared.cacheCleanup.emptyTrash()
        #endif
    }
}

enum WidgetMusicAction: String, AppEnum {
    case previous, toggle, next, backTen, forwardTen

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Music control"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .previous: "Previous Track", .toggle: "Play or Pause", .next: "Next Track",
        .backTen: "Back 10 Seconds", .forwardTen: "Forward 10 Seconds"
    ]
}

struct WidgetMusicIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Control Music"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    @available(macOS 26.0, *)
    static let supportedModes: IntentModes = .background
    @available(macOS 27.0, *)
    static let allowedExecutionTargets: IntentExecutionTargets = .main

    @Parameter(title: "Action") var action: WidgetMusicAction

    init() {}

    init(_ action: WidgetMusicAction) {
        self.action = action
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetBackgroundExecution.begin()
        defer { WidgetBackgroundExecution.end() }
        try await controlMusic()
        return .result()
    }

    @MainActor
    private func controlMusic() async throws {
        #if WIDGET_EXTENSION
        // AudioPlaybackIntent routes execution to the app that owns Music's Automation approval.
        throw CoreError("The Music action must run in CoreWidgets.")
        #else
        try await CoreModel.shared.controlMusicFromWidget(action)
        #endif
    }
}

enum WidgetSoundAction: String, AppEnum {
    case lower, mute, raise

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Sound control"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .lower: "Lower Volume", .mute: "Toggle Mute", .raise: "Raise Volume"
    ]

    var volumeStep: Double? {
        switch self {
        case .lower: -0.0625
        case .raise: 0.0625
        case .mute: nil
        }
    }
}

struct WidgetSoundIntent: AppIntent {
    static let title: LocalizedStringResource = "Control Sound Output"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    @available(macOS 26.0, *)
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Action") var action: WidgetSoundAction

    init() {}

    init(_ action: WidgetSoundAction) {
        self.action = action
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetBackgroundExecution.begin()
        defer { WidgetBackgroundExecution.end() }
        let output = AudioHardware.readState(outputs: [])
        guard let device = output.current else { throw CoreError("No sound output is available.") }
        switch action {
        case .mute:
            guard let muted = output.muted, output.muteAdjustable else {
                throw CoreError("This sound output does not support mute.")
            }
            try AudioHardware.setMute(!muted, on: device)
        case .lower, .raise:
            guard let volume = output.volume, output.adjustable, let step = action.volumeStep else {
                throw CoreError("This sound output does not support volume adjustment.")
            }
            try AudioHardware.setVolume(volume + step, on: device)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "core.audio")
        WidgetCenter.shared.reloadTimelines(ofKind: "core.overview")
        MusicWidgetKinds.reload()
        return .result()
    }
}
