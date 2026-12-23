import Foundation
import XCTest

/// Answers requests from the voting board without touching the network.
private final class FakeSite: URLProtocol {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var seen: [(path: String, body: [String: String])] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(buffer, count: count) }
        }
        let sent = (try? JSONDecoder().decode([String: String].self, from: body)) ?? [:]
        Self.seen.append((request.url!.path, sent))
        let idea = request.url!.path.hasSuffix("/idea")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status == 200 && idea ? 204 : Self.status,
                                                              httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        if !idea {
            let votes = sent["idea"] == "drop" ? 3 : 2
            client?.urlProtocol(self, didLoad: Data(#"{"round":"r1","ideas":[{"id":"drop","title":"Drop","detail":"d","votes":\#(votes)},{"id":"text","title":"Text","detail":"t","votes":1}]}"#.utf8))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class MeetingsAndIdeasTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 900_000)
    private func meeting(_ title: String = "Review", after: TimeInterval = 0, length: TimeInterval = 1800, link: String? = "https://meet.google.com/abc-defg-hij",
                         allDay: Bool = false, participates: Bool = true) -> AgendaEvent {
        AgendaEvent(id: title, title: title, start: start.addingTimeInterval(after), end: start.addingTimeInterval(after + length),
                    isAllDay: allDay, meetingURL: link.flatMap(URL.init(string:)), participates: participates)
    }

    func testCountdownRunsFromTenMinutesBeforeToFiveMinutesAfter() {
        let events = [meeting()]
        XCTAssertNil(MeetingSchedule.live(events, at: start.addingTimeInterval(-601)))
        XCTAssertEqual(MeetingSchedule.live(events, at: start.addingTimeInterval(-600)), events[0])
        XCTAssertEqual(MeetingSchedule.live(events, at: start.addingTimeInterval(299)), events[0])
        XCTAssertNil(MeetingSchedule.live(events, at: start.addingTimeInterval(300)))
        XCTAssertNil(MeetingSchedule.live([meeting(length: 60)], at: start.addingTimeInterval(61)), "a short meeting ends its own countdown")
        XCTAssertNil(MeetingSchedule.live(events, at: start, joined: [MeetingSchedule.key(events[0])]))
    }

    func testOnlyTimedMeetingsTheUserAttendsWithALinkCount() {
        for event in [meeting(link: nil), meeting(allDay: true), meeting(participates: false)] {
            XCTAssertNil(MeetingSchedule.live([event], at: start)); XCTAssertNil(MeetingSchedule.nextChange([event], after: start.addingTimeInterval(-9000)))
        }
        let next = meeting("Next", after: 240)
        XCTAssertEqual(MeetingSchedule.live([meeting(), next], at: start.addingTimeInterval(10))?.title, "Review")
        XCTAssertEqual(MeetingSchedule.live([meeting(), next], at: start.addingTimeInterval(10), joined: [MeetingSchedule.key(meeting())])?.title, "Next")
    }

    func testEveryMomentWakesTheWatchOnce() {
        var now = start.addingTimeInterval(-4000), moments: [TimeInterval] = []
        while let next = MeetingSchedule.nextChange([meeting()], after: now) { moments.append(next.timeIntervalSince(start)); now = next }
        XCTAssertEqual(moments, [-600, -300, 0, 300])
    }

    func testAnnouncementsComeOnceAndNeverLate() {
        let events = [meeting()]
        func words(_ from: TimeInterval, _ to: TimeInterval) -> String? {
            MeetingSchedule.announcement(events, from: start.addingTimeInterval(from), to: start.addingTimeInterval(to))?.detail
        }
        XCTAssertEqual(words(-310, -300), "Starts in 5 minutes"); XCTAssertNil(words(-300, -290))
        XCTAssertEqual(words(-1, 0), "Starting now"); XCTAssertNil(words(-900, -200), "slept through it")
        XCTAssertEqual(MeetingSchedule.countdown(to: start, at: start.addingTimeInterval(-272.4)), "4:33")
        XCTAssertEqual(MeetingSchedule.countdown(to: start, at: start.addingTimeInterval(4)), "Now")
    }

    func testSeasonalOutfitsYieldToAChosenAccessoryAndSurviveOldProfiles() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt
        func on(_ month: Int, _ day: Int) -> PetWearable {
            .seasonal(on: calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!, calendar: calendar)
        }
        XCTAssertEqual([on(11, 30), on(12, 1), on(12, 31), on(1, 6), on(1, 7), on(5, 31), on(6, 1), on(8, 31), on(9, 1)],
                       [.none, .santa, .santa, .santa, .none, .none, .sunglasses, .sunglasses, .none])
        var pet = try JSONDecoder().decode(PetIdentity.self, from: Data(#"{"name":"Mia"}"#.utf8))
        let christmas = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12))!
        XCTAssertTrue(pet.seasonal); XCTAssertEqual(pet.outfit(on: christmas), .santa)
        pet.accessory = .scarf; XCTAssertEqual(pet.outfit(on: christmas), .scarf)
        pet.accessory = .none; pet.seasonal = false; XCTAssertEqual(pet.outfit(on: christmas), .none)
        XCTAssertFalse(try JSONDecoder().decode(PetIdentity.self, from: JSONEncoder().encode(pet)).seasonal)
    }

    @MainActor func testVotingSendsOnlyTheChoiceAndRemembersIt() async throws {
        FakeSite.seen = []; FakeSite.status = 200
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [FakeSite.self]
        let session = URLSession(configuration: configuration), store = MemoryDefaults(), base = URL(string: "https://example.test")!
        let board = IdeasBoard(defaults: store, session: session, base: base)
        await board.refresh()
        XCTAssertNil(board.choice); XCTAssertEqual(board.round?.total, 3)
        await board.vote("drop"); XCTAssertEqual(board.choice, "drop"); XCTAssertEqual(board.round?.ideas[0].votes, 3)
        await board.vote("text"); XCTAssertEqual(board.choice, "text")
        await board.vote("unknown"); XCTAssertEqual(board.choice, "text")
        let votes = FakeSite.seen.filter { $0.path.hasSuffix("/vote") }
        XCTAssertEqual(votes.count, 2); XCTAssertEqual(Set(votes.map { $0.body["voter"] }).count, 1, "a changed vote replaces the first")
        XCTAssertEqual(Set(votes[0].body.keys), ["round", "voter", "idea"])

        let again = IdeasBoard(defaults: store, session: session, base: base)
        await again.refresh(); XCTAssertEqual(again.choice, "text")
        XCTAssertNil(again.takeArrival(from: ["drop": "Drop"]))
        XCTAssertEqual(again.takeArrival(from: ["text": "Text"]), "Text"); XCTAssertNil(again.takeArrival(from: ["text": "Text"]))

        let sent = await again.suggest("  A clock  "), empty = await again.suggest("   ")
        XCTAssertTrue(sent); XCTAssertFalse(empty); XCTAssertEqual(FakeSite.seen.last?.body, ["text": "A clock"])
        FakeSite.status = 429
        await again.vote("drop"); XCTAssertEqual(again.choice, "text"); XCTAssertNotNil(again.message)
    }
}
