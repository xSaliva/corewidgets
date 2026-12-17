import AppKit
import ImageIO
import AVFoundation
import Foundation
import XCTest

final class CoreTests: XCTestCase {
    func testPetFullScreenRespectsSeparateDisplaysAndKeepsMaximizedWindowsVisible() {
        typealias Viewport = PetFullScreen.Display
        typealias Window = PetFullScreen.Window
        let builtIn = Viewport(id: 1, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900), topInset: 32)
        let left = Viewport(id: 2, bounds: CGRect(x: -1920, y: -200, width: 1920, height: 1080), topInset: 24)
        let displays = [builtIn, left]
        let full = Window(bounds: left.bounds, belongsToActiveApp: false)
        let zoom = Window(bounds: CGRect(x: 0, y: 32, width: 1440, height: 806), belongsToActiveApp: true)
        XCTAssertEqual(PetFullScreen.coveredDisplays(displays, windows: [zoom, full], immersive: false, separateSpaces: true), [left.id])
        let cameraSafe = Window(bounds: CGRect(x: 0, y: 33, width: 1440, height: 867), belongsToActiveApp: true)
        XCTAssertTrue(PetFullScreen.coveredDisplays(displays, windows: [cameraSafe], immersive: false, separateSpaces: true).isEmpty)
        XCTAssertEqual(PetFullScreen.coveredDisplays(displays, windows: [cameraSafe], immersive: true, separateSpaces: true), [1])
        let inactiveZoom = Window(bounds: cameraSafe.bounds, belongsToActiveApp: false)
        XCTAssertEqual(PetFullScreen.coveredDisplays(displays, windows: [inactiveZoom, full], immersive: true, separateSpaces: true), [left.id])
        let inactiveFullScreen = Window(bounds: cameraSafe.bounds, belongsToActiveApp: false, owner: 42)
        let titlebar = Window(bounds: CGRect(x: 0, y: 33, width: 1440, height: 32), belongsToActiveApp: false, owner: 42, visible: false)
        XCTAssertEqual(PetFullScreen.coveredDisplays(displays, windows: [inactiveFullScreen, titlebar], immersive: false, separateSpaces: true), [builtIn.id])
        XCTAssertTrue(PetFullScreen.coveredDisplays(displays, windows: [inactiveZoom, titlebar], immersive: false, separateSpaces: true).isEmpty)
        let split = Window(bounds: CGRect(x: 0, y: 32, width: 700, height: 868), belongsToActiveApp: true)
        XCTAssertEqual(PetFullScreen.coveredDisplays(displays, windows: [split], immersive: true, separateSpaces: true), [builtIn.id])
        XCTAssertTrue(PetFullScreen.coveredDisplays(displays, windows: [zoom], immersive: false, separateSpaces: true).isEmpty)
        XCTAssertEqual(PetFullScreen.coveredDisplays(displays, windows: [], immersive: true, separateSpaces: false), [1, 2])
        XCTAssertEqual(PetFullScreen.coveredDisplays([builtIn], windows: [], immersive: true, separateSpaces: true), [1])
    }

    func testDanceFollowsTheSameTurnsWithoutRestingOrJumpingOnPlayAndPause() throws {
        let route = try XCTUnwrap(CompanionRoute(area: CGRect(x: 200, y: 200, width: 230, height: 160),
            screen: CGRect(x: 0, y: 0, width: 1000, height: 800), orbit: true, size: 36))
        let walk = CompanionScore(route: route, speed: 23, dock: nil)
        let dance = walk.travelling
        XCTAssertTrue(dance.beats.allSatisfy { $0.from != $0.to })
        func position(_ score: CompanionScore, _ t: Double) -> CGPoint {
            let b = score.beats.last { $0.start <= t }!
            let k = (t - b.start) / b.duration
            return CGPoint(x: b.from.x + (b.to.x - b.from.x) * k, y: b.from.y + (b.to.y - b.from.y) * k)
        }
        for (from, to) in [(walk, dance), (dance, walk)] {
            for t in stride(from: 0.0, to: from.duration, by: 0.17) {
                let a = position(from, t), b = position(to, to.phase(forMovingTime: from.movingTime(at: t)))
                XCTAssertEqual(a.x, b.x, accuracy: 0.0001)
                XCTAssertEqual(a.y, b.y, accuracy: 0.0001)
            }
        }
    }

    func testPetMessagesStayShortAndShuffleWithoutRepeatsAcrossRelaunches() throws {
        let lines = PetMessages.lines
        XCTAssertGreaterThanOrEqual(lines.count, 100)
        XCTAssertEqual(Set(lines).count, lines.count)
        XCTAssertTrue(lines.allSatisfy { !$0.isEmpty && $0.count <= 55 })
        XCTAssertEqual(PetMessages.interval, 300...600)
        var words = PetMessages()
        var cycle = (0..<31).map { _ in words.next() }
        words = try JSONDecoder().decode(PetMessages.self, from: JSONEncoder().encode(words))
        cycle += (31..<lines.count).map { _ in words.next() }
        XCTAssertEqual(Set(cycle), Set(lines))
        XCTAssertNotEqual(cycle.last, words.next())
    }

    func testOneMealPerLocalDaySurvivesMidnightAndRelaunch() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Athens"))
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 0, minute: 2)))
        let tomorrow = try XCTUnwrap(cal.date(byAdding: .day, value: 1, to: now))
        var meal = PetMeal()
        XCTAssertEqual(PetMeal.invitation, "play some music and feed me")
        XCTAssertTrue(meal.needsInvitation(now, calendar: cal))
        XCTAssertFalse(meal.hungry(now, calendar: cal))
        meal.invite(at: now)
        meal = try JSONDecoder().decode(PetMeal.self, from: JSONEncoder().encode(meal))
        XCTAssertFalse(meal.needsInvitation(now, calendar: cal))
        XCTAssertTrue(meal.hungry(now, calendar: cal))
        meal.finish(at: now)
        XCTAssertFalse(meal.hungry(now.addingTimeInterval(15), calendar: cal))
        XCTAssertTrue(meal.needsInvitation(tomorrow, calendar: cal))
        XCTAssertFalse(meal.hungry(tomorrow, calendar: cal))
    }

    func testPetBubbleFitsScreenEdgesAndPointsBackAtThePet() {
        for screen in [CGRect(x: -1720, y: 200, width: 1720, height: 970), CGRect(x: 0, y: -900, width: 1440, height: 876)] {
            for x in [screen.minX, screen.midX, screen.maxX - 28] {
                for y in [screen.minY, screen.midY, screen.maxY - 28] {
                    let pet = CGRect(x: x, y: y, width: 28, height: 28)
                    let lay = PetBubblePlacement(pet: pet, size: .init(width: 185, height: 49), visible: screen)
                    XCTAssertTrue(screen.contains(lay.frame))
                    XCTAssertFalse(pet.intersects(lay.frame))
                    XCTAssertEqual(lay.above, y < screen.maxY - 28)
                    XCTAssertLessThanOrEqual(abs(lay.frame.minX + lay.tipX - pet.midX), 2)
                }
            }
        }
    }

    @MainActor
    func testActualPetPanelFreezesUnderPointerAndEatsNotesOnlyDuringPlayback() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let area = CGRect(x: screen.visibleFrame.midX - 100, y: screen.visibleFrame.midY, width: 200, height: 30)
        let route = try XCTUnwrap(CompanionRoute(area: area, screen: screen.visibleFrame, orbit: false, size: 54))
        var pointer = CGPoint(x: area.midX, y: area.midY - 150)
        let panel = CompanionPanel(pointerLocation: { pointer })
        defer { panel.stop(); panel.orderOut(nil) }
        panel.present(route: route, frames: CompanionFrames(skin: .pip, custom: nil, monochrome: false),
                      size: 54, pace: .stroll, orbit: false, dock: nil, skin: .pip, reducedMotion: false, monochrome: false)
        let sprite = try XCTUnwrap(panel.contentView)
        func pose() -> String? { sprite.accessibilityValue() as? String }
        func waitFor(_ expected: String) async throws {
            for _ in 0..<35 {
                if pose() == expected { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTFail("Expected " + expected + ", got " + (pose() ?? "nil"))
        }
        try await Task.sleep(for: .milliseconds(120))
        let box = sprite.accessibilityFrame()
        pointer = CGPoint(x: box.midX, y: box.midY)
        try await waitFor("hover")
        let held = sprite.accessibilityFrame()
        try await Task.sleep(for: .milliseconds(470))
        XCTAssertEqual(held, sprite.accessibilityFrame())
        panel.setMusic(true)
        XCTAssertEqual(pose(), "hover")
        pointer = CGPoint(x: box.midX, y: box.midY - 150)
        try await waitFor("dance")
        let dancingFrom = sprite.accessibilityFrame()
        try await Task.sleep(for: .milliseconds(540))
        XCTAssertGreaterThan(abs(sprite.accessibilityFrame().midX - dancingFrom.midX), 5)
        let carrier = try XCTUnwrap(sprite.layer?.sublayers?.first)
        XCTAssertNotNil(carrier.animation(forKey: "course"))
        XCTAssertNotNil(carrier.sublayers?.first?.animation(forKey: "dance"))
        XCTAssertNotNil(carrier.sublayers?.first?.animation(forKey: "danceFeet"))
        panel.setMusic(false)
        try await waitFor("walk")
        let resumed = sprite.accessibilityFrame()
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertGreaterThan(abs(sprite.accessibilityFrame().midX - resumed.midX), 3)
        XCTAssertTrue(panel.say(PetMeal.invitation))
        XCTAssertTrue(NSApp.windows.contains { $0.title == "Desk Pet Message" && $0.isVisible && $0.ignoresMouseEvents })
        panel.dismissBubble()
        var completions = 0
        panel.feed { completions += 1 }
        XCTAssertFalse(panel.isFeeding)
        panel.setMusic(true)
        panel.feed { completions += 1 }
        try await waitFor("eat")
        let notes = try XCTUnwrap(NSApp.windows.first { $0.title == "Desk Pet Music Notes" && $0.isVisible })
        XCTAssertTrue(notes.ignoresMouseEvents)
        XCTAssertEqual(notes.contentView?.layer?.sublayers?.count, 8)
        panel.setMusic(false)
        XCTAssertFalse(notes.isVisible)
        XCTAssertEqual(completions, 0)
        panel.setMusic(true)
        panel.feed { completions += 1 }
        try await Task.sleep(for: .seconds(4))
        XCTAssertEqual(completions, 1)
        XCTAssertFalse(panel.isFeeding)
        XCTAssertEqual(pose(), "dance")
        panel.setResting(true)
        XCTAssertEqual(pose(), "nap")
    }

    func testSixPixelPetsHaveDistinctSilhouettesWalkingFramesAndBoundedCustomArtwork() throws {
        let builtIn = CompanionSkin.allCases.filter { $0 != .custom }
        XCTAssertEqual(builtIn.count, 6)
        var silhouettes = Set<Data>()
        for pet in builtIn {
            let first = CompanionArtwork.sprite(pet)
            let second = CompanionArtwork.sprite(pet, step: 1)
            let pixels = try XCTUnwrap(first.dataProvider?.data) as Data
            let silhouette = Data(stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] })
            silhouettes.insert(silhouette)
            XCTAssertNotEqual(pixels, try XCTUnwrap(second.dataProvider?.data) as Data)
            XCTAssertNotEqual(pixels, try XCTUnwrap(CompanionArtwork.sprite(pet, monochrome: true).dataProvider?.data) as Data)
        }
        XCTAssertEqual(silhouettes.count, 6)
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 400,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file)
        let png = try CompanionArtwork.thumbnail(from: file)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 128)
        XCTAssertEqual(image.height, 64)
        try Data("invalid".utf8).write(to: file)
        XCTAssertThrowsError(try CompanionArtwork.thumbnail(from: file))
    }

    func testPetsKeepACommonSoleThroughWalkingAndHaveDistinctPoses() throws {
        for skin in CompanionSkin.allCases where skin != .custom {
            func bytes(_ pose: CompanionPose, _ step: Int) throws -> Data {
                try XCTUnwrap(CompanionArtwork.sprite(skin, step: step, pose: pose).dataProvider?.data) as Data
            }
            let walk = try bytes(.walk, 0)
            for step in 0...1 {
                let frame = try bytes(.walk, step)
                XCTAssertTrue(stride(from: frame.count - 28 * 4 + 3, to: frame.count, by: 4).contains { frame[$0] == 255 })
            }
            XCTAssertNotEqual(walk, try bytes(.hello, 0), skin.title)
            XCTAssertNotEqual(try bytes(.hello, 0), try bytes(.bite, 0), skin.title)
            XCTAssertNotEqual(walk, try bytes(.trick, 2), skin.title)
            XCTAssertNotEqual(try bytes(.trick, 1), try bytes(.trick, 2), skin.title)
            XCTAssertNotEqual(walk, try bytes(.rest, 0), skin.title)
        }
    }

    func testTransparentCustomPNGMarginsAndEmptyArtwork() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 84, height: 68, bitsPerComponent: 8, bytesPerRow: 336,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        XCTAssertNil(CompanionArtwork.groundedCustom(try XCTUnwrap(ctx.makeImage())))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 7, y: 17, width: 30, height: 9))
        let square = try XCTUnwrap(CompanionArtwork.groundedCustom(try XCTUnwrap(ctx.makeImage())))
        XCTAssertEqual(square.width, 30)
        XCTAssertEqual(square.height, 30)
        let data = try XCTUnwrap(square.dataProvider?.data) as Data
        XCTAssertEqual(data[(29 * 30 + 15) * 4 + 3], 255)
        XCTAssertEqual(data[(20 * 30 + 15) * 4 + 3], 0)
    }

    func testScoreRestsInPlaceAndAllSizesStandOnTheDock() throws {
        let screen = CGRect(x: 318, y: -180, width: 1470, height: 890)
        let visible = CGRect(x: 318, y: -102, width: 1470, height: 776)
        let span = PetDockEdge.bottom.automaticSpan(screen: screen, visible: visible, size: 36)
        let suggested = try XCTUnwrap(CompanionRoute(dockOn: screen, visible: visible, span: span, size: 36))
        XCTAssertEqual(suggested.distance / 2, 78 * 1.65, accuracy: 0.001)
        for size in CompanionSize.allCases {
            let route = try XCTUnwrap(CompanionRoute(dockOn: screen, visible: visible, span: 0.12, size: size.points))
            let score = CompanionScore(route: route, speed: 23, dock: .bottom)
            XCTAssertEqual(score.beats.first?.from, score.beats.last?.to)
            XCTAssertEqual(score.duration, score.beats.map(\.duration).reduce(0,+), accuracy: 0.0001)
            XCTAssertTrue(score.beats.contains { $0.pose == .rest })
            XCTAssertTrue(score.beats.contains { $0.pose == .trick })
            for beat in score.beats {
                XCTAssertEqual(route.frame.minY + beat.from.y - size.points / 2, visible.minY - 1)
                if beat.pose != .walk { XCTAssertEqual(beat.from, beat.to) }
            }
        }
    }

    func testWidgetBoundarySurvivesDisplayMoveResolutionChangeAndBackwardsDrag() throws {
        let old = CGRect(x: -1200, y: -80, width: 1000, height: 800)
        let boundary = try XCTUnwrap(WidgetBoundary(selection: CGRect(x: -750, y: 360, width: -200, height: -160), on: old, display: "external"))
        XCTAssertEqual(boundary.frame(on: old), CGRect(x: -950, y: 200, width: 200, height: 160))
        let new = CGRect(x: 0, y: 120, width: 500, height: 400)
        XCTAssertEqual(boundary.frame(on: new), CGRect(x: 125, y: 260, width: 100, height: 80))
        XCTAssertEqual(try JSONDecoder().decode(WidgetBoundary.self, from: JSONEncoder().encode(boundary)), boundary)
        XCTAssertNil(WidgetBoundary(selection: CGRect(x: -1000, y: 100, width: 14, height: 100), on: old, display: "external"))
        XCTAssertNil(WidgetBoundary(selection: CGRect(x: 80, y: 100, width: 114, height: 110), on: old, display: "external"))
    }

    func testDockRouteFitsBottomLeftRightAndRestsForHiddenDock() throws {
        let screen = CGRect(x: -1440, y: 100, width: 1440, height: 900)
        let all = CGRect(x: -1440, y: 100, width: 1440, height: 868)
        XCTAssertNil(CompanionRoute(dockOn: screen, visible: all, span: 0.5, size: 30))
        let bottom = CGRect(x: -1440, y: 170, width: 1440, height: 798)
        let normal = try XCTUnwrap(CompanionRoute(dockOn: screen, visible: bottom, span: 0.5, size: 30))
        XCTAssertTrue(screen.contains(normal.frame))
        XCTAssertEqual(normal.frame.minY + normal.points[0].y - 15, bottom.minY - 1)
        XCTAssertEqual(normal.frame.midX, bottom.midX)
        let shorter = try XCTUnwrap(CompanionRoute(dockOn: screen, visible: bottom, span: 0.25, size: 30))
        XCTAssertLessThan(shorter.distance, normal.distance)
        let fit = try XCTUnwrap(DockFit(selection: CGRect(x: -800, y: 115, width: 540, height: 4),
                                        screen: screen, visible: bottom, display: "built-in"))
        let calibrated = try XCTUnwrap(CompanionRoute(dockOn: screen, visible: bottom, span: fit.span, size: 30, center: fit.center))
        XCTAssertEqual(calibrated.frame.minX + calibrated.points.first!.x, -800, accuracy: 0.01)
        XCTAssertEqual(calibrated.frame.minX + calibrated.points[1].x, -260, accuracy: 0.01)
        for left in [true, false] {
            let visible = CGRect(x: left ? -1360 : -1440, y: 100, width: 1360, height: 868)
            let route = try XCTUnwrap(CompanionRoute(dockOn: screen, visible: visible, span: 0.6, size: 30))
            XCTAssertTrue(screen.contains(route.frame))
            XCTAssertGreaterThan(route.frame.height, route.frame.width)
            let center = route.frame.minX + route.points[0].x
            XCTAssertEqual(center + (left ? -15 : 15), left ? visible.minX - 1 : visible.maxX + 1)
        }
    }

    func testCompanionFollowsNotchWidthAndWidgetEdgesAtConstantSpeed() throws {
        let screen = CGRect(x: 40, y: -15, width: 1280, height: 820)
        let notch = CGRect(x: 540, y: screen.maxY, width: 180, height: 28)
        let walk = try XCTUnwrap(CompanionRoute(area: notch, screen: screen, orbit: false, size: 28))
        XCTAssertEqual(walk.points.count, 3)
        XCTAssertEqual(walk.frame.width, notch.width)
        XCTAssertEqual(walk.frame.maxY, notch.minY)
        XCTAssertEqual(walk.points.first, walk.points.last)
        for widget in [CGRect(x: 100, y: 120, width: 240, height: 140),
                       CGRect(x: 40, y: -15, width: 180, height: 180)] {
            let route = try XCTUnwrap(CompanionRoute(area: widget, screen: screen, orbit: true, size: 32))
            XCTAssertTrue(screen.contains(route.frame))
            XCTAssertEqual(route.points.count, 5)
            XCTAssertEqual(route.points.first, route.points.last)
            for i in 1..<route.points.count {
                let a = route.points[i-1], b = route.points[i]
                XCTAssertEqual((route.times[i] - route.times[i-1]) * route.distance, hypot(b.x-a.x, b.y-a.y), accuracy: 0.00001)
            }
        }
    }

    func testActivityTraceWindowAndIdleGaps() {
        let start = Date(timeIntervalSince1970: 200)
        var trace = ActivityTrace()
        for index in 0...65 { trace.record(index.isMultiple(of: 2) ? 0.3 : 0.7, at: start.addingTimeInterval(Double(index))) }
        XCTAssertEqual(trace.points.count, 60)
        XCTAssertEqual(trace.peak, 0.7)
        XCTAssertEqual(trace.average ?? -1, 0.5, accuracy: 0.0001)
        trace.record(0.4, at: start.addingTimeInterval(90))
        XCTAssertEqual(trace.points.map(\.value), [0.4])
        trace.record(0, at: start.addingTimeInterval(90))
        XCTAssertEqual(trace.points.map(\.value), [0])
        trace.record(nil, at: start.addingTimeInterval(91))
        XCTAssertNil(trace.average)
    }

    func testOutputLayoutsUsePersistentDeviceAndPresetIDs() throws {
        var presets = NotchPresets()
        presets.saveCurrent(named: "Mix")
        let id = try XCTUnwrap(presets.selectedID)
        var rules = OutputLayouts()
        rules.assign(id, to: "headphones")
        rules.assign("work", to: "monitor")
        rules = try JSONDecoder().decode(OutputLayouts.self, from: JSONEncoder().encode(rules))
        XCTAssertEqual(rules.preset(for: "headphones", in: presets), id)
        presets.rename(id, to: "Session")
        XCTAssertEqual(rules.preset(for: "headphones", in: presets), id)
        presets.remove(id)
        XCTAssertNil(rules.preset(for: "headphones", in: presets))
        XCTAssertEqual(rules.preset(for: "monitor", in: presets), "work")
        rules.assign(nil, to: "monitor")
        XCTAssertNil(rules.preset(for: "monitor", in: presets))
    }

    func testFocusDeadlineSurvivesRelaunchAndSleep() throws {
        let now = Date(timeIntervalSince1970: 100)
        XCTAssertNil(FocusSession(minutes: 0, now: now))
        let session = try XCTUnwrap(FocusSession(minutes: 25, now: now))
        let saved = try JSONDecoder().decode(FocusSession.self, from: JSONEncoder().encode(session))
        XCTAssertTrue(saved.isActive(at: now.addingTimeInterval(1499)))
        XCTAssertFalse(saved.isActive(at: now.addingTimeInterval(1500)))
        XCTAssertFalse(saved.isActive(at: now.addingTimeInterval(8000)))
    }

    func testMusicWidgetRefreshesForNewArtworkAndSeeksWithoutRewritingOnEveryTick() {
        let start = Date(timeIntervalSince1970: 1_000)
        let next = start.addingTimeInterval(5)
        let reading = InstrumentReading(value: "Track", detail: "Artist", fraction: nil, notes: [])
        let original = WidgetMusicSnapshot(reading: reading, playing: true,
                                           position: .init(sampledAt: start, elapsed: 30, duration: 180), artwork: nil)
        let playing = WidgetMusicSnapshot(reading: reading, playing: true,
                                          position: .init(sampledAt: next, elapsed: 35, duration: 180), artwork: nil)
        let artwork = WidgetMusicSnapshot(reading: reading, playing: true, position: playing.position, artwork: Data([1, 2, 3]))
        let seek = WidgetMusicSnapshot(reading: reading, playing: true,
                                       position: .init(sampledAt: next, elapsed: 61, duration: 180), artwork: nil)

        XCTAssertFalse(playing.differsFrom(original, at: next))
        XCTAssertTrue(artwork.differsFrom(original, at: next))
        XCTAssertTrue(seek.differsFrom(original, at: next))
    }

    func testCPUUsesBusyTickDeltasAndHandlesWraparound() {
        let earlier = CPUTicks(user: .max - 3, system: 40, idle: 80, nice: 0)
        let later = CPUTicks(user: 4, system: 42, idle: 90, nice: 0)
        XCTAssertEqual(later.usage(since: earlier), 0.5)
        XCTAssertNil(earlier.usage(since: earlier))
        XCTAssertNotNil(PerformanceReadings.cpuTicks())
    }

    func testCacheScanRequiresSpecificFolderAndRechecksFilesBeforeTrash() throws {
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: home) }
        let root = home.appending(path: "Library/Caches", directoryHint: .isDirectory)
        let selected = root.appending(path: "com.example.Browser", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: selected, withIntermediateDirectories: true)
        let existing = selected.appending(path: "resource")
        let secret = home.appending(path: "Downloads-data")
        try Data(repeating: 0, count: 40).write(to: secret)
        try Data(repeating: 1, count: 16).write(to: existing)
        try FileManager.default.createSymbolicLink(at: selected.appending(path: "symlink"), withDestinationURL: secret)

        XCTAssertThrowsError(try CacheFiles.validate(home, home: home))
        XCTAssertThrowsError(try CacheFiles.validate(root, home: home))
        let results = try CacheFiles.scan(selected, home: home)
        XCTAssertEqual(results.map(\.name), ["resource"])
        let file = try XCTUnwrap(results.first)
        XCTAssertTrue(CacheFiles.matches(file, in: selected))
        try Data(repeating: 2, count: 48).write(to: existing, options: .atomic)
        XCTAssertFalse(CacheFiles.matches(file, in: selected))
    }

    func testCapacityRejectsInvalidMeasurements() {
        XCTAssertNil(Capacity(total: 0, free: 0))
        XCTAssertNil(Capacity(total: 100, free: 101))
        XCTAssertNil(Capacity(total: 100, free: -1))
        XCTAssertEqual(Capacity(total: 100, free: 30)?.used, 70)
        XCTAssertEqual(Capacity(total: 100, free: 30)?.fraction, 0.7)
    }

    func testDialAlignmentAndClamping() {
        XCTAssertNil(Measures.dialValue(x: 0, y: 0))
        XCTAssertEqual(Measures.dialValue(x: 0, y: -40), 0.5)
        XCTAssertEqual(Measures.dialValue(x: -40, y: 40), 0)
        XCTAssertEqual(Measures.dialValue(x: 40, y: 40), 1)
        XCTAssertEqual(Measures.percent(.infinity), 0)
    }

    func testTrafficHandlesResetAndStaleSample() {
        let start = TrafficCounter(received: 500, sent: 400)
        let stop = TrafficCounter(received: 2_500, sent: 900)
        XCTAssertEqual(stop.rates(since: start, elapsed: 2), TrafficRate(down: 1_000, up: 250))
        XCTAssertNil(start.rates(since: stop, elapsed: 2))
        XCTAssertNil(stop.rates(since: start, elapsed: 0))
        XCTAssertNil(stop.rates(since: start, elapsed: 60))
    }

    func testDualStackDuplicateIsOneInterface() {
        XCTAssertEqual(Measures.uniqueInterface(["en0", "en0"]), "en0")
        XCTAssertNil(Measures.uniqueInterface(["en0", "en1"]))
        XCTAssertNil(Measures.uniqueInterface([]))
    }

    func testPanelModulesAllowMusicWithSoundAndCalendarInAnyOrder() {
        var layout = PanelLayout([.audio, .audio, .overview, .calendar])
        XCTAssertEqual(layout.modules, [.audio, .calendar])
        layout.toggle(.music)
        layout.move(.music, by: -1)
        layout.move(.audio, by: -1)
        XCTAssertEqual(layout.modules, [.audio, .music, .calendar])
        XCTAssertEqual(layout.rows, 1)
        layout.toggle(.calendar)
        XCTAssertEqual(layout.modules, [.audio, .music])
        layout.toggle(.audio)
        layout.toggle(.music)
        XCTAssertEqual(layout.modules, [])
        XCTAssertEqual(layout.columns, 1)
    }

    func testThreeOrMoreNotchModulesUseTheCompactRow() {
        for count in 1...Module.panelModules.count {
            let layout = PanelLayout(Array(Module.panelModules.prefix(count)))
            XCTAssertEqual(layout.columns, count)
            XCTAssertEqual(layout.rows, 1)
            XCTAssertEqual(layout.usesCompactStrip, count >= 3)
        }
    }

    func testNotchPresetsPersistAndKeepManualLayoutSeparate() throws {
        let legacy = PanelLayout([.storage, .music, .gpu, .audio])
        var presets = NotchPresets(manual: legacy)
        presets.select("music")
        XCTAssertEqual(presets.layout.modules, [.music, .audio])
        presets.select("work")
        XCTAssertEqual(presets.layout.modules, [.calendar, .reminders, .cpu])
        presets.select("laptop")
        XCTAssertEqual(presets.layout.modules, [.power, .network])
        presets.select(nil)
        XCTAssertEqual(presets.layout, legacy)
        presets.saveCurrent(named: "  Mix   Desk ")
        let saved = try XCTUnwrap(presets.selected)
        XCTAssertEqual(saved.name, "Mix Desk")
        let data = try JSONEncoder().encode(presets)
        let restored = try JSONDecoder().decode(NotchPresets.self, from: data)
        XCTAssertEqual(restored, presets)
        XCTAssertEqual(restored.layout, legacy)
    }

    func testCustomNotchPresetsCanBeRenamedUpdatedAndRemoved() throws {
        var presets = NotchPresets()
        presets.saveCurrent(named: "music")
        XCTAssertTrue(presets.custom.isEmpty)
        presets.saveCurrent(named: "Office")
        let id = try XCTUnwrap(presets.selectedID)
        presets.saveCurrent(named: " Office ")
        XCTAssertEqual(presets.custom.count, 1)
        presets.rename(id, to: "My Desk")
        let edited = PanelLayout([.gpu, .cpu])
        presets.edit(edited)
        XCTAssertNil(presets.selectedID)
        presets.replaceModules(in: id)
        XCTAssertEqual(presets.selected?.name, "My Desk")
        XCTAssertEqual(presets.layout, edited)
        presets.remove(id)
        XCTAssertNil(presets.selectedID)
        XCTAssertEqual(presets.layout, edited)
        XCTAssertTrue(presets.custom.isEmpty)
    }

    func testOverviewRestoresExactlyFourUniqueDialsFromSavedPreferences() {
        XCTAssertEqual(OverviewLayout().modules, Module.instruments)
        XCTAssertEqual(OverviewLayout([.gpu, .overview, .gpu, .music]).modules, [.gpu, .music, .audio, .power])
        let saved: [Module] = [.music, .cpu, .calendar, .cleanup, .gpu]
        XCTAssertEqual(OverviewLayout(saved).modules, Array(saved.prefix(4)))
    }

    func testOverviewReplacesOrSwapsDialsWithoutDuplicates() {
        var layout = OverviewLayout()
        layout.select(.music, at: 0)
        XCTAssertEqual(layout.modules, [.music, .power, .network, .storage])
        layout.select(.storage, at: 1)
        XCTAssertEqual(layout.modules, [.music, .storage, .network, .power])
        layout.select(.overview, at: 2)
        layout.select(.gpu, at: 4)
        XCTAssertEqual(layout.modules, [.music, .storage, .network, .power])
    }

    func testPanelStaysBelowMenuBarAndInsideExternalDisplay() {
        let display = CGRect(x: -1_920, y: -120, width: 1_920, height: 1_050)
        let size = CGSize(width: 478, height: 258)
        let centered = Measures.panelFrame(size: size, under: display.midX, inside: display)
        XCTAssertEqual(centered.midX, display.midX)
        XCTAssertEqual(centered.maxY, display.maxY - 5)
        XCTAssertTrue(display.contains(centered))
        let clamped = Measures.panelFrame(size: size, under: display.maxX + 10, inside: display)
        XCTAssertEqual(clamped.maxX, display.maxX - 6)
        XCTAssertTrue(display.contains(clamped))
    }

    func testNotchBridgeUsesCameraBandAndPanelMeetsItsLowerEdge() throws {
        let screen = CGRect(x: -1_512, y: -90, width: 1_512, height: 982)
        let left = CGRect(x: -1_512, y: 860, width: 663.5, height: 32)
        let right = CGRect(x: -663.5, y: 860, width: 663.5, height: 32)
        let notch = try XCTUnwrap(NotchGeometry(screen: screen, topInset: 32, left: left, right: right))
        XCTAssertEqual(notch.bridge, CGRect(x: -872.5, y: 860, width: 233, height: 32))
        XCTAssertEqual(notch.bridge.maxY, screen.maxY)
        XCTAssertEqual(notch.shoulderWidth, 24)
        let visible = CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: screen.height - 32)
        let panel = Measures.panelFrame(size: CGSize(width: 478, height: 258),
                                        under: notch.bridge.midX, inside: visible, topGap: 0)
        XCTAssertEqual(panel.maxY, notch.bridge.minY)
        XCTAssertEqual(panel.midX, notch.bridge.midX)
        XCTAssertNil(NotchGeometry(screen: screen, topInset: 0, left: nil, right: nil))
    }

    func testDeepLinksRoundTripAndRejectInvalidInput() {
        for module in Module.allCases { XCTAssertEqual(Module(link: module.link), module) }
        XCTAssertNil(Module(link: URL(string: "ckesid-core://open/unknown")!))
        XCTAssertNil(Module(link: URL(string: "ckesid-core://open/audio/extra")!))
        XCTAssertNil(Module(link: URL(string: "https://open/audio")!))
    }

    func testSnapshotWritesAtomicallyAndRejectsCorruption() throws {
        let directory = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "snapshot.json")
        let reading = InstrumentReading(value: "50%", detail: "Synthetic test", fraction: 0.5, notes: [])
        let sample = CoreSnapshot(time: .now, audio: reading, power: reading, network: reading, storage: reading)
        XCTAssertNil(CoreSnapshot.read(from: url))
        try sample.write(to: url)
        XCTAssertEqual(CoreSnapshot.read(from: url), sample)
        XCTAssertNil(CoreSnapshot.read(from: url)?.appearance)
        var themed = sample
        themed.appearance = .dark
        try themed.write(to: url)
        XCTAssertEqual(CoreSnapshot.read(from: url)?.appearance, .dark)
        try Data([0, 1, 2]).write(to: url)
        XCTAssertNil(CoreSnapshot.read(from: url))
    }

    func testFolderDoesNotFollowLinksOrCountHiddenFiles() throws {
        let directory = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = directory.appending(path: "an image.PNG")
        try Data(repeating: 5, count: 201).write(to: image)
        try Data(repeating: 1, count: 51).write(to: directory.appending(path: "notes.txt"))
        try Data(repeating: 9, count: 999).write(to: directory.appending(path: ".private.mp4"))
        try FileManager.default.createSymbolicLink(at: directory.appending(path: "alias"), withDestinationURL: image)
        let result = try FolderScanner.scan(directory)
        XCTAssertEqual(result.counts, ["Images & design": 201, "Documents": 51])
        XCTAssertEqual(result.files, 2)
        XCTAssertEqual(result.total, 252)
        XCTAssertTrue(try FolderScanner.scan(directory, limit: 1).reachedLimit)
    }

    func testMachineReportsLocalCapacity() throws {
        let root = try XCTUnwrap(Volume.list().first)
        XCTAssertEqual(root.url.path, "/")
        XCTAssertGreaterThan(root.capacity.total, 0)
    }

    private func fixtureDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
}

extension CoreTests {
    func testMusicPreferencesMigrateWithoutEnablingAudioCapture() throws {
        let old = Data(#"{"style":"vinyl","movesArtwork":true,"showsWaveform":true}"#.utf8)
        var settings = try JSONDecoder().decode(MusicAppearance.self, from: old)
        XCTAssertEqual(settings.style, .vinyl)
        XCTAssertTrue(settings.movesArtwork)
        XCTAssertEqual(settings.visualization, .motion)
        XCTAssertFalse(settings.showsExtraControls)
        settings.visualization = .off
        XCTAssertFalse(settings.showsWaveform)
        settings.visualization = .spectrum
        settings.showsExtraControls = true
        let restored = try JSONDecoder().decode(MusicAppearance.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(settings, restored)
        XCTAssertEqual(restored.visualization, .spectrum)
        XCTAssertEqual(try JSONDecoder().decode(MusicAppearance.self, from: Data("{}".utf8)).visualization, .motion)
        let hidden = try JSONDecoder().decode(MusicAppearance.self, from: Data(#"{"showsWaveform":false}"#.utf8))
        XCTAssertEqual(hidden.visualization, .off)
    }

    func testPlayerDictionaryExposesOnlyWritableInstalledCapabilities() throws {
        let xml = #"<dictionary><suite><class name="application"><property name="shuffling" code="pShu" type="boolean"/><property name="repeating" code="pRep" type="boolean"/></class><class name="track"><property name="id" code="ID  " type="text" access="r"/></class></suite></dictionary>"#
        let capabilities = PlayerDictionary(data: Data(xml.utf8))
        XCTAssertEqual(capabilities.shuffle, "pShu")
        XCTAssertEqual(capabilities.repeatProperty, "pRep")
        XCTAssertEqual(capabilities.trackURL, "ID  ")
        let readonly = PlayerDictionary(data: Data(xml.replacingOccurrences(of: "type=\"boolean\"", with: "type=\"boolean\" access=\"r\"").utf8))
        XCTAssertNil(readonly.shuffle)
        XCTAssertNil(readonly.repeatProperty)
        XCTAssertNil(PlayerDictionary(data: Data("invalid".utf8)).shuffle)
    }

    func testMusicShareLinksValidateSourceAndEncodeAlbumSearch() throws {
        XCTAssertEqual(MusicTrackLink.url("spotify:track:1234567890AbCdEfGhIjKl", source: .spotify)?.absoluteString,
                       "https://open.spotify.com/track/1234567890AbCdEfGhIjKl")
        for bad in ["file:///private/data", "https://evil.example/track/abc", "spotify:track:../../etc/passwd", "https://user:secret@open.spotify.com/track/abc", "http://music.apple.com/album/abc"] {
            XCTAssertNil(MusicTrackLink.url(bad, source: .spotify))
            XCTAssertNil(MusicTrackLink.url(bad, source: .appleMusic))
        }
        XCTAssertNotNil(MusicTrackLink.url("https://music.apple.com/us/album/test/123?i=456", source: .appleMusic))
        let search = try XCTUnwrap(MusicTrackLink.albumSearch(album: "A & B / C", artist: "Björk", source: .appleMusic))
        XCTAssertEqual(URLComponents(url: search, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "Björk A & B / C")
        XCTAssertNil(MusicTrackLink.albumSearch(album: nil, artist: nil, source: .spotify))
    }

    func testAppleMusicShuffleAndEveryRepeatModeUseVerifiedWritableProperties() async throws {
        @Sendable func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
        for mode in MusicRepeatMode.allCases {
            let player = MusicLink { event in
                XCTAssertEqual(event.eventClass, code("core")); XCTAssertEqual(event.eventID, code("setd"))
                let object = try XCTUnwrap(event.paramDescriptor(forKeyword: code("----"))?.coerce(toDescriptorType: code("reco")))
                XCTAssertEqual(object.forKeyword(code("seld"))?.typeCodeValue, code("pRpt"))
                XCTAssertEqual(event.paramDescriptor(forKeyword: code("data"))?.enumCodeValue,
                               code(try XCTUnwrap(PlayerDictionary.appleMusic.repeatValues[mode])))
                return .null()
            }
            try await player.perform(.repeatMode(mode), pid: 1, source: .appleMusic)
        }
        let shuffle = MusicLink { event in
            let object = try XCTUnwrap(event.paramDescriptor(forKeyword: code("----"))?.coerce(toDescriptorType: code("reco")))
            XCTAssertEqual(object.forKeyword(code("seld"))?.typeCodeValue, code("pShE"))
            XCTAssertEqual(event.paramDescriptor(forKeyword: code("data"))?.booleanValue, true)
            return .null()
        }
        try await shuffle.perform(.shuffle(true), pid: 1, source: .appleMusic)
        XCTAssertEqual(MusicRepeatMode.off.next.next.next, .off)
    }

    func testSpectrumDetectsToneAndSettlesToSilenceWithBoundedFiniteLevels() throws {
        let fft = try XCTUnwrap(SpectrumAnalysis())
        XCTAssertTrue(fft.levels(sampleRate: 48_000).allSatisfy { $0 == 0 })
        for i in 0..<SpectrumAnalysis.windowSize {
            fft.append(Float(0.5 * sin(2 * Double.pi * 1000 * Double(i) / 48_000)))
        }
        let bands = fft.levels(sampleRate: 48_000)
        XCTAssertEqual(bands.count, 17)
        XCTAssertTrue(bands.allSatisfy { $0.isFinite && (0...1).contains($0) })
        let peak = try XCTUnwrap(bands.indices.max(by: { bands[$0] < bands[$1] }))
        XCTAssertTrue((7...10).contains(peak), "1 kHz must peak in the midrange, got \(peak)")
        XCTAssertGreaterThan(bands[peak], 0.5)
        for _ in 0..<SpectrumAnalysis.windowSize { fft.append(0) }
        var quiet: [Float] = []
        for _ in 0..<40 { quiet = fft.levels(sampleRate: 48_000) }
        XCTAssertLessThan(quiet.max() ?? 1, 0.001)
        fft.append(.nan); fft.append(.infinity)
        XCTAssertTrue(fft.levels(sampleRate: 48_000).allSatisfy(\.isFinite))
        XCTAssertTrue(fft.levels(sampleRate: .nan).allSatisfy { $0 == 0 })
    }

    func testVinylMotionIsContinuousAtPauseAndCoastsToRest() {
        var rotor = MusicRotor()
        rotor.setPlaying(true, at: 100)
        let before = rotor.degrees(at: 102)
        rotor.setPlaying(false, at: 102)
        XCTAssertEqual(rotor.degrees(at: 102), before, accuracy: 0.0001)
        XCTAssertGreaterThan(rotor.degrees(at: 102.2), before)
        XCTAssertEqual(rotor.degrees(at: 106), rotor.degrees(at: 107), accuracy: 0.001)
        let resting = rotor.degrees(at: 107)
        rotor.setPlaying(true, at: 107)
        XCTAssertEqual(rotor.degrees(at: 107), resting, accuracy: 0.0001)
        XCTAssertGreaterThan(rotor.degrees(at: 108), resting)
    }

    func testSpotifyReadsDesktopTrackAndPositionUsingItsPublishedAppleEvents() async throws {
        @Sendable func code(_ key: String) -> UInt32 {
            key.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
        }
        let player = MusicLink(spotifyDictionary: PlayerDictionary()) { event in
            XCTAssertEqual(event.eventClass, code("core"))
            XCTAssertEqual(event.eventID, code("getd"))
            let object = try XCTUnwrap(event.paramDescriptor(forKeyword: code("----"))?.coerce(toDescriptorType: code("reco")))
            let property = try XCTUnwrap(object.forKeyword(code("seld"))?.typeCodeValue)
            let fourChars = String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: property >> $0) }, as: UTF8.self)
            let value: NSAppleEventDescriptor
            switch fourChars {
            case "pPlS": value = NSAppleEventDescriptor(enumCode: code("kPSP"))
            case "pnam": value = NSAppleEventDescriptor(string: "Silver Current")
            case "pArt": value = NSAppleEventDescriptor(string: "Demo Artist")
            case "pAlb": value = NSAppleEventDescriptor(string: "Sessions")
            case "pDur": value = NSAppleEventDescriptor(int32: 183_456)
            case "pPos": value = NSAppleEventDescriptor(double: 72.5)
            case "aUrl": value = NSAppleEventDescriptor(string: "https://i.scdn.co/image/example")
            default: XCTFail("Unexpected Spotify property " + fourChars); throw CocoaError(.featureUnsupported)
            }
            let reply = NSAppleEventDescriptor(eventClass: code("aevt"), eventID: code("ansr"),
                                              targetDescriptor: .null(), returnID: -1, transactionID: 0)
            reply.setParam(value, forKeyword: code("----"))
            return reply
        }
        let sample = try await player.read(1, source: .spotify)
        XCTAssertTrue(sample.isPlaying)
        XCTAssertEqual(sample.title, "Silver Current")
        XCTAssertEqual(sample.artist, "Demo Artist")
        XCTAssertEqual(sample.album, "Sessions")
        XCTAssertEqual(sample.duration ?? .nan, 183.456, accuracy: 0.001)
        XCTAssertEqual(sample.elapsed, 72.5)
        XCTAssertEqual(sample.coverURL?.host, "i.scdn.co")
        XCTAssertEqual(MusicSource.appleMusic.durationInSeconds(185), 185)
        XCTAssertNil(MusicSource.spotify.durationInSeconds(-1))
        XCTAssertNil(MusicSource.spotify.durationInSeconds(.infinity))
        XCTAssertNil(MusicSource.spotify.durationInSeconds(nil))
    }

    func testSpotifyOptionalMetadataUsesTheInstalledDictionaryWithoutInventingCapabilities() async throws {
        @Sendable func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
        let dictionary = PlayerDictionary(shuffle: "pShu", repeatProperty: "pRpt", trackURL: "ID  ")
        let player = MusicLink(spotifyDictionary: dictionary) { event in
            let object = try XCTUnwrap(event.paramDescriptor(forKeyword: code("----"))?.coerce(toDescriptorType: code("reco")))
            let property = try XCTUnwrap(object.forKeyword(code("seld"))?.typeCodeValue)
            let key = String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: property >> $0) }, as: UTF8.self)
            let value: NSAppleEventDescriptor
            switch key {
            case "pPlS": value = .init(enumCode: code("kPSp"))
            case "pnam": value = .init(string: "Current track")
            case "pArt": value = .init(string: "Artist")
            case "pAlb": value = .init(string: "Album")
            case "pDur": value = .init(int32: 180_000)
            case "pPos": value = .init(double: 23)
            case "pShu", "pRpt": value = .init(boolean: true)
            case "ID  ": value = .init(string: "spotify:track:1234567890AbCdEfGhIjKl")
            case "aUrl": value = .init(string: "https://i.scdn.co/image/art")
            default: XCTFail("Unexpected property " + key); throw CocoaError(.featureUnsupported)
            }
            let reply = NSAppleEventDescriptor(eventClass: code("aevt"), eventID: code("ansr"),
                                              targetDescriptor: .null(), returnID: -1, transactionID: 0)
            reply.setParam(value, forKeyword: code("----"))
            return reply
        }
        let sample = try await player.read(1, source: .spotify)
        XCTAssertFalse(sample.isPlaying)
        XCTAssertEqual(sample.shuffle, true)
        XCTAssertEqual(sample.repeatMode, .all)
        XCTAssertEqual(sample.trackURL?.path, "/track/1234567890AbCdEfGhIjKl")
    }

    func testSpotifyOptionalCommandsRoundTripBooleansAndRejectRepeatOne() async throws {
        @Sendable func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
        let dictionary = PlayerDictionary(shuffle: "pShu", repeatProperty: "pRpt")
        for enabled in [true, false] {
            for repeatCommand in [false, true] {
                let player = MusicLink(spotifyDictionary: dictionary) { event in
                    XCTAssertEqual(event.eventClass, code("core")); XCTAssertEqual(event.eventID, code("setd"))
                    let object = try XCTUnwrap(event.paramDescriptor(forKeyword: code("----"))?.coerce(toDescriptorType: code("reco")))
                    XCTAssertEqual(object.forKeyword(code("seld"))?.typeCodeValue, code(repeatCommand ? "pRpt" : "pShu"))
                    XCTAssertEqual(event.paramDescriptor(forKeyword: code("data"))?.booleanValue, enabled)
                    return .null()
                }
                try await player.perform(repeatCommand ? .repeatMode(enabled ? .all : .off) : .shuffle(enabled), pid: 1, source: .spotify)
            }
        }
        let unsupported = MusicLink(spotifyDictionary: dictionary) { _ in
            XCTFail("Spotify repeat-one must never send an unsupported event")
            return .null()
        }
        do { try await unsupported.perform(.repeatMode(.one), pid: 1, source: .spotify); XCTFail("Repeat one is unsupported") }
        catch { }
    }

    func testSpotifyTransportsAndSeekUseItsOwnPlayer() async throws {
        @Sendable func code(_ key: String) -> UInt32 {
            key.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
        }
        let actions: [(PlaybackAction, String, String)] = [(.toggle, "spfy", "PlPs"), (.next, "spfy", "Next"),
                                                            (.previous, "spfy", "Prev"), (.seek(42.5), "core", "setd")]
        for (action, suite, name) in actions {
            let player = MusicLink { event in
                XCTAssertEqual(event.eventClass, code(suite))
                XCTAssertEqual(event.eventID, code(name))
                if name == "setd" {
                    let object = try XCTUnwrap(event.paramDescriptor(forKeyword: code("----"))?.coerce(toDescriptorType: code("reco")))
                    XCTAssertEqual(object.forKeyword(code("seld"))?.typeCodeValue, code("pPos"))
                    XCTAssertEqual(event.paramDescriptor(forKeyword: code("data"))?.doubleValue, 42.5)
                }
                return .null()
            }
            try await player.perform(action, pid: 1, source: .spotify)
        }
        XCTAssertEqual(MusicSource.appleMusic.transportSuite, "hook")
    }

    func testMusicAuthorizationDistinguishesUnaskedDeniedAndQuit() {
        XCTAssertEqual(MusicAccess(authorizationStatus: 0), .connected)
        XCTAssertEqual(MusicAccess(authorizationStatus: -1744), .needsConsent)
        XCTAssertEqual(MusicAccess(authorizationStatus: -1743), .denied)
        XCTAssertEqual(MusicAccess(authorizationStatus: -600), .notRunning)
        XCTAssertEqual(MusicAccess(authorizationStatus: -1712), .unavailable)
    }

    func testMusicWidgetsInvalidatePreviousSourcesAndDecodeOldSnapshots() throws {
        let old = try JSONDecoder().decode(WidgetMusicSnapshot.self, from: Data("{}".utf8))
        XCTAssertNil(old.sourceIdentifier)
        var spotify = old
        spotify.sourceIdentifier = MusicSource.spotify.rawValue
        var apple = old
        apple.sourceIdentifier = MusicSource.appleMusic.rawValue
        XCTAssertTrue(spotify.differsFrom(old, at: .now))
        XCTAssertTrue(spotify.differsFrom(apple, at: .now))
        XCTAssertFalse(spotify.differsFrom(spotify, at: .now))
    }

    func testSleeveArtKeepsRetinaDetailWithinTheWidgetBudget() throws {
        let cover = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 768,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let data = try XCTUnwrap(cover.representation(using: .png, properties: [:]))
        let thumbnail = try XCTUnwrap(MusicLink.thumbnail(of: data))
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: thumbnail))
        XCTAssertEqual(decoded.pixelsWide, 768)
        XCTAssertEqual(decoded.pixelsHigh, 576)
        XCTAssertLessThanOrEqual(thumbnail.count, 128 * 1024)
        XCTAssertNil(MusicLink.thumbnail(of: Data("no cover".utf8)))
    }

    func testSpotifyArtworkOnlyRequestsSecureProviderImages() throws {
        for address in ["https://i.scdn.co/image/example", "https://image-cdn-ak.spotifycdn.com/image/example"] {
            XCTAssertTrue(SpotifyArtwork.accepts(try XCTUnwrap(URL(string: address))))
        }
        for address in ["http://i.scdn.co/image/a", "https://example.com/image/a", "https://not-scdn.co/x",
                        "https://i.scdn.co.example.org/x", "https://user@i.scdn.co/image/x",
                        "https://i.scdn.co:8080/image/a", "file:///tmp/cover.png"] {
            XCTAssertFalse(SpotifyArtwork.accepts(try XCTUnwrap(URL(string: address))))
        }
    }
}
