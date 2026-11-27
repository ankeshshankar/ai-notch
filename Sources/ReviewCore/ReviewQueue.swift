import Foundation

// What the review queue does when a new commit lands while a review of the same pull request is waiting or running.
// Pure rules: the store (PRReview.swift) only applies them.
//
//   1. A review decides full or follow-up when its turn comes (`ReviewPolicy.plan` at start, with the ancestry of the bases).
//   2. One waiting review per pull request: a newer head replaces the waiting older one and keeps its manual / full / own intent.
//   3. A newer head while a full review of the same pull request runs: an early run is stopped for it, a run that is
//      further along (or whose progress is unknown) finishes first, and the new head follows it up.
//   4. The window says what is really going on (`PRQueueView`).

/// A review that waits its turn.
public struct WaitingReview: Equatable, Sendable {
    public var key: String
    public var head: String
    /// Queued by the poll (false: asked for by hand).
    public var auto: Bool
    /// Asked to be a whole review ("Re-review in full"): stays full.
    public var full: Bool
    /// A review of my own pull request, for me only.
    public var own: Bool

    public init(key: String, head: String, auto: Bool, full: Bool = false, own: Bool = false) {
        self.key = key; self.head = head; self.auto = auto; self.full = full; self.own = own
    }
}

/// How far a running full review is.
public enum RunStage: Equatable, Sendable {
    /// Before the reviewers, or fewer than half of their reports are in: little is lost by starting over.
    case early
    /// Half or more of the reports are in, or the final check is running or done.
    case farAlong
    /// Nothing is known (no folder, a follow-up run): treated as far along, never stopped on a guess.
    case unknown
}

public enum RunningDecision: Equatable, Sendable {
    /// Let it finish; the new head waits and follows it up.
    case letFinish
    /// Stop it: the new head starts over (a full review, nothing having finished).
    case stopForNewHead
}

public enum ReviewQueueRules {
    /// Stopped for a new commit while fewer than this share of the reviewers' reports are in (strictly fewer).
    public static let earlyShare = 0.5

    /// How far a run is, from its progress (`ReviewProgress.read` of the run's folder; nil when it could not be read).
    public static func stage(of progress: ReviewProgress?) -> RunStage {
        guard let progress, progress.kind == .full else { return .unknown }
        // The final check wrote its files, or is the step now: too late.
        if progress.checked || progress.gateWritten { return .farAlong }
        guard let step = progress.current?.id else { return .farAlong }
        if progress.reviewersTotal == 0 { return step == "reading" || step == "listing" ? .early : .unknown }
        if step == "final" || step == "result" { return .farAlong }
        return Double(progress.reviewersDone) < earlyShare * Double(progress.reviewersTotal) ? .early : .farAlong
    }

    /// Rule 2: the one waiting review that stands for a pull request once a newer head is queued: the newer head, with
    /// every intent either of them carried (by hand, in full, for me only).
    public static func merged(old: WaitingReview, new: WaitingReview) -> WaitingReview {
        WaitingReview(key: new.key, head: new.head, auto: old.auto && new.auto, full: old.full || new.full, own: old.own || new.own)
    }

    /// Rule 3: what a new head does to the review of the same pull request that is running. Only a full review of a pull
    /// request I review is ever stopped: not a follow-up, my own work, a branch review or a draft's.
    public static func decide(running: ReviewRecord, newHead: String, newIsOwn: Bool, newIsDraft: Bool, stage: RunStage) -> RunningDecision {
        guard running.phase == .reviewing, running.supersededBy == nil, !ReviewGate.sameCommit(running.head, newHead) else { return .letFinish }
        guard running.baseHead == nil, running.own != true, running.branch == nil, !newIsOwn, !newIsDraft else { return .letFinish }
        return stage == .early ? .stopForNewHead : .letFinish
    }

    /// A stopped run is not a failure and not an interruption: its record is cancelled, and `shouldResume` never takes it.
    public static func isSuperseded(_ record: ReviewRecord) -> Bool { record.supersededBy != nil }

    /// Rule 4, the one line the window shows over the live view of the older commit's run.
    public static func newCommitLine(newHead: String, restarts: Bool) -> String {
        let short = String(newHead.prefix(7))
        return restarts ? "New commit \(short) arrived. This review restarts on it."
                        : "New commit \(short) arrived. It is reviewed next, as a follow-up."
    }
}

/// What the window shows for a pull request whose newest commit has a review waiting.
public enum PRQueueView: Equatable, Sendable {
    /// Nothing special: the record of the newest commit says it all.
    case plain
    /// A review of an older commit of this pull request is running; the newest commit waits for it.
    case previousRunning(running: ReviewRecord, restarts: Bool)
    /// The newest commit waits behind the review of another pull request.
    case behind(ReviewRecord)

    public static func of(key: String, head: String?, ledger: ReviewLedger) -> PRQueueView {
        guard let head, let waiting = ledger.record(key, head: head), waiting.phase == .queued else { return .plain }
        let running = ledger.records.values.filter { $0.phase == .reviewing }
        let started: (ReviewRecord) -> Double = { $0.startedAt ?? $0.queuedAt }
        if let same = running.filter({ $0.key == key && !ReviewGate.sameCommit($0.head, head) }).max(by: { started($0) < started($1) }) {
            return .previousRunning(running: same, restarts: same.supersededBy != nil)
        }
        if let other = running.filter({ $0.key != key }).min(by: { started($0) < started($1) }) { return .behind(other) }
        return .plain
    }

    /// The sidebar row, the PRs panel and the header chip: plain words instead of "Queued" while the older commit runs.
    public var previousCommitText: String? {
        if case .previousRunning(_, let restarts) = self { return restarts ? "Restarting · new commit" : "Reviewing · previous commit" }
        return nil
    }

    /// The queued page's second line when it waits behind another pull request's review.
    public var behindText: String? {
        guard case .behind(let record) = self else { return nil }
        // "workspace/repo#12" is shown as "repo #12".
        let name = record.key.split(separator: "/", maxSplits: 1).last.map(String.init)?.replacingOccurrences(of: "#", with: " #") ?? record.key
        return "It waits for the review of \(name); one runs at a time."
    }
}
