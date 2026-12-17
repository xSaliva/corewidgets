import AppKit
import SwiftUI

struct MusicTile: View {
    @Environment(\.coreFinish) private var finish
    let services: PanelServices
    var compact = true
    var dense = false
    var graphite = false
    var studio = false
    var surface: MusicSurface? = nil
    var visible = true
    var recordController: QuickPanelController?
    var engage: () -> Void = {}

    private var appearance: MusicAppearance {
        surface.map(services.musicAppearance(for:)) ?? MusicAppearance()
    }

    var body: some View {
        Group {
            switch services.musicAccess {
            case .connected:
                player
            case .denied:
                setup(services.musicHelp,
                      button: "Automation Settings") { services.openPrivacy("Automation") }
            case .notRunning:
                setup(services.musicHelp, button: services.musicConnectionLabel, action: services.connectMusic)
            case .unavailable:
                if !services.musicSourceInstalled, services.musicSource == .spotify {
                    setup(services.musicHelp, button: "Get Spotify", action: services.openMusicDownload)
                } else {
                    setup(services.musicHelp, button: "Try Again", action: services.connectMusic)
                }
            case .notConnected, .needsConsent:
                setup(services.musicHelp, button: services.musicConnectionLabel, action: services.connectMusic)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("music-tile-content")
    }

    private var player: some View {
        let playback = services.playback
        return Group {
            if graphite { horizontalPlayer(playback) }
            else { stackedPlayer(playback) }
        }
    }

    private func stackedPlayer(_ playback: NowPlaying) -> some View {
        VStack(alignment: .leading, spacing: dense ? 5 : compact ? 8 : 14) {
            HStack(spacing: dense ? 7 : 10) {
                cover(playback.artwork)
                VStack(alignment: .leading, spacing: 3) {
                    Text(playback.title ?? "Nothing playing")
                        .font(.system(size: dense ? 11 : compact ? 13 : 22, weight: .semibold)).lineLimit(2)
                    if let artist = playback.artist {
                        Text(artist).font(.system(size: compact ? 11 : 13))
                            .foregroundStyle(Finish.secondary).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            if playback.duration != nil {
                positionControl
            } else if playback.title != nil || playback.isPlaying {
                HStack(spacing: 6) {
                    Image(systemName: playback.isLiveStream ? "dot.radiowaves.left.and.right" : "waveform")
                    Text(playback.isPlaying ? (playback.isLiveStream ? "Live Radio" : "Playing") : "Paused")
                    Spacer()
                    if appearance.showsWaveform {
                        MusicSignalView(services: services, appearance: appearance, visible: visible)
                            .frame(width: dense ? 44 : 86, height: dense ? 12 : 16)
                    }
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Finish.secondary)
                .padding(.horizontal, 8)
                .frame(height: dense ? 19 : 22)
                .background(Finish.hover, in: RoundedRectangle(cornerRadius: 6))
            }
            transport(playback)
                .frame(maxWidth: .infinity)
            if let notice = services.musicNotice {
                Text(notice).font(.caption2).foregroundStyle(Finish.secondary).lineLimit(2)
            }
            if !compact {
                Button("Disconnect \(services.musicSource.title)") { services.disconnectMusic() }
                    .buttonStyle(ControlButton())
            }
        }
    }

    private func horizontalPlayer(_ playback: NowPlaying) -> some View {
        HStack(spacing: 14) {
            cover(playback.artwork)
            VStack(alignment: .leading, spacing: 4) {
                Label("Now Playing", systemImage: Module.music.icon)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color(white: 0.67))
                Text(playback.title ?? "Nothing playing")
                    .font(.system(size: studio ? 25 : 16, weight: .semibold))
                    .tracking(-0.35)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .help(playback.title ?? "Nothing playing")
                    .layoutPriority(1)
                if let artist = playback.artist {
                    Text(artist).font(.system(size: 11))
                        .foregroundStyle(Finish.secondary).lineLimit(1)
                }
                if playback.duration != nil {
                    positionControl
                }
                HStack(spacing: 5) {
                    transport(playback)
                    Spacer(minLength: 0)
                    if playback.duration == nil, playback.title != nil || playback.isPlaying {
                        HStack(spacing: 6) {
                            Text(playback.isPlaying ? "Playing" : "Paused")
                                .font(.system(size: 10, weight: .medium))
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundStyle(Color(white: 0.68))
                            if appearance.showsWaveform {
                                MusicSignalView(services: services, appearance: appearance, visible: visible)
                                    .frame(width: 46, height: 12)
                            }
                        }
                    }
                }
                if let notice = services.musicNotice {
                    Text(notice).font(.caption2).foregroundStyle(Finish.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func transport(_ playback: NowPlaying) -> some View {
        MusicPlaybackControls(services: services, extra: appearance.showsExtraControls && !dense,
                              small: !studio, identifier: "music")
            .contextMenu { Button("Open " + services.musicSource.title, action: services.openMusicPlayer)
                Button("Copy song details", action: services.copyMusicDetails) }
    }

    private var positionControl: some View {
        PlaybackPositionControl(services: services, visible: visible, compact: compact,
                                waveWidth: appearance.showsWaveform ? (graphite ? 48 : dense ? 38 : 68) : nil,
                                appearance: appearance)
    }

    private func cover(_ data: Data?) -> some View {
        let size: CGFloat = studio ? 106 : graphite ? 89 : dense ? 38 : compact ? 50 : 78
        let width = appearance.style == .fullCover ? size * (graphite ? 1.39 : 1.5) : size
        let artwork = MusicArtworkView(data: data, appearance: appearance, width: width, height: size,
                                cornerRadius: graphite ? 7 : compact ? 9 : 13,
                                playing: services.playback.isPlaying, visible: visible)
        return Group {
            if let recordController {
                artwork.overlay { RecordHandle(controller: recordController, cover: data) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Place Live Music on This Display")
                    .accessibilityIdentifier("notch-detach-record")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { recordController.placeRecordOnDisplay() }
                    .contextMenu { Button("Place Live Music on This Display", action: recordController.placeRecordOnDisplay) }
            } else { artwork }
        }
    }

    private func setup(_ detail: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            if graphite, recordController != nil { cover(nil) }
            VStack(alignment: .leading, spacing: 10) {
                Text(detail).font(.system(size: 12)).foregroundStyle(Finish.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(button) { engage(); action() }
                    .buttonStyle(ControlButton(prominent: true))
                    .disabled(services.musicBusy)
            }
        }
    }

}

struct MusicAppearanceMenu: View {
    let services: PanelServices
    let surface: MusicSurface
    var title: String?
    var layout: Binding<DesktopMusicLayout>?
    var placeOnDesktop: (() -> Void)?
    var engage: () -> Void = {}

    var body: some View {
        Menu {
            MusicSourceMenu(services: services)
            Divider()
            if let placeOnDesktop {
                Button("Place Live Music on This Display", action: placeOnDesktop)
                Divider()
            }
            if let layout {
                Picker("Layout", selection: layout) {
                    ForEach(DesktopMusicLayout.presentations) { option in Text(option.title.proSuffix(option.needsPro)).tag(option) }
                }
                .pickerStyle(.inline)
                Divider()
            }
            if layout?.wrappedValue != .sleeve {
                Picker("Artwork", selection: binding(\.style)) {
                    ForEach(MusicArtworkStyle.allCases) { style in Text(style.title).tag(style) }
                }
                .pickerStyle(.inline)
                Toggle("Animate Artwork", isOn: binding(\.movesArtwork))
            }
            Divider()
            Toggle("Show Shuffle & Repeat", isOn: binding(\.showsExtraControls))
            Picker("Visualizer", selection: binding(\.visualization)) {
                ForEach(MusicSignalStyle.allCases) { option in Text(option.title.proSuffix(option == .spectrum)).tag(option).disabled(option == .spectrum && !MusicSpectrum.isSupported) }
            }
            if services.musicAppearance(for: surface).visualization == .spectrum {
                Text(MusicSpectrum.isSupported ? "Optional audio permission · No audio saved" : "Requires macOS 14.2 or later")
                if MusicSpectrum.isSupported && (services.spectrum.state == .unavailable || services.spectrum.state == .quiet) {
                    Button("Audio Privacy Settings") { services.openPrivacy("AudioCapture") }
                    Button("Try Spectrum Again") { services.spectrum.retry() }
                }
            }
            if services.musicAccess == .connected {
                Divider()
                Button("Open " + services.musicSource.title, action: services.openMusicPlayer)
                Button("Find Album", action: services.findMusicAlbum).disabled(services.playback.album == nil)
                Button("Copy Song Link", action: services.copyMusicLink).disabled(services.playback.trackURL == nil)
                Button("Copy Song Details", action: services.copyMusicDetails)
            }
        } label: {
            if let title {
                Label(title, systemImage: "photo.on.rectangle")
                    .font(.system(size: 11, weight: .medium))
            } else {
                Image(systemName: "photo.on.rectangle")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 24, height: 17)
            }
        }
        .foregroundStyle(.secondary)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(title ?? "Music Appearance")
        .accessibilityIdentifier("music-appearance-\(surface.rawValue)")
        .help(title ?? "Music Appearance")
    }

    private func binding<Value>(_ key: WritableKeyPath<MusicAppearance, Value>) -> Binding<Value> {
        Binding(get: {
            services.musicAppearance(for: surface)[keyPath: key]
        }, set: { value in
            engage()
            var appearance = services.musicAppearance(for: surface)
            appearance[keyPath: key] = value
            services.setMusicAppearance(appearance, for: surface)
        })
    }
}

struct MusicArtworkView: View {
    let data: Data?
    let appearance: MusicAppearance
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat
    let playing: Bool
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rotor = MusicRotor()
    @State private var coasting = false
    @State private var decodedImage: NSImage?
    @State private var coverID = 0


    private var animates: Bool { visible && playing && appearance.movesArtwork && !reduceMotion && data != nil }

    var body: some View {
        Group {
            if appearance.style == .vinyl {
                NativeMusicRecord(data: data, size: min(width, height), playing: playing, active: animates,
                                  coasts: visible && appearance.movesArtwork && !reduceMotion && data != nil)
                    .frame(width: width, height: height)
            } else {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animates && !coasting)) { timeline in
            let seconds = timeline.date.timeIntervalSinceReferenceDate
            let image = decodedImage
            if appearance.style == .vinyl {
                VinylArtwork(image: image, size: min(width, height), playing: playing, rotation: .degrees(rotor.degrees(at: seconds)))
                    .animation(reduceMotion || !appearance.movesArtwork ? nil : .easeInOut(duration: 0.24), value: playing)
                    .frame(width: width, height: height)
            } else {
                let plate = RoundedRectangle(cornerRadius: cornerRadius)
                let scale = appearance.movesArtwork ? 1 + 0.025 * (1 - cos(seconds * 0.45)) : 1
                ZStack { artwork(image).id(coverID).transition(.opacity) }
                    .frame(width: width, height: height)
                    .scaleEffect(scale)
                    .frame(width: width, height: height)
                    .clipShape(plate)
                    .overlay { plate.strokeBorder(.primary.opacity(0.12)) }
            }
        }
            }
        }
        .onChange(of: data, initial: true) { _, bytes in
            let next = bytes.flatMap(NSImage.init(data:))
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) {
                decodedImage = next
                coverID += 1
            }
        }
        .task(id: animates) {
            rotor.setPlaying(animates, at: Date().timeIntervalSinceReferenceDate)
            coasting = !animates && visible && appearance.movesArtwork && !reduceMotion
            if coasting {
                do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
                coasting = false
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func artwork(_ image: NSImage?) -> some View {
        if let image {
            Image(nsImage: image).resizable().scaledToFill()
        } else {
            Rectangle().fill(Finish.base).overlay {
                Image(systemName: "music.note").font(.system(size: min(height * 0.23, 24), weight: .medium))
                    .foregroundStyle(Finish.secondary)
            }
        }
    }
}

struct PlaybackPositionControl: View {
    let services: PanelServices
    let visible: Bool
    var compact = true
    var waveWidth: CGFloat?
    var appearance = MusicAppearance()
    @AppStorage("core-music-remaining-time") private var remainingTime = true
    @State private var scrubPosition: Double?
    @State private var editingPosition = false

    var body: some View {
        let playback = services.playback
        if let duration = playback.duration {
            TimelineView(.animation(minimumInterval: 1, paused: !visible || !playback.isPlaying || editingPosition)) { _ in
                let current = min(duration, scrubPosition ?? playback.position)
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { current }, set: { value in
                        scrubPosition = value
                        if !editingPosition { seek(to: value) }
                    }), in: 0...duration, onEditingChanged: { editing in
                        editingPosition = editing
                        if !editing, let scrubPosition { seek(to: scrubPosition) }
                    }) { Text("Playback position") }
                        .labelsHidden()
                        .tint(Finish.text)
                        .controlSize(compact ? .small : .regular)
                        .disabled(services.musicBusy)
                        .accessibilityIdentifier("music-position")
                    HStack {
                        Text(timecode(current)).accessibilityLabel("Elapsed \(timecode(current))")
                        Spacer()
                        if let waveWidth {
                            MusicSignalView(services: services, appearance: appearance, visible: visible)
                                .frame(width: waveWidth, height: 10)
                            Spacer()
                        }
                        Button { remainingTime.toggle() } label: {
                            Text(remainingTime ? "−" + timecode(duration - current) : timecode(duration))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(remainingTime ? "Remaining " + timecode(duration - current) : "Duration " + timecode(duration))
                        .help(remainingTime ? "Show track duration" : "Show time remaining")
                    }
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Finish.secondary)
                }
            }
            .onChange(of: services.musicBusy) { _, busy in
                if !busy && !editingPosition { scrubPosition = nil }
            }
            .onChange(of: playback.title) { scrubPosition = nil }
        }
    }

    private func seek(to value: Double) {
        if !services.command(.seek(value)) { scrubPosition = nil }
    }

    private func timecode(_ value: Double) -> String {
        let seconds = Int(min(86_400 * 30, max(0, value)))
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

struct PlaybackWave: View {
    let isPlaying: Bool
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MusicSignalBars(active: visible && isPlaying && !reduceMotion)
            .accessibilityHidden(true)
    }
}

struct CalendarTile: View {
    let services: PanelServices
    var compact = true
    var dense = false
    var engage: () -> Void = {}

    private var calendar: Calendar { .current }
    private var selected: Date { services.selectedDay }

    var body: some View {
        VStack(alignment: .leading, spacing: dense ? 6 : 9) {
            HStack(spacing: 6) {
                Text(selected, format: .dateTime.month(dense ? .abbreviated : .wide).year())
                    .font(.system(size: compact ? 12 : 18, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                navigation(-7, icon: "chevron.left", title: "Previous Week")
                navigation(7, icon: "chevron.right", title: "Next Week")
                if !compact {
                    Button("Today") { choose(.now) }.buttonStyle(ControlButton())
                }
            }
            week
            details
        }
        .accessibilityIdentifier("calendar-tile-content")
    }

    private var week: some View {
        let start = calendar.dateInterval(of: .weekOfYear, for: selected)?.start ?? selected
        return HStack(spacing: compact ? 2 : 5) {
            ForEach(0..<7) { offset in
                if let date = calendar.date(byAdding: .day, value: offset, to: start) {
                    let active = calendar.isDate(date, inSameDayAs: selected)
                    Button { choose(date) } label: {
                        VStack(spacing: 2) {
                            Text(date, format: .dateTime.weekday(.narrow))
                                .font(.system(size: compact ? 9 : 11))
                            Text(date, format: .dateTime.day())
                                .font(.system(size: compact ? 11 : 14, weight: .semibold)).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, compact ? 3 : 8)
                        .foregroundStyle(active ? Finish.surface : Finish.text)
                        .background(active ? Finish.text : Finish.base, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(date.formatted(.dateTime.weekday().month().day()))
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        switch services.agendaAccess {
        case .ready:
            if services.events.isEmpty {
                Text("No events").font(.system(size: 12)).foregroundStyle(Finish.secondary)
            } else {
                let transitions = services.events.filter { !$0.isAllDay }.flatMap { [$0.start.addingTimeInterval(-300), $0.start, $0.end] }
                TimelineView(.explicit(([Date.now] + transitions).sorted())) { context in
                    let now = context.date
                    let deskEvent = Calendar.current.isDate(services.selectedDay, inSameDayAs: now)
                        ? AgendaEvent.onDesk(services.events, at: now) : nil
                    let ordered = compact ? deskEvent.map { first in [first] + services.events.filter { $0.id != first.id } } ?? services.events : services.events
                    let items = compact ? Array(ordered.prefix(dense ? 1 : 2)) : ordered
                    ForEach(items) { event in
                        HStack(spacing: 6) {
                            if event.isAllDay { Text("All day") }
                            else { Text(event.start, style: .time) }
                            Text(event.title).fontWeight(.medium).lineLimit(compact ? 1 : 2)
                            Spacer(minLength: 0)
                            if let url = event.meetingURL, event.start.timeIntervalSince(now) <= 300, now < event.end {
                                Link("Join", destination: url).fontWeight(.semibold)
                                    .help("Open meeting on \(url.host ?? "")")
                                    .accessibilityLabel("Join \(event.title)")
                            }
                        }
                        .font(.system(size: compact ? 10 : 13)).foregroundStyle(Finish.text)
                    }
                    if compact && ordered.count > items.count {
                        Text("+\(ordered.count - items.count) more").font(.caption2).foregroundStyle(Finish.secondary)
                    }
                }
            }
        case .denied:
            setup("Calendar access is off.", button: "Calendar Settings") { services.openPrivacy("Calendars") }
        case .needsConsent, .unavailable:
            setup("Show events from your Mac’s calendar.", button: "Allow Calendar Access", action: services.requestAgenda)
        }
    }

    private func setup(_ detail: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(detail).font(.system(size: 12)).foregroundStyle(Finish.secondary)
            Button(button) { engage(); action() }
                .buttonStyle(ControlButton(prominent: true)).disabled(services.agendaBusy)
        }
    }

    private func choose(_ date: Date) {
        services.selectDay(date)
    }

    private func navigation(_ days: Int, icon: String, title: String) -> some View {
        Button {
            if let date = calendar.date(byAdding: .day, value: days, to: selected) { choose(date) }
        } label: {
            Image(systemName: icon).font(.system(size: 9, weight: .semibold)).frame(width: 17, height: 16)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }
}

struct FocusDesk: View {
    let model: CoreModel
    var body: some View { FocusExperienceView(model: model) }
}

struct FocusDeskButton: View {
    let model: CoreModel
    var engage: () -> Void = {}
    var idleTitle = "Start focus"
    var offersCycle = true

    var body: some View {
        if let progress = model.focusCycle.progress {
            HStack(spacing: 8) {
                if progress.stage == .rest { Image(systemName: "cup.and.saucer").help("Break") }
                if let end = progress.deadline, let start = progress.segmentStart {
                    Text(timerInterval: start...end, countsDown: true, showsHours: false)
                        .monospacedDigit().frame(minWidth: 43).accessibilityLabel("Focus time remaining")
                } else { Text(FocusExperienceView.time(progress.remaining)).monospacedDigit().help(progress.waiting ? "Ready" : "Paused") }
                Button {
                    engage()
                    if progress.deadline == nil { model.focusCycle.resume() } else { model.focusCycle.pause() }
                } label: { Image(systemName: progress.deadline == nil ? "play.fill" : "pause.fill") }
                    .buttonStyle(ControlButton(small: true)).accessibilityLabel(progress.deadline == nil ? "Resume focus" : "Pause focus")
                    .accessibilityIdentifier("focus-pause-resume")
                Button { engage(); model.endFocus() } label: { Image(systemName: "stop.fill") }
                    .buttonStyle(ControlButton(small: true)).help("End focus timer")
                    .accessibilityLabel("End focus timer").accessibilityIdentifier("focus-end")
            }
        } else {
            Menu {
                if let event = AgendaEvent.onDesk(model.services.workAgenda, at: .now), event.start > .now {
                    Button("Until \(event.title) · \(event.start.formatted(date: .omitted, time: .shortened))") {
                        engage()
                        model.startFocus(until: event.start)
                    }
                    Divider()
                }
                if offersCycle {
                    Button("Focus cycle") { engage(); _ = model.focusCycle.startCycle() }
                    Divider()
                }
                ForEach([15, 25, 50], id: \.self) { minutes in
                    Button("\(minutes) minutes") { engage(); model.startFocus(minutes) }
                }
            } label: { Label(idleTitle, systemImage: "timer") }
            .menuStyle(.borderlessButton).fixedSize().accessibilityIdentifier("focus-start")
        }
    }
}

/// The whole month at a glance, today marked. Needs no calendar access.
struct MonthTile: View {
    var compact = true
    var dense = false
    @Environment(\.coreFinish) private var finish

    var body: some View {
        TimelineView(.everyMinute) { context in
            let grid = MonthGrid(containing: context.date)
            let cell: CGFloat = compact ? (dense ? 15 : 19) : 34
            VStack(alignment: .leading, spacing: compact ? 3 : 8) {
                Text(grid.month, format: .dateTime.month(.wide).year())
                    .font(.system(size: compact ? 11 : 18, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(Finish.secondary)
                Grid(horizontalSpacing: compact ? 1 : 6, verticalSpacing: compact ? 1 : 6) {
                    GridRow {
                        ForEach(Array(grid.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                            Text(symbol).font(.system(size: compact ? 8 : 12, weight: .medium))
                                .foregroundStyle(Finish.secondary).frame(width: cell)
                        }
                    }
                    ForEach(Array(grid.weeks.enumerated()), id: \.offset) { _, week in
                        GridRow {
                            ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                                dayCell(day, today: context.date, size: cell)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(context.date.formatted(date: .complete, time: .omitted))
        }
        .accessibilityIdentifier("month-tile-content")
    }

    @ViewBuilder
    private func dayCell(_ day: Date?, today: Date, size: CGFloat) -> some View {
        if let day {
            let isToday = Calendar.current.isDate(day, inSameDayAs: today)
            let past = day < Calendar.current.startOfDay(for: today)
            Text(day, format: .dateTime.day())
                .font(.system(size: compact ? (dense ? 8.5 : 10) : 15, weight: isToday ? .bold : .medium)).monospacedDigit()
                .foregroundStyle(isToday ? finish.activeInk : past ? Finish.secondary.opacity(0.75) : Finish.text)
                .frame(width: size, height: size * (compact ? 0.82 : 0.9))
                .background { if isToday { Circle().fill(finish.activeFill).frame(width: size * 0.92, height: size * 0.92) } }
        } else {
            Color.clear.frame(width: size, height: size * (compact ? 0.82 : 0.9))
        }
    }
}

/// A dot for every day of the month: the days gone are lit, the rest wait. With the year's progress below.
struct DaysLeftTile: View {
    var compact = true
    var dense = false
    @Environment(\.coreFinish) private var finish

    var body: some View {
        TimelineView(.everyMinute) { context in
            let days = DaysProgress(on: context.date)
            let dot: CGFloat = compact ? (dense ? 13 : 15) : 22
            let columns = Array(repeating: GridItem(.fixed(dot), spacing: compact ? 6 : 9), count: 7)
            VStack(alignment: .leading, spacing: compact ? 6 : 14) {
                LazyVGrid(columns: columns, alignment: .center, spacing: compact ? 5 : 9) {
                    ForEach(1...days.daysInMonth, id: \.self) { day in
                        Circle()
                            .fill(day < days.dayOfMonth ? Finish.text : day == days.dayOfMonth ? finish.activeFill : Finish.secondary.opacity(0.28))
                            .frame(width: dot, height: dot)
                    }
                }
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline) {
                    Text(context.date, format: .dateTime.month(.wide))
                    Spacer(minLength: 4)
                    Text(days.monthLeft == 1 ? "1 day left" : "\(days.monthLeft) days left").monospacedDigit()
                }
                .font(.system(size: compact ? 10 : 15, weight: .semibold, design: .monospaced))
                .foregroundStyle(Finish.secondary).lineLimit(1)
                if !dense {
                    Capsule().fill(Finish.secondary.opacity(0.25)).frame(height: compact ? 3 : 5)
                        .overlay(alignment: .leading) {
                            GeometryReader { proxy in
                                Capsule().fill(finish.activeFill).frame(width: proxy.size.width * days.yearFraction)
                            }
                        }
                        .accessibilityHidden(true)
                    Text("\(Int((days.yearFraction * 100).rounded()))% of \(context.date.formatted(.dateTime.year()))")
                        .font(.system(size: compact ? 9 : 13)).foregroundStyle(Finish.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(days.monthLeft) days left this month, \(Int((days.yearFraction * 100).rounded())) percent of the year")
        }
        .accessibilityIdentifier("days-tile-content")
    }
}
