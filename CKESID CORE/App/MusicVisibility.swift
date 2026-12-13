import AppKit
import SwiftUI

// The dashboard is hosted in an AppKit window, so SwiftUI's scenePhase does not
// describe its visibility. Follow the actual window and clipped console instead.
struct MusicWindowVisibility: NSViewRepresentable {
    @Binding var visible: Bool

    func makeNSView(context: Context) -> Monitor { Monitor() }
    func updateNSView(_ view: Monitor, context: Context) {
        view.changed = { value in if visible != value { visible = value } }
        view.scheduleUpdate()
    }

    final class Monitor: NSView {
        var changed: ((Bool) -> Void)?
        private var pending = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                             NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification] {
                    NotificationCenter.default.addObserver(self, selector: #selector(windowChanged(_:)), name: name, object: window)
                }
                if let clip = enclosingScrollView?.contentView {
                    clip.postsBoundsChangedNotifications = true
                    NotificationCenter.default.addObserver(self, selector: #selector(windowChanged(_:)),
                                                           name: NSView.boundsDidChangeNotification, object: clip)
                }
            }
            scheduleUpdate()
        }
        override func layout() { super.layout(); scheduleUpdate() }
        @objc private func windowChanged(_ notification: Notification) {
            if notification.name == NSWindow.willCloseNotification { changed?(false) }
            else { scheduleUpdate() }
        }
        func scheduleUpdate() {
            guard !pending else { return }
            pending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                pending = false
                let value = window?.isVisible == true && window?.occlusionState.contains(.visible) == true
                    && !isHiddenOrHasHiddenAncestor && !visibleRect.isEmpty
                changed?(value)
            }
        }
    }
}
