import AppKit
import XCTest

final class DeskExperienceTests: XCTestCase {
    private func defaults() throws -> (UserDefaults, String) { (MemoryDefaults(), "") }

    /// Nothing to remove: MemoryDefaults never reaches cfprefsd or ~/Library/Preferences.
    private func discard(_ store: UserDefaults, _ suite: String) {}

    @MainActor func testFirstRunKeepsExistingDesksAndOnlyCompletesWhenChosen() throws {
        let (store, suite) = try defaults(); defer { discard(store, suite) }
        let fresh = DeskSetupProgress(defaults: store, key: "setup", existingDesk: false)
        XCTAssertTrue(fresh.shouldOffer)
        XCTAssertNil(store.object(forKey: "setup"))
        fresh.finish()
        XCTAssertFalse(DeskSetupProgress(defaults: store, key: "setup", existingDesk: false).shouldOffer)
        store.removeObject(forKey: "setup")
        store.set(Data([1, 2, 3]), forKey: "core-desk-scenes")
        XCTAssertFalse(DeskSetupProgress(defaults: store, key: "setup").shouldOffer)
        XCTAssertNil(store.object(forKey: "setup"))
        for starter in DeskStarter.allCases {
            XCTAssertEqual(starter.dials.count, 4)
            XCTAssertEqual(Set(starter.dials).count, 4)
            XCTAssertTrue(starter.modules.allSatisfy { Module.panelModules.contains($0) })
        }
    }

    @MainActor func testAutomationIsOptInAndExistingAudioRulesMigrateOnlyOnce() throws {
        let (store, suite) = try defaults(); defer { discard(store, suite) }
        let settings = SmartLayoutSettings(defaults: store, key: "smart")
        XCTAssertFalse(settings.preferences.enabled)
        settings.migrateAudioRules(hasAssignments: false)
        XCTAssertNil(store.object(forKey: "smart"))
        settings.migrateAudioRules(hasAssignments: true)
        XCTAssertTrue(settings.preferences.enabled)
        settings.assign("my-work", to: \.focus); settings.assign("my-work", to: \.battery)
        settings.setEnabled(false)
        let restored = SmartLayoutSettings(defaults: store, key: "smart")
        restored.migrateAudioRules(hasAssignments: true)
        XCTAssertFalse(restored.preferences.enabled)
        XCTAssertEqual(restored.preferences.focus, "my-work")
        restored.removeLayout("my-work")
        XCTAssertNil(restored.preferences.focus); XCTAssertNil(restored.preferences.battery)
    }

    func testMatchingHasStablePriorityAndIgnoresUnavailableLayoutsAndUnknownPower() {
        var prefs = SmartLayoutPreferences(); prefs.enabled = true
        prefs.focus = "work"; prefs.externalDisplay = "wide"; prefs.battery = "laptop"
        var context = SmartLayoutContext(focusing: true, externalDisplay: true, onBattery: true, audioOutput: "speakers")
        let available: Set<String> = ["work", "wide", "music", "laptop"]
        func choice() -> SmartLayoutChoice? { .choose(preferences: prefs, context: context, audioLayout: "music", available: available) }
        XCTAssertEqual(choice()?.reason, .focus)
        context.focusing = false; XCTAssertEqual(choice()?.reason, .externalDisplay)
        context.externalDisplay = false; XCTAssertEqual(choice()?.reason, .audioOutput("speakers"))
        context.audioOutput = nil; XCTAssertEqual(choice()?.reason, .battery)
        context.onBattery = nil; XCTAssertNil(choice())
        context.onBattery = true; prefs.battery = "deleted"; XCTAssertNil(choice())
        prefs.focus = "work"; context.focusing = true; prefs.enabled = false; XCTAssertNil(choice())
    }

    func testAutomaticPreemptionRestoresOnceAndManualUndoHoldsUntilTheConditionChanges() {
        let audio = SmartLayoutChoice(layout: "music", reason: .audioOutput("headphones"))
        let focus = SmartLayoutChoice(layout: "work", reason: .focus)
        var policy = SmartLayoutPolicy()
        XCTAssertEqual(policy.review(audio), .apply(audio))
        XCTAssertEqual(policy.review(audio), .none)
        XCTAssertEqual(policy.review(focus), .apply(focus))
        XCTAssertEqual(policy.review(audio), .apply(audio))
        XCTAssertEqual(policy.review(nil), .restore)
        XCTAssertEqual(policy.review(nil), .none)
        _ = policy.review(focus)
        policy.yield(to: focus)
        XCTAssertNil(policy.active)
        XCTAssertEqual(policy.review(focus), .none)
        XCTAssertEqual(policy.review(nil), .none)
        XCTAssertEqual(policy.review(focus), .apply(focus))
        policy.yield(to: focus); policy.resume()
        XCTAssertEqual(policy.review(focus), .apply(focus))
    }

    @MainActor func testFocusPauseResumeCreditsOnlyRunningTimeAndPersistsExactlyOnce() throws {
        let (store, suite) = try defaults(); defer { discard(store, suite) }
        var date = Date()
        let focus = FocusCycleController(defaults: store, key: "focus", legacyKey: "legacy", now: { date }, schedules: false)
        XCTAssertTrue(focus.startSingle(until: date.addingTimeInterval(10)))
        date.addTimeInterval(3); focus.pause()
        XCTAssertTrue(try XCTUnwrap(focus.progress).paused)
        XCTAssertEqual(try XCTUnwrap(focus.progress).remaining, 7, accuracy: 0.001)
        XCTAssertNil(focus.session)
        date.addTimeInterval(100)
        focus.resume()
        XCTAssertEqual(try XCTUnwrap(focus.session).end.timeIntervalSince(date), 7, accuracy: 0.001)
        date.addTimeInterval(7); focus.reconcile()
        XCTAssertNil(focus.progress)
        XCTAssertEqual(focus.journal.today(at: date).seconds, 10, accuracy: 0.001)
        XCTAssertEqual(focus.journal.today(at: date).completed, 1)
        let restored = FocusCycleController(defaults: store, key: "focus", legacyKey: "legacy", now: { date }, schedules: false)
        restored.reconcile()
        XCTAssertEqual(restored.journal.today(at: date).completed, 1)
        XCTAssertEqual(restored.journal.today(at: date).seconds, 10, accuracy: 0.001)
    }

    @MainActor func testPlainTimerIsNotFocusAndReportsItsEndOnce() throws {
        let (store, suite) = try defaults(); defer { discard(store, suite) }
        var date = Date()
        let focus = FocusCycleController(defaults: store, key: "focus", now: { date }, schedules: false)
        var ended: [FocusProgress] = []
        focus.onSegmentEnd = { ended.append($0) }
        XCTAssertFalse(focus.startTimer(minutes: 0)); XCTAssertFalse(focus.startTimer(minutes: 181))
        XCTAssertTrue(focus.startTimer(minutes: 2)); XCTAssertFalse(focus.startTimer(minutes: 5))
        XCTAssertNil(focus.session, "a kitchen timer must not switch the desk into focus")
        date.addTimeInterval(30)
        XCTAssertEqual(try XCTUnwrap(focus.progress).fraction(at: date), 0.25, accuracy: 0.001)
        date.addTimeInterval(90); focus.reconcile(); focus.reconcile()
        XCTAssertNil(focus.progress)
        XCTAssertEqual(ended.count, 1); XCTAssertTrue(ended[0].isTimer)
        XCTAssertEqual(focus.journal.today(at: date).completed, 0)
        XCTAssertEqual(focus.journal.today(at: date).seconds, 0, accuracy: 0.001)
        let restored = FocusCycleController(defaults: store, key: "focus", now: { date }, schedules: false)
        XCTAssertNil(restored.progress)
    }

    @MainActor func testSegmentEndIsNotAnnouncedAfterALongSleep() throws {
        let (store, suite) = try defaults(); defer { discard(store, suite) }
        var date = Date()
        let focus = FocusCycleController(defaults: store, key: "focus", now: { date }, schedules: false)
        var ended = 0
        focus.onSegmentEnd = { _ in ended += 1 }
        XCTAssertTrue(focus.startTimer(minutes: 1))
        date.addTimeInterval(60 + 600); focus.reconcile()
        XCTAssertNil(focus.progress); XCTAssertEqual(ended, 0)
    }

    func testNewModulesFitTheNotchButOnlyWeatherIsAnOverviewDial() {
        for module in [Module.reminders, .weather, .timer, .assistant] {
            XCTAssertTrue(Module.panelModules.contains(module)); XCTAssertFalse(module.needsPro)
        }
        XCTAssertTrue(OverviewLayout.choices.contains(.weather))
        XCTAssertFalse(OverviewLayout.choices.contains(.timer)); XCTAssertFalse(OverviewLayout.choices.contains(.assistant))
        XCTAssertEqual(Module.assistant.title, "Ask Claude")
    }

    @MainActor func testFocusCyclesBreaksAndWaitingDoNotCountAsFocusOrStartUnaskedRounds() throws {
        let (store, suite) = try defaults(); defer { discard(store, suite) }
        var date = Date()
        let focus = FocusCycleController(defaults: store, key: "focus", now: { date }, schedules: false)
        focus.setPlan(.init(minutes: 1, breakMinutes: 1, rounds: 2))
        XCTAssertTrue(focus.startCycle()); XCTAssertFalse(focus.startCycle())
        date.addTimeInterval(60); focus.reconcile()
        XCTAssertEqual(focus.progress?.stage, .rest); XCTAssertNil(focus.session)
        XCTAssertEqual(focus.journal.today(at: date).completed, 1)
        date.addTimeInterval(60); focus.reconcile()
        XCTAssertEqual(focus.progress?.stage, .focus); XCTAssertEqual(focus.progress?.round, 2)
        XCTAssertTrue(try XCTUnwrap(focus.progress).waiting)
        date.addTimeInterval(1000); focus.reconcile()
        XCTAssertEqual(focus.journal.today(at: date).seconds, 60, accuracy: 0.001)
        focus.resume(); date.addTimeInterval(60); focus.reconcile()
        XCTAssertNil(focus.progress)
        XCTAssertEqual(focus.journal.today(at: date).seconds, 120, accuracy: 0.001)
        XCTAssertEqual(focus.journal.today(at: date).completed, 2)
    }

    @MainActor func testCancelledFocusAndLateWakeDoNotInventCompletedRounds() throws {
        let (store, suite) = try defaults(); defer { discard(store, suite) }
        var date = Date()
        let focus = FocusCycleController(defaults: store, key: "focus", now: { date }, schedules: false)
        focus.setPlan(.init(minutes: 1, breakMinutes: 1, rounds: 2, automaticNextRound: true))
        _ = focus.startCycle(); date.addTimeInterval(5); focus.stop()
        XCTAssertEqual(focus.journal.today(at: date).completed, 0)
        _ = focus.startCycle(); date.addTimeInterval(1000); focus.reconcile()
        XCTAssertEqual(focus.progress?.stage, .rest)
        XCTAssertTrue(try XCTUnwrap(focus.progress).waiting)
        XCTAssertEqual(focus.journal.today(at: date).completed, 1)
        focus.resume(); date.addTimeInterval(1000); focus.reconcile()
        XCTAssertEqual(focus.progress?.stage, .focus)
        XCTAssertTrue(try XCTUnwrap(focus.progress).waiting)
        XCTAssertEqual(focus.journal.today(at: date).completed, 1)
    }

    @MainActor func testLegacyFocusRetainsItsDeadlineAndActualClockCompletesWithoutPolling() async throws {
        let (store, suite) = try defaults(); defer { discard(store, suite) }
        let now = Date(), legacy = try XCTUnwrap(FocusSession(until: now.addingTimeInterval(0.12), now: now))
        store.set(try JSONEncoder().encode(legacy), forKey: "legacy")
        let focus = FocusCycleController(defaults: store, key: "focus", legacyKey: "legacy")
        XCTAssertEqual(focus.session?.end, legacy.end)
        XCTAssertNil(store.object(forKey: "legacy"))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(focus.progress)
        XCTAssertEqual(focus.journal.today(at: .now).completed, 1)
    }

    func testFocusJournalSplitsMidnightAndRetainsSevenDays() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let midnight = try XCTUnwrap(calendar.date(from: .init(year: 2026, month: 11, day: 27)))
        var journal = FocusJournal()
        journal.credit(from: midnight.addingTimeInterval(-30), to: midnight.addingTimeInterval(30), calendar: calendar)
        XCTAssertEqual(journal.today(at: midnight.addingTimeInterval(-1), calendar: calendar).seconds, 30)
        XCTAssertEqual(journal.today(at: midnight, calendar: calendar).seconds, 30)
        for index in 0..<10 {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: index, to: midnight))
            journal.complete(at: day, calendar: calendar)
        }
        XCTAssertEqual(journal.days.count, 7)
    }

    @MainActor func testPocketLinksDeduplicatePersistAndRejectExecutableSchemes() throws {
        let (store, suite) = try defaults(); defer { discard(store, suite) }
        let pocket = DeskPocket(defaults: store, key: "pocket")
        let link = try XCTUnwrap(URL(string: "https://example.com/a?b=1#c"))
        XCTAssertTrue(pocket.add(link)); XCTAssertTrue(pocket.add(link)); XCTAssertEqual(pocket.entries.count, 1)
        for text in ["javascript:alert(1)", "ckesid-core://open/audio", "ftp://example.com/a", "https://a:b@example.com", "hello"] {
            XCTAssertNil(PocketInput.webURL(text))
        }
        let restored = DeskPocket(defaults: store, key: "pocket")
        XCTAssertEqual(try restored.resolve(try XCTUnwrap(restored.entries.first)), link)
        for index in 0..<30 { _ = pocket.add(try XCTUnwrap(URL(string: "https://example.com/\(index)"))) }
        XCTAssertEqual(pocket.entries.count, 20)
        XCTAssertLessThan(try XCTUnwrap(store.data(forKey: "pocket")).count, 12000)
    }

    @MainActor func testPocketKeepsAFileReferenceWithoutCopyingOrRemovingTheOriginal() throws {
        let (store, suite) = try defaults(); defer { discard(store, suite) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pocket-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Small reference.txt"), content = Data("CoreWidgets Pocket QA".utf8)
        try content.write(to: url)
        let pocket = DeskPocket(defaults: store, key: "pocket")
        XCTAssertTrue(pocket.add(url), pocket.message ?? "")
        let entry = try XCTUnwrap(pocket.entries.first)
        let resolved = try pocket.resolve(entry)
        let access = resolved.startAccessingSecurityScopedResource()
        defer { if access { resolved.stopAccessingSecurityScopedResource() } }
        XCTAssertEqual(try Data(contentsOf: resolved), content)
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        XCTAssertTrue(board.writeObjects([resolved as NSURL]))
        XCTAssertEqual(PocketInput.urls(from: board).first?.standardizedFileURL, url.standardizedFileURL)
        pocket.remove(entry.id)
        XCTAssertEqual(try Data(contentsOf: url), content)
        XCTAssertTrue(DeskPocket(defaults: store, key: "pocket").entries.isEmpty)
    }

    @MainActor func testPetNamesStayOnOneLineIncludingWideAndUnicodeNames() throws {
        _ = NSApplication.shared
        let owner = NSPanel(), visible = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let panel = PetAccessoryPanel(owner: owner, title: "Name test")
        for name in ["Pip", "Eleanna", "Christopher", "Alexandros Kesidis", "Νέφος", String(repeating: "👨‍👩‍👧‍👦", count: 20)] {
            panel.displayBubble(name, pet: CGRect(x: 100, y: 100, width: 54, height: 54), visible: visible, singleLine: true)
            let label = try XCTUnwrap(panel.contentView?.subviews.first as? NSTextField)
            XCTAssertEqual(label.maximumNumberOfLines, 1)
            XCTAssertEqual(label.cell?.wraps, false)
            XCTAssertLessThan(label.frame.height, 22)
            XCTAssertTrue(visible.contains(panel.frame))
            XCTAssertEqual(label.stringValue, name)
        }
    }
}

/// UserDefaults kept in memory only. Typed getters and setters go through these overrides,
/// so tests leave no preference files on the internal disk.
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]
    private let lock = NSLock()
    init() { super.init(suiteName: nil)! }
    override func object(forKey defaultName: String) -> Any? { lock.lock(); defer { lock.unlock() }; return values[defaultName] }
    override func set(_ value: Any?, forKey defaultName: String) {
        lock.lock(); defer { lock.unlock() }
        if let value { values[defaultName] = value } else { values.removeValue(forKey: defaultName) }
    }
    override func removeObject(forKey defaultName: String) { set(nil, forKey: defaultName) }
    override func dictionaryRepresentation() -> [String: Any] { lock.lock(); defer { lock.unlock() }; return values }
}

final class NotchLookTests: XCTestCase {
    private func calendar(firstWeekday: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Athens")!
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    func testMonthGridStartsOnTheUsersFirstWeekday() {
        let monday = calendar(firstWeekday: 2)
        let day = monday.date(from: DateComponents(year: 2026, month: 12, day: 17))!
        let grid = MonthGrid(containing: day, calendar: monday)
        // 1 December 2026 is a Tuesday: one empty cell before it when weeks start on Monday.
        XCTAssertNil(grid.weeks[0][0])
        XCTAssertEqual(grid.weeks[0][1].map { monday.component(.day, from: $0) }, 1)
        XCTAssertEqual(grid.weeks.flatMap { $0 }.compactMap { $0 }.count, 31)
        XCTAssertTrue(grid.weeks.allSatisfy { $0.count == 7 })
        XCTAssertEqual(grid.weekdaySymbols.count, 7)

        let sunday = calendar(firstWeekday: 1)
        XCTAssertEqual(MonthGrid(containing: day, calendar: sunday).weeks[0][2].map { sunday.component(.day, from: $0) }, 1)
    }

    func testDaysLeftCountsTheDaysAfterToday() {
        let cal = calendar(firstWeekday: 2)
        let last = DaysProgress(on: cal.date(from: DateComponents(year: 2026, month: 12, day: 31))!, calendar: cal)
        XCTAssertEqual(last.monthLeft, 0)
        XCTAssertEqual(last.dayOfYear, 365)
        XCTAssertEqual(last.yearFraction, 1, accuracy: 0.0001)
        let leap = DaysProgress(on: cal.date(from: DateComponents(year: 2028, month: 2, day: 10))!, calendar: cal)
        XCTAssertEqual(leap.daysInMonth, 29)
        XCTAssertEqual(leap.monthLeft, 19)
        XCTAssertEqual(leap.daysInYear, 366)
    }

    func testBatteryMomentsBecomeIslands() {
        let charging = BatteryNotice.activity(from: ("On battery", 50), to: ("Charging", 50))
        XCTAssertEqual(charging?.title, "Charging")
        XCTAssertEqual(charging?.gauge, NotchActivity.Gauge.battery(50, charging: true))
        XCTAssertEqual(charging?.tone, NotchActivity.Tone.good)
        let low = BatteryNotice.activity(from: ("On battery", 11), to: ("On battery", 10))
        XCTAssertEqual(low?.title, "Low battery")
        XCTAssertEqual(low?.tone, NotchActivity.Tone.critical)
        XCTAssertNil(BatteryNotice.activity(from: ("On battery", 60), to: ("On battery", 59)))
        XCTAssertEqual(NotchActivity.tone(forCharge: 20), NotchActivity.Tone.warning)
    }

    func testNewTilesCanGoInTheNotchButNotTheOverview() {
        XCTAssertTrue(Module.panelModules.contains(.month))
        XCTAssertTrue(Module.panelModules.contains(.days))
        XCTAssertFalse(OverviewLayout.choices.contains(.month))
        XCTAssertEqual(Module.days.title, "Days Left")
    }
}
