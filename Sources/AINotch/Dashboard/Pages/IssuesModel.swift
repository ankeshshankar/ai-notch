import BoardCore
import DashCore
import Foundation

// What the Issues tab shows, worked out from plain values: the groups, the agent and the pull request on each issue,
// what to start next and what has not moved for a week. No reading and no drawing, so a check can go through it.

/// An agent's branch, and what the agent is doing.
struct IssueAgent: Equatable {
    enum Doing: Int, Equatable { case waiting, working, idle }
    var doing: Doing
    /// "workspace/repo".
    var repo: String
    var branch: String
    /// Since when it does that.
    var since: Double
}

struct IssuesData: Equatable {
    struct Row: Equatable, Identifiable {
        /// "MOB-41".
        var id: String
        var title: String
        /// "MOB-41, Mobile app, overdue".
        var place: String
        var priority: Int
        var note: String
        var tone: DKTone?
        var age: String
        /// Not moved for a week: its age is drawn stronger.
        var old = false
        var url: URL?
        var help: String
        var spoken: String { "\(title). \(place). \(LinearIssue.priorityName(priority))\(priority == 0 ? "" : " priority"). \(note)\(age.isEmpty ? "" : ". \(age)")" }
    }
    /// One issue on a card of its own at the top. It is also in its group below: a pointer, not a second count.
    struct Pick: Equatable, Identifiable {
        var id: String
        var title: String
        var detail: String
        /// Nil: it is urgent, and has the four bars the lists have for that.
        var symbol: String?
        var url: URL?
    }

    var inProgress: [Row] = []
    var inReview: [Row] = []
    var upNext: [Row] = []
    var doneToday: [Row] = []
    /// The rest of the last 14 days.
    var doneBefore: [Row] = []
    var start: Pick?
    /// Every issue in Up next has an agent already.
    var allTaken = false
    /// Oldest change first.
    var old: [Pick] = []
    /// All open issues, whatever the search box says.
    var open = 0
    /// Linear has more than were read: "newest 100 of 240".
    var more: String?
    var searching = false
    /// An issue here takes its approvals from a pull request.
    var usesPulls = false

    struct Input {
        var issues: [LinearIssue] = []
        var total = 0
        /// Mine first: an issue takes the first pull request that names it.
        var prs: [PullRequest] = []
        /// The pull requests were read, so one that is not there is not open.
        var pullsKnown = true
        var agents: [IssueAgent] = []
        /// `WorkCounts.oldIssues`.
        var old: [String] = []
        var query = ""
        var now: Double = 0
        var calendar = Calendar.current
    }

    static func make(_ i: Input) -> IssuesData {
        var d = IssuesData()
        // An issue once, whatever Linear's list repeats.
        var seen = Set<String>()
        let issues = i.issues.filter { seen.insert($0.identifier).inserted }
        let g = LinearIssues.groups(issues, now: i.now)
        d.open = g.open
        if i.total == LinearReader.moreThanListed { d.more = "Newest \(i.issues.count)" }
        else if i.total > i.issues.count { d.more = "Newest \(i.issues.count) of \(i.total)" }
        let words = i.query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        d.searching = !words.isEmpty

        // Who works on what, and which pull request belongs to it: Linear's branch, or the issue's id in the branch.
        let agents = i.agents.sorted { ($0.doing.rawValue, $0.since, $0.branch) < ($1.doing.rawValue, $1.since, $1.branch) }
        let branches = agents.enumerated().map { LinearPRIndex([LinearPRInfo(key: "\($0.offset)", title: "", branch: $0.element.branch)]) }
        let pulls = LinearPRIndex(i.prs.map { LinearPRInfo(key: $0.id, title: $0.title, branch: $0.source) })
        let byKey = Dictionary(i.prs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let old = Set(i.old)
        var agentOf: [String: IssueAgent] = [:], running: [String: Int] = [:], pullOf: [String: PullRequest] = [:]
        for issue in g.started + g.todo + g.backlog {
            let on = branches.indices.filter { branches[$0].pullRequest(for: issue) != nil }.map { agents[$0] }
            agentOf[issue.identifier] = on.first
            running[issue.identifier] = on.filter { $0.doing == .working }.count
            pullOf[issue.identifier] = pulls.pullRequest(for: issue).flatMap { byKey[$0.key] }
        }

        func repo(_ issue: LinearIssue) -> String? {
            pullOf[issue.identifier]?.ref.repo ?? agentOf[issue.identifier]?.repo.split(separator: "/").last.map(String.init)
                ?? issue.linkedPR.flatMap(URL.init(string:)).flatMap { $0.pathComponents.count > 2 ? $0.pathComponents[2] : nil }
        }
        func wanted(_ issue: LinearIssue) -> Bool {
            guard !words.isEmpty else { return true }
            let text = [issue.identifier, issue.title, issue.stateName ?? "", issue.cycle ?? "", LinearIssue.priorityName(issue.priority), repo(issue) ?? ""].joined(separator: " ").lowercased()
            return words.allSatisfy(text.contains)
        }
        func agentWords(_ a: IssueAgent, _ issue: LinearIssue) -> (String, DKTone?) {
            let long = i.now - a.since, time = long < 60 ? "" : ", \(PageAge.short(long))"
            switch a.doing {
            case .waiting: return ("Agent waiting for you", .waiting)
            case .working:
                let n = running[issue.identifier] ?? 1
                return (n > 1 ? "\(n) agents running\(time)" : "Agent running\(time)", .working)
            case .idle: return ("Agent finished its turn", nil)
            }
        }
        func approvals(_ issue: LinearIssue) -> String {
            if let pr = pullOf[issue.identifier] { return PullRequestsData.approved(pr) }
            if let n = LinearIssues.prNumber(issue.linkedPR) { return "Pull request \(n)" }
            return i.pullsKnown ? "No open pull request" : "Approvals not read"
        }
        func row(_ issue: LinearIssue, note: String, tone: DKTone?, age: String? = nil, due: Bool = true) -> Row {
            let id = issue.identifier, limit = LinearIssues.due(issue.dueDate, now: i.now, calendar: i.calendar)?.text
            let agent = agentOf[id], pr = pullOf[id], isOld = old.contains(id)
            var place = [id, repo(issue).map(RepoName.shown)].compactMap { $0 }.joined(separator: ", ")
            if due, let limit { place += ", " + limit.prefix(1).lowercased() + limit.dropFirst() }
            let changed = issue.updatedAt.map { PageAge.short(i.now - $0) } ?? ""
            // An agent at work is more recent than the last change Linear saw, unless the issue counts as old.
            let shown = age ?? (isOld ? changed : agent?.doing == .working ? "Now" : agent?.doing == .waiting ? PageAge.short(i.now - (agent?.since ?? i.now)) : changed)
            var help = [issue.title, [issue.stateName, issue.cycle, issue.priority == 0 ? nil : LinearIssue.priorityName(issue.priority) + " priority", limit].compactMap { $0 }.joined(separator: ", ")]
            if let pr { help.append("Pull request \(pr.ref.id), \(PullRequestsData.approved(pr)): \(pr.title)") }
            if let branch = pr?.source ?? agent?.branch ?? issue.branchName { help.append(branch) }
            if let t = issue.updatedAt { help.append("Last change \(PageAge.ago(i.now - t))") }
            help.append("Click opens it in Linear")
            return Row(id: id, title: issue.title, place: place, priority: issue.priority, note: note, tone: tone, age: shown, old: isOld,
                       url: issue.url.isEmpty ? nil : URL(string: issue.url), help: help.filter { !$0.isEmpty }.joined(separator: "\n"))
        }

        let started = g.started.filter(wanted)
        d.inProgress = started.filter(\.isInProgress).map { issue in
            if let a = agentOf[issue.identifier] { let w = agentWords(a, issue); return row(issue, note: w.0, tone: w.1) }
            return row(issue, note: pullOf[issue.identifier].map { "No agent, \(PullRequestsData.approved($0))" } ?? "No agent on it", tone: nil)
        }
        d.inReview = started.filter { !$0.isInProgress }.map { issue in
            guard let a = agentOf[issue.identifier], a.doing != .idle else { return row(issue, note: approvals(issue), tone: nil) }
            return a.doing == .waiting ? row(issue, note: "Agent waiting for you", tone: .waiting) : row(issue, note: approvals(issue) + ", agent running", tone: .working)
        }
        d.usesPulls = g.started.contains { !$0.isInProgress }

        let next = (g.todo + g.backlog).filter(wanted).sorted(by: before)
        d.upNext = next.map { issue in
            if let a = agentOf[issue.identifier] { let w = agentWords(a, issue); return row(issue, note: w.0, tone: w.1) }
            return row(issue, note: LinearIssues.due(issue.dueDate, now: i.now, calendar: i.calendar)?.text ?? "No due date", tone: nil, due: false)
        }
        let free = next.first { agentOf[$0.identifier] == nil }
        d.allTaken = free == nil && !next.isEmpty
        d.start = free.map { issue in
            let limit = LinearIssues.due(issue.dueDate, now: i.now, calendar: i.calendar)?.text
            let place = [issue.identifier, repo(issue).map(RepoName.shown)].compactMap { $0 }.joined(separator: ", ")
            let facts = [place, limit ?? (issue.priority == 0 ? "No due date" : LinearIssue.priorityName(issue.priority) + " priority"), "No agent is on it"]
            return Pick(id: issue.identifier, title: issue.title, detail: facts.joined(separator: ". ") + ".", symbol: issue.priority == 1 ? nil : limit != nil ? "calendar" : "arrow.right.circle",
                        url: issue.url.isEmpty ? nil : URL(string: issue.url))
        }

        let byId = Dictionary(issues.map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a })
        d.old = i.old.compactMap { byId[$0] }.filter(wanted).map { issue in
            Pick(id: issue.identifier, title: issue.title, detail: "\(issue.identifier), no change for \(PageAge.count(Int((i.now - (issue.updatedAt ?? i.now)) / 86_400), "day"))", symbol: "clock", url: issue.url.isEmpty ? nil : URL(string: issue.url))
        }

        // Only the day Linear says it was finished: a late comment does not make an old one today's.
        let today = i.calendar.startOfDay(for: Date(timeIntervalSince1970: i.now)).timeIntervalSince1970
        for issue in g.done.filter(wanted) {
            if let at = issue.completedAt, at >= today { d.doneToday.append(row(issue, note: "Done at \(DKSource.clock(at))", tone: .done, age: "Today", due: false)) }
            else { d.doneBefore.append(row(issue, note: issue.stateName ?? "Done", tone: .done, age: (issue.completedAt ?? issue.updatedAt).map { PageAge.short(i.now - $0) } ?? "", due: false)) }
        }
        return d
    }

    /// What to pick up first: urgent, then the nearest due date; then planned before backlog, then priority, then newest change.
    static func before(_ a: LinearIssue, _ b: LinearIssue) -> Bool {
        func key(_ i: LinearIssue) -> (Int, String, Int, Int, Double) {
            (i.priority == 1 ? 0 : 1, i.dueDate ?? "9999", i.stateKind == .unstarted ? 0 : 1, i.priority == 0 ? 9 : i.priority, -(i.updatedAt ?? 0))
        }
        let x = key(a), y = key(b)
        return x == y ? a.identifier < b.identifier : x < y
    }
}

/// Why the page cannot show today's issues, when that needs more than waiting.
struct IssuesProblem: Equatable {
    enum Cure: Equatable { case reconnect, update, again }
    var title: String
    var what: String
    var help: String
    var symbol: String
    var cure: Cure

    /// Nil: the page itself shows, with a note under it when its list is not fresh. One failed read does not take the
    /// list away; an ended sign-in and a changed Linear do not go away by themselves.
    static func of(_ state: BoardSource, readAt: Double) -> IssuesProblem? {
        switch state {
        case .idle, .loading, .ok: return nil
        case .needsKey:
            return IssuesProblem(title: "Linear is not connected", what: "Sign in to Linear to see the issues assigned to you.", help: "This takes one click in the browser.", symbol: "person.crop.circle.badge.questionmark", cure: .reconnect)
        case .signInEnded:
            return IssuesProblem(title: "Could not load your issues", what: "Linear did not accept your sign-in.", help: "Reconnect to see your issues again. This takes one click in the browser.", symbol: "bolt.horizontal.circle.fill", cure: .reconnect)
        case .outdated:
            return IssuesProblem(title: "Could not load your issues", what: "Linear changed. Update AI Notch.", help: "Reconnecting does not help.", symbol: "arrow.down.circle.fill", cure: .update)
        case .failed(let why):
            guard readAt == 0 else { return nil }
            return IssuesProblem(title: "Could not load your issues", what: "Linear did not answer (\(why)).", help: "AI Notch tries again by itself.", symbol: "bolt.horizontal.circle.fill", cure: .again)
        }
    }
}

/// Everything one drawing of the page needs.
struct IssuesState: Equatable {
    var data = IssuesData()
    var linear = BoardSource.idle
    /// When the list was read; 0: never.
    var readAt: Double = 0
    /// The pull requests behind the approvals.
    var pulls = DKSource.fresh
    var auth = LinearSignIn.signedIn(scopes: LinearOAuth.scopes)
    var authNote: String?
    /// "Try again" was pressed and its answer is not here yet.
    var trying = false
    var query = ""
    var now: Double = 0

    var problem: IssuesProblem? { IssuesProblem.of(linear, readAt: readAt) }

    /// Issues are read every 15 minutes, and more often while the window is open.
    var source: DKSource {
        switch linear {
        case .needsKey: .off(reason: "Sign in to Linear.")
        case .signInEnded(let why), .outdated(let why), .failed(let why): .failed(reason: why, lastGood: readAt > 0 ? readAt : nil)
        case .idle, .loading, .ok: readAt == 0 ? .reading : now - readAt > 1800 ? .old(at: readAt) : .fresh
        }
    }
    /// Reconnecting would help now: the sign-in ended, was refused, or grants more than reading. Else it waits in the … menu.
    var reconnect: Bool {
        switch auth {
        case .signedOut, .signInAgain: true
        case .signedIn: beyond != nil || authNote != nil
        case .working, .waiting: false          // under way: the footer shows that instead
        }
    }
    /// "Linear granted more than reading": said, never used.
    var beyond: String? {
        guard case .signedIn(let scopes) = auth else { return nil }
        let extra = LinearOAuth.beyondRead(scopes)
        return extra.isEmpty ? nil : "Linear granted more than reading: \(extra.joined(separator: ", ")). AI Notch only reads."
    }
}
