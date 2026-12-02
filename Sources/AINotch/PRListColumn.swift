import ReviewCore
import SwiftUI

// The middle column of Work > Pull requests (prs-*.png): the pull requests grouped by review state, as a
// native List with sections. State words come from ReviewStateVocabulary; nothing is drawn as a pill or card.

/// The groups of the list, in order. A pull request is in exactly one.
enum PRListGroup: String, CaseIterable, Identifiable {
    case pinned, needsDecision, reviewing, failed, notReviewed, mine, branches
    var id: String { rawValue }

    var title: String {
        switch self {
        case .pinned: "Pinned"
        case .needsDecision: "Needs your decision"
        case .reviewing: "Reviewing and queued"
        case .failed: "Failed or cancelled"
        case .notReviewed: "Not reviewed"
        case .mine: "Mine"
        case .branches: "Branches"
        }
    }

    /// The group of one review state (not for pinned, mine or branches, which come from the list itself).
    static func of(_ kind: ReviewStateLine.Kind) -> PRListGroup {
        switch kind {
        case .ready, .needsLook, .notReady, .reviewed: .needsDecision
        case .queued, .reviewing: .reviewing
        case .failed, .cancelled: .failed
        case .notReviewed: .notReviewed
        }
    }

    /// The groups with their rows, in order, empty ones left out. `state` reads a pull request's review state.
    static func build(prs: [PullRequest], mine: [PullRequest], branches: [PullRequest], pinned: Set<String>, state: (PullRequest) -> ReviewStateLine.Kind) -> [(group: PRListGroup, rows: [PullRequest])] {
        var out: [(PRListGroup, [PullRequest])] = []
        out.append((.pinned, (prs + mine).filter { pinned.contains($0.id) }))
        let rest = prs.filter { !pinned.contains($0.id) }
        for group in [PRListGroup.needsDecision, .reviewing, .failed, .notReviewed] {
            out.append((group, rest.filter { of(state($0)) == group }))
        }
        out.append((.mine, mine.filter { !pinned.contains($0.id) }))
        out.append((.branches, branches))
        return out.filter { !$0.1.isEmpty }.map { (group: $0.0, rows: $0.1) }
    }
}

struct PRListColumn: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    @ObservedObject var list: PRListSource
    var query: String
    @ObservedObject private var progress = ReviewProgressCenter.shared
    /// Moves every 30 s so a silent review's "quiet 12m" keeps counting while nothing else changes.
    @State private var now = Date().timeIntervalSince1970

    private func line(_ pr: PullRequest) -> ReviewStateLine {
        let found = store.record(for: pr)
        let base = ReviewStateVocabulary.line(record: found?.record, outdated: found?.outdated ?? false, own: pr.role == .mine)
        if base.kind == .reviewing, let seconds = progress.quietSeconds(of: found?.record, now: now) {
            return ReviewStateLine(kind: .reviewing, word: "Reviewing", detail: "quiet \(ReviewProgress.short(Double(seconds)))", symbol: "pause.circle.fill", status: .warn)
        }
        return base
    }

    private func matches(_ pr: PullRequest) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return true }
        return "\(pr.title) \(pr.ref.repo) \(pr.ref.id) \(pr.source ?? "") \(pr.author.name)".localizedCaseInsensitiveContains(text)
    }

    private var groups: [(group: PRListGroup, rows: [PullRequest])] {
        PRListGroup.build(prs: list.prs.filter(matches), mine: list.mine.filter(matches), branches: list.branches.filter(matches),
                          pinned: Set((list.prs + list.mine).map(\.id).filter { model.memory.isPinned($0) }), state: { line($0).kind })
    }

    var body: some View {
        let shown = groups
        let count = shown.reduce(0) { $0 + $1.rows.count }
        Group {
            if list.all.isEmpty {
                ContentUnavailableView {
                    Label("No pull requests to review", systemImage: "arrow.triangle.pull")
                } description: {
                    Text("Pull requests that ask for you show up here. You can also review a branch on this Mac.")
                } actions: {
                    Button("Review a branch\u{2026}") { startBranchReview() }
                }
            } else {
                List(selection: Binding(get: { model.overlay == .branch ? nil : model.selected }, set: { if let id = $0 { model.select(id) } })) {
                    ForEach(shown, id: \.group) { entry in
                        Section {
                            ForEach(entry.rows) { pr in
                                PRListRow(pr: pr, store: store, line: line(pr), pinned: model.memory.isPinned(pr.id), pinnable: entry.group != .branches)
                                    .tag(Optional(pr.id))
                                    .contextMenu {
                                        if entry.group != .branches { Button(model.memory.isPinned(pr.id) ? "Unpin" : "Pin") { model.togglePin(pr.id) } }
                                        if let url = pr.url { Button("Open on Bitbucket") { SafeLink.open(url, for: .bitbucket) } }
                                        if let url = pr.url { Button("Copy link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.absoluteString, forType: .string) } }
                                    }
                            }
                        } header: {
                            Text("\(entry.group.title) \u{00B7} \(entry.rows.count)")
                        }
                    }
                    if query.isEmpty {
                        Section {
                            Button { startBranchReview() } label: { Label("Review a branch\u{2026}", systemImage: "arrow.triangle.branch") }.buttonStyle(.link)
                            PRReviewLessonsButton(model: model)
                        }
                    } else if shown.isEmpty {
                        Text("No pull request matches \u{201C}\(query)\u{201D}.").foregroundStyle(.secondary)
                    }
                }
                .listStyle(.inset)
                .safeAreaInset(edge: .bottom, spacing: 0) { footer(count: count) }
            }
        }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { now = $0.timeIntervalSince1970 }
    }

    private func footer(count: Int) -> some View {
        HStack {
            Text(query.isEmpty ? "\(count) listed" : "\(count) of \(list.all.count)").num()
            Spacer()
            if let state = model.refresh { PRListUpdated(state: state) }
        }
        .font(.caption).foregroundStyle(.secondary)
        .padding(.horizontal, 16).padding(.vertical, 8).background(.bar)
    }
}

/// "Updated 12 s ago", counting without a per-frame redraw.
private struct PRListUpdated: View {
    @ObservedObject var state: PRRefreshState
    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince1970 - state.updatedAt))
            Text(state.updatedAt <= 0 ? "Not read yet" : seconds < 60 ? "Updated \(seconds) s ago" : "Updated \(seconds / 60) min ago").num()
        }
    }
}

struct PRListRow: View {
    var pr: PullRequest
    @ObservedObject var store: PRReviewStore
    var line: ReviewStateLine
    var pinned: Bool
    var pinnable: Bool

    var body: some View {
        let reviewers = ReviewerSummary(pr.reviewerRows)
        let replies = store.unseenReplies[pr.ref.key] ?? 0
        let pipeline = PRListRow.pipeline(pr)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(pr.ref.id > 0 ? "\(pr.ref.repo) #\(pr.ref.id)" : "\(pr.ref.repo) \u{00B7} \(pr.source ?? "")").font(.caption).foregroundStyle(.secondary).num()
                Spacer(minLength: 4)
                if pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary).help("Pinned") }
            }
            Text(pr.title).lineLimit(2)
            ReviewStateLabel(line: line).font(.subheadline)
            HStack(spacing: 10) {
                if pr.ref.id > 0, let pipeline { StatusLabel(pipeline.0, pipeline.1).foregroundStyle(.secondary) }
                if replies > 0 { Label("\(replies) new repl\(replies == 1 ? "y" : "ies")", systemImage: "arrowshape.turn.up.left") }
                if reviewers.hasChanges {
                    Label("Changes asked", systemImage: "xmark.circle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.red)
                } else if reviewers.approved > 0 {
                    Label("\(reviewers.approved) approved", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                }
            }
            .font(.caption)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    /// The pipeline as a status and a phrase, nil when there is none to show.
    static func pipeline(_ pr: PullRequest) -> (DashStatus, String)? {
        guard let state = pr.build?.state else { return (.idle, "No pipeline") }
        switch state {
        case .succeeded: return (.ok, "Pipeline passed")
        case .failed: return (.bad, "Pipeline failed")
        case .canceled: return (.idle, "Pipeline stopped")
        case .queued, .running, .paused: return (.run, "Pipeline running")
        }
    }
}
