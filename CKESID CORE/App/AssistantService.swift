import AppKit
import Foundation
import SwiftUI

struct AssistantTurn: Identifiable, Equatable {
    let id = UUID()
    let question: String
    var answer: String = ""
    var failed = false
}

/// Quick questions to Claude from the notch, answered by the user's own Claude Code and the Claude plan it is signed in to.
/// No key and no ckesid.gr server: CoreWidgets starts `claude -p` with no tools, in an empty folder, and does not save
/// the conversation. Without Claude Code, the question opens in Claude instead.
@MainActor @Observable
final class AssistantService {
    private static let keptTurns = 6
    nonisolated private static let system = """
    You answer quick questions inside a small panel under the Mac's notch, in an app called CoreWidgets. \
    Be brief: a direct answer first, in a few short sentences or a short list. Use plain text, no Markdown headings or tables. \
    Answer in the language of the question. If a question needs a long answer, give the short version and say what to ask next.
    """

    private(set) var turns: [AssistantTurn] = []
    private(set) var busy = false
    private(set) var cli: URL? = AssistantService.findCLI()
    var draft = ""
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var running: Process?

    var connected: Bool { cli != nil }

    func lookAgain() { cli = Self.findCLI() }

    func clear() { stop(); turns = [] }

    func stop() {
        running?.terminate(); running = nil
        task?.cancel(); task = nil
        busy = false
    }

    func ask() {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !busy else { return }
        guard let cli else { openInClaude(question); draft = ""; return }
        draft = ""
        let context = turns.suffix(Self.keptTurns - 1).filter { !$0.failed && !$0.answer.isEmpty }
        var prompt = ""
        if !context.isEmpty {
            prompt = "Earlier in this conversation:\n"
            for turn in context { prompt += "Q: \(turn.question)\nA: \(turn.answer)\n" }
            prompt += "\nNew question: "
        }
        prompt += question
        turns.append(AssistantTurn(question: question))
        if turns.count > Self.keptTurns { turns.removeFirst(turns.count - Self.keptTurns) }
        let id = turns[turns.count - 1].id
        busy = true
        let process = Self.makeProcess(cli: cli, prompt: prompt)
        running = process
        task = Task { [weak self] in
            do {
                try await Self.run(process) { text in self?.append(text, to: id) }
            } catch is CancellationError {
            } catch {
                self?.fail(id, (error as? AssistantError)?.message ?? "Claude Code couldn’t answer. Open Terminal and run claude once to sign in.")
            }
            self?.busy = false
            self?.task = nil
            self?.running = nil
        }
    }

    func openInClaude(_ question: String? = nil) {
        let text = question ?? turns.last?.question ?? ""
        var components = URLComponents(string: "https://claude.ai/new")!
        if !text.isEmpty { components.queryItems = [.init(name: "q", value: text)] }
        if let url = components.url { NSWorkspace.shared.open(url) }
    }

    private func append(_ text: String, to id: UUID) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].answer += text
    }

    private func fail(_ id: UUID, _ message: String) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        turns[index].failed = true
        turns[index].answer = message
    }

    func copy(_ turn: AssistantTurn) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(turn.answer, forType: .string)
    }

    // MARK: Claude Code

    struct AssistantError: Error { let message: String }

    nonisolated private static var searchFolders: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
                "\(home)/.npm-global/bin", "\(home)/.bun/bin", "\(home)/.volta/bin"]
    }

    nonisolated static func findCLI() -> URL? {
        searchFolders.map { URL(fileURLWithPath: $0).appending(path: "claude") }
            .first { FileManager.default.isExecutableFile(atPath: $0.resolvingSymlinksInPath().path) }
    }

    nonisolated private static func makeProcess(cli: URL, prompt: String) -> Process {
        let process = Process()
        process.executableURL = cli
        process.arguments = ["-p", "--tools", "", "--no-session-persistence", "--strict-mcp-config",
                             "--output-format", "stream-json", "--include-partial-messages", "--verbose",
                             "--system-prompt", system, prompt]
        // An empty folder of its own, so Claude Code never reads a project.
        let folder = FileManager.default.temporaryDirectory.appending(path: "CoreWidgets Ask", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        process.currentDirectoryURL = folder
        var environment = ProcessInfo.processInfo.environment
        let path = (searchFolders + [environment["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
        environment["PATH"] = path
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        return process
    }

    nonisolated private static func run(_ process: Process, onText: @escaping @MainActor (String) -> Void) async throws {
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch { throw AssistantError(message: "Claude Code couldn’t start.") }
        var streamed = false
        var failure: String?
        try await withTaskCancellationHandler {
            for try await line in output.fileHandleForReading.bytes.lines {
                guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let type = event["type"] as? String else { continue }
                if type == "stream_event", let inner = event["event"] as? [String: Any],
                   inner["type"] as? String == "content_block_delta",
                   let delta = inner["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                   let text = delta["text"] as? String {
                    streamed = true
                    await onText(text)
                } else if type == "result" {
                    let text = event["result"] as? String ?? ""
                    if event["is_error"] as? Bool == true { failure = text.isEmpty ? "Claude Code reported an error." : text }
                    else if !streamed, !text.isEmpty { await onText(text) }
                }
            }
        } onCancel: {
            process.terminate()
        }
        process.waitUntilExit()
        if let failure { throw AssistantError(message: explain(failure)) }
        if process.terminationStatus != 0 && !streamed {
            let text = String(data: errors.fileHandleForReading.readDataToEndOfFile().prefix(2000), encoding: .utf8) ?? ""
            throw AssistantError(message: explain(text))
        }
    }

    nonisolated private static func explain(_ text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("log in") || lower.contains("login") || lower.contains("not authenticated") || lower.contains("/login") {
            return "Claude Code isn’t signed in. Open Terminal, run claude, and sign in with your Claude account."
        }
        if lower.contains("limit") { return "Your Claude plan’s usage limit is reached for now. Try again later." }
        return text.isEmpty ? "Claude Code couldn’t answer." : String(text.prefix(300))
    }
}

struct AssistantTile: View {
    let assistant: AssistantService
    var compact = true
    var dense = false
    var engage: () -> Void = {}
    /// Opens the larger answer window under the notch. Questions asked from the tile open it too.
    var expand: (() -> Void)? = nil
    @Environment(\.coreFinish) private var finish

    private func submit() {
        engage()
        let asking = !assistant.draft.trimmingCharacters(in: .whitespaces).isEmpty
        assistant.ask()
        if asking, assistant.connected { expand?() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 8) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if assistant.turns.isEmpty { intro }
                        ForEach(assistant.turns) { turn in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(turn.question).font(.system(size: compact ? 10 : 13, weight: .semibold)).foregroundStyle(Finish.secondary)
                                if turn.answer.isEmpty && assistant.busy {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text(turn.answer).font(.system(size: compact ? 11 : 14))
                                        .foregroundStyle(turn.failed ? Color.red.opacity(0.85) : Finish.text)
                                        .textSelection(.enabled)
                                        .contextMenu {
                                            Button("Copy Answer") { assistant.copy(turn) }
                                            Button("Continue in Claude") { assistant.openInClaude(turn.question) }
                                        }
                                }
                            }.id(turn.id)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: assistant.turns.last?.answer) { _, _ in
                    if let id = assistant.turns.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
            HStack(spacing: 4) {
                TextField(assistant.connected ? "Ask Claude…" : "Ask in Claude…",
                          text: Binding(get: { assistant.draft }, set: { assistant.draft = $0 }))
                    .textFieldStyle(.roundedBorder).controlSize(.small)
                    .onSubmit(submit)
                    .onTapGesture { engage() }
                    .accessibilityIdentifier("assistant-question")
                if assistant.busy {
                    Button { assistant.stop() } label: { Image(systemName: "stop.fill") }
                        .buttonStyle(ControlButton(small: true)).accessibilityLabel("Stop answer")
                } else {
                    Button(action: submit) { Image(systemName: assistant.connected ? "arrow.up" : "arrow.up.right") }
                        .buttonStyle(ControlButton(prominent: true, small: true))
                        .disabled(assistant.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityLabel(assistant.connected ? "Ask" : "Ask in Claude")
                }
                if let expand, compact {
                    Button(action: expand) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .buttonStyle(ControlButton(small: true)).help("Open Ask Claude").accessibilityLabel("Open Ask Claude")
                }
                if !assistant.turns.isEmpty {
                    Button { assistant.clear() } label: { Image(systemName: "square.and.pencil") }
                        .buttonStyle(ControlButton(small: true)).help("New conversation").accessibilityLabel("New conversation")
                }
            }
            if !compact {
                Text(assistant.connected
                     ? "Answered by your own Claude Code, with your Claude plan. No tools, no files, nothing saved."
                     : "Install Claude Code and sign in once, and answers appear right here. Until then, questions open in Claude.")
                    .font(.caption2).foregroundStyle(Finish.secondary)
            }
        }
        .onAppear { if !assistant.connected { assistant.lookAgain() } }
    }

    @ViewBuilder private var intro: some View {
        if assistant.connected {
            Text(compact ? "Ask anything. Answers stay short." : "Ask anything. Answers stay short and use your own Claude plan.")
                .font(.system(size: compact ? 10 : 13)).foregroundStyle(Finish.secondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("Uses your own Claude account through Claude Code. Not installed yet, so questions open in Claude.")
                    .font(.system(size: compact ? 10 : 13)).foregroundStyle(Finish.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link("Get Claude Code", destination: URL(string: "https://claude.com/claude-code")!)
                    .font(.system(size: compact ? 10 : 12))
            }
        }
    }
}


// MARK: - The window under the notch

/// A larger black window that drops out of the notch with the conversation. Esc or × closes it.
@MainActor
final class AssistantPanel: NSObject, NSWindowDelegate {
    static let shared = AssistantPanel()
    private var window: QuickPanelWindow?
    private static let size = NSSize(width: 580, height: 400)

    var isOpen: Bool { window?.isVisible == true }

    func toggle(assistant: AssistantService, finish: CoreFinish, notch: CGRect?, screen: NSScreen?) {
        if isOpen { close() } else { show(assistant: assistant, finish: finish, notch: notch, screen: screen) }
    }

    func show(assistant: AssistantService, finish: CoreFinish, notch: CGRect?, screen: NSScreen?) {
        guard let screen = screen ?? NSScreen.main else { return }
        let top = notch?.height ?? 0
        let width = Self.size.width, height = Self.size.height + top
        let midX = notch?.midX ?? screen.frame.midX
        let x = min(max(screen.frame.minX + 8, midX - width / 2), screen.frame.maxX - width - 8)
        let attached = notch != nil
        let finalFrame = NSRect(x: x, y: (attached ? screen.frame.maxY : screen.visibleFrame.maxY - 8) - height, width: width, height: height)
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil); return
        }
        let panel = QuickPanelWindow(contentRect: finalFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Ask Claude"
        panel.isFloatingPanel = true
        panel.level = attached ? .statusBar : .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.usesExplicitFrame = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.dismiss = { [weak self] in self?.close() }
        panel.delegate = self
        let view = AssistantWindowView(assistant: assistant, notchHeight: top, attached: attached,
                                       close: { [weak self] in self?.close() })
            .environment(\.coreFinish, finish)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: finalFrame.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        window = panel
        // Start as a thin band in the notch and drop down.
        let start = NSRect(x: finalFrame.minX, y: finalFrame.maxY - max(top, 8), width: width, height: max(top, 8))
        panel.setFrame(start, display: false)
        panel.alphaValue = attached ? 1 : 0
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.26
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(finalFrame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    func close() {
        guard let window else { return }
        self.window = nil
        let frame = window.frame
        let end = NSRect(x: frame.minX, y: frame.maxY - 8, width: frame.width, height: 8)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
            window.animator().setFrame(end, display: true)
            window.animator().alphaValue = 0
        }, completionHandler: { window.orderOut(nil) })
    }
}

private struct AssistantWindowView: View {
    let assistant: AssistantService
    let notchHeight: CGFloat
    let attached: Bool
    let close: () -> Void
    @Environment(\.coreFinish) private var finish
    @FocusState private var focused: Bool

    /// Bold, italics, code and links from Claude's answer; everything else stays plain text.
    static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(finish.signal)
                Text("Ask Claude").font(.system(size: 14, weight: .semibold))
                Spacer()
                if !assistant.turns.isEmpty {
                    Button("Continue in Claude") { assistant.openInClaude() }
                    Button { assistant.clear(); focused = true } label: { Image(systemName: "square.and.pencil") }
                        .help("New conversation").accessibilityLabel("New conversation")
                }
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                    .keyboardShortcut(.cancelAction).accessibilityLabel("Close Ask Claude")
            }
            .buttonStyle(ControlButton(small: true))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if assistant.turns.isEmpty {
                            Text(assistant.connected
                                 ? "Ask anything. Your own Claude answers right here, short and to the point."
                                 : "Claude Code isn’t installed, so questions open in Claude. Install it and sign in once to get answers here.")
                                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                        }
                        ForEach(assistant.turns) { turn in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(turn.question).font(.system(size: 13, weight: .semibold)).foregroundStyle(finish.signal)
                                if turn.answer.isEmpty && assistant.busy {
                                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Thinking…").foregroundStyle(.white.opacity(0.5)) }
                                        .font(.system(size: 12))
                                } else {
                                    Text(Self.styled(turn.answer))
                                        .font(.system(size: 14)).lineSpacing(3)
                                        .foregroundStyle(turn.failed ? Color.red.opacity(0.9) : .white)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .contextMenu {
                                            Button("Copy Answer") { assistant.copy(turn) }
                                            Button("Continue in Claude") { assistant.openInClaude(turn.question) }
                                        }
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .id(turn.id)
                        }
                    }
                }
                .onChange(of: assistant.turns.last?.answer) { _, _ in
                    if let id = assistant.turns.last?.id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .bottom) } }
                }
            }
            HStack(spacing: 6) {
                TextField("Ask Claude…", text: Binding(get: { assistant.draft }, set: { assistant.draft = $0 }))
                    .textFieldStyle(.plain).font(.system(size: 14))
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .focused($focused)
                    .onSubmit { assistant.ask() }
                    .accessibilityIdentifier("assistant-window-question")
                if assistant.busy {
                    Button { assistant.stop() } label: { Image(systemName: "stop.fill") }
                        .buttonStyle(ControlButton(small: true)).accessibilityLabel("Stop answer")
                } else {
                    Button { assistant.ask() } label: { Image(systemName: "arrow.up") }
                        .buttonStyle(ControlButton(prominent: true, small: true))
                        .disabled(assistant.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityLabel("Ask")
                }
            }
        }
        .padding(.horizontal, 18).padding(.bottom, 16)
        .padding(.top, notchHeight + 10)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.black, in: attached
                    ? AnyShape(UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24, style: .continuous))
                    : AnyShape(RoundedRectangle(cornerRadius: 22, style: .continuous)))
        .onAppear { focused = true }
    }
}
