import AppKit
import Darwin
import IOKit.pwr_mgt
import Observation

// The parts of the Launcher that do not draw anything: sums, text matching, clipboard history and app load.

/// Plain arithmetic for the search field: + − × ÷ ^ %, brackets, decimals. Nil when the text is not a sum.
enum LauncherMath {
    static func answer(_ text: String) -> Double? {
        let cleaned = text.lowercased().replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: ",", with: ".").filter { !$0.isWhitespace && $0 != "=" }
        guard !cleaned.isEmpty, cleaned.count <= 200, cleaned.allSatisfy({ "0123456789.+-*/^()%".contains($0) }),
              cleaned.contains(where: \.isNumber), cleaned.dropFirst().contains(where: { "+-*/^%".contains($0) }) else { return nil }
        var parser = Parser(text: Array(cleaned))
        guard let value = parser.sum(), parser.position == parser.text.count, value.isFinite else { return nil }
        return value
    }

    static func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...8)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }

    private struct Parser {
        let text: [Character]
        var position = 0
        var depth = 0
        private var next: Character? { position < text.count ? text[position] : nil }
        init(text: [Character]) { self.text = text }

        mutating func sum() -> Double? {
            guard var value = product() else { return nil }
            while let sign = next, sign == "+" || sign == "-" {
                position += 1
                guard let right = product() else { return nil }
                value = sign == "+" ? value + right : value - right
            }
            return value
        }
        private mutating func product() -> Double? {
            guard var value = signed() else { return nil }
            while let sign = next, sign == "*" || sign == "/" {
                position += 1
                guard let right = signed() else { return nil }
                value = sign == "*" ? value * right : value / right
            }
            return value
        }
        private mutating func signed() -> Double? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 60 else { return nil }
            if next == "-" { position += 1; return signed().map { -$0 } }
            return power()
        }
        private mutating func power() -> Double? {
            guard var value = unit() else { return nil }
            while next == "%" { position += 1; value /= 100 }
            guard next == "^" else { return value }
            position += 1
            return signed().map { pow(value, $0) }
        }
        private mutating func unit() -> Double? {
            if next == "(" {
                position += 1
                depth += 1
                defer { depth -= 1 }
                guard depth < 60, let value = sum(), next == ")" else { return nil }
                position += 1
                return value
            }
            let start = position
            while let character = next, character.isNumber || character == "." { position += 1 }
            return Double(String(text[start..<position]))
        }
    }
}

enum LauncherMatch {
    /// Higher is better; nil means no match. "gc" finds Google Chrome, accents and case are ignored.
    static func score(_ query: String, in name: String) -> Int? {
        let query = fold(query), name = fold(name)
        guard !query.isEmpty else { return nil }
        if name == query { return 100 }
        if name.hasPrefix(query) { return 80 }
        let words = name.split { !$0.isLetter && !$0.isNumber }
        if words.contains(where: { $0.hasPrefix(query) }) { return 60 }
        if String(words.compactMap(\.first)).hasPrefix(query) { return 50 }
        return name.contains(query) ? 30 : nil
    }
    /// What the same keys type in Latin letters, for someone who forgot to leave the Greek keyboard: "σαφαρι" is "safari".
    static func latinKeys(_ text: String) -> String? {
        let keys: [Character: Character] = ["α": "a", "β": "b", "ψ": "c", "δ": "d", "ε": "e", "φ": "f", "γ": "g", "η": "h", "ι": "i",
            "ξ": "j", "κ": "k", "λ": "l", "μ": "m", "ν": "n", "ο": "o", "π": "p", "ρ": "r", "σ": "s", "ς": "w", "τ": "t",
            "θ": "u", "ω": "v", "χ": "x", "υ": "y", "ζ": "z"]
        let folded = fold(text)
        guard folded.contains(where: { keys[$0] != nil }) else { return nil }
        return String(folded.map { keys[$0] ?? $0 })
    }
    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
    }
}

struct ClipboardEntry: Identifiable, Equatable {
    enum Content: Equatable { case text(String), files([URL]), image(Data) }
    let id = UUID()
    let content: Content
    let date: Date

    var title: String {
        switch content {
        case .text(let text): String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)).replacingOccurrences(of: "\n", with: " ")
        case .files(let urls): urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
        case .image: "Image"
        }
    }
    var icon: String {
        switch content {
        case .text(let text): PocketInput.webURL(text) != nil ? "link" : "text.alignleft"
        case .files: "doc"
        case .image: "photo"
        }
    }
}

/// Opt-in. Kept in memory only: nothing is written to disk, and quitting CoreWidgets clears it.
@MainActor @Observable
final class ClipboardHistory {
    static let shared = ClipboardHistory()
    static let limit = 50
    private static let key = DeskPreferenceKey.make("core-clipboard-history")
    /// Password managers mark what must not be kept (nspasteboard.org).
    static let privateTypes = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"]

    private(set) var entries: [ClipboardEntry] = []
    private(set) var enabled = false
    @ObservationIgnored private let pasteboard: NSPasteboard
    @ObservationIgnored private var seen = 0
    @ObservationIgnored private var watch: Task<Void, Never>?

    init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    func start() { if UserDefaults.standard.bool(forKey: Self.key), ProStore.shared.isPro { begin() } }

    func setEnabled(_ value: Bool) {
        if value, !ProGate.allows(.launcher) { return }
        UserDefaults.standard.set(value, forKey: Self.key)
        if value { begin() } else { watch?.cancel(); watch = nil; enabled = false; entries = [] }
    }

    private func begin() {
        guard watch == nil else { return }
        enabled = true
        seen = pasteboard.changeCount // What was copied before turning it on stays out.
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(700), tolerance: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                if ProStore.shared.isPro { check() }
            }
        }
    }

    func check() {
        guard pasteboard.changeCount != seen else { return }
        seen = pasteboard.changeCount
        let types = pasteboard.types?.map(\.rawValue) ?? []
        guard !types.contains(where: Self.privateTypes.contains) else { return }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            add(.files(Array(urls.prefix(50))))
        } else if let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.utf8.count <= 200_000 {
            add(.text(text))
        } else if let image = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff), image.count <= 8_000_000 {
            add(.image(image))
        }
    }

    private func add(_ content: ClipboardEntry.Content) {
        entries.removeAll { $0.content == content }
        entries.insert(.init(content: content, date: .now), at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
    }

    func copy(_ entry: ClipboardEntry) {
        pasteboard.clearContents()
        switch entry.content {
        case .text(let text): pasteboard.setString(text, forType: .string)
        case .files(let urls): pasteboard.writeObjects(urls as [NSURL])
        case .image(let data): if let image = NSImage(data: data) { pasteboard.writeObjects([image]) }
        }
        seen = pasteboard.changeCount
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
    }

    func remove(_ entry: ClipboardEntry) { entries.removeAll { $0.id == entry.id } }
    func clear() { entries = [] }
}

/// Keeps the Mac and its display awake until turned off or CoreWidgets quits.
@MainActor
enum KeepAwake {
    private static var assertion: IOPMAssertionID?
    static var active: Bool { assertion != nil }
    static func toggle() {
        if let held = assertion { IOPMAssertionRelease(held); assertion = nil; return }
        var id = IOPMAssertionID(0)
        if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                       "CoreWidgets: keep awake" as CFString, &id) == kIOReturnSuccess { assertion = id }
    }
}

/// The person's own macOS Shortcuts, through Apple's command line tool.
enum ShortcutsTool {
    static func names() -> [String] {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = ["list"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }
    static func run(_ name: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = ["run", name]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}

/// Processor temperature in °C, or nil where this Mac does not report it. Not a public interface, so every step may fail.
enum ProcessorTemperature {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias Match = @convention(c) (AnyObject, CFDictionary) -> Void
    private typealias Services = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias Property = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias Event = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias Value = @convention(c) (AnyObject, Int32) -> Double
    private static func find<T>(_ name: String, as type: T.Type) -> T? {
        guard let library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let symbol = dlsym(library, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    static func read() -> Double? {
        guard let create = find("IOHIDEventSystemClientCreate", as: Create.self),
              let match = find("IOHIDEventSystemClientSetMatching", as: Match.self),
              let services = find("IOHIDEventSystemClientCopyServices", as: Services.self),
              let property = find("IOHIDServiceClientCopyProperty", as: Property.self),
              let event = find("IOHIDServiceClientCopyEvent", as: Event.self),
              let value = find("IOHIDEventGetFloatValue", as: Value.self),
              let client = create(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
        match(client, ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5] as CFDictionary)
        let sensors = services(client)?.takeRetainedValue() as? [AnyObject] ?? []
        let readings = sensors.compactMap { sensor -> Double? in
            guard let name = property(sensor, "Product" as CFString)?.takeRetainedValue() as? String, name.contains("tdie"),
                  let reading = event(sensor, 15, 0, 0)?.takeRetainedValue() else { return nil }
            let degrees = value(reading, 15 << 16)
            return (1...130).contains(degrees) ? degrees : nil // Unused sensors report nonsense such as -9201.
        }
        return readings.max()
    }
}

struct AppLoad: Identifiable, Equatable {
    let id: String
    let name: String
    /// Share of one processor core: 100 is one core fully busy, as in Activity Monitor.
    let cpu: Double
    let memory: UInt64
    let pid: Int32?
}

/// Processor time and memory per app. Helper processes inside an app's bundle count towards that app.
enum AppLoadReader {
    struct Sample: Sendable {
        var time: UInt64 // nanoseconds
        var memory: UInt64
        var path: String
    }

    static func sample() -> [Int32: Sample] {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        var pids = [Int32](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        var result: [Int32: Sample] = [:]
        for pid in pids.prefix(Int(max(0, count))) where pid > 0 {
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            var buffer = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            let ticks = info.pti_total_user + info.pti_total_system
            result[pid] = Sample(time: ticks * UInt64(base.numer) / UInt64(base.denom), memory: info.pti_resident_size,
                                 path: String(cString: buffer))
        }
        return result
    }

    /// The outermost app a program belongs to, or nil for system processes.
    static func bundle(of path: String) -> String? {
        guard let end = path.range(of: ".app/") else { return nil }
        return String(path[..<end.lowerBound]) + ".app"
    }

    static func loads(from old: [Int32: Sample], to new: [Int32: Sample], seconds: Double) -> [(bundle: String, cpu: Double, memory: UInt64)] {
        var totals: [String: (cpu: Double, memory: UInt64)] = [:]
        for (pid, sample) in new {
            guard let app = bundle(of: sample.path) else { continue }
            var total = totals[app] ?? (0, 0)
            total.memory += sample.memory
            if let before = old[pid], before.path == sample.path, sample.time >= before.time, seconds > 0 {
                total.cpu += Double(sample.time - before.time) / 1e9 / seconds * 100
            }
            totals[app] = total
        }
        return totals.map { ($0.key, $0.value.cpu, $0.value.memory) }
    }
}

@MainActor @Observable
final class AppLoadMonitor {
    private(set) var apps: [AppLoad] = []
    private(set) var temperature: Double?
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Runs only while the list is on screen.
    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            var old: [Int32: AppLoadReader.Sample] = [:]
            var clock = ContinuousClock.now
            while !Task.isCancelled {
                let (new, degrees) = await Task.detached(priority: .utility) { (AppLoadReader.sample(), ProcessorTemperature.read()) }.value
                self?.temperature = degrees
                let now = ContinuousClock.now
                let gap = clock.duration(to: now).components
                if !old.isEmpty { self?.show(AppLoadReader.loads(from: old, to: new, seconds: Double(gap.seconds) + Double(gap.attoseconds) / 1e18)) }
                let first = old.isEmpty
                old = new
                clock = now
                try? await Task.sleep(for: .seconds(first ? 0.7 : 2))
            }
        }
    }

    func stop() { task?.cancel(); task = nil }

    private func show(_ loads: [(bundle: String, cpu: Double, memory: UInt64)]) {
        let running = Dictionary(NSWorkspace.shared.runningApplications.compactMap { app in app.bundleURL.map { ($0.path, app) } }) { first, _ in first }
        apps = loads.compactMap { load in
            // Menu bar and regular apps only; background system agents are not something a person can act on.
            guard !load.bundle.hasPrefix("/System/Library/"), let app = running[load.bundle], app.activationPolicy != .prohibited else { return nil }
            return AppLoad(id: load.bundle, name: app.localizedName ?? URL(fileURLWithPath: load.bundle).deletingPathExtension().lastPathComponent,
                           cpu: load.cpu, memory: load.memory, pid: app.processIdentifier)
        }
        .sorted { ($0.cpu.rounded(), $0.memory) > ($1.cpu.rounded(), $1.memory) }
        .prefix(12).map { $0 }
    }

    /// Asks politely, like ⌘Q: the app can still offer to save.
    func quit(_ app: AppLoad) { app.pid.flatMap(NSRunningApplication.init(processIdentifier:))?.terminate() }
}

/// What a hardware media key asks for. macOS delivers these keys as "system defined" events.
enum MediaKey: Equatable {
    case volumeUp, volumeDown, mute, brightnessUp, brightnessDown

    /// Nil for other keys. `down` is false when the key is released.
    static func decode(data1: Int) -> (key: MediaKey, down: Bool)? {
        let key: MediaKey
        switch (data1 & 0xFFFF_0000) >> 16 {
        case 0: key = .volumeUp
        case 1: key = .volumeDown
        case 2: key = .brightnessUp
        case 3: key = .brightnessDown
        case 7: key = .mute
        default: return nil
        }
        return (key, (data1 & 0xFF00) >> 8 == 0x0A)
    }

    /// Sixteen steps like macOS, or quarter steps with ⇧⌥. Lands on whole steps.
    static func step(_ value: Double, up: Bool, fine: Bool) -> Double {
        let count = fine ? 64.0 : 16.0
        let position = value * count
        let next = up ? (position + 0.01).rounded(.down) + 1 : (position - 0.01).rounded(.up) - 1
        return min(1, max(0, next / count))
    }
}

enum DownloadListing {
    static let partial: Set<String> = ["download", "crdownload", "part", "partial", "opdownload", "aria2", "tmp"]

    /// Finished files in a listing of name and size. A file still being written has a partial twin, or is empty.
    static func finished(_ files: [String: Int]) -> Set<String> {
        let names = files.keys
        return Set(files.filter { name, size in
            size > 0 && !name.hasPrefix(".") && !partial.contains((name as NSString).pathExtension.lowercased())
                && !names.contains { $0 != name && $0.hasPrefix(name + ".") && partial.contains(($0 as NSString).pathExtension.lowercased()) }
        }.keys)
    }
}

/// A short-lived island under the notch: an icon, two lines and an optional gauge.
struct NotchActivity: Equatable {
    enum Tone: Equatable { case plain, signal, good, warning, critical }
    enum Gauge: Equatable {
        case none
        /// A ring with the percentage inside, for headphone batteries.
        case ring(Int)
        /// A small battery, lit while charging.
        case battery(Int, charging: Bool)
    }

    var symbol: String
    var title: String
    var detail: String
    var gauge: Gauge = .none
    var tone: Tone = .plain

    static func tone(forCharge level: Int) -> Tone { level <= 10 ? .critical : level <= 20 ? .warning : .good }
}

enum BatteryNotice {
    /// The same moments as `notice`, shaped for the island under the notch.
    static func activity(from old: (state: String?, percent: Int?), to new: (state: String?, percent: Int?)) -> NotchActivity? {
        guard let note = notice(from: old, to: new), let percent = new.percent else { return nil }
        if note.0 == "bolt.fill" {
            return NotchActivity(symbol: "bolt.fill", title: "Charging", detail: "\(percent)%", gauge: .battery(percent, charging: true), tone: .good)
        }
        if note.1.hasPrefix("Low") {
            return NotchActivity(symbol: "battery.25percent", title: "Low battery", detail: "\(percent)% left · plug in soon",
                                 gauge: .battery(percent, charging: false), tone: NotchActivity.tone(forCharge: percent))
        }
        return NotchActivity(symbol: "powerplug", title: "On battery", detail: "\(percent)%",
                             gauge: .battery(percent, charging: false), tone: NotchActivity.tone(forCharge: percent))
    }

    /// The charger going in or out, and a low battery at 20% and 10%.
    static func notice(from old: (state: String?, percent: Int?), to new: (state: String?, percent: Int?)) -> (String, String)? {
        guard let percent = new.percent else { return nil }
        let onBattery = new.state == "On battery"
        if let state = old.state, onBattery != (state == "On battery") {
            return onBattery ? ("battery.75percent", "Battery \(percent)%") : ("bolt.fill", "Charging \(percent)%")
        }
        if onBattery, let before = old.percent, let mark = [10, 20].first(where: { percent <= $0 && before > $0 }) {
            return ("battery.25percent", "Low battery \(min(percent, mark))%")
        }
        return nil
    }
}
