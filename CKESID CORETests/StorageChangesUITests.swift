import Foundation
import XCTest

final class StorageChangesUITests: XCTestCase {
    @MainActor
    func testWatchChosenFolderCompareAllocatedGrowthAndForget() throws {
        let token = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appending(path: "CoreWidgets-Storage-" + token,
                                                                        directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = token
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = token
        app.launch()
        app.coreModule("storage").click()
        let measure = app.buttons["storage-measure"].firstMatch
        let watch = app.buttons["Watch folder…"].firstMatch
        XCTAssertTrue(watch.waitForExistence(timeout: 8))
        XCTAssertTrue(watch.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        watch.click()
        let open = app.dialogs.firstMatch
        let accept = app.buttons["Watch Folder"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 3) || accept.exists)
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(folder.path)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(accept.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        accept.click()
        let forget = app.buttons["Forget " + folder.lastPathComponent].firstMatch
        XCTAssertTrue(forget.waitForExistence(timeout: 8))
        XCTAssertTrue(measure.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        // Random data stays allocated on APFS regardless of compression or sparse-file handling.
        try Data((0..<262_144).map { _ in UInt8.random(in: 0...255) }).write(to: folder.appending(path: "sample.bin"))
        measure.click()
        XCTAssertTrue(app.descendants(matching: .any)["Last reading"].firstMatch.waitForExistence(timeout: 3))
        app.descendants(matching: .any)["Last reading"].firstMatch.click()
        let delta = app.staticTexts["storage-folder-delta"].firstMatch
        XCTAssertTrue(delta.waitForExistence(timeout: 6))
        XCTAssertTrue(delta.label.hasPrefix("+") || (delta.value as? String)?.hasPrefix("+") == true)
        // Bring the watched row clear of the fixed status bar at the bottom of the window.
        let scroll = app.windows["CoreWidgets"].scrollViews.firstMatch
        scroll.scroll(byDeltaX: 0, deltaY: -320)
        XCTAssertTrue(forget.wait(for: \.isHittable, toEqual: true, timeout: 4))
        forget.click()
        XCTAssertTrue(forget.waitForNonExistence(timeout: 5))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "sample.bin").path))
    }
}
