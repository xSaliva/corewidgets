import SwiftUI

struct IdeasTile: View {
    var board = IdeasBoard.shared
    var compact = true
    var dense = false
    var engage: () -> Void = {}
    /// Opens the full page, where there is room to write an idea.
    var expand: (() -> Void)?
    @Environment(\.coreFinish) private var finish
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 14) {
            if let round = board.round {
                if !compact {
                    Text("Pick one. You can change your vote until the round ends.").font(.system(size: 13)).foregroundStyle(Finish.secondary)
                }
                ForEach(round.ideas) { row($0, in: round) }
                if !compact, board.choice != nil {
                    Text(round.total == 1 ? "1 vote so far" : "\(round.total) votes so far").font(.caption).monospacedDigit().foregroundStyle(Finish.secondary)
                }
            } else {
                VStack(spacing: 8) {
                    Text(board.message ?? "Loading the vote…").font(.system(size: compact ? 11 : 13))
                        .foregroundStyle(Finish.secondary).multilineTextAlignment(.center)
                    if board.message != nil {
                        Button("Try again") { engage(); Task { await board.refresh() } }.buttonStyle(ControlButton(small: true)).disabled(board.busy)
                    }
                }.frame(maxWidth: .infinity, maxHeight: compact ? .infinity : nil).padding(.vertical, compact ? 0 : 24)
            }
            if board.round != nil, let message = board.message {
                Text(message).font(.system(size: compact ? 9 : 12)).foregroundStyle(Finish.secondary).lineLimit(compact ? 1 : 2)
            } else if compact, !dense, let expand {
                Button("Suggest your own…", action: expand).buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(Finish.secondary)
            }
            if !compact { suggestion }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { board.refreshIfNeeded() }
        .accessibilityIdentifier("ideas-tile-content")
    }

    private func row(_ idea: IdeaRound.Idea, in round: IdeaRound) -> some View {
        let chosen = board.choice == idea.id, voted = board.choice != nil
        return Button {
            engage()
            Task { await board.vote(idea.id) }
        } label: {
            HStack(spacing: compact ? 6 : 12) {
                // In the narrow tile the results need the room more than the empty circles do.
                if !(dense && voted && !chosen) { Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: compact ? 11 : 17)).foregroundStyle(chosen ? finish.accent : Finish.secondary) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(idea.title).font(.system(size: dense ? 10.5 : compact ? 11 : 15, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    if !compact { Text(idea.detail).font(.system(size: 12)).foregroundStyle(Finish.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
                if voted {
                    Text("\(Int((round.share(idea) * 100).rounded()))%").font(.system(size: compact ? 10 : 14, weight: .semibold)).monospacedDigit()
                }
            }
            .padding(.horizontal, compact ? 7 : 14).padding(.vertical, compact ? (dense ? 5 : 7) : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                GeometryReader { proxy in
                    if voted { Rectangle().fill(finish.signal.opacity(0.2)).frame(width: proxy.size.width * round.share(idea)) }
                }
            }
            .background(Finish.hover)
            .clipShape(RoundedRectangle(cornerRadius: compact ? 7 : 10))
            .overlay { RoundedRectangle(cornerRadius: compact ? 7 : 10).strokeBorder(chosen ? finish.accent : Finish.line) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(board.busy)
        .help(idea.detail)
        .accessibilityLabel("\(idea.title). \(idea.detail)")
        .accessibilityValue(voted ? "\(Int((round.share(idea) * 100).rounded())) percent" : "")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("idea-" + idea.id)
    }

    private var suggestion: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Something else?").font(.system(size: 15, weight: .semibold))
            HStack(spacing: 8) {
                TextField("Write your own idea", text: $draft).textFieldStyle(.roundedBorder)
                    .onSubmit(submit).accessibilityIdentifier("idea-text")
                Button("Send", action: submit).buttonStyle(ControlButton(prominent: true, small: true))
                    .disabled(board.busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("idea-send")
            }
            Text(board.sent && draft.isEmpty ? "Thank you. Christos reads every idea."
                 : "Up to \(IdeasBoard.longestIdea) characters. Only Christos sees it. There is no reply, so please leave out personal details.")
                .font(.caption).foregroundStyle(Finish.secondary)
            Text("Voting sends your choice and a random number made for this round to ckesid.gr, so that each Mac counts once. No account, no name.")
                .font(.caption).foregroundStyle(Finish.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(.top, 8)
    }

    private func submit() {
        let text = draft
        Task { if await board.suggest(text) { draft = "" } }
    }
}
