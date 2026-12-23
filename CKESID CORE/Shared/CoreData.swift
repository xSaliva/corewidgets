import Foundation

enum CoreAppearance: String, CaseIterable, Identifiable, Codable, Sendable {
    case system, light, dark

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

enum CoreFinish: String, Codable, CaseIterable, Identifiable, Sendable {
    case graphite, monochrome
    var id: Self { self }
    var title: String { self == .graphite ? "Graphite & Yellow" : "Monochrome" }
}

enum Module: String, CaseIterable, Codable, Identifiable, Sendable {
    case overview, audio, power, network, storage, music, calendar, cpu, gpu, cleanup, reminders, weather, timer, assistant, month, days, ideas

    static let instruments: [Self] = [.audio, .power, .network, .storage]
    /// CPU, GPU, Calendar and cache cleanup are part of CoreWidgets Pro.
    var needsPro: Bool { self == .cpu || self == .gpu || self == .calendar || self == .cleanup }
    static let panelModules = instruments + [.music, .calendar, .month, .days, .reminders, .weather, .timer, .assistant, .cpu, .gpu, .ideas]
    var id: Self { self }
    var title: String {
        switch self {
        case .cpu, .gpu: rawValue.uppercased()
        case .assistant: "Ask Claude"
        case .days: "Days Left"
        case .ideas: "What’s Next"
        default: rawValue.capitalized
        }
    }
    var panelTitle: String { self == .audio ? "Sound" : title }
    var link: URL { URL(string: "ckesid-core://open/\(rawValue)")! }

    init?(link: URL) {
        guard link.scheme == "ckesid-core", link.host == "open",
              link.pathComponents.count == 2 else { return nil }
        self.init(rawValue: link.lastPathComponent)
    }

    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .audio: "speaker.wave.2"
        case .power: "battery.75percent"
        case .network: "wifi"
        case .storage: "internaldrive"
        case .music: "music.note"
        case .calendar: "calendar"
        case .cpu: "cpu"
        case .gpu: "square.3.layers.3d"
        case .cleanup: "trash"
        case .reminders: "checklist"
        case .weather: "cloud.sun"
        case .timer: "timer"
        case .assistant: "sparkles"
        case .month: "calendar.badge.clock"
        case .days: "circle.grid.3x3.fill"
        case .ideas: "hand.thumbsup"
        }
    }
}

struct PanelLayout: Equatable, Sendable {
    private(set) var modules: [Module]

    init(_ modules: [Module] = [.audio, .power, .network, .storage]) {
        var seen = Set<Module>()
        self.modules = modules.filter { Module.panelModules.contains($0) && seen.insert($0).inserted }
    }

    mutating func toggle(_ module: Module) {
        guard Module.panelModules.contains(module) else { return }
        if let index = modules.firstIndex(of: module) { modules.remove(at: index) }
        else { modules.append(module) }
    }

    mutating func move(_ module: Module, by offset: Int) {
        guard let index = modules.firstIndex(of: module), offset == -1 || offset == 1,
              modules.indices.contains(index + offset) else { return }
        modules.swapAt(index, index + offset)
    }

    var usesCompactStrip: Bool { modules.count >= 3 }
    var columns: Int { max(1, modules.count) }
    var rows: Int { modules.isEmpty ? 0 : 1 }
}

struct NotchPreset: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var name: String
    var modules: [Module]

    static let builtIn: [Self] = [
        .init(id: "music", name: "Music", modules: [.music, .audio]),
        .init(id: "work", name: "Work", modules: [.calendar, .reminders, .cpu]),
        .init(id: "laptop", name: "Laptop", modules: [.power, .network])
    ]
}

struct NotchPresets: Codable, Equatable, Sendable {
    private(set) var custom: [NotchPreset] = []
    private(set) var selectedID: String?
    private var manual: [Module]

    init(manual: PanelLayout = PanelLayout()) {
        self.manual = manual.modules
    }

    var all: [NotchPreset] { NotchPreset.builtIn + custom }
    var selected: NotchPreset? { all.first { $0.id == selectedID } }
    var layout: PanelLayout { PanelLayout(selected?.modules ?? manual) }

    mutating func select(_ id: String?) {
        guard id == nil || all.contains(where: { $0.id == id }) else { return }
        selectedID = id
    }

    mutating func edit(_ layout: PanelLayout) {
        guard self.layout != layout else { return }
        manual = layout.modules
        selectedID = nil
    }

    func canSaveName(_ input: String, except id: String? = nil) -> Bool {
        let name = Self.cleanName(input)
        guard !name.isEmpty, !Self.sameName(name, "Manual Layout") else { return false }
        return !all.contains { $0.id != id && Self.sameName($0.name, name) }
    }

    mutating func saveCurrent(named input: String) {
        guard canSaveName(input) else { return }
        let preset = NotchPreset(id: UUID().uuidString, name: Self.cleanName(input), modules: layout.modules)
        custom.append(preset)
        selectedID = preset.id
    }

    mutating func rename(_ id: String, to input: String) {
        guard let index = custom.firstIndex(where: { $0.id == id }), canSaveName(input, except: id) else { return }
        custom[index].name = Self.cleanName(input)
    }

    mutating func replaceModules(in id: String) {
        guard let index = custom.firstIndex(where: { $0.id == id }) else { return }
        custom[index].modules = layout.modules
        selectedID = id
    }

    mutating func remove(_ id: String) {
        guard let index = custom.firstIndex(where: { $0.id == id }) else { return }
        if selectedID == id {
            manual = layout.modules
            selectedID = nil
        }
        custom.remove(at: index)
    }

    private static func cleanName(_ input: String) -> String {
        input.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func sameName(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}

struct OverviewLayout: Equatable, Sendable {
    static let choices = Module.allCases.filter { ![.overview, .reminders, .timer, .assistant, .month, .days, .ideas].contains($0) }
    static let slotCount = 4

    private(set) var modules: [Module]

    init(_ preferred: [Module] = Module.instruments) {
        var seen = Set<Module>()
        modules = Array((preferred + Module.instruments)
            .filter { Self.choices.contains($0) && seen.insert($0).inserted }
            .prefix(Self.slotCount))
    }

    mutating func select(_ module: Module, at index: Int) {
        guard modules.indices.contains(index), Self.choices.contains(module), modules[index] != module else { return }
        if let existing = modules.firstIndex(of: module) {
            modules.swapAt(index, existing)
        } else {
            modules[index] = module
        }
    }
}

struct Battery: Codable, Equatable, Sendable {
    let percent: Int?
    let state: String
    let minutes: Int?
    let cycles: Int?
    let health: Int?
    let condition: String?
}

struct Capacity: Codable, Equatable, Sendable {
    let total: Int64
    let free: Int64

    init?(total: Int64, free: Int64) {
        guard total > 0, free >= 0, free <= total else { return nil }
        self.total = total
        self.free = free
    }

    var used: Int64 { total - free }
    var fraction: Double { Double(used) / Double(total) }
}

/// A rolling minute of real observations. A gap starts a new trace after sleep or navigation.
struct ActivityTrace: Equatable {
    struct Point: Equatable {
        let date: Date
        let value: Double
    }

    private(set) var points: [Point] = []
    var average: Double? { points.isEmpty ? nil : points.reduce(0) { $0 + $1.value } / Double(points.count) }
    var peak: Double? { points.map(\.value).max() }

    mutating func record(_ fraction: Double?, at date: Date) {
        guard let fraction, fraction.isFinite, (0...1).contains(fraction) else {
            points.removeAll(keepingCapacity: true)
            return
        }
        if let last = points.last, !(0...3).contains(date.timeIntervalSince(last.date)) {
            points.removeAll(keepingCapacity: true)
        }
        points.removeAll { date.timeIntervalSince($0.date) >= 60 || $0.date == date }
        points.append(Point(date: date, value: fraction))
        if points.count > 60 { points.removeFirst(points.count - 60) }
    }
}

struct FocusSession: Equatable, Codable {
    let start: Date
    let end: Date
    var deskName: String?
    var keepAwake: Bool?

    init?(minutes: Int, now: Date = .now) {
        guard [15, 25, 50].contains(minutes) else { return nil }
        start = now
        end = now.addingTimeInterval(Double(minutes) * 60)
    }

    init?(until deadline: Date, now: Date = .now) {
        let duration = deadline.timeIntervalSince(now)
        guard duration > 0, duration <= 26 * 3600 else { return nil }
        start = now
        end = deadline
    }

    func isActive(at date: Date) -> Bool { date >= start && date < end }
}

/// Anchor a player to the same physical display when its global frame or resolution changes.
struct DeskDisplayAnchor: Equatable, Codable {
    let display: String
    private let x: Double
    private let y: Double

    init?(display: String, origin: CGPoint, size: CGSize, visible: CGRect) {
        guard !visible.isEmpty, origin.x.isFinite, origin.y.isFinite else { return nil }
        self.display = display
        let travelX = visible.width - size.width
        let travelY = visible.height - size.height
        x = travelX > 0 ? min(1, max(0, (origin.x - visible.minX) / travelX)) : 0
        y = travelY > 0 ? min(1, max(0, (origin.y - visible.minY) / travelY)) : 0
    }

    func origin(size: CGSize, visible: CGRect) -> CGPoint {
        CGPoint(x: (visible.minX + x * max(0, visible.width - size.width)).rounded(),
                y: (visible.minY + y * max(0, visible.height - size.height)).rounded())
    }
}

struct OutputLayouts: Codable, Equatable {
    private var assignments: [String: String] = [:]
    var isEmpty: Bool { assignments.isEmpty }

    func preset(for output: String?, in presets: NotchPresets) -> String? {
        guard let output, let id = assignments[output], presets.all.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    mutating func assign(_ preset: String?, to output: String) {
        assignments[output] = preset
    }

    mutating func removePreset(_ id: String) {
        assignments = assignments.filter { $0.value != id }
    }
}

struct InstrumentReading: Codable, Equatable, Sendable {
    let value: String
    let detail: String
    let fraction: Double?
    let notes: [String]
}

struct WidgetPlaybackPosition: Codable, Equatable, Sendable {
    let sampledAt: Date
    let elapsed: Double
    let duration: Double
}

struct CoreSnapshot: Codable, Equatable, Sendable {
    let time: Date
    let audio: InstrumentReading
    let power: InstrumentReading
    let network: InstrumentReading
    let storage: InstrumentReading
    var appearance: CoreAppearance? = nil
    var finish: CoreFinish? = nil
    var music: InstrumentReading? = nil
    var musicPlaying: Bool? = nil
    var musicPosition: WidgetPlaybackPosition? = nil
    var musicArtwork: Data? = nil
    var calendar: InstrumentReading? = nil
    var calendarDay: Date? = nil
    var weather: InstrumentReading? = nil

    subscript(module: Module) -> InstrumentReading {
        switch module {
        case .audio: audio
        case .power: power
        case .network: network
        case .storage: storage
        case .music: music ?? Self.awaitingSetup
        case .calendar: calendar ?? Self.awaitingSetup
        case .weather: weather ?? Self.awaitingSetup
        case .cpu, .gpu, .cleanup, .reminders, .timer, .assistant, .month, .days, .ideas: Self.awaitingSetup
        case .overview: .init(value: "CORE", detail: "Overview", fraction: nil, notes: [])
        }
    }

    private static let awaitingSetup = InstrumentReading(value: "—", detail: "Set up in CoreWidgets", fraction: nil, notes: [])

    static let groupID = Bundle.main.object(forInfoDictionaryKey: "CoreAppGroup") as? String

    static var file: URL? {
        guard let groupID, !groupID.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appending(path: "snapshot-v1.json")
    }

    static func read(from url: URL? = file) -> Self? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func write(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

struct WidgetMusicSnapshot: Codable, Equatable, Sendable {
    let reading: InstrumentReading?
    let playing: Bool?
    let position: WidgetPlaybackPosition?
    let artwork: Data?
    var sourceIdentifier: String? = nil
    var album: String? = nil

    private static var file: URL? {
        CoreSnapshot.file?.deletingLastPathComponent().appending(path: "music-widget-v1.json")
    }

    static func read() -> Self? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func differsFrom(_ previous: Self?, at date: Date) -> Bool {
        guard let previous else { return true }
        if sourceIdentifier != previous.sourceIdentifier || album != previous.album || reading != previous.reading || playing != previous.playing || artwork != previous.artwork { return true }
        guard let position, let old = previous.position else { return (position == nil) != (previous.position == nil) }
        let expected = old.elapsed + (previous.playing == true ? max(0, date.timeIntervalSince(old.sampledAt)) : 0)
        return position.duration != old.duration || abs(position.elapsed - min(old.duration, expected)) > 3
    }

    func write() throws {
        guard let file = Self.file else { throw CocoaError(.fileNoSuchFile) }
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}

struct CacheWidgetStatus: Codable, Equatable, Sendable {
    let folder: String
    let bytes: Int64?
    let files: Int?
    let updated: Date
    var needsFolder = false
    var emptyTrashEnabled: Bool?

    private static var file: URL? {
        CoreSnapshot.file?.deletingLastPathComponent().appending(path: "cache-scan-v1.json")
    }

    static func read() -> Self? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func write() throws {
        guard let file = Self.file else { throw CoreError("Widget storage unavailable.") }
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}

enum Measures {
    static func percent(_ fraction: Double) -> Int { Int((clamp(fraction) * 100).rounded()) }

    static func clamp(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 0 }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .decimal)
    }

    static func speed(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0, value < Double(Int64.max) else { return "—" }
        return "\(bytes(Int64(value)))/s"
    }

    static func dialValue(x: Double, y: Double) -> Double? {
        guard hypot(x, y) > 1 else { return nil }
        let degrees = atan2(x, -y) * 180 / .pi
        return clamp((degrees + 135) / 270)
    }

    static func uniqueInterface(_ names: [String]) -> String? {
        let unique = Set(names)
        return unique.count == 1 ? unique.first : nil
    }

    static func panelFrame(size: CGSize, under centerX: CGFloat, inside bounds: CGRect, topGap: CGFloat = 5) -> CGRect {
        let width = min(size.width, max(0, bounds.width - 12))
        let height = min(size.height, max(0, bounds.height - topGap - 5))
        let x = min(max(centerX - width / 2, bounds.minX + 6), bounds.maxX - 6 - width)
        return CGRect(x: x, y: bounds.maxY - topGap - height, width: width, height: height)
    }
}

struct NotchGeometry: Equatable {
    let bridge: CGRect
    let shoulderWidth: CGFloat

    init?(screen: CGRect, topInset: CGFloat, left: CGRect?, right: CGRect?) {
        guard topInset > 0, topInset < screen.height, let left, let right,
              left.maxX >= screen.minX, right.minX <= screen.maxX,
              right.minX > left.maxX else { return nil }
        let shoulder = min(24, left.maxX - screen.minX, screen.maxX - right.minX)
        guard shoulder >= 12 else { return nil }
        shoulderWidth = shoulder
        bridge = CGRect(x: left.maxX - shoulder, y: screen.maxY - topInset,
                        width: right.minX - left.maxX + shoulder * 2, height: topInset)
    }
}

struct TrafficCounter: Equatable, Sendable {
    let received: UInt64
    let sent: UInt64

    func rates(since older: Self, elapsed: Double) -> TrafficRate? {
        guard elapsed >= 0.25, elapsed <= 8, received >= older.received, sent >= older.sent else { return nil }
        return TrafficRate(down: Double(received - older.received) / elapsed,
                           up: Double(sent - older.sent) / elapsed)
    }
}

struct TrafficRate: Equatable, Sendable {
    let down: Double
    let up: Double
}

struct CoreError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// A month laid out in weeks, starting on the user's first weekday. Days outside the month are nil.
struct MonthGrid: Equatable {
    let month: Date
    let weeks: [[Date?]]
    let weekdaySymbols: [String]

    init(containing date: Date, calendar: Calendar = .current) {
        let start = calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        month = start
        let days = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        let lead = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: lead)
        for offset in 0..<days { cells.append(calendar.date(byAdding: .day, value: offset, to: start)) }
        while cells.count % 7 != 0 { cells.append(nil) }
        weeks = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        weekdaySymbols = (0..<7).map { symbols[(calendar.firstWeekday - 1 + $0) % 7] }
    }
}

/// How far through the month and the year a day is.
struct DaysProgress: Equatable {
    let dayOfMonth: Int
    let daysInMonth: Int
    let dayOfYear: Int
    let daysInYear: Int

    init(on date: Date, calendar: Calendar = .current) {
        dayOfMonth = calendar.component(.day, from: date)
        daysInMonth = calendar.range(of: .day, in: .month, for: date)?.count ?? 30
        dayOfYear = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        daysInYear = calendar.range(of: .day, in: .year, for: date)?.count ?? 365
    }

    /// Days after today, so the last day of the month has 0 left.
    var monthLeft: Int { daysInMonth - dayOfMonth }
    var yearFraction: Double { Double(dayOfYear) / Double(daysInYear) }
}
