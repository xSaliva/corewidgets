import AppKit
import CryptoKit
import XCTest

final class DirectEditionTests: XCTestCase {
    private func token(_ json: String, key: Curve25519.Signing.PrivateKey) throws -> String {
        func url(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let payload = url(Data(json.utf8))
        return payload + "." + url(try key.signature(for: Data(payload.utf8)))
    }

    func testLicenseTokenNeedsOurSignatureAndThisMac() throws {
        let key = Curve25519.Signing.PrivateKey()
        let pub = key.publicKey.rawRepresentation.base64EncodedString()
        let pro = try token(#"{"v":1,"kind":"pro","mac":"abc","hint":"9XK2P"}"#, key: key)
        XCTAssertEqual(LicenseToken.verified(pro, mac: "abc", publicKey: pub)?.kind, .pro)
        XCTAssertNil(LicenseToken.verified(pro, mac: "other", publicKey: pub), "A code copied from another Mac")
        XCTAssertNil(LicenseToken.verified(pro, mac: "abc"), "Signed by someone else")
        let trial = try token(#"{"v":1,"kind":"trial","mac":"abc","end":1800000000}"#, key: key)
        XCTAssertEqual(LicenseToken.verified(trial, mac: "abc", publicKey: pub)?.endDate, Date(timeIntervalSince1970: 1_800_000_000))
        let forged = try token(#"{"v":1,"kind":"trial","mac":"abc","end":9900000000}"#, key: Curve25519.Signing.PrivateKey())
        XCTAssertNil(LicenseToken.verified(String(forged.split(separator: ".")[0]) + "." + String(trial.split(separator: ".")[1]), mac: "abc", publicKey: pub))
        for junk in ["", ".", "a.b", "a.b.c", "💥.💥"] { XCTAssertNil(LicenseToken.verified(junk, mac: "abc", publicKey: pub)) }
        XCTAssertEqual(LicenseMac.id.count, 64)
    }

    func testLauncherSums() {
        XCTAssertEqual(LauncherMath.answer("2+3*4"), 14)
        XCTAssertEqual(LauncherMath.answer("(2 + 3) × 4"), 20)
        XCTAssertEqual(LauncherMath.answer("-3^2"), -9)
        XCTAssertEqual(LauncherMath.answer("200*15%"), 30)
        XCTAssertEqual(try XCTUnwrap(LauncherMath.answer("18*1,24")), 22.32, accuracy: 0.0001)
        XCTAssertEqual(LauncherMath.format(0.1 + 0.2), "0.3")
        for text in ["", "42", "safari", "1/0", "2+", "(2+3", "1.2.3+1", "-5", String(repeating: "(", count: 190) + "1+1"] {
            XCTAssertNil(LauncherMath.answer(text), text)
        }
    }

    func testMediaKeysAndSteps() {
        XCTAssertEqual(MediaKey.decode(data1: 0x0000_0A00)?.key, .volumeUp)
        XCTAssertEqual(MediaKey.decode(data1: 0x0003_0B00)?.key, .brightnessDown)
        XCTAssertEqual(MediaKey.decode(data1: 0x0003_0B00)?.down, false)
        XCTAssertNil(MediaKey.decode(data1: 0x0010_0A00), "Play is left to macOS")
        XCTAssertEqual(MediaKey.step(0.5, up: true, fine: false), 9.0 / 16)
        XCTAssertEqual(MediaKey.step(0.53, up: false, fine: false), 0.5)
        XCTAssertEqual(MediaKey.step(0.5, up: true, fine: true), 33.0 / 64)
        XCTAssertEqual(MediaKey.step(1, up: true, fine: false), 1)
        XCTAssertEqual(MediaKey.step(0.01, up: false, fine: false), 0)
    }

    func testFinishedDownloadsIgnorePartialFiles() {
        let files = ["film.mp4": 10, "app.dmg": 0, "app.dmg.part": 5, "zip.zip": 7, "zip.zip.crdownload": 3,
                     "Unconfirmed 1.crdownload": 4, ".DS_Store": 6, "Safari.pdf.download": 1, "notes": 2]
        XCTAssertEqual(DownloadListing.finished(files), ["film.mp4", "notes"])
    }

    func testBatteryNotices() {
        XCTAssertEqual(BatteryNotice.notice(from: ("On battery", 50), to: ("Charging", 50))?.1, "Charging 50%")
        XCTAssertEqual(BatteryNotice.notice(from: ("On adapter", 80), to: ("On battery", 80))?.1, "Battery 80%")
        XCTAssertEqual(BatteryNotice.notice(from: ("On battery", 21), to: ("On battery", 20))?.1, "Low battery 20%")
        XCTAssertNil(BatteryNotice.notice(from: ("On battery", 20), to: ("On battery", 19)))
        XCTAssertNil(BatteryNotice.notice(from: ("On battery", 60), to: ("On battery", 59)))
    }

    func testLauncherMatching() throws {
        XCTAssertEqual(LauncherMatch.score("safari", in: "Safari"), 100)
        XCTAssertNotNil(LauncherMatch.score("gc", in: "Google Chrome"))
        XCTAssertNotNil(LauncherMatch.score("ημερ", in: "Ημερολόγιο"))
        XCTAssertEqual(LauncherMatch.latinKeys("Σαφαρι"), "safari")
        XCTAssertNil(LauncherMatch.latinKeys("safari"))
        XCTAssertNil(LauncherMatch.score("zzz", in: "Safari"))
        XCTAssertGreaterThan(try XCTUnwrap(LauncherMatch.score("no", in: "Notes")), try XCTUnwrap(LauncherMatch.score("no", in: "Keynote")))
    }

    @MainActor func testClipboardHistorySkipsPasswordsAndKeepsNewestFirst() {
        let board = NSPasteboard(name: .init("core-test-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: board)
        func copy(_ text: String, secret: Bool = false) {
            board.clearContents()
            board.setString(text, forType: .string)
            if secret { board.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
            history.check()
        }
        copy("one"); copy("two"); copy("hunter2", secret: true); copy("one")
        XCTAssertEqual(history.entries.map(\.title), ["one", "two"])
        history.copy(history.entries[1])
        XCTAssertEqual(board.string(forType: .string), "two")
        history.check()
        XCTAssertEqual(history.entries.count, 2)
        for index in 0..<60 { copy("item \(index)") }
        XCTAssertEqual(history.entries.count, ClipboardHistory.limit)
    }

    func testAppLoadAddsHelpersToTheirApp() {
        typealias Sample = AppLoadReader.Sample
        let main = "/Applications/Web.app/Contents/MacOS/Web", helper = "/Applications/Web.app/Contents/Helpers/Tab.app/Contents/MacOS/Tab"
        XCTAssertEqual(AppLoadReader.bundle(of: helper), "/Applications/Web.app")
        XCTAssertNil(AppLoadReader.bundle(of: "/usr/sbin/cfprefsd"))
        let old: [Int32: Sample] = [1: .init(time: 0, memory: 5, path: main), 2: .init(time: 0, memory: 5, path: helper)]
        let new: [Int32: Sample] = [1: .init(time: 1_000_000_000, memory: 10, path: main), 2: .init(time: 500_000_000, memory: 20, path: helper)]
        let loads = AppLoadReader.loads(from: old, to: new, seconds: 2)
        XCTAssertEqual(loads.count, 1)
        XCTAssertEqual(loads[0].cpu, 75, accuracy: 0.001)
        XCTAssertEqual(loads[0].memory, 30)
        XCTAssertFalse(AppLoadReader.sample().isEmpty)
    }
}
