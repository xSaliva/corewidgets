import Foundation
import IOKit.ps
import WidgetKit

/// Asks WidgetKit to redraw the battery widgets when the charger is connected or removed, or the charge changes,
/// even while the dashboard is closed. IOKit posts these notifications itself; nothing is polled.
@MainActor
final class PowerWatcher {
    static let shared = PowerWatcher()
    private var source: CFRunLoopSource?
    /// A short note for the notch: symbol and text.
    var onNotice: ((String, String) -> Void)?
    private var noticed: (state: String?, percent: Int?) = (nil, nil)
    private var lastState: String?
    private var lastPercent: Int?
    private var lastReload = Date.distantPast

    func start() {
        guard source == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let created = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let watcher = Unmanaged<PowerWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.changed() }
        }, context)?.takeRetainedValue() else { return }
        source = created
        CFRunLoopAddSource(CFRunLoopGetMain(), created, .defaultMode)
        let battery = PowerHardware.read()
        lastState = battery?.state
        lastPercent = battery?.percent
        noticed = (lastState, lastPercent)
    }

    private func changed() {
        let battery = PowerHardware.read()
        let reading = (battery?.state, battery?.percent)
        if let note = BatteryNotice.notice(from: noticed, to: reading) { onNotice?(note.0, note.1) }
        noticed = reading
        let stateChanged = battery?.state != lastState
        // Whole-percent changes are frequent; a five-point step or a source change is worth a widget refresh.
        let percentStep = abs((battery?.percent ?? 0) - (lastPercent ?? 0)) >= 5
        guard stateChanged || percentStep else { return }
        let now = Date()
        guard stateChanged || now.timeIntervalSince(lastReload) >= 120 else { return }
        lastState = battery?.state
        lastPercent = battery?.percent
        lastReload = now
        WidgetCenter.shared.reloadTimelines(ofKind: "core.power")
        WidgetCenter.shared.reloadTimelines(ofKind: "core.overview")
    }
}
