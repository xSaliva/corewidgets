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
