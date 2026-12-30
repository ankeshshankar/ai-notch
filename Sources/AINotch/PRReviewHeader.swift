import AppKit
import ReviewCore
import SwiftUI

// The review header and its actions as drawn in prs-*.png: the title with the review state, one facts
// line, the reviewers, the new-commits line, then Approve / Request changes on the left and the report,
// Bitbucket and the Review menu on the right. Native controls only; nothing here sends without the
// confirm the model's overlay opens.

/// The Review button: a menu button whose main action starts the review on the pull request's model;
/// the menu starts it on another engine or model for this review only.
struct PRReviewMenuButton: View {
    var title: String
    var symbol: String
    var pick: ReviewPick
    var help: String
    var action: () -> Void
    var onPick: (ReviewPick) -> Void
    @ObservedObject private var cursor = CursorMenuState.shared

    var body: some View {
        Menu {
            PRReviewModelItems(pick: pick, onPick: onPick)
        } label: {
            Label(title + " \u{00B7} " + cursor.label(pick), systemImage: symbol)
        } primaryAction: { action() }
        .menuStyle(.button)
        .buttonStyle(.borderedProminent)
        .fixedSize()
        .help(help + " " + ReviewModel.explanation)
        .onAppear { cursor.load() }
    }
}

/// The models a review can run on, as menu items: Claude's, then Cursor's.
struct PRReviewModelItems: View {
    var pick: ReviewPick
    var onPick: (ReviewPick) -> Void
    @ObservedObject private var cursor = CursorMenuState.shared

    var body: some View {
        Section("Claude") {
            ForEach(ReviewModel.allCases) { option in
                Button { onPick(ReviewPick(option)) } label: {
                    Label(option.label + " \u{00B7} " + (option.forcesSubagents ? "lead and reviewers" : "lead only"), systemImage: pick == ReviewPick(option) ? "checkmark" : "")
                }
                .help(option.detail)
            }
        }
        Section("Cursor") {
            if let reason = cursor.availability?.reason {
                Text(reason)
            } else if cursor.models.isEmpty {
                Text(cursor.availability == nil || cursor.refreshing ? "Loading models\u{2026}" : "No models listed")
            } else {
                let split = CursorModels.split(cursor.models, showNoZDR: cursor.showNoZDR)
                ForEach(split.top) { cursorItem($0) }
                if !split.more.isEmpty {
                    Menu("More models") { ForEach(split.more) { cursorItem($0) } }
                }
            }
            Button("Reload models") { cursor.refresh() }.disabled(cursor.refreshing || cursor.availability != .ready)
        }
    }

    private func cursorItem(_ model: CursorModel) -> some View {
        Button { onPick(ReviewPick(engine: .cursor, model: model.id)) } label: {
            Label(model.name + (model.zdr ? "" : " \u{00B7} no zero data retention"), systemImage: pick == ReviewPick(engine: .cursor, model: model.id) ? "checkmark" : "")
        }
    }
}

extension PRReviewDetail {
    /// Above the full report: who reviewed it, what was posted, and tool calls that were refused.
    @ViewBuilder var reportFacts: some View {
        if let record = store.record(for: pr)?.record, record.phase == .done {
            let model = record.reviewEngine == .cursor ? CursorMenuState.shared.label(record.pick) : record.reviewModel.label
            VStack(alignment: .leading, spacing: 4) {
                Text(["Reviewed with \(model)", record.posted].compactMap { $0 }.joined(separator: ", "))
                    .help(record.reviewEngine == .cursor ? "Run by the Cursor agent on \(record.pick.model), read only." : record.reviewModel.detail)
                if let refused = record.refusalText {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Label(refused, systemImage: "exclamationmark.triangle")
                        InfoMark(text: "Claude Code refused a tool call the review asked for (not in its allowed list). The verdict stands, and the confirm in front of Approve names the refusal.")
                    }
                }
            }
            .font(.dk(.rowSub)).foregroundStyle(DK.ink2).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
        }
    }
}

struct TintedIconLabel: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon.foregroundStyle(color); configuration.title }
    }
}
