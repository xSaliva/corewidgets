import AppKit
import CryptoKit
import IOKit
import SwiftUI
import WidgetKit

/// The features that need CoreWidgets Pro. Everything else is free.
enum ProFeature: String, CaseIterable, Identifiable {
    case livePlayerStyles, spectrum, desktopBar, layouts, focusCycles, pocket, pets, instruments, cleanup, launcher, notchControls

    var id: Self { self }
    var title: String {
        switch self {
        case .livePlayerStyles: "Studio and Sleeve players"
        case .spectrum: "Live audio spectrum"
        case .desktopBar: "Desktop Bar"
        case .layouts: "Personal and automatic layouts"
        case .focusCycles: "Focus cycles and daily summary"
        case .pocket: "Pocket"
        case .pets: "All six pets and accessories"
        case .instruments: "CPU, GPU and Calendar"
        case .cleanup: "Cache cleanup"
        case .launcher: "Launcher, clipboard history and busy apps"
        case .notchControls: "Volume and brightness in the notch"
        }
    }
    var icon: String {
        switch self {
        case .livePlayerStyles: "opticaldisc"
        case .spectrum: "waveform"
        case .desktopBar: "dock.rectangle"
        case .layouts: "rectangle.3.group"
        case .focusCycles: "timer"
        case .pocket: "tray"
        case .pets: "pawprint"
        case .instruments: "cpu"
        case .cleanup: "trash"
        case .launcher: "magnifyingglass"
        case .notchControls: "sun.max"
        }
    }
}

/// What the license service answers: a small signed statement the app checks offline.
/// `payload.signature`, both base64url; the signature covers the payload text (Ed25519).
struct LicenseToken: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case trial, pro }
    let v: Int
    let kind: Kind
    let mac: String
    /// Trial only: when it ends, in seconds since 1970.
    var end: Double?
    /// Pro only: the last characters of the activation code, to tell codes apart in Settings.
    var hint: String?

    var endDate: Date? { end.map(Date.init(timeIntervalSince1970:)) }

    static let publicKey = "155ldxeWxOswXTK/aRNolWKZxL5Q1Ys8hdyNQ/U+9T4="

    /// Nil unless the signature is ours and the statement is about this Mac.
    static func verified(_ text: String, mac: String, publicKey: String = publicKey) -> LicenseToken? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let payload = data(base64URL: parts[0]), let signature = data(base64URL: parts[1]),
              let raw = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              key.isValidSignature(signature, for: Data(parts[0].utf8)),
              let token = try? JSONDecoder().decode(LicenseToken.self, from: payload),
              token.v == 1, token.mac == mac else { return nil }
        return token
    }

    private static func data(base64URL text: Substring) -> Data? {
        var value = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while value.count % 4 != 0 { value += "=" }
        return Data(base64Encoded: value)
    }
}

/// Identifies this Mac to the license service by a one-way hash, never by its serial number or hardware UUID.
enum LicenseMac {
    static let id: String = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        let uuid = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String ?? ""
        return SHA256.hash(data: Data(("corewidgets:" + uuid).utf8)).map { String(format: "%02x", $0) }.joined()
    }()
}

/// CoreWidgets Pro for the edition sold on ckesid.gr: an activation code, or a free 7-day trial.
///
/// Both are signed tokens from the license service. They are verified on this Mac, so after the first activation
/// Pro works offline. When a trial ends, Pro features switch off but every setting is kept.
@MainActor @Observable
final class ProStore {
    static let shared = ProStore()
    /// Since 3.0.2 the ckesid.gr edition is free: every feature is unlocked on every Mac, with no code or trial.
    /// Set to false to sell Pro again; the code and trial paths below are kept for that.
    nonisolated static let free = true
    nonisolated static let trialLength: TimeInterval = 7 * 24 * 60 * 60
    nonisolated static let storePage = URL(string: "https://ckesid.gr/corewidgets/#pricing")!
    nonisolated static let service = URL(string: "https://ckesid.gr/api/corewidgets/license")!
    /// Posted on the main actor whenever `isPro` changes, for AppKit windows that do not observe SwiftUI state.
    nonisolated static let didChange = Notification.Name("gr.ckesidis.core.pro-changed")
    private static let licenseKey = "core-license-token"
    private static let codeKey = "core-license-code"
    private static let trialKey = "core-trial-token"
    private static let endedKey = "core-pro-trial-ended-shown"

    private(set) var license: LicenseToken?
    private(set) var busy = false
    /// When the trial ends or ended. Nil while this Mac has never started it.
    private(set) var trialEnd: Date?
    private(set) var trialActive = false
    var message: String?

    /// The Live Music helper does not read licenses; it adopts the status the app shares with it.
    private(set) var sharedStatus: Bool?

    var ownsPro: Bool { Self.forced ?? (Self.free || license != nil) }
    var isPro: Bool { Self.forced ?? sharedStatus ?? (ownsPro || trialActive) }
    var canStartTrial: Bool { !ownsPro && trialEnd == nil }
    var trialDaysLeft: Int? {
        guard trialActive, let trialEnd else { return nil }
        return Self.daysLeft(until: trialEnd, now: .now)
    }

    @ObservationIgnored private var started = false
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var published: Bool?
    /// Set by the app to show a one-time note when the trial has ended without a purchase.
    @ObservationIgnored var presentTrialEnded: () -> Void = {}

    init() {
        guard Self.forced == nil else { return }
        let defaults = UserDefaults.standard
        if let text = defaults.string(forKey: Self.licenseKey), let token = LicenseToken.verified(text, mac: LicenseMac.id),
           token.kind == .pro { license = token }
        if let text = defaults.string(forKey: Self.trialKey), let token = LicenseToken.verified(text, mac: LicenseMac.id),
           token.kind == .trial, let end = token.endDate {
            trialEnd = end
            trialActive = Self.trialIsActive(end: end, now: .now)
        }
    }

    nonisolated static func trialIsActive(end: Date, now: Date) -> Bool { now < end }

    /// Whole days left, rounded up, so the last day reads "1 day left" rather than 0.
    nonisolated static func daysLeft(until end: Date, now: Date) -> Int {
        max(1, Int((end.timeIntervalSince(now) / 86_400).rounded(.up)))
    }

    /// The Live Music helper calls this with the value the app wrote to the shared folder.
    func adoptShared(_ value: Bool) {
        guard sharedStatus != value else { return }
        sharedStatus = value
        publish()
    }

    /// Tests and UI tests set CORE_PRO=0 or 1 to fix the answer. Debug builds only, so it cannot unlock the released app.
    nonisolated static let forced: Bool? = {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["CORE_PRO"] {
        case "1": return true
        case "0": return false
        default: return nil
        }
        #else
        return nil
        #endif
    }()

    func start() {
        guard !started, Self.forced == nil else { return }
        started = true
        // Sleep can outlast the expiry timer; check again on wake.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ProStore.shared.updateTrial() }
        }
        updateTrial()
    }

    /// Re-evaluates the trial against the clock, schedules the moment it ends, and publishes any change.
    func updateTrial() {
        let active = trialEnd.map { Self.trialIsActive(end: $0, now: .now) } ?? false
        if trialActive != active { trialActive = active }
        expiry?.cancel()
        expiry = nil
        if active, let trialEnd {
            let wait = max(1, trialEnd.timeIntervalSinceNow)
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait), clock: .continuous)
                guard !Task.isCancelled else { return }
                self?.updateTrial()
            }
        }
        publish()
        if started, !ownsPro, !active, trialEnd != nil, !UserDefaults.standard.bool(forKey: Self.endedKey) {
            UserDefaults.standard.set(true, forKey: Self.endedKey)
            presentTrialEnded()
        }
    }

    private func publish() {
        let value = isPro
        guard published != value else { return }
        published = value
        if sharedStatus == nil, Self.forced == nil {
            ProShare.write(value)
            WidgetCenter.shared.reloadAllTimelines()
        }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func openStore() { NSWorkspace.shared.open(Self.storePage) }

    func startTrial() async {
        guard let text = await ask(["action": "trial"]) else { return }
        guard let token = LicenseToken.verified(text, mac: LicenseMac.id), token.kind == .trial, let end = token.endDate else {
            message = "The trial could not be verified. Try again later."
            return
        }
        UserDefaults.standard.set(text, forKey: Self.trialKey)
        trialEnd = end
        updateTrial()
        if !trialActive, !ownsPro { message = "The free trial has already been used on this Mac." }
    }

    func activate(_ code: String) async {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, let text = await ask(["action": "activate", "key": code]) else { return }
        guard let token = LicenseToken.verified(text, mac: LicenseMac.id), token.kind == .pro else {
            message = "The activation could not be verified. Try again later."
            return
        }
        UserDefaults.standard.set(text, forKey: Self.licenseKey)
        UserDefaults.standard.set(code, forKey: Self.codeKey)
        license = token
        publish()
    }

    /// Frees this Mac's place, so the same code can be used on another one.
    func deactivate() async {
        guard let code = UserDefaults.standard.string(forKey: Self.codeKey),
              await ask(["action": "deactivate", "key": code], expectsToken: false) != nil else { return }
        UserDefaults.standard.removeObject(forKey: Self.licenseKey)
        UserDefaults.standard.removeObject(forKey: Self.codeKey)
        license = nil
        publish()
    }

    /// Returns the token, an empty string when none is expected, or nil after setting `message`.
    private func ask(_ fields: [String: String], expectsToken: Bool = true) async -> String? {
        guard !busy, Self.forced == nil else { return nil }
        busy = true
        message = nil
        defer { busy = false }
        struct Reply: Decodable { var token: String?; var seats: Int? }
        var request = URLRequest(url: Self.service, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(fields.merging(["mac": LicenseMac.id]) { own, _ in own })
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let reply = try? JSONDecoder().decode(Reply.self, from: data)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200 where !expectsToken: return ""
            case 200:
                if let token = reply?.token { return token }
                message = "The license service gave an unexpected answer. Try again later."
            case 404: message = "This activation code was not found. Check it and try again."
            case 409: message = "This code is already active on \(reply?.seats ?? 3) Macs. Deactivate one of them first."
            case 410: message = "This activation code is no longer valid."
            case 429: message = "Too many attempts. Wait a minute and try again."
            default: message = "The license service is not available right now. Try again later."
            }
        } catch {
            message = "Connect to the internet and try again."
        }
        return nil
    }
}

/// Shared wording for the trial, used by the Pro window and Settings.
enum ProCopy {
    static let price = "€9.99"
    static func daysLeft(_ days: Int) -> String { days == 1 ? "Free trial · 1 day left" : "Free trial · \(days) days left" }
    static let free = "Music in the notch, the basic widgets, Pip and Relay stay free."
}

/// Call at the moment a person turns on a Pro feature. Returns true when allowed; otherwise shows the unlock window.
@MainActor
enum ProGate {
    /// Set by the app at launch to show the unlock window (ProWindow). Tests leave it empty.
    static var present: (ProFeature?) -> Void = { _ in }

    static func allows(_ feature: ProFeature) -> Bool {
        if ProStore.shared.isPro { return true }
        present(feature)
        return false
    }
}

/// A small "PRO" tag beside a choice that needs CoreWidgets Pro. Shows nothing once Pro is unlocked.
struct ProBadge: View {
    @State private var store = ProStore.shared
    var body: some View {
        if !store.isPro {
            Text("PRO")
                .font(.system(size: 9, weight: .bold))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(Color(red: 1, green: 0.788, blue: 0.235), in: Capsule())
                .foregroundStyle(.black)
                .accessibilityLabel("Requires CoreWidgets Pro")
        }
    }
}

extension String {
    /// Appends " · Pro" for menu and picker rows, where a badge view cannot be shown.
    @MainActor func proSuffix(_ needsPro: Bool) -> String { needsPro && !ProStore.shared.isPro ? self + " · Pro" : self }
}
