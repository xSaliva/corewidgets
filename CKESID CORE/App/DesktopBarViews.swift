import AppKit
import SwiftUI

struct DesktopBarFace: View {
    let bar: DesktopBarController
    let model: CoreModel
    let panel: QuickPanelController
    @State private var brandMenu = false
    @State private var appsMenu = false
    private var signal: Color { model.finish.signal }
    private let silver = Color(white: 0.78)

    private var vertical: Bool { bar.orientation == .vertical }

    var body: some View {
        Group {
            if vertical {
                VStack(spacing: 0) {
                    brandButton.frame(height: 36)
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            ForEach(bar.modules) { module in
                                VStack(spacing: 0) {
                                    Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1).padding(.horizontal, 10)
                                    tile(module).frame(height: module.preferredHeight - 1)
                                }
                            }
                        }
                    }.scrollIndicators(.hidden)
                    BarDragHandle(bar: bar).frame(height: 18).help("Drag Desktop Bar")
                    customizeButton.frame(height: 28)
                    resizeHandle.frame(height: 18)
                }.padding(.vertical, 7)
            } else {
                HStack(spacing: 0) {
                    brandButton
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(bar.modules) { module in
                                HStack(spacing: 0) {
                                    Rectangle().fill(Color.white.opacity(0.14)).frame(width: 1, height: 32)
                                    tile(module).frame(width: module.preferredWidth - 1)
                                }
                            }
                        }
                    }.scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
                    BarDragHandle(bar: bar).frame(width: 18, height: 36).help("Drag Desktop Bar")
                    customizeButton
                    resizeHandle.frame(width: 18, height: 36)
                }.padding(.horizontal, 7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [Color(red: 0.185, green: 0.19, blue: 0.207), Color(white: 0.075)],
                                   startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(LinearGradient(colors: [Color.white.opacity(0.36), Color.white.opacity(0.10)], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false) }
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .environment(\.coreFinish, model.finish)
        .accessibilityElement(children: .contain).accessibilityIdentifier("desktop-bar-face")
    }

    private var brandButton: some View {
        Button { brandMenu.toggle() } label: {
            CKesidMark().fill(signal).frame(width: 19, height: 17)
                .frame(width: 31, height: 36).contentShape(Rectangle())
        }.buttonStyle(BarButtonStyle()).accessibilityLabel("Desktop Bar menu").help("Desktop Bar menu")
            .popover(isPresented: $brandMenu, arrowEdge: vertical ? .trailing : .top) {
                VStack(alignment: .leading, spacing: 3) {
                    barAction("Edit Desktop Bar…", "slider.horizontal.3") { panel.showDashboardSheet(.bar) }
                    barAction("Open Dashboard", "macwindow") { panel.open(.overview) }
                    barAction("Desk Sessions…", "timer") { panel.showDashboardSheet(.sessions) }
                    Divider()
                    barAction(vertical ? "Make horizontal" : "Make vertical", vertical ? "rectangle" : "rectangle.portrait") {
                        bar.setOrientation(vertical ? .horizontal : .vertical)
                    }
                    barAction("Hide Desktop Bar", "eye.slash") { bar.setEnabled(false) }
                }.padding(6).frame(width: 178)
            }
    }
    private var customizeButton: some View {
        Button { panel.showDashboardSheet(.bar) } label: {
            Image(systemName: "slider.horizontal.3").frame(width: 28, height: 28)
        }.buttonStyle(BarButtonStyle()).accessibilityLabel("Customize Desktop Bar").help("Customize Desktop Bar")
    }
    private var resizeHandle: some View {
        BarResizeHandle(bar: bar).help("Drag to resize Desktop Bar")
            .accessibilityElement(children: .ignore).accessibilityLabel("Resize Desktop Bar")
            .accessibilityValue("\(Int((bar.scale * 100).rounded())) percent")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: bar.setScale(bar.scale + 0.05)
                case .decrement: bar.setScale(bar.scale - 0.05)
                @unknown default: break
                }
            }
    }

    @ViewBuilder private func tile(_ item: DesktopBarModule) -> some View {
        switch item {
        case .smart:
            TimelineView(.periodic(from: .now, by: 15)) { clock in smart(at: clock.date) }
        case .apps:
            let arrangement = vertical ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 3))
            arrangement {
                ForEach(Array(bar.apps.prefix(3))) { app in
                    Button { bar.activate(app) } label: {
                        VStack(spacing: 1) {
                            Image(nsImage: app.icon).resizable().frame(width: 30, height: 30)
                            Capsule().fill(app.isFrontmost ? signal : app.isRunning ? silver : Color.clear)
                                .frame(width: app.isFrontmost ? 9 : 3, height: 3)
                        }.frame(width: 32, height: 40)
                    }.buttonStyle(BarButtonStyle()).help(app.name).accessibilityLabel(app.name)
                    .contextMenu {
                        Button(app.isPinned ? "Unpin " + app.name : "Pin " + app.name) {
                            if app.isPinned { bar.unpin(app) } else { bar.pin(app) }
                        }
                    }
                }
                Button { appsMenu.toggle() } label: {
                    Image(systemName: "ellipsis").font(.system(size: 10, weight: .semibold))
                        .frame(width: 20, height: 32).contentShape(Rectangle())
                }.buttonStyle(BarButtonStyle()).accessibilityLabel("Applications").help("Applications")
                    .popover(isPresented: $appsMenu, arrowEdge: vertical ? .trailing : .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            if !bar.apps.isEmpty {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 2) {
                                        ForEach(bar.apps) { app in
                                            Button {
                                                appsMenu = false
                                                bar.activate(app)
                                            } label: {
                                                HStack {
                                                    Image(nsImage: app.icon).resizable().frame(width: 18, height: 18)
                                                    Text(app.name).lineLimit(1)
                                                    Spacer()
                                                }.padding(4).contentShape(Rectangle())
                                            }.buttonStyle(.plain)
                                        }
                                    }
                                }.frame(height: min(216, CGFloat(bar.apps.count) * 28))
                                Divider()
                            }
                            barAction("Pin application…", "pin") { bar.chooseApp() }
                        }.padding(6).frame(width: 180)
                    }
            }
        case .clock:
            TimelineView(.periodic(from: Calendar.current.dateInterval(of: .minute, for: .now)?.start ?? .now, by: 60)) { time in
                Button { panel.open(.calendar) } label: {
                    let arrangement = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 5))
                    arrangement {
                        BarClock(date: time.date, signal: signal).frame(width: 25, height: 25)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(time.date, format: .dateTime.weekday(.abbreviated).day()).font(.system(size: 8, weight: .medium)).foregroundStyle(silver)
                            Text(time.date, style: .time).font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                        }
                    }.padding(.horizontal, 4)
                }.buttonStyle(BarButtonStyle()).help("Open calendar")
            }
        case .music:
            let arrangement = vertical ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(spacing: 7))
            arrangement {
                Button { panel.open(.music) } label: {
                    if let data = model.services.musicArtwork, let image = NSImage(data: data) {
                        Image(nsImage: image).resizable().scaledToFill().frame(width: 35, height: 35)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    } else {
                        Image(systemName: "opticaldisc.fill").font(.system(size: 26)).foregroundStyle(silver)
                            .frame(width: 35, height: 35)
                    }
                }.buttonStyle(BarButtonStyle()).accessibilityLabel("Open Music")
                    .overlay(alignment: .bottom) {
                        if let duration = model.services.playback.duration, duration > 0 {
                            TimelineView(.animation(minimumInterval: 1, paused: !model.services.playback.isPlaying)) { _ in
                                let fraction = min(1, max(0, model.services.playback.position / duration))
                                Capsule().fill(.black.opacity(0.65)).frame(width: 29, height: 2)
                                    .overlay(alignment: .leading) { Capsule().fill(signal).frame(width: 29 * fraction) }
                            }.padding(.bottom, 3).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.services.playback.title ?? model.services.musicSource.title).font(.system(size: vertical ? 9 : 11, weight: .semibold)).lineLimit(vertical ? 2 : 1)
                    if model.services.musicAccess == .connected {
                        if !vertical, let artist = model.services.playback.artist, !artist.isEmpty {
                            Text(artist).font(.system(size: 9)).foregroundStyle(silver).lineLimit(1)
                        }
                        HStack(spacing: 3) {
                            transport(.previous, "backward.end.fill", "Previous track")
                            transport(.toggle, model.services.musicPlaying == true ? "pause.fill" : "play.fill", model.services.musicPlaying == true ? "Pause" : "Play")
                            transport(.next, "forward.end.fill", "Next track")
                        }
                    } else {
                        Button("Connect player") { panel.open(.music) }.font(.caption2).buttonStyle(.plain).foregroundStyle(signal)
                    }
                }
                if !vertical { Spacer(minLength: 0) }
            }.padding(.horizontal, vertical ? 5 : 10)
        case .sound:
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Button { model.toggleMute() } label: {
                        Image(systemName: model.audio.muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 24, height: 20)
                    }.buttonStyle(BarButtonStyle()).disabled(!model.audio.muteAdjustable)
                    .accessibilityLabel(model.audio.muted == true ? "Unmute" : "Mute")
                    Spacer()
                    Text(model.displayVolume.map { "\(Measures.percent($0))%" } ?? "—").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                }
                Slider(value: Binding(get: { model.displayVolume ?? 0 }, set: model.setVolume), in: 0...1)
                    .labelsHidden().controlSize(.mini).tint(signal).disabled(!model.audio.adjustable)
                    .accessibilityLabel("Output volume").accessibilityIdentifier("bar-volume")
            }.padding(.horizontal, vertical ? 9 : 12)
        case .power:
            Button { panel.open(.power) } label: {
                ZStack {
                    Circle().stroke(silver.opacity(0.22), lineWidth: 3)
                    Circle().trim(from: 0, to: CGFloat(model.battery?.percent ?? 0) / 100)
                        .stroke(signal, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text(model.battery?.percent.map { String($0) } ?? "—").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                }.frame(width: 35, height: 35)
            }.buttonStyle(BarButtonStyle()).accessibilityLabel("Battery " + (model.battery?.percent.map { "\($0) percent" } ?? "unavailable"))
                .help(model.battery?.state ?? "Power")
        case .session:
            TimelineView(.periodic(from: .now, by: 15)) { clock in
                let progress = model.focusCycle.progress
                Button { panel.showDashboardSheet(.sessions) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Label(progress?.stage == .rest ? "Break" : "Session", systemImage: "timer").font(.system(size: 10)).foregroundStyle(silver)
                        if let end = progress?.deadline { Text(end, style: .timer).monospacedDigit().foregroundStyle(signal) }
                        else if let progress { Text(progress.waiting ? "Ready" : "Paused").foregroundStyle(signal) }
                        else { Text("Set up").foregroundStyle(.white) }
                    }.font(.system(size: 13, weight: .semibold)).frame(maxWidth: 72, alignment: .leading)
                }.buttonStyle(BarButtonStyle()).help("Desk Sessions")
            }
        }
    }

    @ViewBuilder private func smart(at now: Date) -> some View {
        if let event = AgendaEvent.onDesk(model.services.workAgenda, at: now),
           event.start.timeIntervalSince(now) <= 10 * 60 {
            smartButton(event.start <= now ? "ON NOW" : "UP NEXT", event.title, "calendar", action: {
                if let meeting = event.meetingURL { NSWorkspace.shared.open(meeting) }
                else { panel.open(.calendar) }
            })
        } else if let power = model.battery, let level = power.percent, level <= 20, power.state == "On battery" {
            smartButton("ON BATTERY", "\(level)% remaining", "battery.25percent") { panel.open(.power) }
        } else if let focus = model.focusSession, focus.isActive(at: now) {
            let mins = Int(ceil(focus.end.timeIntervalSince(now) / 60))
            smartButton(focus.deskName?.uppercased() ?? "FOCUS", "\(mins) min left", "timer") { panel.showDashboardSheet(.sessions) }
        } else if !bar.modules.contains(.music), model.services.musicPlaying == true, let title = model.services.playback.title {
            smartButton("PLAYING", title, "waveform") { panel.open(.music) }
        } else {
            smartButton("DESK SESSION", "Set up a session", "timer") { panel.showDashboardSheet(.sessions) }
        }
    }

    private func smartButton(_ label: String, _ detail: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let arrangement = vertical ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(spacing: 8))
            arrangement {
                Image(systemName: icon).foregroundStyle(signal)
                VStack(alignment: .leading, spacing: 3) {
                    Text(label).font(.system(size: 8, weight: .semibold)).tracking(0.8).foregroundStyle(silver)
                    Text(detail).font(.system(size: vertical ? 10 : 12, weight: .semibold)).lineLimit(vertical ? 2 : 1)
                }
                if !vertical { Spacer(minLength: 0) }
            }.padding(.horizontal, vertical ? 6 : 10)
        }.buttonStyle(BarButtonStyle()).help(detail).accessibilityLabel(label + ", " + detail)
    }

    private func barAction(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button {
            brandMenu = false
            appsMenu = false
            action()
        } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading)
                .padding(6).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func transport(_ action: PlaybackAction, _ icon: String, _ label: String) -> some View {
        Button { _ = model.services.command(action) } label: {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 18)
        }.buttonStyle(BarButtonStyle()).disabled(model.services.musicBusy).accessibilityLabel(label).help(label)
    }
}

private struct BarDragHandle: NSViewRepresentable {
    let bar: DesktopBarController
    func makeNSView(context: Context) -> Handle { Handle(bar: bar) }
    func updateNSView(_ nsView: Handle, context: Context) {}
    final class Handle: NSView {
        let bar: DesktopBarController
        init(bar: DesktopBarController) { self.bar = bar; super.init(frame: .zero); setAccessibilityLabel("Move Desktop Bar") }
        required init?(coder: NSCoder) { nil }
        override var acceptsFirstResponder: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        private var start: CGPoint?
        private var origin: CGPoint?
        override func mouseDown(with event: NSEvent) {
            start = event.cgEvent?.location
            origin = window?.frame.origin
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start, let origin, let window, let point = event.cgEvent?.location else { return }
            window.setFrameOrigin(CGPoint(x: origin.x + point.x - start.x, y: origin.y + start.y - point.y))
        }
        override func mouseUp(with event: NSEvent) {
            start = nil
            origin = nil
            bar.finishDragging()
        }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.white.withAlphaComponent(0.35).setFill()
            for x in [bounds.midX-2, bounds.midX+2] {
                for y in stride(from: bounds.midY-5, through: bounds.midY+5, by: 5) {
                    NSBezierPath(ovalIn: NSRect(x: x, y: y, width: 1.5, height: 1.5)).fill()
                }
            }
        }
    }
}

private struct BarResizeHandle: NSViewRepresentable {
    let bar: DesktopBarController
    func makeNSView(context: Context) -> Handle { Handle(bar: bar) }
    func updateNSView(_ view: Handle, context: Context) {}
    final class Handle: NSView {
        let bar: DesktopBarController
        private var start: CGPoint?
        private var initialScale = 1.0
        init(bar: DesktopBarController) { self.bar = bar; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: bar.orientation == .vertical ? .resizeUpDown : .resizeLeftRight) }
        override func mouseDown(with event: NSEvent) {
            start = event.cgEvent?.location
            initialScale = bar.scale
            bar.beginResizing()
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start, let point = event.cgEvent?.location else { return }
            let delta = bar.orientation == .vertical ? point.y - start.y : point.x - start.x
            bar.previewScale(initialScale + delta / bar.unscaledLength)
        }
        override func mouseUp(with event: NSEvent) {
            start = nil
            bar.finishResizing()
        }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.white.withAlphaComponent(0.4).setStroke()
            let path = NSBezierPath()
            for offset in [-3.0, 2.0] {
                path.move(to: CGPoint(x: bounds.midX - 4 + offset, y: bounds.midY - 4))
                path.line(to: CGPoint(x: bounds.midX + 4 + offset, y: bounds.midY + 4))
            }
            path.lineWidth = 1
            path.stroke()
        }
    }
}

private struct BarClock: View {
    let date: Date
    let signal: Color
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = size.width / 2 - 1
            let face = Path(ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: 0.6, dy: 0.6))
            context.fill(face, with: .color(.black.opacity(0.4)))
            context.stroke(face, with: .color(.white.opacity(0.32)), lineWidth: 1)
            func point(_ turns: Double, _ length: CGFloat) -> CGPoint {
                CGPoint(x: center.x + sin(turns * 2 * .pi) * length, y: center.y - cos(turns * 2 * .pi) * length)
            }
            func line(_ start: CGPoint, _ end: CGPoint, width: CGFloat, color: Color) {
                var path = Path()
                path.move(to: start)
                path.addLine(to: end)
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            for i in 0..<12 { let t = Double(i) / 12; line(point(t, radius - 2), point(t, radius), width: 0.8, color: .white.opacity(0.58)) }
            let components = Calendar.current.dateComponents([.hour,.minute], from: date)
            let minute = Double(components.minute ?? 0) / 60
            line(center, point((Double(components.hour ?? 0) + minute) / 12, radius * 0.5), width: 1.5, color: .white)
            line(center, point(minute, radius * 0.76), width: 1, color: signal)
        }.accessibilityHidden(true)
    }
}

private struct BarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.64 : 1)
    }
}

struct DesktopBarScaleControl: View {
    let bar: DesktopBarController
    var identifier = "desktop-bar-size"
    var willChange: () -> Void = {}
    @State private var adjusting = false
    var body: some View {
        HStack {
            Text("Size")
            Slider(value: Binding(get: { bar.scale }, set: { value in
                if adjusting { bar.previewScale(value) }
                else { willChange(); bar.setScale(value) }
            }), in: 0.65...1.6, step: 0.05) { active in
                if active { willChange(); bar.beginResizing() }
                else { bar.finishResizing() }
                adjusting = active
            }.accessibilityLabel("Desktop Bar size").accessibilityIdentifier(identifier)
            Text("\(Int((bar.scale * 100).rounded()))%").monospacedDigit().frame(width: 42, alignment: .trailing)
        }
    }
}

struct DesktopBarSettings: View {
    let bar: DesktopBarController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.coreFinish) private var finish
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Desktop Bar", systemImage: "dock.rectangle").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Toggle("Show Desktop Bar", isOn: Binding(get: { bar.enabled }, set: bar.setEnabled))
                .toggleStyle(.switch).accessibilityIdentifier("desktop-bar-toggle")
            Picker("Mode", selection: Binding(get: { bar.mode }, set: bar.setMode)) {
                ForEach(DesktopBarMode.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("desktop-bar-mode")
            if bar.mode == .dock {
                HStack {
                    Text("Use the bar as your launcher. To reclaim the bottom edge, turn on automatic Dock hiding in macOS.")
                        .font(.caption).foregroundStyle(Finish.secondary)
                    Button("Dock settings…", action: bar.openDockSettings)
                }
            } else {
                Text("Sits on the desktop and moves out of the way in full screen.")
                    .font(.caption).foregroundStyle(Finish.secondary)
            }
            Picker("Orientation", selection: Binding(get: { bar.orientation }, set: bar.setOrientation)) {
                ForEach(DesktopBarOrientation.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("desktop-bar-orientation")
            DesktopBarScaleControl(bar: bar)
            Text("Drag the dotted grip to move the bar anywhere. Drag its resize grip to change size.")
                .font(.caption).foregroundStyle(Finish.secondary)
            HStack {
                Picker("Display", selection: Binding(get: { bar.display }, set: bar.setDisplay)) {
                    ForEach(DesktopBarDisplay.allCases) { Text($0.title).tag($0) }
                }
                Picker("Align", selection: Binding(get: { bar.placement }, set: bar.setPlacement)) {
                    ForEach(DesktopBarPlacement.allCases) { Text($0.title).tag($0) }
                }
            }
            Divider()
            HStack {
                Text("Instruments").font(.headline)
                Spacer()
                Button("Pin app…", action: bar.chooseApp)
            }
            let choices = bar.modules + DesktopBarModule.allCases.filter { !bar.modules.contains($0) }
            VStack(spacing: 0) {
                ForEach(choices) { item in
                    let active = bar.modules.contains(item)
                    HStack {
                        Image(systemName: item.icon).frame(width: 22).foregroundStyle(active ? Finish.text : Finish.secondary)
                        Text(item.title)
                        Spacer()
                        if let index = bar.modules.firstIndex(of: item) {
                            Button { bar.move(item, by: -1) } label: { Image(systemName: "chevron.up") }
                                .disabled(index == 0).accessibilityLabel("Move " + item.title + " left")
                            Button { bar.move(item, by: 1) } label: { Image(systemName: "chevron.down") }
                                .disabled(index == bar.modules.count - 1).accessibilityLabel("Move " + item.title + " right")
                        }
                        Toggle(item.title, isOn: Binding(get: { bar.modules.contains(item) }, set: { _ in bar.toggle(item) }))
                            .toggleStyle(.switch).labelsHidden().controlSize(.small)
                            .disabled(active && (bar.modules.count == 1 || (item == .apps && bar.mode == .dock)))
                            .accessibilityIdentifier("bar-toggle-" + item.rawValue)
                    }.font(.callout).padding(.horizontal, 10).frame(height: 32)
                }
            }.padding(.vertical, 4).background(Finish.hover, in: RoundedRectangle(cornerRadius: 9))
            if bar.modules.contains(.smart) {
                Text("Smart shows a nearby meeting, low battery, an active session or the current track.")
                    .font(.caption).foregroundStyle(Finish.secondary)
            }
            if let issue = bar.issue { Text(issue).font(.caption).foregroundStyle(Finish.secondary) }
        }.padding(22).frame(width: 448).background(Finish.surface)
    }
}
