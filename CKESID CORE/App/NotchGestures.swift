import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Let AppKit hold the mouse from press to release, including across windows and displays.
struct RecordHandle: NSViewRepresentable {
    let controller: QuickPanelController
    let cover: Data?

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {
        view.controller = controller
        view.cover = cover
        view.toolTip = "Drag the record onto your desktop. Right-click for placement options."
    }

    final class Handle: NSView {
        weak var controller: QuickPanelController?
        var cover: Data?
        private var start: CGPoint?
        private var ghost: NSPanel?
        private var escapeMonitor: Any?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { start = window?.convertPoint(toScreen: event.locationInWindow) }
        override func mouseDragged(with event: NSEvent) {
            guard let start, let window else { return }
            let point = window.convertPoint(toScreen: event.locationInWindow)
            if ghost == nil {
                guard hypot(point.x - start.x, point.y - start.y) >= 5 else { return }
                controller?.recordDragging = true
                let preview = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 66, height: 66),
                                      styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
                preview.isReleasedWhenClosed = false
                preview.backgroundColor = .clear
                preview.isOpaque = false
                preview.hasShadow = false
                preview.ignoresMouseEvents = true
                preview.level = .popUpMenu
                preview.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
                let image = cover.flatMap { NSImage(data: $0) }
                preview.contentView = NSHostingView(rootView: ZStack {
                    Circle().fill(Color(white: 0.12))
                    if let image {
                        Image(nsImage: image).resizable().scaledToFill().clipShape(Circle()).padding(4)
                    } else { CKesidMark().fill(.white).padding(20) }
                    Circle().strokeBorder(Color(white: 0.8), lineWidth: 1)
                    Circle().fill(.black).frame(width: 6, height: 6)
                })
                ghost = preview
                escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard event.keyCode == 53 else { return event }
                    self?.finish()
                    return nil
                }
            }
            ghost?.setFrameOrigin(CGPoint(x: point.x - 33, y: point.y - 33))
            ghost?.orderFrontRegardless()
        }
        override func mouseUp(with event: NSEvent) {
            defer { finish() }
            guard ghost != nil, let window, let controller else { return }
            let point = window.convertPoint(toScreen: event.locationInWindow)
            if controller.releaseRecord(at: point), !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
            }
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = NSMenu()
            let action = menu.addItem(withTitle: "Place Live Music on This Display", action: #selector(placeRecord), keyEquivalent: "")
            action.target = self
            return menu
        }
        @objc private func placeRecord() { controller?.placeRecordOnDisplay() }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { finish() }
            super.viewWillMove(toWindow: newWindow)
        }
        private func finish() {
            start = nil
            ghost?.orderOut(nil)
            ghost = nil
            controller?.recordDragging = false
            if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }
        }
    }
}

