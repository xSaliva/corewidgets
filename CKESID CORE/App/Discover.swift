import SwiftUI

enum DeskLesson: String, CaseIterable, Identifiable {
    case desk, layouts, bar, sessions, widgets, music, storage, pet
    static var readEditionKey: String {
        #if DEBUG
        if let id = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_SETTINGS"] { return "discover-test-" + id }
        #endif
        return "core-discover-edition-read"
    }
    var id: Self { self }
    var icon: String {
        switch self {
        case .desk: "macwindow"
        case .layouts: "rectangle.3.group"
        case .bar: "dock.rectangle"
        case .sessions: "timer"
        case .widgets: "square.grid.2x2"
        case .music: "opticaldisc"
        case .storage: "externaldrive"
        case .pet: "pawprint.fill"
        }
    }
    var title: String {
        switch self {
        case .desk: "My Desk"
        case .layouts: "Layouts"
        case .bar: "Desktop Bar"
        case .sessions: "Desk Sessions"
        case .widgets: "Desktop widgets"
        case .music: "Live Music"
        case .storage: "Disk history"
        case .pet: "Desk Pet"
        }
    }
    var heading: String {
        switch self {
        case .desk: "Put your desk together."
        case .layouts: "Keep the setup that works for you."
        case .bar: "Put the controls within reach."
        case .sessions: "Set the desk for a session."
        case .widgets: "Build your desktop."
        case .music: "Take the record with you."
        case .storage: "Find what grew."
        case .pet: "A companion between tasks."
        }
    }
    var copy: String {
        switch self {
        case .desk: "Choose Add to my desk to explore the Library. Select an item already on your desk to change its size and appearance. Drag Live Music or Desktop Bar inside the preview to place the actual window on that display. Undo and Reset let you explore."
        case .layouts: "Open Layouts and choose Save current desk to remember your player, bar, notch, pet and four dials. Choose it from Layouts or the menu bar. Export the setup as a local file and import it on another Mac."
        case .sessions: "Choose a scene and a duration. Add the apps you use together, or keep your Mac awake during an export. Next time, start the whole session from the menu bar."
        case .bar: "Choose the instruments you want along the bottom of your desktop. Add Smart to see your next meeting or the track that’s playing. Dock mode keeps your pinned and running apps within reach."
        case .widgets: "Control-click the desktop, choose Edit Widgets, then search for CoreWidgets. Pick an instrument and a size. Use the Music buttons to change tracks or the Sound buttons to adjust volume."
        case .music: "Open Music controls in Library to connect Apple Music. Pick Studio, Sleeve or Mini, then turn on Show on desktop. Fine-tune its size, artwork and controls. Playback motion is an animation; optional Audio spectrum measures your player with system audio permission. No audio is saved. You can also drag the record from the notch onto your display."
        case .storage: "In Storage, choose Watch folder and take a reading. After adding or removing files, use Measure now and compare Last reading. Hourly readings help you spot changes later in the week."
        case .pet: "Choose a character and let it walk the Dock or the edge of Live Music. Hover to greet it. When you enter full screen, it steps away and returns on the desktop."
        }
    }
    var action: String {
        switch self {
        case .desk: "Open My Desk"
        case .layouts: "Open layouts"
        case .bar: "Customize Desktop Bar"
        case .sessions: "Set up a session"
        case .widgets: "Refresh widget readings"
        case .music: "Open Music"
        case .storage: "Open Storage"
        case .pet: "Choose a pet"
        }
    }
}

struct DiscoverSheet: View {
    let perform: (DeskLesson) -> Void
    @State private var lesson: DeskLesson = .desk
    @Environment(\.dismiss) private var dismiss
    @Environment(\.coreFinish) private var finish

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Discover CoreWidgets", systemImage: "book.pages").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(DeskLesson.allCases) { item in
                        Button {
                            lesson = item
                        } label: {
                            Label(item.title, systemImage: item.icon)
                                .font(.system(size: 12, weight: .medium))
                                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                .foregroundStyle(lesson == item ? finish.activeInk : Finish.text)
                                .background(lesson == item ? finish.activeFill : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(.plain)
                        .accessibilityAddTraits(lesson == item ? .isSelected : [])
                        .accessibilityIdentifier("discover-" + item.rawValue)
                    }
                }.padding(10).frame(width: 153)
                Divider()
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Image(systemName: lesson.icon).font(.system(size: 28, weight: .light)).foregroundStyle(finish.signal)
                        Spacer()
                        if lesson == .sessions || lesson == .bar || lesson == .pet || lesson == .widgets {
                            Text("Optional").font(.caption.weight(.medium)).foregroundStyle(Color(white: 0.78))
                        }
                    }
                    Text(lesson.heading).font(.system(size: 26, weight: .semibold)).tracking(-0.9)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(lesson.copy).font(.system(size: 14)).foregroundStyle(Color(white: 0.84))
                        .fixedSize(horizontal: false, vertical: true).lineSpacing(3)
                    Spacer(minLength: 5)
                    Button { perform(lesson) } label: {
                        HStack { Text(lesson.action); Image(systemName: "arrow.up.right") }
                            .font(.system(size: 12, weight: .semibold)).padding(.vertical, 8).padding(.horizontal, 12)
                            .foregroundStyle(Color.black).background(finish.signal, in: Capsule())
                    }.buttonStyle(.plain).accessibilityIdentifier("discover-try")
                }
                .foregroundStyle(.white).padding(22)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(LinearGradient(colors: [CoreFinish.gray, Color(white: 0.07)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }.frame(width: 584, height: 332).background(Finish.surface)
    }
}
