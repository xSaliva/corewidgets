import AppKit
import SwiftUI

extension CoreAppearance {
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

private struct CoreFinishKey: EnvironmentKey {
    static let defaultValue: CoreFinish = .graphite
}

extension EnvironmentValues {
    var coreFinish: CoreFinish {
        get { self[CoreFinishKey.self] }
        set { self[CoreFinishKey.self] = newValue }
    }
}

extension CoreFinish {
    static let gray = Color(.sRGB, red: 43 / 255, green: 45 / 255, blue: 49 / 255)
    static let silver = Color(.sRGB, red: 217 / 255, green: 218 / 255, blue: 220 / 255)
    static let yellow = Color(.sRGB, red: 1, green: 201 / 255, blue: 60 / 255)
    var chassis: Color { self == .graphite ? Self.gray : Color(white: 0.17) }
    var metal: Color { self == .graphite ? Self.silver : Color(white: 0.94) }
    var signal: Color { self == .graphite ? Self.yellow : Color.white }
    /// For icons, text and selection on the app's own light or dark pages. `signal` is for surfaces that are always dark:
    /// its yellow (or white) all but disappears on a light page.
    var accent: Color {
        guard self == .graphite else { return Finish.text }
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 1, green: 201 / 255, blue: 60 / 255, alpha: 1)
                : NSColor(srgbRed: 0.60, green: 0.40, blue: 0, alpha: 1)
        })
    }
    var activeFill: Color { self == .graphite ? Self.yellow : Finish.text }
    var activeInk: Color { self == .graphite ? Self.gray : Finish.surface }
}

enum Finish {
    static let base = adaptive(0.975, 0.055)
    static let rail = adaptive(0.938, 0.085)
    static let surface = adaptive(1, 0.104)
    static let hover = adaptive(0.963, 0.143)
    static let text = adaptive(0.07, 0.965)
    static let secondary = adaptive(0.35, 0.70)
    static let line = adaptive(0.87, 0.21)

    private static func adaptive(_ light: CGFloat, _ dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(srgbRed: isDark ? dark : light, green: isDark ? dark : light,
                           blue: isDark ? dark : light, alpha: 1)
        })
    }
}

struct InstrumentDialFace: View {
    @Environment(\.coreFinish) private var finish
    @Environment(\.colorScheme) private var scheme
    let module: Module
    let reading: InstrumentReading
    let size: CGFloat
    let value: Double?
    let label: String
    var compact = false
    var indicator = false

    private var dark: Bool { scheme == .dark }
    private var ink: Color { Color(white: dark ? 0.965 : 0.07) }
    private var scale: Color { Color(white: dark ? 0.27 : 0.83) }
    private var showsScale: Bool {
        switch module {
        case .audio, .power, .storage, .cpu, .gpu: true
        case .overview, .network, .music, .calendar, .cleanup, .reminders, .weather, .timer, .assistant, .month, .days, .ideas: false
        }
    }

    private var symbol: String {
        if module == .weather, let symbol = reading.notes.first, !symbol.isEmpty { return symbol }
        guard module == .network else { return module.icon }
        if reading.value == "Offline" { return "wifi.slash" }
        return reading.detail.contains("Wi-Fi") ? "wifi" : "network"
    }

    var body: some View {
        ZStack {
            Circle().fill(Color(white: dark ? 0.055 : 0.975))
                .overlay { Circle().strokeBorder(Color(white: dark ? 0.21 : 0.87)) }
            if showsScale {
                ticks
                Circle().trim(from: 0, to: 0.75)
                    .stroke(scale, style: StrokeStyle(lineWidth: size < 60 ? 1.1 : compact ? 1.8 : 2.6, lineCap: .round))
                    .rotationEffect(.degrees(135)).padding(size * 0.123)
                if let value, value > 0 {
                    Circle().trim(from: 0, to: value * 0.75)
                        .stroke(finish == .graphite && dark ? finish.signal : ink, style: StrokeStyle(lineWidth: size < 60 ? 1.2 : compact ? 2 : 2.6, lineCap: .round))
                        .rotationEffect(.degrees(135)).padding(size * 0.123)
                }
            }
            Circle().fill(LinearGradient(colors: [
                Color(white: dark ? 0.23 : 1), Color(white: dark ? 0.10 : 0.926)
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { Circle().strokeBorder(dark ? Color(white: 0.26) : .white) }
                .frame(width: size * 0.64)
                .shadow(color: Color.black.opacity(dark ? 0.50 : 0.13), radius: size * 0.036, y: size * 0.026)
            if let value, indicator {
                Capsule().fill(ink)
                    .frame(width: max(1, size * 0.0097), height: size * 0.036)
                    .offset(y: -size * 0.275)
                    .rotationEffect(.degrees(value * 270 - 135))
            }
            if compact || module == .network {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.21, weight: .medium))
                    .foregroundStyle(ink)
            } else {
                Text(label)
                    .font(.system(size: size * (size < 60 ? 0.26 : 0.22), weight: .medium))
                    .tracking(-size * 0.008).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.40)
                    .foregroundStyle(ink)
                    .frame(width: size * 0.59)
            }
        }
        .frame(width: size, height: size)
    }

    private var ticks: some View {
        Canvas { context, dimensions in
            let center = CGPoint(x: dimensions.width / 2, y: dimensions.height / 2)
            let count = size < 60 ? 8 : compact ? 12 : 24
            for index in 0...count {
                let progress = Double(index) / Double(count)
                let theta = (135 + progress * 270) * Double.pi / 180
                let major = index.isMultiple(of: compact ? 3 : 4)
                let outer = size * 0.461
                let inner = size * (major ? 0.419 : 0.437)
                var tick = Path()
                tick.move(to: CGPoint(x: center.x + inner * cos(theta), y: center.y + inner * sin(theta)))
                tick.addLine(to: CGPoint(x: center.x + outer * cos(theta), y: center.y + outer * sin(theta)))
                let lit = value.map { $0 > 0 && progress <= $0 } ?? false
                context.stroke(tick, with: .color(lit ? Color(white: dark ? 0.70 : 0.35) : scale),
                               style: StrokeStyle(lineWidth: size < 60 ? 0.65 : major ? 1.2 : 0.75, lineCap: .round))
            }
        }
    }
}
