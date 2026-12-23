import Foundation

enum CompanionDestination: Hashable, Codable {
    case notch, liveMusic, dock, widget(UUID)
}

enum PetPersonality: String, CaseIterable, Codable, Identifiable {
    case calm, playful, shy
    var id: Self { self }
    var title: String { rawValue.capitalized }
    var description: String {
        switch self {
        case .calm: "Unhurried steps, gentle greetings and less chatter."
        case .playful: "A lively hello and a little encouragement."
        case .shy: "A small bashful bow. Speaks only now and then."
        }
    }
    var interval: ClosedRange<Int> {
        switch self { case .calm: 600...900; case .playful: 300...600; case .shy: 900...1200 }
    }
    var chatter: String {
        switch self { case .calm: "Every 10–15 minutes"; case .playful: "Every 5–10 minutes"; case .shy: "Every 15–20 minutes" }
    }
    var stride: Double { switch self { case .calm: 0.72; case .playful: 1; case .shy: 0.88 } }
}

enum PetWearable: String, CaseIterable, Codable, Identifiable {
    case none, headphones, scarf, collar, santa, sunglasses
    var id: Self { self }
    var title: String { switch self { case .none: "None"; case .santa: "Santa hat"; default: rawValue.capitalized } }
    /// A Santa hat from 1 December to 6 January, sunglasses from June to August.
    static func seasonal(on date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> PetWearable {
        let day = calendar.dateComponents([.month, .day], from: date)
        switch (day.month ?? 0, day.day ?? 0) {
        case (12, _), (1, ...6): return .santa
        case (6...8, _): return .sunglasses
        default: return .none
        }
    }
    var icon: String {
        switch self { case .none: "circle.dashed"; case .headphones: "headphones"; case .scarf: "wind"; case .collar: "seal"; case .santa: "snowflake"; case .sunglasses: "sunglasses" }
    }
}

struct PetIdentity: Codable, Equatable {
    var name = ""
    var personality: PetPersonality = .playful
    var accessory: PetWearable = .none
    var focusBuddy = true
    var seasonal = true
    /// A chosen accessory always wins over the season.
    func outfit(on date: Date) -> PetWearable { accessory == .none && seasonal ? .seasonal(on: date) : accessory }

    init() {}
    enum CodingKeys: String, CodingKey { case name, personality, accessory, focusBuddy, seasonal }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = Self.cleanName(try c.decodeIfPresent(String.self, forKey: .name) ?? "")
        personality = (try c.decodeIfPresent(String.self, forKey: .personality)).flatMap(PetPersonality.init(rawValue:)) ?? .playful
        accessory = (try c.decodeIfPresent(String.self, forKey: .accessory)).flatMap(PetWearable.init(rawValue:)) ?? .none
        focusBuddy = try c.decodeIfPresent(Bool.self, forKey: .focusBuddy) ?? true
        seasonal = try c.decodeIfPresent(Bool.self, forKey: .seasonal) ?? true
    }
    static func cleanName(_ input: String) -> String {
        let pieces = input.components(separatedBy: .whitespacesAndNewlines)
        let clean = pieces.filter { !$0.isEmpty }.joined(separator: " ")
        let scalars = clean.unicodeScalars.filter { $0.value >= 32 && !(127...159).contains($0.value) && !(0x202A...0x202E).contains($0.value) }
        return String(String(String.UnicodeScalarView(scalars)).prefix(20))
    }
    func displayName(fallback: String) -> String {
        let clean = Self.cleanName(name)
        return clean.isEmpty ? fallback : clean
    }
}

/// One receipt, not a session history. Cancellation never calls consumeCompletion.
struct PetFocusReceipt: Codable, Equatable {
    private(set) var lastEnd: Date?
    mutating func consumeCompletion(_ session: FocusSession, at now: Date) -> Bool {
        guard now >= session.end, lastEnd != session.end else { return false }
        lastEnd = session.end
        // No stale celebration when a Mac wakes or reopens much later.
        return now.timeIntervalSince(session.end) <= 120
    }
}

/// One cancellable deadline, independent of animation or polling frequency.
@MainActor final class PetFocusClock {
    private var task: Task<Void, Never>?
    private var session: FocusSession?
    var onCompletion: ((FocusSession) -> Void)?

    func observe(_ next: FocusSession?) {
        task?.cancel()
        task = nil
        session = next
        guard let next, next.end > .now else { return }
        task = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, next.end.timeIntervalSinceNow))) } catch { return }
            guard !Task.isCancelled, let self, session == next else { return }
            task = nil
            if Date() < next.end { observe(next); return }
            onCompletion?(next)
        }
    }
    deinit { task?.cancel() }
}

struct CompanionPreferences: Codable {
    var enabled = false
    var skin: CompanionSkin = .pip
    var dockFit: DockFit?
    var dockSpan: Double?
    var size: CompanionSize?
    var bubbles: Bool?
    var meal: PetMeal?
    var napping: Bool?
    var pace: CompanionPace = .stroll
    var zones: [WidgetBoundary] = []
    var selected: CompanionDestination = .dock
    // Optional additions keep existing profiles, routes and meals decodable.
    var identity: PetIdentity?
    var focusReceipt: PetFocusReceipt?

    init() {}
    enum CodingKeys: String, CodingKey {
        case enabled, skin, dockFit, dockSpan, size, bubbles, meal, napping, pace, zones, selected, identity, focusReceipt
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        skin = try c.decodeIfPresent(CompanionSkin.self, forKey: .skin) ?? .pip
        dockFit = try c.decodeIfPresent(DockFit.self, forKey: .dockFit)
        dockSpan = try c.decodeIfPresent(Double.self, forKey: .dockSpan)
        size = try c.decodeIfPresent(CompanionSize.self, forKey: .size)
        bubbles = try c.decodeIfPresent(Bool.self, forKey: .bubbles)
        meal = try c.decodeIfPresent(PetMeal.self, forKey: .meal)
        napping = try c.decodeIfPresent(Bool.self, forKey: .napping)
        pace = try c.decodeIfPresent(CompanionPace.self, forKey: .pace) ?? .stroll
        zones = try c.decodeIfPresent([WidgetBoundary].self, forKey: .zones) ?? []
        selected = try c.decodeIfPresent(CompanionDestination.self, forKey: .selected) ?? .dock
        // A malformed new customization must not discard an existing route or character.
        identity = try? c.decode(PetIdentity.self, forKey: .identity)
        focusReceipt = try? c.decode(PetFocusReceipt.self, forKey: .focusReceipt)
    }
}
