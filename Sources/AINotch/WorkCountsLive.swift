import BoardCore
import DashCore
import Foundation
import NotchCore

/// The app's stores as the plain values `WorkCounts` counts. The one door: the notch, the sidebar and the panes all
/// call this, never a count of their own.
@MainActor
extension WorkCounts {
    /// What the user dismissed with Hide, on the notch's page.
    static var hiddenFailures: () -> Set<String> = { HiddenFailures.shared.ids }
    /// The agents that look stuck and were not put off.
    static var stuckAgents: () -> [AgentStop] = { StopWatcher.shared.counted }
    /// The reminders whose time is up.
    static var dueReminders: () -> [Reminder] = { Reminders.shared.list.due }

    static func live(sessions: SessionStore?, reviews: ReviewStore?, builds: BuildStore?, issues: [LinearIssue], prod: ProdStore? = nil, now: Double) -> WorkCounts {
        let listed = sessions?.listed ?? [], failed = listed.filter(\.isFailed)
        var places: [String: Place] = [:]
        if let links = reviews?.sessionLinks {
            for s in failed { if let git = links.git(of: s), let repo = git.repo, let branch = git.branch { places[s.id] = Place(repo: repo, branch: branch) } }
        }
        return make(sessions: listed, pullRequests: (reviews.map { $0.mine + $0.toReview } ?? []).map(WorkPullRequest.init), runs: builds?.workRuns(now: now) ?? [],
             issues: issues.map { WorkIssue(id: $0.identifier, inProgress: $0.isInProgress, updatedAt: $0.updatedAt) },
             production: prod?.askingCount ?? 0, asking: Set(sessions?.approvals.pending.map(\.request.session) ?? []), closed: failed.isEmpty ? [] : sessions?.closed(failed) ?? [], places: places, hidden: hiddenFailures(), stuck: stuckAgents(), reminders: dueReminders(), now: now)
    }

    /// Those of these that need me, in the order they are counted.
    func needing(_ prs: [PullRequest]) -> [PullRequest] {
        let byId = Dictionary(prs.map { ($0.id, $0) }) { a, _ in a }
        return pullRequestsNeedingYou.compactMap { byId[$0] }
    }

    static func live(_ model: ReleaseBoardModel, now: Double? = nil) -> WorkCounts {
        live(sessions: model.sessions, reviews: model.reviews, builds: model.builds, issues: model.board.linear, prod: model.prod, now: now ?? Date().timeIntervalSince1970)
    }
}

extension ProdStore {
    /// Everything open in production, snoozed or not. Empty when Datadog's last answer is too old to say.
    var openAlerts: [WorkAlert] {
        guard isOn, level == .alert else { return [] }
        return alertingMonitors.map { WorkAlert(id: "m:\($0.id)", startedAt: $0.triggeredAt) } + snapshot.incidents.map { WorkAlert(id: "i:\($0.id)", startedAt: $0.createdAt) }
    }

    /// Those that ask for the user now: a snoozed one does not.
    var askingAlerts: [WorkAlert] { WorkSnooze.asking(openAlerts, snooze: activeSnooze, now: now) }

    /// How many they are. Datadog can count more alerts than it names; while snoozed only the named ones can be told apart.
    var askingCount: Int { isSnoozed || !isOn || level != .alert ? askingAlerts.count : max(1, snapshot.alertCount + snapshot.incidents.count) }

    /// How many alerts the snooze keeps quiet; nil when it keeps none, or when another one asks for the user all the same.
    var snoozedCount: Int? { isSnoozed && isOn && level == .alert && askingAlerts.isEmpty ? max(1, snapshot.alertCount + snapshot.incidents.count) : nil }
}

extension SessionStore {
    /// Those of these chats the notch no longer lists: the process is gone, or it named none and has been quiet for long.
    func closed(_ sessions: [SessionState]) -> Set<String> {
        let shown = Set(shown.map(\.id))
        return Set(sessions.filter { !shown.contains($0.id) || ($0.pid != nil && !isOpen($0)) }.map(\.id))
    }
}

extension WorkPullRequest {
    init(_ pr: PullRequest) {
        let tests: WorkTests = switch pr.build?.state {
        case .succeeded: .passed
        case .failed: .failed
        case .queued, .running, .paused: .running
        case .canceled: .stopped
        case nil: .unknown
        }
        let answer: WorkAnswer = switch pr.myReview { case .none: .none; case .approved: .approved; case .changesRequested: .changesRequested }
        let approved = pr.approvals > 0 && pr.approvals >= pr.approvalsNeeded && tests == .passed && !pr.isDraft && pr.changesRequestedBy.isEmpty
        self.init(id: pr.id, repo: "\(pr.ref.workspace)/\(pr.ref.repo)", number: pr.ref.id, branch: pr.source, title: pr.title, mine: pr.role == .mine, isDraft: pr.isDraft, tests: tests,
                  testRun: pr.build?.pipeline?.key, testKey: pr.build?.key, testsFailedAt: pr.build?.failedAt, answer: answer, changesAsked: pr.role == .mine && !pr.changesRequestedBy.isEmpty,
                  readyToMerge: pr.role == .mine && (pr.isReadyToMerge ?? approved), openedAt: pr.openedAt, updatedAt: pr.updatedAt)
    }
}
