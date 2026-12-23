import AppKit
import XCTest

final class PetIdentityTests: XCTestCase {
    func testExistingPetPreferencesAndMalformedNewDetailsKeepTheOriginalPet() throws {
        var old = CompanionPreferences()
        old.enabled = true
        old.skin = .orion
        old.size = .large
        old.bubbles = false
        old.dockSpan = 0.32
        old.selected = .widget(UUID())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        XCTAssertNil(json["identity"])
        json["identity"] = "malformed new field"
        let restored = try JSONDecoder().decode(CompanionPreferences.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(restored.enabled)
        XCTAssertEqual(restored.skin, .orion)
        XCTAssertEqual(restored.size, .large)
        XCTAssertEqual(restored.bubbles, false)
        XCTAssertEqual(restored.dockSpan, 0.32)
        XCTAssertEqual(restored.selected, old.selected)
        XCTAssertNil(restored.identity)
        XCTAssertEqual((restored.identity ?? PetIdentity()).personality, .playful)
    }

    func testNamesStayShortUnicodeSafeAndProfilesRoundTripWithFutureValues() throws {
        let family = "👨‍👩‍👧‍👦"
        XCTAssertEqual(PetIdentity.cleanName("  My\n\tBuddy  "), "My Buddy")
        XCTAssertEqual(PetIdentity.cleanName(String(repeating: family, count: 21)).count, 20)
        XCTAssertEqual(PetIdentity.cleanName(family), family)
        XCTAssertEqual(PetIdentity.cleanName("Byte\u{0000}"), "Byte")
        let future = Data(#"{"name":"  Νέφος  ","personality":"new-mood","accessory":"new-hat"}"#.utf8)
        let decoded = try JSONDecoder().decode(PetIdentity.self, from: future)
        XCTAssertEqual(decoded.name, "Νέφος")
        XCTAssertEqual(decoded.personality, .playful)
        XCTAssertEqual(decoded.accessory, .none)
        XCTAssertTrue(decoded.focusBuddy)
        var profile = decoded
        profile.personality = .shy; profile.accessory = .scarf; profile.focusBuddy = false
        XCTAssertEqual(try JSONDecoder().decode(PetIdentity.self, from: JSONEncoder().encode(profile)), profile)
        XCTAssertEqual(PetIdentity().displayName(fallback: "Pip"), "Pip")
        XCTAssertGreaterThan(PetPersonality.shy.interval.lowerBound, PetPersonality.playful.interval.upperBound)
        XCTAssertLessThan(PetPersonality.calm.stride, PetPersonality.playful.stride)
    }

    func testFocusReceiptRequiresARealEndAndNeverReplaysAStaleCompletion() throws {
        let now = Date(timeIntervalSinceReferenceDate: 500_000)
        let session = try XCTUnwrap(FocusSession(until: now.addingTimeInterval(10), now: now))
        var receipt = PetFocusReceipt()
        XCTAssertFalse(receipt.consumeCompletion(session, at: now))
        XCTAssertNil(receipt.lastEnd)
        XCTAssertTrue(receipt.consumeCompletion(session, at: session.end))
        receipt = try JSONDecoder().decode(PetFocusReceipt.self, from: JSONEncoder().encode(receipt))
        XCTAssertFalse(receipt.consumeCompletion(session, at: session.end.addingTimeInterval(1)))
        let later = try XCTUnwrap(FocusSession(until: now.addingTimeInterval(30), now: now.addingTimeInterval(20)))
        XCTAssertFalse(receipt.consumeCompletion(later, at: later.end.addingTimeInterval(121)))
        XCTAssertEqual(receipt.lastEnd, later.end)
        XCTAssertFalse(receipt.consumeCompletion(later, at: later.end.addingTimeInterval(122)))
    }

    @MainActor
    func testRealFocusDeadlineFinishesOnceWhileCancellationAndReplacementStayQuiet() async throws {
        let clock = PetFocusClock()
        var completions: [FocusSession] = []
        clock.onCompletion = { completions.append($0) }
        func shortSession(_ seconds: TimeInterval) throws -> FocusSession {
            let now = Date()
            return try XCTUnwrap(FocusSession(until: now.addingTimeInterval(seconds), now: now))
        }
        let first = try shortSession(0.10)
        clock.observe(first)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(completions, [first])
        clock.observe(first) // Reopening an already-ended session cannot replay it.
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(completions, [first])
        clock.observe(try shortSession(0.08))
        clock.observe(nil)
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertEqual(completions, [first])
        clock.observe(try shortSession(0.08))
        let replacement = try shortSession(0.16)
        clock.observe(replacement)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(completions, [first, replacement])
        clock.observe(nil)
    }

    func testWearablesKeepTheCanvasAndFeetAcrossEveryBuiltInCharacter() throws {
        for skin in CompanionSkin.allCases where skin != .custom {
            let base = CompanionArtwork.sprite(skin)
            let original = try XCTUnwrap(base.dataProvider?.data) as Data
            XCTAssertEqual(try XCTUnwrap(PetWearables.apply(.none, to: base, skin: skin, monochrome: false).dataProvider?.data) as Data, original)
            for item in PetWearable.allCases where item != .none {
                let dressed = PetWearables.apply(item, to: base, skin: skin, monochrome: false)
                let pixels = try XCTUnwrap(dressed.dataProvider?.data) as Data
                XCTAssertEqual(dressed.width, base.width)
                XCTAssertEqual(dressed.height, base.height)
                XCTAssertEqual(pixels.suffix(base.bytesPerRow * 2), original.suffix(base.bytesPerRow * 2), "Sole changed: \(skin)/\(item)")
                XCTAssertNotEqual(pixels, original, "Missing accessory: \(skin)/\(item)")
                let mono = PetWearables.apply(item, to: base, skin: skin, monochrome: true)
                let monoPixels = try XCTUnwrap(mono.dataProvider?.data) as Data
                // Sunglasses are black and silver in both finishes; everything else carries a color that Monochrome replaces.
                if item == .sunglasses { XCTAssertEqual(pixels, monoPixels) } else { XCTAssertNotEqual(pixels, monoPixels) }
            }
        }
        let frames = CompanionFrames(skin: .pip, custom: nil, monochrome: false, accessory: .scarf)
        XCTAssertNotEqual(try XCTUnwrap(frames.focus.dataProvider?.data) as Data, try XCTUnwrap(frames.walk[0].dataProvider?.data) as Data)
        if let path = ProcessInfo.processInfo.environment["PET_WARDROBE_SHEET"] {
            let skins = CompanionSkin.allCases.filter { $0 != .custom }
            let width = 416, height = skins.count * 104
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(red: 43.0/255, green: 45.0/255, blue: 49.0/255, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .none
            for (row, skin) in skins.enumerated() {
                for (column, item) in PetWearable.allCases.enumerated() {
                    let image = PetWearables.apply(item, to: CompanionArtwork.sprite(skin), skin: skin, monochrome: false)
                    context.draw(image, in: CGRect(x: column * 104 + 10, y: (skins.count - row - 1) * 104 + 10, width: 84, height: 84))
                }
            }
            let image = try XCTUnwrap(context.makeImage())
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }

    @MainActor
    func testLivePanelFocusSuppressesMusicMessagesAndFeedingThenRestoresItsPose() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let area = CGRect(x: screen.visibleFrame.midX - 100, y: screen.visibleFrame.midY, width: 200, height: 30)
        let route = try XCTUnwrap(CompanionRoute(area: area, screen: screen.visibleFrame, orbit: false, size: 54))
        let panel = CompanionPanel(pointerLocation: { CGPoint(x: -100_000, y: -100_000) })
        defer { panel.stop(); panel.orderOut(nil) }
        panel.present(route: route, frames: CompanionFrames(skin: .pip, custom: nil, monochrome: false, accessory: .collar),
                      size: 54, pace: .stroll, orbit: false, dock: nil, skin: .pip, reducedMotion: false, monochrome: false)
        let view = try XCTUnwrap(panel.contentView)
        func pose() -> String? { view.accessibilityValue() as? String }
        panel.setDisplayName("Byte")
        XCTAssertEqual(view.accessibilityLabel(), "Byte")
        panel.setMusic(true)
        XCTAssertEqual(pose(), "dance")
        panel.setFocusing(true)
        XCTAssertEqual(pose(), "focus")
        let held = view.accessibilityFrame()
        try await Task.sleep(for: .milliseconds(240))
        XCTAssertEqual(held, view.accessibilityFrame())
        XCTAssertFalse(panel.say("This should stay quiet"))
        panel.feed { XCTFail("Feeding must wait for focus to end") }
        XCTAssertFalse(panel.isFeeding)
        XCTAssertFalse(panel.celebrate())
        panel.setFocusing(false)
        XCTAssertEqual(pose(), "dance")
        XCTAssertTrue(panel.celebrate())
        XCTAssertEqual(pose(), "celebrate")
        XCTAssertTrue(panel.isCelebrating)
        panel.setResting(true)
        XCTAssertEqual(pose(), "nap")
        XCTAssertFalse(panel.isCelebrating)
        panel.setResting(false)
        panel.setMusic(false)
        XCTAssertEqual(pose(), "walk")
    }
}
