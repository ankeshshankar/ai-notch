import AppKit
import ReviewCore
import SwiftUI

/// Hand-off of my own pull request to the coding chat: reads the comments of other people (read only),
/// writes `<repo>-<pr>-fix.md` beside the review folders and puts one line that points at it on the
/// pasteboard. Nothing is posted anywhere.
@MainActor
final class PRHandoff: ObservableObject {
    let ref: PullRequestRef
    @Published private(set) var others = HandoffOthers()
    @Published private(set) var loaded = false
    /// The last read of Bitbucket failed: `others` is what the review saved (or what was read before).
    @Published private(set) var failed = false
    @Published private(set) var loading = false
    @Published private(set) var notice: String?
    /// The notice says the copy did not (fully) happen: drawn in a warning colour.
    @Published private(set) var noticeFailed = false
    var me: () -> String? = { nil }

    /// The line goes here; a check replaces it so it never touches the real pasteboard.
    nonisolated(unsafe) static var writePasteboard: (String) -> Void = { line in
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(line, forType: .string)
    }

    init(ref: PullRequestRef) { self.ref = ref }

    static func fileURL(_ ref: PullRequestRef) -> URL {
        PRReviewStore.baseURL.appendingPathComponent(ReviewHandoff.fileName(repo: ref.repo, number: ref.id))
    }

    /// The comments of others now (a read only GET); on a failure what the review saved in `others.json`, else what is held.
    private func read(fallback folder: URL?) async -> (others: HandoffOthers, failed: Bool) {
        // A branch review has no pull request, so nothing to read and nothing failed.
        guard ref.id > 0 else { return (HandoffOthers(), false) }
        if let raw = await PRReviewAPI.rawComments(ref) { return (HandoffComments.others(raw, me: me()), false) }
        if let folder, let data = try? Data(contentsOf: folder.appendingPathComponent("others.json")), let saved = HandoffComments.fromOthersFile(data) { return (saved, true) }
        return (loaded ? others : HandoffOthers(), true)
    }

    /// Reads when the pull request is opened and on Refresh.
    func load(folder: URL?) {
        guard !loading else { return }
        loading = true
        Task { @MainActor in
            defer { loading = false }
            let result = await read(fallback: folder)
            others = result.others
            failed = result.failed
            loaded = true
        }
    }

    /// Reads the comments again, writes the file, copies the line. `input` is built from what was read.
    func copy(folder: URL?, input: @escaping (HandoffOthers, Bool) -> HandoffInput) {
        guard !loading else { return }
        loading = true
        notice = nil
        noticeFailed = false
        Task { @MainActor in
            defer { loading = false }
            let result = await read(fallback: folder)
            others = result.others
            failed = result.failed
            loaded = true
            let content = input(result.others, result.failed)
            let url = Self.fileURL(ref)
            do {
                try FileManager.default.createDirectory(at: PRReviewStore.baseURL, withIntermediateDirectories: true)
                try Data(ReviewHandoff.markdown(content).utf8).write(to: url, options: .atomic)
            } catch {
                notice = "Not copied: the file could not be written"
                noticeFailed = true
                return
            }
            Self.writePasteboard(ReviewHandoff.prompt(path: url.path))
            noticeFailed = result.failed && ref.id > 0
            notice = ReviewHandoff.notice(findings: ReviewHandoff.findings(content.cards).count, comments: content.others.open.count, refreshFailed: result.failed && ref.id > 0)
        }
    }

    /// Copy for the open pull request (the button and ⌘⇧C): the findings not done and the open comments of others.
    func copy(pr: PullRequest, store: PRReviewStore, session: PRChatSession?) {
        copy(folder: store.record(for: pr).flatMap { store.folder(for: $0.record) }) { others, failed in
            PRHandoff.input(pr: pr, store: store, session: session, others: others, failed: failed)
        }
    }

    /// What the file is built from, for the open pull request.
    static func input(pr: PullRequest, store: PRReviewStore, session: PRChatSession?, others: HandoffOthers, failed: Bool) -> HandoffInput {
        let found = store.record(for: pr)?.record
        let reviewed = found?.phase == .done ? found : nil
        var report: String?
        if let reviewed, let folder = store.folder(for: reviewed) {
            report = ["review.md", "report.md"].map { folder.appendingPathComponent($0) }.first { FileManager.default.fileExists(atPath: $0.path) }?.path
        }
        return HandoffInput(repo: pr.ref.repo, number: pr.ref.id, title: pr.title, source: pr.source, target: pr.destination,
                            reviewedHead: reviewed?.head, currentHead: pr.head, cards: reviewed == nil ? [] : session?.cards ?? [],
                            others: others, refreshFailed: failed && pr.ref.id > 0, reportPath: report)
    }
}

/// The "Copy for chat" button and its notice.
struct PRCopyForChat: View {
    @ObservedObject var handoff: PRHandoff
    @ObservedObject var store: PRReviewStore
    var pr: PullRequest
    var session: PRChatSession?
    /// The cards on screen (for the enabled rule; a session is not observed here).
    var cards: [SuggestedComment]

    var body: some View {
        let enabled = ReviewHandoff.canCopy(cards: cards, others: handoff.others) && !handoff.loading
        HStack(spacing: 8) {
            Button(handoff.loading ? "Copying\u{2026}" : "Copy for chat", systemImage: "doc.on.clipboard") { copy() }
                .disabled(!enabled)
                .help("Writes the findings still to fix and the open comments of others to one file, and copies one line that points at it. Paste it in the chat where you build this. \u{2318}\u{21E7}C")
            if let notice = handoff.notice {
                Text(notice).foregroundStyle(handoff.noticeFailed ? Color.yellow : Color.green).lineLimit(2)
            }
        }
    }

    func copy() {
        handoff.copy(pr: pr, store: store, session: session)
    }
}

/// "Comments from others": a compact read only list; nothing is posted, resolved or approved from it.
struct PROthersSection: View {
    @ObservedObject var handoff: PRHandoff
    var folder: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Comments from others").font(.headline)
                if handoff.loaded && !handoff.others.open.isEmpty { Text("\(handoff.others.open.count) open").foregroundStyle(.secondary) }
                InfoMark(text: "Open comments on this pull request from other people and bots, with their replies. They go into the file Copy for chat writes. View only: nothing is posted or resolved from here.")
                Spacer(minLength: 0)
                Button(handoff.loading ? "Reading\u{2026}" : "Refresh", systemImage: "arrow.clockwise") { handoff.load(folder: folder) }
                    .disabled(handoff.loading)
            }
            if handoff.failed {
                Label("Comments could not be read from Bitbucket: showing what the review saved.", systemImage: "exclamationmark.triangle").foregroundStyle(.yellow)
            }
            Divider()
            if !handoff.loaded {
                Text("Reading\u{2026}").foregroundStyle(.secondary)
            } else if handoff.others.open.isEmpty {
                Text("No open comments from others").foregroundStyle(.secondary)
            } else {
                ForEach(handoff.others.open) { comment in PROtherRow(comment: comment); Divider() }
            }
        }
    }
}

private struct PROtherRow: View {
    var comment: HandoffComment

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label(comment.author + (comment.isBot ? " (bot)" : ""), systemImage: comment.isBot ? "gearshape" : "person.crop.circle")
                .frame(width: 190, alignment: .leading).lineLimit(1)
            VStack(alignment: .leading, spacing: 2) {
                Text(comment.text).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Text(comment.location).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(comment.replies.isEmpty ? "no replies" : "\(comment.replies.count) repl\(comment.replies.count == 1 ? "y" : "ies")").foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .ax("\(comment.author)\(comment.isBot ? ", bot" : ""), \(comment.location)", value: comment.text)
    }
}

/// An own pull request with no finished review: the comments of others and the copy, in the status page's place.
struct PROwnOthersPanel: View {
    @ObservedObject var handoff: PRHandoff
    @ObservedObject var store: PRReviewStore
    var pr: PullRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(spacing: 8) {
                PRCopyForChat(handoff: handoff, store: store, pr: pr, session: nil, cards: [])
                Spacer(minLength: 0)
            }
            ScrollView { PROthersSection(handoff: handoff, folder: store.record(for: pr).flatMap { store.folder(for: $0.record) }).padding(.bottom, 4) }
                .frame(maxHeight: 240)
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
        .onAppear { handoff.load(folder: store.record(for: pr).flatMap { store.folder(for: $0.record) }) }
    }
}
