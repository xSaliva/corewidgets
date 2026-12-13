import AppKit
import SwiftUI

extension DeskStarter {
    /// Lays out the whole desk. Undoable from My Desk.
    @MainActor func apply(to panel: QuickPanelController, history: DeskEditHistory, pro: Bool) {
        guard let current = panel.deskScenes.snapshot() else { return }
        let draft = arrangement(from: current, pro: pro)
        history.perform(panel) {
            if self == .minimal {
                panel.selectPreset(nil)
                panel.replaceDeskModules(modules(pro: pro))
            } else { panel.selectPreset(rawValue) }
            panel.deskScenes.apply(draft)
            panel.deskScenes.captureCurrent()
        }
    }
}

/// The first minute: a player, a pet and the Launcher. Also opens from the Help menu, where it leaves the desk as it is.
struct WelcomeView: View {
    let model: CoreModel
    let panel: QuickPanelController
    let history: DeskEditHistory
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0
    @State private var source: MusicSource
    @State private var pet: CompanionSkin? = .pip
    private let spotifyInstalled: Bool

    init(model: CoreModel, panel: QuickPanelController, history: DeskEditHistory) {
        self.model = model
        self.panel = panel
        self.history = history
        let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: MusicSource.spotify.bundleIdentifier) != nil
        spotifyInstalled = installed
        let current = model.services.musicSource
        _source = State(initialValue: current == .spotify && !installed ? .appleMusic : current)
    }

    private var title: String {
        switch step {
        case 0: "What do you listen to?"
        case 1: "Pick a companion."
        default: "One shortcut to remember."
        }
    }
    private var detail: String {
        switch step {
        case 0: "Your music shows in the notch and on your desktop."
        case 1: "It walks along your Dock and dances to your music."
        default: "Press it anywhere. Open apps, find files, do sums, run your Shortcuts."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 6) {
                ForEach(0..<3) { index in
                    Capsule().fill(index <= step ? model.finish.accent : Finish.line).frame(width: index == step ? 26 : 12, height: 5)
                }
                Spacer()
                Button("Skip") { finish() }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Finish.secondary)
                    .keyboardShortcut(.cancelAction).accessibilityIdentifier("welcome-skip")
            }.accessibilityElement(children: .contain)
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.system(size: 30, weight: .semibold)).tracking(-1).accessibilityAddTraits(.isHeader)
                Text(detail).font(.system(size: 14)).foregroundStyle(Finish.secondary)
            }
            Group {
                switch step {
                case 0: music
                case 1: pets
                default: launcher
                }
            }.frame(height: 150)
            HStack(spacing: 10) {
                Text(hint).font(.system(size: 11)).foregroundStyle(Finish.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if step == 0 {
                    Button("Not now") { go(1) }.buttonStyle(ControlButton()).accessibilityIdentifier("welcome-no-music")
                    Button("Continue") { useMusic(); go(1) }.buttonStyle(ControlButton(prominent: true)).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("welcome-music")
                } else if step == 1 {
                    Button("Continue") { usePet(); go(2) }.buttonStyle(ControlButton(prominent: true)).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("welcome-pet")
                } else {
                    Button("Done") { finish() }.buttonStyle(ControlButton()).accessibilityIdentifier("welcome-done")
                    Button("Try it now") { finish(); LauncherController.shared.show() }
                        .buttonStyle(ControlButton(prominent: true)).keyboardShortcut(.defaultAction).accessibilityIdentifier("welcome-launcher")
                }
            }.frame(minHeight: 36)
        }
        .padding(30).frame(width: 580).background(Finish.base).foregroundStyle(Finish.text)
        .environment(\.coreFinish, model.finish).coreCursor()
    }

    private var hint: String {
        switch step {
        case 0: "macOS will ask if CoreWidgets may control your player."
        case 1: "Change or hide it any time in Settings."
        default:
            if LauncherController.shared.hotKeyFailed { "Another app already uses this shortcut. The Launcher is also in the menu bar." }
            else if !ProStore.shared.isPro { "Part of CoreWidgets Pro." }
            else { "" }
        }
    }

    private var music: some View {
        HStack(spacing: 14) {
            ForEach(MusicSource.allCases) { item in
                let missing = item == .spotify && !spotifyInstalled
                card(selected: source == item, identifier: "welcome-" + item.rawValue) { source = item } content: {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleIdentifier) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 62, height: 62)
                    } else {
                        Image(systemName: "music.note").font(.system(size: 34, weight: .light)).frame(height: 62)
                    }
                    Text(item.title).font(.system(size: 15, weight: .semibold))
                    if missing { Text("Not installed").font(.system(size: 11)).foregroundStyle(Finish.secondary) }
                }.disabled(missing).opacity(missing ? 0.5 : 1)
            }
        }
    }

    private var pets: some View {
        HStack(spacing: 14) {
            ForEach([CompanionSkin.pip, .relay]) { skin in
                card(selected: pet == skin, identifier: "welcome-pet-" + skin.rawValue) { pet = skin } content: {
                    Image(decorative: CompanionArtwork.sprite(skin, monochrome: model.finish == .monochrome), scale: 1)
                        .interpolation(.none).resizable().scaledToFit().frame(width: 72, height: 72)
                    Text(skin.title).font(.system(size: 15, weight: .semibold))
                }
            }
            card(selected: pet == nil, identifier: "welcome-pet-none") { pet = nil } content: {
                Image(systemName: "nosign").font(.system(size: 34, weight: .ultraLight)).foregroundStyle(Finish.secondary).frame(height: 72)
                Text("No pet").font(.system(size: 15, weight: .semibold))
            }
        }
    }

    private var launcher: some View {
        HStack(spacing: 14) {
            key("⌥", "option", width: 92)
            Text("+").font(.system(size: 22, weight: .light)).foregroundStyle(Finish.secondary)
            key("Space", "", width: 250)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore).accessibilityLabel("Option and Space")
    }

    private func key(_ symbol: String, _ name: String, width: CGFloat) -> some View {
        VStack(spacing: 5) {
            Text(symbol).font(.system(size: 25, weight: .medium))
            if !name.isEmpty { Text(name).font(.system(size: 11)).foregroundStyle(Finish.secondary) }
        }
        .frame(width: width, height: 86)
        .background(Finish.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Finish.line) }
        .shadow(color: .black.opacity(0.14), radius: 0, y: 3)
    }

    private func card(selected: Bool, identifier: String, action: @escaping () -> Void, @ViewBuilder content: () -> some View) -> some View {
        Button(action: action) {
            VStack(spacing: 9) { content() }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(selected ? model.finish.activeFill.opacity(0.12) : Finish.surface, in: RoundedRectangle(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(selected ? model.finish.accent : Finish.line, lineWidth: selected ? 2 : 1) }
                .contentShape(RoundedRectangle(cornerRadius: 15))
        }.buttonStyle(.plain).accessibilityIdentifier(identifier).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func go(_ next: Int) { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { step = next } }

    private func useMusic() {
        // A new desk gets the music layout; one the person has already arranged stays as it is.
        if panel.setupProgress.shouldOffer { DeskStarter.music.apply(to: panel, history: history, pro: ProStore.shared.isPro) }
        if model.services.musicSource == source { model.services.connectMusic() } else { model.services.selectMusicSource(source) }
    }

    private func usePet() {
        if let pet { panel.pet.setSkin(pet) }
        panel.pet.setEnabled(pet != nil)
    }

    private func finish() { panel.setupProgress.finish(); dismiss() }
}
