import AppKit
import CoreGraphics
import Darwin
import IOKit.ps
import SwiftUI
import notify

// Notch panel window, hosting view and SwiftUI surfaces. The controller is in QuickPanel.swift.

final class QuickPanelWindow: NSPanel {
    var dismiss: (() -> Void)?
    var allowsKey = true
    var usesExplicitFrame = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        usesExplicitFrame ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    override func cancelOperation(_ sender: Any?) {
        dismiss?()
    }
}

final class QuickPanelHostingView<Content: View>: NSView {
    init(rootView: Content) {
        super.init(frame: .zero)
        let hosted = NSHostingView(rootView: rootView)
        hosted.autoresizingMask = [.width, .height]
        hosted.frame = bounds
        addSubview(hosted)
        registerForDraggedTypes([.fileURL, .URL, .string])
    }
    required init?(coder: NSCoder) { nil }
    var pointerChanged: ((Bool) -> Void)?
    var dragEntered: (() -> Void)?
    var dropURLs: (([URL]) -> Void)?
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        guard pointerChanged != nil else { return }
        let tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .inVisibleRect, .activeAlways],
                                      owner: self)
        addTrackingArea(tracking)
        self.tracking = tracking
    }

    override func mouseEntered(with event: NSEvent) { pointerChanged?(true) }
    override func mouseMoved(with event: NSEvent) { pointerChanged?(true) }
    override func mouseExited(with event: NSEvent) { pointerChanged?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard dropURLs != nil, !PocketInput.urls(from: sender.draggingPasteboard).isEmpty else { return [] }
        dragEntered?(); return .copy
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = PocketInput.urls(from: sender.draggingPasteboard)
        guard !urls.isEmpty, let dropURLs else { return false }
        dropURLs(urls); return true
    }
}

struct NotchBridge: View {
    let controller: QuickPanelController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let top = controller.notch?.bridge.height ?? 32
        let dropped = controller.glance?.drops == true
        let radius: CGFloat = controller.expanded ? 0 : dropped ? 22 : 9
        VStack(spacing: 0) {
            row.frame(height: top)
            if let glance = controller.glance, glance.drops {
                NotchIsland(glance: glance, finish: controller.finish)
                    .frame(height: QuickPanelController.dropHeight)
                    .contentShape(Rectangle())
                    .onTapGesture { controller.toggleFromNotch() }
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .id(glance.islandKey)
            }
        }
        .frame(maxWidth: .infinity)
        .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius))
        .frame(maxHeight: .infinity, alignment: .top)
        .clipped()
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.78), value: dropped)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(controller.expanded ? "Toggle CoreWidgets Notch" : "Open CoreWidgets Notch")
        .accessibilityValue(controller.glance?.title ?? (controller.liveMeeting.map { "Next meeting: \($0.title)" } ?? (controller.liveTimer != nil ? "Timer running" : "")))
        .accessibilityActions { if let meeting = joinable { Button("Join \(meeting.title)", action: controller.joinMeeting) } }
        .accessibilityIdentifier("core-notch-control")
    }

    @ViewBuilder private var row: some View {
        let shoulder = controller.notch?.shoulderWidth ?? 24
        Button {
            controller.toggleFromNotch()
        } label: {
            HStack(spacing: 0) {
                if let glance = controller.glance, !glance.drops {
                    HStack(spacing: 5) {
                        switch glance {
                        case let .track(_, bytes):
                            if let image = bytes.flatMap(NSImage.init(data:)) {
                                Image(nsImage: image).resizable().scaledToFill().frame(width: 17, height: 17)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            } else { Image(systemName: "music.note") }
                        case let .notice(icon, _): Image(systemName: icon)
                        case .brightness: Image(systemName: "sun.max.fill")
                        case let .sound(_, muted):
                            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        case let .activity(activity): Image(systemName: activity.symbol)
                        }
                        Text(glance.title).lineLimit(1).truncationMode(.tail)
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 4).frame(width: shoulder + controller.glanceExtension)
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        if let level = glance.level {
                            Capsule().fill(.white.opacity(0.22)).frame(width: 40, height: 3)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(controller.finish.signal).frame(width: CGFloat(level) * 0.4)
                                }
                        }
                        CKesidMark().fill(.white).frame(width: 13, height: 13)
                    }
                    .frame(width: shoulder + controller.glanceExtension)
                } else if let meeting = controller.liveMeeting {
                    HStack(spacing: 4) {
                        Image(systemName: "video.fill")
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(MeetingSchedule.countdown(to: meeting.start, at: context.date)).monospacedDigit().fixedSize()
                        }.fixedSize()
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 4).frame(width: shoulder + controller.glanceExtension)
                    Spacer(minLength: 0)
                } else if let timer = controller.liveTimer {
                    HStack(spacing: 4) {
                        Image(systemName: timer.isTimer ? "timer" : timer.stage == .rest ? "cup.and.saucer.fill" : "brain.head.profile")
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(FocusExperienceView.time(timer.seconds(at: context.date))).monospacedDigit().fixedSize()
                        }.fixedSize()
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 4).frame(width: shoulder + controller.glanceExtension)
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Capsule().fill(.white.opacity(0.22)).frame(width: 40, height: 3)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(controller.finish.signal).frame(width: 40 * timer.fraction(at: context.date))
                                }
                        }
                        CKesidMark().fill(.white).frame(width: 13, height: 13)
                    }
                    .frame(width: shoulder + controller.glanceExtension)
                } else {
                    Image(systemName: controller.isPinned ? "pin.fill" : controller.expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 7, weight: .semibold)).frame(width: shoulder)
                    Spacer(minLength: 0)
                    CKesidMark(spread: controller.expanded && !reduceMotion ? 1.35 : 0)
                        .fill(.white).frame(width: 15, height: 15).frame(width: shoulder)
                        .animation(reduceMotion ? nil : .spring(response: 0.27, dampingFraction: 0.79), value: controller.expanded)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Beside the notch button, not inside it, so a click on Join never also opens the panel.
        .overlay(alignment: .trailing) {
            if let meeting = joinable {
                Button(action: controller.joinMeeting) {
                    Text("Join").font(.system(size: 10, weight: .bold)).foregroundStyle(controller.finish.activeInk)
                        .padding(.horizontal, 12).padding(.vertical, 3)
                        .background(controller.finish.signal, in: Capsule())
                        .padding(.horizontal, 6).frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Join \(meeting.title)")
                .frame(width: shoulder + controller.glanceExtension)
            }
        }
    }

    /// The meeting whose Join button is showing. A short notice beside the notch takes the space for a moment.
    private var joinable: AgendaEvent? {
        if let glance = controller.glance, !glance.drops { return nil }
        return controller.liveMeeting
    }
}


/// The island that drops below the closed notch: volume and brightness as a segmented bar, other moments as an icon,
/// two lines and a gauge.
struct NotchIsland: View {
    let glance: QuickPanelController.Glance
    let finish: CoreFinish
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        HStack(spacing: 11) {
            switch glance {
            case let .sound(level, muted):
                levelRow(symbol: muted ? "speaker.slash.fill" : (level ?? 0) < 34 ? "speaker.wave.1.fill" : "speaker.wave.3.fill",
                         level: muted ? 0 : level ?? 0, label: muted ? "Muted" : "\(level ?? 0)")
            case let .brightness(level):
                levelRow(symbol: level < 40 ? "sun.min.fill" : "sun.max.fill", level: level, label: "\(level)")
            case let .activity(activity):
                Image(systemName: activity.symbol)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(activity.tone == .plain || activity.gauge.isRing ? Color.white : color(activity.tone))
                    .frame(width: 30)
                    .symbolEffect(.bounce, value: reduceMotion ? false : shown)
                VStack(alignment: .leading, spacing: 1) {
                    Text(activity.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if !activity.detail.isEmpty {
                        Text(activity.detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                gauge(activity)
            case .track, .notice:
                EmptyView()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { shown = true }
    }

    private func levelRow(symbol: String, level: Int, label: String) -> some View {
        let segments = 16
        let lit = Int((Double(level) / 100 * Double(segments)).rounded())
        return Group {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 26)
                .contentTransition(.symbolEffect(.replace))
            HStack(spacing: 3) {
                ForEach(0..<segments, id: \.self) { index in
                    Capsule().fill(index < lit ? Color.white : Color.white.opacity(0.16)).frame(height: 4)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: lit)
            Text(label).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .frame(minWidth: 30, alignment: .trailing)
        }
    }

    @ViewBuilder
    private func gauge(_ activity: NotchActivity) -> some View {
        switch activity.gauge {
        case .none:
            EmptyView()
        case let .ring(level):
            let tint = color(activity.tone)
            ZStack {
                Circle().stroke(tint.opacity(0.22), lineWidth: 3.5)
                Circle().trim(from: 0, to: shown ? CGFloat(level) / 100 : 0)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.8).delay(0.15), value: shown)
                Text("\(level)").font(.system(size: 12, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(tint)
            }
            .frame(width: 32, height: 32)
        case let .battery(level, charging):
            let tint = color(activity.tone)
            HStack(spacing: 1.5) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(tint.opacity(0.55), lineWidth: 1.5)
                    RoundedRectangle(cornerRadius: 3).fill(tint)
                        .frame(width: max(3, 32 * CGFloat(shown ? level : 0) / 100))
                        .padding(3)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.7).delay(0.1), value: shown)
                    if charging {
                        Image(systemName: "bolt.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .shadow(color: tint, radius: 1)
                    }
                }
                .frame(width: 40, height: 20)
                Capsule().fill(tint.opacity(0.55)).frame(width: 2.5, height: 7)
            }
            .shadow(color: charging ? tint.opacity(shown ? 0.55 : 0) : .clear, radius: 8)
            .animation(reduceMotion || !charging ? nil : .easeInOut(duration: 1).repeatForever(autoreverses: true), value: shown)
        }
    }

    private func color(_ tone: NotchActivity.Tone) -> Color {
        switch tone {
        case .plain: .white
        case .signal: finish.signal
        case .good: Color(.sRGB, red: 0.27, green: 0.86, blue: 0.45)
        case .warning: Color(.sRGB, red: 1, green: 0.66, blue: 0.2)
        case .critical: Color(.sRGB, red: 1, green: 0.32, blue: 0.3)
        }
    }
}

extension NotchActivity.Gauge {
    var isRing: Bool { if case .ring = self { true } else { false } }
}

extension QuickPanelController.Glance {
    /// A new island for a new kind of moment; the same kind (volume steps) keeps its island and only moves the bar.
    var islandKey: String {
        switch self {
        case .sound: "sound"
        case .brightness: "brightness"
        case let .activity(activity): activity.symbol + activity.title
        case .track, .notice: title
        }
    }
}

struct NotchPresetPicker: View {
    let controller: QuickPanelController

    var body: some View {
        Picker("Layout", selection: Binding(get: { controller.presets.selectedID }, set: { controller.selectPreset($0) })) {
            ForEach(controller.presets.all) { preset in
                Text(preset.name).tag(String?.some(preset.id))
            }
            Text("Manual Layout").tag(String?.none)
        }
        .pickerStyle(.inline)
    }
}

struct QuickPanelSurface: View {
    private enum PresetNameEdit {
        case save
        case rename(String)

        var existingID: String? {
            if case .rename(let id) = self { return id }
            return nil
        }
    }

    let controller: QuickPanelController
    let model: CoreModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var inheritedScheme
    @State private var nameEdit: PresetNameEdit?
    @State private var presetName = ""
    @State private var presetToRemove: NotchPreset?
    @FocusState private var nameFocused: Bool
    private var attached: Bool { controller.notch != nil }
    private var compactStrip: Bool { controller.layout.usesCompactStrip }
    private var customBackdrop: Bool { controller.backdrop != .black }
    private var graphite: Bool { controller.showsMusicAndSound }
    private var panelTitle: String {
        if controller.showingPocket { return "Pocket" }
        if controller.editingLayout { return "Notch Modules" }
        let preset = controller.presets.selected
        if graphite, preset == nil || preset?.id == "music" { return "Music + Sound" }
        return preset?.name ?? "CoreWidgets"
    }

    var body: some View {
        bodyPanel
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                let shape = RoundedRectangle(cornerRadius: attached ? 18 : 22)
                if customBackdrop {
                    EmptyView()
                } else if graphite {
                    GraphitePanelSurface(radius: attached ? 18 : 22)
                } else {
                    shape.fill(Finish.surface)
                }
            }
            .overlay {
                if !graphite && !attached && !customBackdrop {
                    RoundedRectangle(cornerRadius: 22).strokeBorder(Finish.line)
                }
            }
            .padding(attached ? 3 : 0)
            .background {
                if customBackdrop {
                    NotchBackdropLayer(backdrop: controller.backdrop, tint: controller.backdropTint, picture: controller.backdropPicture)
                        .clipShape(RoundedRectangle(cornerRadius: 22))
                } else if attached {
                    RoundedRectangle(cornerRadius: 22).fill(.black)
                }
            }
            .foregroundStyle(Finish.text)
            .environment(\.coreFinish, model.finish)
            .environment(\.colorScheme, customBackdrop ? .dark : controller.panelAppearance.scheme ?? inheritedScheme)
            .onChange(of: model.appearance) { _, _ in controller.applyPanelAppearance() }
            .scaleEffect(x: controller.expanded ? 1 : 0.985,
                         y: controller.expanded ? 1 : 0.91, anchor: .top)
            .opacity(controller.expanded ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: controller.expanded)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Notch")
            .accessibilityIdentifier("core-quick-panel")
            .onChange(of: controller.editingLayout) { _, editing in
                if !editing {
                    nameEdit = nil
                    presetToRemove = nil
                }
            }
    }

    private var bodyPanel: some View {
        VStack(alignment: .leading, spacing: graphite ? 8 : 10) {
            header
            if controller.editingLayout {
                editor
            } else if controller.showingPocket {
                PocketView(pocket: controller.pocket)
            } else if graphite {
                musicAndSound
            } else if controller.layout.modules.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your notch is empty").font(.headline)
                    Button("Choose Modules") { controller.toggleEditor() }
                        .buttonStyle(ControlButton(prominent: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else if compactStrip {
                ScrollView(.horizontal) {
                    HStack(spacing: QuickPanelMetrics.spacing) {
                        ForEach(controller.layout.modules) { module in
                            tile(module).frame(width: QuickPanelMetrics.compactWidth)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .accessibilityIdentifier("notch-compact-strip")
            } else {
                HStack(spacing: QuickPanelMetrics.spacing) {
                    ForEach(controller.layout.modules) { tile($0) }
                }
            }
        }
        .padding(graphite ? 11 : 13)
    }

    private var musicAndSound: some View {
        MusicAndSound(model: model, surface: .notch, visible: controller.expanded,
                      soundFirst: controller.layout.modules.first == .audio,
                      recordController: controller,
                      engage: controller.pinWhileInteracting)
            .accessibilityIdentifier("notch-music-sound")
    }

    private var header: some View {
        HStack(spacing: 8) {
            CoreMark()
                .scaleEffect(graphite ? 0.73 : 1)
                .frame(width: graphite ? 23 : 30, height: graphite ? 23 : 30)
            // The title steps aside when the buttons need the room, rather than being cut off.
            ViewThatFits(in: .horizontal) {
                Text(panelTitle).fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
                .font(.system(size: graphite ? 13 : 15, weight: .semibold))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("notch-panel-title")
            Spacer()
            let shortcuts = controller.shortcuts.items(controller.presets.selectedID)
            if !controller.editingLayout && !controller.showingPocket && !shortcuts.isEmpty {
                Menu {
                    ForEach(shortcuts) { item in Button(item.name) { controller.shortcuts.launch(item) } }
                } label: {
                    Image(systemName: "square.grid.2x2")
                }
                .menuStyle(.borderlessButton).fixedSize().help("Open an app from this layout")
                .accessibilityLabel("App Shortcuts").accessibilityIdentifier("notch-shortcuts")
            }
            if !controller.editingLayout && !controller.showingPocket && controller.presets.selectedID == "work" {
                FocusDeskButton(model: model, engage: controller.pinWhileInteracting)
            }
            if !controller.editingLayout && !controller.showingPocket {
                Button { controller.openAssistant() } label: { Image(systemName: "sparkles") }
                    .buttonStyle(ControlButton(small: graphite)).accessibilityLabel("Ask Claude")
                    .accessibilityIdentifier("notch-ask-claude").help("Ask Claude")
                Button { controller.toggleCameraMirror() } label: {
                    Image(systemName: CameraMirror.shared.isOpen ? "web.camera.fill" : "web.camera")
                }
                    .buttonStyle(ControlButton(small: graphite)).accessibilityLabel("Camera Mirror")
                    .accessibilityIdentifier("notch-mirror").help("Camera Mirror: check how you look before a call")
            }
            if !controller.editingLayout {
                Button { controller.togglePocket() } label: { Image(systemName: controller.showingPocket ? "arrow.left" : "tray") }
                    .buttonStyle(ControlButton(small: graphite)).accessibilityLabel(controller.showingPocket ? "Back to instruments" : "Open Pocket")
                    .accessibilityIdentifier("notch-pocket").help("Pocket")
                if graphite {
                    MusicAppearanceMenu(services: model.services, surface: .notch,
                                        placeOnDesktop: controller.placeRecordOnDisplay,
                                        engage: controller.pinWhileInteracting)
                }
                if attached && controller.opensOnHover {
                    Button { controller.togglePin() } label: {
                        Image(systemName: controller.isPinned ? "pin.fill" : "pin")
                    }
                    .buttonStyle(ControlButton(small: graphite))
                    .accessibilityLabel(controller.isPinned ? "Return to Hover" : "Pin Notch")
                    .accessibilityIdentifier("quick-panel-pin")
                    .help(controller.isPinned ? "Return to Hover" : "Keep the Notch open")
                }
                Button {
                    controller.open(.overview)
                } label: {
                    Image(systemName: "macwindow")
                }
                .buttonStyle(ControlButton(small: graphite)).accessibilityLabel("Open Dashboard").help("Open Dashboard")
            }
            Button {
                controller.toggleEditor()
            } label: {
                if controller.editingLayout {
                    Text("Done")
                } else {
                    Image(systemName: "slider.horizontal.3")
                }
            }
            .buttonStyle(ControlButton(prominent: controller.editingLayout, small: graphite))
            .accessibilityLabel(controller.editingLayout ? "Done" : "Customize Notch")
            .accessibilityIdentifier("customize-notch")
            .help(controller.editingLayout ? "Close module editor" : "Customize Notch")
            Button {
                controller.close()
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(ControlButton(small: graphite))
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close Notch")
            .accessibilityIdentifier("close-quick-panel")
        }
    }

    private var editor: some View {
        let active = controller.layout.modules
        let off = Module.panelModules.filter { !active.contains($0) }
        return VStack(alignment: .leading, spacing: 9) {
            presetBar
            if let nameEdit {
                presetNameEditor(nameEdit)
            } else if let presetToRemove {
                HStack {
                    Text("Delete \(presetToRemove.name)?")
                        .font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Cancel") { self.presetToRemove = nil }.buttonStyle(ControlButton())
                    Button("Delete") {
                        controller.removePreset(presetToRemove.id)
                        self.presetToRemove = nil
                    }
                    .buttonStyle(ControlButton(prominent: true))
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(active + off) { module in
                        editorRow(module, position: active.firstIndex(of: module), count: active.count)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var presetBar: some View {
        HStack(spacing: 8) {
            Menu {
                NotchPresetPicker(controller: controller)
                if !controller.presets.custom.isEmpty {
                    Divider()
                    Menu("Manage layouts") {
                        ForEach(controller.presets.custom) { preset in
                            Menu(preset.name) {
                                Button("Rename…") {
                                    presetToRemove = nil
                                    presetName = preset.name
                                    nameEdit = .rename(preset.id)
                                }
                                Button("Update from Current Layout") { controller.updatePreset(preset.id) }
                                    .disabled(PanelLayout(preset.modules) == controller.layout)
                                Button("Delete…", role: .destructive) {
                                    nameEdit = nil
                                    presetToRemove = preset
                                }
                            }
                        }
                    }
                }
            } label: {
                Label(controller.presets.selected?.name ?? "Manual Layout", systemImage: "rectangle.3.group")
                    .lineLimit(1)
            }
            .accessibilityIdentifier("notch-preset-picker")
            .help("Switch or manage layouts")
            Spacer(minLength: 4)
            Button("Save layout…") {
                presetToRemove = nil
                presetName = ""
                nameEdit = .save
            }
            .buttonStyle(ControlButton())
            .accessibilityIdentifier("notch-save-preset")
        }
    }

    private func presetNameEditor(_ edit: PresetNameEdit) -> some View {
        let canSave = controller.presets.canSaveName(presetName, except: edit.existingID)
        return HStack(spacing: 8) {
            TextField("Layout name", text: $presetName)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .coreCursor(.text)
                .accessibilityIdentifier("notch-preset-name")
                .onAppear { nameFocused = true }
                .onSubmit { if canSave { saveName(for: edit) } }
            Button("Cancel") { nameEdit = nil }
                .buttonStyle(ControlButton())
            Button("Save") { saveName(for: edit) }
                .buttonStyle(ControlButton(prominent: true))
                .disabled(!canSave)
                .accessibilityIdentifier("notch-confirm-preset")
        }
    }

    private func saveName(for edit: PresetNameEdit) {
        switch edit {
        case .save: controller.savePreset(presetName)
        case .rename(let id): controller.renamePreset(id, to: presetName)
        }
        nameEdit = nil
    }

    private func editorRow(_ module: Module, position: Int?, count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: module.icon).frame(width: 17).accessibilityHidden(true)
            Text(module.panelTitle).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
            if let position {
                move(module, offset: -1, disabled: position == 0)
                move(module, offset: 1, disabled: position == count - 1)
            }
            Button {
                controller.toggleModule(module)
            } label: {
                Image(systemName: position == nil ? "plus" : "minus")
                    .frame(width: 11)
            }
            .buttonStyle(ControlButton())
            .accessibilityLabel("\(position == nil ? "Add" : "Remove") \(module.panelTitle)")
            .accessibilityIdentifier("notch-toggle-\(module.rawValue)")
        }
        .padding(.leading, 8)
        .background(Finish.base, in: RoundedRectangle(cornerRadius: 8))
    }

    private func move(_ module: Module, offset: Int, disabled: Bool) -> some View {
        Button {
            controller.moveModule(module, by: offset)
        } label: {
            Image(systemName: offset < 0 ? "arrow.up" : "arrow.down").frame(width: 8)
        }
        .buttonStyle(ControlButton())
        .disabled(disabled)
        .accessibilityLabel("Move \(module.panelTitle) \(offset < 0 ? "earlier" : "later")")
    }

    private func tile(_ module: Module) -> some View {
        let height: CGFloat = compactStrip ? QuickPanelMetrics.compactHeight : 192
        return VStack(alignment: .leading, spacing: compactStrip ? 6 : 9) {
            HStack(spacing: 4) {
                Label(module.panelTitle, systemImage: module.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("quick-\(module.rawValue)")
                Spacer(minLength: 0)
                if module == .music {
                    MusicAppearanceMenu(services: model.services, surface: .notch,
                                        placeOnDesktop: controller.placeRecordOnDisplay, engage: controller.pinWhileInteracting)
                }
            }
            tileContent(module)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .padding(compactStrip ? 9 : 11)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
        .background(customBackdrop ? AnyShapeStyle(Color.black.opacity(0.34)) : AnyShapeStyle(Finish.base), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(customBackdrop ? Color.white.opacity(0.1) : Finish.line) }
    }

    @ViewBuilder
    private func tileContent(_ module: Module) -> some View {
        switch module {
        case .audio: SoundControls(model: model, compact: compactStrip)
        case .music:
            MusicTile(services: model.services, dense: compactStrip, surface: .notch, visible: controller.expanded, recordController: controller,
                      engage: controller.pinWhileInteracting)
        case .calendar:
            CalendarTile(services: model.services, dense: compactStrip, engage: controller.pinWhileInteracting)
        case .power: batteryTile
        case .network: networkTile
        case .storage: storageTile
        case .cpu, .gpu:
            let reading = model.reading(module)
            VStack(spacing: 7) {
                Dial(module: module, reading: reading, size: compactStrip ? 55 : 70)
                Text(reading.detail).font(.caption).foregroundStyle(Finish.secondary)
                    .lineLimit(2).multilineTextAlignment(.center)
            }
        case .weather: WeatherTile(weather: model.weather, compact: true, dense: compactStrip)
        case .reminders: RemindersTile(reminders: model.reminders, compact: true, dense: compactStrip)
        case .timer: TimerTile(model: model, compact: true, dense: compactStrip, engage: controller.pinWhileInteracting)
        case .assistant: AssistantTile(assistant: model.assistant, compact: true, dense: compactStrip, engage: controller.pinWhileInteracting,
                                       expand: controller.openAssistant)
        case .month: MonthTile(compact: true, dense: compactStrip)
        case .days: DaysLeftTile(compact: true, dense: compactStrip)
        case .ideas: IdeasTile(compact: true, dense: compactStrip, engage: controller.pinWhileInteracting, expand: { controller.open(.ideas) })
        case .overview, .cleanup: EmptyView()
        }
    }

    private var batteryTile: some View {
        let size: CGFloat = compactStrip ? 55 : 70
        let reading = model.reading(.power)
        return VStack(spacing: 5) {
            Dial(module: .power, reading: reading, size: size)
            Text(model.battery?.state ?? "Battery unavailable")
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(2)
            if let cycles = model.battery?.cycles {
                Text("\(cycles) charge cycles")
                    .font(.caption2)
                    .foregroundStyle(Finish.secondary)
                    .lineLimit(1)
            }
        }
        .multilineTextAlignment(.center)
    }

    private var networkTile: some View {
        let reading = model.reading(.network)
        return VStack(spacing: 7) {
            Text(reading.value).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            Text(reading.detail).font(.caption).foregroundStyle(Finish.secondary).lineLimit(1)
            if model.route?.interface != nil {
                let rate = model.traffic.last
                HStack {
                    Label(Measures.speed(rate?.down), systemImage: "arrow.down")
                    Spacer()
                    Label(Measures.speed(rate?.up), systemImage: "arrow.up")
                }
                .font(.caption2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                TrafficGraph(points: model.traffic, height: compactStrip ? 28 : 42)
            }
        }
    }

    private var storageTile: some View {
        VStack(spacing: 5) {
            if let volume = model.volume {
                let fraction = volume.capacity.fraction
                let reading = InstrumentReading(value: "\(Measures.percent(fraction))%", detail: volume.title,
                                                fraction: fraction, notes: [])
                Dial(module: .storage, reading: reading, size: compactStrip ? 55 : 70)
                Text("\(Measures.bytes(volume.capacity.free)) available")
                    .font(.caption).foregroundStyle(Finish.secondary).lineLimit(1)
                Picker("Storage Volume", selection: Binding(get: { volume.url }, set: { url in
                    model.selectVolume(url)
                })) {
                    ForEach(model.volumes) { Text($0.title).tag($0.url) }
                }
                .labelsHidden().accessibilityLabel("Storage Volume")
                .accessibilityIdentifier("quick-volume")
                .controlSize(.small)
            } else {
                Text("Storage unavailable").font(.caption).foregroundStyle(Finish.secondary)
            }
        }
    }
}

struct GraphitePanelSurface: View {
    @Environment(\.coreFinish) private var finish
    let radius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        shape.fill(LinearGradient(colors: [finish.chassis, Color(white: 0.079)],
                                  startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.25), .white.opacity(0.05)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .allowsHitTesting(false)
    }
}

struct MusicAndSound: View {
    static let size = CGSize(width: 648, height: 184)
    let model: CoreModel
    let surface: MusicSurface
    let visible: Bool
    var soundFirst = false
    var recordController: QuickPanelController?
    var engage: () -> Void = {}

    var body: some View {
        HStack(spacing: 15) {
            if soundFirst {
                sound
                divider
                music
            } else {
                music
                divider
                sound
            }
        }
        .padding(.horizontal, 5)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var music: some View {
        MusicTile(services: model.services, graphite: true, surface: surface, visible: visible, recordController: recordController, engage: engage)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(surface == .notch ? "quick-music" : "desktop-horizontal-music")
    }

    private var sound: some View {
        SoundControls(model: model, graphite: true).frame(width: 229)
    }

    private var divider: some View {
        Rectangle()
            .fill(LinearGradient(colors: [.white.opacity(0.06), .white.opacity(0.19), .white.opacity(0.06)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: 1, height: 102)
            .accessibilityHidden(true)
    }
}

struct SoundControls: View {
    let model: CoreModel
    var compact = false
    var graphite = false

    var body: some View {
        if graphite { graphiteSound }
        else { audioTile }
    }

    private var audioTile: some View {
        VStack(spacing: compact ? 5 : 8) {
            ZStack(alignment: .trailing) {
                volumeDial(size: compact ? 55 : 70).frame(maxWidth: .infinity)
                muteButton
            }
            outputLevel
            outputDevice
            audioNotice
        }
    }

    private var graphiteSound: some View {
        HStack(spacing: 12) {
            volumeDial(size: 104)
            VStack(alignment: .leading, spacing: 8) {
                Label("Sound", systemImage: Module.audio.icon)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color(white: 0.67))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("quick-audio")
                outputDevice
                HStack(spacing: 7) {
                    muteButton
                    outputLevel
                }
                audioNotice
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func volumeDial(size: CGFloat) -> some View {
        let change: ((Double) -> Void)? = model.audio.adjustable ? { model.setVolume($0) } : nil
        return Dial(module: .audio, reading: model.reading(.audio), size: size, graphite: graphite, change: change)
    }

    private var muteButton: some View {
        Button {
            model.toggleMute()
        } label: {
            Image(systemName: model.audio.muted == true ? "speaker.slash.fill" : "speaker.wave.2")
        }
        .buttonStyle(ControlButton(prominent: model.audio.muted == true, small: graphite))
        .disabled(!model.audio.muteAdjustable)
        .accessibilityLabel(model.audio.muted == true ? "Unmute Output" : "Mute Output")
        .accessibilityIdentifier("quick-mute")
    }

    @ViewBuilder
    private var outputLevel: some View {
        if model.audio.adjustable {
            Slider(value: Binding(get: { model.displayVolume ?? 0 }, set: model.setVolume), in: 0...1) {
                Text("Output volume")
            }
            .tint(Finish.text)
            .labelsHidden()
            .controlSize(graphite ? .small : .regular)
            .focusEffectDisabled(graphite)
            .accessibilityLabel("Output Volume")
            .accessibilityIdentifier("quick-output-level")
        }
    }

    @ViewBuilder
    private var outputDevice: some View {
        if !model.audio.outputs.isEmpty {
            Picker("Sound Output", selection: Binding(get: { model.audio.current ?? 0 }, set: model.selectOutput)) {
                if model.audio.device == nil { Text("Unavailable").tag(UInt32(0)) }
                ForEach(model.audio.outputs) { Text($0.name).tag($0.id) }
            }
            .labelsHidden()
            .accessibilityLabel("Sound Output")
            .accessibilityIdentifier("quick-output-device")
            .disabled(!model.audio.canSwitch)
            .controlSize(.small)
            .focusEffectDisabled(graphite)
            .help(model.audio.device?.name ?? "Sound Output")
        } else if graphite {
            Text("No sound output").font(.caption).foregroundStyle(Finish.secondary)
        }
    }

    @ViewBuilder
    private var audioNotice: some View {
        if let notice = model.audioNotice {
            Text(notice).font(.caption2).foregroundStyle(Finish.secondary).lineLimit(1)
        }
    }
}

/// Draws the chosen notch background: a tinted gradient, Liquid Glass (frosted on older macOS) or the user's picture,
/// darkened a little so white text stays readable.
struct NotchBackdropLayer: View {
    let backdrop: NotchBackdrop
    let tint: NotchTint
    let picture: NSImage?

    var body: some View {
        ZStack {
            switch backdrop {
            case .black:
                Color.black
            case .tint:
                LinearGradient(colors: tint.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [.white.opacity(0.16), .clear], center: .topTrailing, startRadius: 0, endRadius: 420)
                Color.black.opacity(0.18)
            case .glass:
                if #available(macOS 26.0, *) {
                    Color.clear.glassEffect(.regular.tint(.black.opacity(0.25)), in: Rectangle())
                } else {
                    Rectangle().fill(.ultraThinMaterial)
                    Color.black.opacity(0.28)
                }
            case .picture:
                if let picture {
                    Image(nsImage: picture).resizable().scaledToFill()
                    LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                } else {
                    Color.black
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
