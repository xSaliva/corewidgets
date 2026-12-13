import AppKit
import SwiftUI

struct MusicPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

struct MusicPlaybackControls: View {
    @Environment(\.coreFinish) private var finish
    let services: PanelServices
    var extra = false
    var small = false
    var identifier = "music"

    var body: some View {
        let playback = services.playback
        HStack(spacing: small ? 8 : 16) {
            if extra, let shuffle = playback.shuffle {
                Button { services.command(.shuffle(!shuffle)) } label: {
                    Image(systemName: "shuffle").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(shuffle ? finish.accent : Finish.secondary)
                        .frame(width: 26, height: 32).contentShape(Rectangle())
                }.buttonStyle(MusicPressStyle()).help(shuffle ? "Turn shuffle off" : "Turn shuffle on")
                    .accessibilityLabel(shuffle ? "Shuffle on" : "Shuffle off")
                    .accessibilityIdentifier(identifier + "-shuffle")
            }
            control("backward.end.fill", action: .previous, name: "Previous Track", key: "previous")
            control(playback.isPlaying ? "pause.fill" : "play.fill", action: .toggle,
                    name: playback.isPlaying ? "Pause Music" : "Play Music", key: "toggle", primary: true)
            control("forward.end.fill", action: .next, name: "Next Track", key: "next")
            if extra, let mode = playback.repeatMode {
                let next: MusicRepeatMode = services.musicSource == .spotify ? (mode == .off ? .all : .off) : mode.next
                Button { services.command(.repeatMode(next)) } label: {
                    Image(systemName: mode == .one ? "repeat.1" : "repeat")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(mode == .off ? Finish.secondary : finish.accent)
                        .frame(width: 26, height: 32).contentShape(Rectangle())
                }.buttonStyle(MusicPressStyle()).help(mode.title + " · Set " + next.title.lowercased())
                    .accessibilityLabel(mode.title).accessibilityIdentifier(identifier + "-repeat")
            }
        }
        .disabled(services.musicBusy)
        .accessibilityElement(children: .contain)
    }
    private func control(_ icon: String, action: PlaybackAction, name: String, key: String, primary: Bool = false) -> some View {
        let size: CGFloat = primary ? (small ? 36 : 50) : (small ? 28 : 36)
        return Button { services.command(action) } label: {
            Image(systemName: icon).font(.system(size: primary ? (small ? 13 : 18) : 12, weight: .semibold))
                .foregroundStyle(primary ? finish.activeInk : Finish.text)
                .frame(width: size, height: size)
                .background(primary ? finish.activeFill : Finish.hover, in: Circle())
                .overlay { Circle().strokeBorder(.primary.opacity(primary ? 0.03 : 0.1)) }
        }.buttonStyle(MusicPressStyle()).accessibilityLabel(name).help(name)
            .accessibilityIdentifier(identifier + "-" + key)
    }
}

struct MusicActionMenu: View {
    let services: PanelServices
    var body: some View {
        Menu {
            Button("Open " + services.musicSource.title, action: services.openMusicPlayer)
            if services.playback.album != nil {
                Button("Find album in " + services.musicSource.title, action: services.findMusicAlbum)
            }
            if services.playback.duration != nil {
                Divider()
                Button("Back 10 seconds") { services.commandMusic(.backTen) }.disabled(services.musicBusy)
                Button("Forward 10 seconds") { services.commandMusic(.forwardTen) }.disabled(services.musicBusy)
            }
            Divider()
            Button("Copy song link", action: services.copyMusicLink)
                .disabled(services.playback.trackURL == nil)
            Button("Copy song details", action: services.copyMusicDetails)
                .disabled(services.playback.title == nil)
            if services.playback.trackURL == nil {
                Text("This player hasn’t provided a shareable song link.")
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Song actions").accessibilityIdentifier("music-song-actions")
    }
}

struct MusicSignalView: View {
    let services: PanelServices
    let appearance: MusicAppearance
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var consumer = UUID()
    private var captures: Bool { visible && services.playback.isPlaying && services.musicAccess == .connected && appearance.visualization == .spectrum }

    var body: some View {
        Group {
            switch appearance.visualization {
            case .off: EmptyView()
            case .motion:
                PlaybackWave(isPlaying: services.playback.isPlaying, visible: visible)
                    .help("Playback motion · an animation, not an audio measurement")
            case .spectrum:
                MusicSignalBars(active: captures && !reduceMotion, levels: services.spectrum.levels)
                    .help(services.spectrum.explanation)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(appearance.visualization == .spectrum ? services.spectrum.explanation : "Playback motion")
        .onChange(of: captures, initial: true) { _, active in services.spectrum.observe(consumer, active: active && !reduceMotion, source: services.musicSource) }
        .onChange(of: services.musicSource) { services.spectrum.observe(consumer, active: captures && !reduceMotion, source: services.musicSource) }
        .onChange(of: reduceMotion) { services.spectrum.observe(consumer, active: captures && !reduceMotion, source: services.musicSource) }
        .onDisappear { services.spectrum.observe(consumer, active: false, source: services.musicSource) }
    }
}

struct MusicPersonalization: View {
    @Environment(\.coreFinish) private var finish
    let services: PanelServices
    let player: DesktopMusicController
    var onEdit: () -> Void = {}
    @State private var surface = MusicSurface.desktop
    @State private var advanced = false

    private var appearance: MusicAppearance { services.musicAppearance(for: surface) }
    private func binding<Value>(_ key: WritableKeyPath<MusicAppearance, Value>) -> Binding<Value> {
        Binding(get: { appearance[keyPath: key] }, set: { value in
            onEdit()
            var updated = appearance; updated[keyPath: key] = value
            services.setMusicAppearance(updated, for: surface)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Make room for music").font(.system(size: 21, weight: .semibold)).tracking(-0.6)
                    Text("One player. Your kind of desk.").font(.system(size: 12)).foregroundStyle(Finish.secondary)
                }
                Spacer()
                HStack(spacing: 2) {
                    ForEach([MusicSurface.desktop, .notch], id: \.self) { option in
                        Button { surface = option } label: {
                            Text(option == .desktop ? "Desktop" : "Notch")
                                .font(.system(size: 12, weight: .medium)).frame(width: 70, height: 26)
                                .foregroundStyle(surface == option ? finish.activeInk : Finish.secondary)
                                .background(surface == option ? finish.activeFill : .clear, in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(MusicPressStyle())
                            .accessibilityAddTraits(surface == option ? .isSelected : [])
                            .accessibilityIdentifier("music-customize-" + option.rawValue)
                    }
                }.padding(3).background(Finish.hover, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("music-customize-surface")
            }
            if surface == .desktop {
                HStack(spacing: 10) {
                    ForEach(DesktopMusicLayout.presentations) { layout in
                        Button { onEdit(); player.setLayout(layout) } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                MusicPresentationPreview(services: services, layout: layout)
                                    .frame(height: 91).clipped()
                                HStack {
                                    Text(layout.title).font(.system(size: 13, weight: .semibold))
                                    if layout.needsPro { ProBadge() }
                                    Spacer()
                                    if player.layout == layout { Image(systemName: "checkmark.circle.fill").foregroundStyle(finish.accent) }
                                }
                            }.padding(11).frame(maxWidth: .infinity)
                                .background(Finish.surface, in: RoundedRectangle(cornerRadius: 13))
                                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(player.layout == layout ? finish.accent.opacity(0.85) : Finish.line, lineWidth: player.layout == layout ? 1.5 : 1) }
                                .contentShape(RoundedRectangle(cornerRadius: 13))
                        }.buttonStyle(MusicPressStyle()).accessibilityIdentifier("music-style-" + layout.rawValue)
                    }
                }
                HStack {
                    Text(player.layout.detail).font(.system(size: 12)).foregroundStyle(Finish.secondary)
                    Spacer()
                    Toggle("Show on desktop", isOn: Binding(get: { player.enabled }, set: { onEdit(); player.setEnabled($0) }))
                        .toggleStyle(.switch).controlSize(.small).fixedSize()
                        .accessibilityIdentifier("music-show-on-desktop")
                }
            } else {
                Text("Music stays slim and horizontal in the notch. Personalize its artwork and controls here.")
                    .font(.system(size: 12)).foregroundStyle(Finish.secondary)
            }
            VStack(alignment: .leading, spacing: 0) {
                Button { advanced.toggle() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: advanced ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).frame(width: 12)
                        Text("Fine-tune").font(.system(size: 12, weight: .medium))
                        Spacer()
                        Text(advanced ? "Hide options" : "Artwork, motion & controls").font(.system(size: 10)).foregroundStyle(Finish.secondary)
                    }.padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 36)
                        .background(Finish.hover, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(advanced ? "Expanded" : "Collapsed").accessibilityIdentifier("music-fine-tune")
                if advanced {
                VStack(alignment: .leading, spacing: 13) {
                    if surface == .desktop {
                        HStack {
                            Text("Size").font(.system(size: 12))
                            Slider(value: Binding(get: { player.scale }, set: { onEdit(); player.setScale($0) }), in: 0.8...1.2, step: 0.05)
                                .frame(maxWidth: 190).accessibilityIdentifier("music-player-size")
                            Text(player.scale, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 40)
                        }
                    }
                    if surface == .notch || player.layout != .sleeve {
                        Picker("Artwork", selection: binding(\.style)) {
                            ForEach(MusicArtworkStyle.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented).frame(maxWidth: 360)
                        Toggle("Moving artwork", isOn: binding(\.movesArtwork))
                    }
                    Toggle("Show shuffle & repeat", isOn: binding(\.showsExtraControls))
                    Picker("Visualizer", selection: binding(\.visualization)) {
                        ForEach(MusicSignalStyle.allCases) { Text($0.title.proSuffix($0 == .spectrum)).tag($0).disabled($0 == .spectrum && !MusicSpectrum.isSupported) }
                    }.accessibilityIdentifier("music-visualizer")
                    if appearance.visualization == .spectrum {
                        Text("Requires macOS 14.2+ and optional System Audio Recording permission. Measures only your selected player; no audio is recorded or saved. macOS widgets show a still indicator.")
                            .font(.caption).foregroundStyle(Finish.secondary).fixedSize(horizontal: false, vertical: true)
                        if MusicSpectrum.isSupported && (services.spectrum.state == .unavailable || services.spectrum.state == .quiet) {
                            HStack {
                                Button("Audio privacy settings") { services.openPrivacy("AudioCapture") }.buttonStyle(ControlButton(small: true))
                                Button("Try spectrum again") { services.spectrum.retry() }.buttonStyle(ControlButton(small: true))
                            }
                        }
                    } else if appearance.visualization == .motion {
                        Text("A gentle playback animation. Choose Audio spectrum for movement measured from the music.")
                            .font(.caption).foregroundStyle(Finish.secondary)
                    }
                }.padding(.top, 14)
                }
            }.font(.system(size: 12))
        }
    }
}

struct MusicPresentationPreview: View {
    let services: PanelServices
    let layout: DesktopMusicLayout
    @Environment(\.coreFinish) private var finish
    private var playback: NowPlaying { services.playback }
    private var title: String { playback.title ?? "Your next favorite" }
    var body: some View {
        Group {
            if layout == .sleeve {
                ZStack(alignment: .bottomLeading) {
                    AlbumSleeveBackdrop(artwork: playback.artwork)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        HStack(spacing: 12) { Image(systemName: "backward.end.fill"); Image(systemName: "play.fill"); Image(systemName: "forward.end.fill") }.font(.system(size: 9))
                    }.foregroundStyle(.white).padding(10)
                }.frame(maxWidth: 118).clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                HStack(spacing: 7) {
                    VinylArtwork(image: playback.artwork.flatMap(NSImage.init(data:)), size: layout == .horizontal ? 50 : 37, playing: false)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.system(size: 9, weight: .semibold)).lineLimit(2)
                        HStack(spacing: 8) { Image(systemName: "backward.end.fill"); Image(systemName: "play.circle.fill").foregroundStyle(finish.signal); Image(systemName: "forward.end.fill") }.font(.system(size: 10))
                    }
                    if layout == .horizontal {
                        Circle().stroke(.white.opacity(0.5), lineWidth: 1).frame(width: 28, height: 28).overlay { Image(systemName: "speaker.wave.2").font(.system(size: 9)) }
                    }
                }.padding(9).frame(maxWidth: .infinity).frame(height: layout == .horizontal ? 69 : 57)
                    .foregroundStyle(.white).background(GraphitePanelSurface(radius: 10))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityHidden(true)
    }
}
