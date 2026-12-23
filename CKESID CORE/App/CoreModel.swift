import AppKit
import CoreAudio
import CoreServices
import Foundation
import Network
import ServiceManagement
import SwiftUI
import WidgetKit

// The shared readings model behind the dashboard, notch and widgets.

private struct AudioPreset: Codable {
    let volume: Double
    let muted: Bool?
}

private struct VolumeRequest: Equatable, Sendable {
    let device: UInt32
    let fraction: Double
}

@MainActor @Observable
final class CoreModel: NSObject {
    static let shared = CoreModel()
    let services = PanelServices()
    let cacheCleanup = CacheCleanup()
    let storageHistory = StorageHistoryController()
    let deskSessions = DeskSessions()
    let focusCycle = FocusCycleController()
    let weather = WeatherService()
    let reminders = RemindersService()
    let assistant = AssistantService()
    var dashboardSheet: DashboardSheet?
    var deskPage: DeskPage = .desk
    var module: Module = .overview
    private(set) var overviewLayout = OverviewLayout(
        UserDefaults.standard.stringArray(forKey: overviewLayoutKey)?.compactMap(Module.init(rawValue:)) ?? Module.instruments
    )
    private(set) var audio = AudioState()
    private(set) var battery: Battery?
    private(set) var route: Route?
    private(set) var wifi: WiFiReading?
    private(set) var traffic: [TrafficRate] = []
    private(set) var volumes: [Volume] = []
    private(set) var activityTraces: [Module: ActivityTrace] = [:]
    @ObservationIgnored var onAudioChange: ((AudioState, AudioState) -> Void)?
    private var performance: [Module: InstrumentReading] = [:]
    private(set) var folder: FolderSummary?
    private(set) var scanning = false
    private(set) var pickedVolume: URL?
    private(set) var lastUpdate: Date?
    private(set) var widgetSaved: Date?
    private(set) var widgetIssue: String?
    var audioNotice: String?
    var storageNotice: String?
    private var volumePreview: VolumeRequest?
    private(set) var appearance = UserDefaults.standard.string(forKey: "core-appearance")
        .flatMap(CoreAppearance.init(rawValue:)) ?? .system

    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var scanJob: Task<FolderSummary, Error>?
    @ObservationIgnored private var folderPanel: NSOpenPanel?
    @ObservationIgnored private var deviceList: [OutputDevice] = []
    @ObservationIgnored private var lastSlowRead: Date?
    @ObservationIgnored private var snapshotURL: URL?
    @ObservationIgnored private var lastReload: Date?
    @ObservationIgnored private var lastPublished: CoreSnapshot?
    @ObservationIgnored private var pendingVolume: VolumeRequest?
    @ObservationIgnored private var volumeWriter: Task<Void, Never>?
    @ObservationIgnored private var widgetReload: Task<Void, Never>?
    @ObservationIgnored private var audioWidgetReload: Task<Void, Never>?
    @ObservationIgnored private var observingAudioOutput = false
    @ObservationIgnored private var observedOutput: AudioDeviceID?
    @ObservationIgnored private lazy var audioListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        Task { @MainActor in self?.readAudio() }
    }
    @ObservationIgnored private var dashboardActive = false
    @ObservationIgnored private var quickPanelVisible = false
    @ObservationIgnored private var quickPanelModules: Set<Module> = []
    @ObservationIgnored private var monitoring: Task<Void, Never>?
    @ObservationIgnored private var monitorGeneration = UUID()
    @ObservationIgnored private var previousCounter: (name: String, counter: TrafficCounter, time: ContinuousClock.Instant)?
    @ObservationIgnored private var previousCPU: CPUTicks?
    private var presets: [String: AudioPreset] = [:]

    var focusSession: FocusSession? { focusCycle.session }
    @ObservationIgnored var onFocusChange: ((FocusSession?) -> Void)?

    func startFocus(_ minutes: Int) {
        guard [15, 25, 50].contains(minutes) else { return }
        focusCycle.startSingle(until: .now.addingTimeInterval(Double(minutes * 60)))
    }

    func startFocus(until end: Date) {
        focusCycle.startSingle(until: end)
    }

    func startDeskFocus(name: String, recipe: DeskSessionRecipe) -> Bool {
        let now = Date()
        guard DeskSessionRecipe.durations.contains(recipe.minutes) else { return false }
        return focusCycle.startSingle(until: now.addingTimeInterval(Double(recipe.minutes) * 60), name: name, keepAwake: recipe.keepAwake)
    }

    func endFocus() {
        focusCycle.stop()
    }

    private static var overviewLayoutKey: String {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_SETTINGS"] {
            return "core-overview-dials-ui-test-\(test)"
        }
        #endif
        return "core-overview-dials"
    }

    override init() {
        super.init()
        focusCycle.onChange = { [weak self] session in
            self?.deskSessions.applyPower(to: session)
            self?.onFocusChange?(session)
        }
        if let data = UserDefaults.standard.data(forKey: "output-presets"),
           let decoded = try? JSONDecoder().decode([String: AudioPreset].self, from: data) { presets = decoded }
        if !DesktopMusicStore.isPlayer {
            deskSessions.applyPower(to: focusSession)
            services.onWidgetChange = { [weak self] in self?.scheduleWidgetReload() }
        }
    }

    var volume: Volume? { volumes.first { $0.url == pickedVolume } ?? volumes.first }
    var hasPreset: Bool { audio.device.flatMap { presets[$0.uid] } != nil }
    var displayVolume: Double? {
        if let volumePreview, volumePreview.device == audio.current { return volumePreview.fraction }
        return audio.volume
    }

    func select(_ newModule: Module) {
        module = newModule
        deskPage = newModule == .overview ? .desk : .library
        if newModule != .network && !panelIsShowing(.network) { clearTraffic() }
    }

    func selectOverviewDial(_ module: Module, at index: Int) {
        var layout = overviewLayout
        layout.select(module, at: index)
        saveOverviewLayout(layout)
    }

    func restoreDeskDials(_ modules: [Module]) { saveOverviewLayout(OverviewLayout(modules)) }

    func restoreOverviewDials() {
        saveOverviewLayout(OverviewLayout())
    }

    private func saveOverviewLayout(_ layout: OverviewLayout) {
        guard overviewLayout != layout else { return }
        overviewLayout = layout
        UserDefaults.standard.set(layout.modules.map(\.rawValue), forKey: Self.overviewLayoutKey)
    }

    @ObservationIgnored private var barMetering: Task<Void, Never>?
    @ObservationIgnored private var barModules: Set<DesktopBarModule> = []

    func setDesktopBarModules(_ modules: Set<DesktopBarModule>) {
        guard modules != barModules else { return }
        barModules = modules
        barMetering?.cancel()
        guard !modules.isDisjoint(with: [.power, .music, .smart]) else { barMetering = nil; return }
        barMetering = Task { [weak self] in
            var nextBattery = Date.distantPast
            while !Task.isCancelled {
                if let self, !dashboardActive && !quickPanelVisible {
                    if modules.contains(.smart) { services.refresh() }
                    else if modules.contains(.music) { services.refreshConnectedMusic() }
                    if !modules.isDisjoint(with: [.power, .smart]), Date() >= nextBattery {
                        let reading = await Task.detached(priority: .utility) { PowerHardware.read() }.value
                        guard !Task.isCancelled else { return }
                        battery = reading
                        nextBattery = Date().addingTimeInterval(30)
                    }
                }
                do { try await Task.sleep(for: .seconds(modules.isDisjoint(with: [.music, .smart]) ? 30 : 4)) } catch { return }
            }
        }
    }

    func setDashboardActive(_ active: Bool) {
        dashboardActive = active
        updateMonitoring()
    }

    func setQuickPanelVisible(_ visible: Bool, modules: [Module]) {
        quickPanelVisible = visible
        quickPanelModules = visible ? Set(modules) : []
        if module != .network && !panelIsShowing(.network) { clearTraffic() }
        updateMonitoring()
    }

    private func panelIsShowing(_ module: Module) -> Bool {
        quickPanelVisible && quickPanelModules.contains(module)
    }

    private func showsPerformance(_ monitor: Module) -> Bool {
        panelIsShowing(monitor) || (dashboardActive && (
            module == monitor || (module == .overview && overviewLayout.modules.contains(monitor))
        ))
    }

    private func updateMonitoring() {
        if dashboardActive || quickPanelVisible {
            guard monitoring == nil else { return }
            monitorGeneration = UUID()
            let generation = monitorGeneration
            monitoring = Task { await run(generation: generation) }
        } else {
            clearTraffic()
            monitoring?.cancel()
            monitoring = nil
            previousCPU = nil
            publish()
        }
    }

    private func run(generation: UUID) async {
        guard !Task.isCancelled else { return }
        let watcher = NWPathMonitor()
        monitor = watcher
        watcher.pathUpdateHandler = { [weak self] path in
            let route = Route(path)
            Task { @MainActor in
                guard let self, self.monitorGeneration == generation, self.monitor != nil else { return }
                self.updateRoute(route)
            }
        }
        watcher.start(queue: DispatchQueue(label: "gr.ckesidis.core.route", qos: .utility))
        defer {
            watcher.cancel()
            if monitor === watcher { monitor = nil }
        }
        await refresh()
        // Volume, mute and output changes arrive through the CoreAudio listeners installed by
        // startObservingAudioOutput(). A slow read covers devices that do not post notifications.
        var lastAudioRead: ContinuousClock.Instant?
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(1)) }
            catch { return }
            let clock = ContinuousClock.now
            if volumeWriter == nil, lastAudioRead.map({ $0.duration(to: clock) >= .seconds(5) }) ?? true {
                readAudio()
                lastAudioRead = clock
            }
            sampleTraffic()
            samplePerformance()
            services.refresh()
            if lastSlowRead.map({ Date().timeIntervalSince($0) >= 10 }) ?? true {
                await refresh()
            }
        }
    }

    private func samplePerformance() {
        if showsPerformance(.cpu) {
            let current = PerformanceReadings.cpuTicks()
            if previousCPU != nil {
                let reading = PerformanceReadings.cpu(since: previousCPU, current: current)
                performance[.cpu] = reading
                activityTraces[.cpu, default: ActivityTrace()].record(reading.fraction, at: .now)
            }
            previousCPU = current
        } else {
            previousCPU = nil
        }
        if showsPerformance(.gpu) {
            let reading = PerformanceReadings.gpu()
            performance[.gpu] = reading
            activityTraces[.gpu, default: ActivityTrace()].record(reading.fraction, at: .now)
        }
    }

    func refresh() async {
        services.refresh()
        weather.refreshIfNeeded()
        reminders.refreshIfNeeded()
        readAudio(reloadDevices: true)
        let sampledRoute = route
        let readings = await Task.detached(priority: .utility) {
            let wifi = sampledRoute?.wifi == true
                ? NetworkHardware.wifi(on: sampledRoute?.interface) : nil
            return (PowerHardware.read(), Volume.list(), wifi)
        }.value
        guard !Task.isCancelled else { return }
        battery = readings.0
        volumes = readings.1
        if let pickedVolume, !volumes.contains(where: { $0.url == pickedVolume }) { self.pickedVolume = nil }
        let now = Date()
        if route == sampledRoute {
            wifi = readings.2
            lastSlowRead = now
        }
        lastUpdate = now
        publish()
    }

    private func updateRoute(_ newRoute: Route) {
        guard monitor != nil, route != newRoute else { return }
        if route?.interface != newRoute.interface || route?.status != newRoute.status { clearTraffic() }
        route = newRoute
        if !newRoute.wifi { wifi = nil }
        lastSlowRead = nil
        publish()
    }

    private func readAudio(reloadDevices: Bool = false) {
        if reloadDevices || deviceList.isEmpty { deviceList = AudioHardware.outputs() }
        var state = AudioHardware.readState(outputs: deviceList)
        if state.current != nil, state.device == nil {
            deviceList = AudioHardware.outputs()
            state = AudioHardware.readState(outputs: deviceList)
        }
        let readingChanged = audio.current != state.current || audio.volume != state.volume || audio.muted != state.muted
        if audio != state {
            let previous = audio
            audio = state
            onAudioChange?(previous, state)
        }
        if observingAudioOutput, observedOutput != state.current {
            if let observedOutput { AudioHardware.observeOutput(observedOutput, enabled: false, listener: audioListener) }
            observedOutput = state.current
            if let observedOutput { AudioHardware.observeOutput(observedOutput, enabled: true, listener: audioListener) }
        }
        if readingChanged { scheduleAudioWidgetReload() }
    }

    func startObservingAudioOutput() {
        guard !observingAudioOutput else { return }
        observingAudioOutput = true
        AudioHardware.observeDefaultOutput(audioListener)
        readAudio(reloadDevices: true)
    }

    private func scheduleAudioWidgetReload() {
        audioWidgetReload?.cancel()
        audioWidgetReload = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(220)) }
            catch { return }
            self?.publish()
            for kind in ["core.audio", "core.overview"] + MusicWidgetKinds.all {
                WidgetCenter.shared.reloadTimelines(ofKind: kind)
            }
        }
    }

    func setVolume(_ fraction: Double) {
        guard let id = audio.current, audio.adjustable, fraction.isFinite else { return }
        let request = VolumeRequest(device: id, fraction: Measures.clamp(fraction))
        guard request != volumePreview else { return }
        volumePreview = request
        pendingVolume = request
        audioWidgetReload?.cancel()
        guard volumeWriter == nil else { return }
        volumeWriter = Task { await writePendingVolume() }
    }

    private func writePendingVolume() async {
        defer {
            volumeWriter = nil
            volumePreview = nil
            readAudio()
            scheduleAudioWidgetReload()
        }
        while let request = pendingVolume {
            pendingVolume = nil
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do { try AudioHardware.setVolume(request.fraction, on: request.device); return nil }
                catch { return error.localizedDescription }
            }.value
            audioNotice = failure
            try? await Task.sleep(for: .milliseconds(32))
        }
    }

    func toggleMute() {
        guard let id = audio.current, let value = audio.muted else { return }
        applyAudio { try AudioHardware.setMute(!value, on: id) }
    }

    func selectOutput(_ id: UInt32) {
        pendingVolume = nil
        volumePreview = nil
        applyAudio { try AudioHardware.select(id) }
    }

    func savePreset() {
        guard let device = audio.device, let volume = audio.volume else { return }
        presets[device.uid] = AudioPreset(volume: volume, muted: audio.muted)
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: "output-presets")
            audioNotice = "Preset saved for \(device.name)."
        }
    }

    func recallPreset() {
        guard let device = audio.device, let preset = presets[device.uid] else { return }
        setVolume(preset.volume)
        if let muted = preset.muted, audio.muteAdjustable {
            applyAudio { try AudioHardware.setMute(muted, on: device.id) }
        }
    }

    private func applyAudio(_ action: () throws -> Void) {
        do { try action(); audioNotice = nil }
        catch { audioNotice = error.localizedDescription }
        readAudio()
        scheduleAudioWidgetReload()
    }

    private(set) var finish = UserDefaults.standard.string(forKey: "core-instrument-finish")
        .flatMap(CoreFinish.init(rawValue:)) ?? .graphite

    func setFinish(_ option: CoreFinish) {
        guard finish != option else { return }
        finish = option
        NotificationCenter.default.post(name: .init("CoreWidgetsFinishChanged"), object: nil)
        UserDefaults.standard.set(option.rawValue, forKey: "core-instrument-finish")
        DesktopMusicStore.write(option, for: .finish)
        publish(forceReload: true)
    }

    func setAppearance(_ option: CoreAppearance) {
        guard appearance != option else { return }
        appearance = option
        DesktopMusicStore.write(option, for: .appearance)
        publish(forceReload: true)
    }

    private func scheduleWidgetReload() {
        widgetReload?.cancel()
        widgetReload = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) }
            catch { return }
            self?.publish(forceReload: true)
        }
    }

    private func clearTraffic() {
        traffic.removeAll()
        previousCounter = nil
    }

    private func sampleTraffic() {
        guard module == .network || panelIsShowing(.network), let name = route?.interface,
              let counter = NetworkHardware.counters(on: name) else {
            if previousCounter != nil { clearTraffic() }
            return
        }
        let now = ContinuousClock.now
        defer { previousCounter = (name, counter, now) }
        guard let previousCounter, previousCounter.name == name else { return }
        let duration = previousCounter.time.duration(to: now).components
        let elapsed = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        guard let rates = counter.rates(since: previousCounter.counter, elapsed: elapsed) else {
            traffic.removeAll()
            return
        }
        traffic.append(rates)
        if traffic.count > 45 { traffic.removeFirst() }
    }

    func selectVolume(_ url: URL) { pickedVolume = url }

    func chooseFolder() {
        if let folderPanel {
            folderPanel.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSOpenPanel()
        folderPanel = panel
        panel.title = "Choose a folder to analyze"
        panel.prompt = "Analyze"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.begin { [weak self, weak panel] response in
            self?.folderPanel = nil
            guard response == .OK, let url = panel?.url else { return }
            self?.scan(url)
        }
    }

    private func scan(_ url: URL) {
        cancelScan()
        folder = nil
        storageNotice = nil
        scanning = true
        let job = Task.detached(priority: .utility) { try FolderScanner.scan(url) }
        scanJob = job
        Task { [weak self] in
            let result = await job.result
            guard let self, scanning, scanJob == job else { return }
            scanJob = nil
            scanning = false
            switch result {
            case .success(let summary): folder = summary
            case .failure(let error): storageNotice = error.localizedDescription
            }
        }
    }

    func cancelScan() {
        scanJob?.cancel()
        scanJob = nil
        scanning = false
    }

    func reading(_ module: Module, includePreview: Bool = true) -> InstrumentReading {
        switch module {
        case .audio:
            let volume = includePreview ? displayVolume : audio.volume
            return .init(value: audio.muted == true ? "Muted" : volume.map { "\(Measures.percent($0))%" } ?? "—",
                         detail: audio.device?.name ?? "Output unavailable", fraction: volume,
                         notes: [audio.adjustable ? "Device volume" : "Volume control unavailable"])
        case .power:
            return SystemReadings.power(battery)
        case .network:
            return SystemReadings.network(route, signal: wifi?.rssi)
        case .storage:
            let disk = volumes.first
            return SystemReadings.storage(title: disk?.title, capacity: disk?.capacity)
        case .music:
            return services.musicReading ?? .init(value: "—", detail: "Connect Music", fraction: nil, notes: [])
        case .calendar:
            return services.calendarReading ?? .init(value: "—", detail: "Enable Calendar access", fraction: nil, notes: [])
        case .cpu, .gpu:
            return performance[module] ?? .init(value: "—", detail: "Sampling activity", fraction: nil, notes: [])
        case .cleanup:
            return .init(value: cacheCleanup.status?.bytes.map(Measures.bytes) ?? "—",
                         detail: "Browser & App Cache", fraction: nil, notes: [])
        case .weather:
            return weather.reading ?? .init(value: "—", detail: "Choose a city", fraction: nil, notes: [])
        case .reminders:
            return reminders.reading
        case .timer:
            return focusCycle.reading
        case .assistant:
            return .init(value: "Ask", detail: "Claude", fraction: nil, notes: [])
        case .ideas:
            return .init(value: "Vote", detail: "What’s next", fraction: nil, notes: [])
        case .month:
            return .init(value: Date.now.formatted(.dateTime.day()), detail: Date.now.formatted(.dateTime.month(.wide).year()), fraction: nil, notes: [])
        case .days:
            let days = DaysProgress(on: .now)
            return .init(value: "\(days.monthLeft)", detail: "days left this month", fraction: Double(days.dayOfMonth) / Double(days.daysInMonth), notes: [])
        case .overview:
            return .init(value: "CORE", detail: "Overview", fraction: nil, notes: [])
        }
    }

    func publish(forceReload: Bool = false, forceWrite: Bool = false) {
        guard !DesktopMusicStore.isPlayer else { return }
        guard lastUpdate != nil else { return }
        snapshotURL = snapshotURL ?? CoreSnapshot.file
        guard let snapshotURL else {
            widgetIssue = "The shared widget container is unavailable. Check App Group signing."
            return
        }
        let now = Date()
        let snapshot = CoreSnapshot(time: now, audio: reading(.audio, includePreview: false), power: reading(.power),
                                    network: reading(.network), storage: reading(.storage), appearance: appearance, finish: finish,
                                    music: services.musicReading, musicPlaying: services.musicPlaying,
                                    musicPosition: services.musicPosition, musicArtwork: services.musicArtwork,
                                    calendar: services.calendarReading,
                                    calendarDay: services.todayDate, weather: weather.reading)
        let changed = lastPublished.map {
            $0.audio != snapshot.audio || $0.power != snapshot.power ||
            $0.network != snapshot.network || $0.storage != snapshot.storage || $0.appearance != snapshot.appearance || $0.finish != snapshot.finish ||
            $0.music != snapshot.music || $0.musicPlaying != snapshot.musicPlaying ||
            $0.calendar != snapshot.calendar || $0.calendarDay != snapshot.calendarDay || $0.weather != snapshot.weather
        } ?? true
        let shouldWrite = changed || forceReload || forceWrite || (widgetSaved.map { now.timeIntervalSince($0) >= 60 } ?? true)
        guard shouldWrite else { return }
        do {
            try snapshot.write(to: snapshotURL)
            lastPublished = snapshot
            widgetSaved = now
            widgetIssue = nil
            if forceReload || (changed && (lastReload.map { now.timeIntervalSince($0) >= 60 } ?? true)) {
                WidgetCenter.shared.reloadAllTimelines()
                lastReload = now
            }
        } catch {
            widgetIssue = "Widget snapshot could not be saved."
        }
    }

    func controlMusicFromWidget(_ action: WidgetMusicAction) async throws {
        do {
            try await services.commandFromWidget(action)
        } catch {
            await refreshWidgetAfterMusicAction()
            throw error
        }
        await refreshWidgetAfterMusicAction()
    }

    private func refreshWidgetAfterMusicAction() async {
        if lastUpdate != nil {
            publish(forceWrite: true)
        } else if let url = CoreSnapshot.file, var snapshot = CoreSnapshot.read(from: url) {
            snapshot.music = services.musicReading
            snapshot.musicPlaying = services.musicPlaying
            snapshot.musicPosition = services.musicPosition
            snapshot.musicArtwork = services.musicArtwork
            do { try snapshot.write(to: url) }
            catch { widgetIssue = "Widget snapshot could not be saved." }
        } else {
            await refresh()
            publish()
        }
        MusicWidgetKinds.reload()
    }
}
