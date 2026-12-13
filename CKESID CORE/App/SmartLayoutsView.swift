import SwiftUI

struct SmartLayoutNoticeView: View {
    let panel: QuickPanelController
    var body: some View {
        if let notice = panel.smartNotice {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").foregroundStyle(panel.finish.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(notice.title).font(.system(size: 12, weight: .semibold))
                    Text(notice.detail).font(.system(size: 11)).foregroundStyle(Finish.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if panel.canUndoSmartLayout {
                    Button("Undo") { panel.undoSmartLayout() }.accessibilityIdentifier("smart-layout-undo")
                }
                if panel.automaticLayoutsPaused {
                    Button("Resume") { panel.resumeSmartLayouts() }.accessibilityIdentifier("smart-layout-resume")
                }
                Button { panel.dismissSmartNotice() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Dismiss automatic layout message")
            }.buttonStyle(ControlButton(small: true)).padding(14)
                .background(Finish.surface, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("smart-layout-notice")
        }
    }
}

struct SmartLayoutsView: View {
    let model: CoreModel
    let panel: QuickPanelController
    @State private var advanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Automatic layouts", systemImage: "sparkles").font(.system(size: 16, weight: .semibold))
                    Text("A desk that follows your day.").font(.system(size: 12)).foregroundStyle(Finish.secondary)
                }
                Spacer()
                Toggle("Automatic layouts", isOn: Binding(get: { panel.smartLayouts.preferences.enabled }, set: panel.smartLayouts.setEnabled))
                    .labelsHidden().toggleStyle(.switch).accessibilityIdentifier("smart-layouts-enabled")
            }
            if panel.smartNotice != nil { SmartLayoutNoticeView(panel: panel) }
            if panel.smartLayouts.preferences.enabled {
                VStack(spacing: 0) {
                    rule("During focus", detail: "A CoreWidgets focus session is running.", icon: "timer", key: \.focus, identifier: "smart-rule-focus")
                    Divider().padding(.vertical, 12)
                    rule("With a second display", detail: "Two or more displays are available.", icon: "display.2", key: \.externalDisplay, identifier: "smart-rule-display")
                    Divider().padding(.vertical, 12)
                    if let output = model.audio.device {
                        HStack {
                            ruleLabel("With " + output.name, detail: "Follows this audio output.", icon: "speaker.wave.2")
                            Spacer()
                            Picker("Layout for " + output.name, selection: Binding(get: { panel.outputLayouts.preset(for: output.uid, in: panel.presets) }, set: { panel.setOutputLayout($0, for: output.uid) })) {
                                layoutOptions
                            }.labelsHidden().frame(width: 170).accessibilityIdentifier("output-layout-rule")
                        }
                    } else { ruleLabel("Audio output", detail: "Connect an output to choose its layout.", icon: "speaker.wave.2") }
                    Divider().padding(.vertical, 12)
                    rule("On battery", detail: "Your Mac is unplugged from power.", icon: "battery.75percent", key: \.battery, identifier: "smart-rule-battery")
                }
                Text("When conditions overlap, the first matching rule above wins. When it ends, the next matching layout takes over; with no match, your previous desk returns. Manual edits take priority.")
                    .font(.system(size: 11)).foregroundStyle(Finish.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Choose when a saved layout should appear. Turning this on enables your chosen rules; leaving a rule on None keeps it inactive.")
                    .font(.system(size: 12)).foregroundStyle(Finish.secondary).fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup("Layout memory", isExpanded: $advanced) {
                Toggle("Remember desktop for manual layout changes", isOn: Binding(get: { panel.deskScenes.remembersDesktop }, set: { value in
                    panel.takeManualControl(); panel.deskScenes.rememberDesktop(value)
                })).accessibilityIdentifier("scene-remember-desktop").padding(.top, 9)
                Text("Automatic changes use the saved desk and restore your previous setup without replacing your personal layouts.")
                    .font(.system(size: 11)).foregroundStyle(Finish.secondary).padding(.top, 4)
            }.font(.system(size: 12))
        }.padding(20).background(Finish.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Finish.line) }
    }

    private func rule(_ title: String, detail: String, icon: String, key: WritableKeyPath<SmartLayoutPreferences, String?>, identifier: String) -> some View {
        HStack {
            ruleLabel(title, detail: detail, icon: icon)
            Spacer()
            Picker(title, selection: Binding(get: { panel.smartLayouts.preferences[keyPath: key] }, set: { panel.smartLayouts.assign($0, to: key) })) {
                layoutOptions
            }.labelsHidden().frame(width: 170).accessibilityIdentifier(identifier)
        }
    }
    private func ruleLabel(_ title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon).font(.system(size: 17, weight: .light)).frame(width: 23).foregroundStyle(panel.finish.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(2)
                Text(detail).font(.system(size: 11)).foregroundStyle(Finish.secondary)
            }
        }
    }
    private var layoutOptions: some View {
        Group {
            Text("None").tag(String?.none)
            ForEach(panel.presets.all) { Text($0.name).tag(String?.some($0.id)) }
        }
    }
}
