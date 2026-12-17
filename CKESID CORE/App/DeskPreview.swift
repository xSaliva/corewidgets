import AppKit
import SwiftUI

struct DeskPreview: View {
    let model: CoreModel
    let panel: QuickPanelController
    let player: DesktopMusicController
    let screen: NSScreen
    @Binding var selected: DeskSurface
    let editing: Bool
    let choose: (DeskSurface) -> Void
    let commitMove: (DeskSurface, CGPoint) -> Void
    @State private var moving: DeskSurface?
    @State private var translation = CGSize.zero

    var body: some View {
        GeometryReader { canvas in
            let scale = canvas.size.width / screen.frame.width
            let bounds = screen.frame
            ZStack(alignment: .topLeading) {
                wallpaper
                menuBar.frame(height: max(14, 29 * scale))
                if panel.showsNotchTab { notch(scale: scale).position(x: canvas.size.width / 2, y: max(14, 26 * scale)) }
                let frame = previewFrame(player.frameOnDesk(on: screen), bounds: bounds, scale: scale)
                if player.enabled {
                music.frame(width: frame.width, height: frame.height)
                    .opacity(player.enabled ? 1 : 0.48)
                    .modifier(PreviewSelection(selected: selected == .music, active: editing, signal: model.finish.signal))
                    .overlay { dragRegion(.music, origin: player.frameOnDesk(on: screen).origin, scale: scale) }
                    .position(position(frame, for: .music))
                    .onTapGesture { choose(.music) }
                    .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
                    .accessibilityLabel("Live Music placement").accessibilityIdentifier("desk-preview-music")
                }
                let nativeBar = panel.desktopBar.frameOnDesk(on: screen)
                let barFrame = previewFrame(nativeBar, bounds: bounds, scale: scale)
                if panel.desktopBar.enabled {
                bar.frame(width: barFrame.width, height: max(24, barFrame.height))
                    .opacity(panel.desktopBar.enabled ? 1 : 0.48)
                    .modifier(PreviewSelection(selected: selected == .bar, active: editing, signal: model.finish.signal))
                    .overlay { dragRegion(.bar, origin: nativeBar.origin, scale: scale) }
                    .position(position(barFrame, for: .bar))
                    .onTapGesture { choose(.bar) }
                    .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
                    .accessibilityLabel("Desktop Bar placement").accessibilityIdentifier("desk-preview-bar")
                }
                if panel.pet.enabled {
                Button { choose(.pet) } label: {
                    Image(systemName: "pawprint.fill").font(.system(size: max(10, 26 * scale)))
                        .foregroundStyle(selected == .pet ? model.finish.signal : CoreFinish.silver)
                        .padding(7).contentShape(Rectangle())
                }.buttonStyle(.plain).position(x: canvas.size.width * 0.66, y: 54 * scale)
                    .opacity(panel.pet.enabled ? 1 : 0.42)
                }

            }
            .coordinateSpace(name: "desk-preview-canvas")
            .clipShape(RoundedRectangle(cornerRadius: 17))
            .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.2), lineWidth: 1) }
            .environment(\.colorScheme, .dark)
        }
    }

    private var wallpaper: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(colors: [Color(white: 0.18), Color(white: 0.055)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Canvas { context, size in
                    for index in 0..<5 {
                        let y = CGFloat(index) * size.height * 0.12
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: size.height * 0.45 + y))
                        path.addCurve(to: CGPoint(x: size.width, y: size.height * 0.13 + y), control1: CGPoint(x: size.width * 0.45, y: -size.height * 0.2 + y), control2: CGPoint(x: size.width * 0.58, y: size.height * 1.1 + y))
                        context.stroke(path, with: .color(.white.opacity(0.022)), lineWidth: 28)
                    }
                }
            }
        }.accessibilityHidden(true)
    }

    private var menuBar: some View {
        HStack {
            CKesidMark().fill(CoreFinish.silver).frame(width: 10, height: 10)
            Text("CoreWidgets").font(.system(size: 8, weight: .semibold))
            Spacer()
            Image(systemName: "wifi"); Image(systemName: "battery.100percent")
        }.font(.system(size: 8)).foregroundStyle(CoreFinish.silver).padding(.horizontal, 12)
            .background(.black.opacity(0.18)).accessibilityHidden(true)
    }

    private func notch(scale: CGFloat) -> some View {
        Button { choose(.notch) } label: {
            let width = max(150, 430 * scale)
            // Room for the mark, the chevron and as many module icons as fit; the rest stay out of the drawing.
            let fitting = max(1, min(4, Int((width - 70) / 17)))
            HStack(spacing: 6) {
                CKesidMark().fill(model.finish.signal).frame(width: 12, height: 12)
                Spacer(minLength: 8)
                ForEach(panel.layout.modules.prefix(fitting)) { module in
                    Image(systemName: module.icon).font(.system(size: 9)).frame(width: 11)
                }
                Image(systemName: "chevron.down").font(.system(size: 7))
            }.padding(.horizontal, 12).frame(width: width, height: max(25, 47 * scale))
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12))
                .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12))
        }.buttonStyle(.plain).opacity(panel.showsNotchTab ? 1 : 0.45)
            .modifier(PreviewSelection(selected: selected == .notch, active: editing, signal: model.finish.signal))
            .accessibilityLabel("Edit Notch")
    }

    private var music: some View {
        GeometryReader { geometry in
            MusicPresentationPreview(services: model.services, layout: player.layout)
                .frame(width: max(130, geometry.size.width), height: max(65, geometry.size.height))
                .scaleEffect(min(1, geometry.size.width / 130), anchor: .topLeading)
        }.clipped()
    }
    private var track: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(model.services.playback.title ?? "Live Music").lineLimit(2)
            if let artist = model.services.playback.artist { Text(artist).font(.system(size: 8)).foregroundStyle(CoreFinish.silver).lineLimit(1) }
        }
    }
    private var cover: some View {
        Group {
            if let data = model.services.musicArtwork, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFill()
            } else { ZStack { Color(white: 0.22); Image(systemName: "music.note").foregroundStyle(CoreFinish.silver) } }
        }.clipShape(RoundedRectangle(cornerRadius: 5))
    }
    private var bar: some View {
        let vertical = panel.desktopBar.orientation == .vertical
        let arrangement = vertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        return arrangement {
            CKesidMark().fill(model.finish.signal).frame(width: 12, height: 12)
            ForEach(panel.desktopBar.modules) { module in
                if !vertical { Rectangle().fill(.white.opacity(0.15)).frame(width: 1, height: 15) }
                Image(systemName: module.icon).font(.system(size: vertical ? 10 : 11))
                if !vertical, module == .sound { Text(model.displayVolume.map { "\(Measures.percent($0))%" } ?? "—").font(.system(size: 10)).monospacedDigit() }
                if !vertical, module == .clock { Text(Date.now, style: .time).font(.system(size: 10)) }
                Spacer(minLength: 0)
            }
        }.padding(.horizontal, vertical ? 3 : 12).padding(.vertical, vertical ? 6 : 0).foregroundStyle(CoreFinish.silver)
            .background(LinearGradient(colors: [CoreFinish.gray, Color(white: 0.07)], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 9))
    }
    private func previewFrame(_ native: CGRect, bounds: CGRect, scale: CGFloat) -> CGRect {
        CGRect(x: (native.minX - bounds.minX) * scale,
               y: (bounds.maxY - native.maxY) * scale, width: native.width * scale, height: native.height * scale)
    }
    private func position(_ frame: CGRect, for surface: DeskSurface) -> CGPoint {
        CGPoint(x: frame.midX + (moving == surface ? translation.width : 0), y: frame.midY + (moving == surface ? translation.height : 0))
    }
    private func dragRegion(_ surface: DeskSurface, origin: CGPoint, scale: CGFloat) -> some View {
        DeskPreviewDragRegion(enabled: editing, choose: { choose(surface) }, changed: { offset in
            selected = surface
            moving = surface
            translation = offset
        }, ended: { offset in
            if abs(offset.width) + abs(offset.height) >= 4 {
                commitMove(surface, CGPoint(x: origin.x + offset.width / scale, y: origin.y - offset.height / scale))
            }
            moving = nil
            translation = .zero
        }).accessibilityHidden(true)
    }

}

private struct PreviewSelection: ViewModifier {
    let selected: Bool
    let active: Bool
    let signal: Color
    func body(content: Content) -> some View {
        content.overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(selected && active ? signal : .white.opacity(0.1), lineWidth: selected && active ? 1.5 : 0.6).allowsHitTesting(false) }
    }
}


private struct DeskPreviewDragRegion: NSViewRepresentable {
    let enabled: Bool
    let choose: () -> Void
    let changed: (CGSize) -> Void
    let ended: (CGSize) -> Void

    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ view: Region, context: Context) {
        view.enabled = enabled
        view.choose = choose
        view.changed = changed
        view.ended = ended
    }

    final class Region: NSView {
        var enabled = false
        var choose: (() -> Void)?
        var changed: ((CGSize) -> Void)?
        var ended: ((CGSize) -> Void)?
        private var start: CGPoint?

        override func hitTest(_ point: NSPoint) -> NSView? { enabled ? super.hitTest(point) : nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { if enabled { addCursorRect(bounds, cursor: .openHand) } }
        override func mouseDown(with event: NSEvent) {
            start = event.locationInWindow
            choose?()
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            changed?(CGSize(width: event.locationInWindow.x - start.x, height: start.y - event.locationInWindow.y))
        }
        override func mouseUp(with event: NSEvent) {
            guard let start else { return }
            self.start = nil
            ended?(CGSize(width: event.locationInWindow.x - start.x, height: start.y - event.locationInWindow.y))
        }
    }
}
