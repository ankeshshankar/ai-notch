import DashCore
import Foundation
import NotchCore
import ReviewCore

// What the Pull requests page shows, worked out from plain values: which pull request stands where, and the words
// beside it. Every group and count comes from `WorkCounts`; this file only looks up the details and writes the lines.

/// A failed pipeline run, as much as the card says about it.
struct PullRequestRun: Equatable {
    var url: URL?
    var step: String?
}

/// A piece of work an agent is on that has no pull request yet.
struct PullRequestWork: Equatable {
    var title: String
    /// "workspace/repo".
    var repo: String
    var branch: String
    var changed: Int
    var ahead: Int
    var startedAt: Double
    /// The chat that works on it: its face in the picture.
    var agent = ""
}

struct PullRequestMerge: Equatable, Identifiable {
    /// The pull request's key.
    var id: String
    var title: String
    /// As Bitbucket spells it.
    var repo: String
    var at: Double
    var url: URL?
}

struct PullRequestsData: Equatable {
    struct Failed: Equatable, Identifiable {
        var id: String, title: String, repo: String, line: String
        /// The part of the line that says what failed.
        var what = ""
        var log: URL?
        /// Its facts, for the row under the words in the sky.
        var facts: Review?
    }
    struct Review: Equatable, Identifiable {
        var pr: PullRequest
        var opened: String
        /// What the AI review says; nil where none was run.
        var ai: String?
        var approved: String
        var id: String { pr.id }
    }
    struct Row: Equatable, Identifiable {
        var id: String, title: String, repo: String
        /// Under the title: what it waits for.
        var why: String
        /// At the right.
        var status: String
        var age: String
        /// The whole story, on hover and for VoiceOver.
        var help: String
        var url: URL?
        /// Its tests are running now.
        var isTesting = false
        /// What "Remind me" is about.
        var thing: Reminder { Reminder(kind: .pullRequest, key: id, name: title, url: url) }
    }
    struct Coming: Equatable, Identifiable {
        var id: String, title: String, repo: String, progress: String, help: String
        var agent = ""
    }
    /// Kept, not counted: a title, why, and the rows behind "Show".
    struct Quiet: Equatable { var title: String; var detail: String; var rows: [Row] }

    var failed: [Failed] = []
    var review: [Review] = []
    var inReview: [Row] = []
    var fixing: [Row] = []
    /// Requests that are not ready for me.
    var requests: Quiet?
    /// Mine to move, and those I approved.
    var rest: Quiet?
    var coming: [Coming] = []
    /// The numbers beside the headings, from the shared counts (or how many match a search).
    var waiting: Int { inReview.count + fixing.count }
    /// Set while a search hides some.
    var searching = false

    struct Input {
        var prs: [PullRequest] = []
        var counts = WorkCounts()
        /// By `WorkCounts.Failure.run`.
        var runs: [String: PullRequestRun] = [:]
        /// By pull request key, and whether a newer commit came after it.
        var reviews: [String: (record: ReviewRecord, outdated: Bool)] = [:]
        var work: [PullRequestWork] = []
        var query = ""
        var now: Double = 0
    }

    static func make(_ i: Input) -> PullRequestsData {
        let byId = Dictionary(i.prs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let words = i.query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        func wanted(_ text: String) -> Bool { words.allSatisfy(text.lowercased().contains) }
        func matches(_ pr: PullRequest) -> Bool {
            words.isEmpty || wanted([pr.title, pr.ref.repo, "#\(pr.ref.id)", pr.author.name, pr.source ?? ""].joined(separator: " "))
        }
        func list(_ ids: [String]) -> [PullRequest] { ids.compactMap { byId[$0] }.filter(matches) }

        func facts(_ pr: PullRequest) -> Review {
            Review(pr: pr, opened: pr.openedAt.map { "Opened \(PageAge.ago(i.now - $0))" } ?? "Updated \(PageAge.ago(i.now - pr.updatedAt))",
                   ai: i.reviews[pr.id].map { ai($0.record, outdated: $0.outdated) }, approved: approved(pr))
        }

        var d = PullRequestsData()
        d.searching = !words.isEmpty
        // A failure with no open pull request of mine behind it belongs to Releases and Today, not here.
        d.failed = i.counts.failures.compactMap { f in
            guard let id = f.pullRequest, let pr = byId[id], matches(pr) else { return nil }
            let run = f.run.flatMap { i.runs[$0] }
            let what = run?.step.map { "The \u{201C}\($0)\u{201D} step failed" } ?? "Tests failed"
            return Failed(id: id, title: pr.title, repo: RepoName.shown(pr.ref.repo), line: f.at > 0 ? "\(what), \(PageAge.ago(i.now - f.at))." : "\(what).", what: what, log: [run?.url, pr.build?.url].compactMap { $0 }.first { SafeLink.allows($0, for: .bitbucket) }, facts: facts(pr))
        }
        d.review = list(i.counts.toReview).map(facts)
        d.inReview = list(i.counts.yoursInReview).map { row($0, why: waitsFor($0), status: approved($0), now: i.now) }
        d.fixing = list(i.counts.authorFixing).map { row($0, why: "By \($0.author.name)" + comments($0), status: "Changes asked", now: i.now) }

        let why = Dictionary(i.counts.notReady.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let requests = list(i.counts.notReady.map(\.id)).map { row($0, why: sentence(why[$0.id]?.text ?? ""), status: approved($0), now: i.now) }
        if !requests.isEmpty { d.requests = quiet(requests, i.counts.notReady.filter { r in requests.contains { $0.id == r.id } }) }

        let move = list(i.counts.yoursToMove), done = list(i.counts.approved)
        if !move.isEmpty || !done.isEmpty {
            // Failed too long ago to count: said first, whatever else holds the pull request.
            let old = Dictionary(i.counts.oldFailures.map { ($0.id, $0.at) }, uniquingKeysWith: { a, _ in a })
            func n(_ ok: (PullRequest) -> Bool) -> Int { move.filter { old[$0.id] == nil && ok($0) }.count }
            let stale = move.filter { old[$0.id] != nil }.count
            // One pull request, one reason: a draft first, then changes asked, then ready.
            let drafts = n(\.isDraft), changes = n { !$0.isDraft && !$0.changesRequestedBy.isEmpty }, ready = n { !$0.isDraft && $0.changesRequestedBy.isEmpty && $0.build?.state != .failed }
            let red = move.count - stale - drafts - changes - ready
            let parts = [ready > 0 ? "\(ready) ready to merge" : nil, changes > 0 ? "\(changes) with changes asked" : nil, drafts > 0 ? PageAge.count(drafts, "draft") : nil,
                         stale > 0 ? "\(stale) with tests that failed over 7 days ago" : nil, red > 0 ? "\(red) with failed tests you hid" : nil, done.isEmpty ? nil : "\(done.count) you approved"].compactMap { $0 }
            let rows = move.map { pr -> Row in
                let held = pr.isDraft ? "Your draft" : !pr.changesRequestedBy.isEmpty ? "Changes asked by \(names(pr.changesRequestedBy))" : nil
                let why: String
                if let since = old[pr.id] {
                    let more: String = held.map { ", \($0.prefix(1).lowercased())\($0.dropFirst())" } ?? ""
                    why = "Tests failed \(PageAge.ago(i.now - since))" + more
                } else if let held { why = held } else { why = pr.build?.state == .failed ? "Tests failed, hidden by you" : "Ready to merge" }
                return row(pr, why: why + comments(pr), status: approved(pr), now: i.now)
            } + done.map { row($0, why: "You approved it. By \($0.author.name)" + comments($0), status: approved($0), now: i.now) }
            let title = done.isEmpty ? "\(move.count) of yours to move" : move.isEmpty ? "\(done.count) you approved" : "\(rows.count) more pull requests"
            d.rest = Quiet(title: title, detail: move.isEmpty ? "Nothing for you to do. Not counted." : parts.joined(separator: ", ") + ". Not counted.", rows: rows)
        }

        // One line per branch, and none for a branch whose pull request is already open.
        var seen = Set(i.prs.compactMap { pr in pr.source.map { "\(pr.ref.repoKey)@\($0)" } })
        for w in i.work.sorted(by: { ($0.startedAt, $0.title) > ($1.startedAt, $1.title) }) where !["main", "master", "develop"].contains(w.branch) {
            guard seen.insert("\(w.repo)@\(w.branch)").inserted, words.isEmpty || wanted("\(w.title) \(w.repo) \(w.branch)") else { continue }
            let progress = w.changed > 0 ? "\(PageAge.count(w.changed, "file")) so far" : w.ahead > 0 ? "\(PageAge.count(w.ahead, "commit")) so far" : "No changes yet"
            d.coming.append(Coming(id: "\(w.repo)@\(w.branch)", title: w.title, repo: RepoName.shown(w.repo), progress: progress,
                                   help: "\(w.title)\nBranch \(w.branch)\n\(PageAge.count(w.changed, "file")) not committed, \(PageAge.count(w.ahead, "commit")) not pushed", agent: w.agent))
        }
        return d
    }

    // MARK: Words

    static func approved(_ pr: PullRequest) -> String { pr.approvalsNeeded == 0 ? "No reviewers" : "\(pr.approvals) of \(pr.approvalsNeeded) approved" }
    private static func comments(_ pr: PullRequest) -> String { pr.newComments > 0 ? ", \(PageAge.count(pr.newComments, "new comment"))" : "" }
    private static func names(_ list: [String]) -> String { list.count > 2 ? "\(list.count) reviewers" : list.joined(separator: " and ") }
    private static func sentence(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// What there is to say about my pull request besides "x of y approved", which stands on the right; empty when that
    /// is all. Bitbucket does not say who has opened it, so nothing here claims that.
    static func waitsFor(_ pr: PullRequest) -> String {
        var parts = [String]()
        if pr.approvalsNeeded > 0, pr.approvals >= pr.approvalsNeeded { parts.append("a merge check is open") }
        switch pr.build?.state {
        case .queued, .running: parts.append("tests are running")
        case .paused: parts.append("tests are paused")
        case .canceled: parts.append("tests were stopped")
        case nil: parts.append("no test result")
        case .succeeded, .failed: break
        }
        if pr.newComments > 0 { parts.append(PageAge.count(pr.newComments, "new comment")) }
        return parts.isEmpty ? (pr.approvalsNeeded == 0 ? "Nobody is asked to review it" : "") : sentence(parts.joined(separator: ", "))
    }

    private static func row(_ pr: PullRequest, why: String, status: String, now: Double) -> Row {
        let from = pr.openedAt ?? pr.updatedAt
        let open = pr.reviewers.filter { $0.review == .none }.map(\.person.name)
        let help = ["\(pr.title) (#\(pr.ref.id))", why.isEmpty ? nil : why, open.isEmpty ? nil : "Has not answered: " + open.joined(separator: ", "),
                    pr.openedAt.map { "Opened \(PageAge.ago(now - $0))" }, "Last change \(PageAge.ago(now - pr.updatedAt))"].compactMap { $0 }.joined(separator: "\n")
        return Row(id: pr.id, title: pr.title, repo: RepoName.shown(pr.ref.repo), why: why, status: status, age: PageAge.short(now - from), help: help, url: pr.url, isTesting: pr.build?.state == .running || pr.build?.state == .queued)
    }

    private static func quiet(_ rows: [Row], _ requests: [WorkCounts.Request]) -> Quiet {
        var old = false, failed = false, draft = false, running = false, unknown = false
        for reason in requests.flatMap(\.why) {
            switch reason {
            case .old: old = true
            case .testsFailed: failed = true
            case .draft: draft = true
            case .testsRunning: running = true
            case .testsStopped, .testsUnknown: unknown = true
            }
        }
        let why = [old ? "over \(Int(ReviewRule.days)) days old" : nil, failed ? "tests fail" : nil, running ? "tests still run" : nil, unknown ? "no test result" : nil, draft ? "a draft" : nil].compactMap { $0 }
        let allOld = requests.allSatisfy { $0.why.contains { if case .old = $0 { true } else { false } } }
        let text = why.count > 1 ? why.dropLast().joined(separator: ", ") + " or " + why.last! : why.first ?? ""
        return Quiet(title: allOld ? "\(PageAge.count(rows.count, "old review request"))" : "\(PageAge.count(rows.count, "review request")) not ready", detail: sentence(text) + ". Not counted.", rows: rows)
    }

    /// The AI review of a pull request, in a few words.
    static func ai(_ r: ReviewRecord, outdated: Bool) -> String {
        let text: String
        switch r.phase {
        case .queued: text = "Waiting to start"
        case .reviewing: text = "Reading it now"
        case .failed: text = "Could not finish"
        case .cancelled: text = "Stopped"
        case .done:
            if let f = r.findings {
                let n = f.blocking + f.shouldFix + f.nits + f.preExisting
                text = n > 0 ? "Read it, \(PageAge.count(n, "comment")) for you to check" : f.cannotVerify > 0 ? "Read it, could not check \(PageAge.count(f.cannotVerify, "thing"))" : "Read it, nothing found"
            } else { text = "Read it" }
        }
        return outdated ? text + ", on an older commit" : text
    }
}
