import AppIntents
import SwiftUI
import WidgetKit

struct ClockFace: View {
    let entry: ClockEntry

    var body: some View {
        ClockInstrument(entry: entry)
            .widgetChassis(appearance: entry.appearance, finish: entry.finish)
    }
}

private struct ClockInstrument: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.coreFinish) private var finish
    let entry: ClockEntry

    private var palette: WidgetPalette {
        WidgetPalette(scheme: scheme, finish: finish)
    }

    var body: some View {
        GeometryReader { space in
            let small = family == .systemSmall
            let medium = family == .systemMedium
            let diameter = min(space.size.width * (medium ? 0.43 : 0.85),
                               space.size.height * (small ? 0.77 : medium ? 0.96 : 0.66))
            if small {
                VStack(spacing: 4) {
                    dial(diameter)
                    digitalTime.font(.system(size: 15, weight: .semibold, design: .rounded))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if medium {
                HStack(spacing: 16) {
                    dial(diameter)
                    VStack(alignment: .leading, spacing: 5) {
                        WidgetHeader(title: "Clock", symbol: "clock")
                        digitalTime.font(.system(size: 29, weight: .semibold, design: .rounded))
                        dateLine
                        zoneLine
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 5) {
                    HStack {
                        WidgetHeader(title: "Clock", symbol: "clock")
                        Spacer()
                        zoneLine
                    }
                    Spacer(minLength: 0)
                    dial(diameter)
                    Spacer(minLength: 0)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        digitalTime.font(.system(size: 30, weight: .semibold, design: .rounded))
                        Spacer()
                        dateLine
                    }
                }
            }
        }
        .foregroundStyle(palette.ink)
        .accessibilityElement(children: .combine)
    }

    private func dial(_ size: CGFloat) -> some View {
        ClockDial(date: entry.date, palette: palette)
            .frame(width: max(1, size), height: max(1, size))
            .accessibilityHidden(true)
    }

    private var digitalTime: some View {
        Text(entry.date, format: .dateTime.hour().minute())
            .monospacedDigit().tracking(-0.8).lineLimit(1).minimumScaleFactor(0.65)
    }

    private var dateLine: some View {
        Text(entry.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
            .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.secondary)
            .lineLimit(1).minimumScaleFactor(0.75)
    }

    private var zoneLine: some View {
        Text(entry.date, format: .dateTime.timeZone(.specificName(.short)))
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(palette.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }
}

private struct ClockDial: View {
    let date: Date
    let palette: WidgetPalette

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let components = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: date)
            let minute = Double(components.minute ?? 0)
            let hour = Double((components.hour ?? 0) % 12) + minute / 60
            ZStack {
                Circle().fill(palette.surface)
                Circle().strokeBorder(palette.line, lineWidth: 1)
                ClockIndices(major: false)
                    .stroke(palette.secondary.opacity(0.62), style: StrokeStyle(lineWidth: max(0.6, side * 0.005), lineCap: .round))
                ClockIndices(major: true)
                    .stroke(palette.ink, style: StrokeStyle(lineWidth: max(1.4, side * 0.015), lineCap: .round))
                Capsule().fill(palette.accent)
                    .frame(width: side * 0.024, height: side * 0.085)
                    .offset(y: -side * 0.393)
                // Each hand includes a short counterweight behind the pin.
                hand(length: side * 0.29, width: side * 0.038, counterweight: side * 0.045, fraction: hour / 12)
                hand(length: side * 0.39, width: side * 0.022, counterweight: side * 0.060, fraction: minute / 60)
                Circle().fill(palette.ink).frame(width: side * 0.078, height: side * 0.078)
                Circle().fill(palette.accent).frame(width: side * 0.038, height: side * 0.038)
            }
            .frame(width: side, height: side)
        }
    }

    private func hand(length: CGFloat, width: CGFloat, counterweight: CGFloat, fraction: Double) -> some View {
        Capsule().fill(palette.ink)
            .frame(width: width, height: length + counterweight)
            .offset(y: -(length - counterweight) / 2)
            .rotationEffect(.degrees(fraction * 360))
    }
}

private struct ClockIndices: Shape {
    let major: Bool

    func path(in bounds: CGRect) -> Path {
        let radius = min(bounds.width, bounds.height) / 2
        var result = Path()
        for index in 0..<60 where index.isMultiple(of: 5) == major {
            let angle = Double(index) * .pi / 30
            func point(_ distance: CGFloat) -> CGPoint {
                CGPoint(x: bounds.midX + sin(angle) * distance * radius,
                        y: bounds.midY - cos(angle) * distance * radius)
            }
            result.move(to: point(major ? 0.70 : 0.844))
            result.addLine(to: point(major ? 0.87 : 0.89))
        }
        return result
    }
}

struct MusicWidgetFace: View {
    let entry: CoreEntry

    var body: some View {
        WidgetRecordPlayer(entry: entry)
            .widgetChassis(appearance: entry.sample?.appearance, finish: entry.sample?.finish)
            .widgetURL(Module.music.link)
    }
}

private struct WidgetRecordPlayer: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.coreFinish) private var finish
    @Environment(\.widgetRenderingMode) private var mode
    let entry: CoreEntry

    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }
    private var playing: Bool { entry.musicPlaying == true }
    private var palette: WidgetPalette {
        WidgetPalette(scheme: scheme, finish: finish)
    }
    private var source: String? {
        switch entry.musicUpdate?.sourceIdentifier {
        case "appleMusic": "Apple Music"
        case "spotify": "Spotify"
        default: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 4 : 7) {
            HStack(spacing: 6) {
                WidgetHeader(title: "Music", symbol: "music.note")
                Spacer(minLength: 0)
                if !small, let source {
                    Text(source).font(.system(size: 10, weight: .medium)).foregroundStyle(palette.secondary)
                        .lineLimit(1)
                }
            }
            if large { Spacer(minLength: 1) }
            nowPlaying
                .frame(maxHeight: large ? nil : .infinity)
            if large { Spacer(minLength: 1) }
            if entry.musicReading != nil {
                if let position = entry.musicPosition, !small {
                    MusicWidgetPlayhead(position: position, runsClock: playing && !entry.isGallery,
                                        showTimes: large, ink: palette.ink, secondary: palette.secondary)
                }
                transport
            }
            if large, let sound = entry.sound {
                Spacer(minLength: 1)
                volumeStrip(sound)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(palette.ink)
    }

    private var nowPlaying: some View {
        let diameter: CGFloat = small ? 37 : large ? 116 : 58
        return HStack(spacing: small ? 7 : large ? 15 : 12) {
            VinylArtwork(image: entry.musicArtwork.flatMap(NSImage.init(data:)), size: diameter, playing: playing)
                .privacySensitive()
            VStack(alignment: .leading, spacing: small ? 3 : 4) {
                if !small, let state = entry.musicPlaying {
                    HStack(spacing: 5) {
                        Image(systemName: state ? "waveform" : "pause.fill")
                            .foregroundStyle(palette.accent).accessibilityHidden(true)
                        Text(state ? "Playing" : "Paused")
                    }
                    .font(.system(size: large ? 11 : 9, weight: .semibold))
                    .foregroundStyle(palette.secondary)
                }
                Text(entry.musicReading?.value ?? "Connect a player")
                    .font(.system(size: small ? 14 : large ? 24 : 17, weight: .semibold))
                    .tracking(small ? -0.3 : -0.65)
                    .lineLimit(2).minimumScaleFactor(0.78)
                    .privacySensitive()
                if let reading = entry.musicReading {
                    if !["Playing", "No track playing", "Paused", ""].contains(reading.detail) {
                        Text(reading.detail).font(.system(size: small ? 10 : 12, weight: .medium))
                            .lineLimit(large ? 2 : 1).foregroundStyle(palette.secondary)
                            .privacySensitive()
                    }
                } else {
                    Text(small ? "Open CoreWidgets" : "Choose Apple Music or Spotify in CoreWidgets.")
                        .font(.system(size: small ? 10 : 12)).foregroundStyle(palette.secondary)
                        .lineLimit(large ? 3 : 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var transport: some View {
        let showsSeek = !small && entry.musicPosition != nil
        return HStack(spacing: small ? 9 : large ? 13 : 12) {
            if showsSeek { musicButton(.backTen, "gobackward.10", "Back 10 Seconds") }
            musicButton(.previous, "backward.end.fill", "Previous Track")
            musicButton(.toggle, playing ? "pause.fill" : "play.fill", playing ? "Pause Music" : "Play Music")
            musicButton(.next, "forward.end.fill", "Next Track")
            if showsSeek { musicButton(.forwardTen, "goforward.10", "Forward 10 Seconds") }
        }
        .frame(maxWidth: .infinity)
    }

    private func musicButton(_ action: WidgetMusicAction, _ symbol: String, _ title: String) -> some View {
        let primary = action == .toggle
        let size: CGFloat = large ? (primary ? 43 : 34) : (primary ? 29 : 26)
        let skip = action == .backTen || action == .forwardTen
        let filled = primary && mode == .fullColor
        let buttonInk = filled ? (finish == .graphite ? CoreFinish.gray : palette.surface) : palette.ink
        let buttonFill = filled ? (finish == .graphite ? CoreFinish.yellow : palette.ink) : palette.ink.opacity(0.09)
        return Button(intent: WidgetMusicIntent(action)) {
            Image(systemName: symbol)
                .font(.system(size: primary ? (large ? 16 : 12) : (large ? 13 : 10), weight: .semibold))
                .foregroundStyle(buttonInk)
                .frame(width: size, height: size)
                .background(skip ? .clear : buttonFill, in: Circle())
                .overlay { if !primary && !skip { Circle().strokeBorder(palette.line) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(title)
    }

    private func volumeStrip(_ sound: AudioState) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("OUTPUT").font(.system(size: 9, weight: .semibold)).tracking(0.9)
                    .foregroundStyle(palette.secondary)
                let label = sound.muted == true ? "Muted" : (sound.volume.map { "\(Measures.percent($0))%" } ?? "Volume")
                Text(label).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            Spacer(minLength: 1)
            HStack(spacing: 0) {
                volumeButton(.lower, "minus", "Lower Volume", enabled: sound.adjustable)
                volumeButton(.mute, sound.muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill",
                             sound.muted == true ? "Unmute Output" : "Mute Output", enabled: sound.muteAdjustable)
                volumeButton(.raise, "plus", "Raise Volume", enabled: sound.adjustable)
            }
            .background(palette.surface, in: Capsule())
            .overlay { Capsule().strokeBorder(palette.line) }
        }
        .padding(.top, 9)
        .overlay(alignment: .top) { Rectangle().fill(palette.line).frame(height: 1) }
    }

    private func volumeButton(_ action: WidgetSoundAction, _ symbol: String, _ title: String,
                              enabled: Bool) -> some View {
        Button(intent: WidgetSoundIntent(action)) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title).disabled(!enabled)
    }
}

struct AlbumSleeveWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: MusicWidgetKinds.sleeve, provider: InstrumentProvider(module: .music)) { entry in
            AlbumSleeveWidgetFace(entry: entry)
        }
        .configurationDisplayName("CoreWidgets Album Sleeve")
        .description("Fill the widget with your album cover, playback controls and song progress.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct AlbumSleeveWidgetFace: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    let entry: CoreEntry

    private var large: Bool { family == .systemLarge }
    private var small: Bool { family == .systemSmall }
    private var fullColor: Bool { mode == .fullColor && showsBackground }
    private var ink: Color { fullColor ? .white : .primary }
    private var playing: Bool { entry.musicPlaying == true }

    var body: some View {
        VStack(alignment: .leading, spacing: large ? 6 : 3) {
            VStack(alignment: .leading, spacing: 2) {
                if let artist = entry.musicReading?.detail, !["", "Playing", "Paused", "No track playing"].contains(artist) {
                    Text(artist).privacySensitive()
                } else {
                    Label("Music", systemImage: "music.note")
                }
                if let album = entry.musicUpdate?.album {
                    Text(album).fontWeight(.medium).foregroundStyle(ink).privacySensitive()
                }
            }
            .font(.system(size: small ? 10 : 12, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 3)
            Text(entry.musicReading?.value ?? "Connect a player")
                .font(.system(size: small ? 18 : large ? 30 : 21, weight: .bold))
                .tracking(-0.65).lineLimit(large ? 3 : 2).minimumScaleFactor(0.75)
                .privacySensitive()
            if entry.musicReading == nil {
                Text("Open CoreWidgets to choose a music source.")
                    .font(.caption).lineLimit(small ? 2 : 1)
            } else {
                if let position = entry.musicPosition {
                    MusicWidgetPlayhead(position: position, runsClock: playing && !entry.isGallery,
                                        showTimes: !small, ink: ink, secondary: ink.opacity(0.88))
                }
                HStack(spacing: small ? 4 : 9) {
                    if !small, entry.musicPosition != nil { control(.backTen, "gobackward.10", "Back 10 Seconds") }
                    control(.previous, "backward.end.fill", "Previous Track")
                    control(.toggle, playing ? "pause.fill" : "play.fill", playing ? "Pause Music" : "Play Music")
                    control(.next, "forward.end.fill", "Next Track")
                    if !small, entry.musicPosition != nil { control(.forwardTen, "goforward.10", "Forward 10 Seconds") }
                    if large, let sound = entry.sound {
                        Spacer(minLength: 0)
                        volume(.lower, "minus", "Lower Volume", sound.adjustable)
                        volume(.mute, sound.muted == true ? "speaker.slash" : "speaker.wave.1",
                               sound.muted == true ? "Unmute Output" : "Mute Output", sound.muteAdjustable)
                        volume(.raise, "plus", "Raise Volume", sound.adjustable)
                    }
                }
                .frame(maxWidth: .infinity, alignment: large ? .leading : .center)
            }
        }
        .padding(.horizontal, small ? 12 : large ? 19 : 16)
        .padding(.vertical, small ? 10 : large ? 16 : 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(ink)
        .containerBackground(for: .widget) {
            AlbumSleeveBackdrop(artwork: entry.musicArtwork)
        }
        .widgetURL(Module.music.link)
    }

    private func control(_ action: WidgetMusicAction, _ symbol: String, _ title: String) -> some View {
        Button(intent: WidgetMusicIntent(action)) {
            Image(systemName: symbol)
                .font(.system(size: action == .toggle ? (large ? 20 : 15) : (large ? 13 : 11), weight: .semibold))
                .frame(width: large ? 25 : 24, height: large ? 33 : 24)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
    }

    private func volume(_ action: WidgetSoundAction, _ symbol: String, _ title: String, _ enabled: Bool) -> some View {
        Button(intent: WidgetSoundIntent(action)) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .frame(width: 21, height: 31).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).disabled(!enabled)
    }
}

private struct MusicWidgetPlayhead: View {
    let position: WidgetPlaybackPosition
    let runsClock: Bool
    let showTimes: Bool
    let ink: Color
    let secondary: Color

    var body: some View {
        if position.elapsed.isFinite, position.duration.isFinite, position.duration > 0 {
            let elapsed = min(position.duration, max(0, position.elapsed))
            let start = position.sampledAt.addingTimeInterval(-elapsed)
            let interval = start...start.addingTimeInterval(position.duration)
            VStack(spacing: 2) {
                if showTimes {
                    HStack {
                        if runsClock { Text(timerInterval: interval, countsDown: false) }
                        else { Text(timecode(elapsed)) }
                        Spacer()
                        Text(timecode(position.duration))
                    }
                    .font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(secondary)
                }
                if runsClock {
                    ProgressView(timerInterval: interval, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        .controlSize(.small).tint(ink)
                } else {
                    GeometryReader { size in
                        ZStack(alignment: .leading) {
                            Capsule().fill(ink.opacity(0.22))
                            Capsule().fill(ink).frame(width: size.size.width * elapsed / position.duration)
                        }
                    }.frame(height: 3)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback progress")
            .accessibilityValue(Text("\(timecode(elapsed)) of \(timecode(position.duration))"))
        }
    }

    private func timecode(_ seconds: Double) -> String {
        let value = Int(min(seconds, 86_400 * 30))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
