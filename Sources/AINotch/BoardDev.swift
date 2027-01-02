import DashCore
import Foundation
import NotchCore
import ReviewCore

// Made-up pull requests, shared by many checks and by the previews. Never part of a normal run:
//   --board-selfcheck             the counts every list of pull requests shares. Exit 1 on a failure.
//   --preview --board-fixtures    the preview shows these pull requests instead of the real ones.

enum BoardFixtures {
    static var isOn: Bool { CommandLine.arguments.contains("--board-fixtures") }

    static func person(_ name: String) -> PRPerson { PRPerson(uuid: "{\(name)}", name: name) }

    /// One of my pull requests; the arguments set its state.
    static func pr(_ id: Int, _ title: String, draft: Bool = false, approved: Int = 0, changes: Bool = false, build: BuildState? = .succeeded,
                   conflict: Bool = false, comments: Int = 0, checks: Bool? = nil) -> PullRequest {
        var participants = [PRParticipant(person: person("Alice"), review: approved > 0 ? .approved : changes ? .changesRequested : .none, isReviewer: true)]
        if approved > 1 { participants.append(PRParticipant(person: person("Bob"), review: .approved, isReviewer: true)) }
        var pr = PullRequest(ref: PullRequestRef(workspace: "ws", repo: "app", id: id), title: title, isDraft: draft, author: person("Me"),
                             source: "feature/\(id)", destination: "main", role: .mine, participants: participants, myReview: .none,
                             taskCount: 0, commentCount: comments, updatedOn: "2026-10-20T10:00:00.000000+00:00", updatedAt: Double(1_000_000 - id),
                             url: URL(string: "https://bitbucket.org/ws/app/pull-requests/\(id)"))
        pr.build = build.map { PRBuild(state: $0, key: "k\(id)", pipeline: nil, url: nil) }
        pr.newComments = comments
        if let checks {
            // Merge checks read: the git check passes, or fails by conflict; an approval rule passes or blocks.
            var list = [PRMergeability.Check(name: "git", status: conflict ? "FAILED" : "PASSED", blocking: conflict, type: "git_mergeability_check", reason: conflict ? "conflicts" : "")]
            list.append(PRMergeability.Check(name: "minimum_approvals", status: checks ? "PASSED" : "FAILED", blocking: !checks, type: "approvals_check"))
            pr.merge = PRMergeability(checks: list)
        }
        return pr
    }

    static let mine: [PullRequest] = [
        pr(41, "Add a settings screen with dark mode", build: .failed, checks: false),
        pr(42, "Fix the flaky login test", approved: 1, checks: true),
        pr(43, "Deploy the docs site", approved: 1, checks: true),
        pr(44, "Move billing to the new API", conflict: true, checks: false),
        pr(45, "Cache the price list", build: .running, checks: false),
        pr(46, "Update the onboarding copy", approved: 1, checks: true),
        pr(47, "Try out the new router", draft: true, build: nil),
    ]
    /// One I review (generic names): its decision, head, comments and age in minutes.
    static func reviewing(_ id: Int, _ title: String, by author: String, decision: PRReview = .none, comments: Int = 0, approved: Int = 0, ageMinutes: Double = 5,
                          draft: Bool = false, build: BuildState? = .succeeded) -> PullRequest {
        var p = pr(id, title, draft: draft, approved: approved, build: build)
        p.role = .reviewing
        p.myReview = decision
        p.author = person(author)
        p.ref = PullRequestRef(workspace: "acme", repo: id % 2 == 0 ? "acme-web" : "acme-api", id: id)
        p.head = head(id)
        p.newComments = comments
        p.updatedAt = Date().timeIntervalSince1970 - ageMinutes * 60
        p.participants = [PRParticipant(person: person("Sam Roe"), review: approved > 0 ? .approved : .none, isReviewer: true),
                          PRParticipant(person: person("Kim Lee"), review: .none, isReviewer: true)]
        return p
    }

    static func head(_ id: Int, _ tag: String = "a") -> String { String(repeating: tag, count: 11) + String(id % 10) }

    /// Ones I review, one per state of the PRs list: ready (approve, comments, request changes), reviewing, a follow-up,
    /// new commits after my approval, asked with nothing run, waiting on the author, approved by me, posted.
    static let toReview: [PullRequest] = [
        reviewing(3524, "fix(documents): open stored files from the public share link without a session, and keep the original name", by: "Alex Doe", ageMinutes: 3),
        reviewing(3526, "feat(billing): add a retry queue for failed invoice exports", by: "Sam Roe", comments: 1, ageMinutes: 26),
        reviewing(3527, "fix(auth): refresh the token before it expires", by: "Alex Doe", decision: .changesRequested, ageMinutes: 8),
        reviewing(3528, "chore(deps): bump the SDK", by: "Kim Lee", ageMinutes: 40),
        reviewing(3529, "refactor(search): split the query builder", by: "Jo Park", ageMinutes: 90),
        reviewing(3530, "feat(reports): add a CSV export", by: "Sam Roe", decision: .approved, approved: 1, ageMinutes: 120),
        reviewing(3531, "fix(notifications): stop duplicate pushes", by: "Alex Doe", decision: .changesRequested, comments: 2, ageMinutes: 200),
        reviewing(3532, "fix(upload): reject empty files", by: "Jo Park", decision: .approved, approved: 2, ageMinutes: 300),
        reviewing(3533, "feat(profile): let users remove their photo", by: "Kim Lee", ageMinutes: 15),
        reviewing(3534, "docs: update the setup guide", by: "Sam Roe", comments: 3, ageMinutes: 600),
    ]

    /// Requests outside the ready-to-review rule: red and old, a draft, old, and one with no test result.
    static let notReady: [PullRequest] = [
        opened(80, reviewing(3440, "feat(calendar): sync with other calendars", by: "Alex Doe", ageMinutes: 60 * 24 * 40, build: .failed)),
        opened(3, reviewing(3520, "wip: new empty screens", by: "Jo Park", ageMinutes: 200, draft: true)),
        opened(45, reviewing(3470, "chore: rename the helpers", by: "Kim Lee", ageMinutes: 60)),
        opened(1, reviewing(3536, "docs: contributor notes", by: "Sam Roe", ageMinutes: 50, build: nil)),
    ]
    static func opened(_ daysAgo: Double, _ pr: PullRequest) -> PullRequest {
        var p = pr; p.openedAt = Date().timeIntervalSince1970 - daysAgo * 86_400; return p
    }

    /// The review ledger that goes with `toReview` (heads from `head(_:)`).
    static var ledger: ReviewLedger {
        let now = Date().timeIntervalSince1970
        var ledger = ReviewLedger()
        func put(_ id: Int, _ phase: ReviewPhase, verdict: ReviewVerdict? = nil, findings: ReviewFindings? = nil, head tag: String = "a", base: String? = nil, commits: Int? = nil, posted: String? = nil, startedAgo: Double = 60) {
            var r = ReviewRecord(key: "acme/\(id % 2 == 0 ? "acme-web" : "acme-api")#\(id)", head: head(id, tag), phase: phase, auto: true, queuedAt: now - startedAgo - 5)
            r.verdict = verdict; r.findings = findings; r.baseHead = base; r.commitCount = commits; r.posted = posted
            r.startedAt = now - startedAgo; r.finishedAt = phase == .done ? now - 10 : nil
            ledger.set(r)
        }
        put(3524, .done, verdict: .approve, findings: ReviewFindings())
        put(3526, .done, verdict: .approve, findings: ReviewFindings(shouldFix: 2, nits: 1))
        // 3527: decided earlier on another commit, a follow-up of the new head is done.
        put(3527, .done, verdict: .requestChanges, findings: ReviewFindings(blocking: 1), head: "c", posted: "changes requested")
        put(3527, .done, verdict: .requestChanges, findings: ReviewFindings(blocking: 1), head: "a", base: head(3527, "c"), commits: 2)
        put(3529, .reviewing, startedAgo: 180)
        put(3530, .done, verdict: .approve, findings: ReviewFindings(), posted: "approved")
        put(3531, .done, verdict: .requestChanges, findings: ReviewFindings(blocking: 1), posted: "changes requested")
        // 3532: approved on an older commit, pushed since.
        put(3532, .done, verdict: .approve, findings: ReviewFindings(), head: "d", posted: "approved")
        put(3533, .done, verdict: .requestChanges, findings: ReviewFindings(blocking: 2, shouldFix: 1))
        return ledger
    }
}

enum BoardDev {
    static func runIfAsked(_ arguments: [String]) {
        if arguments.contains("--board-selfcheck") { exit(selfCheck()) }
    }

    static func selfCheck() -> Int32 {
        var failures = 0
        var checks = 0
        func expect(_ condition: Bool, _ what: String) {
            checks += 1
            if !condition {
                failures += 1
                print("FAIL \(what)")
            }
        }
        // The shared counts: the rows and the number come from one function.
        MainActor.assumeIsolated {
            let store = ReviewStore(); store.loadFixtures(adding: BoardFixtures.notReady)
            let t = Date().timeIntervalSince1970
            let counts = WorkCounts.live(sessions: nil, reviews: store, builds: nil, issues: [], now: t)
            expect(counts.notReady.map(\.text) == ["tests failed, opened 80 days ago", "opened 45 days ago", "draft", "no test result"], "counts: old, red, draft and untested requests are not ready: \(counts.notReady.map(\.text))")
        }
        expect(PRParse.listFields(withSource: false).contains("values.created_on"), "counts: the opening date is read")
        print(failures == 0 ? "board-selfcheck: \(checks)/\(checks) ok" : "board-selfcheck: \(failures) of \(checks) failed")
        return failures == 0 ? 0 : 1
    }
}
