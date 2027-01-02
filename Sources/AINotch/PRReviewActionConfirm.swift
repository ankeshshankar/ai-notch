import ReviewCore
import SwiftUI

// The question in front of Approve and Request changes (with or without comments): it names what speaks against the
// click, line by line, before anything is sent. When the pull request changes while it is open, it asks again on the
// new facts. Nothing here sends on its own: only the button does.

struct PRReviewActionConfirm: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    @ObservedObject var runs: PullRequestRunReader
    var pr: PullRequest
    var action: ReviewAction
    var combined: CombinedAction?

    /// What the reader is looking at. A send is held to it.
    @State private var seen: ReviewGate.Confirmed?
    @State private var changed = false

    private var session: PRChatSession? { model.session(for: pr) }
    private var pending: [SuggestedComment] { combined == nil ? [] : PostPlan.pending(session?.cards ?? []) }

    var body: some View {
        let facts = model.confirmFacts(pr, action, posting: pending), gate = store.gate(action, for: pr)
        PRReviewActionQuestion(title: pr.title, author: pr.author.name, combined: combined, facts: facts, gate: gate, changed: changed, pending: pending,
                               ready: store.acting[pr.id] == nil && session?.posting != true, cancel: { model.overlay = nil }, send: send)
            .onAppear { if seen == nil { seen = model.confirmed(pr); changed = store.reopened[pr.ref.key] != nil } }
            .onChange(of: model.confirmed(pr)) { _, now in seen = now; changed = true }
    }

    private func send() {
        let held = seen ?? model.confirmed(pr)
        store.clearReopened(pr.id)
        model.overlay = nil
        if let combined { if let session { store.performCombined(combined, on: pr, session: session, confirmed: held) } }
        else { store.perform(action, on: pr, confirmed: held) }
    }
}

/// The question itself, from plain values.
struct PRReviewActionQuestion: View {
    let title: String, author: String
    var combined: CombinedAction?
    /// Nil: the review it was about is gone.
    let facts: ConfirmFacts?
    let gate: ReviewGate
    var changed = false
    var pending: [SuggestedComment] = []
    /// False while another click is being sent.
    var ready = true
    let cancel: () -> Void
    let send: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let facts, gate.isAllowed || !changed {
                question(facts)
            } else {
                Text("This is no longer possible").font(.dk(.title)).foregroundStyle(DK.ink1).accessibilityAddTraits(.isHeader)
                Text(Self.sentence(gate) ?? "The review changed since you opened this.").font(.dk(.body)).foregroundStyle(DK.ink2).padding(.top, 4)
                Text("Nothing was sent.").font(.dk(.rowSub)).foregroundStyle(DK.ink3).padding(.top, 12)
                HStack { Spacer(); Button("Close", action: cancel).buttonStyle(.dkMain).keyboardShortcut(.defaultAction) }.padding(.top, 18)
            }
        }
        .padding(22).frame(width: 460)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    @ViewBuilder private func question(_ facts: ConfirmFacts) -> some View {
        let rows = facts.cautions
        Text(heading(facts)).font(.dk(.title)).foregroundStyle(DK.ink1).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        Text(title + (author.isEmpty ? "" : ", by \(author)")).font(.dk(.body)).foregroundStyle(DK.ink2)
            .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        if changed {
            Text("The pull request changed while this was open. This is how it is now.").font(.dk(.rowSub)).foregroundStyle(DK.amber)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { ForEach(rows) { ActionCautionRow(row: $0) } }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 330).fixedSize(horizontal: false, vertical: true)
        .padding(.top, 14)
        Text(footer(facts)).font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
        if case .blocked = gate, let why = Self.sentence(gate) { Text(why).font(.dk(.rowSub)).foregroundStyle(DK.red).padding(.top, 6) }
        HStack(spacing: 8) {
            Spacer()
            Button("Cancel", action: cancel).buttonStyle(.dk).keyboardShortcut(.cancelAction)
            Button(button(facts), action: HeldKey.once(send)).buttonStyle(.dkMain).keyboardShortcut(.defaultAction)
                .disabled(!gate.isAllowed || !ready || (combined != nil && pending.isEmpty))
        }
        .padding(.top, 18)
    }

    private func heading(_ facts: ConfirmFacts) -> String {
        let what = combined?.title(count: pending.count) ?? (facts.action == .approve ? "Approve" : "Request changes")
        guard facts.action == .approve, let failing = facts.pipeline.failingWords else { return what + "?" }
        return "\(what) \(failing)?"
    }

    private func button(_ facts: ConfirmFacts) -> String {
        if let combined { return combined.title(count: pending.count) }
        return facts.action == .approve ? (facts.hasWarnings ? "Approve anyway" : "Approve") : "Request changes"
    }

    private func footer(_ facts: ConfirmFacts) -> String {
        if combined != nil {
            let tasks = pending.filter(\.wantsTask).count
            return "Posts \(PageAge.count(pending.count, "comment"))" + (tasks > 0 ? " and \(PageAge.count(tasks, "task"))" : "")
                + " on Bitbucket first, then your \(facts.action == .approve ? "approval" : "request for changes"). If a comment fails, nothing after it is sent." + (facts.action == .approve ? " It does not merge." : "")
        }
        return facts.action == .approve ? "Your approval is posted on Bitbucket. It does not merge." : "Your request for changes is posted on Bitbucket. Comments are posted separately."
    }

    /// Why an action is not possible, as a sentence.
    static func sentence(_ gate: ReviewGate) -> String? {
        guard case .blocked(let why) = gate else { return nil }
        return why.prefix(1).uppercased() + why.dropFirst() + "."
    }
}

/// One line of the confirm: a mark, what it is, a short word at the right.
struct ActionCautionRow: View {
    let row: ReviewCaution
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol.0).font(.system(size: 14, weight: .semibold)).foregroundStyle(symbol.1).frame(width: 16)
            Text(row.text).font(.dk(.row)).foregroundStyle(DK.ink1).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !row.value.isEmpty { Text(row.value).font(.dk(.rowSub)).foregroundStyle(DK.ink2).multilineTextAlignment(.trailing).fixedSize(horizontal: row.value.count < 24, vertical: true) }
        }
        .padding(.vertical, 9).frame(minHeight: 36).dkRule()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([row.isWarning ? "Warning" : nil, row.text, row.value.isEmpty ? nil : row.value].compactMap { $0 }.joined(separator: ", "))
    }

    private var symbol: (String, Color) {
        switch row.kind {
        case .fine: ("checkmark.circle.fill", DK.green)
        case .failedStep, .mustChange: ("xmark.circle.fill", DK.red)
        case .notRun: ("minus.circle", DK.ink3)
        case .openComments: ("text.bubble", DK.ink2)
        case .outOfDate: ("clock.arrow.circlepath", DK.amber)
        case .pipeline, .shouldFix, .unread, .gate, .against: ("exclamationmark.circle.fill", DK.amber)
        }
    }
}
