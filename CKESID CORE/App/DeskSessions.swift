import AppKit
import IOKit.pwr_mgt
import SwiftUI

enum DashboardSheet: String, Identifiable {
    case discover, sessions, bar, layouts, setup, welcome
    var id: Self { self }
}

struct DeskSessionRecipe: Codable, Equatable {
    var minutes = 25
    var launchApps = false
    var keepAwake = false
    static let durations = [15, 25, 50, 90, 120]
}

@MainActor @Observable
final class DeskSessions {
    private let key: String
    private var recipes: [String: DeskSessionRecipe]
    private var assertion: IOPMAssertionID?
    var notice: String?

    init() {
        #if DEBUG
        let suffix = ProcessInfo.processInfo.environment["COREWIDGETS_TEST_SETTINGS"].map { "-" + $0 } ?? ""
        #else
        let suffix = ""
        #endif
        key = "core-desk-session-recipes" + suffix
        recipes = UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([String: DeskSessionRecipe].self, from: $0) } ?? [:]
    }

    func recipe(for id: String) -> DeskSessionRecipe {
        recipes[id] ?? DeskSessionRecipe(minutes: id == "music" ? 50 : id == "laptop" ? 15 : 25)
    }
    func save(_ recipe: DeskSessionRecipe, for id: String) {
        guard DeskSessionRecipe.durations.contains(recipe.minutes) else { return }
        recipes[id] = recipe
        persist()
    }
    func forget(_ id: String) { recipes.removeValue(forKey: id); persist() }
    private func persist() {
        if let data = try? JSONEncoder().encode(recipes) { UserDefaults.standard.set(data, forKey: key) }
    }

    // macOS owns the timeout and also releases the assertion if this process exits.
    func applyPower(to session: FocusSession?) {
        if let assertion { IOPMAssertionRelease(assertion); self.assertion = nil }
        notice = nil
        guard let session, session.keepAwake == true, session.isActive(at: .now) else { return }
        var handle: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithDescription(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            "CoreWidgets Desk Session" as CFString, nil, "Keep this Mac awake until the desk session ends." as CFString,
            nil, max(1, session.end.timeIntervalSinceNow), kIOPMAssertionTimeoutActionRelease as CFString, &handle)
        if result == kIOReturnSuccess { assertion = handle }
        else { notice = "macOS couldn’t keep this Mac awake. Your session timer is running." }
    }
}

struct DeskSessionSheet: View {
    let model: CoreModel
    let panel: QuickPanelController
    let manageShortcuts: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.coreFinish) private var finish
    @State private var selected: String

    init(model: CoreModel, panel: QuickPanelController, manageShortcuts: @escaping (String) -> Void) {
        self.model = model
        self.panel = panel
        self.manageShortcuts = manageShortcuts
        _selected = State(initialValue: panel.presets.selectedID ?? "work")
    }

    private var recipe: DeskSessionRecipe { model.deskSessions.recipe(for: selected) }
    private func option<T>(_ key: WritableKeyPath<DeskSessionRecipe, T>) -> Binding<T> {
        Binding(get: { recipe[keyPath: key] }, set: { value in
            var update = recipe
            update[keyPath: key] = value
            model.deskSessions.save(update, for: selected)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Label("Desk Sessions", systemImage: "timer").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                if let progress = model.focusCycle.progress {
                    HStack(spacing: 12) {
                        Image(systemName: "timer").foregroundStyle(finish.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(progress.name ?? (progress.stage == .rest ? "Break" : "Focus")).font(.headline)
                            Text(progress.deadline.map { "Ends at " + $0.formatted(date: .omitted, time: .shortened) } ?? (progress.waiting ? "Ready when you are" : "Paused"))
                                .font(.caption).foregroundStyle(Finish.secondary)
                        }
                        Spacer()
                        FocusDeskButton(model: model)
                    }.padding(12).background(Finish.hover, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            HStack(spacing: 18) {
                ZStack {
                    Circle().strokeBorder(Color.white.opacity(0.17), lineWidth: 1)
                    ForEach(0..<16) { tick in
                        Capsule().fill(Color.white.opacity(tick.isMultiple(of: 4) ? 0.66 : 0.25))
                            .frame(width: 1.6, height: tick.isMultiple(of: 4) ? 6 : 3)
                            .offset(y: -34).rotationEffect(.degrees(Double(tick) * 22.5))
                    }
                    VStack(spacing: 0) {
                        Text(String(recipe.minutes)).font(.system(size: 27, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text("MIN").font(.system(size: 8, weight: .bold)).tracking(1.4).foregroundStyle(finish.signal)
                    }
                }.frame(width: 78, height: 78).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 7) {
                    Text("SESSION SCENE").font(.system(size: 10, weight: .semibold)).tracking(1.3).foregroundStyle(Color(white: 0.75))
                    Picker("Layout", selection: $selected) {
                        ForEach(panel.presets.all) { Text($0.name).tag($0.id) }
                    }.labelsHidden().accessibilityIdentifier("desk-session-scene").frame(maxWidth: 200)
                }
                Spacer()
            }.foregroundStyle(.white).environment(\.colorScheme, .dark)
                .padding(14).background(LinearGradient(colors: [CoreFinish.gray, Color(white: 0.07)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 13))
            Picker("Duration", selection: option(\.minutes)) {
                ForEach(DeskSessionRecipe.durations, id: \.self) { Text("\($0) min").tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("desk-session-duration")
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Keep Mac awake until the session ends", isOn: option(\.keepAwake))
                    .accessibilityIdentifier("desk-session-awake")
                Text("The display can still sleep or lock.").font(.caption).foregroundStyle(Finish.secondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Open this layout’s apps", isOn: option(\.launchApps)).accessibilityIdentifier("desk-session-open-apps")
                let apps = panel.shortcuts.items(selected)
                HStack {
                    Text(apps.isEmpty ? "No apps assigned to this layout." : apps.map(\.name).joined(separator: " · "))
                        .font(.caption).foregroundStyle(Finish.secondary).lineLimit(2)
                    Spacer()
                    Button("Edit apps…") { manageShortcuts(selected) }.buttonStyle(.link)
                        .accessibilityIdentifier("desk-session-edit-apps")
                }
            }
            Divider()
            if let notice = model.deskSessions.notice { Text(notice).font(.callout) }
            HStack {
                Text("Available from the CoreWidgets menu bar icon.").font(.caption).foregroundStyle(Finish.secondary)
                Spacer()
                TimelineView(.periodic(from: .now, by: 1)) { clock in
                    Button("Start session") { panel.startDeskSession(selected) }
                        .buttonStyle(ControlButton(prominent: true))
                        .disabled(model.focusCycle.progress != nil)
                        .accessibilityIdentifier("desk-session-start")
                }
            }
        }
        .padding(24).frame(width: 448).background(Finish.surface)
    }
}
