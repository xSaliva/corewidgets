import AppKit
import EventKit
import SwiftUI

struct ReminderItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let due: Date?
    let overdue: Bool
    let list: String
}

/// Reads open reminders that are due today or overdue. The only change it ever makes is marking one done, when asked.
private actor RemindersLink {
    private lazy var store = EKEventStore()

    func request() async throws -> Bool {
        try await store.requestFullAccessToReminders()
    }

    func read(now: Date) async -> (AgendaAccess, [ReminderItem]) {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .notDetermined: return (.needsConsent, [])
        case .denied, .restricted, .writeOnly: return (.denied, [])
        case .fullAccess: break
        @unknown default: return (.unavailable, [])
        }
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        let start = calendar.startOfDay(for: now)
        let items: [ReminderItem] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { found in
                let items = (found ?? []).compactMap { reminder -> ReminderItem? in
                    let id = reminder.calendarItemIdentifier
                    guard !id.isEmpty else { return nil }
                    let due = reminder.dueDateComponents.flatMap { calendar.date(from: $0) }
                    let title = reminder.title ?? ""
                    return ReminderItem(id: id, title: title.isEmpty ? "Untitled" : title,
                                        due: due, overdue: (due ?? now) < start, list: reminder.calendar?.title ?? "")
                }.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
                continuation.resume(returning: items)
            }
        }
        return (.ready, Array(items.prefix(40)))
    }

    func complete(_ id: String) throws {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        reminder.isCompleted = true
        try store.save(reminder, commit: true)
    }
}

@MainActor @Observable
final class RemindersService {
    private(set) var access: AgendaAccess = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess ? .ready : .needsConsent
    private(set) var items: [ReminderItem] = []
    private(set) var busy = false
    private(set) var message: String?
    @ObservationIgnored private let link = RemindersLink()
    @ObservationIgnored private var lastRefresh = Date.distantPast
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(force: true) }
        }
    }

    var reading: InstrumentReading {
        switch access {
        case .ready:
            let late = items.filter(\.overdue).count
            return .init(value: "\(items.count)", detail: late > 0 ? "\(late) overdue" : items.isEmpty ? "All done today" : "Due today",
                         fraction: nil, notes: [])
        case .denied: return .init(value: "—", detail: "Reminders access is off", fraction: nil, notes: [])
        default: return .init(value: "—", detail: "Connect Reminders", fraction: nil, notes: [])
        }
    }

    func requestAccess() {
        guard !busy else { return }
        busy = true
        NSApp.activate()
        Task { [weak self] in
            guard let self else { return }
            do { _ = try await link.request() } catch { access = .unavailable }
            busy = false
            refresh(force: true)
        }
    }

    func refreshIfNeeded() {
        guard access != .needsConsent || EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return }
        refresh()
    }

    func refresh(force: Bool = false) {
        guard force || (task == nil && Date().timeIntervalSince(lastRefresh) >= 30) else { return }
        task?.cancel()
        lastRefresh = .now
        task = Task { [weak self] in
            guard let self else { return }
            let (access, items) = await link.read(now: .now)
            guard !Task.isCancelled else { return }
            self.access = access
            self.items = items
            task = nil
        }
    }

    func complete(_ item: ReminderItem) {
        items.removeAll { $0.id == item.id }
        Task { [weak self] in
            guard let self else { return }
            do { try await link.complete(item.id); message = nil }
            catch { message = "Couldn’t mark “\(item.title)” done."; refresh(force: true) }
        }
    }

    func openApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.reminders") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    func openPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") { NSWorkspace.shared.open(url) }
    }
}

struct RemindersTile: View {
    let reminders: RemindersService
    var compact = true
    var dense = false
    @Environment(\.coreFinish) private var finish

    var body: some View {
        Group {
            switch reminders.access {
            case .ready: list
            case .denied:
                prompt("Reminders access is off.", button: "Open Settings", action: reminders.openPrivacy)
            case .needsConsent, .unavailable:
                prompt("See what’s due today and tick it off from here.", button: "Connect Reminders", action: reminders.requestAccess)
            }
        }
        .onAppear { reminders.refreshIfNeeded() }
    }

    private func prompt(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "checklist").font(.system(size: compact ? 20 : 30, weight: .light)).foregroundStyle(finish.accent)
            Text(text).font(.system(size: compact ? 10 : 13)).foregroundStyle(Finish.secondary).multilineTextAlignment(.center)
            Button(button, action: action).buttonStyle(ControlButton(small: true)).disabled(reminders.busy)
                .accessibilityIdentifier("reminders-connect")
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 4) {
            if reminders.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.circle").font(.system(size: compact ? 22 : 32, weight: .light)).foregroundStyle(finish.accent)
                    Text("Nothing due today").font(.system(size: compact ? 11 : 14)).foregroundStyle(Finish.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: compact ? 3 : 6) {
                        ForEach(reminders.items) { item in row(item) }
                    }
                }
            }
            if !compact {
                HStack {
                    Button("Open Reminders", action: reminders.openApp)
                    Button("Refresh") { reminders.refresh(force: true) }
                    Spacer()
                    Text("Due today and overdue · tick a circle to mark it done").font(.caption2).foregroundStyle(Finish.secondary)
                }.buttonStyle(ControlButton(small: true))
            }
            if let message = reminders.message { Text(message).font(.caption2).foregroundStyle(Finish.secondary) }
        }
    }

    private func row(_ item: ReminderItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button { reminders.complete(item) } label: {
                Image(systemName: "circle").font(.system(size: compact ? 11 : 14))
            }
            .buttonStyle(.plain).help("Mark done")
            .accessibilityLabel("Mark \(item.title) done")
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).font(.system(size: compact ? 11 : 13)).lineLimit(compact ? 1 : 2)
                if !dense, let due = item.due {
                    Text(item.overdue ? "Overdue · " + due.formatted(.dateTime.month().day())
                         : Calendar.current.dateComponents([.hour, .minute], from: due).hour == 0 && Calendar.current.component(.minute, from: due) == 0
                            ? "Today" : due.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: compact ? 9 : 11))
                        .foregroundStyle(item.overdue ? Color.red.opacity(0.85) : Finish.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
