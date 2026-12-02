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

    nonisolated static let quietChipPrefix = "Review quiet"

    /// The pull request a run belongs to, when it is listed.
    private func pullRequest(_ run: Run) -> PullRequest? {
        guard let reviews else { return nil }
        return (reviews.toReview + reviews.mine + PRReviewStore.branchPRs(in: reviews.autoReview.ledger)).first { $0.ref.key == run.key }
    }

    /// "Stop review" on a silent run: the run is stopped, whatever commit it is on.
    func stop(_ run: Run) {
        guard let pr = pullRequest(run) else { return }
        reviews?.autoReview.stopRunning(pr)
    }

    /// "Restart review": offered only while the listed head is the run's own commit.
    func canRestart(_ run: Run) -> Bool { NotchFixture.hasReview || pullRequest(run)?.head == run.record.head }

    func restart(_ run: Run) {
        guard let pr = pullRequest(run), pr.head == run.record.head else { return }
        reviews?.autoReview.restart(pr)
    }

    /// The closed strip's chip: one review shows its reviewers done of all, several show their count.
    var chip: String? {
        guard let first = runs.first else { return nil }
        let center = ReviewProgressCenter.shared
        // Any run silent for ten minutes or more shows as one amber chip.
        let quiet = runs.compactMap { center.quietSeconds(of: $0.record) }.max()
        if let quiet { return "\(Self.quietChipPrefix) \(max(1, quiet / 60))m" }
        if runs.count > 1 { return "\(runs.count) reviews" }
        return "Review " + (ReviewProgressCenter.shared.progress[first.key]?.shortCount ?? "\u{2026}")
    }

    // MARK: Fixture (dev only)

    /// `--preview --notch-state open-reviewing`: one running review on made-up files in a temp folder.
    private static func fixtureRuns() -> [Run] {
        let ref = PullRequestRef(workspace: "acme", repo: "web-app", id: 118)
        let now = Date().timeIntervalSince1970
        let quiet = NotchFixture.name?.hasSuffix("-quiet") == true
        var record = ReviewRecord(key: ref.key, head: "a1b2c3d4e5f6", phase: .reviewing, auto: true, queuedAt: quiet ? now - 1700 : now - 500)
        record.startedAt = quiet ? now - 1680 : now - 480
        let temp = FileManager.default.temporaryDirectory
        let folder = temp.appendingPathComponent("ai-notch-notch-review", isDirectory: true)
        if let scenario = ReviewLiveFixture.named(quiet ? "quiet12" : "many") {
            let transcript = ReviewLiveFixture.write(scenario, folder: folder, transcriptDir: temp.appendingPathComponent("ai-notch-notch-review-live", isDirectory: true), now: now).path
            if let sessions = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_SESSIONS"], !sessions.isEmpty {
                try? FileManager.default.createDirectory(atPath: sessions, withIntermediateDirectories: true)
                let data = ReviewProgressFixture.sessionJSON(title: ReviewProgressCenter.title(record) ?? "", startedAt: now - 480, updatedAt: quiet ? now - 720 : now, tool: "Read", agentsRunning: 3, transcript: transcript)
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
            // A plain 30 s schedule (no animation): a silent run's minutes keep counting while nothing else changes.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: 4) {
                    Text("Reviewing \u{00B7} \(runs.runs.count)").font(Typo.label(.semibold)).foregroundStyle(Palette.ink3).padding(.top, 14).padding(.bottom, 2)
                    ForEach(runs.runs) { run in
                        row(run, progress: center.progress[run.key], quiet: center.quietSeconds(of: run.record, now: context.date.timeIntervalSince1970))
                    }
                }
            }
            .onAppear { if NotchFixture.name == "open-reviewing-collapsed" || NotchFixture.name?.hasSuffix("reviewing-folded") == true { collapsed = Set(runs.runs.map(\.key)) } }
        }
    }

    private func isOpen(_ run: NotchReviewRuns.Run) -> Bool { !collapsed.contains(run.key) }

    private func row(_ run: NotchReviewRuns.Run, progress: ReviewProgress?, quiet: Int?) -> some View {
        let expanded = isOpen(run)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button { open(run) } label: {
                    HStack(spacing: 10) {
                        if quiet != nil {
                            Image(systemName: "pause.circle.fill").font(.system(size: 14)).foregroundStyle(Palette.waiting).frame(width: 14, height: 14).decorative()
                        } else {
                            Spinner(color: Palette.claudeNS, size: 14)
                        }
                        Text(run.title).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                        Spacer(minLength: 8)
                        badge(run, progress: progress, quiet: quiet)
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
            if let quiet { quietLine(run, seconds: quiet, step: progress?.current?.title ?? "Review") }
            if expanded { agents(run, progress: progress) }
        }
        .padding(.vertical, 4).padding(.horizontal, 2)
    }

    /// "Reviewing · 8m · 2/33", the dashboard row's own badge.
    private func badge(_ run: NotchReviewRuns.Run, progress: ReviewProgress?, quiet: Int?) -> some View {
        if let quiet {
            return AnyView(Text("Quiet \u{00B7} \(max(1, quiet / 60))m")
                .font(Typo.label(.semibold, digits: true)).foregroundStyle(Palette.waiting)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(Palette.waiting.opacity(0.14))))
        }
        let started = run.record.startedAt ?? run.record.queuedAt
        return AnyView(TimelineView(.periodic(from: .now, by: 30)) { context in
            let minutes = max(0, Int((context.date.timeIntervalSince1970 - started) / 60))
            Text("Reviewing \u{00B7} \(minutes)m" + (progress?.shortCount.map { " \u{00B7} \($0)" } ?? ""))
                .font(Typo.label(.semibold, digits: true)).foregroundStyle(Palette.claude)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(Palette.claude.opacity(0.14)))
        })
    }

    /// The silent run's amber line with its two buttons (plain clicks, no key).
    private func quietLine(_ run: NotchReviewRuns.Run, seconds: Int, step: String) -> some View {
        let long = Double(seconds) >= ReviewNotice.longAfter
        let span = seconds >= 3600 ? "\(seconds / 3600)h \(seconds % 3600 / 60)m" : "\(max(1, seconds / 60)) min"
        return HStack(spacing: 8) {
            Text((long ? "Looks stuck \u{00B7} no activity for " : "No activity for ") + span + " \u{00B7} last step: \(step)")
                .font(Typo.body()).foregroundStyle(Palette.waiting).lineLimit(1)
            InfoMark(text: "Nothing was written for this long. A very large pull request can be slow, so this is a heads-up, not an error. Stop ends the run. Restart stops it and reviews the same commit again; the stopped run's reviewer reports are not reused. Nothing restarts by itself.")
            Spacer(minLength: 6)
            Button("Stop") { runs.stop(run) }.buttonStyle(.bordered).controlSize(.small).focusable(false)
            if runs.canRestart(run) { Button("Restart") { runs.restart(run) }.buttonStyle(.borderedProminent).controlSize(.small).tint(Palette.waiting).focusable(false) }
        }
        .padding(.leading, 24)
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
