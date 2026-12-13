import AppKit
import QuartzCore

enum PetFullScreen {
    struct Display {
        let id: CGDirectDisplayID
        let bounds: CGRect
        let topInset: CGFloat
    }
    struct Window {
        let bounds: CGRect
        let belongsToActiveApp: Bool
        var owner: Int32? = nil
        var visible = true
    }

    static func coveredDisplays(_ displays: [Display], windows: [Window], immersive: Bool, separateSpaces: Bool) -> Set<CGDirectDisplayID> {
        if immersive && (!separateSpaces || displays.count == 1) { return Set(displays.map(\.id)) }
        return Set(displays.compactMap { display in
            let screen = display.bounds
            let covered = windows.contains { window in
                let frame = window.bounds
                guard window.visible, abs(frame.maxY - screen.maxY) <= 1 else { return false }
                let fullWidth = abs(frame.minX - screen.minX) <= 1 && abs(frame.maxX - screen.maxX) <= 1
                if fullWidth && abs(frame.minY - screen.minY) <= 1 { return true }
                // A native full-screen app can leave the camera band clear or share its Space in Split View.
                let belowCamera = display.topInset > 0 && abs(frame.minY - screen.minY - display.topInset) <= 1
                // A zoomed window with an auto-hidden Dock has the same bounds. Require the
                // system's immersive presentation state before treating the camera band as full screen.
                let hasFullScreenTitlebar = window.owner != nil && windows.contains { other in
                    other.owner == window.owner && other.bounds.height > 0 && other.bounds.height <= 64 &&
                    abs(other.bounds.minX - screen.minX) <= 1 && abs(other.bounds.maxX - screen.maxX) <= 1 &&
                    other.bounds.minY >= screen.minY - 1 && other.bounds.minY <= frame.minY + 1
                }
                if fullWidth && belowCamera && ((immersive && window.belongsToActiveApp) || hasFullScreenTitlebar) { return true }
                guard immersive && window.belongsToActiveApp, frame.minY >= screen.minY - 1,
                      frame.minY <= screen.minY + display.topInset + 1 else { return false }
                return frame.width >= screen.width * 0.2 && frame.width < screen.width &&
                    (abs(frame.minX - screen.minX) <= 1 || abs(frame.maxX - screen.maxX) <= 1)
            }
            return covered ? display.id : nil
        })
    }

    @MainActor static func current() -> Set<CGDirectDisplayID> {
        let presentation = NSApp.currentSystemPresentationOptions
        let immersive = presentation.contains(.fullScreen) || presentation.isSuperset(of: [.hideDock, .hideMenuBar])
        let displays = NSScreen.screens.compactMap { screen -> Display? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return Display(id: number.uint32Value, bounds: CGDisplayBounds(number.uint32Value),
                           topInset: screen.safeAreaInsets.top)
        }
        if immersive && (displays.count == 1 || !NSScreen.screensHaveSeparateSpaces) { return Set(displays.map(\.id)) }

        // WindowServer coordinates already match CGDisplayBounds on offset and scaled displays.
        // Only public window bounds, layer, alpha and owner PID are needed.
        let active = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let regularApps = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows: [Window] = list.compactMap { info in
            guard info[kCGWindowLayer as String] as? Int == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? Int32, regularApps.contains(pid),
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict) else { return nil }
            return Window(bounds: rect, belongsToActiveApp: pid == active, owner: pid,
                          visible: (info[kCGWindowAlpha as String] as? Double ?? 1) > 0)
        }
        return coveredDisplays(displays, windows: windows, immersive: immersive, separateSpaces: NSScreen.screensHaveSeparateSpaces)
    }
}

struct PetBubblePlacement {
    let frame: CGRect
    let above: Bool
    let tipX: CGFloat

    init(pet: CGRect, size: CGSize, visible: CGRect) {
        let safe = visible.insetBy(dx: 4, dy: 3)
        let width = min(size.width, safe.width), height = min(size.height, safe.height)
        above = pet.maxY + 2 + height <= safe.maxY
        let x = min(max(safe.minX, pet.midX - width / 2), safe.maxX - width)
        let y = above ? pet.maxY + 2 : pet.minY - height - 2
        frame = CGRect(x: x, y: max(safe.minY, min(safe.maxY - height, y)), width: width, height: height).integral
        tipX = max(10, min(width - 10, pet.midX - frame.minX))
    }
}

@MainActor
final class PetAccessoryPanel: NSPanel {
    init(owner: NSPanel, title: String) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.title = title
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = owner.collectionBehavior
        level = owner.level
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func displayBubble(_ text: String, pet: CGRect, visible: CGRect, singleLine: Bool = false) {
        let label = singleLine ? NSTextField(labelWithString: text) : NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = NSColor(white: 0.97, alpha: 1)
        label.alignment = .center
        label.setAccessibilityIdentifier("pet-bubble-text")
        if singleLine {
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.cell?.wraps = false
            label.cell?.usesSingleLineMode = true
        }
        let measured = singleLine ? (text as NSString).size(withAttributes: [.font: label.font!]).width + 8 : label.intrinsicContentSize.width + 2
        let width = max(1, min(singleLine ? 360 : 183, ceil(measured), visible.width - 34))
        label.preferredMaxLayoutWidth = width
        let height = ceil(singleLine ? label.intrinsicContentSize.height : label.sizeThatFits(CGSize(width: width, height: 200)).height)
        let size = CGSize(width: width + 22, height: height + 20)
        let layout = PetBubblePlacement(pet: pet, size: size, visible: visible)
        let surface = PetBubbleSurface(frame: CGRect(origin: .zero, size: layout.frame.size))
        surface.above = layout.above
        surface.tipX = layout.tipX
        label.frame = CGRect(x: 11, y: layout.above ? 13 : 7, width: width, height: height)
        surface.addSubview(label)
        contentView = surface
        setFrame(layout.frame, display: true)
    }

    func follow(pet: CGRect, visible: CGRect) {
        guard let surface = contentView as? PetBubbleSurface, let label = surface.subviews.first else { return }
        let placement = PetBubblePlacement(pet: pet, size: frame.size, visible: visible)
        if placement.frame.origin != frame.origin { setFrameOrigin(placement.frame.origin) }
        if surface.above != placement.above || surface.tipX != placement.tipX {
            surface.above = placement.above
            surface.tipX = placement.tipX
            label.setFrameOrigin(CGPoint(x: 11, y: placement.above ? 13 : 7))
            surface.needsDisplay = true
        }
    }

    static let noteCount = 8
    static let firstArrival = 1.08
    static let beat = 0.32
    static let mealDuration = firstArrival + Double(noteCount - 1) * beat + 0.3

    func displayNotes(screen: CGRect, mouth: CGPoint, start: CFTimeInterval, reduced: Bool, monochrome: Bool) {
        let surface = NSView(frame: CGRect(origin: .zero, size: screen.size))
        surface.wantsLayer = true
        surface.setAccessibilityElement(true)
        surface.setAccessibilityRole(.image)
        surface.setAccessibilityLabel("Musical notes flying to the pet")
        surface.setAccessibilityIdentifier("pet-note-flight")
        contentView = surface
        setFrame(screen, display: true)
        guard let layer = surface.layer else { return }
        let end = CGPoint(x: mouth.x - screen.minX, y: mouth.y - screen.minY)
        let origins = [(0.04,0.77), (0.94,0.20), (0.32,0.96), (0.77,0.05),
                       (0.97,0.83), (0.05,0.23), (0.68,0.96), (0.25,0.07)]
        for (i, point) in origins.enumerated() {
            let arrival = Self.firstArrival + Double(i) * Self.beat
            let travel = reduced ? 0.23 : 0.98
            let note = CATextLayer()
            note.string = i.isMultiple(of: 3) ? "♫" : "♪"
            note.font = NSFont.systemFont(ofSize: 23, weight: .semibold)
            note.fontSize = 23
            note.alignmentMode = .center
            note.contentsScale = self.screen?.backingScaleFactor ?? 2
            note.foregroundColor = (i.isMultiple(of: 3) && !monochrome ? NSColor(srgbRed: 1, green: 0.79, blue: 0.24, alpha: 1) : .white).cgColor
            note.shadowColor = NSColor.black.cgColor
            note.shadowOpacity = 0.8
            note.shadowOffset = CGSize(width: 0, height: -1)
            note.shadowRadius = 2
            note.bounds = CGRect(x: 0, y: 0, width: 30, height: 32)
            note.opacity = 0
            note.position = end
            layer.addSublayer(note)
            let source = CGPoint(x: point.0 * screen.width, y: point.1 * screen.height)
            let path = CGMutablePath()
            path.move(to: reduced ? end : source)
            if reduced { path.addLine(to: end) }
            else {
                let bend: CGFloat = i.isMultiple(of: 2) ? 48 : -48
                path.addQuadCurve(to: end, control: CGPoint(x: (source.x + end.x) / 2 + bend, y: (source.y + end.y) / 2 + 72))
            }
            let flight = CAKeyframeAnimation(keyPath: "position")
            flight.path = path
            flight.calculationMode = .paced
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.12, 0.91, 1]
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = reduced ? 0.45 : 1; shrink.toValue = 0.26
            let group = CAAnimationGroup()
            group.duration = travel
            group.beginTime = layer.convertTime(start + arrival - travel, from: nil)
            flight.duration = travel; fade.duration = travel; shrink.duration = travel
            group.animations = [flight, fade, shrink]
            note.add(group, forKey: "note")
        }
    }
}

private final class PetBubbleSurface: NSView {
    var above = true
    var tipX: CGFloat = 0
    override func draw(_ dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 1, dy: 1)
        let body = CGRect(x: box.minX, y: box.minY + (above ? 6 : 0), width: box.width, height: box.height - 6)
        let fill = NSColor(srgbRed: 0.155, green: 0.162, blue: 0.18, alpha: 0.98)
        let edge = NSColor(white: 0.62, alpha: 0.92)
        let outline = NSBezierPath(roundedRect: body, xRadius: 10, yRadius: 10)
        fill.setFill(); outline.fill(); edge.setStroke(); outline.lineWidth = 1; outline.stroke()
        let base = above ? body.minY : body.maxY, tip = above ? box.minY : box.maxY
        let tail = NSBezierPath()
        tail.move(to: .init(x: tipX - 4, y: base))
        tail.line(to: .init(x: tipX, y: tip)); tail.line(to: .init(x: tipX + 4, y: base))
        fill.setFill(); tail.fill(); edge.setStroke(); tail.stroke()
        fill.setStroke()
        let seam = NSBezierPath()
        seam.move(to: .init(x: tipX - 3.5, y: base)); seam.line(to: .init(x: tipX + 3.5, y: base))
        seam.lineWidth = 2; seam.stroke()
    }
}

struct CompanionFrames {
    let walk: [CGImage]
    let trick: [CGImage]
    let hello: CGImage
    let bite: CGImage
    let rest: CGImage
    let custom: Bool
    let focus: CGImage

    init(skin: CompanionSkin, custom image: CGImage?, monochrome: Bool, accessory: PetWearable = .none) {
        custom = image != nil
        func wear(_ image: CGImage) -> CGImage { PetWearables.apply(accessory, to: image, skin: skin, monochrome: monochrome) }
        let baseNeutral = image ?? CompanionArtwork.sprite(skin, monochrome: monochrome)
        focus = PetWearables.apply(.headphones, to: baseNeutral, skin: skin, monochrome: monochrome)
        if let image {
            walk = [wear(image)]; trick = walk; rest = walk[0]
            hello = wear(CompanionArtwork.customExpression(image, bite: false, monochrome: monochrome))
            bite = wear(CompanionArtwork.customExpression(image, bite: true, monochrome: monochrome))
            return
        }
        func frame(_ pose: CompanionPose, _ step: Int) -> CGImage {
            wear(CompanionArtwork.sprite(skin, step: step, pose: pose, monochrome: monochrome))
        }
        walk = [frame(.walk, 0), frame(.walk, 1)]
        let neutral = walk[0], middle = frame(.trick, 1), peak = frame(.trick, 2)
        trick = [neutral, middle, peak, peak, middle, neutral]
        rest = frame(.rest, 0)
        hello = frame(.hello, 0)
        bite = frame(.bite, 0)
    }
}

@MainActor
final class CompanionPanel: NSPanel {
    private enum Pose { case walk, nap, hover, trick, talk, dance, eat, focus, celebrate }
    private var pose: Pose = .walk
    private var hovered = false
    private var performingTrick = false
    private var music = false
    private var focusing = false
    private var celebrating = false
    var isCelebrating: Bool { celebrating }
    private var personality: PetPersonality = .playful
    private var displayName = ""
    private var nameplate: PetAccessoryPanel?
    private var petSkin = CompanionSkin.pip
    private var monochrome = false
    private let pointerLocation: () -> CGPoint
    private var pointerTask: Task<Void, Never>?
    private var bubbleTask: Task<Void, Never>?
    private var feastTask: Task<Void, Never>?
    private var bubble: PetAccessoryPanel?
    private var notes: PetAccessoryPanel?
    var onSpeechEnded: (() -> Void)?
    var isSpeaking: Bool { bubble != nil }
    var isFeeding: Bool { notes != nil }
    private let surface = PetTrackingSurface()

    private let traveler = CALayer()
    private let artwork = CALayer()
    private let guest = CALayer()
    private let gesture = CALayer()
    private var frames: CompanionFrames?
    private var reducedMotion = false
    private var resting = false
    private var interrupted = false
    private var walkingScore: CompanionScore?
    private var dancingScore: CompanionScore?
    private var dancingCourse = false
    private var courseStart: CFTimeInterval = 0
    private var cadence = 0.38
    private var resumeTask: Task<Void, Never>?

    init(pointerLocation: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        self.pointerLocation = pointerLocation
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "CoreWidgets Desk Pet"
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        let view = surface
        view.artFrame = { [weak self] in self?.petRect ?? .zero }
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        view.setAccessibilityIdentifier("desk-pet-sprite")
        view.wantsLayer = true
        for (carrier, sprite) in [(traveler, artwork), (guest, gesture)] {
            view.layer?.addSublayer(carrier)
            carrier.addSublayer(sprite)
            sprite.anchorPoint = CGPoint(x: 0.5, y: 0)
            sprite.magnificationFilter = .nearest
            sprite.minificationFilter = .nearest
        }
        guest.isHidden = true
        contentView = view
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func present(route: CompanionRoute, frames: CompanionFrames, size: CGFloat, pace: CompanionPace,
                 orbit: Bool, dock: PetDockEdge?, skin: CompanionSkin, reducedMotion: Bool, monochrome: Bool,
                 personality: PetPersonality = .playful) {
        stop()
        petSkin = skin
        self.monochrome = monochrome
        self.personality = personality
        if displayName.isEmpty { displayName = skin.title }
        surface.setAccessibilityLabel(displayName)
        self.frames = frames
        self.reducedMotion = reducedMotion
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone, .fullScreenDisallowsTiling]
        level = dock != nil ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
            : orbit ? NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1) : .statusBar
        setFrame(route.frame, display: true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        resumeTask?.cancel()
        interrupted = false
        resting = false
        guest.isHidden = true
        traveler.isHidden = false
        traveler.speed = 1
        traveler.timeOffset = 0
        traveler.beginTime = 0
        for layer in [traveler, artwork, guest, gesture] { layer.removeAllAnimations() }
        for (carrier, sprite) in [(traveler, artwork), (guest, gesture)] {
            carrier.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            carrier.position = route.points[0]
            carrier.setAffineTransform(CGAffineTransform(rotationAngle: dock?.rotation ?? 0))
            sprite.bounds = carrier.bounds
            sprite.position = CGPoint(x: size / 2, y: 0)
            sprite.contents = frames.walk[0]
        }
        dancingCourse = false
        walkingScore = nil
        dancingScore = nil
        if !reducedMotion {
            let score = CompanionScore(route: route, speed: pace.speed * skin.strideFactor * personality.stride, dock: dock)
            walkingScore = score
            dancingScore = score.travelling
            cadence = (pace == .stroll ? 0.38 : 0.23) / (skin.strideFactor * personality.stride)
            animate(score, frames: frames, phase: 0)
        }
        CATransaction.commit()
        orderFrontRegardless()
        applyPose(force: true)
        startPointer()
    }

    private func keys(_ path: String, _ values: [Any], _ duration: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: path)
        animation.values = values
        animation.duration = duration
        animation.calculationMode = .discrete
        return animation
    }

    private func animate(_ score: CompanionScore, frames: CompanionFrames, phase: Double) {
        guard let last = score.beats.last else { return }
        let times = score.beats.map { NSNumber(value: $0.start / score.duration) } + [1]
        let now = traveler.convertTime(CACurrentMediaTime(), from: nil) - phase
        courseStart = now
        let course = keys("position", (score.beats.map(\.from) + [last.to]).map { NSValue(point: $0) }, score.duration)
        course.keyTimes = times
        course.calculationMode = .linear
        let facing = keys("transform.scale.x", score.beats.map(\.facing) + [last.facing], score.duration)
        facing.keyTimes = times
        for (layer, animation, name) in [(traveler, course, "course"), (artwork, facing, "face")] {
            animation.beginTime = now
            animation.repeatCount = .infinity
            layer.add(animation, forKey: name)
        }
        artwork.removeAnimation(forKey: "poses")
        artwork.removeAnimation(forKey: "dance")
        artwork.removeAnimation(forKey: "danceFeet")
        if dancingCourse {
            let x = artwork.position.x
            let factor = petSkin.strideFactor
            let h = artwork.bounds.height * 0.11 * factor
            let period = 0.82 / factor
            let groove = CAKeyframeAnimation(keyPath: "position")
            groove.values = [CGPoint(x: x, y: 0), CGPoint(x: x - 1.5, y: h), CGPoint(x: x, y: 0),
                             CGPoint(x: x + 1.5, y: h * 0.65), CGPoint(x: x, y: 0)].map { NSValue(point: $0) }
            groove.duration = period
            groove.repeatCount = .infinity
            artwork.add(groove, forKey: "dance")
            let accent = frames.trick[frames.trick.count / 2]
            let feet = keys("contents", [frames.hello, accent, frames.walk.last ?? frames.hello, frames.hello], period)
            feet.repeatCount = .infinity
            artwork.add(feet, forKey: "danceFeet")
            return
        }
        let poses = CAAnimationGroup()
        poses.animations = score.beats.map { beat in
            let clip: CAKeyframeAnimation
            switch beat.pose {
            case .walk:
                clip = keys("contents", frames.walk, cadence)
                clip.repeatDuration = beat.duration
            case .trick:
                clip = frames.custom ? keys("transform.scale.y", [1, 0.89, 1.04, 1], beat.duration)
                                     : keys("contents", frames.trick, beat.duration)
            case .rest, .hello, .bite:
                clip = keys("contents", [frames.rest], beat.duration)
            }
            clip.beginTime = beat.start
            return clip
        }
        poses.duration = score.duration
        poses.beginTime = now
        poses.repeatCount = .infinity
        artwork.add(poses, forKey: "poses")
    }

    private var centerOnScreen: CGPoint {
        let p = interrupted ? guest.position : (traveler.presentation()?.position ?? traveler.position)
        return convertPoint(toScreen: p)
    }

    private var petRect: CGRect {
        let c = centerOnScreen, w = traveler.bounds.width
        let height = frames?.custom == true ? w : w * 0.64
        let local = CGRect(x: -w * 0.46, y: -w / 2, width: w * 0.92, height: height)
        return local.applying(traveler.affineTransform()).offsetBy(dx: c.x, dy: c.y)
    }

    private var mouthOnScreen: CGPoint {
        let size = guest.bounds.width
        let mouth = petSkin.mouth
        let side: CGFloat = gesture.affineTransform().a < 0 ? -1 : 1
        let offset = CGPoint(x: (mouth.x - 0.5) * size * side, y: (mouth.y - 0.5) * size).applying(guest.affineTransform())
        return CGPoint(x: centerOnScreen.x + offset.x, y: centerOnScreen.y + offset.y)
    }

    private func startPointer() {
        guard pointerTask == nil, !resting, !focusing else { return }
        pointerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.samplePointer() else { return }
                do { try await Task.sleep(for: .milliseconds(interval)) } catch { return }
            }
        }
    }

    private func samplePointer() -> Int {
        let cursor = pointerLocation()
        let near = frame.insetBy(dx: -28, dy: -28).contains(cursor)
        let margin: CGFloat = hovered ? 6 : 3
        let inside = near && petRect.insetBy(dx: -margin, dy: -margin).contains(cursor)
        if inside != hovered { hovered = inside; applyPose() }
        if let bubble, let screen, pose == .dance {
            bubble.follow(pet: petRect, visible: screen.visibleFrame)
            return 70
        }
        return near ? 70 : 260
    }

    func setResting(_ value: Bool) {
        guard value != resting else { return }
        resting = value
        if value {
            pointerTask?.cancel(); pointerTask = nil; hovered = false
            resumeTask?.cancel(); performingTrick = false; celebrating = false
            clearEffects()
        } else { startPointer() }
        applyPose()
    }

    func setMusic(_ playing: Bool) {
        guard music != playing else { return }
        music = playing
        if !playing { endFeast() }
        applyPose()
    }

    func setDisplayName(_ name: String) {
        guard name != displayName else { return }
        displayName = name
        surface.setAccessibilityLabel(name)
        updateNameplate()
    }

    func setFocusing(_ value: Bool) {
        guard value != focusing else { return }
        focusing = value
        if value {
            resumeTask?.cancel(); performingTrick = false; celebrating = false
            pointerTask?.cancel(); pointerTask = nil; hovered = false
            clearEffects()
        } else { startPointer() }
        applyPose()
    }

    private func updateNameplate() {
        guard hovered, !focusing, !resting, !isSpeaking, !isFeeding, !celebrating, isVisible, let screen else {
            nameplate?.orderOut(nil); nameplate = nil
            return
        }
        if nameplate == nil {
            let plate = PetAccessoryPanel(owner: self, title: "Desk Pet Name")
            plate.displayBubble(displayName, pet: petRect, visible: screen.visibleFrame, singleLine: true)
            plate.order(.above, relativeTo: windowNumber)
            nameplate = plate
        } else { nameplate?.displayBubble(displayName, pet: petRect, visible: screen.visibleFrame, singleLine: true) }
    }

    @discardableResult
    func celebrate() -> Bool {
        guard isVisible, !resting, !focusing, !isFeeding else { return false }
        celebrating = true
        applyPose()
        resumeTask?.cancel()
        resumeTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
            self?.celebrating = false
            self?.applyPose()
            self?.onSpeechEnded?()
        }
        return true
    }

    func performTrick() {
        guard !resting, !focusing else { return }
        performingTrick = true
        applyPose()
        resumeTask?.cancel()
        resumeTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(1.35)) } catch { return }
            self?.performingTrick = false
            self?.applyPose()
        }
    }

    @discardableResult
    func say(_ text: String) -> Bool {
        guard isVisible, let screen, !focusing, !isFeeding, !isSpeaking else { return false }
        let panel = PetAccessoryPanel(owner: self, title: "Desk Pet Message")
        bubble = panel
        applyPose()
        panel.displayBubble(text, pet: petRect, visible: screen.visibleFrame)
        panel.order(.above, relativeTo: windowNumber)
        bubbleTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(7)) } catch { return }
            self?.dismissBubble()
            self?.onSpeechEnded?()
        }
        return true
    }

    func feed(onFinished: @escaping () -> Void) {
        guard let screen, let frames, music, !resting, !focusing, !celebrating, !isFeeding, !isSpeaking else { return }
        let panel = PetAccessoryPanel(owner: self, title: "Desk Pet Music Notes")
        notes = panel
        applyPose()
        let start = CACurrentMediaTime() + 0.05
        panel.displayNotes(screen: screen.frame, mouth: mouthOnScreen, start: start, reduced: reducedMotion, monochrome: monochrome)
        panel.order(.above, relativeTo: windowNumber)
        let duration = PetAccessoryPanel.mealDuration
        var faces = [frames.hello]
        var times: [NSNumber] = [0]
        for i in 0..<PetAccessoryPanel.noteCount {
            let arrival = PetAccessoryPanel.firstArrival + Double(i) * PetAccessoryPanel.beat
            times += [NSNumber(value: (arrival - 0.12) / duration), NSNumber(value: (arrival + 0.09) / duration)]
            faces += [frames.bite, frames.hello]
        }
        faces.append(frames.hello); times.append(1)
        let chomps = keys("contents", faces, duration)
        chomps.keyTimes = times
        chomps.beginTime = gesture.convertTime(start, from: nil)
        gesture.add(chomps, forKey: "bites")
        feastTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(duration + 0.06)) } catch { return }
            self?.endFeast()
            onFinished()
        }
    }

    func dismissBubble() {
        bubbleTask?.cancel(); bubbleTask = nil
        bubble?.orderOut(nil); bubble = nil
        applyPose()
    }

    private func endFeast() {
        feastTask?.cancel(); feastTask = nil
        notes?.orderOut(nil); notes = nil
        applyPose()
    }

    func clearEffects() { dismissBubble(); endFeast() }

    func stop() {
        pointerTask?.cancel(); pointerTask = nil
        resumeTask?.cancel(); performingTrick = false; celebrating = false
        hovered = false
        nameplate?.orderOut(nil); nameplate = nil
        clearEffects()
    }

    private func applyPose(force: Bool = false) {
        let next: Pose
        if resting { next = .nap }
        else if focusing { next = .focus }
        else if isFeeding { next = .eat }
        else if hovered { next = .hover }
        else if celebrating { next = .celebrate }
        else if isSpeaking && !music { next = .talk }
        else if performingTrick { next = .trick }
        else if music { next = .dance }
        else { next = .walk }
        updateNameplate()
        guard let frames, next != pose || force else { return }
        pose = next
        surface.setAccessibilityValue(String(describing: next))
        if next == .walk || next == .dance {
            resume()
            let dance = next == .dance
            if reducedMotion {
                artwork.contents = dance ? frames.hello : frames.walk[0]
            } else if dance != dancingCourse, let walk = walkingScore, let moving = dancingScore {
                let previous = dancingCourse ? moving : walk
                let target = dance ? moving : walk
                let elapsed = traveler.convertTime(CACurrentMediaTime(), from: nil) - courseStart
                let phase = target.phase(forMovingTime: previous.movingTime(at: elapsed))
                dancingCourse = dance
                animate(target, frames: frames, phase: phase)
            }
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !interrupted {
            guest.position = traveler.presentation()?.position ?? traveler.position
            let mirror: CGFloat = (artwork.presentation()?.affineTransform().a ?? 1) < 0 ? -1 : 1
            gesture.setAffineTransform(CGAffineTransform(scaleX: mirror, y: 1))
            let time = traveler.convertTime(CACurrentMediaTime(), from: nil)
            traveler.speed = 0
            traveler.timeOffset = time
            interrupted = true
        }
        traveler.isHidden = true
        guest.isHidden = false
        gesture.removeAllAnimations()
        switch next {
        case .walk, .dance: break
        case .nap: gesture.contents = frames.rest
        case .talk, .eat: gesture.contents = frames.hello
        case .focus: gesture.contents = frames.focus
        case .hover:
            gesture.contents = personality == .calm ? frames.rest : frames.hello
            if !reducedMotion {
                let motion = personality == .shy
                    ? keys("transform.scale.y", [1, 0.83, 0.88], 0.42)
                    : keys("transform.scale.y", [1, 0.94, 1], personality == .calm ? 1.1 : 0.42)
                motion.fillMode = .forwards
                motion.isRemovedOnCompletion = false
                gesture.add(motion, forKey: "personalityHello")
            }
        case .celebrate:
            gesture.contents = frames.trick[frames.trick.count / 2]
            if !reducedMotion {
                let hop = keys("transform.translation.y", [0, 0, 6, 2, 0, 0, 4, 0], 1.3)
                hop.calculationMode = .linear
                gesture.add(hop, forKey: "celebration")
                let happy = keys("contents", frames.trick, 1.3)
                gesture.add(happy, forKey: "celebrationFace")
            }
        case .trick:
            gesture.contents = frames.trick[frames.trick.count / 2]
            if !reducedMotion {
                let clip = frames.custom ? keys("transform.scale.y", [1, 0.89, 1.04, 1], 1.35)
                                         : keys("contents", frames.trick, 1.35)
                gesture.add(clip, forKey: "greeting")
            }
        }
        CATransaction.commit()
    }

    private func resume() {
        guard interrupted else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let paused = traveler.timeOffset
        traveler.speed = 1
        traveler.timeOffset = 0
        traveler.beginTime = 0
        traveler.beginTime = traveler.convertTime(CACurrentMediaTime(), from: nil) - paused
        traveler.isHidden = false
        guest.isHidden = true
        interrupted = false
        CATransaction.commit()
    }
}

@MainActor
private final class PetTrackingSurface: NSView {
    var artFrame: (() -> CGRect)?
    override func accessibilityFrame() -> NSRect { artFrame?() ?? super.accessibilityFrame() }
}

