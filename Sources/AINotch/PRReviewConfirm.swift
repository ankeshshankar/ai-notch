import ReviewCore
import SwiftUI

// The eight confirms before anything is written to Bitbucket, as one native sheet: an icon and the question,
// the line "This writes to Bitbucket. Nothing is sent until you press the button.", what will be sent, Cancel
// and the action. Nothing here sends on its own: only the action button does.

struct PRReviewConfirm: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    var pr: PullRequest
    var overlay: PRReviewWindowModel.Overlay

    /// Whether what the confirm is about still exists (the session, the card, the thread, the override).
    private var available: Bool {
        let session = model.session(for: pr)
        switch overlay {
        case .post, .combined, .resolveAll: return session != nil
        case .resolve(let id): return session?.card(id) != nil
        case .thread(_, let id): return session?.replies.thread(id) != nil
        case .action, .branch, .lessons: return true
        case .hard: return store.canHardReview(pr)
        case .override: return session != nil && store.overrideGate(for: pr, session: session).info != nil
        }
    }

    private var found: (record: ReviewRecord, outdated: Bool)? { store.record(for: pr) }
    private var repoLine: String { "\(pr.ref.repo) #\(pr.ref.id)" }
    private var verdictLine: String {
        let record = found?.record
        return "\(record?.verdict?.rawValue ?? "none") \u{00B7} \(record?.findings?.text ?? "") \u{00B7} \(PRReviewBadge.pipeline(pr).text.lowercased()) \u{00B7} commit \(String(pr.head?.prefix(7) ?? "\u{2014}"))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if available { content } else { unavailable }
        }
        .padding(22)
        .frame(width: 560)
        .interactiveDismissDisabled(false)
    }

    // MARK: Pieces

    private func header(_ title: String, note: String = "This writes to Bitbucket. Nothing is sent until you press the button.") -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "arrow.up.forward.app.fill").font(.system(size: 30)).foregroundStyle(.tint).symbolRenderingMode(.hierarchical)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func facts(_ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                LabeledContent(row.0) { Text(row.1).multilineTextAlignment(.trailing).textSelection(.enabled) }
            }
        }
    }

    private func buttons(_ confirm: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            Button("Cancel") { model.overlay = nil }.keyboardShortcut(.cancelAction)
            Button(confirm, action: action).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!enabled)
        }
    }

    private func sendRow(_ severity: CommentSeverity?, _ location: String?, extra: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let severity { SeverityLabel(severity: severity).frame(width: 130, alignment: .leading) }
            else { Text("Your comment").foregroundStyle(.secondary).frame(width: 130, alignment: .leading) }
            Text(location ?? "General comment").font(.body.monospaced()).lineLimit(1).truncationMode(.middle)
            if let extra { Text(extra).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }
    }

    private func cardList(_ cards: [SuggestedComment], limit: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(cards) { card in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        SeverityLabel(severity: card.severity).frame(width: 130, alignment: .leading)
                        Text(Self.oneLine(card)).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .frame(maxHeight: limit)
    }

    /// "AddOrderForm.tsx:84 \u{00B7} Name is not trimmed": the file's name and line, then the card's title (or its first words).
    private static func oneLine(_ card: SuggestedComment) -> String {
        let file = card.location.map { ($0 as NSString).lastPathComponent } ?? "General comment"
        let title = card.title ?? String(card.body.prefix(70))
        return "\(file) \u{00B7} \(title)"
    }

    /// A confirm whose subject went away (a new review replaced it): say so and close, never an empty sheet.
    @ViewBuilder private var unavailable: some View {
        header("This is no longer available", note: "The review changed since you opened it. Nothing was sent.")
        HStack { Spacer(); Button("Close") { model.overlay = nil }.keyboardShortcut(.defaultAction) }
    }

    @ViewBuilder private var content: some View {
        switch overlay {
        case .post: postBody
        case .action(let action): actionBody(action)
        case .combined(let action): combinedBody(action)
        case .resolve(let id): resolveBody(id)
        case .resolveAll: resolveAllBody
        case .thread(let action, let id): threadBody(action, id)
        case .override: overrideBody
        case .branch, .lessons: EmptyView()
        case .hard: hardBody
        }
    }

    /// Hard review: what is cleared, what stays. Nothing is deleted until the button.
    @ViewBuilder private var hardBody: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "arrow.counterclockwise.circle.fill").font(.system(size: 30)).foregroundStyle(.red).symbolRenderingMode(.hierarchical)
            VStack(alignment: .leading, spacing: 3) {
                Text("Hard review?").font(.headline)
                Text("\(repoLine) is reviewed again from scratch. Nothing is sent to Bitbucket.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        Divider()
        VStack(alignment: .leading, spacing: 8) {
            Label("Cleared \u{00B7} for every reviewed commit of this PR", systemImage: "trash").font(.subheadline.weight(.semibold))
            Text("Earlier results: cards, gate, report and the review chat.").foregroundStyle(.secondary)
            Label("Kept", systemImage: "checkmark.circle").font(.subheadline.weight(.semibold)).padding(.top, 4)
            Text("Comments already posted on Bitbucket, and your lessons.").foregroundStyle(.secondary)
        }
        buttons("Clear and review", enabled: true) { model.overlay = nil; model.hardReview(pr) }
    }

    // MARK: The eight

    @ViewBuilder private var postBody: some View {
        if let session = model.session(for: pr) {
            let pending = PostPlan.pending(session.cards)
            header("Post \(pending.count) comment\(pending.count == 1 ? "" : "s") to Bitbucket?")
            let tasks = pending.filter { $0.wantsTask }.count
            facts([("Pull request", repoLine), ("As", "you, on your Bitbucket account")] + (tasks > 0 ? [("Also adds", "\(tasks) task\(tasks == 1 ? "" : "s")")] : [("Placed", "inline where there is a file and line")]))
            if found?.outdated == true {
                Label("The pull request has new commits since the review: line numbers may be off.", systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.hierarchical).foregroundStyle(.yellow).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            cardList(pending, limit: 260)
            buttons("Post \(pending.count) comment\(pending.count == 1 ? "" : "s")", enabled: !pending.isEmpty && !session.posting) {
                model.overlay = nil
                Task { await session.postPending() }
            }
        }
    }

    @ViewBuilder private func actionBody(_ action: ReviewAction) -> some View {
        let approve = action == .approve
        header(approve ? "Approve \(repoLine)?" : "Request changes on #\(pr.ref.id)?")
        let sha = String(pr.head?.prefix(7) ?? "\u{2014}")
        let gate = PRReviewBadge.gate(found?.record)
        if approve {
            facts([("Pipeline", "\(PRReviewBadge.pipeline(pr).text) on \(sha)"), ("Merge gate", ReviewStateVocabulary.line(phase: found?.record.phase, gate: gate).word), ("As", "you, on your Bitbucket account")])
            Text("Approving does not post comments.").foregroundStyle(.secondary)
        } else {
            facts([("Pull request", "\(repoLine) \u{00B7} \(pr.title)"), ("As", "you, on your Bitbucket account"), ("Sends", "A request for changes"), ("Review", verdictLine)])
            Text("Post the comments you want the author to see first.").foregroundStyle(.secondary)
        }
        buttons(approve ? "Approve" : "Request changes", enabled: store.acting[pr.id] == nil) {
            model.overlay = nil
            store.perform(action, on: pr)
        }
    }

    /// "Approve anyway": what is overridden, listed (a blocking finding in plain words), then the same approve.
    @ViewBuilder private var overrideBody: some View {
        let session = model.session(for: pr)
        let info = store.overrideGate(for: pr, session: session).info
        header("Approve #\(pr.ref.id) anyway?")
        Text("The review does not allow an approval. This approves on Bitbucket, as you, over what is listed here.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if let info {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(info.lines.enumerated()), id: \.offset) { index, line in
                    Label(line, systemImage: index == 0 ? "exclamationmark.triangle.fill" : "circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .labelStyle(TintedIconLabel(color: index == 0 ? .yellow : .secondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            facts([("Pull request", repoLine), ("Pipeline", PRReviewBadge.pipeline(pr).text), ("Commit", String(pr.head?.prefix(7) ?? "\u{2014}"))])
        } else {
            Label("Not available now", systemImage: "xmark.octagon.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.red)
        }
        buttons("Approve anyway", enabled: info != nil && store.acting[pr.id] == nil) {
            model.overlay = nil
            if let session { store.performOverride(on: pr, session: session) }
        }
    }

    @ViewBuilder private func combinedBody(_ action: CombinedAction) -> some View {
        if let session = model.session(for: pr) {
            let pending = PostPlan.pending(session.cards)
            let tasks = pending.filter(\.wantsTask).count
            let approve = action.final == .approve
            header(action.title(count: pending.count) + " on #\(pr.ref.id)?")
            facts([("Pull request", repoLine), ("Order", "comments first, then the verdict"), ("As", "you, on your Bitbucket account"),
                   ("Then", approve ? "Approve the pull request" : "Mark it as needing changes"), ("Review", verdictLine)])
            Divider()
            cardList(pending, limit: 220)
            Text("Posts \(pending.count) comment\(pending.count == 1 ? "" : "s")" + (tasks > 0 ? " and \(tasks) task\(tasks == 1 ? "" : "s")" : "") + ". If a comment fails to post, nothing after it is sent.")
                .font(.footnote).foregroundStyle(.secondary)
            buttons(action.title(count: pending.count), enabled: !pending.isEmpty && !session.posting && store.acting[pr.id] == nil) {
                model.overlay = nil
                store.performCombined(action, on: pr, session: session)
            }
        }
    }

    @ViewBuilder private func resolveBody(_ id: String) -> some View {
        if let session = model.session(for: pr), let card = session.card(id) {
            header("Resolve this thread?")
            facts([("Pull request", repoLine), ("As", "you, on your Bitbucket account"), ("Sends", "Marks the thread resolved")])
            Divider()
            sendRow(card.severity, card.location)
            Text(card.body).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            if let reason = card.statusReason { Label(reason, systemImage: "checkmark.circle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            buttons("Resolve", enabled: !session.posting) {
                model.overlay = nil
                Task { await session.resolve(id) }
            }
        }
    }

    @ViewBuilder private var resolveAllBody: some View {
        if let session = model.session(for: pr) {
            let items = session.resolvableThreads(currentHead: pr.head)
            header("Resolve \(items.count) fixed thread\(items.count == 1 ? "" : "s") on #\(pr.ref.id)?")
            facts([("Pull request", repoLine), ("As", "you, on your Bitbucket account"), ("Order", "one after the other, each checked again first")])
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            sendRow(item.severity, item.location)
                            Text(item.title).lineLimit(2).padding(.leading, 142).fixedSize(horizontal: false, vertical: true)
                            Text(item.why).foregroundStyle(.secondary).padding(.leading, 142).fixedSize(horizontal: false, vertical: true)
                        }
                        .ax("Thread to resolve: \(item.label)", value: item.why)
                    }
                }
            }
            .frame(maxHeight: 300)
            buttons("Resolve \(items.count)", enabled: !items.isEmpty && !session.posting && store.acting[pr.id] == nil) {
                model.overlay = nil
                store.resolveAllFixed(items, on: pr, session: session)
            }
        }
    }

    @ViewBuilder private func threadBody(_ action: ThreadAction, _ id: Int) -> some View {
        if let session = model.session(for: pr), let thread = session.replies.thread(id) {
            let text = session.replyDraft(id).trimmingCharacters(in: .whitespacesAndNewlines)
            header(action.title + " on #\(pr.ref.id)?")
            facts([("Pull request", repoLine), ("As", "you, on your Bitbucket account"),
                   ("Sends", action == .resolve ? "Marks the thread resolved" : action == .reply ? "Your reply under the comment" : "Your reply, then marks the thread resolved")])
            Divider()
            Text(thread.location ?? "General comment").font(.body.monospaced()).lineLimit(1).truncationMode(.middle)
            Text(thread.text).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            if action.sendsReply { Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            buttons(action.title, enabled: !session.posting && (!action.sendsReply || ReplyPayload.problems(text).isEmpty)) {
                model.overlay = nil
                Task { await session.perform(action, root: id) }
            }
        }
    }
}
