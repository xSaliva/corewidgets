import AppKit
import XCTest

@MainActor final class DesktopBarUITests: XCTestCase {
    func testVerticalBarSizeAndOrientationSurviveRelaunch() throws {
        let app = isolatedApp()
        editBar(app)
        let enabled = app.descendants(matching: .any)["desktop-bar-toggle"].firstMatch
        enabled.click()
        app.radioButtons["Dock"].click()
        app.radioButtons["Vertical"].click()
        let window = app.dialogs["CoreWidgets Desktop Bar"].firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(window.frame.height, window.frame.width * 2)
        // Native window drags are checked with the actual desktop driver; XCTest's
        // injected events do not carry the global CGEvent locations used by these grips.
        let original = window.frame
        let size = app.sliders["desktop-bar-size"]
        XCTAssertTrue(size.exists)
        size.coordinate(withNormalizedOffset: .init(dx: 0.75, dy: 0.5)).click()
        XCTAssertGreaterThan(window.frame.width, original.width + 10)
        let enlarged = window.frame.size
        let shot = XCTAttachment(screenshot: window.screenshot())
        shot.name = "Vertical Desktop Bar"
        shot.lifetime = .keepAlways
        add(shot)
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        XCTAssertEqual(window.frame.width, enlarged.width, accuracy: 2)
        XCTAssertEqual(window.frame.height, enlarged.height, accuracy: 2)
        editBar(app)
        XCTAssertEqual(app.radioButtons["Vertical"].value as? Int, 1)
        app.radioButtons["Horizontal"].click()
        XCTAssertGreaterThan(window.frame.width, window.frame.height * 2)
        enabled.click()
        XCTAssertTrue(window.waitForNonExistence(timeout: 4))
    }

    private func isolatedApp() -> XCUIApplication {
        let app = XCUIApplication()
        let token = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = token
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = token
        app.launch()
        return app
    }

    private func editBar(_ app: XCUIApplication) {
        app.buttons["dashboard-discover"].click()
        let lesson = app.buttons["discover-bar"].firstMatch
        XCTAssertTrue(lesson.waitForExistence(timeout: 5))
        lesson.click()
        app.buttons["discover-try"].click()
        XCTAssertTrue(app.descendants(matching: .any)["desktop-bar-toggle"].firstMatch.waitForExistence(timeout: 6))
    }

    func testBarModulesReorderPersistAndChangeWindowMode() throws {
        let app = isolatedApp()
        editBar(app)
        func item(_ key: String) -> XCUIElement { app.descendants(matching: .any)[key].firstMatch }
        let face = item("desktop-bar-face")
        let enabled = item("desktop-bar-toggle")
        XCTAssertFalse(face.exists)
        enabled.click()
        XCTAssertTrue(face.waitForExistence(timeout: 6))
        let sound = face.sliders["bar-volume"]
        let music = face.buttons["Open Music"]
        XCTAssertTrue(sound.waitForExistence(timeout: 4))
        XCTAssertGreaterThan(sound.frame.midX, music.frame.midX)
        app.buttons["Move Sound left"].click()
        XCTAssertLessThan(sound.frame.midX, music.frame.midX)

        let original = face.frame
        item("bar-toggle-power").click()
        XCTAssertGreaterThan(face.frame.width, original.width + 30)
        item("bar-toggle-music").click()
        XCTAssertTrue(music.waitForNonExistence(timeout: 4))
        item("bar-toggle-apps").click()
        item("Dock").click()
        XCTAssertTrue(app.buttons["Dock settings…"].waitForExistence(timeout: 4))
        XCTAssertFalse(item("bar-toggle-apps").isEnabled)
        let shot = XCTAttachment(screenshot: face.screenshot())
        shot.name = "Desktop Bar - Dock"
        shot.lifetime = .keepAlways
        add(shot)

        app.launch()
        XCTAssertTrue(face.waitForExistence(timeout: 6))
        XCTAssertFalse(music.exists)
        editBar(app)
        XCTAssertTrue(app.buttons["Dock settings…"].exists)
        XCTAssertFalse(item("bar-toggle-apps").isEnabled)
        enabled.click()
        XCTAssertTrue(face.waitForNonExistence(timeout: 4))
    }

    func testBarBrandMenuAndSmartInstrument() throws {
        let app = isolatedApp()
        editBar(app)
        app.descendants(matching: .any)["desktop-bar-toggle"].firstMatch.click()
        // Float the bar over other real windows while exercising its buttons.
        app.descendants(matching: .any)["Dock"].firstMatch.click()
        app.descendants(matching: .any)["bar-toggle-smart"].firstMatch.click()
        app.buttons["Done"].firstMatch.click()
        let face = app.descendants(matching: .any)["desktop-bar-face"].firstMatch
        XCTAssertTrue(face.waitForExistence(timeout: 6))
        let states = ["ON NOW, ", "UP NEXT, ", "ON BATTERY, ", "FOCUS, ", "PLAYING, ", "DESK SESSION, "]
        let predicate = NSCompoundPredicate(orPredicateWithSubpredicates: states.map {
            NSPredicate(format: "label BEGINSWITH %@", $0)
        })
        XCTAssertTrue(face.buttons.matching(predicate).firstMatch.waitForExistence(timeout: 4))
        let menu = face.descendants(matching: .any)["Desktop Bar menu"].firstMatch
        XCTAssertGreaterThan(menu.frame.width, 16)
        menu.click()
        let edit = app.buttons["Edit Desktop Bar…"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 4))
        edit.click()
        let enabled = app.descendants(matching: .any)["desktop-bar-toggle"].firstMatch
        XCTAssertTrue(enabled.waitForExistence(timeout: 4))
        enabled.click()
        XCTAssertTrue(face.waitForNonExistence(timeout: 4))
    }

    func testBarPinsAndLaunchesAnInstalledApplication() throws {
        let id = "com.apple.calculator"
        let url = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id))
        let app = isolatedApp()
        editBar(app)
        let enabled = app.descendants(matching: .any)["desktop-bar-toggle"].firstMatch
        enabled.click()
        app.descendants(matching: .any)["Dock"].firstMatch.click()
        app.buttons["Pin app…"].click()
        let picker = app.windows["open-panel"]
        let confirm = picker.buttons["OKButton"]
        guard confirm.waitForExistence(timeout: 6) else { return XCTFail("The application picker did not open") }
        // Focus the remote NSOpenPanel before sending its navigation shortcut.
        picker.searchFields.firstMatch.click()
        picker.typeKey("g", modifierFlags: [.command, .shift])
        let location = app.textFields["PathTextField"].firstMatch
        guard location.waitForExistence(timeout: 6) else {
            let report = XCTAttachment(string: app.debugDescription); report.name = "Picker navigation"
            report.lifetime = .keepAlways; add(report)
            return XCTFail("Go to Folder did not present its focused location field")
        }
        location.corePaste(url.path)
        let hasPath = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", url.path), object: location)
        guard XCTWaiter.wait(for: [hasPath], timeout: 4) == .completed else {
            return XCTFail("The picker did not receive the application path")
        }
        location.typeKey(.return, modifierFlags: [])
        guard confirm.wait(for: \.isEnabled, toEqual: true, timeout: 7) else {
            let report = XCTAttachment(string: app.debugDescription); report.name = "Picker selection"
            report.lifetime = .keepAlways; add(report)
            return XCTFail("Calculator was not selected in the application picker")
        }
        confirm.click()
        guard picker.waitForNonExistence(timeout: 6) else { return XCTFail("The application picker did not dismiss") }
        app.buttons["Done"].firstMatch.click()
        let face = app.descendants(matching: .any)["desktop-bar-face"].firstMatch
        let calculator = face.buttons["Calculator"].firstMatch
        XCTAssertTrue(calculator.waitForExistence(timeout: 5))
        let alreadyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
        defer {
            if !alreadyRunning {
                NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { _ = $0.terminate() }
            }
        }
        calculator.click()
        let switched = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [switched], timeout: 6), .completed)
        app.activate()
        calculator.rightClick()
        let unpin = app.menuItems["Unpin Calculator"].firstMatch
        XCTAssertTrue(unpin.waitForExistence(timeout: 4))
        unpin.click()
        editBar(app)
        enabled.click()
        XCTAssertTrue(face.waitForNonExistence(timeout: 4))
    }
}
