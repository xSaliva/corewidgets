import AppKit
import QuartzCore
import SwiftUI

struct NativeMusicRecord: View {
    let data: Data?
    let size: CGFloat
    let playing: Bool
    let active: Bool
    let coasts: Bool
    @Environment(\.coreFinish) private var finish
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressing: CGImage?

    private struct Pressing: Hashable {
        let data: Data?
        let size: CGFloat
        let finish: CoreFinish
        let scheme: ColorScheme
    }

    var body: some View {
        ZStack {
            RecordRotor(image: pressing, active: active, coasts: coasts)
            VinylTonearm(size: size, playing: playing)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: playing)
        }
        .frame(width: size, height: size)
        .task(id: Pressing(data: data, size: size, finish: finish, scheme: scheme)) {
            let face = VinylArtwork(image: data.flatMap(NSImage.init(data:)), size: size, playing: false,
                                    drawsTonearm: false, drawsShadow: false)
                .environment(\.coreFinish, finish).environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: face)
            renderer.scale = 2
            pressing = renderer.cgImage
        }
        .accessibilityHidden(true)
    }
}

private struct RecordRotor: NSViewRepresentable {
    let image: CGImage?
    let active: Bool
    let coasts: Bool

    func makeNSView(context: Context) -> RotorView { RotorView() }
    func updateNSView(_ view: RotorView, context: Context) { view.configure(image: image, active: active, coasts: coasts) }

    final class RotorView: NSView {
        private let record = CALayer()
        private var lastImage: CGImage?
        private var running = false
        private var rotor = MusicRotor()
        private var settling: Task<Void, Never>?
        private var generation = 0

        override init(frame: NSRect) {
            super.init(frame: frame)
            layer = CALayer(); wantsLayer = true
            layer?.masksToBounds = false
            record.contentsGravity = .resizeAspect
            record.shadowColor = NSColor.black.cgColor
            record.shadowOpacity = 0.45
            layer?.addSublayer(record)
        }
        required init?(coder: NSCoder) { nil }
        deinit { settling?.cancel() }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            record.bounds = CGRect(origin: .zero, size: bounds.size)
            record.position = CGPoint(x: bounds.midX, y: bounds.midY)
            record.shadowPath = CGPath(ellipseIn: record.bounds, transform: nil)
            record.shadowRadius = bounds.width * 0.035
            record.shadowOffset = CGSize(width: 0, height: bounds.width * 0.025)
            CATransaction.commit()
        }

        func configure(image: CGImage?, active: Bool, coasts: Bool) {
            if lastImage !== image {
                lastImage = image
                CATransaction.begin(); CATransaction.setDisableActions(true)
                record.contents = image
                CATransaction.commit()
            }
            guard running != active else { return }
            running = active
            generation += 1
            let token = generation
            settling?.cancel()
            let now = Date().timeIntervalSinceReferenceDate
            rotor.setPlaying(active, at: now)
            record.removeAnimation(forKey: "rotation")
            let duration = active ? 1.0 : coasts ? 1.4 : 0
            let final = rotor.degrees(at: now + duration) * .pi / 180
            CATransaction.begin(); CATransaction.setDisableActions(true)
            record.setAffineTransform(CGAffineTransform(rotationAngle: final))
            CATransaction.commit()
            guard duration > 0 else { return }
            let acceleration = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            acceleration.values = (0...24).map { rotor.degrees(at: now + duration * Double($0) / 24) * .pi / 180 }
            acceleration.duration = duration
            acceleration.calculationMode = .linear
            record.add(acceleration, forKey: "rotation")
            guard active else { return }
            settling = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(duration)) } catch { return }
                guard let self, running, generation == token else { return }
                let angle = rotor.degrees(at: Date().timeIntervalSinceReferenceDate) * .pi / 180
                CATransaction.begin(); CATransaction.setDisableActions(true)
                record.setAffineTransform(CGAffineTransform(rotationAngle: angle))
                CATransaction.commit()
                let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
                rotation.fromValue = angle; rotation.toValue = angle + 2 * .pi
                rotation.duration = 20; rotation.repeatCount = .infinity
                rotation.timingFunction = CAMediaTimingFunction(name: .linear)
                record.add(rotation, forKey: "rotation")
            }
        }
    }
}
