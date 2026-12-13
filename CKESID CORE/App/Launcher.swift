import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

enum LauncherPage: String, CaseIterable, Identifiable {
    case search, clipboard, apps
    var id: Self { self }
    var title: String {
        switch self {
        case .search: "Search"
        case .clipboard: "Clipboard"
        case .apps: "Busy Apps"
        }
    }
}

struct LauncherResult: Identifiable, Equatable {
    enum Kind: Equatable { case answer(String), file(URL), app(URL), action(LauncherAction), shortcut(String) }
    let id: String
    let title: String
    let detail: String
    let kind: Kind
}

enum LauncherAction: String, CaseIterable {
    case playPause, nextTrack, mute, focus, pocket, color, awake, displayOff, trash

    @MainActor var title: String {
        switch self {
        case .playPause: "Play or Pause Music"
        case .nextTrack: "Next Track"
        case .mute: "Mute or Unmute"
        case .focus: CoreModel.shared.focusSession == nil ? "Start 25 Minute Focus" : "End Focus"
        case .pocket: "Open Pocket"
        case .color: "Pick a Color from the Screen"
        case .awake: KeepAwake.active ? "Let This Mac Sleep" : "Keep This Mac Awake"
        case .displayOff: "Turn Off the Display"
        case .trash: "Open Trash"
        }
    }
    var icon: String {
        switch self {
        case .playPause: "playpause.fill"
        case .nextTrack: "forward.fill"
        case .mute: "speaker.slash.fill"
        case .focus: "timer"
        case .pocket: "tray"
        case .color: "eyedropper"
        case .awake: "cup.and.saucer.fill"
        case .displayOff: "display"
        case .trash: "trash"
        }
    }

    @MainActor func run(panel: QuickPanelController?) {
        let model = CoreModel.shared
        switch self {
        case .playPause: model.services.commandMusic(.toggle)
        case .nextTrack: model.services.commandMusic(.next)
        case .mute: model.toggleMute()
        case .focus: if model.focusSession == nil { model.startFocus(25) } else { model.endFocus() }
        case .pocket: panel?.showPocket()
        case .color:
            NSColorSampler().show { color in
                guard let color = color?.usingColorSpace(.sRGB) else { return }
                let hex = [color.redComponent, color.greenComponent, color.blueComponent]
                    .map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("#" + hex, forType: .string)
                panel?.showNotice("eyedropper", "#" + hex)
            }
        case .awake:
            KeepAwake.toggle()
            panel?.showNotice("cup.and.saucer.fill", KeepAwake.active ? "Awake" : "Can sleep")
        case .displayOff:
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            process.arguments = ["displaysleepnow"]
            try? process.run()
        case .trash: model.cacheCleanup.openTrash()
        }
    }
}

@MainActor @Observable
final class LauncherModel {
    var page: LauncherPage = .search { didSet { if page != oldValue { query = ""; selection = 0 } } }
    var query = "" { didSet { if query != oldValue { selection = 0; search() } } }
    var selection = 0
    private(set) var results: [LauncherResult] = []
    let load = AppLoadMonitor()
    /// Bumped each time the window opens, so the field takes the keyboard.
    var opened = 0
    @ObservationIgnored var close: () -> Void = {}
    @ObservationIgnored weak var panel: QuickPanelController?
    @ObservationIgnored private var shortcuts: [String] = []
    @ObservationIgnored private var apps: [(name: String, url: URL)] = []
    @ObservationIgnored private let files = NSMetadataQuery()
    @ObservationIgnored private var fileTask: Task<Void, Never>?
    @ObservationIgnored private var observing = false

    var clipboard: [ClipboardEntry] {
        let all = ClipboardHistory.shared.entries
        return query.isEmpty ? all : all.filter { $0.title.localizedStandardContains(query) }
    }
    var rows: Int { page == .search ? results.count : page == .clipboard ? clipboard.count : load.apps.count }

    func loadApps() {
        Task {
            let found = await Task.detached(priority: .userInitiated) { Self.findApps() }.value
            apps = found
            search()
        }
        Task {
            shortcuts = await Task.detached(priority: .userInitiated) { ShortcutsTool.names() }.value
            search()
        }
    }

    nonisolated private static func findApps() -> [(name: String, url: URL)] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var found: [String: URL] = [:]
        for folder in ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                       "/System/Library/CoreServices/Applications", home + "/Applications"] {
            let items = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)) ?? []
            // One folder deep, for suites such as Adobe's.
            let nested = items.filter { $0.hasDirectoryPath && $0.pathExtension.isEmpty }.flatMap {
                (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? []
            }
            for url in items + nested where url.pathExtension == "app" { found[url.path] = url }
        }
        found["finder"] = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        return found.values.map { url in
            let name = FileManager.default.displayName(atPath: url.path)
            return (name.hasSuffix(".app") ? String(name.dropLast(4)) : name, url)
        }
    }

    private func search() {
        guard page == .search else { return }
        let text = query.trimmingCharacters(in: .whitespaces)
        results = immediate(text)
        fileTask?.cancel()
        files.stop()
        guard text.count >= 2 else { return }
        fileTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self?.searchFiles(text)
        }
    }

    private func immediate(_ text: String) -> [LauncherResult] {
        guard !text.isEmpty else { return LauncherAction.allCases.map(row) }
        var list: [LauncherResult] = []
        if let value = LauncherMath.answer(text) {
            let answer = LauncherMath.format(value)
            list.append(.init(id: "answer", title: answer, detail: "Return copies the answer", kind: .answer(answer)))
        }
        var matches: [(app: (name: String, url: URL), score: Int)] = []
        let latin = LauncherMatch.latinKeys(text)
        for app in apps {
            let score = LauncherMatch.score(text, in: app.name) ?? latin.flatMap { LauncherMatch.score($0, in: app.name) }
            if let score { matches.append((app, score)) }
        }
        matches.sort { first, second in
            if first.score != second.score { return first.score > second.score }
            return first.app.name.localizedStandardCompare(second.app.name) == .orderedAscending
        }
        for match in matches.prefix(6) {
            list.append(.init(id: match.app.url.path, title: match.app.name, detail: "App", kind: .app(match.app.url)))
        }
        func fits(_ name: String) -> Bool {
            LauncherMatch.score(text, in: name) != nil || latin.map { LauncherMatch.score($0, in: name) != nil } == true
        }
        list += LauncherAction.allCases.filter { fits($0.title) }.map(row)
        list += shortcuts.filter(fits).prefix(4).map { .init(id: "shortcut-" + $0, title: $0, detail: "Shortcut", kind: .shortcut($0)) }
        return list
    }

    private func row(_ action: LauncherAction) -> LauncherResult {
        .init(id: "action-" + action.rawValue, title: action.title, detail: "CoreWidgets", kind: .action(action))
    }

    private func searchFiles(_ text: String) {
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: files, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.showFiles() }
            }
        }
        files.predicate = NSPredicate(format: "kMDItemDisplayName CONTAINS[cd] %@ AND kMDItemContentType != 'com.apple.application-bundle'", text)
        files.searchScopes = [NSMetadataQueryUserHomeScope]
        files.sortDescriptors = [NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false)]
        files.start()
    }

    private func showFiles() {
        files.disableUpdates()
        let library = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/"
        var found: [LauncherResult] = []
        for index in 0..<min(files.resultCount, 200) where found.count < 8 {
            guard let path = (files.result(at: index) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey) as? String,
                  !path.hasPrefix(library), !path.contains("/node_modules/"), !path.contains("/.") else { continue }
            let url = URL(fileURLWithPath: path)
            found.append(.init(id: path, title: url.lastPathComponent,
                               detail: (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath, kind: .file(url)))
        }
        files.stop()
        results = immediate(query.trimmingCharacters(in: .whitespaces)) + found
    }

    func move(_ step: Int) { selection = min(max(0, selection + step), max(0, rows - 1)) }

    func run(reveal: Bool = false) {
        switch page {
        case .search:
            guard results.indices.contains(selection) else { return }
            let kind = results[selection].kind
            close()
            switch kind {
            case .action(let action): action.run(panel: panel)
            case .shortcut(let name): ShortcutsTool.run(name)
            case .answer(let text):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            case .app(let url), .file(let url):
                if reveal { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { NSWorkspace.shared.open(url) }
            }
        case .clipboard:
            guard clipboard.indices.contains(selection) else { return }
            ClipboardHistory.shared.copy(clipboard[selection])
            close()
        case .apps: break // Quitting an app needs its button, so Return cannot do it by accident.
        }
    }
}

@MainActor
final class LauncherController: NSObject, NSWindowDelegate {
    static let shared = LauncherController()
    static let hotKeyPreference = DeskPreferenceKey.make("core-launcher-hotkey")
    private let model = LauncherModel()
    private var window: NSPanel?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private(set) var hotKeyFailed = false
    var hotKeyEnabled: Bool { UserDefaults.standard.object(forKey: Self.hotKeyPreference) as? Bool ?? true }

    func install(panel: QuickPanelController) {
        model.panel = panel
        guard window == nil, handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { LauncherController.shared.toggle() }
            return noErr
        }, 1, &spec, nil, &handler)
        applyHotKey()
        ClipboardHistory.shared.start()
    }

    func setHotKeyEnabled(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: Self.hotKeyPreference)
        applyHotKey()
    }

    private func applyHotKey() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        hotKeyFailed = false
        guard hotKeyEnabled else { return }
        let id = EventHotKeyID(signature: 0x434F5245, id: 1) // CORE
        // Another app (Raycast, Alfred) may already own ⌥Space.
        hotKeyFailed = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), id, GetApplicationEventTarget(), 0, &hotKey) != noErr
    }

    func toggle(_ page: LauncherPage = .search) {
        if let window, window.isVisible { close() } else { show(page) }
    }

    func show(_ page: LauncherPage = .search) {
        guard ProGate.allows(.launcher) else { return }
        model.query = ""
        model.page = page
        model.close = { [weak self] in self?.close() }
        model.loadApps()
        if window == nil {
            let panel = LauncherPanel(contentRect: CGRect(x: 0, y: 0, width: 620, height: 440),
                                      styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless], backing: .buffered, defer: false)
            panel.title = "CoreWidgets Launcher"
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.contentView = NSHostingView(rootView: LauncherSurface(model: model))
            window = panel
        }
        guard let window else { return }
        window.applyCoreAppearance(CoreModel.shared.appearance)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            window.setFrameOrigin(CGPoint(x: area.midX - window.frame.width / 2, y: area.minY + area.height * 0.62 - window.frame.height / 2))
        }
        window.makeKeyAndOrderFront(nil)
        model.opened += 1
    }

    func close() { window?.orderOut(nil); model.load.stop() }
    func windowDidResignKey(_ notification: Notification) { close() }
}

private final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { LauncherController.shared.close() }
}

struct LauncherSurface: View {
    @Bindable var model: LauncherModel
    @State private var history = ClipboardHistory.shared
    @FocusState private var typing: Bool
    private var finish: CoreFinish { CoreModel.shared.finish }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: "magnifyingglass").font(.system(size: 18)).foregroundStyle(Finish.secondary)
                TextField(model.page == .clipboard ? "Search what you copied" : "Apps, files, actions or a sum", text: $model.query)
                    .textFieldStyle(.plain).font(.system(size: 21)).focused($typing)
                    .disabled(model.page == .apps)
                    .onSubmit { model.run(reveal: NSEvent.modifierFlags.contains(.command)) }
                    .onKeyPress(.upArrow) { model.move(-1); return .handled }
                    .onKeyPress(.downArrow) { model.move(1); return .handled }
                    .onKeyPress(.tab) { nextPage(); return .handled }
                    .accessibilityIdentifier("launcher-field")
            }.padding(.horizontal, 18).frame(height: 58)
            HStack(spacing: 7) {
                ForEach(LauncherPage.allCases) { page in
                    Button(page.title) { model.page = page }
                        .buttonStyle(ControlButton(prominent: model.page == page, small: true))
                        .accessibilityAddTraits(model.page == page ? .isSelected : [])
                }
                Spacer()
                if model.page == .apps, let degrees = model.load.temperature {
                    Label("\(Int(degrees.rounded()))°C", systemImage: "thermometer.medium").font(.system(size: 12)).monospacedDigit()
                        .foregroundStyle(Finish.secondary).accessibilityLabel("Processor temperature \(Int(degrees.rounded())) degrees")
                }
                if model.page == .clipboard, history.enabled, !history.entries.isEmpty {
                    Button("Clear", action: history.clear).buttonStyle(ControlButton(small: true))
                }
            }.padding(.horizontal, 15).padding(.bottom, 11)
            Divider().overlay(Finish.line)
            list.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 620, height: 440)
        .background(Finish.surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Finish.line) }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .foregroundStyle(Finish.text)
        .environment(\.coreFinish, finish)
        .onChange(of: model.opened) { typing = true; updateLoad() }
        .onChange(of: model.page) { typing = model.page != .apps; updateLoad() }
        .onAppear { typing = true; updateLoad() }
    }

    private func updateLoad() { if model.page == .apps { model.load.start() } else { model.load.stop() } }
    private func nextPage() {
        let pages = LauncherPage.allCases
        model.page = pages[((pages.firstIndex(of: model.page) ?? 0) + 1) % pages.count]
    }

    @ViewBuilder private var list: some View {
        switch model.page {
        case .search:
            if model.results.isEmpty {
                hint("magnifyingglass", "Nothing found", "Try an app, a file, an action or one of your Shortcuts.")
            } else {
                rows(Array(model.results.enumerated()), id: \.element.id) { index, result in
                    row(index, title: result.title, detail: result.detail) {
                        switch result.kind {
                        case .action(let action): Image(systemName: action.icon).font(.system(size: 15)).foregroundStyle(finish.accent)
                        case .shortcut: Image(systemName: "square.stack.3d.up.fill").font(.system(size: 15)).foregroundStyle(finish.accent)
                        case .answer: Image(systemName: "equal").font(.system(size: 17)).foregroundStyle(finish.accent)
                        case .app(let url), .file(let url): Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                        }
                    }
                }
            }
        case .clipboard:
            if !history.enabled {
                VStack(spacing: 12) {
                    Text("Keep what you copy within reach").font(.system(size: 15, weight: .medium))
                    Text("The last 50 items stay in memory on this Mac and clear when you quit. Items that password managers mark as private are skipped.")
                        .font(.system(size: 12)).foregroundStyle(Finish.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
                    Button("Turn On Clipboard History") { history.setEnabled(true) }.buttonStyle(ControlButton(prominent: true))
                        .accessibilityIdentifier("launcher-clipboard-on")
                }
            } else if model.clipboard.isEmpty {
                hint("doc.on.clipboard", "Nothing copied yet", "Copy something and it appears here.")
            } else {
                rows(Array(model.clipboard.enumerated()), id: \.element.id) { index, entry in
                    row(index, title: entry.title, detail: entry.date.formatted(date: .omitted, time: .shortened)) {
                        if case .image(let data) = entry.content, let image = NSImage(data: data) {
                            Image(nsImage: image).resizable().scaledToFill().clipShape(RoundedRectangle(cornerRadius: 4))
                        } else { Image(systemName: entry.icon).font(.system(size: 16)).foregroundStyle(finish.accent) }
                    }
                    .contextMenu { Button("Remove") { history.remove(entry) } }
                }
            }
        case .apps:
            if model.load.apps.isEmpty { ProgressView().controlSize(.small) }
            else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(model.load.apps) { app in
                            HStack(spacing: 12) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.id)).resizable().frame(width: 26, height: 26)
                                Text(app.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Spacer()
                                Text("\(Int(app.cpu.rounded()))%").monospacedDigit().foregroundStyle(app.cpu >= 80 ? .orange : Finish.text).frame(width: 54, alignment: .trailing)
                                Text(Int64(clamping: app.memory).formatted(.byteCount(style: .memory))).monospacedDigit().foregroundStyle(Finish.secondary).frame(width: 78, alignment: .trailing)
                                Button("Quit") { model.load.quit(app) }.buttonStyle(ControlButton(small: true))
                                    .disabled(app.pid == ProcessInfo.processInfo.processIdentifier)
                                    .accessibilityLabel("Quit " + app.name)
                            }.font(.system(size: 12)).padding(.horizontal, 12).padding(.vertical, 5)
                        }
                    }.padding(8)
                }
            }
        }
    }

    private func hint(_ icon: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 26, weight: .ultraLight)).foregroundStyle(finish.accent)
            Text(title).font(.system(size: 14, weight: .medium))
            Text(detail).font(.system(size: 11)).foregroundStyle(Finish.secondary)
        }
    }

    private func rows<Item, ID: Hashable, Row: View>(_ items: [EnumeratedSequence<[Item]>.Element], id: KeyPath<EnumeratedSequence<[Item]>.Element, ID>,
                                                     @ViewBuilder row: @escaping (Int, Item) -> Row) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 2) { ForEach(items, id: id) { item in row(item.offset, item.element).id(item.offset) } }.padding(8)
            }
            .onChange(of: model.selection) { proxy.scrollTo(model.selection) }
        }
    }

    private func row(_ index: Int, title: String, detail: String, @ViewBuilder icon: () -> some View) -> some View {
        Button { model.selection = index; model.run(reveal: NSEvent.modifierFlags.contains(.command)) } label: {
            HStack(spacing: 12) {
                icon().frame(width: 28, height: 28)
                Text(title).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 12)
                Text(detail).font(.system(size: 11)).foregroundStyle(Finish.secondary).lineLimit(1).truncationMode(.head)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(model.selection == index ? finish.signal.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
