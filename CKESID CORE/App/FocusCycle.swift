import Foundation
import Observation

enum FocusStage: String, Codable { case focus, rest }

struct FocusPlan: Codable, Equatable {
    var minutes = 25
    var breakMinutes = 5
    var rounds = 4
    var automaticNextRound = false
    var valid: Bool { (1...180).contains(minutes) && (1...60).contains(breakMinutes) && (1...8).contains(rounds) }
}

struct FocusProgress: Codable, Equatable {
    var id = UUID()
    var plan: FocusPlan
    var stage: FocusStage = .focus
    var round = 1
    var deadline: Date?
    var segmentStart: Date?
    var remaining: TimeInterval
    var waiting = false
    var name: String?
    var keepAwake = false
    var single = false
    /// A plain countdown from the notch Timer: not focus, so it leaves the journal, pet and layouts alone.
    var timer: Bool? = nil
    /// Length of a single run, for the progress bar. Cycles use the plan.
    var total: TimeInterval? = nil

    var isTimer: Bool { timer == true }
    var length: TimeInterval {
        if let total, total > 0 { return total }
        return Double((stage == .rest ? plan.breakMinutes : plan.minutes) * 60)
    }
    func fraction(at date: Date) -> Double { length > 0 ? min(1, max(0, 1 - seconds(at: date) / length)) : 0 }

    var paused: Bool { deadline == nil && !waiting }
    func seconds(at date: Date) -> TimeInterval { max(0, deadline?.timeIntervalSince(date) ?? remaining) }
    var session: FocusSession? {
        guard stage == .focus, !isTimer, let deadline, let start = segmentStart,
              var session = FocusSession(until: deadline, now: start) else { return nil }
        session.deskName = name; session.keepAwake = keepAwake
        return session
    }
    var valid: Bool {
        plan.valid && (1...plan.rounds).contains(round) && remaining.isFinite && (0...93600).contains(remaining)
            && (deadline == nil || segmentStart != nil)
            && (deadline == nil || (deadline!.timeIntervalSince(segmentStart!) > 0 && deadline!.timeIntervalSince(segmentStart!) <= 93600))
    }
}

struct FocusDay: Codable, Equatable {
    var day: Date
    var seconds: Double = 0
    var completed = 0
}

struct FocusJournal: Codable, Equatable {
    private(set) var days: [FocusDay] = []

    mutating func credit(from start: Date, to end: Date, calendar: Calendar = .current) {
        guard end > start, end.timeIntervalSince(start) <= 93600 else { return }
        var cursor = start
        while cursor < end {
            let day = calendar.startOfDay(for: cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > cursor else { break }
            let stop = min(next, end)
            edit(day) { $0.seconds = min(90000, $0.seconds + stop.timeIntervalSince(cursor)) }
            cursor = stop
        }
        trim(at: end, calendar: calendar)
    }
    mutating func complete(at date: Date, calendar: Calendar = .current) {
        edit(calendar.startOfDay(for: date)) { $0.completed = min(1000, $0.completed + 1) }
        trim(at: date, calendar: calendar)
    }
    func today(at date: Date, calendar: Calendar = .current) -> FocusDay {
        days.first { calendar.isDate($0.day, inSameDayAs: date) } ?? FocusDay(day: calendar.startOfDay(for: date))
    }
    private mutating func edit(_ day: Date, change: (inout FocusDay) -> Void) {
        if !days.contains(where: { $0.day == day }) { days.append(.init(day: day)) }
        if let index = days.firstIndex(where: { $0.day == day }) { change(&days[index]) }
    }
    mutating func trim(at date: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: date)
        let first = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        days = Array(days.filter { $0.day >= first && $0.day <= today && $0.seconds.isFinite && $0.seconds >= 0 && $0.completed >= 0 }
            .sorted { $0.day < $1.day }.suffix(7))
    }
}

@MainActor @Observable final class FocusCycleController {
    private struct Saved: Codable {
        var plan = FocusPlan()
        var progress: FocusProgress?
        var journal = FocusJournal()
    }
    private let defaults: UserDefaults
    private let key: String
    private let legacyKey: String
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let schedules: Bool
    @ObservationIgnored private var deadlineTask: Task<Void, Never>?
    @ObservationIgnored var onChange: ((FocusSession?) -> Void)?
    /// Called once when a run reaches its end while the Mac is awake, with the run that ended.
    @ObservationIgnored var onSegmentEnd: ((FocusProgress) -> Void)?
    private var saved: Saved
    var plan: FocusPlan { saved.plan }
    var progress: FocusProgress? { saved.progress }
    var journal: FocusJournal { saved.journal }
    var session: FocusSession? { saved.progress?.session }
    var isFocusing: Bool { progress?.stage == .focus && session?.isActive(at: now()) == true }

    init(defaults: UserDefaults = .standard, key: String = DeskPreferenceKey.make("core-focus-cycle-v1"),
         legacyKey: String? = nil, now: @escaping () -> Date = Date.init, schedules: Bool = true) {
        self.defaults = defaults; self.key = key; self.now = now; self.schedules = schedules
        #if DEBUG
        let test = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_SETTINGS"]
        #else
        let test: String? = nil
        #endif
        self.legacyKey = legacyKey ?? test.map { "focus-test-" + $0 } ?? "core-focus-session"
        saved = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        if !saved.plan.valid { saved.plan = FocusPlan() }
        if saved.progress?.valid == false { saved.progress = nil }
        if defaults.object(forKey: key) == nil,
           let data = defaults.data(forKey: self.legacyKey),
           let legacy = try? JSONDecoder().decode(FocusSession.self, from: data), legacy.isActive(at: now()) {
            saved.progress = .init(plan: FocusPlan(minutes: 25, breakMinutes: 5, rounds: 1),
                                   deadline: legacy.end, segmentStart: legacy.start,
                                   remaining: legacy.end.timeIntervalSince(legacy.start), name: legacy.deskName,
                                   keepAwake: legacy.keepAwake == true, single: true)
            persist()
        }
        saved.journal.trim(at: now())
        reconcile()
        schedule()
    }

    deinit { deadlineTask?.cancel() }

    func setPlan(_ plan: FocusPlan) {
        guard plan.valid, progress == nil else { return }
        saved.plan = plan; persist()
    }

    @discardableResult func startCycle() -> Bool {
        guard progress == nil, plan.valid else { return false }
        // A single focus session stays free; repeating work/break rounds are part of Pro.
        if plan.rounds > 1, !ProGate.allows(.focusCycles) { return false }
        let date = now(), duration = Double(plan.minutes * 60)
        saved.progress = .init(plan: plan, deadline: date.addingTimeInterval(duration), segmentStart: date, remaining: duration)
        changed(); return true
    }

    @discardableResult func startSingle(until end: Date, name: String? = nil, keepAwake: Bool = false) -> Bool {
        let date = now(), duration = end.timeIntervalSince(date)
        guard progress == nil, duration > 0, duration <= 93600 else { return false }
        saved.progress = .init(plan: FocusPlan(minutes: 25, breakMinutes: 5, rounds: 1), deadline: end,
                               segmentStart: date, remaining: duration, name: name, keepAwake: keepAwake, single: true,
                               total: duration)
        changed(); return true
    }

    /// A plain countdown, 1 to 180 minutes.
    @discardableResult func startTimer(minutes: Int) -> Bool {
        guard progress == nil, (1...180).contains(minutes) else { return false }
        let date = now(), duration = Double(minutes * 60)
        saved.progress = .init(plan: FocusPlan(minutes: minutes, breakMinutes: 5, rounds: 1), deadline: date.addingTimeInterval(duration),
                               segmentStart: date, remaining: duration, name: "Timer", single: true, timer: true, total: duration)
        changed(); return true
    }

    func pause() {
        reconcile()
        guard var value = saved.progress, let deadline = value.deadline else { return }
        let date = now()
        credit(&value, through: min(date, deadline))
        value.remaining = max(0, deadline.timeIntervalSince(date)); value.deadline = nil; value.segmentStart = nil
        saved.progress = value; changed()
    }

    func resume() {
        guard var value = saved.progress, value.deadline == nil, value.remaining > 0 else { return }
        let date = now(); value.deadline = date.addingTimeInterval(value.remaining)
        value.segmentStart = date; value.waiting = false; saved.progress = value; changed()
    }

    func stop() {
        reconcile()
        guard var value = saved.progress else { return }
        if let deadline = value.deadline { credit(&value, through: min(now(), deadline)) }
        saved.progress = nil; changed()
    }

    func skipBreak() {
        guard saved.progress?.stage == .rest else { return }
        saved.progress?.deadline = nil
        prepareNextRound()
        changed()
    }

    func reconcile() {
        guard var value = saved.progress, let end = value.deadline, now() >= end else { return }
        let date = now()
        credit(&value, through: end)
        if date.timeIntervalSince(end) <= 120 { onSegmentEnd?(value) }
        if value.stage == .focus {
            if !value.isTimer { saved.journal.complete(at: end.addingTimeInterval(-0.001)) }
            if value.single || value.round >= value.plan.rounds { saved.progress = nil }
            else {
                value.stage = .rest; value.remaining = Double(value.plan.breakMinutes * 60)
                let fresh = date.timeIntervalSince(end) <= 120
                value.deadline = fresh ? date.addingTimeInterval(value.remaining) : nil
                value.segmentStart = fresh ? date : nil; value.waiting = !fresh
                saved.progress = value
            }
        } else { prepareNextRound(allowAutomatic: date.timeIntervalSince(end) <= 120) }
        changed()
    }

    private func prepareNextRound(allowAutomatic: Bool = true) {
        guard var value = saved.progress else { return }
        value.stage = .focus; value.round += 1; value.remaining = Double(value.plan.minutes * 60)
        let starts = allowAutomatic && value.plan.automaticNextRound
        value.deadline = starts ? now().addingTimeInterval(value.remaining) : nil
        value.segmentStart = starts ? now() : nil; value.waiting = !starts
        saved.progress = value
    }

    private func credit(_ value: inout FocusProgress, through end: Date) {
        guard value.stage == .focus, !value.isTimer, let start = value.segmentStart else { return }
        saved.journal.credit(from: start, to: end); value.segmentStart = end
    }
    private func changed() { persist(); schedule(); onChange?(session) }
    private func persist() {
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: key) }
        defaults.removeObject(forKey: legacyKey)
    }
    private func schedule() {
        deadlineTask?.cancel(); deadlineTask = nil
        guard schedules, let end = saved.progress?.deadline, end > now() else { return }
        deadlineTask = Task { [weak self] in
            let delay = max(0, end.timeIntervalSince(self?.now() ?? .now))
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.reconcile()
        }
    }
}
