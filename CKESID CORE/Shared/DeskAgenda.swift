import Foundation

struct AgendaEvent: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let meetingURL: URL?
    var participates = true

    /// Keep the current timed event on the desk; take the next one when it ends.
    static func onDesk(_ events: [Self], at now: Date) -> Self? {
        let relevant = events.filter { $0.participates && !$0.isAllDay && $0.end > now && $0.end > $0.start }
        let current = relevant.filter { $0.start <= now }
        return current.first(where: { $0.meetingURL != nil }) ?? current.first
            ?? relevant.filter { $0.start > now }.min { $0.start < $1.start }
    }

    static func meetingLink(in candidate: URL) -> URL? {
        guard let c = URLComponents(url: candidate, resolvingAgainstBaseURL: false),
              c.scheme?.lowercased() == "https", c.user == nil, c.password == nil,
              c.port == nil || c.port == 443, let host = c.host?.lowercased() else { return nil }
        let path = c.path.lowercased()
        let parts = path.split(separator: "/")
        if host == "meet.google.com" {
            let googleMeeting = path.range(of: #"^/[a-z]{3}-[a-z]{4}-[a-z]{3}/?$"#, options: .regularExpression) != nil
            return googleMeeting || (parts.count >= 2 && parts.first == "lookup") ? candidate : nil
        }
        guard parts.count >= 2 else { return nil }
        if host == "zoom.us" || host.hasSuffix(".zoom.us") || host == "zoomgov.com" || host.hasSuffix(".zoomgov.com") {
            if parts[0] == "my", parts.count == 2 { return candidate }
            if parts[0] == "j", parts.count == 2, parts[1].allSatisfy(\.isNumber) { return candidate }
            return parts[0] == "wc" && parts.contains("join") && parts.contains(where: { $0.allSatisfy(\.isNumber) })
                ? candidate : nil
        }
        if ["teams.microsoft.com", "teams.cloud.microsoft", "teams.live.com"].contains(host) {
            return path.hasPrefix("/l/meetup-join/") || path.hasPrefix("/meet/") ? candidate : nil
        }
        if host.hasSuffix(".webex.com") {
            return ["meet", "join"].contains(String(parts[0])) || parts.last == "j.php" ? candidate : nil
        }
        return nil
    }
}

/// Which online meeting belongs on the closed notch, and when that answer next changes.
enum MeetingSchedule {
    static let lead: TimeInterval = 10 * 60
    static let reminder: TimeInterval = 5 * 60
    static let grace: TimeInterval = 5 * 60

    /// Only events the user attends, with a time and a known meeting link.
    static func joinable(_ events: [AgendaEvent]) -> [AgendaEvent] {
        events.filter { $0.participates && !$0.isAllDay && $0.meetingURL != nil && $0.end > $0.start }
    }

    static func lastMoment(_ event: AgendaEvent) -> Date { min(event.end, event.start.addingTimeInterval(grace)) }

    /// An event id includes its place in the day's list, so it can change; the link and the start do not.
    static func key(_ event: AgendaEvent) -> String {
        "\(event.start.timeIntervalSinceReferenceDate) \(event.meetingURL?.absoluteString ?? "")"
    }

    /// From ten minutes before the start until five minutes after it.
    static func live(_ events: [AgendaEvent], at now: Date, joined: Set<String> = []) -> AgendaEvent? {
        joinable(events)
            .filter { $0.start.addingTimeInterval(-lead) <= now && now < lastMoment($0) && !joined.contains(key($0)) }
            .min { $0.start < $1.start }
    }

    static func nextChange(_ events: [AgendaEvent], after now: Date) -> Date? {
        joinable(events)
            .flatMap { [$0.start.addingTimeInterval(-lead), $0.start.addingTimeInterval(-reminder), $0.start, lastMoment($0)] }
            .filter { $0 > now }.min()
    }

    /// The meeting whose five-minute or starting-now moment fell between two looks at the clock.
    /// A moment that passed while the Mac slept is not announced late.
    static func announcement(_ events: [AgendaEvent], from last: Date, to now: Date, joined: Set<String> = []) -> (title: String, detail: String)? {
        for event in joinable(events).sorted(by: { $0.start < $1.start }) where !joined.contains(key(event)) {
            for (moment, words) in [(event.start, "Starting now"), (event.start.addingTimeInterval(-reminder), "Starts in 5 minutes")]
            where last < moment && moment <= now && now.timeIntervalSince(moment) < 60 {
                return (event.title, words)
            }
        }
        return nil
    }

    static func countdown(to start: Date, at now: Date) -> String {
        let left = Int(start.timeIntervalSince(now).rounded(.up))
        return left <= 0 ? "Now" : String(format: "%d:%02d", left / 60, left % 60)
    }
}
