import AppKit
import QuartzCore
import SwiftUI

// Playback motion runs in Core Animation. A live spectrum updates only these tiny
// layers; neither mode invalidates the player's layout on every animation frame.
struct MusicSignalBars: NSViewRepresentable {
    var active: Bool
    var levels: [Float]? = nil
    @Environment(\.colorScheme) private var scheme

    func makeNSView(context: Context) -> Bars { Bars() }
    func updateNSView(_ view: Bars, context: Context) {
        view.configure(active: active, values: levels, dark: scheme == .dark)
    }

    final class Bars: NSView {
        private let bars = (0..<17).map { _ in CALayer() }
        private var active = false
        private var motion = false
        private var values: [Float]?
        private var laidOutSize = CGSize.zero

        override init(frame: NSRect) {
            super.init(frame: frame)
            layer = CALayer()
            wantsLayer = true
            layer?.masksToBounds = true
            for bar in bars { layer?.addSublayer(bar) }
        }
        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func configure(active: Bool, values: [Float]?, dark: Bool) {
            let motion = active && values == nil
            let changed = self.active != active || self.motion != motion
            self.active = active; self.values = values; self.motion = motion
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let ink = NSColor(white: dark ? 0.965 : 0.07, alpha: active ? 0.85 : 0.28).cgColor
            for bar in bars { bar.backgroundColor = ink }
            CATransaction.commit()
            if changed { for bar in bars { bar.removeAllAnimations() } }
            updateGeometry(restartMotion: changed)
        }

        override func layout() {
            super.layout()
            guard laidOutSize != bounds.size else { return }
            laidOutSize = bounds.size
            updateGeometry(restartMotion: true)
        }

        private func updateGeometry(restartMotion: Bool) {
            guard bounds.width > 0, bounds.height > 0 else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let step = bounds.width / CGFloat(bars.count)
            let minimum = min(1, 2 / bounds.height)
            for (i, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: min(2.5, step * 0.5), height: bounds.height)
                bar.position = CGPoint(x: step * (CGFloat(i) + 0.5), y: bounds.height / 2)
                bar.cornerRadius = bar.bounds.width / 2
                let value = values.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? 0
                let level = active && value.isFinite ? max(minimum, CGFloat(min(1, max(0, value)))) : minimum
                bar.transform = CATransform3DMakeScale(1, level, 1)
                if motion && (restartMotion || bar.animation(forKey: "playback-motion") == nil) {
                    let envelope = 0.28 + 0.72 * sin(.pi * Double(i) / 16)
                    let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
                    animation.values = (0...32).map { frame in
                        let phase = Double(frame) / 32 * 2 * .pi
                        return max(Double(minimum), envelope * (0.54 + 0.21 * sin(phase + Double(i) * 0.56)
                            + 0.17 * sin(phase * 2 - Double(i) * 1.18)))
                    }
                    animation.duration = 2.4
                    animation.repeatCount = .infinity
                    animation.calculationMode = .cubic
                    bar.add(animation, forKey: "playback-motion")
                }
            }
            CATransaction.commit()
        }
    }
}
