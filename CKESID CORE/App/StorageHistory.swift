import AppKit
import SwiftUI

struct WatchedDiskFolder: Codable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let volumeID: String
    let bookmark: Data

    func resolve() throws -> (url: URL, stale: Bool) {
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        return (url, stale)
    }
}

@MainActor @Observable
final class StorageHistoryController {
    private struct Journal: Codable {
        var folders: [WatchedDiskFolder] = []
        var volumes: [String: VolumeChanges] = [:]
    }
    private var journal: Journal
    private let key: String
    private(set) var measuring = false
    private(set) var message: String?
    @ObservationIgnored private var scheduler: Task<Void, Never>?
    @ObservationIgnored private var picker: NSOpenPanel?

    init() {
        var key = "storage-change-journal-v1"
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_SETTINGS"] { key += "-" + test }
        #endif
        self.key = key
        journal = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Journal.self, from: $0) } ?? Journal()
    }

    func folders(for id: String) -> [WatchedDiskFolder] { journal.folders.filter { $0.volumeID == id } }
    func history(for id: String) -> VolumeChanges { journal.volumes[id] ?? VolumeChanges() }

    func start() {
        guard scheduler == nil else { return }
        scheduler = Task { [weak self] in
            while !Task.isCancelled {
                let last = self?.journal.volumes.values.compactMap { $0.observations.last?.date }.max()
                let elapsed = last.map { Date.now.timeIntervalSince($0) } ?? 3600
                if elapsed >= 3600 || elapsed < 0 { await self?.measure() }
                let pause = elapsed > 0 && elapsed < 3600 ? 3600 - elapsed : 3600
                do { try await Task.sleep(for: .seconds(max(1,pause))) } catch { break }
            }
        }
    }

    func choose(on volume: Volume) {
        guard !measuring, let id = volume.historyID else { return }
        if let picker { picker.makeKeyAndOrderFront(nil); return }
        let panel = NSOpenPanel()
        picker = panel
        panel.title = "Watch a folder on " + volume.title
        panel.prompt = "Watch Folder"
        panel.message = "CoreWidgets measures visible local files in this folder once an hour while it is running."
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = volume.url.path == "/" ? nil : volume.url
        panel.begin { [weak self] response in
            guard let self else { return }
            self.picker = nil
            guard response == .OK, let url = panel.url else { return }
            do { try self.add(url, volumeID: id); Task { await self.measure() } }
            catch { self.message = error.localizedDescription }
        }
    }

    private func add(_ folder: URL, volumeID: String) throws {
        guard !measuring else { throw CoreError("Wait for the current measurement and try again.") }
        guard journal.folders.count < 8 else { throw CoreError("You can watch up to eight folders. Forget one to add another.") }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let props = try folder.resourceValues(forKeys: [.volumeUUIDStringKey, .isVolumeKey, .isDirectoryKey])
        guard props.volumeUUIDString == volumeID, props.isDirectory == true, props.isVolume != true else {
            throw CoreError("Choose a folder inside the selected volume.")
        }
        for previous in folders(for: volumeID) {
            guard let url = try? previous.resolve().url else { throw CoreError("Forget the unavailable folder before adding a new one.") }
            if WatchedFolderMeasure.overlaps(url, folder) { throw CoreError("This folder overlaps a folder already being measured.") }
        }
        let data = try folder.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                           includingResourceValuesForKeys: nil, relativeTo: nil)
        journal.folders.append(.init(id: UUID(), name: folder.lastPathComponent, volumeID: volumeID, bookmark: data))
        save()
    }

    func forget(_ folder: WatchedDiskFolder) {
        journal.folders.removeAll { $0.id == folder.id }
        journal.volumes[folder.volumeID]?.forget(folder.id)
        save()
    }

    func measure() async {
        guard !measuring else { return }
        measuring = true
        defer { measuring = false }
        message = nil
        let folders = journal.folders
        let results = await Task.detached(priority: .utility) {
            let available = Volume.list()
            let mounted = Set(available.compactMap(\.historyID))
            var totals: [UUID: Int64] = [:]
            var incomplete: [String] = []
            var renewed: [UUID: WatchedDiskFolder] = [:]
            for f in folders where mounted.contains(f.volumeID) {
                guard let location = try? f.resolve() else { incomplete.append(f.name); continue }
                let url = location.url
                let scope = url.startAccessingSecurityScopedResource()
                defer { if scope { url.stopAccessingSecurityScopedResource() } }
                guard let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey, .isDirectoryKey]),
                      values.isDirectory == true, values.volumeUUIDString == f.volumeID,
                      let bytes = try? WatchedFolderMeasure.allocatedBytes(url) else {
                    incomplete.append(f.name); continue
                }
                if location.stale, let data = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                    includingResourceValuesForKeys: nil, relativeTo: nil) {
                    renewed[f.id] = .init(id: f.id, name: url.lastPathComponent, volumeID: f.volumeID, bookmark: data)
                }
                totals[f.id] = bytes
            }
            return (folders.isEmpty ? available : Volume.list(), totals, incomplete, renewed)
        }.value
        journal.folders = journal.folders.map { results.3[$0.id] ?? $0 }
        let now = Date()
        journal.volumes = journal.volumes.filter { now.timeIntervalSince($0.value.observations.last?.date ?? .distantPast) < 8 * 86_400 }
        var seen: Set<String> = []
        for volume in results.0 {
            guard let id = volume.historyID, seen.insert(id).inserted else { continue }
            let ids = Set(self.folders(for: id).map(\.id))
            journal.volumes[id, default: VolumeChanges()].append(.init(date: now, free: volume.capacity.free,
                folderBytes: results.1.filter { ids.contains($0.key) }))
        }
        if !results.2.isEmpty { message = "Incomplete or unavailable: " + results.2.joined(separator: ", ") }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(journal) { UserDefaults.standard.set(data, forKey: key) }
    }
}

struct StorageChangesView: View {
    let history: StorageHistoryController
    let volume: Volume?
    @Environment(\.coreFinish) private var finish
    @State private var period = DiskPeriod.today

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel(title: "What changed on this disk?")
                    Spacer()
                    if history.measuring { ProgressView().controlSize(.small) }
                    Button("Measure now") { Task { await history.measure() } }
                        .buttonStyle(ControlButton()).disabled(history.measuring)
                        .accessibilityIdentifier("storage-measure")
                }
                if let volume, let id = volume.historyID {
                    let records = history.history(for: id)
                    let watched = history.folders(for: id)
                    let comparison = records.comparison(period)
                    HStack(spacing: 3) {
                        ForEach(DiskPeriod.allCases, id: \.self) { option in
                            let selected = period == option
                            Button { period = option } label: {
                                Text(option.rawValue).font(.callout.weight(.medium))
                                    .padding(.horizontal, 10).frame(height: 25)
                                    .foregroundStyle(selected ? finish.activeInk : Finish.text)
                                    .background(selected ? finish.activeFill : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(3).background(Finish.hover, in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityElement(children: .contain).accessibilityLabel("Compare readings")
                    if let pair = comparison {
                        let delta = pair.end.free - pair.start.free
                        DetailRow(title: "Available space", value: change(delta))
                        Text(pair.start.date.formatted(date: .abbreviated, time: .shortened) + " → " +
                             pair.end.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(Finish.secondary)
                    } else if let last = records.observations.last {
                        Text("Reading saved " + last.date.formatted(date: .abbreviated, time: .shortened) +
                             ". A second reading in this period will show the change.").font(.callout)
                    } else {
                        Text("Take a first reading to start this disk’s local history.").font(.callout)
                    }
                    Divider()
                    HStack {
                        Text("Watched folders").font(.headline)
                        Spacer()
                        Button("Watch folder…") { history.choose(on: volume) }
                            .buttonStyle(ControlButton()).disabled(history.measuring)
                    }
                    ForEach(watched) { folder in
                        HStack {
                            Label(folder.name, systemImage: "folder")
                            Spacer()
                            if let pair = comparison, let a = pair.start.folderBytes[folder.id], let b = pair.end.folderBytes[folder.id] {
                                Text(change(b - a)).monospacedDigit().accessibilityIdentifier("storage-folder-delta")
                            } else { Text("Awaiting comparable readings").foregroundStyle(Finish.secondary) }
                            Button { history.forget(folder) } label: { Image(systemName: "xmark.circle").frame(width: 28, height: 28).contentShape(Rectangle()) }
                                .buttonStyle(.plain).accessibilityLabel("Forget " + folder.name).help("Forget folder and its history")
                                .disabled(history.measuring)
                        }.font(.callout)
                    }
                    if let pair = comparison {
                        let measured = watched.compactMap { f -> Int64? in
                            guard let a = pair.start.folderBytes[f.id], let b = pair.end.folderBytes[f.id] else { return nil }
                            return b - a
                        }
                        if measured.count == watched.count {
                            let rest = Double(pair.start.free) - Double(pair.end.free) - measured.reduce(0.0) { $0 + Double($1) }
                            if let estimate = Int64(exactly: rest.rounded()) {
                                DetailRow(title: "Unattributed change in used space", value: change(estimate))
                            }
                        }
                    }
                    Text("Hourly while CoreWidgets runs. Folder totals count allocated space for visible local files. The remaining change can include other folders, APFS snapshots and shared blocks.")
                        .font(.caption).foregroundStyle(Finish.secondary)
                } else { Text("History requires a readable local volume identifier.").font(.callout) }
                if let message = history.message { Text(message).font(.caption).foregroundStyle(Finish.secondary) }
            }
        }
    }

    private func change(_ value: Int64) -> String {
        if value == 0 { return "No change" }
        return (value > 0 ? "+" : "−") + Measures.bytes(value == Int64.min ? Int64.max : abs(value))
    }
}
