import XCTest
import AppKit
import CoreGraphics
import AudioToolbox

final class CoreUITests: XCTestCase {
    @MainActor
    func testPetDailyInvitationAndSpeechControls() throws {
        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = UUID().uuidString
        app.launch()
        let dashboard = app.windows["CoreWidgets"].firstMatch
        let settings = app.corePetSettings()
        settings.click()
        let enabled = app.descendants(matching: .any)["desk-pet-toggle"].firstMatch
        XCTAssertTrue(enabled.waitForExistence(timeout: 4))
        enabled.click()
        let route = app.descendants(matching: .any)["desk-pet-route"].firstMatch
        route.click()
        app.menuItems["Under the notch"].click()
        let bubble = app.staticTexts["pet-bubble-text"].firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 16))
        XCTAssertEqual(bubble.value as? String ?? bubble.label, "play some music and feed me")
        capture(bubble, name: "Pet-Daily-Invitation")
        let settingsWindow = app.windows.containing(.any, identifier: "desk-pet-toggle").firstMatch
        settingsWindow.buttons[XCUIIdentifierCloseWindow].click()
        app.activate()
        settings.click()
        let preview = app.buttons["pet-preview-message"]
        preview.click()
        XCTAssertTrue(bubble.waitForExistence(timeout: 3))
        XCTAssertNotEqual(bubble.value as? String ?? bubble.label, "play some music and feed me")
        let speech = app.descendants(matching: .any)["pet-bubbles-toggle"].firstMatch
        speech.click()
        XCTAssertTrue(bubble.waitForNonExistence(timeout: 3))
        speech.click()
        let meal = app.descendants(matching: .any)["pet-meal-status"].firstMatch
        XCTAssertTrue(meal.exists)
        let fed = app.staticTexts["Fed today"].exists || meal.label.contains("Fed today") || (meal.value as? String) == "Fed today"
        XCTAssertTrue(fed)
    }

    @MainActor
    func testDeskPetMotionWidgetMarkingAndPersistence() throws {
        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = UUID().uuidString
        app.launch()
        func showPetSettings() {
            let settings = app.corePetSettings()
            XCTAssertTrue(settings.waitForExistence(timeout: 6))
            settings.click()
            if app.descendants(matching: .any)["desk-pet-toggle"].firstMatch.exists { return }
            let tab = app.windows.containing(.any, identifier: "settings-desktop-music").firstMatch.buttons["Desk Pet"].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 4))
            tab.click()
        }
        showPetSettings()
        let toggle = app.descendants(matching: .any)["desk-pet-toggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.value as? Int, 0)
        toggle.click()
        let initialRoute = app.descendants(matching: .any)["desk-pet-route"].firstMatch
        initialRoute.click()
        XCTAssertTrue(app.menuItems["Under the notch"].exists)
        app.typeKey(.home, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        let status = app.staticTexts["desk-pet-status"]
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let notchStatus = reduced ? "Resting · Reduce Motion" : "Walking under the notch"
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (status.value as? String ?? status.label) == notchStatus
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 4), .completed)
        for skin in ["pip", "relay", "clover", "atlas", "orion", "finn"] {
            XCTAssertTrue(app.buttons["desk-pet-" + skin].exists)
        }
        let settings = app.windows.containing(.any, identifier: "desk-pet-toggle").firstMatch
        capture(settings, name: "Desk-Pet-Studio")
        app.buttons["desk-pet-relay"].click()
        let mark = app.buttons["desk-pet-mark"]
        mark.click()
        let selection = app.descendants(matching: .any)["widget-boundary-canvas"].firstMatch
        XCTAssertTrue(selection.waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(mark.waitForExistence(timeout: 3))
        mark.click()
        XCTAssertTrue(selection.waitForExistence(timeout: 3))
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: .shift)
        app.typeKey(.return, modifierFlags: [])
        guard mark.waitForExistence(timeout: 4) else { return XCTFail("Widget selection did not finish: " + String(describing: selection.value)) }
        XCTAssertTrue(app.buttons["Remove selected area"].exists)
        XCTAssertEqual(status.value as? String ?? status.label, reduced ? "Resting · Reduce Motion" : "Walking around widget area")
        app.launch()
        showPetSettings()
        XCTAssertTrue(app.buttons["Remove selected area"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Relay"].firstMatch.exists)
        app.buttons["Remove selected area"].click()
        XCTAssertEqual(status.value as? String ?? status.label, notchStatus)
        let route = app.descendants(matching: .any)["desk-pet-route"].firstMatch
        route.click()
        app.menuItems["Along the Dock"].click()
        XCTAssertTrue(["Walking along the Dock", "Waiting for a visible Dock", "Resting · Reduce Motion"].contains(status.value as? String ?? status.label))
        toggle.click()
        XCTAssertEqual(status.value as? String ?? status.label, "Off")
    }

    @MainActor
    func testDeskPetShortcutSizesTrickNapAndRelaunch() throws {
        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = UUID().uuidString
        app.launch()
        let entry = app.corePetSettings()
        let cleanup = app.coreModule("cleanup")
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertTrue(cleanup.exists)
        XCTAssertEqual(entry.frame.minX, cleanup.frame.minX, accuracy: 2)
        XCTAssertGreaterThanOrEqual(entry.frame.minY, cleanup.frame.maxY)
        XCTAssertLessThan(entry.frame.minY - cleanup.frame.maxY, 8)
        entry.click()
        let toggle = app.descendants(matching: .any)["desk-pet-toggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 4))
        toggle.click()
        let size = app.descendants(matching: .any)["desk-pet-size"].firstMatch
        for title in ["Small", "Medium", "Large"] {
            let option = size.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
            XCTAssertTrue(option.exists)
            option.click()
        }
        let trick = app.buttons["desk-pet-trick"], nap = app.buttons["desk-pet-nap"]
        for skin in ["relay", "atlas", "orion", "clover", "finn", "pip"] {
            app.buttons["desk-pet-" + skin].click()
            XCTAssertTrue(trick.isEnabled)
            trick.click()
        }
        nap.click()
        XCTAssertFalse(trick.isEnabled)
        app.launch()
        app.corePetSettings().click()
        XCTAssertTrue(nap.waitForExistence(timeout: 4))
        XCTAssertTrue(nap.label.contains("Wake"))
        let large = size.descendants(matching: .any).matching(NSPredicate(format: "label == 'Large'")).firstMatch
        XCTAssertEqual(large.value as? Int, 1)
        nap.click()
        XCTAssertTrue(trick.isEnabled)
        toggle.click()
    }

    @MainActor
    func testPetFollowsLiveMusicAndFitsDock() throws {
        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = UUID().uuidString
        app.launch()
        let settings = app.buttons["dashboard-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 6))
        let owner = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "gr.ckesidis.core").first?.bundleURL)
        let helper = XCUIApplication(url: owner.appending(path: "Contents/Library/LoginItems/CoreWidgets Live Music.app"))
        settings.click()
        let playerToggle = app.descendants(matching: .any)["settings-desktop-music"].firstMatch
        let wasEnabled = playerToggle.value as? Int == 1
        app.windows.containing(.any, identifier: "settings-desktop-music").firstMatch.buttons["Desk Pet"].click()
        let toggle = app.descendants(matching: .any)["desk-pet-toggle"].firstMatch
        toggle.click()
        let route = app.descendants(matching: .any)["desk-pet-route"].firstMatch
        route.click()
        app.menuItems["Around Live Music"].click()
        let show = app.buttons["Show Live Music"]
        if show.exists { show.click() }
        let status = app.staticTexts["desk-pet-status"]
        func expect(_ text: String) {
            let matched = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                (status.value as? String ?? status.label) == text
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [matched], timeout: 5), .completed)
        }
        let resting = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        expect(resting ? "Resting · Reduce Motion" : "Walking around Live Music")
        XCTAssertTrue(helper.buttons["desktop-music-hide"].exists)
        app.buttons["General"].click()
        playerToggle.click()
        app.windows.containing(.any, identifier: "settings-desktop-music").firstMatch.buttons["Desk Pet"].click()
        expect("Waiting for Live Music")
        if wasEnabled { show.click() }
        route.click()
        app.menuItems["Along the Dock"].click()
        if (status.value as? String ?? status.label) != "Waiting for a visible Dock" {
            app.buttons["desk-pet-fit-dock"].click()
            let surface = app.descendants(matching: .any)["widget-boundary-canvas"].firstMatch
            XCTAssertTrue(surface.waitForExistence(timeout: 4))
            app.typeKey(.rightArrow, modifierFlags: [])
            app.typeKey(.return, modifierFlags: [])
            expect(resting ? "Resting · Reduce Motion" : "Walking along the Dock")
        }
        toggle.click()
    }

    @MainActor
    func testPresetAppShortcutLaunchesInstalledApplication() throws {
        let app = XCUIApplication()
        let token = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = token
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = token
        app.launch()
        app.buttons["scene-work"].click()
        app.buttons["dashboard-settings"].click()
        let tab = app.descendants(matching: .any)["Shortcuts"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 3))
        tab.click()
        app.buttons["shortcut-add"].click()
        let search = app.textFields["shortcut-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.corePaste("Calculator")
        XCTAssertEqual(search.value as? String, "Calculator")
        let calculatorChoice = app.buttons["shortcut-pick-com.apple.calculator"]
        XCTAssertTrue(calculatorChoice.waitForExistence(timeout: 6))
        calculatorChoice.click()
        let remove = app.buttons["Remove Calculator"]
        XCTAssertTrue(remove.waitForExistence(timeout: 6))
        app.launch()
        openQuickPanel(in: app)
        let launchMenu = app.descendants(matching: .any)["notch-shortcuts"].firstMatch
        XCTAssertTrue(launchMenu.waitForExistence(timeout: 4))
        launchMenu.click()
        let hadCalculator = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").isEmpty
        app.menuItems.matching(NSPredicate(format: "identifier == %@ AND title == %@", "menuAction:", "Calculator")).firstMatch.click()
        let launched = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").isEmpty
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [launched], timeout: 5), .completed)
        if !hadCalculator { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").first?.terminate() }
        app.activate()
        app.buttons["close-quick-panel"].click()
        app.buttons["scene-laptop"].click()
        openQuickPanel(in: app)
        XCTAssertFalse(launchMenu.exists)
    }


    @MainActor
    func testStudioLayoutAndFocusSession() throws {
        let app = XCUIApplication()
        let key = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = key
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = key
        app.launchArguments = ["-core-appearance", "dark"]
        app.launch()
        let window = app.windows["CoreWidgets"]
        let work = app.buttons["scene-work"]
        XCTAssertTrue(work.waitForExistence(timeout: 8))
        work.click()
        capture(window, name: "Overview")
        app.buttons["scene-options"].click()
        XCTAssertTrue(app.descendants(matching: .any)["output-layout-rule"].firstMatch.waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        app.coreModule("calendar").click()
        let start = app.descendants(matching: .any)["focus-start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.click()
        app.menuItems["15 minutes"].click()
        XCTAssertTrue(app.buttons["focus-end"].exists)
        openQuickPanel(in: app)
        let notch = app.descendants(matching: .any)["core-quick-panel"].firstMatch
        XCTAssertTrue(notch.buttons["focus-end"].waitForExistence(timeout: 3))
        capture(notch, name: "Work-Notch")
        notch.buttons["close-quick-panel"].click()
        app.launch()
        app.coreModule("calendar").click()
        XCTAssertTrue(app.buttons["focus-end"].waitForExistence(timeout: 3))
        app.buttons["focus-end"].click()
        XCTAssertTrue(start.exists)
        app.coreModule("cpu").click()
        let average = app.staticTexts["Average"]
        XCTAssertTrue(average.waitForExistence(timeout: 4))
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Current utilization "))
        _ = all.firstMatch.waitForExistence(timeout: 4)
        capture(window, name: "CPU")
    }

    @MainActor
    func testSystemVolumeGlanceAndAutomaticOutputLayout() throws {
        guard NSScreen.screens.contains(where: { $0.safeAreaInsets.top > 0 }) else { throw XCTSkip("Needs a physical notch") }
        var route = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID.zero
        var count = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &route, 0, nil, &count, &device) == noErr else {
            throw XCTSkip("No output")
        }
        var volume = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var original = Float32.zero
        count = UInt32(MemoryLayout.size(ofValue: original))
        var writable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &volume, &writable) == noErr, writable.boolValue,
              AudioObjectGetPropertyData(device, &volume, 0, nil, &count, &original) == noErr else {
            throw XCTSkip("Output volume is device-managed")
        }
        let app = XCUIApplication()
        let key = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = key
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = key
        app.launch()
        let bridge = app.buttons["core-notch-control"]
        XCTAssertTrue(bridge.waitForExistence(timeout: 5))
        waitForQuietNotch(bridge)
        let normalWidth = bridge.frame.width
        var quieter = original > 0.05 ? original - 0.02 : original + 0.02
        defer { XCTAssertEqual(AudioObjectSetPropertyData(device, &volume, 0, nil, count, &original), noErr) }
        XCTAssertEqual(AudioObjectSetPropertyData(device, &volume, 0, nil, count, &quieter), noErr)
        let widened = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in bridge.frame.width > normalWidth + 10 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [widened], timeout: 2), .completed)
        capture(bridge, name: "Volume-Glance")
        let collapsed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in abs(bridge.frame.width - normalWidth) < 1 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [collapsed], timeout: 5), .completed)
        app.buttons["scene-options"].click()
        let picker = app.descendants(matching: .any)["output-layout-rule"].firstMatch
        picker.click()
        app.menuItems["Laptop"].click()
        app.typeKey(.escape, modifierFlags: [])
        app.buttons["scene-work"].click()
        app.launch()
        openQuickPanel(in: app)
        let panel = app.descendants(matching: .any)["core-quick-panel"].firstMatch
        XCTAssertTrue(panel.staticTexts["Laptop"].waitForExistence(timeout: 4))
        XCTAssertTrue(panel.descendants(matching: .any)["quick-power"].firstMatch.exists)
    }

    @MainActor
    func testMusicNotchTitleContrastInBothAppearancesAndFinishes() throws {
        for appearance in ["light", "dark"] {
            for finish in ["graphite", "monochrome"] {
                let app = XCUIApplication()
                let token = UUID().uuidString
                app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = token
                app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = token
                app.launchArguments = ["-core-appearance", appearance, "-core-instrument-finish", finish]
                app.launch()
                app.buttons["scene-music"].click()
                openQuickPanel(in: app)
                let panel = app.dialogs["CoreWidgets Notch"].firstMatch
                let title = app.descendants(matching: .any)["notch-panel-title"].firstMatch
                guard title.waitForExistence(timeout: 5) else {
                    XCTFail("Missing visible notch heading for \(appearance) / \(finish)")
                    return
                }
                XCTAssertEqual(title.label, "Music + Sound")

                // Read the actual glyphs and the graphite immediately around them. The camera
                // panel has a dark face even when the dashboard follows a light desktop.
                let glyphs = screenshotImage(of: title)
                let image = NSBitmapImageRep(cgImage: try XCTUnwrap(glyphs.cgImage(forProposedRect: nil, context: nil, hints: nil)))
                var luminances = [Double]()
                func linear(_ component: CGFloat) -> Double {
                    let s = Double(component)
                    return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
                }
                for y in 0..<image.pixelsHigh {
                    for x in 0..<image.pixelsWide {
                        guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                        luminances.append(0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
                                          + 0.0722 * linear(color.blueComponent))
                    }
                }
                XCTAssertFalse(luminances.isEmpty)
                guard !luminances.isEmpty else { continue }
                luminances.sort()
                let face = luminances[luminances.count / 10]
                let ink = luminances[luminances.count * 95 / 100]
                let contrast = (ink + 0.05) / (face + 0.05)
                print(String(format: "MUSIC_PANEL_CONTRAST %@ %@ %.2f:1", appearance, finish, contrast))
                XCTAssertLessThan(face, 0.12)
                XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(appearance) / \(finish) title contrast \(contrast)")
                capture(panel, name: "Music-Notch-\(appearance)-\(finish)")
                app.terminate()
            }
        }
    }

    @MainActor
    func testFinishSwitchInLightAndDark() {
        let app = XCUIApplication()
        app.launchArguments = ["-core-appearance", "light"]
        app.launch()
        let window = app.windows["CoreWidgets"]
        let options = app.descendants(matching: .any)["appearance-menu"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        options.click()
        app.menuItems["Monochrome"].click()
        capture(window, name: "Overview-Monochrome-Light")
        options.click()
        app.menuItems["Graphite & Yellow"].click()
        capture(window, name: "Overview-Graphite-Light")
        app.launchArguments = ["-core-appearance", "dark"]
        app.launch()
        XCTAssertTrue(app.buttons["scene-music"].waitForExistence(timeout: 5))
        capture(window, name: "Overview-Graphite-Dark")
    }

    @MainActor private func screenshotImage(of element: XCUIElement) -> NSImage {
        let frame = element.frame
        if !CGDisplayBounds(CGMainDisplayID()).contains(frame) {
            let screens = NSScreen.screens
            for (index, display) in screens.enumerated() where index < XCUIScreen.screens.count {
                guard let id = display.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { continue }
                let bounds = CGDisplayBounds(id.uint32Value)
                guard bounds.contains(frame) else { continue }
                let shot = XCUIScreen.screens[index].screenshot().image
                guard let pixels = shot.cgImage(forProposedRect: nil, context: nil, hints: nil) else { break }
                let scale = CGFloat(pixels.width) / bounds.width
                let crop = frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                    .applying(.init(scaleX: scale, y: scale)).integral
                if let image = pixels.cropping(to: crop) {
                    return NSImage(cgImage: image, size: frame.size)
                }
            }
        }
        return element.screenshot().image
    }

    @MainActor private func capture(_ element: XCUIElement, name: String) {
        let shot = XCTAttachment(image: screenshotImage(of: element))
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testPerformanceAndCacheSectionsOpen() {
        let app = XCUIApplication()
        app.launch()
        let cpu = app.coreModule("cpu")
        XCTAssertTrue(cpu.waitForExistence(timeout: 8))
        cpu.click()
        XCTAssertTrue(app.staticTexts["CPU activity"].waitForExistence(timeout: 5))
        app.coreModule("gpu").click()
        let result = app.staticTexts["performance-reading"]
        let resolved = NSPredicate(format: "exists == true AND (label CONTAINS %@ OR value CONTAINS %@ OR label CONTAINS %@ OR value CONTAINS %@)",
                                   "GPU activity", "GPU activity", "Busiest GPU", "Busiest GPU")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: resolved, object: result)], timeout: 5), .completed)
        app.coreModule("cleanup").click()
        XCTAssertTrue(app.buttons["Safari Cache…"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Choose App Cache…"].exists)
        XCTAssertTrue(app.buttons["Open Trash"].exists)
        let enable = app.buttons["Enable One-Click Empty Trash"]
        if enable.exists {
            enable.click()
            XCTAssertTrue(app.buttons["Allow Finder"].waitForExistence(timeout: 5))
            app.buttons["Cancel"].click()
            XCTAssertTrue(enable.exists)
        }
    }

    @MainActor
    func testNavigatesRealDashboardAndPublishesWidgetSnapshot() {
        let app = XCUIApplication()
        app.launchArguments = ["-core-appearance", "light"]
        app.launch()
        XCTAssertTrue(app.windows["CoreWidgets"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Snapshot saved at"].waitForExistence(timeout: 10))
        let sections = [("audio", "Mute"), ("power", "Charge cycles"),
                        ("network", "Transport"), ("storage", "Capacity")]
        for (section, field) in sections {
            let button = app.coreModule("\(section)")
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.click()
            XCTAssertTrue(app.staticTexts[field].waitForExistence(timeout: 5), "Missing field in \(section): \(field)")
        }
        XCTAssertTrue(app.buttons["Choose folder"].exists)
        app.coreModule("overview").click()
        XCTAssertTrue(app.buttons["Update widgets"].exists)
    }

    @MainActor
    func testQuickPanelOpensAndNavigatesWithNativeControls() {
        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = UUID().uuidString
        app.launch()
        app.activate()
        XCTAssertTrue(app.staticTexts["Snapshot saved at"].waitForExistence(timeout: 10))
        let menu = app.menuBars.menuBarItems["Notch"]
        menu.click()
        menu.menuItems["Open Notch"].click()
        let storage = app.descendants(matching: .any)["quick-storage"].firstMatch
        guard storage.waitForExistence(timeout: 5) else {
            XCTFail("The Notch did not expose its Storage control.")
            return
        }
        XCTAssertTrue(app.descendants(matching: .any)["quick-volume"].firstMatch.exists)
        XCTAssertTrue(app.buttons["quick-mute"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["quick-output-device"].firstMatch.exists)
        app.buttons["Open Dashboard"].click()
        XCTAssertTrue(app.staticTexts["Snapshot saved at"].waitForExistence(timeout: 5))
        XCTAssertFalse(storage.exists)
    }

    @MainActor
    func testCustomizerCombinesSoundMusicAndCalendarAndPersists() {
        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = UUID().uuidString
        app.launch()
        app.activate()
        XCTAssertTrue(app.staticTexts["Snapshot saved at"].waitForExistence(timeout: 10))
        openQuickPanel(in: app)
        app.buttons["customize-notch"].click()
        for name in ["power", "network", "storage", "music", "calendar"] {
            let button = app.buttons["notch-toggle-\(name)"]
            XCTAssertTrue(button.waitForExistence(timeout: 4))
            button.click()
        }
        app.buttons["Move Music earlier"].click()
        app.buttons["customize-notch"].click()
        assertCustomLayout(in: app)
        app.launch()
        app.activate()
        XCTAssertTrue(app.staticTexts["Snapshot saved at"].waitForExistence(timeout: 10))
        openQuickPanel(in: app)
        assertCustomLayout(in: app)
    }

    @MainActor
    func testPrivacyPolicyAvailableOfflineInSettings() {
        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = UUID().uuidString
        app.launch()
        app.buttons["dashboard-settings"].click()
        let button = app.buttons["settings-privacy-policy"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.click()
        XCTAssertTrue(app.staticTexts["Optional permissions"].waitForExistence(timeout: 3))
        app.buttons["Done"].click()
        XCTAssertTrue(button.exists)
    }

    @MainActor
    private func waitForQuietNotch(_ bridge: XCUIElement) {
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (bridge.value as? String ?? "").isEmpty
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 6), .completed)
    }

    @MainActor
    private func openQuickPanel(in app: XCUIApplication) {
        let menu = app.menuBars.menuBarItems["Notch"]
        menu.click()
        menu.menuItems["Open Notch"].click()
    }

    @MainActor
    private func assertCustomLayout(in app: XCUIApplication) {
        let music = app.descendants(matching: .any)["quick-music"].firstMatch
        let sound = app.descendants(matching: .any)["quick-audio"].firstMatch
        XCTAssertTrue(music.waitForExistence(timeout: 5))
        XCTAssertTrue(sound.exists)
        XCTAssertTrue(app.descendants(matching: .any)["quick-calendar"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["quick-power"].firstMatch.exists)
        XCTAssertLessThan(music.frame.midX, sound.frame.midX)
    }

    @MainActor
    func testSettingsPinsPanelToBuiltInDisplayAndPersists() throws {
        let displays = NSScreen.screens.compactMap { screen -> (CGRect, Bool)? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            return (CGDisplayBounds(number.uint32Value), CGDisplayIsBuiltin(number.uint32Value) != 0)
        }
        guard let builtIn = displays.first(where: { $0.1 })?.0,
              let external = displays.first(where: { !$0.1 })?.0 else {
            throw XCTSkip("The placement test requires an active built-in and external display.")
        }

        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = UUID().uuidString
        app.launch()
        let settingsButton = app.buttons["dashboard-settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 8))
        settingsButton.click()
        let settings = app.windows.containing(.any, identifier: "settings-display").firstMatch
        guard settings.waitForExistence(timeout: 5) else {
            return XCTFail("Settings did not open.")
        }
        XCTAssertTrue(settings.descendants(matching: .any)["settings-login"].firstMatch.exists)
        let picker = settings.descendants(matching: .any)["settings-display"].firstMatch

        if !external.contains(CGPoint(x: settings.frame.midX, y: settings.frame.midY)) {
            let externalScreen = try XCTUnwrap(NSScreen.screens.first { screen in
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
                return CGDisplayIsBuiltin(number.uint32Value) == 0
            })
            let menu = app.menuBars.menuBarItems["Window"]
            menu.click()
            menu.menuItems["Move to " + externalScreen.localizedName].click()
        }
        XCTAssertTrue(external.contains(CGPoint(x: settings.frame.midX, y: settings.frame.midY)))

        openQuickPanel(in: app)
        let closePanel = app.buttons["close-quick-panel"]
        guard closePanel.waitForExistence(timeout: 5) else {
            return XCTFail("The Notch did not open.")
        }
        XCTAssertTrue(external.contains(closePanel.frame))

        picker.click()
        app.menuItems["Built-in Mac Display"].click()
        XCTAssertTrue(builtIn.contains(closePanel.frame))

        app.launch()
        openQuickPanel(in: app)
        XCTAssertTrue(closePanel.waitForExistence(timeout: 5))
        XCTAssertTrue(builtIn.contains(closePanel.frame))
    }

    @MainActor
    func testNotchControlsStayInsideCameraBandAndExpandOnHover() throws {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }),
              let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            throw XCTSkip("A notch display is required.")
        }
        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = UUID().uuidString
        app.launch()
        let tab = app.buttons["core-notch-control"]
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        waitForQuietNotch(tab)
        let display = CGDisplayBounds(CGDirectDisplayID(screenNumber.uint32Value))
        XCTAssertEqual(tab.frame.minY, display.minY, accuracy: 1)
        XCTAssertEqual(tab.frame.height, screen.safeAreaInsets.top, accuracy: 1)
        let point = CGPoint(x: tab.frame.minX + 11, y: tab.frame.midY)
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                 kCGNullWindowID) as? [[String: Any]] ?? []
        let higherOverlay = windows.contains { window in
            guard let layer = window[kCGWindowLayer as String] as? Int,
                  layer > NSWindow.Level.statusBar.rawValue,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            // Ignore full-display shields. A competing notch panel is centered and compact.
            return frame.width < display.width * 0.8 && frame.height < display.height * 0.5
                && frame.contains(point)
        }
        try XCTSkipIf(higherOverlay, "Another overlay covers the notch tab and can intercept the hover.")
        let shoulder = tab.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        let outside = shoulder.withOffset(CGVector(dx: display.minX + 40 - point.x, dy: display.height * 0.65))
        // XCTest owns the pointer while its full-screen automation layer is active.
        outside.hover()
        shoulder.hover()
        let control = app.descendants(matching: .any)["quick-storage"].firstMatch
        let pin = app.buttons["quick-panel-pin"]
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        pin.hover()
        let remainedVisible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: control)
        remainedVisible.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [remainedVisible], timeout: 0.6), .completed)
        outside.hover()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: control)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed)

        shoulder.click()
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        XCTAssertEqual(pin.label, "Return to Hover")
        pin.click()
        XCTAssertEqual(pin.label, "Pin Notch")
        outside.hover()
        let unpinned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: control)
        XCTAssertEqual(XCTWaiter.wait(for: [unpinned], timeout: 5), .completed)

        app.buttons["dashboard-settings"].click()
        let hoverSwitch = app.descendants(matching: .any)["settings-hover"].firstMatch
        XCTAssertTrue(hoverSwitch.waitForExistence(timeout: 5))
        hoverSwitch.click()
        shoulder.hover()
        XCTAssertFalse(control.waitForExistence(timeout: 1))
        shoulder.click()
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        outside.hover()
        let stayedOpen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: control)
        stayedOpen.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [stayedOpen], timeout: 1), .completed)
    }

    @MainActor
    func testDisablingNotchKeepsShortcutAndPersists() throws {
        guard NSScreen.screens.contains(where: { $0.safeAreaInsets.top > 0 }) else {
            throw XCTSkip("A notch display is required.")
        }
        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_LAYOUT"] = UUID().uuidString
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = UUID().uuidString
        app.launch()
        let bridge = app.buttons["core-notch-control"]
        XCTAssertTrue(bridge.waitForExistence(timeout: 5))
        app.buttons["dashboard-settings"].click()

        let notchToggle = app.descendants(matching: .any)["settings-notch"].firstMatch
        XCTAssertTrue(notchToggle.waitForExistence(timeout: 5))
        notchToggle.click()
        XCTAssertFalse(bridge.exists)
        XCTAssertFalse(app.descendants(matching: .any)["settings-hover"].firstMatch.isEnabled)
        openQuickPanel(in: app)
        XCTAssertTrue(app.buttons["close-quick-panel"].waitForExistence(timeout: 5))
        XCTAssertFalse(bridge.exists)

        app.launch()
        XCTAssertTrue(app.buttons["dashboard-settings"].waitForExistence(timeout: 5))
        XCTAssertFalse(bridge.exists)
    }

    @MainActor
    func testDesktopMusicIsOptionalAndPersists() throws {
        let app = XCUIApplication()
        app.launchEnvironment["COREWIDGETS_TEST_SETTINGS"] = UUID().uuidString
        app.launch()
        let settingsButton = app.buttons["dashboard-settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 8))
        let appPath = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "gr.ckesidis.core")
            .first(where: { $0.isActive })?.bundleURL)
        let playerURL = appPath.appending(path: "Contents/Library/LoginItems/CoreWidgets Live Music.app")
        let player = XCUIApplication(url: playerURL).descendants(matching: .any)["desktop-music-hide"].firstMatch

        settingsButton.click()
        let toggle = app.descendants(matching: .any)["settings-desktop-music"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let wasEnabled = (toggle.value as? NSNumber)?.boolValue ?? ((toggle.value as? String) == "1")
        if !wasEnabled { toggle.click() }
        XCTAssertTrue(player.waitForExistence(timeout: 5))
        XCTAssertEqual(player.label, "Hide Desktop Music")
        let layout = app.descendants(matching: .any)["settings-live-music-layout"].firstMatch
        let original = (layout.value as? String) ?? "Vertical"
        layout.click()
        app.menuItems["Album Sleeve"].click()
        let sleeve = XCUIApplication(url: playerURL).descendants(matching: .any)["desktop-sleeve-layout"].firstMatch
        XCTAssertTrue(sleeve.waitForExistence(timeout: 6))
        capture(sleeve, name: "Live-Desktop-Album-Sleeve")
        if original != "Album Sleeve" {
            layout.click()
            app.menuItems[original].click()
            XCTAssertTrue(sleeve.waitForNonExistence(timeout: 6))
        }

        app.terminate()
        XCTAssertTrue(player.waitForExistence(timeout: 5))

        app.launch()
        XCTAssertTrue(player.waitForExistence(timeout: 8))
        settingsButton.click()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        if !wasEnabled {
            toggle.click()
            XCTAssertTrue(player.waitForNonExistence(timeout: 5))
        }
    }

    @MainActor
    func testDarkAppearanceAndStorageDeepLink() {
        let app = XCUIApplication()
        app.launchArguments = ["-core-appearance", "dark"]
        app.launch()
        app.activate()
        XCTAssertTrue(app.staticTexts["Snapshot saved at"].waitForExistence(timeout: 10))
        app.coreModule("audio").click()
        XCTAssertTrue(app.staticTexts["Device preset"].waitForExistence(timeout: 5))

        XCTAssertTrue(NSWorkspace.shared.open(URL(string: "ckesid-core://open/storage")!))
        XCTAssertTrue(app.staticTexts["Folder breakdown"].waitForExistence(timeout: 6))
    }

}


extension XCUIElement {
    // Use native paste so the Mac's current keyboard language and Caps Lock state do not
    // alter test data. Preserve every pasteboard representation and restore it afterwards.
    @MainActor func corePaste(_ text: String) {
        let pasteboard = NSPasteboard.general
        let previous = (pasteboard.pasteboardItems ?? []).map { source in
            let copy = NSPasteboardItem()
            for type in source.types { if let data = source.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        defer {
            pasteboard.clearContents()
            if !previous.isEmpty { pasteboard.writeObjects(previous) }
        }
        click()
        typeKey("v", modifierFlags: .command)
    }
    @MainActor func coreModule(_ name: String) -> XCUIElement {
        if name == "overview" { return buttons["module-overview"] }
        let target = buttons["library-open-" + name]
        buttons["sidebar-library"].click()
        if name == "music" || name == "cleanup" {
            let title = name == "music" ? "Music controls" : "Cleanup"
            let control = buttons[title]
            windows["CoreWidgets"].scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -900)
            return control
        }
        if !target.isHittable { windows["CoreWidgets"].scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -450) }
        return target
    }
    @MainActor func corePetSettings() -> XCUIElement {
        buttons["dashboard-settings"].click()
        return radioButtons["Desk Pet"]
    }

}
