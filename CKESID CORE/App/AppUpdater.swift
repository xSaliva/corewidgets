import Foundation
import Observation
import Sparkle

/// Updates for the edition sold on ckesid.gr. Sparkle checks the feed once a day, and accepts only updates signed with our key.
@MainActor
@Observable
final class AppUpdater: NSObject, @preconcurrency SPUStandardUserDriverDelegate {
    static let shared = AppUpdater()
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    /// The version of an update that was found while the user was doing something else.
    private(set) var available: String?
    private(set) var checksDaily = false
    private(set) var installsAutomatically = false
    @ObservationIgnored var onFound: (String) -> Void = { _ in }
    @ObservationIgnored private var started = false
    @ObservationIgnored private var offered: String?
    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)

    var menuTitle: String { available.map { "Update to \($0)…" } ?? "Check for Updates…" }

    func start() {
        guard !started else { return }
        #if DEBUG
        // A development build must not replace itself with the published one.
        #else
        started = true
        controller.startUpdater()
        refresh()
        #endif
    }

    func check() {
        guard started else { return }
        controller.checkForUpdates(nil)
    }

    /// Shows a waiting update when the user opens CoreWidgets, once for each version.
    func offerPending() {
        guard let available, offered != available else { return }
        offered = available
        check()
    }

    func setChecksDaily(_ value: Bool) {
        guard started else { return }
        controller.updater.automaticallyChecksForUpdates = value
        refresh()
    }

    func setInstallsAutomatically(_ value: Bool) {
        guard started else { return }
        controller.updater.automaticallyDownloadsUpdates = value
        refresh()
    }

    private func refresh() {
        checksDaily = controller.updater.automaticallyChecksForUpdates
        installsAutomatically = controller.updater.automaticallyDownloadsUpdates
    }

    // CoreWidgets usually runs in the background, so a scheduled update waits instead of putting a window over other work.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool { immediateFocus }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        available = update.displayVersionString
        onFound(update.displayVersionString)
    }

    func standardUserDriverWillFinishUpdateSession() {
        available = nil
        if started { refresh() }
    }
}
