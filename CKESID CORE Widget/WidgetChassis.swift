import ImageIO
import UniformTypeIdentifiers
import SwiftUI
import WidgetKit

struct WidgetPalette {
    let scheme: ColorScheme
    let finish: CoreFinish
    var ink: Color { scheme == .dark ? Color(white: 0.97) : Color(white: 0.10) }
    var secondary: Color { scheme == .dark ? Color(white: 0.77) : Color(white: 0.33) }
    var line: Color { ink.opacity(scheme == .dark ? 0.22 : 0.17) }
    var accent: Color { finish == .monochrome ? ink : (scheme == .dark ? CoreFinish.yellow : Color(.sRGB, red: 0.48, green: 0.32, blue: 0.035)) }
    var indicator: Color { finish == .graphite ? CoreFinish.yellow : ink }
    var surface: Color { scheme == .dark ? Color(white: 0.155) : Color(white: 0.925) }
}

struct WidgetPlate: View {
    let scheme: ColorScheme
    @Environment(\.coreFinish) private var finish
    var body: some View {
        LinearGradient(colors: scheme == .dark
            ? [finish.chassis, Color(white: 0.085)]
            : [Color(white: 0.99), Color(.sRGB, red: 0.92, green: 0.92, blue: 0.91)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private struct WidgetChassis: ViewModifier {
    let appearance: CoreAppearance?
    let finish: CoreFinish?
    @Environment(\.colorScheme) var system
    @Environment(\.widgetRenderingMode) var rendering
    @Environment(\.showsWidgetContainerBackground) var backgroundVisible

    func body(content: Content) -> some View {
        let chosen = finish ?? .graphite
        // Tinted and transparent desktops supply both the contrast polarity and the background.
        let scheme = rendering == .fullColor && backgroundVisible ? (appearance?.scheme ?? system) : system
        let palette = WidgetPalette(scheme: scheme, finish: chosen)
        content
            .foregroundStyle(rendering == .fullColor && backgroundVisible ? palette.ink : Color.primary)
            .environment(\.colorScheme, scheme)
            .environment(\.coreFinish, chosen)
            .containerBackground(for: .widget) {
                WidgetPlate(scheme: scheme).environment(\.coreFinish, chosen)
            }
    }
}

extension View {
    func widgetChassis(appearance: CoreAppearance?, finish: CoreFinish?) -> some View {
        modifier(WidgetChassis(appearance: appearance, finish: finish))
    }
}

struct WidgetHeader: View {
    let title: String
    let symbol: String
    @Environment(\.coreFinish) private var finish
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(WidgetPalette(scheme: scheme, finish: finish).accent)
                .widgetAccentable()
            Text(title).font(.system(size: 12, weight: .semibold))
                .tracking(-0.2).lineLimit(1)
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine)
    }
}

struct WidgetDial: View {
    let module: Module
    let reading: InstrumentReading
    let size: CGFloat
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.showsWidgetContainerBackground) private var hasPlate
    var body: some View {
        Group {
            if module == .network {
                RouteDial(reading:reading,size:size)
            } else if mode == .fullColor && hasPlate {
                InstrumentDialFace(module: module, reading: reading, size: size, value: reading.fraction,
                                   label: reading.value, indicator: module == .audio)
            } else {
                ZStack {
                    Circle().strokeBorder(.primary.opacity(0.30), lineWidth: 1)
                    Circle().trim(from: 0, to: 0.75).stroke(.primary.opacity(0.25), style: .init(lineWidth: max(2, size * 0.035), lineCap: .round))
                        .rotationEffect(.degrees(135)).padding(size * 0.09)
                    if let fraction = reading.fraction {
                        Circle().trim(from: 0, to: 0.75 * max(0,min(1,fraction))).stroke(.primary, style: .init(lineWidth: max(2, size * 0.035),lineCap: .round))
                            .rotationEffect(.degrees(135)).padding(size * 0.09).widgetAccentable()
                    }
                    Text(reading.value).font(.system(size: size * 0.235,weight:.semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5).frame(width:size * 0.71)
                }.frame(width:size,height:size)
            }
        }.accessibilityHidden(true)
    }
}

private struct RouteDial: View {
    let reading: InstrumentReading
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.coreFinish) private var finish
    var body: some View {
        let connected = reading.value == "Connected"
        let glyph = reading.value == "Offline" ? "wifi.slash" :
            (reading.detail.contains("Wi-Fi") ? "wifi" : reading.detail.contains("Ethernet") ? "cable.connector" : "network")
        let p = WidgetPalette(scheme:scheme,finish:finish)
        ZStack {
            Circle().fill(.primary.opacity(0.055)).overlay { Circle().strokeBorder(p.line,lineWidth:0.8) }
            Circle().strokeBorder(p.line,lineWidth:0.7).padding(size*0.10)
            Circle().strokeBorder(p.line,lineWidth:0.7).padding(size*0.19)
            Path { path in
                path.move(to:CGPoint(x:size*0.50,y:size*0.50))
                path.addLine(to:CGPoint(x:size*0.74,y:size*0.18))
            }.stroke(p.line,style:.init(lineWidth:1,dash:[2,2]))
            Circle().fill(.primary.opacity(0.045)).frame(width:size*0.42,height:size*0.42)
            Image(systemName:glyph).font(.system(size:size*0.21,weight:.medium))
            Circle().fill(connected ? p.accent : .primary.opacity(0.45))
                .frame(width:max(3,size*0.05),height:max(3,size*0.05))
                .offset(x:size*0.24,y:-size*0.32).widgetAccentable(connected)
        }.frame(width:size,height:size)
    }
}

struct WidgetControlIcon: View {
    let icon: String
    var prominent = false
    @Environment(\.coreFinish) private var finish
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        let p = WidgetPalette(scheme: scheme, finish: finish)
        let highlighted = prominent && mode == .fullColor
        Image(systemName: icon)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(highlighted ? (finish == .graphite ? CoreFinish.gray : p.surface) : Color.primary)
            .frame(width: prominent ? 34 : 29, height: prominent ? 34 : 29)
            .background {
                if highlighted { Circle().fill(finish == .graphite ? CoreFinish.yellow : p.ink) }
                else { Circle().fill(.primary.opacity(0.10)).overlay { Circle().strokeBorder(.primary.opacity(0.14),lineWidth:0.6) } }
            }
            .contentShape(Circle())
    }
}

// The artwork belongs only to the gallery's example track. Installed widgets use the player's cover.
enum GallerySleeve {
    static let artwork: Data? = {
        let edge = 384
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: edge, height: edge, bitsPerComponent: 8,
            bytesPerRow: edge * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(srgbRed: 0.075, green: 0.088, blue: 0.12, alpha: 1))
        c.fill(CGRect(x:0,y:0,width:edge,height:edge))
        c.setLineWidth(3.5)
        for i in 0..<54 {
            let v = CGFloat(i)/53
            c.setStrokeColor(CGColor(srgbRed: 0.59+0.39*v, green: 0.74+0.05*v, blue: 0.84-0.66*v, alpha: 1))
            let offset = CGFloat(i)*6.4
            c.move(to: CGPoint(x:-35,y:40+offset))
            c.addCurve(to:CGPoint(x:420,y:33+offset),
                control1:CGPoint(x:120,y:360+offset*0.33),control2:CGPoint(x:245,y:offset*0.28-80))
            c.strokePath()
        }
        let data = NSMutableData()
        guard let image = c.makeImage(), let sink = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString,1,nil) else {return nil}
        CGImageDestinationAddImage(sink,image,[kCGImageDestinationLossyCompressionQuality:0.8] as CFDictionary)
        return CGImageDestinationFinalize(sink) ? data as Data : nil
    }()
}
