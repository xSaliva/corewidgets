import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DeskLayoutDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct DeskLayoutsView: View {
    let model: CoreModel
    let panel: QuickPanelController
    var embedded = false
    var history: DeskEditHistory?
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var exporting = false
    @State private var document = DeskLayoutDocument(data: Data())
    @State private var message: String?
    @State private var name = ""
    @State private var saving = false
    @State private var renaming: String?
    @State private var deleting: NotchPreset?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                if !embedded {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Layouts").font(.system(size: 25, weight: .semibold)).tracking(-0.6)
                        Text("Your whole desk, remembered.").font(.system(size: 13)).foregroundStyle(Finish.secondary)
                    }
                } else {
                    Text("Save the desk you’ve made, or try a ready-made setup.")
                        .font(.system(size: 13)).foregroundStyle(Finish.secondary)
                }
                Spacer()
                Button { if ProGate.allows(.layouts) { name = ""; saving = true } } label: { Label("Save current desk", systemImage: "plus") }
                    .buttonStyle(ControlButton(prominent: true)).accessibilityIdentifier("desk-save-layout")
                if !embedded { Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
            }
            if embedded { cards }
            else { ScrollView { cards }.frame(maxHeight: 390) }
            if renaming != nil {
                HStack {
                    TextField("Layout name", text: $name)
                    Button("Cancel") { renaming = nil }
                    Button("Rename") { if let id = renaming { panel.renamePreset(id, to: name); renaming = nil } }
                        .disabled(!panel.presets.canSaveName(name, except: renaming))
                }
            }
            HStack {
                Button("Import layout…") { importing = true }.accessibilityIdentifier("desk-import-layout")
                Button("Export current desk…") {
                    do {
                        guard let layout = panel.deskScenes.exported() else { return }
                        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                        document = DeskLayoutDocument(data: try encoder.encode(layout))
                        exporting = true
                    } catch { message = error.localizedDescription }
                }.accessibilityIdentifier("desk-export-layout")
                Spacer()
            }
            if let message { Text(message).font(.caption).foregroundStyle(Finish.secondary).accessibilityIdentifier("desk-message") }
        }.padding(embedded ? 0 : 24).frame(width: embedded ? nil : 640).background(Finish.base).foregroundStyle(Finish.text)
            .popover(isPresented: $saving) { saveForm }
            .accessibilityElement(children: .contain).accessibilityIdentifier("desk-layouts")
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 128 * 1024 else { throw CoreError("Choose a layout smaller than 128 KB.") }
                    try panel.deskScenes.importFile(Data(contentsOf: url))
                    message = "Layout imported and applied."
                } catch { message = error.localizedDescription }
            }
            .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "CoreWidgets Desk") { result in
                switch result { case .success: message = "Layout exported."; case .failure(let error): message = error.localizedDescription }
            }
            .alert("Delete layout?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Cancel", role: .cancel) { deleting = nil }
                Button("Delete", role: .destructive) { if let deleting { panel.removePreset(deleting.id) }; deleting = nil }
            } message: { Text("This removes the saved layout from this Mac.") }
    }
    private var cards: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Ready to use").font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [.init(.flexible()), .init(.flexible()), .init(.flexible())], spacing: 12) {
                ForEach(NotchPreset.builtIn) { preset in layoutCard(preset) }
            }
            if !panel.presets.custom.isEmpty {
                Text("Your layouts").font(.system(size: 16, weight: .semibold)).padding(.top, 6).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 12) {
                    ForEach(panel.presets.custom) { preset in layoutCard(preset) }
                }
            } else {
                Label("Make yourself at home, then save your first layout here.", systemImage: "rectangle.3.group")
                    .font(.system(size: 13)).foregroundStyle(Finish.secondary).padding(.vertical, 10)
            }
        }
    }

    private func layoutCard(_ preset: NotchPreset) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: preset.id == "work" ? "calendar" : preset.id == "laptop" ? "laptopcomputer" : preset.id == "music" ? "opticaldisc" : "rectangle.3.group")
                    .font(.system(size: 23, weight: .light)).foregroundStyle(model.finish.accent)
                Spacer()
                if preset.id == panel.presets.selectedID { Image(systemName: "checkmark.circle.fill").foregroundStyle(model.finish.accent) }
            }
            Text(preset.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
            Text(preset.modules.map(\.panelTitle).joined(separator: " · "))
                .font(.system(size: 12)).foregroundStyle(Finish.secondary).lineLimit(2).frame(height: 30, alignment: .topLeading)
            HStack {
                Button(preset.id == panel.presets.selectedID ? "Apply again" : "Use layout") {
                    let apply = { panel.deskScenes.rememberDesktop(true); panel.selectPreset(preset.id) }
                    if let history { history.perform(panel, apply) } else { apply() }
                    message = preset.name + " layout applied."
                }.buttonStyle(ControlButton(small: true)).accessibilityIdentifier("desk-use-" + preset.id)
                Spacer(minLength: 0)
                if panel.presets.custom.contains(where: { $0.id == preset.id }) {
                    Menu {
                        Button("Update from current desk") { panel.deskScenes.updateLayoutFromCurrent(preset.id); message = "Layout updated." }
                        Button("Rename…") { name = preset.name; renaming = preset.id }
                        Button("Delete…", role: .destructive) { deleting = preset }
                    } label: { Image(systemName: "ellipsis") }.menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for " + preset.name)
                }
            }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Finish.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(preset.id == panel.presets.selectedID ? model.finish.accent.opacity(0.6) : Finish.line) }
    }

    private var saveForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save your desk").font(.headline)
            Text("Remembers your player, bar, notch, pet, dials and appearance.")
                .font(.system(size: 12)).foregroundStyle(Finish.secondary)
            TextField("Layout name", text: $name).textFieldStyle(.roundedBorder).accessibilityIdentifier("desk-layout-name")
            HStack {
                Button("Cancel") { saving = false }
                Spacer()
                Button("Save") {
                    guard panel.presets.canSaveName(name) else { return }
                    panel.deskScenes.rememberDesktop(true)
                    panel.savePreset(name)
                    panel.deskScenes.captureCurrent()
                    message = "Layout saved. Find it here or in the menu bar."
                    name = ""; saving = false
                }.disabled(!panel.presets.canSaveName(name)).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("desk-layout-confirm")
            }
        }.padding(20).frame(width: 320)
    }

}
