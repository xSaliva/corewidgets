import AppKit
import EventKit
import SwiftUI

/// Puts the next online meeting on the closed notch. It reads the calendar only after the user has connected it.
@MainActor @Observable
final class MeetingWatch {
    static let shared = MeetingWatch()
    private static let key = DeskPreferenceKey.make("core-meeting-countdown")

    private(set) var enabled = UserDefaults.standard.object(forKey: key) as? Bool ?? true
    private(set) var current: AgendaEvent?
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored var onNotice: (NotchActivity) -> Void = { _ in }
    @ObservationIgnored private weak var services: PanelServices?
    @ObservationIgnored private var joined = Set<String>()
    @ObservationIgnored private var lastLook = Date.now
    @ObservationIgnored private var timer: Task<Void, Never>?

    func install(services: PanelServices) {
        guard self.services == nil else { return }
        self.services = services
        services.onAgendaChange = { [weak self] in self?.review() }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.readAgenda() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.readAgenda() }
        }
        readAgenda()
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        UserDefaults.standard.set(value, forKey: Self.key)
        readAgenda()
    }

    func join() {
        guard let event = current, let url = event.meetingURL else { return }
        joined.insert(MeetingSchedule.key(event))
        NSWorkspace.shared.open(url)
        review()
    }

    private func readAgenda() {
        if enabled { services?.refreshAgenda(force: true) }
        review()
    }

    private func review() {
        timer?.cancel()
        timer = nil
        let now = Date.now
        let events = enabled ? services?.workAgenda ?? [] : []
        let next = MeetingSchedule.live(events, at: now, joined: joined)
        if next != current { current = next; onChange() }
        if let notice = MeetingSchedule.announcement(events, from: lastLook, to: now, joined: joined) {
            onNotice(NotchActivity(symbol: "video.fill", title: notice.title, detail: notice.detail, tone: .signal))
        }
        lastLook = now
        guard enabled else { return }
        // One sleep to the next moment that matters. The calendar is read again at least every 15 minutes, which also covers midnight.
        let change = MeetingSchedule.nextChange(events, after: now)
        let wait = min(change?.timeIntervalSince(now) ?? .infinity, 15 * 60)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0.05, wait))) } catch { return }
            guard let self else { return }
            if wait >= 15 * 60 { readAgenda() } else { review() }
        }
    }
}
