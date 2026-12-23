import Foundation
import XCTest

private final class NewsSite: URLProtocol {
    nonisolated(unsafe) static var body = #"{"news":null}"#
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var requests: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.requests.append(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor final class OwnerNewsTests: XCTestCase {
    private let suite = "owner-news-tests"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    private func news() -> OwnerNews {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NewsSite.self]
        return OwnerNews(defaults: defaults, session: URLSession(configuration: configuration))
    }
    private func publish(_ id: Int) { NewsSite.body = #"{"news":{"id":\#(id),"title":"Title","text":"Text","url":"https://ckesid.gr/corewidgets/"}}"# }
    private func reset() { defaults.removePersistentDomain(forName: suite); NewsSite.body = #"{"news":null}"#; NewsSite.status = 200; NewsSite.requests = [] }
    private let day: TimeInterval = 86_400, start = Date(timeIntervalSinceReferenceDate: 900_000)

    func testAMessageArrivesOnceAndStaysUntilClosed() async {
        reset()
        var arrived: [Int] = []
        let first = news(); first.onArrival = { arrived.append($0.id) }
        await first.checkIfDue(now: start)
        publish(1)
        await first.checkIfDue(now: start.addingTimeInterval(3600))
        XCTAssertEqual(NewsSite.requests.count, 1, "once a day")
        await first.checkIfDue(now: start.addingTimeInterval(day))
        XCTAssertEqual(arrived, [1]); XCTAssertEqual(first.message?.id, 1)
        let reopened = news(); reopened.onArrival = { arrived.append($0.id) }
        XCTAssertEqual(reopened.message?.id, 1, "still there after reopening the app")
        await reopened.checkIfDue(now: start.addingTimeInterval(2 * day))
        reopened.dismiss()
        await reopened.checkIfDue(now: start.addingTimeInterval(3 * day))
        XCTAssertNil(reopened.message); XCTAssertEqual(arrived, [1])
        XCTAssertTrue(NewsSite.requests.allSatisfy { $0.httpMethod == "GET" && $0.url?.query() == nil && $0.httpBody == nil }, "nothing about the user is sent")
    }

    func testANewInstallationSkipsAnOldMessage() async {
        reset(); publish(4)
        let watch = news()
        await watch.checkIfDue(now: start)
        XCTAssertNil(watch.message)
        publish(5)
        await watch.checkIfDue(now: start.addingTimeInterval(day))
        XCTAssertEqual(watch.message?.id, 5)
    }

    func testAWithdrawnMessageDisappearsAndAFailureChangesNothing() async {
        reset()
        let watch = news()
        await watch.checkIfDue(now: start); publish(1); await watch.checkIfDue(now: start.addingTimeInterval(day))
        NewsSite.status = 500
        await watch.checkIfDue(now: start.addingTimeInterval(2 * day)); XCTAssertEqual(watch.message?.id, 1)
        NewsSite.status = 200; NewsSite.body = #"{"news":null}"#
        await watch.checkIfDue(now: start.addingTimeInterval(2 * day + 60)); XCTAssertNil(watch.message, "a failed check is tried again")
    }

    func testTurnedOffAsksNothing() async {
        reset()
        let watch = news(); watch.setEnabled(false)
        await watch.checkIfDue(now: start)
        XCTAssertTrue(NewsSite.requests.isEmpty); XCTAssertFalse(news().enabled)
    }

    func testOnlyPagesOfTheSiteOpen() {
        func link(_ url: String?) -> URL? { OwnerMessage(id: 1, title: "", text: "", url: url).link }
        XCTAssertNotNil(link("https://ckesid.gr/corewidgets/"))
        for bad in [nil, "http://ckesid.gr/", "https://evil.example/", "https://ckesid.gr@evil.example/", "https://ckesid.gr.evil.example/", "file:///etc/hosts"] { XCTAssertNil(link(bad), bad ?? "nil") }
    }
}
