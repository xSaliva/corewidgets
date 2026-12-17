import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PocketView: View {
    let pocket: DeskPocket
    @Environment(\.coreFinish) private var finish
    @State private var targeted = false
    @State private var addingLink = false
    @State private var link = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("A small place for what’s next.").font(.system(size: 12)).foregroundStyle(Finish.secondary)
                Spacer()
                Text("\(pocket.entries.count)/20").font(.system(size: 10)).monospacedDigit().foregroundStyle(Finish.secondary)
            }
            ScrollView {
                if pocket.entries.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "tray.and.arrow.down").font(.system(size: 30, weight: .ultraLight)).foregroundStyle(finish.accent)
                        Text("Drop files or links here").font(.system(size: 15, weight: .medium))
                        Text("Drag them out when you need them.\nFiles stay in their original folders.")
                            .font(.system(size: 11)).foregroundStyle(Finish.secondary).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity, minHeight: 145)
                } else {
                    LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 8) {
                        ForEach(pocket.entries) { entry in item(entry) }
                    }.padding(2)
                }
            }.frame(maxHeight: .infinity)
                .background(targeted ? finish.activeFill.opacity(0.08) : Finish.hover.opacity(0.3), in: RoundedRectangle(cornerRadius: 11))
                .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(targeted ? finish.accent : Finish.line, style: StrokeStyle(lineWidth: 1, dash: pocket.entries.isEmpty ? [4, 4] : [])) }
                .onDrop(of: [UTType.fileURL, .url, .utf8PlainText], isTargeted: $targeted, perform: pocket.receive)
                .accessibilityIdentifier("pocket-drop-area")
            HStack {
                Button("Add files…", action: pocket.chooseFiles).accessibilityIdentifier("pocket-add-files")
                Button("Add link…") { addingLink = true }.accessibilityIdentifier("pocket-add-link")
                if !pocket.entries.isEmpty {
                    Button { airDrop(pocket.entries) } label: { Label("AirDrop", systemImage: "dot.radiowaves.up.forward") }
                        .help("Send everything in Pocket with AirDrop").accessibilityIdentifier("pocket-airdrop-all")
                }
                Spacer()
                Image(systemName: "lock").font(.system(size: 10)).foregroundStyle(Finish.secondary)
                Text("On this Mac").font(.system(size: 10)).foregroundStyle(Finish.secondary)
            }.buttonStyle(ControlButton(small: true))
            if let message = pocket.message {
                Text(message).font(.system(size: 10)).foregroundStyle(Finish.secondary).lineLimit(2).accessibilityIdentifier("pocket-message")
            }
        }
        .popover(isPresented: $addingLink) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Keep a link").font(.headline)
                TextField("https://…", text: $link).textFieldStyle(.roundedBorder).accessibilityIdentifier("pocket-link-field")
                HStack {
                    Button("Cancel") { addingLink = false }
                    Spacer()
                    Button("Add") {
                        if let url = PocketInput.webURL(link), pocket.add(url) { link = ""; addingLink = false }
                    }.disabled(PocketInput.webURL(link) == nil).keyboardShortcut(.defaultAction).accessibilityIdentifier("pocket-link-confirm")
                }
            }.padding(19).frame(width: 320).background(Finish.surface).foregroundStyle(Finish.text)
        }
    }

    private func airDrop(_ entries: [PocketEntry]) {
        let urls = entries.compactMap { try? pocket.resolve($0) }
        if !AirDropSender.shared.send(urls) { pocket.message = "AirDrop isn’t available. Turn on Wi-Fi and Bluetooth." }
    }

    private func item(_ entry: PocketEntry) -> some View {
        HStack(spacing: 7) {
            HStack(spacing: 9) {
                Image(systemName: entry.isFile ? "doc" : "link").font(.system(size: 19, weight: .light)).foregroundStyle(finish.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(entry.isFile ? "File · drag to use" : "Link · drag to use").font(.system(size: 9)).foregroundStyle(Finish.secondary)
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, minHeight: 38).contentShape(Rectangle())
                .overlay { PocketDragHandle(pocket: pocket, entry: entry) }
                .accessibilityElement(children: .ignore).accessibilityLabel(entry.title).accessibilityAddTraits(.isButton)
                .help("Drag to another app. Double-click to open.")
            Menu {
                Button("Open") { pocket.open(entry) }
                if entry.isFile { Button("Show in Finder") { pocket.open(entry, reveal: true) } }
                Button("AirDrop…") { airDrop([entry]) }
                Divider()
                Button("Remove from Pocket") { pocket.remove(entry.id) }
            } label: { Image(systemName: "ellipsis").frame(width: 15) }
                .menuIndicator(.hidden).fixedSize().accessibilityLabel("Options for " + entry.title)
        }.padding(9).background(Finish.surface, in: RoundedRectangle(cornerRadius: 9))
    }
}

private struct PocketDragHandle: NSViewRepresentable {
    let pocket: DeskPocket
    let entry: PocketEntry
    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ view: Region, context: Context) { view.pocket = pocket; view.entry = entry }

    final class Region: NSView, NSDraggingSource {
        weak var pocket: DeskPocket?
        var entry: PocketEntry?
        private var start: NSEvent?
        private var scoped: URL?
        private var activeSession: NSDraggingSession?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2, let entry { pocket?.open(entry); return }
            start = event
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start, let entry, let pocket, let url = try? pocket.resolve(entry) else { return }
            self.start = nil
            if url.isFileURL, url.startAccessingSecurityScopedResource() { scoped = url }
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let image = NSImage(systemSymbolName: entry.isFile ? "doc.fill" : "link", accessibilityDescription: entry.title)!
            let origin = convert(start.locationInWindow, from: nil)
            item.setDraggingFrame(CGRect(x: origin.x - 14, y: origin.y - 14, width: 28, height: 28), contents: image)
            activeSession = beginDraggingSession(with: [item], event: start, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
        func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
            pocket?.draggingChanged?(true)
            pocket?.message = "Drag to another app to use this item."
        }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            scoped?.stopAccessingSecurityScopedResource(); scoped = nil; start = nil
            activeSession = nil
            pocket?.draggingChanged?(false)
            pocket?.message = operation.contains(.copy) ? "Copied. Your original stays where it is." : "Kept in Pocket."
        }
    }
}
