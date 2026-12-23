import Foundation
import Observation

/// The current vote on what CoreWidgets gets next, as ckesid.gr sends it.
struct IdeaRound: Codable, Equatable, Sendable {
    struct Idea: Codable, Equatable, Identifiable, Sendable {
        var id: String
        var title: String
        var detail: String
        var votes: Int
    }
    var round: String
    var ideas: [Idea]

    var total: Int { ideas.reduce(0) { $0 + $1.votes } }
    func share(_ idea: Idea) -> Double { total > 0 ? Double(idea.votes) / Double(total) : 0 }
}

/// What this Mac chose. The random number belongs to one round only, so votes in different rounds cannot be linked.
struct IdeaBallot: Codable, Equatable {
    var round: String
    var voter = UUID().uuidString.lowercased()
    var choice: String?
}

@MainActor @Observable
final class IdeasBoard {
    static let shared = IdeasBoard()
    /// Ideas from earlier rounds that this version brings, by id. Whoever voted for one hears about it once.
    static let delivered: [String: String] = [:]
    static let longestIdea = 300

    private(set) var round: IdeaRound?
    private(set) var busy = false
    private(set) var message: String?
    private(set) var sent = false
    private var ballot: IdeaBallot?
    @ObservationIgnored private var lastRead = Date.distantPast
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let base: URL
    private static let ballotKey = DeskPreferenceKey.make("core-ideas-ballot-v1")
    private static let votesKey = DeskPreferenceKey.make("core-ideas-voted-v1")

    init(defaults: UserDefaults = .standard, session: URLSession? = nil, base: URL? = nil) {
        self.defaults = defaults
        self.session = session ?? {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 12
            configuration.httpShouldSetCookies = false
            return URLSession(configuration: configuration)
        }()
        var address = base ?? URL(string: "https://ckesid.gr")!
        #if DEBUG
        if base == nil, let test = ProcessInfo.processInfo.environment["COREWIDGETS_IDEAS_URL"].flatMap(URL.init(string:)) { address = test }
        #endif
        self.base = address
        ballot = defaults.data(forKey: Self.ballotKey).flatMap { try? JSONDecoder().decode(IdeaBallot.self, from: $0) }
    }

    var choice: String? { ballot?.round == round?.round ? ballot?.choice : nil }

    /// Read only while the vote is on screen, never in the background.
    func refreshIfNeeded() {
        guard !busy, Date.now.timeIntervalSince(lastRead) > 60 else { return }
        Task { await refresh() }
    }

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        lastRead = .now
        do {
            round = try await send(URLRequest(url: base.appending(path: "api/corewidgets/ideas")))
            message = nil
        } catch { message = "The vote can’t be reached right now." }
    }

    func vote(_ id: String) async {
        guard !busy, let round, round.ideas.contains(where: { $0.id == id }), choice != id else { return }
        busy = true
        defer { busy = false }
        var next = ballot?.round == round.round ? ballot! : IdeaBallot(round: round.round)
        next.choice = id
        do {
            self.round = try await send(post("vote", ["round": next.round, "voter": next.voter, "idea": id]))
            ballot = next
            defaults.set(try? JSONEncoder().encode(next), forKey: Self.ballotKey)
            // Kept on this Mac, to say once when the idea arrives.
            var votes = defaults.dictionary(forKey: Self.votesKey) as? [String: String] ?? [:]
            votes[next.round] = id
            defaults.set(votes, forKey: Self.votesKey)
            message = nil
        } catch { message = "Your vote wasn’t sent. Try again in a minute." }
    }

    /// Returns true when the idea reached ckesid.gr.
    func suggest(_ text: String) async -> Bool {
        let idea = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.longestIdea))
        guard !busy, !idea.isEmpty else { return false }
        busy = true
        defer { busy = false }
        do {
            let (_, response) = try await session.data(for: post("idea", ["text": idea]))
            guard (response as? HTTPURLResponse)?.statusCode == 204 else { throw URLError(.badServerResponse) }
            sent = true
            message = nil
            return true
        } catch {
            message = "Your idea wasn’t sent. Try again in a minute."
            return false
        }
    }

    /// The title of an idea this Mac voted for that has now arrived. Each is returned once.
    func takeArrival(from delivered: [String: String] = IdeasBoard.delivered) -> String? {
        var votes = defaults.dictionary(forKey: Self.votesKey) as? [String: String] ?? [:]
        guard let (round, id) = votes.first(where: { delivered[$0.value] != nil }) else { return nil }
        votes[round] = nil
        defaults.set(votes, forKey: Self.votesKey)
        return delivered[id]
    }

    private func post(_ path: String, _ body: [String: String]) -> URLRequest {
        var request = URLRequest(url: base.appending(path: "api/corewidgets/" + path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(body)
        return request
    }

    private func send(_ request: URLRequest) async throws -> IdeaRound {
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(IdeaRound.self, from: data)
    }
}
