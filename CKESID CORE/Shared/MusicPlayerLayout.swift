import SwiftUI

struct MusicPlayerLayout<Status: View, Transport: View, Volume: View>: View {
    var heading = "Music"
    let title: String
    let detail: String?
    let artwork: Data?
    var playing = false
    @ViewBuilder var status: () -> Status
    @ViewBuilder var transport: () -> Transport
    @ViewBuilder var volume: () -> Volume

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(heading, systemImage: Module.music.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 15) {
                cover
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.system(size: 23, weight: .semibold))
                        .tracking(-0.65)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                        .privacySensitive()
                    if let detail {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .privacySensitive()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            status()
            Spacer(minLength: 0)
            transport()
            Spacer(minLength: 0)
            volume()
        }
    }

    private var cover: some View {
        VinylArtwork(image: artwork.flatMap(NSImage.init(data:)), size: 103, playing: playing)
            .privacySensitive()
    }
}

struct VinylArtwork: View {
    let image: NSImage?
    let size: CGFloat
    let playing: Bool
    var rotation = Angle.zero
    var drawsTonearm = true
    var drawsShadow = true

    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.064))
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: size - 2, height: size - 2)
                    .clipShape(Circle())
                    .rotationEffect(rotation)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.34, weight: .medium))
                    .offset(y: -size * 0.05)
                    .foregroundStyle(.white.opacity(0.67))
            }

            Circle().fill(RadialGradient(stops: [.init(color: .clear, location: 0.65),
                                                  .init(color: .black.opacity(0.52), location: 1)],
                                         center: .center, startRadius: 0, endRadius: size / 2))
            ForEach(0..<12) { groove in
                Circle().strokeBorder(groove.isMultiple(of: 3) ? .white.opacity(0.17) : .black.opacity(0.22),
                                      lineWidth: 0.65)
                    .padding(size * (0.027 + Double(groove) * 0.020))
            }
            Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .black.opacity(0.75)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
            Circle().fill(Color(white: 0.08))
                .overlay { Circle().strokeBorder(.white.opacity(0.78), lineWidth: 0.7) }
                .frame(width: max(3, size * 0.047), height: max(3, size * 0.047))
            if drawsTonearm { VinylTonearm(size: size, playing: playing) }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(drawsShadow ? 0.45 : 0), radius: drawsShadow ? size * 0.035 : 0, y: drawsShadow ? size * 0.025 : 0)
        .accessibilityHidden(true)
    }

}

struct VinylTonearm: View {
    let size: CGFloat
    let playing: Bool
    var body: some View {
        let pivot = CGPoint(x: size * 0.85, y: size * 0.16)
        let length = size * 0.26
        return ZStack {
            VStack(spacing: 0) {
                Capsule().fill(Color(white: 0.68)).frame(width: max(1, size * 0.023))
                RoundedRectangle(cornerRadius: size * 0.012)
                    .fill(Color(white: 0.87))
                    .frame(width: size * 0.05, height: size * 0.061)
            }
            .frame(height: length)
            .rotationEffect(.degrees(playing ? 37 : -13), anchor: .top)
            .shadow(color: .black.opacity(0.8), radius: 1.2, x: 1, y: 1)
            .position(x: pivot.x, y: pivot.y + length / 2)

            Circle().fill(LinearGradient(colors: [Color(white: 0.41), Color(white: 0.11)],
                                         startPoint: .top, endPoint: .bottom))
                .overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.7) }
                .frame(width: size * 0.093, height: size * 0.093)
                .position(pivot)
        }
    }
}

struct MusicPlaybackStrip<Wave: View>: View {
    let playing: Bool
    @ViewBuilder var wave: () -> Wave

    var body: some View {
        HStack(spacing: 5) {
            Label(playing ? "Playing" : "Paused", systemImage: "waveform")
                .font(.system(size: 11, weight: .medium))
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 4)
            wave()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .frame(height: 25)
        .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct MusicTransport<Control: View>: View {
    let playing: Bool
    let canSeek: Bool
    @ViewBuilder var control: (WidgetMusicAction, String, String) -> Control

    var body: some View {
        HStack(spacing: 16) {
            if canSeek { control(.backTen, "gobackward.10", "Back 10 Seconds") }
            control(.previous, "backward.end.fill", "Previous Track")
            control(.toggle, playing ? "pause.fill" : "play.fill", playing ? "Pause Music" : "Play Music")
            control(.next, "forward.end.fill", "Next Track")
            if canSeek { control(.forwardTen, "goforward.10", "Forward 10 Seconds") }
        }
        .frame(maxWidth: .infinity)
    }
}

struct MusicTransportIcon: View {
    @Environment(\.coreFinish) private var finish
    @Environment(\.colorScheme) private var scheme
    let action: WidgetMusicAction
    let icon: String

    var body: some View {
        let prominent = action == .toggle
        let skip = action == .backTen || action == .forwardTen
        let contrast = scheme == .dark ? Color.black : .white
        let size: CGFloat = prominent ? 50 : skip ? 32 : 39
        Image(systemName: icon)
            .font(.system(size: prominent ? 19 : 14, weight: .semibold))
            .foregroundStyle(prominent ? (finish == .graphite ? CoreFinish.gray : contrast) : .primary)
            .frame(width: size, height: size)
            .background(prominent && finish == .graphite ? CoreFinish.yellow : Color.primary.opacity(prominent ? 0.95 : skip ? 0 : 0.07), in: Circle())
            .overlay { Circle().strokeBorder(Color.primary.opacity(prominent || skip ? 0 : 0.12)) }
            .contentShape(Circle())
    }
}

struct MusicVolumePanel<Control: View>: View {
    let sound: AudioState
    let volume: Double?
    @ViewBuilder var control: (WidgetSoundAction, String, String, Bool) -> Control

    var body: some View {
        HStack(spacing: 13) {
            VStack(alignment: .leading, spacing: 7) {
                Label(sound.muted == true ? "Muted" : volume.map { "\(Measures.percent($0))%" } ?? "Volume",
                      systemImage: sound.muted == true ? "speaker.slash" : "speaker.wave.2")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                if let volume {
                    ProgressView(value: volume)
                        .tint(Color.primary.opacity(0.9))
                        .accessibilityLabel("Output volume")
                }
            }
            HStack(spacing: 0) {
                control(.lower, "minus", "Lower Volume", sound.adjustable)
                control(.mute, sound.muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        sound.muted == true ? "Unmute Output" : "Mute Output", sound.muteAdjustable)
                control(.raise, "plus", "Raise Volume", sound.adjustable)
            }
            .padding(3)
            .background(Color.primary.opacity(0.07), in: Capsule())
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 13))
    }
}

struct MusicVolumeIcon: View {
    let icon: String

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 12, weight: .semibold))
            .frame(width: 33, height: 33)
            .contentShape(Rectangle())
    }
}

/// Full-card artwork in both the live window and its WidgetKit counterpart.
struct AlbumSleeveBackdrop: View {
    let artwork: Data?

    var body: some View {
        GeometryReader { size in
            ZStack {
                if let artwork, let image = NSImage(data: artwork) {
                    Image(nsImage: image).resizable().scaledToFill().privacySensitive()
                } else {
                    // The empty sleeve is a graphite pressing until the player supplies real artwork.
                    ZStack {
                        CoreFinish.gray
                        ForEach(0..<9) { groove in
                            Circle().strokeBorder(.white.opacity(0.07), lineWidth: 1)
                                .padding(CGFloat(groove) * 6)
                        }
                    }.scaleEffect(1.45)
                }
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.72), location: 0),
                    .init(color: .black.opacity(0.60), location: 0.22),
                    .init(color: .clear, location: 0.39),
                    .init(color: .black.opacity(0.26), location: 0.58),
                    .init(color: .black.opacity(0.87), location: 0.83),
                    .init(color: .black.opacity(0.94), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
            .frame(width: size.size.width, height: size.size.height)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
