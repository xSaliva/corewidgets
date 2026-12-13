import XCTest

final class DeskSceneUITests: XCTestCase {
    @MainActor
    func testSceneMemoryRestoresEditedPetSpeechAndIndependentPreference() {
        let app = XCUIApplication()
        let token = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = token
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = token
        app.launch()
        let dashboard = app.windows["CoreWidgets"]

        func checkSpeech(_ expected: Int, switchAfterChecking: Bool = false) {
            dashboard.corePetSettings().click()
            let settings = app.windows.containing(.any, identifier: "desk-pet-toggle").firstMatch
            let speech = settings.descendants(matching: .any)["pet-bubbles-toggle"].firstMatch
            XCTAssertTrue(speech.waitForExistence(timeout: 5))
            XCTAssertEqual(speech.value as? Int, expected)
            if switchAfterChecking {
                speech.click()
                XCTAssertEqual(speech.value as? Int, 1 - expected)
            }
            settings.buttons[XCUIIdentifierCloseWindow].click()
        }

        func toggleMemory() {
            dashboard.buttons["scene-options"].click()
            let memory = app.descendants(matching: .any)["scene-remember-desktop"].firstMatch
            XCTAssertTrue(memory.waitForExistence(timeout: 4))
            memory.click()
            app.typeKey(.escape, modifierFlags: [])
        }

        dashboard.buttons["scene-music"].click()
        checkSpeech(1)
        toggleMemory()
        dashboard.buttons["scene-laptop"].click()
        checkSpeech(1, switchAfterChecking: true)
        dashboard.buttons["scene-music"].click()
        checkSpeech(1)
        app.launch()
        dashboard.buttons["scene-laptop"].click()
        checkSpeech(0)
        toggleMemory()
        checkSpeech(1)
    }

    @MainActor
    func testDayChangeFromBackgroundQueueKeepsTheDeskResponsive() {
        let app = XCUIApplication()
        let token = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = token
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = token
        app.launchEnvironment["COREWIDGETS_TEST_BACKGROUND_DAY_CHANGE"] = "1"
        app.launch()
        let window = app.windows["CoreWidgets"]
        window.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -1000)
        window.descendants(matching: .any)["desk-scene-controls"].firstMatch.click()
        window.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -550)
        let work = window.buttons["scene-work"]
        XCTAssertTrue(work.waitForExistence(timeout: 8))
        window.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: 1000)
        work.click()
        window.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -1000)
        XCTAssertTrue(window.descendants(matching: .any)["scene-work-console"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testOverviewSceneLeadsFollowSelectionWithoutMovingTheDials() throws {
        let app = XCUIApplication()
        let token = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = token
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = token
        app.launch()
        let window = app.windows["CoreWidgets"]
        window.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -1000)
        window.descendants(matching: .any)["desk-scene-controls"].firstMatch.click()
        window.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -550)
        let dial = window.descendants(matching: .any)["overview-dial-audio"].firstMatch
        for (scene, title) in [("music", "studio-console"), ("work", "scene-work-console"), ("laptop", "scene-laptop-console")] {
            window.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: 900)
            let button = window.buttons["scene-" + scene]
            XCTAssertTrue(button.waitForExistence(timeout: 8))
            button.click()
            window.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -550)
            XCTAssertTrue(window.descendants(matching: .any)[title].firstMatch.waitForExistence(timeout: 4))
            XCTAssertTrue(dial.exists)
        }
        app.launch()
        window.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -1000)
        window.descendants(matching: .any)["desk-scene-controls"].firstMatch.click()
        window.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -550)
        XCTAssertTrue(window.descendants(matching: .any)["scene-laptop-console"].firstMatch.waitForExistence(timeout: 8))
    }
}
