import Foundation
import NotchCore

// The numbers the notch, the sidebar and every pane show about my work, from one function. A view never counts for
// itself: it reads `WorkCounts`, so two places cannot disagree. Plain values in, plain values out.

/// What a pull request's or a run's tests say. `unknown` (no result, or not read yet) is never taken as passed.
public enum WorkTests: String, Equatable, Sendable { case passed, failed, running, stopped, unknown }

/// My own answer on a pull request I review.
public enum WorkAnswer: String, Equatable, Sendable { case none, approved, changesRequested }

public struct WorkPullRequest: Equatable, Sendable, Identifiable {
    public var id: String
    /// "workspace/repo".
    public var repo: String
    public var number: Int
    public var branch: String?
    public var title: String
    /// I wrote it; else I am one of its reviewers.
    public var mine: Bool
    public var isDraft: Bool
    public var tests: WorkTests
    /// The run behind `tests`, when known: the same id as `WorkRun.id`.
    public var testRun: String?
    /// Names this result: the same while it is the same failure, another one when the tests fail again.
    public var testKey: String?
    /// When the tests failed, by Bitbucket's own mark on the commit; nil when it did not say.
    public var testsFailedAt: Double?
    public var answer: WorkAnswer
    /// Someone asked me to change it (mine only).
    public var changesAsked: Bool
    /// Approved, green and mergeable (mine only): the next move is mine.
    public var readyToMerge: Bool
    public var openedAt: Double?
    public var updatedAt: Double

    public init(id: String, repo: String, number: Int, branch: String? = nil, title: String = "", mine: Bool, isDraft: Bool = false, tests: WorkTests,
                testRun: String? = nil, testKey: String? = nil, testsFailedAt: Double? = nil, answer: WorkAnswer = .none, changesAsked: Bool = false, readyToMerge: Bool = false, openedAt: Double?, updatedAt: Double) {
        self.id = id; self.repo = repo; self.number = number; self.branch = branch; self.title = title; self.mine = mine; self.isDraft = isDraft
        self.tests = tests; self.testRun = testRun; self.testKey = testKey; self.testsFailedAt = testsFailedAt; self.answer = answer; self.changesAsked = changesAsked; self.readyToMerge = readyToMerge
        self.openedAt = openedAt; self.updatedAt = updatedAt
    }

    /// When it was opened; its last update when Bitbucket did not say (it is at least that old).
    var ageFrom: Double { openedAt ?? updatedAt }
}

/// One pipeline run or app build.
public struct WorkRun: Equatable, Sendable, Identifiable {
    public var id: String
    public var repo: String
    public var title: String
    /// Started by me.
    public var mine: Bool
    /// Runs that replace each other share a lane (the same branch and pipeline, or the same app build profile).
    public var lane: String
    public var branch: String?
    public var pullRequest: Int?
    public var state: WorkTests
    public var kind: WorkCounts.Failure.Kind
    public var startedAt: Double
    public var finishedAt: Double?
    /// The pipeline run that started this one (an app build started by a pipeline): its failure is the same failure.
    public var startedBy: [String]

    public init(id: String, repo: String, title: String, mine: Bool, lane: String, branch: String? = nil, pullRequest: Int? = nil, state: WorkTests, kind: WorkCounts.Failure.Kind = .tests,
                startedAt: Double, finishedAt: Double? = nil, startedBy: [String] = []) {
        self.id = id; self.repo = repo; self.title = title; self.mine = mine; self.lane = lane; self.branch = branch; self.pullRequest = pullRequest; self.state = state
        self.kind = kind; self.startedAt = startedAt; self.finishedAt = finishedAt; self.startedBy = startedBy
    }
}

public struct WorkIssue: Equatable, Sendable, Identifiable {
    public var id: String
    public var inProgress: Bool
    public var updatedAt: Double?
    public init(id: String, inProgress: Bool, updatedAt: Double?) { self.id = id; self.inProgress = inProgress; self.updatedAt = updatedAt }
}

/// One alert or incident open in production.
public struct WorkAlert: Equatable, Sendable, Identifiable {
    public var id: String
    public var startedAt: Double?
    public init(id: String, startedAt: Double?) { self.id = id; self.startedAt = startedAt }
}

/// The one rule for a snoozed production: for its length, what was open when it began does not ask for me. An alert that
/// opens during it does, and so does everything still open when it ends.
public struct WorkSnooze: Equatable, Sendable {
    public var from: Double
    public var until: Double
    /// The alerts open when it began; nil when nobody noted them, and then their start times decide.
    public var known: Set<String>?
    public init(from: Double, until: Double, known: Set<String>?) { self.from = from; self.until = until; self.known = known }

    /// Those of the open alerts that ask for me now.
    public static func asking(_ open: [WorkAlert], snooze: WorkSnooze?, now: Double) -> [WorkAlert] {
        guard let snooze, now < snooze.until else { return open }
        return open.filter { alert in
            // The same one, closed and opened again since, is a new one.
            if let at = alert.startedAt, at > snooze.from { return true }
            return snooze.known.map { !$0.contains(alert.id) } ?? false
        }
    }
}

/// Why a review request is not ready for me. In the order they are worth saying.
public enum NotReady: Equatable, Sendable {
    case draft, testsFailed, testsRunning, testsStopped, testsUnknown
    /// Opened this many days ago.
    case old(days: Int)

    public var text: String {
        switch self {
        case .draft: "draft"
        case .testsFailed: "tests failed"
        case .testsRunning: "tests running"
        case .testsStopped: "tests stopped"
        case .testsUnknown: "no test result"
        case .old(let days): "opened \(days) days ago"
        }
    }
}

/// The one rule for "ready to review".
public enum ReviewRule {
    public static let days: Double = 30

    /// Empty: ready. Nil: not a request at all (mine, or I have answered).
    public static func reasons(_ pr: WorkPullRequest, now: Double) -> [NotReady]? {
        guard !pr.mine, pr.answer == .none else { return nil }
        var out = [NotReady]()
        if pr.isDraft { out.append(.draft) }
        switch pr.tests {
        case .passed: break
        case .failed: out.append(.testsFailed)
        case .running: out.append(.testsRunning)
        case .stopped: out.append(.testsStopped)
        case .unknown: out.append(.testsUnknown)
        }
        let age = (now - pr.ageFrom) / 86_400
        if age >= days { out.append(.old(days: Int(age))) }
        return out
    }
}

public struct WorkCounts: Equatable, Sendable {
    public struct Failure: Equatable, Sendable, Identifiable {
        public enum Kind: String, Equatable, Sendable { case tests, deploy, build }
        /// The pull request's or the run's id.
        public var id: String
        public var kind: Kind
        public var title: String
        public var repo: String
        /// Set when an open pull request of mine is behind it.
        public var pullRequest: String?
        public var run: String?
        public var branch: String?
        public var at: Double
        /// The agents an error stopped on this same branch: one piece of work, so one item, listed here only.
        public var stopped: [Stopped] = []

        /// Names this failure, not the work: a pull request whose tests fail again is a new one. A run's id is its own name.
        public var mark: String { testKey.map { "\(id)|\($0)" } ?? id }
        var testKey: String?

        /// What hiding this item hides: this failure and its agents.
        public var hides: Set<String> { Set([mark] + stopped.map(\.id)) }
    }

    /// An agent whose turn ended on an error. It is one until the chat goes on, is closed or is hidden.
    public struct Stopped: Equatable, Sendable, Identifiable {
        public var session: String
        public var at: Double
        /// Names this stop, not the chat: a later error of a hidden one counts again.
        public var id: String { "stop:\(session)@\(Int(at))" }
        public init(session: String, at: Double) { self.session = session; self.at = at }
    }

    /// The branch a chat works on.
    public struct Place: Equatable, Sendable {
        /// "workspace/repo".
        public var repo: String
        public var branch: String
        public init(repo: String, branch: String) { self.repo = repo; self.branch = branch }
        /// Everyone's branches say nothing about whose work it is.
        public var isShared: Bool { ["main", "master", "develop", "development", "dev", "stage", "staging", "production", "release"].contains(branch.lowercased()) }
    }

    public struct Request: Equatable, Sendable, Identifiable {
        public var id: String
        public var why: [NotReady]
        public var text: String { why.map(\.text).joined(separator: ", ") }
    }

    /// Open production alerts. However many, they are one item.
    public var production = 0
    /// Sessions waiting for an answer, the longest first.
    public var agents: [String] = []
    /// Agents that look stuck and were not put off with "Not now", the longest first.
    public var stuck: [AgentStop] = []
    /// Reminders whose time is up, the oldest first.
    public var reminders: [Reminder] = []
    /// Agents stopped by an error with no counted failure of the same work, newest first.
    public var stopped: [Stopped] = []
    /// Failed tests, app builds and deploys of my work, newest first.
    public var failures: [Failure] = []
    /// My pull requests whose tests failed longer ago than `failedTestsFor`, newest first. Shown, never counted.
    public var oldFailures: [Failure] = []
    /// Requests that pass `ReviewRule`, the longest waiting first.
    public var toReview: [String] = []
    /// Requests I have not answered that do not pass it, each with why. Shown, never counted.
    public var notReady: [Request] = []
    /// My open pull requests someone else has to move.
    public var yoursInReview: [String] = []
    /// I asked for changes.
    public var authorFixing: [String] = []
    /// Mine, not waiting on anyone else: a draft, changes asked, ready to merge, or failed tests that are old or hidden. Shown, never counted.
    public var yoursToMove: [String] = []
    /// I approved it. Nothing to do.
    public var approved: [String] = []
    /// My in-progress issues with no change for `oldIssueDays`.
    public var oldIssues: [String] = []

    // The four numbers.
    /// Production, agents that wait, agents that look stuck, reminders whose time is up, agents an error stopped, failed work. Reviews and old issues are their own numbers.
    public var needsYou: Int { (production > 0 ? 1 : 0) + agents.count + stuck.count + reminders.count + stopped.count + failures.count }
    public var toReviewCount: Int { toReview.count }
    public var oldIssuesCount: Int { oldIssues.count }
    public var waitingOnOthers: Int { yoursInReview.count + authorFixing.count }

    /// Pull requests under the "Needs you" heading of the Pull requests page: the failed ones, then those to review.
    public var pullRequestsNeedingYou: [String] { failures.compactMap(\.pullRequest) + toReview }

    public static let oldIssueDays: Double = 7
    /// A failed run with no open pull request of mine behind it counts this long: nothing would ever clear it.
    public static let loneRunFor: Double = 24 * 3600
    /// Failed tests of an open pull request of mine count this long after they failed; a new failed run starts it again.
    public static let failedTestsFor: Double = 7 * 86_400

    public init() {}

    /// `hidden`: what I dismissed: `Failure.mark` (or its `id`, for whatever fails there) or `Stopped.id`; it leaves every count. `closed`: sessions whose chat is
    /// gone though their last state is still known. `places`: the branch each session works on, where that is known.
    /// `production`: how many alerts ask for me now (`WorkSnooze`). `asking`: sessions whose prompt can be answered from here;
    /// each waits, whatever its last state says. `stuck`: agents that went quiet with nothing running; one of a chat that is not listed does not count.
    public static func make(sessions: [SessionState], pullRequests: [WorkPullRequest], runs: [WorkRun], issues: [WorkIssue], production: Int = 0, asking: Set<String> = [], closed: Set<String> = [],
                            places: [String: Place] = [:], hidden: Set<String> = [], stuck: [AgentStop] = [], reminders: [Reminder] = [], now: Double) -> WorkCounts {
        var c = WorkCounts()
        c.production = max(0, production)
        c.agents = sessions.filter { $0.phase == .waiting || asking.contains($0.id) }.sorted { ($0.waitingSince ?? $0.updatedAt, $0.id) < ($1.waitingSince ?? $1.updatedAt, $1.id) }.map(\.id)
        c.agents += asking.subtracting(c.agents).sorted()
        c.reminders = reminders
        c.stuck = AgentWatch.order(stuck.filter { stop in sessions.contains { $0.id == stop.session } && !(stop.agent == nil && c.agents.contains(stop.session)) })

        // One entry per pull request, whatever list it came from.
        var seen = Set<String>()
        let prs = pullRequests.filter { seen.insert($0.id).inserted }
        // Only the newest run of a lane speaks for it: a fixed failure is no failure.
        var newest = [String: WorkRun]()
        for run in runs where newest[run.lane].map({ ($0.startedAt, $0.id) < (run.startedAt, run.id) }) ?? true { newest[run.lane] = run }

        var red = Set<String>()
        func belongs(_ run: WorkRun, to pr: WorkPullRequest) -> Bool {
            pr.testRun == run.id || (pr.repo == run.repo && run.kind == .tests && (run.pullRequest == pr.number || (run.pullRequest == nil && run.branch != nil && run.branch == pr.branch)))
        }
        func ended(_ run: WorkRun) -> Double { run.finishedAt ?? run.startedAt }
        for pr in prs where pr.mine && pr.tests == .failed {
            // The run behind the mark, or a later one that failed too: a run started again need not touch the pull request.
            let behind = pr.testRun.flatMap { id in runs.first { $0.id == id } }
            let again = newest.values.filter { $0.state == .failed && belongs($0, to: pr) }.max { (ended($0), $0.id) < (ended($1), $1.id) }
            let later = again.flatMap { a in max(behind.map(ended) ?? 0, pr.testsFailedAt ?? 0) < ended(a) ? a : nil }
            // When the tests last failed, else the last update; 0 when neither is known, and then it stays.
            let at = [(later ?? behind).map(ended), pr.testsFailedAt].compactMap { $0 }.max() ?? pr.updatedAt
            let failure = Failure(id: pr.id, kind: .tests, title: pr.title, repo: pr.repo, pullRequest: pr.id, run: later?.id ?? pr.testRun, branch: pr.branch, at: at, testKey: pr.testKey ?? pr.testRun)
            if at > 0, now - at >= failedTestsFor { c.oldFailures.append(failure) } else { c.failures.append(failure) }
            red.insert(pr.id)
        }
        // The runs of a red pull request are that same failure, counted or too old to be.
        let redPRs = prs.filter { red.contains($0.id) }
        func counted(_ run: WorkRun) -> Bool { redPRs.contains { belongs(run, to: $0) } }
        let lone = newest.values.filter { $0.mine && $0.state == .failed && now - ($0.finishedAt ?? $0.startedAt) < loneRunFor && !counted($0) }
        let failedRuns = Set(runs.filter { $0.state == .failed }.map(\.id))
        for run in lone where !run.startedBy.contains(where: failedRuns.contains) {
            c.failures.append(.init(id: run.id, kind: run.kind, title: run.title, repo: run.repo, pullRequest: nil, run: run.id, branch: run.branch, at: run.finishedAt ?? run.startedAt))
        }
        func shown(_ list: [Failure]) -> [Failure] { list.filter { !hidden.contains($0.id) && !hidden.contains($0.mark) }.sorted { ($1.at, $0.id) < ($0.at, $1.id) } }
        c.failures = shown(c.failures)
        c.oldFailures = shown(c.oldFailures)

        for s in sessions where s.isFailed && !closed.contains(s.id) && !asking.contains(s.id) {
            let stop = Stopped(session: s.id, at: s.failedAt ?? s.updatedAt)
            if hidden.contains(stop.id) { continue }
            // Its branch has a counted failure: the same work, once.
            if let place = places[s.id], !place.isShared,
               let i = c.failures.firstIndex(where: { $0.repo.lowercased() == place.repo.lowercased() && $0.branch == place.branch }) { c.failures[i].stopped.append(stop) }
            else { c.stopped.append(stop) }
        }
        func newestFirst(_ a: Stopped, _ b: Stopped) -> Bool { (b.at, a.session) < (a.at, b.session) }
        c.stopped.sort(by: newestFirst)
        for i in c.failures.indices { c.failures[i].stopped.sort(by: newestFirst) }

        for pr in prs.sorted(by: { ($0.ageFrom, $0.id) < ($1.ageFrom, $1.id) }) {
            if pr.mine {
                if pr.tests == .failed { if !c.failures.contains(where: { $0.pullRequest == pr.id }) { c.yoursToMove.append(pr.id) } }
                else if pr.isDraft || pr.changesAsked || pr.readyToMerge { c.yoursToMove.append(pr.id) }
                else { c.yoursInReview.append(pr.id) }
            } else if let why = ReviewRule.reasons(pr, now: now) {
                if why.isEmpty { c.toReview.append(pr.id) } else { c.notReady.append(.init(id: pr.id, why: why)) }
            } else if pr.answer == .changesRequested { c.authorFixing.append(pr.id) }
            else { c.approved.append(pr.id) }
        }

        c.oldIssues = issues.filter { i in i.inProgress && (i.updatedAt.map { now - $0 >= oldIssueDays * 86_400 } ?? false) }
            .sorted { ($0.updatedAt ?? 0, $0.id) < ($1.updatedAt ?? 0, $1.id) }.map(\.id)
        return c
    }
}
