import Foundation
import XCTest

final class DeskScenesTests: XCTestCase {
    func testScenePlacementSurvivesDisplayRearrangementAndResolutionChange() throws {
        let player = CGSize(width: 344, height: 344)
        let original = CGRect(x: 1600, y: 20, width: 1920, height: 1000)
        let corner = CGPoint(x: original.maxX - player.width, y: original.maxY - player.height)
        let saved = try XCTUnwrap(DeskDisplayAnchor(display: "external", origin: corner, size: player, visible: original))
        let decoded = try JSONDecoder().decode(DeskDisplayAnchor.self, from: JSONEncoder().encode(saved))
        let moved = CGRect(x: -1280, y: -50, width: 1280, height: 760)
        XCTAssertEqual(decoded.display, "external")
        XCTAssertEqual(decoded.origin(size: player, visible: moved), CGPoint(x: moved.maxX - 344, y: moved.maxY - 344))
        let small = CGRect(x: 10, y: 10, width: 320, height: 320)
        XCTAssertEqual(decoded.origin(size: player, visible: small), small.origin)
    }

    func testMeetingTargetsUseHTTPSAndKnownConferencePaths() throws {
        let supported = [
            "https://meet.google.com/abc-defg-hij", "https://meet.google.com/lookup/studio",
            "https://studio.zoom.us/j/123456789?pwd=sample", "https://teams.microsoft.com/l/meetup-join/abc",
            "https://teams.live.com/meet/123", "https://studio.webex.com/meet/room"
        ]
        for address in supported {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertEqual(AgendaEvent.meetingLink(in: url), url, address)
        }
        for address in ["https://meet.google.com.example.org/abc-defg-hij", "zoommtg://zoom.us/j/123",
                        "https://google.com/url?q=meeting", "https://example.com@meet.google.com/abc-defg-hij",
                        "https://meet.google.com:8080/abc-defg-hij", "https://teams.microsoft.com/docs/example",
                        "https://meet.google.com/", "http://studio.zoom.us/j/123"] {
            XCTAssertNil(AgendaEvent.meetingLink(in: try XCTUnwrap(URL(string: address))), address)
        }
    }

    func testWorkSceneFollowsTimedEventsAndExactCalendarDeadline() throws {
        let now = Date(timeIntervalSinceReferenceDate: 50_000)
        func item(_ id: String, _ start: TimeInterval, _ end: TimeInterval, allDay: Bool = false) -> AgendaEvent {
            AgendaEvent(id: id, title: id, start: now.addingTimeInterval(start), end: now.addingTimeInterval(end),
                        isAllDay: allDay, meetingURL: nil)
        }
        let ended = item("Past", -600, 0), allDay = item("Day", -500, 500, allDay: true)
        let next = item("Studio review", 11 * 60 + 34, 1600), later = item("Later", 1900, 2200)
        var declined = item("Declined", 30, 330)
        declined.participates = false
        let agenda = [allDay, ended, later, declined, next]
        XCTAssertEqual(AgendaEvent.onDesk(agenda, at: now), next)
        let focus = try XCTUnwrap(FocusSession(until: next.start, now: now))
        XCTAssertEqual(focus.end, next.start)
        XCTAssertFalse(focus.isActive(at: next.start))
        XCTAssertEqual(AgendaEvent.onDesk(agenda, at: next.start), next)
        XCTAssertEqual(AgendaEvent.onDesk(agenda, at: next.end), later)
        XCTAssertNil(AgendaEvent.onDesk(agenda, at: later.end))
        XCTAssertNil(FocusSession(until: ended.end, now: now))
    }
}
