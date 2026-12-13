import AppKit
import SwiftUI

@MainActor
enum ProWindow {
    private static var window: NSWindow?

    static func show(highlighting feature: ProFeature? = nil) {
        ProStore.shared.start()
        if ProStore.free, ProStore.forced == nil { return }
        let view = ProView(highlight: feature) { window?.close() }
            .environment(\.coreFinish, CoreModel.shared.finish)
            .preferredColorScheme(CoreModel.shared.appearance.scheme)
        if let window {
            window.contentViewController = NSHostingController(rootView: view)
        } else {
            let created = NSWindow(contentViewController: NSHostingController(rootView: view))
            created.title = "CoreWidgets Pro"
            created.styleMask = [.titled, .closable, .fullSizeContentView]
            created.titlebarAppearsTransparent = true
            created.titleVisibility = .hidden
            created.isReleasedWhenClosed = false
            created.level = .floating
            window = created
        }
        // Size the window to its content first; otherwise it grows past the bottom of the screen after it is placed.
        if let window, let content = window.contentViewController?.view {
            content.layoutSubtreeIfNeeded()
            window.setContentSize(content.fittingSize)
        }
        // Open on the display the person is using, not wherever the dashboard last was.
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main,
           let window {
            let size = window.frame.size, area = screen.visibleFrame
            window.setFrameOrigin(CGPoint(x: area.midX - size.width / 2, y: max(area.minY, min(area.maxY - size.height, area.midY - size.height / 2 + area.height * 0.08))))
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

/// The few reasons to buy that the window shows. Every Pro feature belongs to one, or to the "also" line.
struct ProHighlight: Identifiable {
    let icon: String, title: String, detail: String, features: Set<ProFeature>
    var id: String { title }

    static let all: [ProHighlight] = [
        .init(icon: "magnifyingglass", title: "Launcher", detail: "Apps, files, clipboard and Shortcuts with ⌥ Space", features: [.launcher]),
        .init(icon: "opticaldisc", title: "Music you can see", detail: "Vinyl and sleeve players, live spectrum", features: [.livePlayerStyles, .spectrum]),
        .init(icon: "sun.max", title: "Volume and brightness in the notch", detail: "Instead of the macOS overlay", features: [.notchControls]),
        .init(icon: "dock.rectangle", title: "Your whole desk", detail: "Desktop Bar, layouts, focus cycles and Pocket", features: [.desktopBar, .layouts, .focusCycles, .pocket]),
        .init(icon: "pawprint", title: "All six pets", detail: "With their accessories", features: [.pets]),
    ]
    static let also: Set<ProFeature> = [.cleanup, .instruments]
}

struct ProView: View {
    var highlight: ProFeature?
    var close: () -> Void = {}
    @State private var store = ProStore.shared
    @Environment(\.coreFinish) private var finish
    @State private var code = ""

    private var trialEnded: Bool { !store.isPro && store.trialEnd != nil }
    private var subtitle: String {
        if store.ownsPro { return "Unlocked on this Mac" }
        if let days = store.trialDaysLeft { return ProCopy.daysLeft(days) }
        if trialEnded { return "Your free trial has ended" }
        return "Everything CoreWidgets can do"
    }

    private var note: String {
        if store.ownsPro { return "Thank you for supporting CoreWidgets." + (store.license?.hint.map { " Activation code ending in \($0)." } ?? "") }
        if trialEnded { return "Your settings are saved. " + ProCopy.free }
        return ProCopy.free
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                CKesidMark().fill(finish.accent).frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text("CoreWidgets Pro").font(.system(size: 22, weight: .semibold)).tracking(-0.5)
                    Text(subtitle)
                        .font(.system(size: 13)).foregroundStyle(Finish.secondary)
                        .accessibilityIdentifier("pro-status")
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(ProHighlight.all) { item in
                    let asked = highlight.map(item.features.contains) ?? false
                    HStack(spacing: 14) {
                        Image(systemName: item.icon).font(.system(size: 17)).foregroundStyle(finish.accent).frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.system(size: 14, weight: .semibold))
                            Text(item.detail).font(.system(size: 12)).foregroundStyle(Finish.secondary)
                        }
                        Spacer(minLength: 0)
                        if store.isPro { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(finish.accent) }
                    }
                    .padding(.vertical, 8).padding(.horizontal, 12)
                    .background(asked ? finish.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
                let alsoAsked = highlight.map(ProHighlight.also.contains) ?? false
                Text("Plus cache cleanup, CPU, GPU and Calendar")
                    .font(.system(size: 12, weight: alsoAsked ? .semibold : .regular)).foregroundStyle(alsoAsked ? finish.accent : Finish.secondary)
                    .padding(.vertical, 8).padding(.horizontal, 12)
            }
            .padding(6)
            .background(Finish.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Finish.line) }
            if !store.ownsPro {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(ProCopy.price).font(.system(size: 34, weight: .bold)).tracking(-1).accessibilityIdentifier("pro-price")
                    Text("Pay once. No subscription.").font(.system(size: 13)).foregroundStyle(Finish.secondary)
                }
            }
            Text(note)
                .font(.system(size: 12)).foregroundStyle(Finish.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let message = store.message {
                Text(message).font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if !store.ownsPro {
                HStack(spacing: 8) {
                    TextField("CW-XXXXX-XXXXX-XXXXX-XXXXX", text: $code)
                        .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced)).autocorrectionDisabled()
                        .onSubmit(activate)
                        .accessibilityLabel("Activation code").accessibilityIdentifier("pro-code")
                    Button("Activate", action: activate).buttonStyle(ControlButton())
                        .disabled(store.busy || code.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("pro-activate")
                }
            }
            HStack(spacing: 10) {
                if store.ownsPro {
                    Button("Deactivate This Mac") { Task { await store.deactivate() } }
                        .buttonStyle(ControlButton()).disabled(store.busy).accessibilityIdentifier("pro-deactivate")
                }
                Spacer()
                if store.ownsPro {
                    Button("Done", action: close).buttonStyle(ControlButton(prominent: true)).keyboardShortcut(.defaultAction)
                } else {
                    Button("Buy CoreWidgets Pro…", action: store.openStore)
                        .buttonStyle(ControlButton(prominent: !store.canStartTrial))
                        .accessibilityIdentifier("pro-purchase")
                    if store.canStartTrial {
                        Button("Try Free for 7 Days") {
                            Task {
                                await store.startTrial()
                                if store.isPro { close() }
                            }
                        }
                        .buttonStyle(ControlButton(prominent: true))
                        .disabled(store.busy)
                        .accessibilityIdentifier("pro-trial")
                    }
                }
            }
        }
        .padding(.horizontal, 26).padding(.top, 34).padding(.bottom, 24)
        .frame(width: 470)
        .background(Finish.base)
        .foregroundStyle(Finish.text)
    }

    private func activate() {
        Task {
            await store.activate(code)
            if store.ownsPro { close() }
        }
    }
}
