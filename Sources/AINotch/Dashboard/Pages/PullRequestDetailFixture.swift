import DashCore
import Foundation
import ReviewCore
import SwiftUI

/// Made-up pull requests for the pictures and the check of the page. They go through `ReviewSuggestion`, `OpenedRun.facts`,
/// `ReviewGate` and `PullRequestDetailState.make` like the real ones.
@MainActor
enum PullRequestDetailFixture {
    static let names = ["failed", "elsewhere", "passed", "not-reviewed", "running", "stopped", "no-pipeline", "unread", "files", "files-unread",
                        "commits", "reviewers", "branch", "new-commits", "out-of-date", "menu", "confirm", "mine", "reviewing", "mocha", "no-names", "many-tests",
                        "mine-not-reviewed", "mine-two-steps", "mine-unread", "mine-only-branch", "long", "mine-long", "report", "muted"] + FailureFixture.sheets + FailureFixture.lines

    struct Shown {
        var state: PullRequestDetailState
        var ui = PullRequestDetailUI()
        var confirm: ConfirmFacts?
        var gate = ReviewGate.allowed
        var sheet: FailureSheetState?
    }

    /// Mid-afternoon today, whatever the hour is now: the pictures name clock times.
    nonisolated static var clock: Double { Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 + 15 * 3600 + 600 }
    static let head = "3f9a1c2b7d10", older = "91b0e7ac44d2"

    static func input(_ name: String, now: Double = clock) -> PullRequestDetailState.Input {
        var pr = PullRequestsFixture.pr(201, "Search in the visitor list", "mobile-app", mine: name.hasPrefix("mine"), openedHours: 5, approved: 1, of: 2, build: .failed, step: true, now: now)
        pr.head = head
        pr.source = "feature/visitor-search"
        pr.participants = [PRParticipant(person: PRPerson(uuid: "{s}", name: "Sam Poe"), review: .approved, isReviewer: true),
                           PRParticipant(person: PRPerson(uuid: "{m}", name: "Me"), review: .none, isReviewer: true)]
        var i = PullRequestDetailState.Input(pr: pr, now: now)
        i.changes = changes
        i.replies = 0

        // The run: (a) failed 12 minutes ago.
        let end = now - 12 * 60
        i.run = run(["Install packages": 70, "Lint": 40, "Type check": 112, "Unit tests": 188], failed: "Unit tests", end: end,
                    tests: ["Visitor list finds a guest by phone", "Visitor list clears the search"], lines: ["Expected 1 guest, received 0", "at VisitorList.test.tsx:64"])
        i.pr.build = PRBuild(state: .failed, key: "k", pipeline: ref, url: runURL, failedAt: end)
        i.targetRun = target(.succeeded, at: now - 30 * 60)
        i.cards = [card("c1", .blocking, "src/api/visitorApi.ts", 31, "Guests from other towers can be found", "The search does not check the tower, so a guard sees every guest."),
                   card("c2", .shouldFix, "src/visitors/VisitorSearch.tsx", 42, "Search runs on every key press", "Each letter sends a request. A short wait would send one."),
                   card("c3", .nit, "src/visitors/VisitorList.tsx", 88, "Empty result has no message", "A search with no match shows a blank list.")]
        var record = PullRequestsFixture.record(pr)
        record.verdict = .requestChanges
        record.finishedAt = now - 5 * 60
        record.findings = ReviewFindings(blocking: 1, shouldFix: 1, nits: 1)
        record.own = name.hasPrefix("mine")
        record.mergeGate = gate(.notReady, ci(.thisPR, "This PR changes VisitorList.tsx"), others: other("Sam Poe"))
        i.record = record

        func small() {
            i.cards.removeFirst()
            i.record?.findings = ReviewFindings(shouldFix: 1, nits: 1)
            i.record?.verdict = .approve
        }
        func pipeline(_ build: BuildState?, _ read: OpenedRun) {
            i.run = read
            i.pr.build = build.map { PRBuild(state: $0, key: "k", pipeline: ref, url: runURL, failedAt: nil) }
        }
        func unreviewed() { i.record = nil; i.cards = [] }
        let passed = run(["Install packages": 64, "Lint": 41, "Type check": 110, "Unit tests": 195, "Build the app": 370, "Bundle check": 60], end: now - 25 * 60)

        switch name {
        case "elsewhere":
            small()
            i.run = run(["Install packages": 70, "Lint": 40, "Type check": 112, "Unit tests": 188], failed: "Unit tests", end: end,
                        tests: ["Payment retry waits one minute"], lines: ["Timed out after 5000 ms", "at paymentRetry.test.ts:118"])
            i.targetRun = target(.failed, at: now - 3 * 3600 - 50 * 60)
            i.record?.mergeGate = gate(.ready, ci(.notThisPR, "This PR changes no payment files"))
        case "passed":
            small()
            pipeline(.succeeded, passed)
            i.record?.mergeGate = gate(.ready, ReviewCI(state: "green"))
        case "out-of-date":
            pipeline(.succeeded, passed)
        case "not-reviewed", "mine-not-reviewed": unreviewed()
        case _ where name.hasPrefix("mine-send") || name.hasPrefix("mine-agent"): unreviewed()
        case "mine-two-steps":
            i.run?.steps[1].state = .failed
            i.run?.lines["{s1}"] = ["src/visitors/VisitorList.tsx", "12:9  error  'guest' is assigned a value but never used"]
        case "running":
            unreviewed()
            var r = run(["Install packages": 70, "Lint": 40, "Type check": 112], end: now - 95)
            r.steps[3].state = .running; r.steps[3].startedAt = now - 95; r.state = .running
            pipeline(.running, r)
            i.held = held(r, .running, now - 320, line: "PASS  src/visitors/pass.test.ts")
        case "long", "mine-long":
            i.pr.title = "Keep the visitor passes of every tower apart when a guard searches by phone number, name or vehicle plate"
            i.pr.source = "feature/keep-the-visitor-passes-of-every-tower-apart-when-a-guard-searches"
            i.run?.steps[0].name = "Install packages with the frozen lockfile and check the generated files"
            i.run?.steps[3].name = "Unit tests of the visitor, parcel and booking screens on both platforms"
            i.cards.append(card("c4", .shouldFix, "src/visitors/passes/components/VisitorPassSearchResultsWithTowerFilter.tsx", 1204, "The tower filter is read again for every row of the list although it never changes while the list is open", "Reading it once before the list is drawn keeps scrolling smooth on older phones and leaves one place to change it later."))
            i.record?.mergeGate = gate(.notReady, ci(.thisPR, "This PR changes VisitorPassSearchResultsWithTowerFilter.tsx and three more files the tests load"), others: other("Maximiliana Featherstonehaugh-Montgomery"))
        case "stopped":
            unreviewed()
            var r = run(["Install packages": 70, "Lint": 40], end: now - 40 * 60)
            r.steps[2].state = .canceled; r.steps[2].startedAt = now - 41 * 60; r.steps[2].completedAt = now - 40 * 60; r.state = .canceled
            pipeline(.canceled, r)
        case "mocha", "no-names", "many-tests":
            // The log is read as the page's reader reads it: Mocha names the failed tests after all the passing ones.
            var r = run(["Install packages": 70, "Lint": 40, "Type check": 112, "Unit tests": 188], failed: "Unit tests", end: end)
            r.take(PRReviewCIFacts.StepLog(name != "no-names" ? mochaLog : Array(mochaLog.prefix { !$0.hasPrefix("  1) ") })), step: "{s3}")
            if name == "many-tests" {
                r.tests["{s3}"] = ["returns the newest pass first", "keeps a pass of another tower out of the answer", "says when the pass has ended", "sorts by name", "finds a guest by phone", "opens the gate"].map { "P0: Visitor passes \u{203A} GET /visitor-passes \u{203A} \($0)" }
                r.failed["{s3}"] = 9
            }
            i.run = r
        case "mine-only-branch":
            // The review of a branch nobody opened a pull request for.
            small()
            i.pr.ref = PullRequestRef(workspace: "acme", repo: "mobile-app", id: -3)
            i.pr.title = "Branch feature/visitor-search"; i.pr.url = nil; i.pr.participants = []; i.pr.build = nil; i.pr.openedAt = nil
            i.run = nil; i.targetRun = nil
            i.record?.branch = "feature/visitor-search"; i.record?.target = "main"; i.record?.mergeGate = gate(.needsLook, ReviewCI(state: "none"))
        case "no-pipeline": small(); pipeline(nil, OpenedRun(answer: .none)); i.record?.mergeGate = gate(.needsLook, ReviewCI(state: "none"))
        case "unread", "mine-unread": unreviewed(); pipeline(.failed, OpenedRun(answer: .failed("Bitbucket did not answer (HTTP 502)")))
        case "files-unread": i.changes = PRChanges(files: [], commits: changes.commits, filesRead: false)
        case "new-commits": i.record?.head = older; i.outdated = true; i.behind = "2 new commits since the review"
        case "reviewing":
            i.record?.phase = .reviewing; i.record?.verdict = nil; i.record?.startedAt = now - 190; i.cards = []
        default: break
        }

        i.agent = FailureFixture.line(name, now: now)
        i.facts = OpenedRun.facts(i.run, build: i.pr.build, held: i.held)
        i.suggestion = ReviewSuggestion.make(record: i.record, currentHead: i.pr.head, pipeline: i.facts, cards: i.cards)
        func allowed(_ action: ReviewAction) -> ReviewGate { ReviewGate.check(action, record: i.record, currentHead: i.pr.head, pipeline: PipelineState(i.pr.build?.state), alreadyApproved: i.pr.myReview == .approved) }
        i.approve = allowed(.approve); i.requestChanges = allowed(.requestChanges)
        i.side = side(i, now)
        i.menu = .init(review: i.record?.phase == .done ? "Review again" : "Start review", canReview: true, hard: true, model: "Opus", hasReport: i.record?.phase == .done, canPin: true, lessons: 3, updated: "Read 1 min ago", muted: name == "muted" || name.hasSuffix("long") ? true : nil)
        return i
    }

    static func shown(_ name: String, now: Double = clock) -> Shown {
        let i = input(name, now: now)
        var out = Shown(state: .make(i), gate: i.approve, sheet: FailureFixture.sheet(name))
        switch name {
        case "files", "files-unread": out.ui.mode = .files
        case "commits": out.ui.mode = .commits
        case "reviewers": out.ui.mode = .reviewers
        case "branch": out.ui.mode = .branch
        case "report": out.ui.mode = .report
        case "menu": out.ui.menu = true
        case "confirm": if let record = i.record { out.confirm = ConfirmFacts(action: .approve, record: record, currentHead: i.pr.head, pipeline: i.facts, cards: i.cards, myOpen: 0) }
        default: break
        }
        return out
    }

    /// What Mocha prints: passing tests with words such as "error" in their names, the counts, then the failed test.
    static let mochaLog = ["> acme-api@1.0.0 test:p0", "> mocha --config .mocharc.p0.json", "", "  P0: Visitor passes"]
        + (1...180).map { "    \u{2714} P0: keeps pass \($0) for its tower" }
        + ["returns an error when the pass is not found", "refuses a pass that failed its check", "answers 400 when the phone is not the expected one"].map { "    \u{2714} P0: \($0) (41ms)" }
        + ["    GET /visitor-passes", "      1) returns the newest pass first", "", "", "  183 passing (48s)", "  1 failing", "",
           "  1) P0: Visitor passes", "       GET /visitor-passes", "         returns the newest pass first:", "",
           "      AssertionError [ERR_ASSERTION]: Expected values to be strictly equal:", "", "'pass-2' !== 'pass-7'", "",
           "      + expected - actual", "", "      -pass-2", "      +pass-7", "      ",
           "      at Context.<anonymous> (test/p0/visitorPasses.test.js:88:14)", "      at process.processImmediate (node:internal/timers:504:21)", "", "",
           "npm error Lifecycle script `test:p0` failed with error:", "npm error code 1"]

    // MARK: Pieces

    static let ref = PipelineRef(workspace: "acme", repo: "mobile-app", number: 482)
    static var runURL: URL? { URL(string: "https://bitbucket.org/acme/mobile-app/pipelines/results/482") }
    static let order = ["Install packages", "Lint", "Type check", "Unit tests", "Build the app", "Bundle check"]

    /// The steps that ran, one after the other up to `end`; the rest of the pipeline never started.
    static func run(_ took: [String: Double], failed: String? = nil, end: Double, tests: [String] = [], lines: [String] = []) -> OpenedRun {
        var r = OpenedRun(answer: .ready, ref: ref, state: failed == nil ? .succeeded : .failed, url: runURL, readAt: end + 30)
        var at = end - took.values.reduce(0, +)
        for (n, name) in order.enumerated() {
            var step = PipelineStep(id: "{s\(n)}", name: name, state: .queued)
            if let seconds = took[name] {
                step.state = name == failed ? .failed : .succeeded
                step.startedAt = at; at += seconds; step.completedAt = at
                if name == failed { r.tests[step.id] = tests; r.lines[step.id] = lines }
            } else { step.notRun = failed != nil }
            r.steps.append(step)
        }
        return r
    }

    static func held(_ r: OpenedRun, _ state: BuildState, _ created: Double, line: String? = nil) -> PipelineRun {
        PipelineRun(uuid: "{u}", ref: ref, state: state, branch: "feature/visitor-search", pullRequest: 201, selectorKey: "pull-requests:**", createdAt: created, steps: r.steps, logLine: line)
    }

    static func target(_ state: BuildState, at: Double) -> PipelineRun {
        PipelineRun(uuid: "{t}", ref: PipelineRef(workspace: "acme", repo: "mobile-app", number: 470), state: state, branch: "main", selectorKey: "branches:main", createdAt: at - 600, completedAt: at,
                    steps: [PipelineStep(id: "{t3}", name: "Unit tests", state: state, startedAt: at - 200, completedAt: at)])
    }

    static func ci(_ cause: ReviewCI.Cause, _ why: String) -> ReviewCI {
        ReviewCI(state: "red", head: head, covers: head, run: 482, failed: [.init(step: "Unit tests")], cause: cause, causeReason: why)
    }

    static func gate(_ stated: MergeGate, _ ci: ReviewCI, others: [GateOther] = []) -> GateFile {
        GateFile(stated: stated, pack: "mobile", reasons: stated == .notReady ? [GateReason(code: "open-blocking")] : [], ci: ci, coverage: nil, othersOpen: others, cannotVerify: [], packChecks: [], nitsNotShown: 0, risk: [], deepCheck: false)
    }

    /// Someone else's open comment, read the way a gate file is.
    static func other(_ name: String) -> [GateOther] {
        (try? JSONDecoder().decode([GateOther].self, from: Data(#"[{"id":7,"author":"\#(name)","severity":"minor"}]"#.utf8))) ?? []
    }

    static func card(_ id: String, _ severity: CommentSeverity, _ path: String, _ line: Int, _ title: String, _ body: String) -> SuggestedComment {
        SuggestedComment(id: id, severity: severity, path: path, line: line, title: title, body: body, include: true)
    }

    static let changes: PRChanges = {
        func f(_ path: String, _ added: Int, _ removed: Int, _ change: String = "modified") -> PRChangedFile { .init(path: path, change: change, added: added, removed: removed) }
        return PRChanges(files: [
            f("src/visitors/VisitorSearch.tsx", 182, 0, "added"), f("src/visitors/VisitorList.tsx", 74, 38), f("src/visitors/VisitorList.test.tsx", 61, 4),
            f("src/visitors/hooks/useVisitorQuery.ts", 48, 0, "added"), f("src/api/visitorApi.ts", 22, 9), f("src/components/SearchField.tsx", 14, 9),
            f("src/text/strings.ts", 8, 2), f("src/visitors/OldVisitorFilter.tsx", 0, 26, "removed"), f("src/visitors/VisitorRow.tsx", 6, 4),
            f("src/visitors/index.ts", 1, 1), f("src/components/ClearButton.tsx", 2, 1), f("src/theme/icons.ts", 1, 1), f("src/visitors/types.ts", 1, 1), f("src/visitors/VisitorBadge.tsx", 0, 0, "renamed")],
            commits: [.init(hash: "3f9a1c2", title: "Clear the search with one tap", when: "1 h ago"), .init(hash: "b81d044", title: "Search by phone number", when: "3 h ago"),
                      .init(hash: "77c0e9a", title: "Search by name", when: "4 h ago"), .init(hash: "0de51f3", title: "Add the search field", when: "5 h ago")])
    }()

    static func side(_ i: PullRequestDetailState.Input, _ now: Double) -> PullRequestDetailState.Side {
        typealias Row = PullRequestDetailState.SideRow
        func pr(_ id: Int, _ title: String, _ repo: String, mine: Bool = false, _ hours: Double, approved: Int = 0, build: BuildState? = .succeeded, answer: PRReview = .none) -> PullRequest {
            PullRequestsFixture.pr(id, title, repo, mine: mine, openedHours: hours, approved: approved, build: build, answer: answer, now: now)
        }
        let retry = pr(202, "Retry failed payments", "backend", 2)
        var rows = [Row(pr: i.pr, group: .needsYou, record: i.record, outdated: i.outdated, step: i.facts.failedSteps.first?.name, isBranch: i.pr.ref.id < 0),
                    Row(pr: retry, group: .needsYou, record: PullRequestsFixture.record(retry)), Row(pr: pr(205, "Parcel reminders", "backend", 3), group: .needsYou),
                    Row(pr: pr(206, "Booking slot limits", "backend", mine: true, 30, build: .running), group: .waitingOnAuthor), Row(pr: pr(105, "Clean up old logs", "backend", mine: true, 98, approved: 1), group: .waitingOnAuthor),
                    Row(pr: pr(203, "New empty screens", "mobile-app", 75, answer: .changesRequested), group: .waitingOnAuthor),
                    Row(pr: pr(207, "Guard shift notes", "backend", 5, build: .running), group: .needsYou)]
        for n in 0..<6 { rows.append(Row(pr: pr(220 + n, ["Move the guard list to pages", "Older token refresh", "Try a new map", "Split the notice service", "Shorter splash screen", "Night theme for passes"][n], "backend", 24 * Double(36 + n * 5)), group: .needsYou)) }
        let needs = WorkCounts.make(sessions: [], pullRequests: rows.map { WorkPullRequest($0.pr) }, runs: [], issues: [], now: now).pullRequestsNeedingYou
        return PullRequestDetailState.side(rows, needs: Set(needs), pins: [], selected: i.pr.id, query: "", now: now)
    }

    // MARK: The picture

    /// `pull-request <out.png> [--state name] [--size 980x620] [--light]`: the page under the window's own bar.
    static func picture(_ name: String) -> AnyView {
        let shown = shown(name)
        var actions = PullRequestDetailActions()
        actions.back = {}
        return AnyView(DashPicture(pane: .pullRequests) { ZStack(alignment: .top) {
            if name == "empty" {
                PullRequestDetailQuiet(title: "No pull requests to review", line: "Pull requests that ask for you show up here. You can also review a branch on this Mac.", showOld: .constant(false), actions: actions, button: ("Review a branch\u{2026}", {})) { _ in EmptyView() }
            } else { PullRequestDetailBoard(state: shown.state, ui: .constant(shown.ui), actions: actions, slots: .init(models: { AnyView(EmptyView()) })) }
            if let confirm = shown.confirm {
                PullRequestConfirmShade {
                    PRReviewActionQuestion(title: shown.state.title, author: "Alex Doe", facts: confirm, gate: shown.gate, cancel: {}, send: {})
                }
            }
            if let sheet = shown.sheet {
                PullRequestConfirmShade {
                    FailureSheet(state: sheet, text: .constant(shown.state.failed?.brief?.text { Redact.mask($0) } ?? ""))
                }
            }
        } })
    }
}
