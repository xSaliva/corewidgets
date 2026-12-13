import SwiftUI

struct FocusExperienceView: View {
    let model: CoreModel
    @Environment(\.coreFinish) private var finish
    @State private var options = false

    var body: some View {
        VStack(alignment: .leading, spacing: 21) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("A little room to focus.").font(.system(size: 22, weight: .semibold)).tracking(-0.7)
                    Text("One thing at a time. A proper break in between.").font(.system(size: 12)).foregroundStyle(Finish.secondary)
                }
                Spacer()
                Image(systemName: "headphones").font(.system(size: 26, weight: .ultraLight)).foregroundStyle(finish.accent)
            }
            HStack(spacing: 28) {
                face.frame(width: 152, height: 152)
                VStack(alignment: .leading, spacing: 13) {
                    if let progress = model.focusCycle.progress {
                        Text(progress.stage == .rest ? "Take a breath." : progress.waiting ? "Ready when you are." : "Make this time yours.")
                            .font(.system(size: 19, weight: .medium)).tracking(-0.5)
                        Text(progress.single ? (progress.name ?? "Single focus timer") : "Round \(progress.round) of \(progress.plan.rounds)")
                            .font(.system(size: 12)).foregroundStyle(Finish.secondary)
                        FocusDeskButton(model: model)
                        if progress.stage == .rest {
                            Button("Skip break") { model.focusCycle.skipBreak() }.buttonStyle(ControlButton(small: true))
                                .accessibilityIdentifier("focus-skip-break")
                        }
                    } else {
                        Text("\(model.focusCycle.plan.minutes) min focus · \(model.focusCycle.plan.breakMinutes) min break")
                            .font(.system(size: 15, weight: .medium)).monospacedDigit()
                        Text("\(model.focusCycle.plan.rounds) rounds. Your pet keeps you quiet company.")
                            .font(.system(size: 12)).foregroundStyle(Finish.secondary)
                        HStack {
                            Button("Start focus cycle") { _ = model.focusCycle.startCycle() }
                                .buttonStyle(ControlButton(prominent: true)).accessibilityIdentifier("focus-cycle-start")
                            FocusDeskButton(model: model, idleTitle: "Single timer", offersCycle: false)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if model.focusCycle.progress == nil {
                DisclosureGroup("Session options", isExpanded: $options) {
                    VStack(alignment: .leading, spacing: 13) {
                        planPicker("Focus", key: \.minutes, values: [15, 25, 50], unit: " min")
                        planPicker("Break", key: \.breakMinutes, values: [5, 10, 15], unit: " min")
                        planPicker("Rounds", key: \.rounds, values: [2, 4, 6], unit: "")
                        Toggle("Start the next focus round automatically", isOn: Binding(get: { model.focusCycle.plan.automaticNextRound }, set: { value in
                            var plan = model.focusCycle.plan; plan.automaticNextRound = value; model.focusCycle.setPlan(plan)
                        })).font(.system(size: 12)).accessibilityIdentifier("focus-auto-next")
                        Text("Breaks start after each focus round. By default, the next focus round waits for you.")
                            .font(.system(size: 11)).foregroundStyle(Finish.secondary)
                    }.padding(.top, 13)
                }.font(.system(size: 12)).accessibilityIdentifier("focus-options")
            }
            Divider()
            HStack(spacing: 26) {
                let today = model.focusCycle.journal.today(at: .now)
                summary("Focus today", value: "\(Int(today.seconds / 60)) min")
                summary("Rounds completed", value: String(today.completed))
                Spacer()
                Text("Saved on this Mac.\nLast seven days.").font(.system(size: 10)).foregroundStyle(Finish.secondary).multilineTextAlignment(.trailing)
            }.accessibilityIdentifier("focus-daily-summary")
        }.padding(23).background(Finish.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Finish.line) }
    }

    private var face: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [CoreFinish.gray, Color(white: 0.07)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().strokeBorder(.white.opacity(0.24), lineWidth: 1)
            ForEach(0..<40) { index in
                Capsule().fill(index.isMultiple(of: 5) ? CoreFinish.silver.opacity(0.8) : CoreFinish.silver.opacity(0.26))
                    .frame(width: 1, height: index.isMultiple(of: 5) ? 8 : 4).offset(y: -65)
                    .rotationEffect(.degrees(Double(index) * 9))
            }
            VStack(spacing: 7) {
                Text(model.focusCycle.progress?.stage == .rest ? "B R E A K" : "F O C U S")
                    .font(.system(size: 8, weight: .semibold)).foregroundStyle(finish.signal)
                if let progress = model.focusCycle.progress {
                    if let end = progress.deadline, let start = progress.segmentStart {
                        Text(timerInterval: start...end, countsDown: true, showsHours: false)
                            .font(.system(size: 29, weight: .medium, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).frame(width: 113)
                    } else { Text(Self.time(progress.remaining)).font(.system(size: 29, weight: .medium, design: .rounded)).monospacedDigit() }
                    Text(progress.waiting ? "READY" : progress.paused ? "PAUSED" : "").font(.system(size: 8, weight: .medium)).foregroundStyle(CoreFinish.silver)
                } else { Text(String(model.focusCycle.plan.minutes)).font(.system(size: 35, weight: .medium, design: .rounded)).monospacedDigit() }
            }.foregroundStyle(.white)
        }.accessibilityElement(children: .combine).accessibilityLabel("Focus timer")
    }
    private func planPicker(_ title: String, key: WritableKeyPath<FocusPlan, Int>, values: [Int], unit: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12)).frame(width: 60, alignment: .leading)
            Picker(title, selection: Binding(get: { model.focusCycle.plan[keyPath: key] }, set: { value in
                var plan = model.focusCycle.plan; plan[keyPath: key] = value; model.focusCycle.setPlan(plan)
            })) { ForEach(values, id: \.self) { Text(String($0) + unit).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 290)
        }
    }
    private func summary(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(size: 19, weight: .semibold)).monospacedDigit()
            Text(label).font(.system(size: 11)).foregroundStyle(Finish.secondary)
        }
    }
    static func time(_ seconds: Double) -> String {
        let value = max(0, Int(ceil(seconds)))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
