import XCTest

final class ProAndReadingsTests: XCTestCase {
    func testFreeAndProSplit() {
        XCTAssertEqual(Module.allCases.filter(\.needsPro), [.calendar, .cpu, .gpu, .cleanup])
        XCTAssertTrue(Module.instruments.allSatisfy { !$0.needsPro })
        XCTAssertEqual(CompanionSkin.allCases.filter(\.isFree), [.pip, .relay])
    }

    func testTrialRunsSevenDaysAndCountsDaysLeftRoundedUp() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let end = start.addingTimeInterval(ProStore.trialLength)
        XCTAssertEqual(ProStore.trialLength, 7 * 86_400)
        XCTAssertTrue(ProStore.trialIsActive(end: end, now: start))
        XCTAssertTrue(ProStore.trialIsActive(end: end, now: end.addingTimeInterval(-1)))
        XCTAssertFalse(ProStore.trialIsActive(end: end, now: end))
        XCTAssertFalse(ProStore.trialIsActive(end: end, now: end.addingTimeInterval(86_400)))
        XCTAssertEqual(ProStore.daysLeft(until: end, now: start), 7)
        XCTAssertEqual(ProStore.daysLeft(until: end, now: start.addingTimeInterval(3600)), 7)
        XCTAssertEqual(ProStore.daysLeft(until: end, now: end.addingTimeInterval(-86_400 - 1)), 2)
        XCTAssertEqual(ProStore.daysLeft(until: end, now: end.addingTimeInterval(-60)), 1)
        XCTAssertEqual(ProCopy.daysLeft(1), "Free trial · 1 day left")
        XCTAssertEqual(ProCopy.daysLeft(5), "Free trial · 5 days left")
    }

    @MainActor func testTestsRunWithProForced() {
        XCTAssertEqual(ProStore.forced, true, "The scheme's test action sets CORE_PRO=1")
        XCTAssertTrue(ProGate.allows(.desktopBar))
    }

    func testPowerReadingMatchesPreviousAppFormat() {
        let battery = Battery(percent: 78, state: "On battery", minutes: 90, cycles: 86, health: 97, condition: nil)
        XCTAssertEqual(SystemReadings.power(battery),
                       InstrumentReading(value: "78%", detail: "On battery", fraction: 0.78,
                                         notes: ["Estimated health 97%", "86 charge cycles"]))
        XCTAssertEqual(SystemReadings.power(nil).detail, "No internal battery reading")
    }

    func testStorageReading() throws {
        let capacity = try XCTUnwrap(Capacity(total: 500_000_000_000, free: 345_000_000_000))
        let reading = SystemReadings.storage(title: "", capacity: capacity)
        XCTAssertEqual(reading.value, "31%")
        XCTAssertEqual(reading.notes.first, "Startup volume")
        XCTAssertEqual(SystemReadings.storage(title: nil, capacity: nil).value, "—")
    }

    func testStartupDiskAndBatteryReadDirectly() {
        // These run in the widget extension now; they must work without the app.
        XCTAssertNotNil(StartupDisk.read())
        _ = PowerHardware.read() // nil on Macs without a battery
    }

    func testNetworkRouteAnswersOnce() async {
        let route = await NetworkRoute.current(timeout: .seconds(2))
        XCTAssertNotNil(route)
        XCTAssertEqual(SystemReadings.network(nil).value, "—")
    }

    func testFreeStartersHaveNoBarOrProInstruments() {
        for starter in DeskStarter.allCases {
            XCTAssertEqual(starter.dials(pro: false).count, 4)
            XCTAssertEqual(Set(starter.dials(pro: false)).count, 4)
            XCTAssertFalse(starter.dials(pro: false).contains(where: \.needsPro))
            XCTAssertFalse(starter.modules(pro: false).contains(where: \.needsPro))
            XCTAssertTrue(starter.showsNotch(pro: false), "A free desk always keeps something visible")
            XCTAssertEqual(starter.dials(pro: true), starter.dials)
        }
        XCTAssertEqual(DeskStarter.allCases.filter(\.needsPro), [.work])
        XCTAssertFalse(DeskStarter.minimal.showsNotch(pro: true))
    }

}
