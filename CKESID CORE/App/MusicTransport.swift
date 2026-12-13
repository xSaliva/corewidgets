import AppKit
import CoreServices
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum MusicAccess: Equatable, Sendable {
    case notConnected, needsConsent, denied, notRunning, connected, unavailable

    init(authorizationStatus status: OSStatus) {
        switch status {
        case noErr: self = .connected
        case OSStatus(errAEEventWouldRequireUserConsent): self = .needsConsent
        case OSStatus(errAEEventNotPermitted): self = .denied
        case OSStatus(procNotFound): self = .notRunning
        default: self = .unavailable
        }
    }
}

enum MusicSource: String, CaseIterable, Codable, Identifiable, Sendable {
    case appleMusic, spotify

    var id: Self { self }
    var title: String { self == .appleMusic ? "Apple Music" : "Spotify" }
    var applicationName: String { self == .appleMusic ? "Music" : "Spotify" }
    var bundleIdentifier: String { self == .appleMusic ? "com.apple.Music" : "com.spotify.client" }
    var transportSuite: String { self == .appleMusic ? "hook" : "spfy" }

    func durationInSeconds(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        // Spotify's desktop player returns track duration in milliseconds and position in seconds.
        return self == .spotify ? value / 1000 : value
    }
}

struct NowPlaying: Equatable, Sendable {
    var title: String?
    var artist: String?
    var album: String?
    var isPlaying = false
    var isLiveStream = false
    var elapsed: Double = 0
    var duration: Double?
    var artwork: Data?
    var coverURL: URL?
    var sampledAt: ContinuousClock.Instant?
    var shuffle: Bool?
    var repeatMode: MusicRepeatMode?
    var trackURL: URL?

    var position: Double {
        guard let duration, let sampledAt else { return elapsed }
        let interval = sampledAt.duration(to: .now).components
        let advanced = Double(interval.seconds) + Double(interval.attoseconds) / 1e18
        return min(duration, elapsed + (isPlaying ? max(0, advanced) : 0))
    }
}

enum MusicRepeatMode: String, Codable, CaseIterable, Sendable {
    case off, all, one
    var next: Self { switch self { case .off: .all; case .all: .one; case .one: .off } }
    var title: String { switch self { case .off: "Repeat off"; case .all: "Repeat all"; case .one: "Repeat one" } }
}

enum PlaybackAction: Sendable {
    case previous, toggle, next, seek(Double), shuffle(Bool), repeatMode(MusicRepeatMode)
}

actor MusicLink {
    typealias EventExchange = @Sendable (NSAppleEventDescriptor) throws -> NSAppleEventDescriptor
    private let exchange: EventExchange?

    init(spotifyDictionary: PlayerDictionary? = nil, exchange: EventExchange? = nil) {
        self.exchange = exchange
        self.spotifyDictionary = spotifyDictionary
    }

    private var artworkKey: [String] = []
    private var artwork: Data?
    private var lastArtworkRequest = Date.distantPast
    private var spotifyDictionary: PlayerDictionary?

    private func dictionary(for source: MusicSource) -> PlayerDictionary {
        if source == .appleMusic { return .appleMusic }
        if let spotifyDictionary { return spotifyDictionary }
        // Read the installed player's own dictionary instead of assuming optional capabilities.
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleIdentifier)
        let resources = url?.appending(path: "Contents/Resources")
        let files = resources.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        let dictionary = files.first(where: { $0.pathExtension == "sdef" })
            .flatMap { try? Data(contentsOf: $0) }.map(PlayerDictionary.init(data:)) ?? PlayerDictionary()
        spotifyDictionary = dictionary
        return dictionary
    }

    func authorize(_ pid: Int32, ask: Bool) -> MusicAccess {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, four("core"), four("getd"), ask)
        return MusicAccess(authorizationStatus: status)
    }

    func read(_ pid: Int32, source: MusicSource) throws -> NowPlaying {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        let state = try get("pPlS", from: target)
        let playing = state.enumCodeValue == four("kPSP")
        let paused = state.enumCodeValue == four("kPSp")
        guard playing || paused else { return NowPlaying() }

        let stream = source == .appleMusic ? clean(try? get("pStT", from: target).stringValue) : nil
        let track = property("pTrk")
        let name = clean(try? get("pnam", of: track, from: target).stringValue)
        let artist = clean(try? get("pArt", of: track, from: target).stringValue)
        let title = stream ?? name
        let duration = try? get("pDur", of: track, from: target).doubleValue
        let length = source.durationInSeconds(duration)
        let live = source == .appleMusic && length == nil && (stream != nil || clean(try? get("pStU", from: target).stringValue) != nil)
        let rawPosition = length == nil ? 0 : (try? get("pPos", from: target).doubleValue) ?? 0
        let sampledAt = length.map { _ in ContinuousClock.now }
        let album = clean(try? get("pAlb", of: track, from: target).stringValue)
        let commands = dictionary(for: source)
        let shuffle = commands.shuffle.flatMap { try? get($0, from: target).booleanValue }
        let repeatMode: MusicRepeatMode? = commands.repeatProperty.flatMap { key in
            guard let value = try? get(key, from: target) else { return nil }
            if source == .spotify { return value.booleanValue ? .all : .off }
            return commands.repeatValues.first(where: { four($0.value) == value.enumCodeValue })?.key
        }
        let trackURL = commands.trackURL.flatMap { try? get($0, of: track, from: target).stringValue }
            .flatMap { MusicTrackLink.url($0, source: source) }
        if source == .spotify {
            let address = try? get("aUrl", of: track, from: target).stringValue
            let coverURL = address.flatMap(URL.init(string:)).flatMap { SpotifyArtwork.accepts($0) ? $0 : nil }
            return NowPlaying(title: title, artist: artist, album: album, isPlaying: playing,
                              elapsed: min(length ?? 0, rawPosition.isFinite ? max(0, rawPosition) : 0),
                              duration: length, coverURL: coverURL, sampledAt: sampledAt,
                              shuffle: shuffle, repeatMode: repeatMode, trackURL: trackURL)
        }
        let key = [name ?? "", artist ?? "", album ?? "", live ? stream ?? "" : ""]
        if key != artworkKey || (artwork == nil && Date().timeIntervalSince(lastArtworkRequest) >= 15) {
            artworkKey = key
            lastArtworkRequest = .now
            artwork = name == nil ? nil : cover(of: track, from: target)
        }
        return NowPlaying(title: title, artist: stream != nil ? (name == stream ? nil : name) : artist,
                          album: stream == nil ? album : nil, isPlaying: playing, isLiveStream: live,
                          elapsed: rawPosition.isFinite ? max(0, rawPosition) : 0,
                          duration: length, artwork: artwork, sampledAt: sampledAt,
                          shuffle: live ? nil : shuffle, repeatMode: live ? nil : repeatMode, trackURL: trackURL)
    }

    func perform(_ action: PlaybackAction, pid: Int32, source: MusicSource) throws {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        switch action {
        case .previous: _ = try send(source.transportSuite, "Prev", to: target)
        case .toggle: _ = try send(source.transportSuite, "PlPs", to: target)
        case .next: _ = try send(source.transportSuite, "Next", to: target)
        case .seek(let seconds):
            guard seconds.isFinite, seconds >= 0 else { return }
            _ = try send("core", "setd", to: target, object: property("pPos"),
                         data: NSAppleEventDescriptor(double: seconds))
        case .shuffle(let enabled):
            guard let key = dictionary(for: source).shuffle else { throw MusicLinkError(code: -1708) }
            _ = try send("core", "setd", to: target, object: property(key), data: NSAppleEventDescriptor(boolean: enabled))
        case .repeatMode(let mode):
            let commands = dictionary(for: source)
            guard let key = commands.repeatProperty else { throw MusicLinkError(code: -1708) }
            let value: NSAppleEventDescriptor
            if source == .spotify {
                guard mode != .one else { throw MusicLinkError(code: -1708) }
                value = NSAppleEventDescriptor(boolean: mode == .all)
            } else {
                guard let code = commands.repeatValues[mode] else { throw MusicLinkError(code: -1708) }
                value = NSAppleEventDescriptor(enumCode: four(code))
            }
            _ = try send("core", "setd", to: target, object: property(key), data: value)
        }
    }

    private func four(_ string: String) -> UInt32 {
        string.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private func clean(_ string: String?) -> String? {
        let value = string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : String(value.prefix(200))
    }

    private func property(_ code: String, of container: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
        specifier(wants: "prop", form: "prop", selection: NSAppleEventDescriptor(typeCode: four(code)), of: container)
    }

    private func specifier(wants: String, form: String, selection: NSAppleEventDescriptor,
                           of container: NSAppleEventDescriptor?) -> NSAppleEventDescriptor {
        let spec = NSAppleEventDescriptor.record()
        spec.setDescriptor(NSAppleEventDescriptor(typeCode: four(wants)), forKeyword: four("want"))
        spec.setDescriptor(NSAppleEventDescriptor(enumCode: four(form)), forKeyword: four("form"))
        spec.setDescriptor(selection, forKeyword: four("seld"))
        spec.setDescriptor(container ?? .null(), forKeyword: four("from"))
        // These four fields are the required fields of an Apple Event object specifier.
        return spec.coerce(toDescriptorType: four("obj ")) ?? spec
    }

    private func get(_ code: String, of container: NSAppleEventDescriptor? = nil,
                     from target: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let reply = try send("core", "getd", to: target, object: property(code, of: container))
        guard let value = reply.paramDescriptor(forKeyword: four("----")) else { throw MusicLinkError(code: -1701) }
        return value
    }

    private func send(_ group: String, _ action: String, to target: NSAppleEventDescriptor,
                      object: NSAppleEventDescriptor? = nil, data: NSAppleEventDescriptor? = nil) throws -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: four(group), eventID: four(action),
                                           targetDescriptor: target, returnID: -1, transactionID: 0)
        if let object { event.setParam(object, forKeyword: four("----")) }
        if let data { event.setParam(data, forKeyword: four("data")) }
        let reply = try exchange?(event) ?? event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 0.8)
        let error = reply.paramDescriptor(forKeyword: four("errn"))?.int32Value ?? 0
        guard error == 0 else { throw MusicLinkError(code: error) }
        return reply
    }

    private func cover(of track: NSAppleEventDescriptor, from target: NSAppleEventDescriptor) -> Data? {
        let art = specifier(wants: "cArt", form: "indx", selection: NSAppleEventDescriptor(int32: 1), of: track)
        for key in ["pRaw", "pPCT"] {
            if let value = try? get(key, of: art, from: target), let thumbnail = Self.thumbnail(of: value.data) {
                return thumbnail
            }
        }
        return nil
    }

    static func thumbnail(of bytes: Data) -> Data? {
        guard bytes.count <= 24_000_000,
              let source = CGImageSourceCreateWithData(bytes as CFData,
                [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        // Keep large sleeves sharp on Retina, within the widget's existing artwork budget.
        for side in [768, 384] {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side
            ] as CFDictionary) else { return nil }
            for quality in [0.84, 0.68, 0.5] {
                let output = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString,
                                                                         1, nil) else { return nil }
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                if CGImageDestinationFinalize(destination), output.length <= 128 * 1024 { return output as Data }
            }
        }
        return nil
    }
}

enum SpotifyArtwork {
    // Refuse arbitrary links from player metadata, including redirects to a different service.
    static func accepts(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased() else { return false }
        return ["scdn.co", "spotifycdn.com", "spotifycdn.net"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private final class Redirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url.map(SpotifyArtwork.accepts) == true ? request : nil)
        }
    }

    static func load(_ url: URL) async throws -> Data? {
        guard accepts(url) else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 10
        let session = URLSession(configuration: configuration, delegate: Redirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(from: url)
        let limit = 4 * 1024 * 1024
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              response.url.map(accepts) == true, response.expectedContentLength <= Int64(limit) else { return nil }
        var data = Data()
        for try await byte in stream {
            guard data.count < limit else { return nil }
            data.append(byte)
        }
        return MusicLink.thumbnail(of: data)
    }
}

private struct MusicLinkError: Error {
    let code: Int32
}

struct PlayerDictionary: Sendable {
    var shuffle: String?
    var repeatProperty: String?
    var repeatValues: [MusicRepeatMode: String] = [:]
    var trackURL: String?

    static let appleMusic = Self(shuffle: "pShE", repeatProperty: "pRpt",
                                repeatValues: [.off: "kRpO", .one: "kRp1", .all: "kAll"], trackURL: "pURL")

    init(shuffle: String? = nil, repeatProperty: String? = nil,
         repeatValues: [MusicRepeatMode: String] = [:], trackURL: String? = nil) {
        self.shuffle = shuffle; self.repeatProperty = repeatProperty
        self.repeatValues = repeatValues; self.trackURL = trackURL
    }

    init(data: Data) {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        self = parser.parse() ? reader.value : Self()
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var value = PlayerDictionary()
        var playerClass: String?
        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            if element == "class" { playerClass = attributes["name"] }
            guard element == "property", let name = attributes["name"], let code = attributes["code"],
                  code.utf8.count == 4 else { return }
            if playerClass == "application", attributes["access"] != "r" {
                if name == "shuffling" { value.shuffle = code }
                if name == "repeating" { value.repeatProperty = code }
            }
            if playerClass == "track", name == "spotify url" || name == "id" { value.trackURL = code }
        }
        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            if element == "class" { playerClass = nil }
        }
    }
}

enum MusicTrackLink {
    static func url(_ raw: String, source: MusicSource) -> URL? {
        if source == .spotify, raw.hasPrefix("spotify:track:") {
            let id = String(raw.dropFirst("spotify:track:".count))
            guard id.count == 22, id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }) else { return nil }
            return URL(string: "https://open.spotify.com/track/" + id)
        }
        guard let url = URL(string: raw), url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 else { return nil }
        if source == .appleMusic { return url.host == "music.apple.com" ? url : nil }
        return url.host == "open.spotify.com" && url.path.hasPrefix("/track/") ? url : nil
    }

    static func albumSearch(album: String?, artist: String?, source: MusicSource) -> URL? {
        guard let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let terms = [artist, album].compactMap { $0 }.joined(separator: " ")
        var url = URLComponents(string: source == .appleMusic ? "https://music.apple.com/search" : "https://open.spotify.com/search")!
        if source == .appleMusic { url.queryItems = [.init(name: "term", value: terms)] }
        else { url.path += "/" + terms }
        return url.url
    }
}
