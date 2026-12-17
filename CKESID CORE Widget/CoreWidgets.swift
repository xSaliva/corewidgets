import AppIntents
import AppKit
import SwiftUI
import WidgetKit

struct CoreEntry: TimelineEntry {
    let date: Date
    let sample: CoreSnapshot?
    var shown: [Module] = Module.instruments
    var sound: AudioState?
    var performance: InstrumentReading?
    var cleanup: CacheWidgetStatus?
    var musicUpdate: WidgetMusicSnapshot?
    var isGallery = false
    /// CPU, GPU, Calendar and Cleanup widgets show their readings with CoreWidgets Pro.
    var pro = ProShare.read()
    var locked: (Module) -> Bool { { module in module.needsPro && !isGallery && !pro } }

    var musicReading: InstrumentReading? { musicUpdate.map(\.reading) ?? sample?.music }
    var musicPlaying: Bool? { musicUpdate.map(\.playing) ?? sample?.musicPlaying }
    var musicPosition: WidgetPlaybackPosition? { musicUpdate.map(\.position) ?? sample?.musicPosition }
    var musicArtwork: Data? { musicUpdate.map(\.artwork) ?? sample?.musicArtwork }

    var footer: String {
        if isGallery { return "Gallery preview" }
        guard let time = sample?.time else { return "Open CoreWidgets to sync" }
        let label = date.timeIntervalSince(time) >= 1800 ? "Last saved" : "Snapshot"
        let stamp = Calendar.current.isDate(time, inSameDayAs: date)
            ? time.formatted(date: .omitted, time: .shortened)
            : time.formatted(.dateTime.day().month(.abbreviated))
        return "\(label) · \(stamp)"
    }

    func reading(_ module: Module) -> InstrumentReading {
        if module == .music, let musicUpdate {
            return musicUpdate.reading ?? .init(value: "—", detail: "Open Music to resume playback", fraction: nil, notes: [])
        }
        if module == .cpu || module == .gpu {
            return performance ?? .init(value: "—", detail: "Awaiting reading", fraction: nil, notes: [])
        }
        if module == .audio, let sound, let level = sound.volume {
            return .init(value: "\(Measures.percent(level))%",
                         detail: sound.device?.name ?? "Sound output", fraction: level,
                         notes: sound.muted == true ? ["Muted"] : [])
        }
        if module == .calendar, let day = sample?.calendarDay, !Calendar.current.isDate(day, inSameDayAs: date) {
            return .init(value: "—", detail: "Open CoreWidgets to refresh", fraction: nil, notes: [])
        }
        return sample?[module] ?? .init(value: "—", detail: "Awaiting snapshot", fraction: nil, notes: [])
    }

    static func timeline(shown: [Module] = Module.instruments, readsSound: Bool = false,
                         performance: InstrumentReading? = nil, cleanup: CacheWidgetStatus? = nil,
                         musicUpdate: WidgetMusicSnapshot? = nil, sample: CoreSnapshot? = CoreSnapshot.read()) -> Timeline<Self> {
        let now = Date()
        let sound = readsSound ? currentSound() : nil
        var entries = [Self(date: now, sample: sample, shown: shown, sound: sound,
                            performance: performance, cleanup: cleanup, musicUpdate: musicUpdate)]
        if performance == nil, cleanup == nil, let time = sample?.time.addingTimeInterval(1800),
           time > now.addingTimeInterval(300) {
            entries.append(Self(date: time, sample: sample, shown: shown, sound: sound,
                                performance: performance, cleanup: cleanup, musicUpdate: musicUpdate))
        }
        // Battery, disk and network are read by the extension itself, so a 15-minute request keeps them current
        // while CoreWidgets is closed. macOS may space refreshes further apart to save energy.
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(CoreSnapshot.liveRefresh)))
    }

    static func gallery(_ module: Module? = nil, shown: [Module] = Module.instruments) -> Self {
        let date = Date()
        let sound = AudioState(outputs: [.init(id: 1, uid: "preview", name: "Mac speakers")], current: 1,
                               volume: 0.42, muted: false, adjustable: true, muteAdjustable: true)
        var sample = CoreSnapshot(time: date,
            audio: .init(value: "42%", detail: "Mac speakers", fraction: 0.42, notes: []),
            power: .init(value: "78%", detail: "On battery", fraction: 0.78, notes: ["Estimated health 97%", "86 charge cycles"]),
            network: .init(value: "Connected", detail: "Wi-Fi", fraction: nil, notes: ["Interface en0"]),
            storage: .init(value: "31%", detail: "345 GB available", fraction: 0.31, notes: ["Macintosh HD","500 GB total"]))
        sample.calendar = .init(value: "2 events", detail: "Today", fraction: nil, notes: [])
        sample.calendarDay = date
        sample.music = .init(value: "Silver Current", detail: "CoreWidgets Sessions", fraction: nil, notes: [])
        if module == .music { sample.musicArtwork = GallerySleeve.artwork }
        sample.musicPlaying = true
        sample.musicPosition = .init(sampledAt: date, elapsed: 82, duration: 214)
        let performance = module == .cpu || module == .gpu ? PerformanceReadings.usage(module == .cpu ? 0.18 : 0.36,
            detail: module == .cpu ? "CPU activity" : "GPU activity", unavailable: "Reading unavailable") : nil
        return Self(date: date, sample: sample, shown: shown, sound: sound, performance: performance,
                    cleanup: .init(folder: "Browser cache", bytes: 48_000_000, files: 126, updated: date), isGallery: true)
    }

    static func currentSound() -> AudioState {
        AudioHardware.readState(outputs: AudioHardware.outputs())
    }
}

struct InstrumentProvider: TimelineProvider {
    let module: Module

    func placeholder(in context: Context) -> CoreEntry { .gallery(module) }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (CoreEntry) -> Void) {
        if context.isPreview { completion(.gallery(module)); return }
        let readsSound = module == .audio || (module == .music && context.family == .systemLarge)
        Task {
            let performance = await PerformanceReadings.sample(module)
            let sample = await CoreSnapshot.live()
            completion(CoreEntry(date: .now, sample: sample,
                                 sound: readsSound ? CoreEntry.currentSound() : nil,
                                 performance: performance, cleanup: module == .cleanup ? CacheWidgetStatus.read() : nil,
                                 musicUpdate: module == .music ? WidgetMusicSnapshot.read() : nil))
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<CoreEntry>) -> Void) {
        let readsSound = module == .audio || (module == .music && context.family == .systemLarge)
        Task {
            let performance = await PerformanceReadings.sample(module)
            let sample = await CoreSnapshot.live()
            completion(CoreEntry.timeline(readsSound: readsSound,
                                          performance: performance, cleanup: module == .cleanup ? CacheWidgetStatus.read() : nil,
                                          musicUpdate: module == .music ? WidgetMusicSnapshot.read() : nil, sample: sample))
        }
    }
}

struct OverviewOptions: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose instruments"
    static let description = IntentDescription("Choose the readings to display in your CoreWidgets Overview.")

    @Parameter(title: "Audio", default: true) var audio: Bool
    @Parameter(title: "Power", default: true) var power: Bool
    @Parameter(title: "Network", default: true) var network: Bool
    @Parameter(title: "Storage", default: true) var storage: Bool

    var shown: [Module] {
        [(audio, Module.audio), (power, .power), (network, .network), (storage, .storage)]
            .filter(\.0).map(\.1)
    }
}

struct OverviewProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CoreEntry { .gallery() }

    func snapshot(for configuration: OverviewOptions, in context: Context) async -> CoreEntry {
        if context.isPreview { return .gallery(shown: configuration.shown) }
        return CoreEntry(date: .now, sample: await CoreSnapshot.live(), shown: configuration.shown,
                  sound: configuration.audio ? CoreEntry.currentSound() : nil)
    }

    func timeline(for configuration: OverviewOptions, in context: Context) async -> Timeline<CoreEntry> {
        CoreEntry.timeline(shown: configuration.shown, readsSound: configuration.audio, sample: await CoreSnapshot.live())
    }
}

struct InstrumentFace: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.coreFinish) private var finish
    let module: Module
    let entry: CoreEntry

    private var reading: InstrumentReading { entry.reading(module) }
    private var isProcessor: Bool { module == .cpu || module == .gpu }
    private var palette: WidgetPalette { .init(scheme: scheme, finish: finish) }
    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 2 : 8) {
            WidgetHeader(title: module.title, symbol: module.icon)
            Spacer(minLength: 0)
            if small {
                VStack(spacing: 4) {
                    WidgetDial(module: module, reading: reading, size: module == .audio || isProcessor ? 71 : 79)
                    if module != .audio && !isProcessor {
                        Text(module == .network ? reading.value : reading.detail)
                            .font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.72)
                    }
                }.frame(maxWidth: .infinity)
            } else if large {
                WidgetDial(module: module, reading: reading, size: 145)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
                details
            } else {
                HStack(spacing: 14) {
                    WidgetDial(module: module, reading: reading, size: 96)
                    details
                }
            }
            Spacer(minLength: 0)
            if large || (small && (isProcessor || module == .audio)) {
                controlsOrTimestamp
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetChassis(appearance: entry.sample?.appearance, finish: entry.sample?.finish)
        .widgetURL(module.link)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(module.title), \(reading.value), \(reading.detail)")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: large ? 8 : 5) {
            let heading = module == .network ? reading.value : reading.detail
            Text(heading)
                .font(.system(size: large ? 22 : 17, weight: .semibold))
                .tracking(-0.5).lineLimit(2).minimumScaleFactor(0.70)
            if module == .network {
                Label(reading.detail, systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 11,weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            } else if module != .audio, let fraction = reading.fraction {
                if module == .gpu {
                    GPUActivityPixels(fraction: fraction)
                } else {
                    GaugeStrip(fraction: fraction, battery: module == .power)
                }
            }
            if module == .audio, let sound = entry.sound {
                if large {
                    Text(sound.muted == true ? "Output muted" : (sound.adjustable ? "Output volume" : "Fixed output"))
                        .font(.caption).foregroundStyle(.secondary)
                } else { SoundWidgetControls(sound: sound) }
            } else if large {
                ForEach(reading.notes.prefix(2), id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            } else if let note = reading.notes.first {
                Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            } else if isProcessor {
                controlsOrTimestamp
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var controlsOrTimestamp: some View {
        if module == .audio, let sound = entry.sound {
            SoundWidgetControls(sound: sound).frame(maxWidth: .infinity)
        } else if let kind = WidgetPerformanceKind(rawValue: module.rawValue) {
            HStack(spacing: 5) {
                if entry.isGallery { Text("Preview") }
                else { Text(entry.date, style: .time) }
                Spacer(minLength: 0)
                Button(intent: RefreshPerformanceWidget(kind)) { WidgetControlIcon(icon: "arrow.clockwise") }
                    .buttonStyle(.plain).accessibilityLabel("Refresh \(module.title)")
            }
            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        } else {
            Text(entry.footer).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

private struct GaugeStrip: View {
    let fraction: Double
    var battery = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.coreFinish) private var finish
    var body: some View {
        let segments = battery ? 12 : 24
        let lit = Int((Double(segments) * min(1,max(0,fraction))).rounded())
        HStack(spacing: 2) {
            ForEach(0..<segments,id: \.self) { index in
                RoundedRectangle(cornerRadius: 1.2)
                    .fill(index < lit ? WidgetPalette(scheme:scheme,finish:finish).indicator : Color.primary.opacity(0.17))
                    .widgetAccentable(index < lit)
            }
            if battery {
                Capsule().fill(.primary.opacity(0.45)).frame(width: 2,height: 4)
            }
        }
        .frame(maxWidth: 230).frame(height: battery ? 8 : 6)
        .accessibilityHidden(true)
    }
}

private struct GPUActivityPixels: View {
    let fraction: Double
    @Environment(\.colorScheme) private var scheme
    @Environment(\.coreFinish) private var finish
    var body: some View {
        let lit = Int((36 * max(0,min(1,fraction))).rounded())
        HStack(spacing:3) {
            ForEach(0..<12,id: \.self) { col in
                VStack(spacing:3) {
                    ForEach(0..<3,id: \.self) { row in
                        let active = col * 3 + row < lit
                        RoundedRectangle(cornerRadius:1)
                            .fill(active ? WidgetPalette(scheme:scheme,finish:finish).indicator : Color.primary.opacity(0.18))
                            .widgetAccentable(active)
                            .frame(width:4,height:4)
                    }
                }
            }
        }.accessibilityHidden(true)
    }
}

private struct SoundWidgetControls: View {
    let sound: AudioState

    var body: some View {
        HStack(spacing: 8) {
            control("minus", "Lower Volume", .lower, enabled: sound.adjustable)
            control(sound.muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    sound.muted == true ? "Unmute Output" : "Mute Output",
                    .mute, enabled: sound.muteAdjustable)
            control("plus", "Raise Volume", .raise, enabled: sound.adjustable)
        }
    }

    private func control(_ icon: String, _ label: String, _ action: WidgetSoundAction, enabled: Bool) -> some View {
        Button(intent: WidgetSoundIntent(action)) {
            WidgetControlIcon(icon: icon)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

protocol InstrumentKind {
    static var module: Module { get }
}

enum AudioKind: InstrumentKind { static let module = Module.audio }
enum PowerKind: InstrumentKind { static let module = Module.power }
enum NetworkKind: InstrumentKind { static let module = Module.network }
enum StorageKind: InstrumentKind { static let module = Module.storage }
enum MusicKind: InstrumentKind { static let module = Module.music }
enum CalendarKind: InstrumentKind { static let module = Module.calendar }
enum CPUKind: InstrumentKind { static let module = Module.cpu }
enum GPUKind: InstrumentKind { static let module = Module.gpu }
enum CleanupKind: InstrumentKind { static let module = Module.cleanup }
enum WeatherKind: InstrumentKind { static let module = Module.weather }

struct InstrumentWidget<Kind: InstrumentKind>: Widget {
    private var module: Module { Kind.module }

    var body: some WidgetConfiguration {
        let title: String = "CoreWidgets \(module.title)"
        let summary: String = switch module {
        case .audio: "Adjust your Mac’s output volume and mute."
        case .music: "Control Music playback right from the desktop."
        case .cpu, .gpu: "See the latest usage reading and request a fresh sample."
        case .cleanup: "Scan your chosen browser or app cache, then review before cleaning."
        case .weather: "The weather for the city you chose in CoreWidgets."
        default: "See your Mac’s current \(module.title.lowercased()) reading."
        }
        return StaticConfiguration(kind: "core.\(module.rawValue)", provider: InstrumentProvider(module: module)) { entry in
            Group {
                if entry.locked(module) {
                    ProLockedFace(module: module, entry: entry)
                } else if module == .music {
                    MusicWidgetFace(entry: entry)
                } else if module == .calendar {
                    CompanionFace(module: module, entry: entry)
                } else if module == .cleanup {
                    CleanupWidgetFace(entry: entry)
                } else {
                    InstrumentFace(module: module, entry: entry)
                }
            }
            .environment(\.coreFinish, entry.sample?.finish ?? .graphite)
        }
        .configurationDisplayName(title)
        .description(summary)
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct CleanupWidgetFace: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.coreFinish) private var finish
    let entry: CoreEntry
    private var status: CacheWidgetStatus? { entry.cleanup }
    private var configured: Bool { status?.needsFolder == false }
    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 3 : 8) {
            WidgetHeader(title: "Cleanup", symbol: "tray.full")
            Spacer(minLength: 0)
            if large {
                folderStamp(size: 82).frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            HStack(spacing: 12) {
                if family == .systemMedium { folderStamp(size: 54) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(status?.bytes.map(Measures.bytes) ?? (configured ? "Ready to scan" : "Select a cache"))
                        .font(.system(size: small ? 21 : large ? 35 : 24, weight: .semibold)).tracking(-0.8)
                        .lineLimit(2).minimumScaleFactor(0.67)
                    if let status, configured {
                        Text(status.folder).font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                    } else if !small {
                        Text("Choose a folder in CoreWidgets").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if large, let status, configured {
                Divider()
                LabeledContent("Files", value: status.files.map(String.init) ?? "Awaiting scan")
                    .font(.callout).monospacedDigit()
                if status.bytes != nil {
                    LabeledContent("Last scan") { Text(status.updated, format:.dateTime.month(.abbreviated).day().hour().minute()) }
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                if #available(macOS 27.0, *), configured {
                    Button(intent: ScanCacheWidget()) { WidgetControlIcon(icon:"arrow.clockwise") }
                        .buttonStyle(.plain).accessibilityLabel("Scan cache")
                }
                Link(destination: Module.cleanup.link) {
                    Text(configured ? "Review" : "Set up").font(.system(size:11, weight:.semibold))
                        .padding(.horizontal,10).frame(height:29)
                        .background(.primary.opacity(0.10),in:Capsule())
                }.buttonStyle(.plain)
                if #available(macOS 27.0, *), status?.emptyTrashEnabled == true {
                    Button(intent: EmptyTrashWidget()) { WidgetControlIcon(icon:"trash") }
                        .buttonStyle(.plain).accessibilityLabel("Empty Trash permanently")
                }
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
        .widgetChassis(appearance: entry.sample?.appearance, finish: entry.sample?.finish)
        .widgetURL(Module.cleanup.link)
    }
    private func folderStamp(size:CGFloat)->some View {
        ZStack {
            Circle().strokeBorder(.primary.opacity(0.18),lineWidth:0.8)
            Circle().fill(.primary.opacity(0.06)).padding(5)
            Image(systemName: configured ? "folder.fill" : "folder.badge.plus")
                .font(.system(size:size*0.37,weight:.light))
                .foregroundStyle(WidgetPalette(scheme:scheme,finish:finish).accent)
                .widgetAccentable()
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}

struct ClockEntry: TimelineEntry {
    let date: Date
    let appearance: CoreAppearance?
    var finish: CoreFinish? = nil
}

private struct ClockProvider: TimelineProvider {
    func placeholder(in context: Context) -> ClockEntry { .init(date: .now, appearance: nil) }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (ClockEntry) -> Void) {
        let sample = CoreSnapshot.read()
        completion(.init(date: .now, appearance: sample?.appearance, finish: sample?.finish))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<ClockEntry>) -> Void) {
        let now = Date.now
        let sample = CoreSnapshot.read()
        // Dated entries supply the analog dial without a continuously running view.
        let minute = Calendar.current.dateInterval(of: .minute, for: now)?.start ?? now
        let entries = (0...60).map { offset in
            ClockEntry(date: minute.addingTimeInterval(Double(offset) * 60), appearance: sample?.appearance, finish: sample?.finish)
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

private struct ClockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "core.clock", provider: ClockProvider()) { entry in
            ClockFace(entry: entry)
                .environment(\.coreFinish, entry.finish ?? .graphite)
        }
        .configurationDisplayName("CoreWidgets Clock")
        .description("A minimal analog clock with your local time.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct CompanionFace: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.coreFinish) private var finish
    let module: Module
    let entry: CoreEntry
    private var calendar: Calendar { .current }
    private var reading: InstrumentReading { entry.reading(.calendar) }
    private var small: Bool { family == .systemSmall }

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 2 : 7) {
            WidgetHeader(title: "Calendar", symbol: "calendar")
            if family == .systemLarge {
                Text(entry.date, format: .dateTime.month(.wide).year())
                    .font(.system(size: 26, weight: .semibold)).tracking(-0.9)
                Spacer(minLength: 0)
                calendarGrid(month: true)
                Spacer(minLength: 0)
                Divider()
                attendance
            } else if small {
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    Text(entry.date, format: .dateTime.weekday(.wide))
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Text(entry.date, format: .dateTime.day())
                        .font(.system(size: 46, weight:.medium,design:.rounded)).tracking(-2).monospacedDigit()
                    Text(reading.value == "—" ? reading.detail : reading.value)
                        .font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                }.frame(maxWidth:.infinity)
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment:.leading,spacing:0) {
                        Text(entry.date, format: .dateTime.month(.abbreviated))
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(entry.date, format: .dateTime.day())
                            .font(.system(size: 40,weight:.medium,design:.rounded)).tracking(-2)
                    }
                    Divider().frame(height:43)
                    calendarGrid(month: false)
                }
                Spacer(minLength: 0)
                attendance
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment:.leading)
        .widgetChassis(appearance: entry.sample?.appearance, finish: entry.sample?.finish)
        .widgetURL(module.link)
    }

    private var attendance: some View {
        HStack(spacing:6) {
            Image(systemName:"calendar.badge.clock").accessibilityHidden(true)
            Text(reading.value == "—" ? reading.detail : reading.value + " today").lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength:0)
        }.font(.system(size:12,weight:.medium))
    }

    private func calendarGrid(month: Bool) -> some View {
        let today = calendar.startOfDay(for: entry.date)
        let first = month ? calendar.dateInterval(of:.month,for:today)?.start ?? today : today
        let leading = (calendar.component(.weekday,from:first) - calendar.firstWeekday + 7) % 7
        let start = calendar.date(byAdding:.day,value:-leading,to:first) ?? first
        let dayCount = calendar.range(of: .day, in: .month, for: today)?.count ?? 31
        let weeks = month ? (leading + dayCount + 6)/7 : 1
        return VStack(spacing: month ? 4 : 2) {
            HStack(spacing: 0) {
                ForEach(0..<7,id: \.self) { i in
                    let date = calendar.date(byAdding:.day,value:i,to:start) ?? start
                    Text(date, format:.dateTime.weekday(.narrow))
                        .font(.system(size:10,weight:.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth:.infinity)
                }
            }
            ForEach(0..<weeks,id: \.self) { week in
                HStack(spacing: 0) {
                    ForEach(0..<7,id: \.self) { i in
                        let day = calendar.date(byAdding:.day,value:week*7+i,to:start) ?? start
                        let isToday = calendar.isDate(day,inSameDayAs:today)
                        let visible = !month || calendar.isDate(day,equalTo:today,toGranularity:.month)
                        Text(day, format:.dateTime.day())
                            .font(.system(size: month ? 12 : 10, weight:isToday ? .bold : .regular)).monospacedDigit()
                            .foregroundStyle(isToday ? (scheme == .dark ? Color.black : Color.white) : Color.primary)
                            .frame(width:month ? 24 : 19,height:month ? 24 : 19)
                            .background { if isToday { Circle().fill(WidgetPalette(scheme:scheme,finish:finish).accent).widgetAccentable() } }
                            .opacity(visible ? 1 : 0).frame(maxWidth:.infinity)
                    }
                }
            }
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(entry.date.formatted(date:.complete,time:.omitted))
    }
}

struct OverviewWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "core.overview", intent: OverviewOptions.self, provider: OverviewProvider()) { entry in
            OverviewFace(entry: entry)
                .environment(\.coreFinish, entry.sample?.finish ?? .graphite)
        }
        .configurationDisplayName("CoreWidgets Overview")
        .description("Choose the instruments shown in this snapshot.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct OverviewFace: View {
    @Environment(\.widgetFamily) private var family
    let entry: CoreEntry
    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 2 : 7) {
            WidgetHeader(title: "Overview", symbol: "square.grid.2x2")
            Spacer(minLength: 0)
            if entry.shown.isEmpty {
                Text("Edit this widget to choose your instruments.")
                    .font(.callout).frame(maxWidth:.infinity)
            } else if family == .systemMedium {
                HStack(alignment:.top,spacing:3) {
                    ForEach(entry.shown) { tile($0, size:entry.shown.count > 3 ? 54 : 66) }
                }
            } else {
                let cols = min(2,entry.shown.count)
                let diameter: CGFloat = large ? (cols == 1 ? 139 : 78) : (entry.shown.count <= 2 ? 51 : 36)
                Grid(horizontalSpacing: small ? 4 : 10, verticalSpacing: small ? 4 : 9) {
                    ForEach(Array(stride(from:0,to:entry.shown.count,by:cols)),id:\.self) { i in
                        GridRow {
                            ForEach(entry.shown[i..<min(i+cols,entry.shown.count)]) { tile($0,size:diameter) }
                            if cols == 2 && i+1 >= entry.shown.count { Color.clear.frame(height:1) }
                        }
                    }
                }.frame(maxWidth:.infinity)
            }
            Spacer(minLength:0)
            if !small { Text(entry.footer).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1) }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .widgetChassis(appearance:entry.sample?.appearance,finish:entry.sample?.finish)
        .widgetURL(Module.overview.link)
    }

    private func tile(_ module:Module,size:CGFloat)->some View {
        let reading = entry.reading(module)
        return VStack(spacing:small ? 2 : 4) {
            WidgetDial(module:module, reading:reading, size:size)
            Text(module.title)
                .font(.system(size:small ? 9.5 : 11.5,weight:.semibold)).lineLimit(1)
            if large {
                Text(module == .network ? reading.value : reading.detail)
                    .font(.system(size:10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth:.infinity)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("\(module.title), \(reading.value), \(reading.detail)")
    }
}

@main
struct CoreWidgets: WidgetBundle {
    var body: some Widget {
        OverviewWidget()
        InstrumentWidget<AudioKind>()
        InstrumentWidget<PowerKind>()
        InstrumentWidget<NetworkKind>()
        InstrumentWidget<StorageKind>()
        InstrumentWidget<MusicKind>()
        AlbumSleeveWidget()
        InstrumentWidget<CalendarKind>()
        InstrumentWidget<CPUKind>()
        InstrumentWidget<GPUKind>()
        InstrumentWidget<CleanupKind>()
        InstrumentWidget<WeatherKind>()
        ClockWidget()
    }
}

extension CoreSnapshot {
    static let liveRefresh: TimeInterval = 15 * 60

    /// The app's last snapshot, with battery, startup disk and network read now by the extension.
    /// Music, calendar and appearance still come from the app. Works before the app has ever saved a snapshot.
    static func live(now: Date = .now) async -> CoreSnapshot {
        let saved = read()
        let battery = PowerHardware.read()
        let disk = StartupDisk.read()
        let route = await NetworkRoute.current()
        let network: InstrumentReading
        if let saved, now.timeIntervalSince(saved.time) < liveRefresh, saved.network.value != "—" {
            network = saved.network          // includes Wi-Fi signal, which only the app measures
        } else if let route {
            network = SystemReadings.network(route)
        } else {
            network = saved?.network ?? SystemReadings.network(nil)
        }
        var snapshot = CoreSnapshot(time: now,
                                    audio: saved?.audio ?? .init(value: "—", detail: "Sound output", fraction: nil, notes: []),
                                    power: SystemReadings.power(battery), network: network,
                                    storage: SystemReadings.storage(title: disk?.title, capacity: disk?.capacity))
        snapshot.appearance = saved?.appearance
        snapshot.finish = saved?.finish
        snapshot.music = saved?.music
        snapshot.musicPlaying = saved?.musicPlaying
        snapshot.musicPosition = saved?.musicPosition
        snapshot.musicArtwork = saved?.musicArtwork
        snapshot.calendar = saved?.calendar
        snapshot.calendarDay = saved?.calendarDay
        return snapshot
    }
}

/// Shown instead of a Pro widget's reading until CoreWidgets Pro is unlocked. Opens the app on click.
struct ProLockedFace: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.coreFinish) private var finish
    let module: Module
    let entry: CoreEntry
    private var palette: WidgetPalette { .init(scheme: scheme, finish: finish) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: module.title, symbol: module.icon)
            Spacer(minLength: 0)
            Image(systemName: "lock.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(palette.accent)
            Text("CoreWidgets Pro").font(.system(size: 14, weight: .semibold)).foregroundStyle(palette.ink)
            Text("Open CoreWidgets to unlock this widget.").font(.system(size: 11)).foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetChassis(appearance: entry.sample?.appearance, finish: entry.sample?.finish)
        .widgetURL(URL(string: "ckesid-core://open/pro"))
        .accessibilityElement(children: .combine)
    }
}
