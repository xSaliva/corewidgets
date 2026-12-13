import Darwin
import Foundation

struct Volume: Identifiable, Equatable, Sendable {
    let url: URL
    let title: String
    let capacity: Capacity
    let historyID: String?
    var id: URL { url }

    static let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeIsLocalKey]

    static func read(_ url: URL, requireLocal: Bool = false) -> Self? {
        // Fresh URL avoids reusing previously cached resource values.
        let url = URL(fileURLWithPath: url.path, isDirectory: true)
        guard let info = try? url.resourceValues(forKeys: keys),
              !requireLocal || info.volumeIsLocal == true,
              let total = info.volumeTotalCapacity, let free = info.volumeAvailableCapacity,
              let capacity = Capacity(total: Int64(total), free: Int64(free)) else { return nil }
        // The writable side of the startup volume group holds user-authorized folders.
        let writable = url.path == "/" ? URL(fileURLWithPath: "/System/Volumes/Data") : url
        let identifier = (try? writable.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
        return Volume(url: url, title: info.volumeName ?? url.lastPathComponent, capacity: capacity, historyID: identifier)
    }

    static func list() -> [Self] {
        let start = URL(fileURLWithPath: "/", isDirectory: true)
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil,
                                                            options: [.skipHiddenVolumes]) ?? []
        return ([start] + mounted.filter { $0.path != "/" }).compactMap { read($0, requireLocal: true) }
    }
}

struct FolderSummary: Equatable, Sendable {
    let name: String
    var counts: [String: Int64] = [:]
    var files = 0
    var skipped = 0
    var reachedLimit = false

    var total: Int64 { counts.values.reduce(0, +) }
}

enum FolderScanner {
    static func category(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "tiff", "svg", "dng", "psd", "ai": "Images & design"
        case "mov", "mp4", "m4v", "mkv", "webm", "avi": "Video"
        case "mp3", "m4a", "wav", "aiff", "flac", "aac": "Audio"
        case "pdf", "doc", "docx", "txt", "pages", "md", "xlsx", "numbers", "pptx", "key": "Documents"
        case "zip", "rar", "gz", "tar", "7z", "dmg", "pkg": "Archives & installers"
        default: "Other"
        }
    }

    static func scan(_ folder: URL, limit: Int = 100_000) throws -> FolderSummary {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        var summary = FolderSummary(name: folder.lastPathComponent.isEmpty ? folder.path : folder.lastPathComponent)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        var errors = 0
        guard let listing = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in errors += 1; return true }
        ) else { throw CoreError("The selected folder could not be opened.") }
        for (index, item) in listing.enumerated() {
            try Task.checkCancellation()
            guard index < limit else { summary.reachedLimit = true; break }
            guard let url = item as? URL,
                  let values = try? url.resourceValues(forKeys: keys) else {
                summary.skipped += 1
                continue
            }
            if values.isSymbolicLink == true { listing.skipDescendants(); continue }
            guard values.isRegularFile == true, let size = values.fileSize, size >= 0 else { continue }
            summary.files += 1
            let key = category(url)
            let existing = summary.counts[key, default: 0]
            // Ignore malformed metadata that would exceed Int64 totals.
            if Int64(size) <= Int64.max - summary.total { summary.counts[key] = existing + Int64(size) }
            else { summary.skipped += 1 }
        }
        summary.skipped += errors
        return summary
    }
}

struct CacheFile: Identifiable, Equatable, Sendable {
    let url: URL
    let name: String
    let bytes: Int64
    let identity: UInt64
    let modified: Date
    var id: URL { url }
}

enum CacheFiles {
    static let home: URL = {
        // Foundation's default home can be the app container under App Sandbox.
        let account = getpwuid(getuid())?.pointee.pw_dir
        return URL(fileURLWithPath: account.map { String(cString: $0) } ?? NSHomeDirectory(), isDirectory: true)
    }()

    static func validate(_ folder: URL, home: URL = home) throws -> URL {
        let root = folder.resolvingSymlinksInPath().standardizedFileURL
        let homeParts = home.resolvingSymlinksInPath().pathComponents
        let parts = root.pathComponents
        let relative = Array(parts.dropFirst(homeParts.count))
        let userCache = relative.starts(with: ["Library", "Caches"]) && relative.count > 2
        let containerCache = relative.count >= 7
            && relative.starts(with: ["Library", "Containers"])
            && Array(relative[3...5]) == ["Data", "Library", "Caches"]
        guard parts.starts(with: homeParts), userCache || containerCache,
              root.path == folder.standardizedFileURL.path,
              (try root.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true else {
            throw CoreError("Choose a specific app folder inside your Library/Caches or an app container’s Library/Caches.")
        }
        return root
    }

    static func scan(_ folder: URL, home: URL = home) throws -> [CacheFile] {
        let root = try validate(folder, home: home)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let listing = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            throw CoreError("macOS could not read the selected cache folder.")
        }
        var files: [CacheFile] = []
        for (index, item) in listing.enumerated() {
            try Task.checkCancellation()
            if index >= 25_000 { break }
            guard let url = item as? URL, let values = try? url.resourceValues(forKeys: keys) else { continue }
            if values.isSymbolicLink == true { listing.skipDescendants(); continue }
            if values.isRegularFile == true, let file = metadata(url, in: root) { files.append(file) }
        }
        return Array(files.sorted { $0.bytes == $1.bytes ? $0.name < $1.name : $0.bytes > $1.bytes }.prefix(200))
    }

    static func matches(_ file: CacheFile, in root: URL) -> Bool {
        file.url.resolvingSymlinksInPath().path == file.url.path && metadata(file.url, in: root) == file
    }

    private static func metadata(_ url: URL, in root: URL) -> CacheFile? {
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL
        let prefix = root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard canonical.path.hasPrefix(prefix),
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.int64Value > 0,
              let identity = attributes[.systemFileNumber] as? NSNumber,
              let modified = attributes[.modificationDate] as? Date else { return nil }
        return CacheFile(url: canonical, name: String(canonical.path.dropFirst(prefix.count)), bytes: size.int64Value,
                         identity: identity.uint64Value, modified: modified)
    }
}
