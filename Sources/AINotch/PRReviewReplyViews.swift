import ReviewCore
import SwiftUI

/// The replies under one of my comments: who said what and when, a "new" marker for the unseen
/// ones, the AI's read of the thread (a verdict and one line), an editable reply draft and the
/// four buttons. Resolve, Reply and Reply + Resolve open the confirm first, nothing is sent from here; Keep open only marks the thread locally.
struct PRReplyThreadView: View {
    var thread: ReplyThread
    @ObservedObject var session: PRChatSession
    @ObservedObject var model: PRReviewWindowModel
    /// The thread's own comment is shown above it (a comment of mine that is not a card).
    var showsRoot = false
    @State private var expanded: Set<Int> = []
    @State private var draft = ""

    private static let longText = 280

    var body: some View {
        let file = session.replies
        let attention = file.needsAttention(thread)
        let analysis = file.analysis(thread)
        let newCount = thread.replies.filter { session.newReplyIDs.contains($0.id) }.count
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(ReplySeen.label(thread.replies.count), systemImage: "arrowshape.turn.up.left").fontWeight(.semibold)
                if newCount > 0 { Text("\(newCount) new").foregroundStyle(.tint) }
                if file.resolved.contains(thread.id) {
                    Label("Resolved", systemImage: "checkmark.bubble.fill").foregroundStyle(.green)
                } else if !attention, thread.replies.last?.byMe == true {
                    Text("You replied").foregroundStyle(.secondary)
                } else if !attention, file.kept[thread.id] != nil {
                    Text("Kept open").foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .font(.callout)
            if showsRoot {
                Text((thread.location.map { $0 + " \u{00B7} " } ?? "") + thread.text.replacingOccurrences(of: "\n", with: " "))
                    .foregroundStyle(.secondary).lineLimit(2).truncationMode(.tail)
            }
            ForEach(thread.replies) { reply in replyRow(reply) }
            if let analysis { read(analysis) }
            if attention { actions(analysis) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { draft = session.replyDraft(thread.id) }
        .onChange(of: session.replies.analyses[thread.id]?.draft) { if draft.isEmpty || session.replyDrafts[thread.id] == nil { draft = session.replyDraft(thread.id) } }
    }

    private func replyRow(_ reply: ThreadReply) -> some View {
        let long = reply.text.count > Self.longText
        let open = expanded.contains(reply.id)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(reply.byMe ? "You" : reply.author).fontWeight(.semibold).foregroundStyle(reply.byMe ? .secondary : .primary)
                if let when = Self.when(reply.createdOn) { Text(when).foregroundStyle(.secondary) }
                if session.newReplyIDs.contains(reply.id) { Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.tint).accessibilityLabel("New") }
            }
            .font(.callout)
            Text(reply.text)
                .lineLimit(long && !open ? 4 : nil).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if long {
                Button(open ? "Show less" : "Show more") { if open { expanded.remove(reply.id) } else { expanded.insert(reply.id) } }
                    .buttonStyle(.link)
            }
        }
        .padding(.leading, reply.byMe ? 0 : 14)
    }

    private func read(_ analysis: ReplyAnalysis) -> some View {
        let (color, symbol): (Color, String) = {
            switch analysis.verdict {
            case .fixed: return (.green, "checkmark.circle.fill")
            case .explained: return (.blue, "text.bubble")
            case .notFixed: return (.yellow, "exclamationmark.triangle")
            case .question: return (.orange, "questionmark.circle")
            }
        }()
        return Label {
            Text("\(Text("Claude reads it as ").foregroundStyle(.secondary))\(Text(analysis.verdict.label).fontWeight(.semibold))\(Text(": " + analysis.reason))")
                .fixedSize(horizontal: false, vertical: true)
        } icon: { Image(systemName: symbol).foregroundStyle(color) }
        .ax("Read of the thread: \(analysis.verdict.label)", value: analysis.reason)
    }

    @ViewBuilder private func actions(_ analysis: ReplyAnalysis?) -> some View {
        let problems = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : ReplyPayload.problems(draft)
        let canReply = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && problems.isEmpty
        TextField("Reply", text: $draft, axis: .vertical)
            .textFieldStyle(.roundedBorder).lineLimit(1...8)
            .onChange(of: draft) { if draft != session.replyDraft(thread.id) { session.setReplyDraft(thread.id, draft) } }
            .ax("Reply text", value: draft)
        if !problems.isEmpty {
            Label("Reword before sending: \(problems.joined(separator: ", ")).", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 8) {
            Text("Draft reply, edit before you send").foregroundStyle(.secondary).font(.callout)
            Spacer(minLength: 8)
            Button("Keep open") { Task { await session.perform(.keepOpen, root: thread.id) } }.disabled(session.posting)
                .help("Leaves the thread as it is until there is a newer reply.")
            Button("Resolve") { model.overlay = .thread(.resolve, thread.id) }.disabled(session.posting)
                .help("Marks the thread resolved on Bitbucket, after a confirm.")
            Button("Reply") { model.overlay = .thread(.reply, thread.id) }.disabled(!canReply || session.posting)
            Button("Reply and resolve") { model.overlay = .thread(.replyAndResolve, thread.id) }
                .buttonStyle(.borderedProminent).disabled(!canReply || session.posting)
        }
    }

    /// "5m ago" from Bitbucket's ISO time.
    static func when(_ iso: String?) -> String? {
        guard let iso else { return nil }
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = plain.date(from: iso) ?? fractional.date(from: iso) else { return nil }
        return ago(Date().timeIntervalSince(date))
    }
}
