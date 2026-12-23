import AppKit
import AVFoundation
import IOBluetooth
import SwiftUI

// MARK: - Timer

extension FocusCycleController {
    /// The Timer module's reading for the dashboard and Overview.
    var reading: InstrumentReading {
        guard let progress else { return .init(value: "—", detail: "Ready", fraction: nil, notes: []) }
        let left = FocusExperienceView.time(progress.seconds(at: .now))
        let detail = progress.isTimer ? "Timer" : progress.stage == .rest ? "Break" : "Focus · round \(progress.round) of \(progress.plan.rounds)"
        return .init(value: left, detail: progress.deadline == nil ? detail + " · paused" : detail,
                     fraction: progress.fraction(at: .now), notes: [])
    }
}

@MainActor @Observable
final class TimerSoundSetting {
    static let shared = TimerSoundSetting()
    private static let key = DeskPreferenceKey.make("core-timer-sound")
    var on = UserDefaults.standard.object(forKey: key) as? Bool ?? true {
        didSet { UserDefaults.standard.set(on, forKey: Self.key) }
    }
}

enum TimerAlert {
    @MainActor static var playsSound: Bool { TimerSoundSetting.shared.on }
    @MainActor static func setPlaysSound(_ value: Bool) { TimerSoundSetting.shared.on = value }

    /// Symbol and words for the notch when a run ends.
    static func notice(for ended: FocusProgress) -> (String, String) {
        if ended.isTimer { return ("timer", "Time’s up") }
        if ended.stage == .rest { return ("brain.head.profile", "Break over · round \(min(ended.round + 1, ended.plan.rounds))") }
        if ended.single || ended.round >= ended.plan.rounds { return ("checkmark.circle.fill", "Focus done") }
        return ("cup.and.saucer.fill", "Break · \(ended.plan.breakMinutes) min")
    }

    @MainActor static func ring() {
        guard playsSound else { return }
        NSSound(named: "Glass")?.play()
    }
}

struct TimerTile: View {
    let model: CoreModel
    var compact = true
    var dense = false
    var engage: () -> Void = {}
    @Environment(\.coreFinish) private var finish
    @State private var custom = 20

    private static let quick = [1, 5, 10, 15, 25, 45]

    var body: some View {
        if let progress = model.focusCycle.progress {
            running(progress)
        } else {
            idle
        }
    }

    private func running(_ progress: FocusProgress) -> some View {
        VStack(spacing: dense ? 6 : 9) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let size: CGFloat = compact ? (dense ? 62 : 78) : 140
                ZStack {
                    Circle().stroke(Finish.line, lineWidth: compact ? 5 : 8)
                    Circle().trim(from: 0, to: progress.fraction(at: context.date))
                        .stroke(finish.signal, style: StrokeStyle(lineWidth: compact ? 5 : 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 1) {
                        Text(FocusExperienceView.time(progress.seconds(at: context.date)))
                            .font(.system(size: compact ? (dense ? 15 : 18) : 34, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text(label(progress)).font(.system(size: compact ? 9 : 12)).foregroundStyle(Finish.secondary).lineLimit(1)
                    }
                }
                .frame(width: size, height: size)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(label(progress)), \(FocusExperienceView.time(progress.seconds(at: context.date))) left")
            }
            HStack(spacing: 6) {
                Button {
                    engage()
                    if progress.deadline == nil { model.focusCycle.resume() } else { model.focusCycle.pause() }
                } label: { Image(systemName: progress.deadline == nil ? "play.fill" : "pause.fill") }
                    .accessibilityLabel(progress.deadline == nil ? "Resume" : "Pause")
                    .accessibilityIdentifier("timer-pause-resume")
                if progress.stage == .rest {
                    Button { engage(); model.focusCycle.skipBreak() } label: { Image(systemName: "forward.fill") }
                        .accessibilityLabel("Skip break").help("Skip break")
                }
                Button { engage(); model.endFocus() } label: { Image(systemName: "stop.fill") }
                    .accessibilityLabel("Stop").accessibilityIdentifier("timer-stop").help("Stop")
            }
            .buttonStyle(ControlButton(small: true))
        }
        .frame(maxWidth: .infinity)
    }

    private func label(_ progress: FocusProgress) -> String {
        if progress.isTimer { return progress.deadline == nil ? "Paused" : "Timer" }
        if progress.stage == .rest { return "Break" }
        return progress.plan.rounds > 1 ? "Focus \(progress.round)/\(progress.plan.rounds)" : "Focus"
    }

    private var idle: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 3)
        return VStack(alignment: .leading, spacing: dense ? 5 : 8) {
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(Self.quick, id: \.self) { minutes in
                    Button { engage(); model.focusCycle.startTimer(minutes: minutes) } label: {
                        Text("\(minutes)m").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ControlButton(small: true))
                    .accessibilityLabel("\(minutes) minute timer")
                    .accessibilityIdentifier("timer-\(minutes)")
                }
            }
            HStack(spacing: 5) {
                if !compact {
                    Stepper("\(custom) min", value: $custom, in: 1...180).fixedSize()
                    Button("Start") { model.focusCycle.startTimer(minutes: custom) }.buttonStyle(ControlButton(small: true))
                    Spacer()
                }
                Button {
                    engage(); _ = model.focusCycle.startCycle()
                } label: {
                    Label(compact ? "Pomodoro" : "Pomodoro · \(model.focusCycle.plan.minutes)/\(model.focusCycle.plan.breakMinutes)",
                          systemImage: "brain.head.profile").frame(maxWidth: compact ? .infinity : nil)
                }
                .buttonStyle(ControlButton(prominent: true, small: true))
                .help("\(model.focusCycle.plan.minutes) min focus, \(model.focusCycle.plan.breakMinutes) min break, \(model.focusCycle.plan.rounds) rounds")
                .accessibilityIdentifier("timer-pomodoro")
            }
            if !compact {
                Toggle("Play a sound when time is up", isOn: Binding(get: { TimerAlert.playsSound }, set: TimerAlert.setPlaysSound))
                    .font(.caption)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}

// MARK: - Headphones

/// Says in the notch when headphones or speakers connect over Bluetooth, with their battery when macOS knows it.
/// Opt-in, because macOS asks for Bluetooth access the first time.
@MainActor @Observable
final class HeadphonesWatcher: NSObject {
    static let shared = HeadphonesWatcher()
    private static let key = DeskPreferenceKey.make("core-headphone-notices")
    private(set) var enabled = UserDefaults.standard.bool(forKey: key)
    /// Last battery seen for each device name, lowest side for earbuds.
    private(set) var batteries: [String: Int] = [:]
    @ObservationIgnored var onNotice: ((NotchActivity) -> Void)?
    @ObservationIgnored private var connectNote: IOBluetoothUserNotification?
    @ObservationIgnored private var disconnectNotes: [String: IOBluetoothUserNotification] = [:]
    @ObservationIgnored private var quietUntil = Date.distantPast

    func start() { if enabled { begin() } }

    func setEnabled(_ value: Bool) {
        enabled = value
        UserDefaults.standard.set(value, forKey: Self.key)
        if value { begin() } else { end() }
    }

    private func begin() {
        guard connectNote == nil else { return }
        // macOS reports the devices already connected right away; those are not news.
        quietUntil = Date().addingTimeInterval(3)
        connectNote = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:fromDevice:)))
    }

    private func end() {
        connectNote?.unregister(); connectNote = nil
        disconnectNotes.values.forEach { $0.unregister() }; disconnectNotes = [:]
    }

    // macOS calls these two on a Bluetooth queue of its own, not on the main one: assuming the main one here closed the app.
    @objc nonisolated private func connected(_ note: IOBluetoothUserNotification, fromDevice device: IOBluetoothDevice) {
        nonisolated(unsafe) let device = device
        DispatchQueue.main.async { self.handleConnect(device) }
    }

    @objc nonisolated private func disconnected(_ note: IOBluetoothUserNotification, fromDevice device: IOBluetoothDevice) {
        nonisolated(unsafe) let device = device
        DispatchQueue.main.async { [self] in
            let id = device.addressString ?? ""
            disconnectNotes[id]?.unregister(); disconnectNotes[id] = nil
            guard Self.isAudio(device), let name = device.name else { return }
            onNotice?(NotchActivity(symbol: Self.symbol(for: name, connected: false), title: name, detail: "Disconnected"))
        }
    }

    private func handleConnect(_ device: IOBluetoothDevice) {
        guard Self.isAudio(device), let name = device.name else { return }
        let id = device.addressString ?? name
        if disconnectNotes[id] == nil {
            disconnectNotes[id] = device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:fromDevice:)))
        }
        if let level = Self.battery(of: device) { batteries[name] = level }
        guard Date() >= quietUntil else { return }
        let known = batteries[name]
        onNotice?(NotchActivity(symbol: Self.symbol(for: name, connected: true), title: name, detail: "Connected",
                                gauge: known.map { .ring($0) } ?? .none, tone: known.map(NotchActivity.tone(forCharge:)) ?? .plain))
        // Earbuds report their charge a moment after they connect.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.2))
            guard let self, device.isConnected(), let level = Self.battery(of: device) else { return }
            batteries[name] = level
            guard level != known else { return }
            onNotice?(NotchActivity(symbol: Self.symbol(for: name, connected: true), title: name, detail: "Connected",
                                    gauge: .ring(level), tone: NotchActivity.tone(forCharge: level)))
        }
    }

    static func isAudio(_ device: IOBluetoothDevice) -> Bool {
        device.deviceClassMajor == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorAudio)
    }

    /// IOBluetooth keeps these readings on the device object without public API; each is read only when present.
    static func battery(of device: IOBluetoothDevice) -> Int? {
        let keys = ["batteryPercentLeft", "batteryPercentRight", "batteryPercentSingle", "batteryPercentCombined"]
        let levels = keys.compactMap { key -> Int? in
            guard device.responds(to: NSSelectorFromString(key)),
                  let value = (device.value(forKey: key) as? NSNumber)?.intValue, (1...100).contains(value) else { return nil }
            return value
        }
        return levels.min()
    }

    static func symbol(for name: String, connected: Bool) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("beats") { return "beats.headphones" }
        return connected ? "headphones" : "headphones"
    }
}

// MARK: - Camera mirror

/// A small mirrored camera preview under the notch, for a look before a call. Nothing is recorded or saved.
@MainActor @Observable
final class CameraMirror: NSObject, NSWindowDelegate {
    static let shared = CameraMirror()
    private(set) var isOpen = false
    private(set) var message: String?
    @ObservationIgnored private var window: NSPanel?
    @ObservationIgnored private var session: AVCaptureSession?

    func toggle(below anchor: NSRect? = nil, on screen: NSScreen? = nil) {
        if isOpen { close(); return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: show(below: anchor, on: screen)
        case .notDetermined:
            NSApp.activate()
            nonisolated(unsafe) let screen = screen
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    if granted { CameraMirror.shared.show(below: anchor, on: screen) }
                    else { CameraMirror.shared.message = "Camera access is off for CoreWidgets." }
                }
            }
        default:
            message = "Camera access is off for CoreWidgets. Turn it on in System Settings."
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") { NSWorkspace.shared.open(url) }
        }
    }

    func close() {
        if let session {
            nonisolated(unsafe) let running = session
            DispatchQueue.global(qos: .userInitiated).async { running.stopRunning() }
        }
        session = nil
        window?.orderOut(nil); window = nil
        isOpen = false
    }

    private func show(below anchor: NSRect?, on screen: NSScreen?) {
        guard !isOpen else { return }
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else {
            message = "No camera is available."; return
        }
        let session = AVCaptureSession()
        session.sessionPreset = .high
        guard session.canAddInput(input) else { message = "The camera is busy."; return }
        session.addInput(input)
        let size = NSSize(width: 320, height: 200)
        let target = screen ?? NSScreen.main
        let frame: NSRect
        if let anchor {
            frame = NSRect(x: anchor.midX - size.width / 2, y: anchor.minY - size.height - 10, width: size.width, height: size.height)
        } else if let target {
            frame = NSRect(x: target.frame.midX - size.width / 2, y: target.visibleFrame.maxY - size.height - 12, width: size.width, height: size.height)
        } else { frame = NSRect(origin: .zero, size: size) }
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.title = "CoreWidgets Mirror"
        let host = NSHostingView(rootView: CameraMirrorView(session: session) { [weak self] in self?.close() })
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        panel.delegate = self
        panel.orderFrontRegardless()
        window = panel
        self.session = session
        message = nil
        isOpen = true
        nonisolated(unsafe) let running = session
        DispatchQueue.global(qos: .userInitiated).async { running.startRunning() }
    }
}

private struct CameraMirrorView: View {
    let session: AVCaptureSession
    let close: () -> Void
    @State private var hovering = false

    var body: some View {
        CameraPreview(session: session)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.18)) }
            .overlay(alignment: .topTrailing) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22).background(.black.opacity(0.55), in: Circle())
                }
                .buttonStyle(.plain).padding(8).opacity(hovering ? 1 : 0.6)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close Mirror")
            }
            .onHover { hovering = $0 }
            .accessibilityLabel("Camera mirror")
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer.frame = view.bounds
        view.layer?.addSublayer(layer)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

// MARK: - AirDrop

/// Sends files from Pocket with AirDrop. Keeps access to the files open until macOS has finished with them.
@MainActor
final class AirDropSender: NSObject, NSSharingServiceDelegate {
    static let shared = AirDropSender()
    private var open: [URL] = []

    var available: Bool { NSSharingService(named: .sendViaAirDrop) != nil }

    /// Returns false when AirDrop is unavailable or none of the items can be sent.
    @discardableResult func send(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else { return false }
        finish()
        open = urls.filter { $0.isFileURL && $0.startAccessingSecurityScopedResource() }
        service.delegate = self
        NSApp.activate()
        service.perform(withItems: urls)
        return true
    }

    private func finish() {
        open.forEach { $0.stopAccessingSecurityScopedResource() }
        open = []
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        MainActor.assumeIsolated { finish() }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        MainActor.assumeIsolated { finish() }
    }
}
