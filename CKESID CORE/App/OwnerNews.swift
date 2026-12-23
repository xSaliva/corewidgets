import Foundation
import Observation

/// A short message from Christos, as ckesid.gr sends it.
struct OwnerMessage: Codable, Equatable, Sendable {
    var id: Int
    var title: String
    var text: String
    var url: String?

    /// Only pages of ckesid.gr open from a message.
    var link: URL? {
        guard let url, let link = URL(string: url), link.scheme == "https", link.host() == "ckesid.gr", link.user() == nil else { return nil }
        return link
    }
}

/// Asks ckesid.gr once a day for a message and keeps it until the user closes it. Sends nothing about the user or the Mac.
@MainActor @Observable
final class OwnerNews {
    static let shared = OwnerNews()
    static let interval: TimeInterval = 20 * 3600

    private(set) var enabled: Bool
    private(set) var message: OwnerMessage?
    @ObservationIgnored var onArrival: (OwnerMessage) -> Void = { _ in }
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let base: URL
    private static let enabledKey = DeskPreferenceKey.make("core-owner-news")
    private static let seenKey = DeskPreferenceKey.make("core-owner-news-seen")
    private static let messageKey = DeskPreferenceKey.make("core-owner-news-message")
    private static let checkedKey = DeskPreferenceKey.make("core-owner-news-checked")

    init(defaults: UserDefaults = .standard, session: URLSession? = nil, base: URL = URL(string: "https://ckesid.gr")!) {
        self.defaults = defaults
        self.session = session ?? {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 12
            configuration.httpShouldSetCookies = false
            return URLSession(configuration: configuration)
        }()
        self.base = base
        enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        message = defaults.data(forKey: Self.messageKey).flatMap { try? JSONDecoder().decode(OwnerMessage.self, from: $0) }
    }

    func start() {
        guard enabled, timer == nil else { return }
        timer = Task { [weak self] in
            // Let the notch settle first after opening.
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                await self?.checkIfDue()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        defaults.set(value, forKey: Self.enabledKey)
        if value { start() } else { timer?.cancel(); timer = nil; dismiss() }
    }

    func dismiss() { keep(nil) }

    func checkIfDue(now: Date = .now) async {
        let last = defaults.object(forKey: Self.checkedKey) as? Date
        // A clock that was set back must not stop the checks.
        if let last, last <= now, now.timeIntervalSince(last) < Self.interval { return }
        struct Answer: Decodable { var news: OwnerMessage? }
        guard enabled, let (data, response) = try? await session.data(from: base.appending(path: "api/corewidgets/news")),
              (response as? HTTPURLResponse)?.statusCode == 200, let answer = try? JSONDecoder().decode(Answer.self, from: data), enabled else { return }
        defaults.set(now, forKey: Self.checkedKey)
        let seen = defaults.object(forKey: Self.seenKey) as? Int
        // On a new installation an older message is not news.
        defaults.set(max(seen ?? 0, answer.news?.id ?? 0), forKey: Self.seenKey)
        // Withdrawn, expired or replaced.
        if let message, message.id != answer.news?.id { keep(nil) }
        guard let news = answer.news, let seen, news.id > seen else { return }
        keep(news)
        onArrival(news)
    }

    private func keep(_ value: OwnerMessage?) {
        message = value
        if let value { defaults.set(try? JSONEncoder().encode(value), forKey: Self.messageKey) }
        else { defaults.removeObject(forKey: Self.messageKey) }
    }
}
