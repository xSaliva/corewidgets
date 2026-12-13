import AppKit
import CoreServices
import SwiftUI
import WidgetKit

@MainActor @Observable
final class CacheCleanup {
    private static let bookmarkKey = "core-cache-folder-bookmark"
    private static let emptyTrashKey = "core-one-click-empty-trash"
    private(set) var status = CacheWidgetStatus.read()
    private(set) var candidates: [CacheFile] = []
    private(set) var busy = false
    private(set) var notice: String?
    private(set) var emptyTrashEnabled = UserDefaults.standard.bool(forKey: emptyTrashKey)
    private var reviewedFolder: URL?
    @ObservationIgnored private let finderTrash = FinderTrash()

    func chooseFolder(safari: Bool = false) {
        guard !busy else { return }
        let picker = NSOpenPanel()
        picker.title = "Choose an app’s cache folder"
        picker.prompt = "Scan Cache"
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        picker.directoryURL = CacheFiles.home.appending(
            path: safari ? "Library/Caches/com.apple.Safari" : "Library/Caches", directoryHint: .isDirectory)
        if let window = NSApp.keyWindow {
            picker.beginSheetModal(for: window) { [weak self] result in
                if result == .OK, let folder = picker.url { self?.saveFolder(folder) }
            }
        } else {
            picker.begin { [weak self] result in
                if result == .OK, let folder = picker.url { self?.saveFolder(folder) }
            }
        }
    }

    private func saveFolder(_ folder: URL) {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        do {
            let root = try CacheFiles.validate(folder)
            let data = try folder.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
            reviewedFolder = nil
            candidates = []
            notice = nil
            store(.init(folder: root.lastPathComponent, bytes: nil, files: nil, updated: .now))
            Task { try? await scan() }
        } catch {
            notice = error.localizedDescription
        }
    }

    private func resolveFolder() throws -> URL {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey) else {
            throw CoreError("Choose a browser or app cache folder in CoreWidgets.")
        }
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                             relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale else { throw CoreError("Choose the cache folder again to renew access.") }
        return folder
    }

    func forgetFolder() {
        guard !busy else { return }
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        reviewedFolder = nil
        candidates = []
        notice = nil
        store(.init(folder: "Cache", bytes: nil, files: nil, updated: .now, needsFolder: true))
    }

    func openTrash() {
        if !NSWorkspace.shared.open(CacheFiles.home.appending(path: ".Trash", directoryHint: .isDirectory)) {
            notice = "Open Trash from the Dock."
        }
    }

    func enableEmptyTrash() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await finderTrash.authorize(ask: true)
            setEmptyTrashEnabled(true)
            notice = "One-click Empty Trash is enabled."
        } catch {
            notice = error.localizedDescription
        }
    }

    func disableEmptyTrash() {
        guard !busy else { return }
        setEmptyTrashEnabled(false)
        notice = nil
    }

    func emptyTrash() async throws {
        guard ProStore.shared.isPro else { _ = ProGate.allows(.cleanup); throw CoreError("Cache cleanup is part of CoreWidgets Pro.") }
        guard emptyTrashEnabled, !busy else {
            throw CoreError("Enable one-click Empty Trash in CoreWidgets and try again after the current task.")
        }
        busy = true
        defer { busy = false }
        do {
            try await finderTrash.empty()
            notice = "Finder emptied the Trash."
        } catch {
            notice = error.localizedDescription
            throw error
        }
    }

    private func setEmptyTrashEnabled(_ enabled: Bool) {
        emptyTrashEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.emptyTrashKey)
        store(status ?? .init(folder: "Cache", bytes: nil, files: nil, updated: .now, needsFolder: true))
    }

    func scan() async throws {
        guard !busy, ProGate.allows(.cleanup) else { return }
        busy = true
        notice = nil
        reviewedFolder = nil
        candidates = []
        defer { busy = false }
        do {
            let folder = try resolveFolder()
            let files = try await Task.detached(priority: .utility) {
                guard folder.startAccessingSecurityScopedResource() else {
                    throw CoreError("Choose the cache folder again to renew access.")
                }
                defer { folder.stopAccessingSecurityScopedResource() }
                return try CacheFiles.scan(folder)
            }.value
            reviewedFolder = folder
            candidates = files
            store(.init(folder: folder.lastPathComponent, bytes: total(files), files: files.count, updated: .now))
        } catch {
            notice = error.localizedDescription
            store(.init(folder: status?.folder ?? "Cache", bytes: nil, files: nil, updated: .now, needsFolder: true))
            throw error
        }
    }

    func trash(_ selection: Set<URL>) async {
        guard !busy, ProGate.allows(.cleanup), let folder = reviewedFolder else { return }
        let files = candidates.filter { selection.contains($0.id) }
        guard !files.isEmpty else { return }
        if folder.pathComponents.contains("com.apple.Safari"),
           !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty {
            notice = "Quit Safari before moving its cache files to the Trash."
            return
        }
        busy = true
        notice = nil
        do {
            let moved = try await Task.detached(priority: .utility) {
                guard folder.startAccessingSecurityScopedResource() else {
                    throw CoreError("Choose the cache folder again to renew access.")
                }
                defer { folder.stopAccessingSecurityScopedResource() }
                let root = try CacheFiles.validate(folder)
                return files.filter { file in
                    guard CacheFiles.matches(file, in: root) else { return false }
                    do {
                        try FileManager.default.trashItem(at: file.url, resultingItemURL: nil)
                        return true
                    } catch { return false }
                }.count
            }.value
            busy = false
            try? await scan()
            notice = moved == files.count
                ? "Moved \(moved) files to the Trash."
                : "Moved \(moved) of \(files.count) files. The rest changed or could not be moved."
        } catch {
            busy = false
            notice = error.localizedDescription
        }
    }

    private func total(_ files: [CacheFile]) -> Int64 {
        files.reduce(0) { sum, file in sum + min(file.bytes, Int64.max - sum) }
    }

    private func store(_ incoming: CacheWidgetStatus) {
        var status = incoming
        status.emptyTrashEnabled = emptyTrashEnabled
        self.status = status
        do { try status.write() }
        catch { notice = error.localizedDescription }
        WidgetCenter.shared.reloadTimelines(ofKind: "core.cleanup")
    }
}

private actor FinderTrash {
    private let suite: AEEventClass = 0x666E6472 // fndr
    private let command: AEEventID = 0x656D7074 // empt
    private var target: NSAppleEventDescriptor { NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder") }

    func authorize(ask: Bool) throws {
        let target = target
        let result = AEDeterminePermissionToAutomateTarget(target.aeDesc, suite, command, ask)
        guard result == noErr else {
            throw CoreError("Allow CoreWidgets to control Finder in Privacy & Security → Automation.")
        }
    }

    func empty() throws {
        try authorize(ask: false)
        let event = NSAppleEventDescriptor(eventClass: suite, eventID: command, targetDescriptor: target,
                                           returnID: -1, transactionID: 0)
        let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 30)
        let errorCode: AEKeyword = 0x6572726E // errn
        if let status = reply.paramDescriptor(forKeyword: errorCode)?.int32Value, status != 0 {
            throw CoreError("Finder could not empty the Trash (\(status)).")
        }
    }
}

struct CacheCleanupView: View {
    let cleanup: CacheCleanup
    @State private var selected: Set<URL> = []
    @State private var confirmsTrash = false
    @State private var confirmsOneClick = false

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                Text("Browser & App Cache").font(.headline)
                Text("Choose one app’s cache folder, then review the files. The scan lists up to 200 of the largest eligible files. Empty the Trash separately when you want to reclaim the space.")
                    .foregroundStyle(Finish.secondary)
                HStack {
                    Button("Safari Cache…") { cleanup.chooseFolder(safari: true) }
                    Button("Choose App Cache…") { cleanup.chooseFolder() }
                    Button("Scan Cache") { Task { try? await cleanup.scan() } }
                        .disabled(cleanup.status?.needsFolder != false)
                    if cleanup.status?.needsFolder == false {
                        Button("Forget Folder", action: cleanup.forgetFolder)
                    }
                    Spacer()
                    if cleanup.busy { ProgressView().controlSize(.small) }
                }
                .buttonStyle(ControlButton())
                .disabled(cleanup.busy)
                if let status = cleanup.status, let files = status.files, let bytes = status.bytes {
                    Text("\(status.folder) · \(files) files · \(Measures.bytes(bytes))").font(.subheadline.weight(.semibold))
                }
                if let notice = cleanup.notice {
                    Text(notice).foregroundStyle(Finish.secondary)
                }
                if !cleanup.candidates.isEmpty {
                    HStack {
                        Button("Select All") { selected = Set(cleanup.candidates.map(\.id)) }
                        Button("Clear Selection") { selected = [] }.disabled(selected.isEmpty)
                        Spacer()
                        Button("Move \(selected.count) to Trash", role: .destructive) { confirmsTrash = true }
                            .disabled(selected.isEmpty)
                    }
                    .buttonStyle(ControlButton())
                    LazyVStack(spacing: 7) {
                        ForEach(cleanup.candidates) { file in
                            Toggle(isOn: Binding(get: { selected.contains(file.id) }, set: { active in
                                if active { selected.insert(file.id) } else { selected.remove(file.id) }
                            })) {
                                HStack {
                                    Text(file.name).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(Measures.bytes(file.bytes)).foregroundStyle(Finish.secondary)
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                }
                Text("Safari cache is usually in Library/Caches/com.apple.Safari or in Safari’s container under Data/Library/Caches. Safari’s Develop menu can also empty its own caches.")
                    .font(.caption).foregroundStyle(Finish.secondary)
                Divider()
                Text("Trash").font(.headline)
                HStack {
                    Button("Open Trash", action: cleanup.openTrash)
                    if cleanup.emptyTrashEnabled {
                        Button("Empty Trash", role: .destructive) { Task { try? await cleanup.emptyTrash() } }
                        Button("Disable One-Click") { cleanup.disableEmptyTrash() }
                    } else {
                        Button("Enable One-Click Empty Trash") { confirmsOneClick = true }
                    }
                }
                .buttonStyle(ControlButton())
                .disabled(cleanup.busy)
            }
        }
        .onChange(of: cleanup.candidates) { selected = [] }
        .task {
            if cleanup.status?.needsFolder == false, cleanup.candidates.isEmpty { try? await cleanup.scan() }
        }
        .confirmationDialog("Move \(selected.count) cache files to the Trash?", isPresented: $confirmsTrash,
                            titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) {
                let selection = selected
                Task { await cleanup.trash(selection) }
            }
        }
        .confirmationDialog("Enable one-click Empty Trash?", isPresented: $confirmsOneClick,
                            titleVisibility: .visible) {
            Button("Allow Finder") { Task { await cleanup.enableEmptyTrash() } }
        } message: {
            Text("Empty Trash permanently deletes everything in the Trash. Once enabled, one click runs the command.")
        }
    }
}
