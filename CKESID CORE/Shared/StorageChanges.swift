import Foundation

struct DiskObservation: Codable, Equatable, Sendable {
    let date: Date
    let free: Int64
    // Only complete counts of allocated file bytes are eligible for comparison.
    var folderBytes: [UUID: Int64]
}

enum DiskPeriod: String, CaseIterable {
    case today = "Today", week = "7 days", last = "Last reading"
}

struct VolumeChanges: Codable, Sendable {
    private(set) var observations: [DiskObservation] = []

    mutating func append(_ reading: DiskObservation) {
        let hour = { (d: Date) in Int(floor(d.timeIntervalSince1970 / 3600)) }
        if let last = observations.last, reading.date <= last.date { return }
        if observations.count >= 3,
           hour(observations[observations.count - 3].date) == hour(reading.date) {
            observations.remove(at: observations.count - 2)
        }
        observations.removeAll { reading.date.timeIntervalSince($0.date) > 8 * 86_400 }
        observations.append(reading)
    }

    mutating func forget(_ id: UUID) {
        for i in observations.indices { observations[i].folderBytes.removeValue(forKey: id) }
    }

    func comparison(_ period: DiskPeriod, now: Date = .now, calendar: Calendar = .current)
        -> (start: DiskObservation, end: DiskObservation)? {
        guard observations.count >= 2, let end = observations.last else { return nil }
        let start: DiskObservation?
        switch period {
        case .last: start = observations.dropLast().last
        case .today: start = observations.first { $0.date >= calendar.startOfDay(for: now) }
        case .week:
            let from = calendar.date(byAdding: .day, value: -7, to: now) ?? now
            start = observations.first { $0.date >= from }
        }
        guard let start, start.date < end.date else { return nil }
        return (start, end)
    }
}

enum WatchedFolderMeasure {
    static func overlaps(_ a: URL, _ b: URL) -> Bool {
        let x = a.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let y = b.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return x.starts(with: y) || y.starts(with: x)
    }

    static func allocatedBytes(_ folder: URL, limit: Int = 50_000) throws -> Int64? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isVolumeKey,
            .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isUbiquitousItemKey]
        var complete = true
        guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in complete = false; return true }) else { return nil }
        var total: Int64 = 0
        for (index, item) in items.enumerated() {
            try Task.checkCancellation()
            guard index < limit else { return nil }
            guard let url = item as? URL, let v = try? url.resourceValues(forKeys: keys) else {
                complete = false; continue
            }
            if v.isSymbolicLink == true || v.isVolume == true || v.isUbiquitousItem == true {
                items.skipDescendants(); continue
            }
            guard v.isRegularFile == true else { continue }
            guard let bytes = v.totalFileAllocatedSize ?? v.fileAllocatedSize,
                  bytes >= 0, Int64(bytes) <= Int64.max - total else { complete = false; continue }
            total += Int64(bytes)
        }
        return complete ? total : nil
    }
}
