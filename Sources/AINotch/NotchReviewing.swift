import Combine
import ReviewCore
import SwiftUI

// Review in the notch: the reviews that are running, as their own "Reviewing" section under the queue (running
// work, not something that needs you), and a "Review 6/18" chip on the closed strip. A row opens the dashboard on
// Work > Pull requests with that pull request selected; its chevron lists the reviewer agents. The progress is the
// dashboard's own (ReviewProgressCenter), kept read here while a review runs so the closed strip stays current.

@MainActor
final class NotchReviewRuns: ObservableObject {
    struct Run: Identifiable, Equatable {
        /// The pull request's id in the dashboard's list; nil when it is not listed (no click through).
        var prID: String?
        var key: String
        var title: String
        var record: ReviewRecord
        var folder: URL
        var id: String { key }
    }

    static let shared = NotchReviewRuns()
    @Published private(set) var runs: [Run] = []
    private var held: Set<String> = []
    private var bag: Set<AnyCancellable> = []
    private weak var reviews: ReviewStore?

    /// Follows the review store's ledger and lists; a fixture preview shows made-up runs instead.
    func attach(_ reviews: ReviewStore) {
        guard self.reviews == nil else { return }
        self.reviews = reviews
        if NotchFixture.hasReview { setRuns(Self.fixtureRuns()); return }
        Publishers.CombineLatest3(reviews.autoReview.$ledger, reviews.$toReview, reviews.$mine)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _ in self?.recompute() }
            .store(in: &bag)
        recompute()
    }

    private func recompute() {
        guard let reviews else { return }
        let ledger = reviews.autoReview.ledger
        let listed = reviews.toReview + reviews.mine + PRReviewStore.branchPRs(in: ledger)
        var next: [Run] = []
        for record in ledger.records.values where record.phase == .reviewing {
            guard let ref = PullRequestRef(key: record.key) else { continue }
            let pr = listed.first { $0.ref.key == record.key }
            let name = ref.id > 0 ? "\(ref.repo) #\(ref.id)" : ref.repo
            next.append(Run(prID: pr?.id, key: record.key, title: pr.map { "\(name) \u{00B7} \($0.title)" } ?? name, record: record,
                            folder: PRReviewStore.folder(ref, head: record.head)))
        }
        next.sort { ($0.record.startedAt ?? $0.record.queuedAt) < ($1.record.startedAt ?? $1.record.queuedAt) }
        setRuns(next)
    }

    private func setRuns(_ next: [Run]) {
        if next != runs { runs = next }
        let center = ReviewProgressCenter.shared
        let keys = Set(next.map(\.key))
        for run in next where !held.contains(run.key) {
            guard let title = ReviewProgressCenter.title(run.record) else { continue }
            center.retain(key: run.key, folder: run.folder, kind: ReviewProgressCenter.kind(run.record), title: title,
                          since: run.record.startedAt ?? run.record.queuedAt)
            held.insert(run.key)
        }
        for key in held.subtracting(keys) { center.release(key: key); held.remove(key) }
    }

    /// The closed strip's chip: one review shows its reviewers done of all, several show their count.
    var chip: String? {
        guard let first = runs.first else { return nil }
        if runs.count > 1 { return "\(runs.count) reviews" }
        return "Review " + (ReviewProgressCenter.shared.progress[first.key]?.shortCount ?? "\u{2026}")
    }

    // MARK: Fixture (dev only)

    /// `--preview --notch-state open-reviewing`: one running review on made-up files in a temp folder.
    private static func fixtureRuns() -> [Run] {
        let ref = PullRequestRef(workspace: "acme", repo: "web-app", id: 118)
        let now = Date().timeIntervalSince1970
        var record = ReviewRecord(key: ref.key, head: "a1b2c3d4e5f6", phase: .reviewing, auto: true, queuedAt: now - 500)
        record.startedAt = now - 480
        let temp = FileManager.default.temporaryDirectory
        let folder = temp.appendingPathComponent("ai-notch-notch-review", isDirectory: true)
        if let scenario = ReviewLiveFixture.named("many") {
            let transcript = ReviewLiveFixture.write(scenario, folder: folder, transcriptDir: temp.appendingPathComponent("ai-notch-notch-review-live", isDirectory: true), now: now).path
            if let sessions = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_SESSIONS"], !sessions.isEmpty {
                try? FileManager.default.createDirectory(atPath: sessions, withIntermediateDirectories: true)
                let data = ReviewProgressFixture.sessionJSON(title: ReviewProgressCenter.title(record) ?? "", startedAt: now - 480, updatedAt: now, tool: "Read", agentsRunning: 3, transcript: transcript)
                try? data.write(to: URL(fileURLWithPath: sessions).appendingPathComponent("preview-review.json"))
            }
        }
        return [Run(prID: ref.key, key: ref.key, title: "web-app #118 \u{00B7} Add retry to the sync job", record: record, folder: folder)]
    }
}

/// The opened notch's "Reviewing" section.
struct NotchReviewingSection: View {
    @ObservedObject var runs = NotchReviewRuns.shared
    @ObservedObject var center = ReviewProgressCenter.shared
    var open: (NotchReviewRuns.Run) -> Void
    @State private var collapsed: Set<String> = []

    var body: some View {
        if !runs.runs.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Reviewing \u{00B7} \(runs.runs.count)").font(Typo.label(.semibold)).foregroundStyle(Palette.ink3).padding(.top, 14).padding(.bottom, 2)
                ForEach(runs.runs) { run in
                    row(run, progress: center.progress[run.key])
                }
            }
            .onAppear { if NotchFixture.name == "open-reviewing-collapsed" { collapsed = Set(runs.runs.map(\.key)) } }
        }
    }

    private func isOpen(_ run: NotchReviewRuns.Run) -> Bool { !collapsed.contains(run.key) }

    private func row(_ run: NotchReviewRuns.Run, progress: ReviewProgress?) -> some View {
        let expanded = isOpen(run)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button { open(run) } label: {
                    HStack(spacing: 10) {
                        Spinner(color: Palette.claudeNS, size: 14)
                        Text(run.title).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                        Spacer(minLength: 8)
                        badge(run, progress: progress)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(run.prID == nil)
                .help(run.prID == nil ? "This pull request is not in the list" : "Open Pull requests in the dashboard on this pull request")
                Button { withAnimation(.dashSnappy) { if expanded { collapsed.insert(run.key) } else { collapsed.remove(run.key) } } } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(.plain).foregroundStyle(Palette.ink3)
                .help("The reviewer agents")
                .accessibilityLabel(expanded ? "Hide reviewers" : "Show reviewers")
            }
            if expanded { agents(run, progress: progress) }
        }
        .padding(.vertical, 4).padding(.horizontal, 2)
    }

    /// "Reviewing · 8m · 2/33", the dashboard row's own badge.
    private func badge(_ run: NotchReviewRuns.Run, progress: ReviewProgress?) -> some View {
        let started = run.record.startedAt ?? run.record.queuedAt
        return TimelineView(.periodic(from: .now, by: 30)) { context in
            let minutes = max(0, Int((context.date.timeIntervalSince1970 - started) / 60))
            Text("Reviewing \u{00B7} \(minutes)m" + (progress?.shortCount.map { " \u{00B7} \($0)" } ?? ""))
                .font(Typo.label(.semibold, digits: true)).foregroundStyle(Palette.claude)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(Palette.claude.opacity(0.14)))
        }
    }

    @ViewBuilder private func agents(_ run: NotchReviewRuns.Run, progress: ReviewProgress?) -> some View {
        if let progress {
            VStack(alignment: .leading, spacing: 6) {
                Text(summary(progress)).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1)
                NotchAgentLanes(progress: progress, since: run.record.startedAt ?? run.record.queuedAt)
            }
            .padding(.leading, 24)
        } else {
            Text("Reading the run\u{2026}").font(Typo.body()).foregroundStyle(Palette.ink3).padding(.leading, 24)
        }
    }

    private func summary(_ p: ReviewProgress) -> String {
        var parts: [String] = []
        if p.reviewersTotal > 0 { parts.append("\(p.reviewersTotal) reviewers") }
        if p.filesTotal > 0 { parts.append("\(p.filesReported) of \(p.filesTotal) files checked") }
        let fix = p.liveFindings.blocking + p.liveFindings.shouldFix
        if fix > 0 { parts.append("\(fix) should fix") }
        return parts.isEmpty ? (p.current?.title ?? "Starting") : parts.joined(separator: " \u{00B7} ")
    }
}

/// The reviewers at work (the dashboard's own lane rows) and the finished ones as short lines.
struct NotchAgentLanes: View {
    var progress: ReviewProgress
    var since: Double
    @State private var width: Double = 0
    @State private var visible = true
    private static let most = 6

    var body: some View {
        TimelineView(LiveTick(paused: !visible)) { context in
            let now = context.date.timeIntervalSince1970
            if let board = ReviewLaneBoard.make(progress, now: now) {
                VStack(spacing: 3) {
                    ForEach(board.lanes.prefix(Self.most)) { lane in
                        LaneRow(lane: lane, now: now, width: width, paths: board.paths, grey: false, still: Motion.reduce, compact: true)
                    }
                    ForEach(Array(board.done.prefix(Self.most).enumerated()), id: \.offset) { _, item in
                        let tone = item.failed ? Palette.failed : item.findings == 0 ? Palette.done : Palette.waiting
                        HStack(spacing: 8) {
                            Circle().fill(tone).frame(width: 6, height: 6)
                            Text(item.title).font(Typo.label(.semibold)).foregroundStyle(Palette.ink2)
                            Text("Done \u{00B7} " + item.result).font(Typo.label()).foregroundStyle(tone)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 2)
                    }
                    if board.lanes.count > Self.most {
                        Text("+\(board.lanes.count - Self.most) more at work").font(Typo.label()).foregroundStyle(Palette.ink3)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
                    }
                }
                .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { width = $0 }
            } else {
                Text(progress.nowLine(elapsed: Date().timeIntervalSince1970 - since)).font(Typo.label()).foregroundStyle(Palette.ink2).lineLimit(2)
            }
        }
        .background(WindowVisibilityReader(visible: $visible))
    }
}
