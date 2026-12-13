import AppKit
import Observation
import UniformTypeIdentifiers

struct PocketEntry: Codable, Equatable, Identifiable {
    var id = UUID()
    let title: String
    let identity: String
    let bookmark: Data?
    let link: String?
    var isFile: Bool { bookmark != nil }
    var valid: Bool {
        !title.isEmpty && title.count <= 120 && identity.count <= 4096
            && ((bookmark != nil && bookmark!.count <= 65536 && link == nil) || (bookmark == nil && link.flatMap(PocketInput.webURL) != nil))
    }
}

enum PocketInput {
    static func webURL(_ text: String) -> URL? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count <= 4096, let parts = URLComponents(string: value),
              ["https", "http"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        return parts.url
    }
    @MainActor static func urls(from pasteboard: NSPasteboard) -> [URL] {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty { return Array(urls.prefix(20)) }
        return pasteboard.string(forType: .string).flatMap(webURL).map { [$0] } ?? []
    }
}

@MainActor @Observable final class DeskPocket {
    static let limit = 20
    private let defaults: UserDefaults
    private let key: String
    private(set) var entries: [PocketEntry]
    var message: String?
    @ObservationIgnored private var picker: NSOpenPanel?
    @ObservationIgnored var draggingChanged: ((Bool) -> Void)?
    @ObservationIgnored var pickerFinished: (() -> Void)?

    init(defaults: UserDefaults = .standard, key: String = DeskPreferenceKey.make("core-desk-pocket-v1")) {
        self.defaults = defaults; self.key = key
        let decoded = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([PocketEntry].self, from: $0) } ?? []
        var seen = Set<String>()
        entries = Array(decoded.filter { $0.valid && seen.insert($0.identity).inserted }.prefix(Self.limit))
    }

    @discardableResult func add(_ url: URL) -> Bool {
        guard ProGate.allows(.pocket) else { return false }
        guard entries.count < Self.limit || entries.contains(where: { $0.identity == url.absoluteString }) else {
            message = "Your Pocket holds 20 items. Remove one to make room."; return false
        }
        let entry: PocketEntry
        if url.isFileURL {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let values = try url.resourceValues(forKeys: [.nameKey, .isReadableKey])
                guard values.isReadable != false else { throw CoreError("Choose a file you can read.") }
                let bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: [.nameKey], relativeTo: nil)
                guard bookmark.count <= 65536 else { throw CoreError("This file reference is too large for Pocket.") }
                entry = .init(title: String((values.name ?? url.lastPathComponent).prefix(120)), identity: url.absoluteString, bookmark: bookmark, link: nil)
            } catch { message = "Couldn’t keep this file. Use Add files to grant access again. " + error.localizedDescription; return false }
        } else {
            guard let link = PocketInput.webURL(url.absoluteString) else { message = "Choose a file or an http/https link."; return false }
            entry = .init(title: String((link.host ?? link.absoluteString).prefix(120)), identity: link.absoluteString, bookmark: nil, link: link.absoluteString)
        }
        entries.removeAll { $0.identity == entry.identity }; entries.insert(entry, at: 0)
        persist(); message = "Added to Pocket."; return true
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }; persist(); message = "Removed from Pocket. The original stays where it is."
    }

    func resolve(_ item: PocketEntry) throws -> URL {
        if let bookmark = item.bookmark {
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
            guard url.isFileURL else { throw CoreError("This file reference is unavailable.") }
            if stale {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let fresh = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: [.nameKey], relativeTo: nil), fresh.count <= 65536,
                   let index = entries.firstIndex(where: { $0.id == item.id }) {
                    entries[index] = .init(id: item.id, title: item.title, identity: url.absoluteString, bookmark: fresh, link: nil); persist()
                }
            }
            return url
        }
        guard let url = item.link.flatMap(PocketInput.webURL) else { throw CoreError("This link is unavailable.") }
        return url
    }

    func open(_ item: PocketEntry, reveal: Bool = false) {
        do {
            let url = try resolve(item)
            let access = url.isFileURL && url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if reveal && url.isFileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            else if !NSWorkspace.shared.open(url) { throw CoreError("macOS couldn’t open this item.") }
        } catch { message = "Item unavailable. Add it again to restore access." }
    }

    func chooseFiles() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.allowsMultipleSelection = true
        panel.message = "Keep references in Pocket. Your files stay in their original folders."
        picker = panel
        NSApp.activate()
        panel.begin { [weak self] response in
            guard let self else { return }
            if response == .OK { for url in panel.urls.prefix(Self.limit) { _ = self.add(url) } }
            self.picker = nil
            self.pickerFinished?()
        }
    }

    @discardableResult func receive(_ providers: [NSItemProvider]) -> Bool {
        let accepted = providers.prefix(Self.limit).filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) || $0.hasItemConformingToTypeIdentifier(UTType.url.identifier)
                || $0.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier)
        }
        for provider in accepted {
            let type = [UTType.fileURL, .url, .utf8PlainText].first { provider.hasItemConformingToTypeIdentifier($0.identifier) }!
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { [weak self] data, _ in
                guard let data, data.count <= 16384 else { return }
                let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let url = type == .fileURL ? URL(dataRepresentation: data, relativeTo: nil) : text.flatMap(PocketInput.webURL)
                Task { @MainActor in
                    if let url { _ = self?.add(url) }
                    else { self?.message = "Drop a file or an http/https link." }
                }
            }
        }
        return !accepted.isEmpty
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: key) }
    }
}
