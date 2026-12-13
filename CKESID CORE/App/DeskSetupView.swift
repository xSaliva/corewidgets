import AppKit
import SwiftUI

extension DeskStarter {
    func arrangement(from current: DeskArrangement, pro: Bool = true) -> DeskArrangement {
        var next = current
        next.playerEnabled = self == .music
        next.playerLayout = .vertical
        next.playerScale = 1
        next.notchEnabled = showsNotch(pro: pro)
        next.dials = dials(pro: pro)
        var bar = current.bar ?? DesktopBarConfiguration()
        bar.enabled = pro; bar.mode = .desktop; bar.orientation = .horizontal; bar.scale = 1
        switch self {
        case .music: bar.modules = [.music, .sound, .clock]
        case .work: bar.modules = [.session, .clock, .smart]
        case .minimal: bar.modules = [.clock, .sound]
        }
        next.bar = bar
        // Keep the user's finish, pet profile, placements and music permissions.
        next.dashboard = nil
        return next
    }
}

struct DeskSetupView: View {
    let model: CoreModel
    let panel: QuickPanelController
    let history: DeskEditHistory
    let applied: (DeskStarter) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var choice: DeskStarter = .music
    private var pro: Bool { ProStore.shared.isPro }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("MAKE YOURSELF AT HOME").font(.system(size: 10, weight: .semibold)).tracking(2).foregroundStyle(model.finish.accent)
                    Text("A desk for your day.").font(.system(size: 30, weight: .semibold)).tracking(-1)
                    Text("Pick a starting point. Make it yours whenever you like.")
                        .font(.system(size: 13)).foregroundStyle(Finish.secondary)
                }
                Spacer()
                CoreMark().scaleEffect(1.2).padding(8)
            }
            preview.frame(height: 225)
            HStack(spacing: 12) {
                ForEach(DeskStarter.allCases) { item in
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { choice = item }
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: item.icon).font(.system(size: 19, weight: .light))
                                Spacer()
                                Image(systemName: choice == item ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(choice == item ? model.finish.accent : Finish.secondary)
                            }
                            HStack(spacing: 6) {
                                Text(item.title).font(.system(size: 16, weight: .semibold))
                                if item.needsPro && !pro { ProBadge() }
                            }
                            Text(item.subtitle).font(.system(size: 11)).foregroundStyle(Finish.secondary)
                                .fixedSize(horizontal: false, vertical: true).frame(minHeight: 28, alignment: .topLeading)
                        }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
                            .background(choice == item ? model.finish.activeFill.opacity(0.08) : Finish.surface, in: RoundedRectangle(cornerRadius: 13))
                            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(choice == item ? model.finish.accent : Finish.line, lineWidth: choice == item ? 1.5 : 1) }
                    }.buttonStyle(.plain).accessibilityIdentifier("desk-starter-" + item.rawValue)
                        .accessibilityAddTraits(choice == item ? [.isSelected] : [])
                }
            }
            Text(choice.detail(pro: pro)).font(.system(size: 12)).foregroundStyle(Finish.secondary)
                .frame(minHeight: 30, alignment: .topLeading).accessibilityIdentifier("desk-starter-detail")
            Divider()
            HStack(spacing: 15) {
                Button("Keep my current desk") { panel.setupProgress.finish(); dismiss() }
                    .buttonStyle(ControlButton()).accessibilityIdentifier("desk-starter-keep")
                Spacer()
                Button("Use this desk") {
                    if choice.needsPro, !ProGate.allows(.instruments) { return }
                    choice.apply(to: panel, history: history, pro: pro)
                    panel.setupProgress.finish(); applied(choice); dismiss()
                }.buttonStyle(ControlButton(prominent: true)).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("desk-starter-apply")
            }
            Text("Preview only until you apply. Your pet and saved personal layouts are kept. You can undo the change on My Desk.")
                .font(.system(size: 10)).foregroundStyle(Finish.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(26).frame(width: 700).background(Finish.base).foregroundStyle(Finish.text)
            .environment(\.coreFinish, model.finish).coreCursor()
    }

    private var preview: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                LinearGradient(colors: [CoreFinish.gray, Color(white: 0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
                HStack(spacing: 7) {
                    CKesidMark().fill(model.finish.signal).frame(width: 10, height: 10)
                    Text("CoreWidgets").font(.system(size: 8, weight: .semibold))
                    Spacer()
                    Text(Date.now, style: .time).font(.system(size: 8)).monospacedDigit()
                }.padding(.horizontal, 13).frame(height: 25).background(.black.opacity(0.24))
                if choice.showsNotch(pro: pro) {
                    HStack(spacing: 11) {
                        CKesidMark().fill(model.finish.signal).frame(width: 12, height: 12)
                        Spacer(minLength: 28)
                        ForEach(choice.modules(pro: pro)) { Image(systemName: $0.icon) }
                    }.font(.system(size: 10)).padding(.horizontal, 14).frame(width: 166, height: 29)
                        .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 11, bottomTrailingRadius: 11))
                }
                HStack(spacing: 11) {
                    ForEach(Array(choice.dials(pro: pro).prefix(3))) { module in
                        Dial(module: module, reading: model.reading(module), size: 48, graphite: true)
                    }
                }.padding(12).background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
                    .position(x: 111, y: 83)
                if choice == .music {
                    MusicPresentationPreview(services: model.services, layout: .vertical)
                        .frame(width: 210, height: 107).clipShape(RoundedRectangle(cornerRadius: 13))
                        .position(x: geometry.size.width - 133, y: 101)
                } else if choice == .work {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Calendar + Focus", systemImage: "timer").font(.system(size: 12, weight: .medium))
                        Text("Your next focused stretch.").font(.system(size: 11)).foregroundStyle(CoreFinish.silver)
                        HStack { Image(systemName: "calendar"); Spacer(); Image(systemName: "timer"); Spacer(); Image(systemName: "clock") }
                            .foregroundStyle(model.finish.signal)
                    }.padding(16).frame(width: 210).background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 13))
                        .position(x: geometry.size.width - 133, y: 97)
                }
                if pro || choice.needsPro { HStack(spacing: 16) {
                    CKesidMark().fill(model.finish.signal).frame(width: 12, height: 12)
                    ForEach(choice == .music ? ["music.note", "speaker.wave.2", "clock"] : choice == .work ? ["timer", "clock", "sparkles"] : ["clock", "speaker.wave.2"], id: \.self) {
                        Image(systemName: $0).font(.system(size: 12))
                    }
                }.padding(.horizontal, 18).frame(height: 31).background(CoreFinish.gray, in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.15)) }
                    .position(x: geometry.size.width / 2, y: geometry.size.height - 29) }
                Text("SETUP PREVIEW").font(.system(size: 8, weight: .medium)).tracking(1.6)
                    .foregroundStyle(CoreFinish.silver.opacity(0.65)).position(x: geometry.size.width - 65, y: geometry.size.height - 14)
            }.clipShape(RoundedRectangle(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.16)) }
                .foregroundStyle(CoreFinish.silver).environment(\.colorScheme, .dark)
                .allowsHitTesting(false).accessibilityElement(children: .ignore)
                .accessibilityLabel(choice.title + " desk preview. " + choice.detail(pro: pro))
        }
    }
}
