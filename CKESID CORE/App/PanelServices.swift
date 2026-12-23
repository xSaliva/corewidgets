import AppKit
import EventKit
import Foundation
import SwiftUI
import WidgetKit

private struct MusicSourceSelection: Codable, Equatable {
    var source: MusicSource
    var enabled: Bool
}

struct MusicSourceMenu: View {
    let services: PanelServices
    var body: some View {
        Picker("Music source", selection: Binding(get: { services.musicSource }, set: services.selectMusicSource)) {
            ForEach(MusicSource.allCases) { source in Text(source.title).tag(source) }
        }
        .accessibilityIdentifier("music-source")
    }
}

struct MusicSourcePicker: View {
    let services: PanelServices
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MusicSourceMenu(services: services).pickerStyle(.menu).fixedSize()
            if services.musicSource == .spotify {
                Text(services.musicSourceInstalled
                     ? "Controls the Spotify desktop app. Covers are loaded from Spotify."
                     : "Install Spotify for Mac to connect this player.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

enum AgendaAccess: Equatable, Sendable {
    case needsConsent, denied, ready, unavailable
}

private actor CalendarLink {
    private lazy var store = EKEventStore()

    func request() async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            store.requestFullAccessToEvents { granted, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: granted) }
            }
        }
    }

    private lazy var linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    func read(day: Date, today: Date) -> (AgendaAccess, [AgendaEvent], [AgendaEvent]?) {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined: return (.needsConsent, [], nil)
        case .denied, .restricted, .writeOnly: return (.denied, [], nil)
        case .fullAccess: break
        @unknown default: return (.unavailable, [], nil)
        }
        let selected = records(on: day)
        let todayEvents = Calendar.current.isDate(day, inSameDayAs: today) ? selected : records(on: today)
        return (.ready, selected, todayEvents)
    }

    private func records(on day: Date) -> [AgendaEvent] {
        events(on: day).sorted {
            if $0.isAllDay != $1.isAllDay { return $0.isAllDay }
            return $0.startDate < $1.startDate
        }.enumerated().map { index, event in
            let participates = event.status != .canceled && event.attendees?.contains(where: {
                $0.isCurrentUser && $0.participantStatus == .declined
            }) != true
            return AgendaEvent(id: "\(index)-\(event.eventIdentifier ?? "")", title: event.title ?? "Untitled event",
                        start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                        meetingURL: event.isAllDay || !participates ? nil : conferencingURL(for: event),
                        participates: participates)
        }
    }

    private func conferencingURL(for event: EKEvent) -> URL? {
        if let url = event.url.flatMap(AgendaEvent.meetingLink) { return url }
        for text in [event.location, event.notes].compactMap({ $0 }) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            let matches = linkDetector?.matches(in: text, range: range) ?? []
            if let link = matches.compactMap({ $0.url.flatMap(AgendaEvent.meetingLink) }).first {
                return link
            }
        }
        return nil
    }

    private func events(on day: Date) -> [EKEvent] {
        let calendar = Calendar.current
        guard let range = calendar.dateInterval(of: .day, for: day) else { return [] }
        let query = store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
        return store.events(matching: query)
    }
}

@MainActor @Observable
final class PanelServices {
    let spectrum = MusicSpectrum()
    private(set) var notchMusicAppearance = MusicAppearance.load(for: .notch)
    private(set) var desktopMusicAppearance = DesktopMusicStore.read(.artwork, as: MusicAppearance.self) ?? MusicAppearance()
    private(set) var musicSource: MusicSource = DesktopMusicStore.read(.musicSourceSelection, as: MusicSourceSelection.self)?.source ?? .appleMusic
    private(set) var musicAccess: MusicAccess = .notConnected
    private(set) var playback = NowPlaying()
    private(set) var musicBusy = false
    private(set) var musicNotice: String?
    private(set) var agendaAccess: AgendaAccess = .needsConsent
    private(set) var events: [AgendaEvent] = []
    private(set) var selectedDay = Calendar.current.startOfDay(for: .now)
    private(set) var agendaBusy = false
    private(set) var workAgenda: [AgendaEvent] = []
    private(set) var todayCount: Int?
    private(set) var todayDate: Date?
    var onPlaybackChange: (@MainActor (Bool) -> Void)?
    var onTrackChange: (@MainActor (NowPlaying) -> Void)?
    /// Called after every calendar reading.
    @ObservationIgnored var onAgendaChange: (@MainActor () -> Void)?
    @ObservationIgnored private var externalRefresh: Task<Void, Never>?
    var onWidgetChange: (@MainActor () -> Void)?

    func musicAppearance(for surface: MusicSurface) -> MusicAppearance {
        var appearance = switch surface {
        case .notch: notchMusicAppearance
        case .desktop: desktopMusicAppearance
        }
        // After a trial the saved choice is kept; the free motion visualizer stands in for the spectrum.
        if appearance.visualization == .spectrum, !ProStore.shared.isPro { appearance.visualization = .motion }
        return appearance
    }

    func setMusicAppearance(_ appearance: MusicAppearance, for surface: MusicSurface) {
        guard appearance != musicAppearance(for: surface) else { return }
        if appearance.visualization == .spectrum, musicAppearance(for: surface).visualization != .spectrum,
           !ProGate.allows(.spectrum) { return }
        switch surface {
        case .notch:
            notchMusicAppearance = appearance
            appearance.save(for: .notch)
        case .desktop:
            if DesktopMusicStore.write(appearance, for: .artwork) { desktopMusicAppearance = appearance }
        }
    }

    func reloadDesktopMusicAppearance() {
        let appearance: MusicAppearance = DesktopMusicStore.read(.artwork) ?? MusicAppearance()
        if desktopMusicAppearance != appearance { desktopMusicAppearance = appearance }
        reloadMusicSourceSelection()
    }

    @ObservationIgnored private let music = MusicLink()
    @ObservationIgnored private let calendar = CalendarLink()
    @ObservationIgnored private var musicEnabled = DesktopMusicStore.read(.musicSourceSelection, as: MusicSourceSelection.self)?.enabled
        ?? UserDefaults.standard.object(forKey: "core-music-enabled") as? Bool ?? DesktopMusicStore.isPlayer
    @ObservationIgnored private var connectionRevision = 0
    @ObservationIgnored private var coverTask: Task<Void, Never>?
    @ObservationIgnored private var requestedCover: URL?
    @ObservationIgnored private var cachedCover: Data?
    @ObservationIgnored private var coverAttempt = Date.distantPast
    @ObservationIgnored private var musicTask: Task<Void, Never>?
    @ObservationIgnored private var agendaTask: Task<Void, Never>?
    @ObservationIgnored private var lastMusicRefresh = Date.distantPast
    @ObservationIgnored private var lastMusicWidgetSnapshot: WidgetMusicSnapshot?
    @ObservationIgnored private var lastAgendaRefresh = Date.distantPast

    var musicReading: InstrumentReading? {
        guard musicAccess == .connected else { return nil }
        return .init(value: playback.title ?? musicSource.title,
                     detail: playback.artist ?? (playback.isPlaying ? "Playing" : "No track playing"),
                     fraction: nil, notes: [])
    }

    var musicPlaying: Bool? { musicAccess == .connected ? playback.isPlaying : nil }
    var musicPosition: WidgetPlaybackPosition? {
        guard musicAccess == .connected, let length = playback.duration else { return nil }
        return .init(sampledAt: .now, elapsed: playback.position, duration: length)
    }

    var musicArtwork: Data? {
        guard musicAccess == .connected, let artwork = playback.artwork, artwork.count <= 128 * 1024 else { return nil }
        return artwork
    }

    var calendarReading: InstrumentReading? {
        todayCount.map { count in
            .init(value: count == 1 ? "1 event" : "\(count) events", detail: "Today", fraction: nil, notes: [])
        }
    }

    private var musicPID: Int32? {
        NSRunningApplication.runningApplications(withBundleIdentifier: musicSource.bundleIdentifier).first?.processIdentifier
    }

    var musicSourceInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: musicSource.bundleIdentifier) != nil }

    var musicConnectionLabel: String {
        musicAccess == .notRunning ? "Open " + musicSource.applicationName : "Connect " + musicSource.applicationName
    }

    var musicHelp: String {
        if !musicSourceInstalled { return "Install " + musicSource.title + " for Mac to connect this player." }
        switch musicAccess {
        case .denied:
            let controller = DesktopMusicStore.isPlayer ? "CoreWidgets Live Music" : "CoreWidgets"
            return "Allow " + controller + " to control " + musicSource.title + " in System Settings → Privacy & Security → Automation."
        case .notRunning: return "Open " + musicSource.applicationName + " to connect its playback controls."
        case .unavailable: return musicSource.title + " is not responding."
        default: return "Show the current track and control playback in " + musicSource.title + "."
        }
    }

    func selectMusicSource(_ source: MusicSource) {
        guard source != musicSource else { return }
        guard saveSelection(MusicSourceSelection(source: source, enabled: true)) else { return }
        connectMusic()
    }

    private func reloadMusicSourceSelection() {
        if let selection: MusicSourceSelection = DesktopMusicStore.read(.musicSourceSelection) {
            if applySelection(selection), selection.enabled { refreshMusic(force: true) }
        }
    }

    private func saveSelection(_ selection: MusicSourceSelection) -> Bool {
        guard DesktopMusicStore.write(selection, for: .musicSourceSelection) else {
            musicNotice = "The music source could not be saved."
            return false
        }
        _ = applySelection(selection)
        return true
    }

    private func applySelection(_ selection: MusicSourceSelection) -> Bool {
        guard selection.source != musicSource || selection.enabled != musicEnabled else { return false }
        connectionRevision += 1
        musicTask?.cancel()
        externalRefresh?.cancel()
        musicTask = nil
        externalRefresh = nil
        musicBusy = false
        musicNotice = nil
        musicEnabled = selection.enabled
        musicSource = selection.source
        lastMusicRefresh = .distantPast
        updateMusic(.notConnected, playback: NowPlaying(), publish: false)
        // A second process may already have published the newly selected player.
        if !selection.enabled || WidgetMusicSnapshot.read()?.sourceIdentifier != musicSource.rawValue {
            updateMusicWidget(.init(reading: nil, playing: nil, position: nil, artwork: nil, sourceIdentifier: musicSource.rawValue))
        }
        return true
    }

    func connectMusic() {
        guard !musicBusy else { return }
        let selection = MusicSourceSelection(source: musicSource, enabled: true)
        if !musicEnabled || DesktopMusicStore.read(.musicSourceSelection, as: MusicSourceSelection.self) != selection {
            guard saveSelection(selection) else { return }
        }
        NSApp.activate()
        guard let pid = musicPID else {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: musicSource.bundleIdentifier) else {
                updateMusic(.unavailable, playback: NowPlaying())
                return
            }
            musicBusy = true
            let revision = connectionRevision
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] app, _ in
                let pid = app?.processIdentifier
                Task { @MainActor in
                    guard let self, self.connectionRevision == revision else { return }
                    self.musicBusy = false
                    if let pid { self.connect(to: pid) } else { self.updateMusic(.unavailable, playback: NowPlaying()) }
                }
            }
            return
        }
        connect(to: pid)
    }

    private func connect(to pid: Int32) {
        musicTask?.cancel()
        musicTask = nil
        refreshMusic(force: true, ask: true, pid: pid)
    }

    func disconnectMusic() {
        _ = saveSelection(.init(source: musicSource, enabled: false))
    }

    func refresh() {
        refreshConnectedMusic()
        refreshAgenda()
    }

    func musicChangedExternally() {
        guard musicEnabled, externalRefresh == nil else { return }
        externalRefresh = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self else { return }
            while musicEnabled && musicTask != nil {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
            externalRefresh = nil
            if musicEnabled { refreshMusic(force: true) }
        }
    }

    func refreshConnectedMusic() {
        if musicEnabled { refreshMusic() }
    }

    private func refreshMusic(force: Bool = false, ask: Bool = false, pid: Int32? = nil) {
        guard musicTask == nil, force || Date().timeIntervalSince(lastMusicRefresh) >= 2.5 else { return }
        lastMusicRefresh = .now
        let source = musicSource
        guard let pid = pid ?? musicPID else {
            updateMusic(musicSourceInstalled ? .notRunning : .unavailable, playback: NowPlaying())
            return
        }
        if ask { musicBusy = true }
        musicTask = Task { [weak self] in
            guard let self else { return }
            let permission = await music.authorize(pid, ask: ask)
            let result = permission == .connected ? (try? await music.read(pid, source: source)) : nil
            guard !Task.isCancelled else { return }
            musicBusy = false
            musicTask = nil
            updateMusic(permission == .connected && result == nil ? .unavailable : permission,
                        playback: result ?? NowPlaying())
        }
    }

    @discardableResult
    func command(_ action: PlaybackAction) -> Bool {
        guard musicAccess == .connected, let pid = musicPID, !musicBusy else { return false }
        musicTask?.cancel()
        musicBusy = true
        musicNotice = nil
        let previous = playback
        let source = musicSource
        musicTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await music.perform(action, pid: pid, source: source)
                try await Task.sleep(for: .milliseconds(180))
                var updated = try await music.read(pid, source: source)
                let deadline = ContinuousClock.now.advanced(by: .seconds(2))
                while !playbackResponded(to: action, previous: previous, updated: updated),
                      ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(180))
                    updated = try await music.read(pid, source: source)
                }
                guard !Task.isCancelled else { return }
                updateMusic(.connected, playback: updated)
            } catch {
                guard !Task.isCancelled else { return }
                musicNotice = source.title + " did not accept that command."
            }
            musicBusy = false
            musicTask = nil
        }
        return true
    }

    func commandFromWidget(_ action: WidgetMusicAction) async throws {
        if musicBusy { await musicTask?.value }
        reloadMusicSourceSelection()
        guard musicEnabled else { throw CoreError("Connect " + musicSource.title + " in CoreWidgets once.") }
        guard musicPID != nil else {
            updateMusic(musicSourceInstalled ? .notRunning : .unavailable, playback: NowPlaying())
            throw CoreError(musicHelp)
        }
        refreshMusic(force: true)
        await musicTask?.value
        if (action == .backTen || action == .forwardTen), playback.duration == nil {
            throw CoreError("This stream does not support seeking.")
        }
        guard commandMusic(action), let task = musicTask else {
            throw CoreError("Check the Music connection in CoreWidgets.")
        }
        await task.value
        if let musicNotice { throw CoreError(musicNotice) }
    }

    @discardableResult
    func commandMusic(_ action: WidgetMusicAction) -> Bool {
        switch action {
        case .previous: return command(.previous)
        case .toggle: return command(.toggle)
        case .next: return command(.next)
        case .backTen, .forwardTen:
            guard let duration = playback.duration else { return false }
            let step = action == .forwardTen ? 10.0 : -10.0
            return command(.seek(min(duration, max(0, playback.position + step))))
        }
    }

    private func playbackResponded(to action: PlaybackAction, previous: NowPlaying, updated: NowPlaying) -> Bool {
        switch action {
        case .toggle:
            updated.isPlaying != previous.isPlaying
        case .next, .previous:
            // A live stream can legitimately have no adjacent track.
            previous.duration == nil || updated.title != previous.title || updated.artist != previous.artist
                || updated.elapsed < previous.elapsed
        case .seek:
            true
        case .shuffle(let enabled): updated.shuffle == enabled
        case .repeatMode(let mode): updated.repeatMode == mode
        }
    }

    func copyMusicLink() {
        guard let url = playback.trackURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }

    func copyMusicDetails() {
        let text = [playback.title, playback.artist].compactMap { $0 }.joined(separator: " — ")
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func findMusicAlbum() {
        guard let url = MusicTrackLink.albumSearch(album: playback.album, artist: playback.artist, source: musicSource) else { return }
        NSWorkspace.shared.open(url)
    }

    func openMusicPlayer() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: musicSource.bundleIdentifier) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func openMusicDownload() {
        guard musicSource == .spotify, let url = URL(string: "https://www.spotify.com/download/mac/") else { return }
        NSWorkspace.shared.open(url)
    }

    private func updateMusic(_ access: MusicAccess, playback sample: NowPlaying, publish: Bool = true) {
        var newPlayback = sample
        if newPlayback.coverURL != requestedCover {
            coverTask?.cancel()
            coverTask = nil
            requestedCover = newPlayback.coverURL
            cachedCover = nil
            coverAttempt = .distantPast
        }
        if let url = requestedCover {
            newPlayback.artwork = cachedCover
            if cachedCover == nil, coverTask == nil, Date.now.timeIntervalSince(coverAttempt) > 60 {
                coverAttempt = .now
                coverTask = Task { [weak self] in
                    let cover = try? await SpotifyArtwork.load(url)
                    guard !Task.isCancelled, let self, requestedCover == url else { return }
                    coverTask = nil
                    if let cover {
                        cachedCover = cover
                        updateMusic(musicAccess, playback: playback)
                    }
                }
            }
        }
        let oldAccess = musicAccess
        let previous = musicReading
        let wasPlaying = musicPlaying
        let oldArtwork = musicArtwork
        if musicAccess != access { musicAccess = access }
        let changedTrack = playback.title != newPlayback.title || playback.artist != newPlayback.artist
        if playback != newPlayback { playback = newPlayback }
        // A relaunched Music process can report the same state as its predecessor.
        // Desk Pet coalesces repeated samples after reconciling its own state.
        onPlaybackChange?(musicPlaying == true)
        if changedTrack, access == .connected { onTrackChange?(newPlayback) }
        let disconnected = access == .notConnected && oldAccess == .connected
            && NSRunningApplication.runningApplications(withBundleIdentifier: DesktopMusicStore.playerIdentifier).isEmpty
        if publish && (access == .connected || access == .notRunning || disconnected || (access == .unavailable && !musicSourceInstalled)) {
            let current = WidgetMusicSnapshot(reading: musicReading, playing: musicPlaying,
                                              position: musicPosition, artwork: musicArtwork, sourceIdentifier: musicSource.rawValue,
                                              album: access == .connected ? newPlayback.album : nil)
            updateMusicWidget(current)
        }
        if previous != musicReading || wasPlaying != musicPlaying || oldArtwork != musicArtwork { onWidgetChange?() }
    }

    private func updateMusicWidget(_ snapshot: WidgetMusicSnapshot) {
        let now = Date()
        guard snapshot.differsFrom(lastMusicWidgetSnapshot, at: now) else { return }
        if let selection: MusicSourceSelection = DesktopMusicStore.read(.musicSourceSelection) {
            guard selection.source.rawValue == snapshot.sourceIdentifier, selection.enabled || snapshot.reading == nil else { return }
        }
        if snapshot.differsFrom(WidgetMusicSnapshot.read(), at: now) {
            guard (try? snapshot.write()) != nil else { return }
            MusicWidgetKinds.reload()
        }
        lastMusicWidgetSnapshot = snapshot
    }

    func requestAgenda() {
        guard !agendaBusy else { return }
        NSApp.activate()
        agendaBusy = true
        Task { [weak self] in
            guard let self else { return }
            do { _ = try await calendar.request() }
            catch { agendaAccess = .unavailable }
            agendaBusy = false
            refreshAgenda(force: true)
        }
    }

    func selectDay(_ date: Date) {
        selectedDay = Calendar.current.startOfDay(for: date)
        events = []
        refreshAgenda(force: true)
    }

    func refreshAgenda(force: Bool = false) {
        guard force || (agendaTask == nil && Date().timeIntervalSince(lastAgendaRefresh) >= 20) else { return }
        agendaTask?.cancel()
        lastAgendaRefresh = .now
        let day = selectedDay
        let today = Calendar.current.startOfDay(for: .now)
        agendaTask = Task { [weak self] in
            guard let self else { return }
            let (access, records, todayEvents) = await calendar.read(day: day, today: today)
            guard !Task.isCancelled else { return }
            let previous = calendarReading
            let previousDate = todayDate
            agendaAccess = access
            events = records
            workAgenda = todayEvents ?? []
            todayCount = todayEvents?.count
            todayDate = todayEvents == nil ? nil : today
            agendaTask = nil
            if previous != calendarReading || previousDate != todayDate { onWidgetChange?() }
            onAgendaChange?()
        }
    }

    func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
