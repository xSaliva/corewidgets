import XCTest

final class LauncherUITests: XCTestCase {
    @MainActor private func launch(pro: String) -> XCUIApplication {
        let token = UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = token
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = token
        app.launchEnvironment["CORE_PRO"] = pro
        app.launch()
        let menu = app.menuBars.menuBarItems["Notch"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.click()
        app.menuItems["Show Launcher"].click()
        return app
    }

    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor func testLauncherFindsAppsDoesSumsAndSwitchesPages() {
        let app = launch(pro: "1")
        let field = app.textFields["launcher-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click()
        // With the Greek keyboard selected, Latin letters sent by the test are dropped; these are the same keys.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Keep This Mac Awake'")).firstMatch.waitForExistence(timeout: 3))
        capture(app, "Launcher-Start")
        app.typeText("calc")
        if (field.value as? String ?? "").isEmpty { app.typeText("ψαλψ") }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH 'App'")).firstMatch.waitForExistence(timeout: 5))
        capture(app, "Launcher-App")
        for _ in 0..<4 { app.typeKey(.delete, modifierFlags: []) }
        app.typeText("18*1.24")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '22.32'")).firstMatch.waitForExistence(timeout: 3))
        capture(app, "Launcher-Sum")
        app.buttons["Clipboard"].click()
        XCTAssertTrue(app.buttons["launcher-clipboard-on"].waitForExistence(timeout: 3))
        capture(app, "Launcher-Clipboard")
        app.buttons["Busy Apps"].click()
        XCTAssertTrue(app.buttons["Quit CoreWidgets"].waitForExistence(timeout: 8))
        capture(app, "Launcher-Apps")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
    }

    @MainActor func testWelcomeTourHasThreeSteps() {
        let app = XCUIApplication()
        let token = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = token
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = token
        app.launchEnvironment["CORE_PRO"] = "1"
        app.launch()
        let menu = app.menuBars.menuBarItems["Help"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.click()
        app.menuItems["Welcome Tour"].click()
        // Not "Continue": that connects the player for real.
        let skip = app.buttons["welcome-no-music"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        capture(app, "Welcome-1")
        skip.click()
        let next = app.buttons["welcome-pet"]
        XCTAssertTrue(next.waitForExistence(timeout: 3))
        app.buttons["welcome-pet-none"].click()
        capture(app, "Welcome-2")
        next.click()
        let open = app.buttons["welcome-launcher"]
        XCTAssertTrue(open.waitForExistence(timeout: 3))
        capture(app, "Welcome-3")
        open.click()
        XCTAssertTrue(app.textFields["launcher-field"].waitForExistence(timeout: 5))
    }

    @MainActor func testLauncherWithoutProOffersTrialAndActivationCode() {
        let app = launch(pro: "0")
        XCTAssertTrue(app.textFields["pro-code"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["pro-trial"].exists)
        XCTAssertTrue(app.buttons["pro-purchase"].exists)
        XCTAssertTrue(app.staticTexts["pro-price"].exists)
        XCTAssertFalse(app.textFields["launcher-field"].exists)
        capture(app, "Pro-Window")
    }
}
