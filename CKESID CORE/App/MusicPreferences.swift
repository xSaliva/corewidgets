import Foundation

enum MusicSurface: String {
    case notch, desktop
}

enum MusicArtworkStyle: String, CaseIterable, Codable, Identifiable {
    case cover, fullCover, vinyl

    var id: Self { self }
    var title: String {
        switch self {
        case .cover: "Cover"
        case .fullCover: "Full Cover"
        case .vinyl: "Vinyl"
        }
    }
}

struct MusicAppearance: Codable, Equatable {
    var style: MusicArtworkStyle = .cover
    var movesArtwork = false
    var showsWaveform = true
    var signalStyle: MusicSignalStyle = .motion
    var showsExtraControls = false

    var visualization: MusicSignalStyle {
        get { showsWaveform ? signalStyle : .off }
        set { showsWaveform = newValue != .off; signalStyle = newValue == .off ? .motion : newValue }
    }

    init() {}
    private enum CodingKeys: String, CodingKey { case style, movesArtwork, showsWaveform, signalStyle, showsExtraControls }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        style = try values.decodeIfPresent(MusicArtworkStyle.self, forKey: .style) ?? .cover
        movesArtwork = try values.decodeIfPresent(Bool.self, forKey: .movesArtwork) ?? false
        showsWaveform = try values.decodeIfPresent(Bool.self, forKey: .showsWaveform) ?? true
        signalStyle = try values.decodeIfPresent(MusicSignalStyle.self, forKey: .signalStyle) ?? .motion
        showsExtraControls = try values.decodeIfPresent(Bool.self, forKey: .showsExtraControls) ?? false
    }

    private static func key(for surface: MusicSurface) -> String {
        "core-music-appearance-\(surface.rawValue)"
    }

    static func load(for surface: MusicSurface) -> Self {
        guard let data = UserDefaults.standard.data(forKey: key(for: surface)),
              let appearance = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return appearance
    }

    func save(for surface: MusicSurface) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key(for: surface))
    }
}

