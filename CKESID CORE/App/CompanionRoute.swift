import Foundation

enum CompanionPace: String, CaseIterable, Codable, Identifiable {
    case stroll, brisk
    var id: Self { self }
    var speed: Double { self == .stroll ? 23 : 47 }
}

struct WidgetBoundary: Codable, Equatable, Identifiable {
    let id: UUID
    let display: String
    let rect: CGRect

    init?(selection: CGRect, on screen: CGRect, display: String, id: UUID = UUID()) {
        let area = selection.standardized.intersection(screen)
        guard screen.width > 0, screen.height > 0, area.width >= 44, area.height >= 44 else { return nil }
        self.id = id
        self.display = display
        rect = CGRect(x: (area.minX - screen.minX) / screen.width, y: (area.minY - screen.minY) / screen.height,
                      width: area.width / screen.width, height: area.height / screen.height)
    }

    func frame(on screen: CGRect) -> CGRect {
        CGRect(x: screen.minX + rect.minX * screen.width, y: screen.minY + rect.minY * screen.height,
               width: rect.width * screen.width, height: rect.height * screen.height).intersection(screen)
    }
}

struct DockFit: Codable, Equatable {
    let display: String
    let vertical: Bool
    let center: Double
    let span: Double

    init?(selection: CGRect, screen: CGRect, visible: CGRect, display: String, size: CGFloat = 30) {
        guard let vertical = Self.isVertical(screen: screen, visible: visible) else { return nil }
        let safe = visible.insetBy(dx: size / 2 + 2, dy: size / 2 + 2)
        let lower = vertical ? safe.minY : safe.minX, length = vertical ? safe.height : safe.width
        guard length > 0 else { return nil }
        let a = max(0, ((vertical ? selection.minY : selection.minX) - lower) / length)
        let b = min(1, ((vertical ? selection.maxY : selection.maxX) - lower) / length)
        guard (b - a) * length >= 40 else { return nil }
        self.display = display
        self.vertical = vertical
        center = (a + b) / 2
        span = b - a
    }

    static func isVertical(screen: CGRect, visible: CGRect) -> Bool? {
        let side = max(visible.minX - screen.minX, screen.maxX - visible.maxX)
        let bottom = visible.minY - screen.minY
        if side > max(5, bottom) { return true }
        return bottom > 5 ? false : nil
    }
}

enum CompanionSize: String, Codable, CaseIterable, Identifiable {
    case small, medium, large
    var id: Self { self }
    var points: CGFloat {
        switch self { case .small: 24; case .medium: 36; case .large: 54 }
    }
}

enum PetDockEdge {
    case bottom, left, right

    init?(screen: CGRect, visible: CGRect) {
        guard let vertical = DockFit.isVertical(screen: screen, visible: visible) else { return nil }
        self = vertical ? (visible.minX - screen.minX > screen.maxX - visible.maxX ? .left : .right) : .bottom
    }

    /// A centered path stays on a short Dock, including on very wide displays.
    func automaticSpan(screen: CGRect, visible: CGRect, size: CGFloat) -> Double {
        let thickness: CGFloat
        switch self {
        case .bottom: thickness = visible.minY - screen.minY
        case .left: thickness = visible.minX - screen.minX
        case .right: thickness = screen.maxX - visible.maxX
        }
        let length = (self == .bottom ? visible.width : visible.height) - size - 4
        return min(0.3, max(0.005, thickness * 1.65 / max(1, length)))
    }

    var rotation: CGFloat {
        switch self { case .bottom: 0; case .left: -.pi / 2; case .right: .pi / 2 }
    }
}

struct CompanionRoute {
    let frame: CGRect
    let points: [CGPoint]
    let times: [Double]
    let distance: CGFloat

    init?(area: CGRect, screen: CGRect, orbit: Bool, size: CGFloat) {
        guard size > 0, !area.isNull, screen.width > size, screen.height > size else { return nil }
        let padding = size / 2 + 2
        let raw = orbit ? area.insetBy(dx: -padding, dy: -padding)
            : CGRect(x: area.minX + padding, y: area.minY - padding, width: max(0, area.width - 2 * padding), height: 0)
        let safe = screen.insetBy(dx: padding, dy: padding)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: min(safe.maxX, max(safe.minX, x)), y: min(safe.maxY, max(safe.minY, y)))
        }
        let left = point(raw.minX, raw.maxY), right = point(raw.maxX, raw.maxY)
        let route = orbit ? [left, right, point(raw.maxX, raw.minY), point(raw.minX, raw.minY), left] : [left, right, left]
        self.init(vertices: route, screen: screen, size: size)
    }

    init?(dockOn screen: CGRect, visible: CGRect, span: Double, size: CGFloat, center: Double = 0.5, seam: CGFloat = 1) {
        let edge = size / 2 + 2
        let usable = visible.insetBy(dx: edge, dy: edge)
        guard span.isFinite, center.isFinite, usable.width > 0, usable.height > 0 else { return nil }
        let fraction = min(1, max(0.005, span))
        let middle = min(1 - fraction / 2, max(fraction / 2, center))
        guard let dock = PetDockEdge(screen: screen, visible: visible) else { return nil }
        let contact = size / 2 - seam
        let a: CGPoint, b: CGPoint
        switch dock {
        case .left, .right:
            let x = dock == .left ? visible.minX + contact : visible.maxX - contact
            let midY = usable.minY + usable.height * middle
            let half = usable.height * fraction / 2
            a = CGPoint(x: x, y: midY - half)
            b = CGPoint(x: x, y: midY + half)
        case .bottom:
            let y = visible.minY + contact
            let midX = usable.minX + usable.width * middle
            let half = usable.width * fraction / 2
            a = CGPoint(x: midX - half, y: y)
            b = CGPoint(x: midX + half, y: y)
        }
        self.init(vertices: [a, b, a], screen: screen, size: size)
    }

    private init?(vertices route: [CGPoint], screen: CGRect, size: CGFloat) {
        guard let first = route.first, size > 0 else { return nil }
        var vertices = [first]
        var lengths: [CGFloat] = [0]
        for next in route.dropFirst() {
            guard let last = vertices.last, last != next else { continue }
            lengths.append((lengths.last ?? 0) + hypot(next.x - last.x, next.y - last.y))
            vertices.append(next)
        }
        guard let length = lengths.last, length > 0 else { return nil }
        let xs = vertices.map(\.x), ys = vertices.map(\.y)
        let padding = size / 2 + 2
        let bounds = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            .insetBy(dx: -padding, dy: -padding).integral.intersection(screen)
        frame = bounds
        points = vertices.map { CGPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY) }
        times = lengths.map { $0 / length }
        distance = length
    }
}

/// One repeating score drives position, direction and poses on the compositor's clock.
struct CompanionScore {
    struct Beat {
        let from: CGPoint
        let to: CGPoint
        let start: Double
        let duration: Double
        let facing: CGFloat
        let pose: CompanionPose
    }

    let beats: [Beat]
    let duration: Double

    /// Dance uses the same turns and direction, with no standing beats.
    var travelling: CompanionScore {
        var clock = 0.0
        let movement: [Beat] = beats.compactMap { beat in
            guard beat.pose == .walk else { return nil }
            defer { clock += beat.duration }
            return Beat(from: beat.from, to: beat.to, start: clock, duration: beat.duration, facing: beat.facing, pose: .walk)
        }
        return CompanionScore(beats: movement, duration: clock)
    }

    private init(beats: [Beat], duration: Double) { self.beats = beats; self.duration = duration }

    func movingTime(at elapsed: Double) -> Double {
        let phase = max(0, elapsed).truncatingRemainder(dividingBy: duration)
        return beats.reduce(0) { total, beat in
            total + (beat.pose == .walk ? min(beat.duration, max(0, phase - beat.start)) : 0)
        }
    }

    func phase(forMovingTime time: Double) -> Double {
        var left = max(0, time)
        for beat in beats where beat.pose == .walk {
            if left < beat.duration { return beat.start + left }
            left -= beat.duration
        }
        return 0
    }

    init(route: CompanionRoute, speed: Double, dock: PetDockEdge?) {
        var sequence: [Beat] = []
        var elapsed = 0.0
        var facing: CGFloat = 1
        for (a, b) in zip(route.points, route.points.dropFirst()) {
            let dx = b.x - a.x, dy = b.y - a.y
            let forward: CGFloat = dock == .left ? -dy : dock == .right ? dy : dx
            if forward != 0 { facing = forward > 0 ? 1 : -1 }
            let travel = hypot(dx, dy) / speed
            let parts = min(12, max(1, Int(ceil(travel / 7))))
            var start = a
            for part in 1...parts {
                let fraction = CGFloat(part) / CGFloat(parts)
                let end = CGPoint(x: a.x + dx * fraction, y: a.y + dy * fraction)
                let walkingTime = travel / Double(parts)
                sequence.append(Beat(from: start, to: end, start: elapsed, duration: walkingTime, facing: facing, pose: .walk))
                elapsed += walkingTime
                let pose: CompanionPose = (sequence.count / 2).isMultiple(of: 2) ? .trick : .rest
                let pause = pose == .trick ? 1.35 : 0.9
                sequence.append(Beat(from: end, to: end, start: elapsed, duration: pause, facing: facing, pose: pose))
                elapsed += pause
                start = end
            }
        }
        beats = sequence
        duration = elapsed
    }
}
