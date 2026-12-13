import AppKit
import XCTest

final class DeskSessionGuideTests: XCTestCase {
    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        let token = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = token
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = token
        app.launch()
        return app
    }

    @MainActor
    func testDiscoverOffersRealActions() {
        let app = launch()
        app.buttons["dashboard-discover"].click()
        let tryIt = app.buttons["discover-try"]
        for feature in ["sessions", "widgets", "pet", "music", "storage"] {
            app.buttons["discover-" + feature].click()
            XCTAssertTrue(tryIt.exists)
        }
        tryIt.click()
        XCTAssertTrue(app.buttons["storage-measure"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testDeskSessionOwnsFocusAndRealSleepAssertionAcrossRelaunch() throws {
        let app = launch()
        app.buttons["scene-work"].click()
        app.buttons["dashboard-discover"].click()
        app.buttons["discover-sessions"].click()
        app.buttons["discover-try"].click()
        let awake = app.descendants(matching: .any)["desk-session-awake"].firstMatch
        XCTAssertTrue(awake.waitForExistence(timeout: 5))
        awake.click()
        app.buttons["desk-session-start"].click()
        let end = app.buttons["desk-session-end"]
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["desk-session-start"].isEnabled)
        XCTAssertTrue(try assertions().contains("CoreWidgets Desk Session"))
        app.launch()
        app.buttons["overview-desk-sessions"].click()
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        XCTAssertTrue(try assertions().contains("CoreWidgets Desk Session"))
        end.click()
        XCTAssertTrue(end.waitForNonExistence(timeout: 5))
        XCTAssertFalse(try assertions().contains("CoreWidgets Desk Session"))
        XCTAssertTrue(app.buttons["desk-session-start"].isEnabled)
    }

    private func assertions() throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "assertions"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return String(decoding: output, as: UTF8.self)
    }
}
