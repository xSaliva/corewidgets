import AppKit
import XCTest

@MainActor final class MyDeskUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        let token = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = token
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = token
        app.launch()
        XCTAssertTrue(app.buttons["desk-add"].waitForExistence(timeout: 8))
        return app
    }

    func testAddIsExplicitCancelKeepsDeskAndRemoveCanBeUndone() {
        let app = launch()
        app.buttons["desk-add"].click()
        XCTAssertTrue(app.buttons["sidebar-library"].isSelected)
        app.buttons["library-add-music"].click()
        app.buttons["desk-add-style-sleeve"].click()
        app.buttons["desk-add-cancel"].click()
        app.buttons["module-overview"].click()
        XCTAssertFalse(app.buttons["desk-edit-music"].exists)
        XCTAssertFalse(app.buttons["desk-preview-music"].exists)
        app.buttons["desk-add"].click()
        app.buttons["library-add-bar"].click()
        app.buttons["desk-add-confirm"].click()
        XCTAssertTrue(app.descendants(matching: .any)["desk-bar-orientation"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["desk-edit"].click()
        XCTAssertTrue(app.buttons["desk-edit-bar"].exists)
        app.buttons["desk-remove-bar"].click()
        XCTAssertFalse(app.buttons["desk-edit-bar"].exists)
        app.buttons["desk-home-undo"].click()
        XCTAssertTrue(app.buttons["desk-edit-bar"].exists)
        app.buttons["desk-home-undo"].click()
        XCTAssertFalse(app.buttons["desk-edit-bar"].exists)
        XCTAssertFalse(app.buttons["desk-preview-bar"].exists)
    }

    func testPlayerEditorAndSavedLayoutKeepTheSameControls() {
        let app = launch()
        app.buttons["desk-add"].click()
        app.buttons["library-add-music"].click()
        app.buttons["desk-add-style-sleeve"].click()
        app.buttons["desk-add-confirm"].click()
        let layout = app.popUpButtons["desk-player-layout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 5))
        XCTAssertEqual(layout.value as? String, "Album Sleeve")
        app.buttons["Undo desk change"].click()
        XCTAssertEqual(app.descendants(matching: .any)["desk-surface-enabled"].firstMatch.value as? Int, 0)
        app.buttons["Redo desk change"].click()
        XCTAssertEqual(app.descendants(matching: .any)["desk-surface-enabled"].firstMatch.value as? Int, 1)
        app.buttons["sidebar-layouts"].click()
        app.buttons["desk-save-layout"].click()
        app.textFields["desk-layout-name"].corePaste("Evening Desk")
        app.buttons["desk-layout-confirm"].click()
        let personal = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'desk-use-' AND identifier != 'desk-use-work' AND identifier != 'desk-use-laptop' AND identifier != 'desk-use-music'")).firstMatch
        XCTAssertTrue(personal.waitForExistence(timeout: 5))
        app.buttons["desk-use-work"].click()
        app.buttons["module-overview"].click()
        XCTAssertFalse(app.buttons["desk-edit-music"].exists)
        app.buttons["sidebar-layouts"].click()
        personal.click()
        app.buttons["module-overview"].click()
        XCTAssertTrue(app.buttons["desk-edit-music"].exists)
        app.buttons["desk-remove-music"].click()
        XCTAssertFalse(app.buttons["desk-edit-music"].exists)
    }

    func testLibrarySearchWidgetGuideAndDetailReturn() {
        let app = launch()
        app.buttons["sidebar-library"].click()
        app.buttons["library-widget-guide"].click()
        XCTAssertTrue(app.descendants(matching: .any)["native-widget-guide"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["desk-add-confirm"].exists)
        app.buttons["Done"].click()
        let search = app.textFields["library-search"]
        search.click(); search.typeText("gpu")
        XCTAssertTrue(app.buttons["library-add-gpu"].exists)
        XCTAssertFalse(app.buttons["library-add-music"].exists)
        app.buttons["Clear search"].click()
        app.buttons["library-open-audio"].click()
        XCTAssertTrue(app.buttons["library-back"].waitForExistence(timeout: 4))
        app.buttons["library-back"].click()
        XCTAssertTrue(app.buttons["library-add-music"].exists)
        XCTAssertFalse(app.buttons["open-dj-booth"].exists)
        let shot = XCTAttachment(screenshot: app.windows["CoreWidgets"].firstMatch.screenshot())
        shot.name = "CoreWidgets Library"; shot.lifetime = .keepAlways; add(shot)
    }
}
