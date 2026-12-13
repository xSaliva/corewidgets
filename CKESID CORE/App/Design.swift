import AppKit
import SwiftUI

extension NSWindow {
    /// A manually hosted floating panel owns its AppKit controls as well as its SwiftUI content.
    func applyCoreAppearance(_ choice: CoreAppearance) {
        let name: NSAppearance.Name?
        switch choice {
        case .system: name = nil
        case .light: name = .aqua
        case .dark: name = .darkAqua
        }
        guard appearance?.name != name else { return }
        appearance = name.flatMap { NSAppearance(named: $0) }
    }
}

struct CKesidMark: Shape {
    var spread: CGFloat = 0

    var animatableData: CGFloat {
        get { spread }
        set { spread = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 532, rect.height / 429)
        func point(_ x: CGFloat, _ y: CGFloat, mirrored: Bool) -> CGPoint {
            let distance = (626 - x) * scale + spread
            return CGPoint(x: rect.midX + (mirrored ? distance : -distance),
                    y: rect.midY + (y - 628.5) * scale)
        }

        // Trace the two brackets and center square of the supplied ckesid.gr mark.
        var mark = Path()
        for mirrored in [false, true] {
            mark.move(to: point(575, 414, mirrored: mirrored))
            mark.addLine(to: point(391, 582, mirrored: mirrored))
            mark.addCurve(to: point(391, 674, mirrored: mirrored),
                          control1: point(350, 620, mirrored: mirrored),
                          control2: point(350, 636, mirrored: mirrored))
            mark.addLine(to: point(575, 843, mirrored: mirrored))
            mark.addLine(to: point(439, 666, mirrored: mirrored))
            mark.addCurve(to: point(439, 589, mirrored: mirrored),
                          control1: point(413, 633, mirrored: mirrored),
                          control2: point(413, 622, mirrored: mirrored))
            mark.closeSubpath()
        }
        let squareOrigin = CGPoint(x: rect.midX - 41 * scale, y: rect.midY - 50.5 * scale)
        mark.addRect(CGRect(origin: squareOrigin, size: CGSize(width: 82 * scale, height: 89 * scale)))
        return mark
    }

    @MainActor static func statusImage() -> NSImage? {
        let size = CGSize(width: 17, height: 17)
        let renderer = ImageRenderer(content: CKesidMark().fill(.black).frame(width: size.width, height: size.height))
        renderer.scale = 2
        let image = renderer.nsImage
        image?.size = size
        image?.isTemplate = true
        return image
    }
}

enum CoreCursorStyle: CaseIterable {
    case pointer, text, move

    @MainActor private static let images = Dictionary(uniqueKeysWithValues: allCases.map { style in
        (style, [CGFloat(0), 1.25, 2.5].map { style.makeCursor(spread: $0) })
    })

    @MainActor func cursor(frame: Int) -> NSCursor { Self.images[self]![frame] }

    @MainActor private func makeCursor(spread: CGFloat) -> NSCursor {
        let hotSpot = CGPoint(x: 16, y: 16)
        let mark = CKesidMark(spread: spread).path(in: CGRect(x: 7, y: 7, width: 18, height: 18)).cgPath
        let guides = CGMutablePath()
        switch self {
        case .pointer:
            break
        case .text:
            for (cap, stem) in [(CGFloat(4), CGFloat(11)), (28, 21)] {
                guides.move(to: CGPoint(x: 13, y: cap))
                guides.addLine(to: CGPoint(x: 19, y: cap))
                guides.move(to: CGPoint(x: 16, y: cap))
                guides.addLine(to: CGPoint(x: 16, y: stem))
            }
        case .move:
            for (tip, base) in [(CGFloat(2), CGFloat(6)), (30, 26)] {
                guides.move(to: CGPoint(x: 12, y: base))
                guides.addLine(to: CGPoint(x: 16, y: tip))
                guides.addLine(to: CGPoint(x: 20, y: base))
            }
        }

        let icon = NSImage(size: NSSize(width: 32, height: 32), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(2.4)
            context.addPath(mark)
            context.addPath(guides)
            context.strokePath()
            context.setFillColor(NSColor.white.cgColor)
            context.addPath(mark)
            context.fillPath()
            context.setStrokeColor(NSColor.white.cgColor)
            context.setLineWidth(1.1)
            context.addPath(guides)
            context.strokePath()
            return true
        }
        return NSCursor(image: icon, hotSpot: hotSpot)
    }
}

extension View {
    func coreCursor(_ style: CoreCursorStyle = .pointer) -> some View {
        background(CoreCursorArea(style: style).accessibilityHidden(true))
    }
}

private struct CoreCursorArea: NSViewRepresentable {
    let style: CoreCursorStyle

    func makeNSView(context: Context) -> Region { Region(style: style) }
    func updateNSView(_ nsView: Region, context: Context) {}

    final class Region: NSView {
        private static let alternateRegions = NSHashTable<Region>.weakObjects()

        let style: CoreCursorStyle
        private var trackedArea: NSTrackingArea?
        private var clickMonitor: Any?
        private var clickAnimation: Task<Void, Never>?
        private var cursorFrame = 0
        private weak var appliedCursor: NSCursor?

        init(style: CoreCursorStyle) {
            self.style = style
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            guard style == .pointer else {
                Self.alternateRegions.add(self)
                return
            }
            window.acceptsMouseMovedEvents = true
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                self?.animateClick(event)
                return event
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let clickMonitor {
                NSEvent.removeMonitor(clickMonitor)
                self.clickMonitor = nil
            }
            clickAnimation?.cancel()
            cursorFrame = 0
            Self.alternateRegions.remove(self)
            super.viewWillMove(toWindow: newWindow)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            guard style == .pointer else { return }
            if let trackedArea { removeTrackingArea(trackedArea) }
            let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited,
                                                           .mouseMoved, .enabledDuringMouseDrag], owner: self)
            addTrackingArea(area)
            trackedArea = area
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(visibleRect, cursor: style.cursor(frame: 0))
        }

        override func mouseEntered(with event: NSEvent) { updatePointer(at: event.locationInWindow) }
        override func mouseMoved(with event: NSEvent) { updatePointer(at: event.locationInWindow) }
        override func mouseExited(with event: NSEvent) {
            if let appliedCursor, NSCursor.current === appliedCursor { NSCursor.arrow.set() }
            appliedCursor = nil
        }

        private func cursorStyle(under pointer: NSPoint, in window: NSWindow) -> CoreCursorStyle {
            Self.alternateRegions.allObjects.first { region in
                region.window === window && !region.isHiddenOrHasHiddenAncestor
                    && region.visibleRect.contains(region.convert(pointer, from: nil))
            }?.style ?? .pointer
        }

        private func updatePointer(at location: NSPoint? = nil) {
            guard let window, window.isVisible, !isHiddenOrHasHiddenAncestor else { return }
            let pointer = location ?? window.mouseLocationOutsideOfEventStream
            guard visibleRect.contains(convert(pointer, from: nil)),
                  NSWindow.windowNumber(at: window.convertPoint(toScreen: pointer),
                                        belowWindowWithWindowNumber: 0) == window.windowNumber else { return }
            let cursor = cursorStyle(under: pointer, in: window).cursor(frame: cursorFrame)
            if NSCursor.current !== cursor || appliedCursor !== cursor { cursor.set() }
            appliedCursor = cursor
        }

        private func animateClick(_ event: NSEvent) {
            guard let window, event.window === window, visibleRect.contains(convert(event.locationInWindow, from: nil)),
                  !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            clickAnimation?.cancel()
            setCursorFrame(1)
            clickAnimation = Task { [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(26))
                    self?.setCursorFrame(2)
                    try await Task.sleep(for: .milliseconds(70))
                    self?.setCursorFrame(1)
                    try await Task.sleep(for: .milliseconds(28))
                    self?.setCursorFrame(0)
                } catch { }
            }
        }

        private func setCursorFrame(_ frame: Int) {
            cursorFrame = frame
            updatePointer()
        }
    }
}

struct CoreMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Finish.text)
            CKesidMark().fill(Finish.surface).frame(width: 19, height: 19)
        }
        .frame(width: 30, height: 30)
        .accessibilityHidden(true)
    }
}

struct SectionLabel: View {
    let title: String
    var body: some View {
        Text(title).font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Finish.text)
            .accessibilityAddTraits(.isHeader)
    }
}

struct Panel<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.coreFinish) private var finish
    var padding: CGFloat = 23
    var lifted = false
    @ViewBuilder var content: Content

    var body: some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [lifted ? Finish.hover : (finish == .graphite && scheme == .dark ? finish.chassis : Finish.surface), lifted ? Finish.surface : Finish.base],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Finish.line).allowsHitTesting(false) }
    }
}

struct ControlButton: ButtonStyle {
    @Environment(\.coreFinish) private var finish
    @Environment(\.isEnabled) private var enabled
    var prominent = false
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: small ? 12 : 13, weight: .semibold))
            .foregroundStyle(prominent ? finish.activeInk : Finish.text)
            .padding(.horizontal, small ? 9 : 13).padding(.vertical, small ? 5 : 8)
            .background(prominent ? finish.activeFill : Finish.hover, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(prominent ? .clear : Finish.line) }
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.43)
    }
}

struct Dial: View {
    let module: Module
    let reading: InstrumentReading
    let size: CGFloat
    var compact = false
    var graphite = false
    var change: ((Double) -> Void)? = nil
    @State private var dragValue: Double?
    @State private var hovering = false
    @FocusState private var focused: Bool

    private var value: Double? { dragValue ?? reading.fraction }

    var body: some View {
        if let change {
            face
                .contentShape(Circle())
                .onHover { hovering = $0 }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { event in
                        let x = event.location.x - size / 2
                        let y = event.location.y - size / 2
                        guard hypot(x, y) >= size * 0.14,
                              let proposed = Measures.dialValue(x: x, y: y) else { return }
                        if let dragValue, abs(proposed - dragValue) > 0.9 { return }
                        if let dragValue, abs(proposed - dragValue) < 0.003 { return }
                        dragValue = proposed
                        change(proposed)
                    }
                    .onEnded { _ in
                        dragValue = nil
                    })
                .focusable()
                .focused($focused)
                .onMoveCommand { direction in
                    guard let value else { return }
                    if direction == .left || direction == .down { change(Measures.clamp(value - 0.02)) }
                    if direction == .right || direction == .up { change(Measures.clamp(value + 0.02)) }
                }
                .focusEffectDisabled()
                .overlay {
                    Circle().strokeBorder((graphite ? Color.white : Finish.text).opacity(focused ? 0.8 : 0), lineWidth: 1.5)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Output volume dial")
                .accessibilityValue(value.map { "\(Measures.percent($0)) percent" } ?? "Unavailable")
                .accessibilityAdjustableAction { direction in
                    guard let value else { return }
                    switch direction {
                    case .increment: change(Measures.clamp(value + 0.05))
                    case .decrement: change(Measures.clamp(value - 0.05))
                    @unknown default: break
                    }
                }
        } else {
            face
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(module.title), \(reading.value)")
                .accessibilityHidden(compact)
        }
    }

    @ViewBuilder
    private var face: some View {
        let label = dragValue.map { "\(Measures.percent($0))%" } ?? reading.value
        if graphite && module == .network && value == nil {
            GraphiteStatusFace(module: module, reading: reading, size: size)
        } else if graphite {
            GraphiteDialFace(size: size, value: value, label: label,
                             engaged: hovering || focused || dragValue != nil)
        } else {
            InstrumentDialFace(module: module, reading: reading, size: size, value: value,
                               label: label, compact: compact, indicator: change != nil)
        }
    }
}

private struct GraphiteStatusFace: View {
    @Environment(\.coreFinish) private var finish
    let module: Module
    let reading: InstrumentReading
    let size: CGFloat
    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: module.icon).font(.system(size: size * 0.31, weight: .light))
                .foregroundStyle(finish.metal).frame(width: size * 0.72, height: size * 0.72)
                .background(LinearGradient(colors: [CoreFinish.gray, Color(white: 0.07)], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                .overlay { Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1) }
            Text(reading.value).font(.system(size: max(9, size * 0.12), weight: .medium)).foregroundStyle(Finish.secondary)
                .lineLimit(1).minimumScaleFactor(0.6)
        }.frame(width: size, height: size)
    }
}

private struct GraphiteDialFace: View {
    @Environment(\.coreFinish) private var finish
    let size: CGFloat
    let value: Double?
    let label: String
    let engaged: Bool

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(stops: [
                .init(color: Color(white: 0.36), location: 0),
                .init(color: Color(white: 0.13), location: 0.30),
                .init(color: Color(white: 0.06), location: 1)
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { Circle().strokeBorder(Color(white: 0.37).opacity(0.55)) }
                .shadow(color: .black.opacity(0.60), radius: 4, x: 0, y: 3)
            Circle().inset(by: 2.5).fill(Color(white: 0.071))
                .overlay { Circle().inset(by: 2.5).strokeBorder(.black.opacity(0.8)) }
            scale
            Circle().fill(Color(white: 0.115)).frame(width: size * 0.70)
                .overlay { Circle().strokeBorder(.black, lineWidth: 1.2) }
            grip
            Circle().fill(LinearGradient(colors: [
                Color(white: 0.22), Color(white: 0.153), Color(white: 0.12)
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay {
                    Circle().strokeBorder(LinearGradient(colors: [Color(white: 0.34), Color(white: 0.10)],
                                                         startPoint: .top, endPoint: .bottom))
                }
                .frame(width: size * 0.61)
            if let value {
                Capsule().fill(finish.signal)
                    .frame(width: 2, height: 7)
                    .offset(y: -size * 0.354)
                    .rotationEffect(.degrees(value * 270 - 135))
            }
            ZStack {
                Text(label)
                    .font(.system(size: size * (label == "Muted" ? 0.133 : 0.205), weight: .semibold))
                    .monospacedDigit()
                    .tracking(-0.65)
                    .foregroundStyle(finish.metal)
                    .lineLimit(1).minimumScaleFactor(0.4).frame(width: size * 0.50)
                    .offset(y: -size * 0.03)
                CKesidMark().fill(.black.opacity(0.72))
                    .frame(width: size * 0.105, height: size * 0.086)
                    .shadow(color: .white.opacity(0.38), radius: 0, y: 0.65)
                    .offset(y: size * 0.15)
            }
            HStack {
                Text("0")
                Spacer()
                Text("100")
            }
            .font(.system(size: 7, weight: .medium, design: .monospaced))
            .foregroundStyle(Color(white: 0.58))
            .frame(width: size * 0.56)
            .offset(y: size * 0.326)
        }
        .frame(width: size, height: size)
    }

    private var scale: some View {
        Canvas { context, dimensions in
            let center = CGPoint(x: dimensions.width / 2, y: dimensions.height / 2)
            for tick in 0...24 {
                let position = Double(tick) / 24
                let angle = (135 + position * 270) * .pi / 180
                let major = tick.isMultiple(of: 6)
                let reached = engaged && value.map { position <= $0 } == true
                let brightness: Double = reached ? (major ? 0.99 : 0.80) : (major ? 0.66 : 0.32)
                let path = mark(around: center, at: angle, from: size * (major ? 0.39 : 0.418), to: size * 0.462)
                context.stroke(path, with: .color(Color(white: brightness)),
                               style: StrokeStyle(lineWidth: major ? 1.2 : 0.75, lineCap: .round))
            }
        }
    }

    private var grip: some View {
        Canvas { context, dimensions in
            let center = CGPoint(x: dimensions.width / 2, y: dimensions.height / 2)
            let rotation = (value ?? 0) * 1.5 * .pi
            for tooth in 0..<56 {
                let angle = Double(tooth) / 56 * 2 * .pi + rotation
                let path = mark(around: center, at: angle, from: size * 0.314, to: size * 0.338)
                context.stroke(path, with: .color(Color(white: sin(angle) < 0 ? 0.26 : 0.07)), lineWidth: 1)
            }
        }
    }

    private func mark(around center: CGPoint, at angle: Double, from inner: CGFloat, to outer: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: center.x + inner * cos(angle), y: center.y + inner * sin(angle)))
            path.addLine(to: CGPoint(x: center.x + outer * cos(angle), y: center.y + outer * sin(angle)))
        }
    }
}

struct DetailRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(Finish.secondary)
            Spacer(minLength: 14)
            Text(value).foregroundStyle(Finish.text).fontWeight(.medium).monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .font(.system(size: 13))
        .padding(.vertical, 6)
    }
}

struct TrafficGraph: View {
    let points: [TrafficRate]
    var height: CGFloat = 78

    var body: some View {
        Canvas { context, size in
            for row in 0...3 {
                let y = 1 + (size.height - 2) * Double(row) / 3
                var rule = Path()
                rule.move(to: CGPoint(x: 0, y: y))
                rule.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(rule, with: .color(Finish.line), lineWidth: 1)
            }
            guard points.count > 1 else { return }
            let limit = max(1, points.reduce(0.0) { max($0, max($1.down, $1.up)) })
            for (key, dashed) in [(\TrafficRate.up, true), (\TrafficRate.down, false)] {
                var line = Path()
                for (index, point) in points.enumerated() {
                    let x = size.width * Double(45 - points.count + index) / 44
                    let y = (size.height - 4) * (1 - point[keyPath: key] / limit) + 2
                    if index == 0 { line.move(to: CGPoint(x: x, y: y)) }
                    else { line.addLine(to: CGPoint(x: x, y: y)) }
                }
                context.stroke(line, with: .color(dashed ? Finish.secondary : Finish.text),
                               style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round,
                                                  dash: dashed ? [4, 4] : []))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
