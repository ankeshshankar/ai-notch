import Foundation
import ReviewCore

/// `AINotch --pull-request-page-check`: what one pull request's page says and offers in every state. Made-up data, no
/// network, nothing on the screen.
@MainActor
enum PullRequestDetailCheck {
    static func run() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        func state(_ name: String) -> PullRequestDetailState { PullRequestDetailFixture.shown(name).state }

        verdicts(expect, state)
        pipelines(expect, state)
        failedCard(expect, state)
        FailureAgentCheck.run(expect)
        reviews(expect, state)
        details(expect, state)
        confirms(expect)
        side(expect, state)
        print("pull request page: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }

    typealias Say = (Bool, String) -> Void
    typealias Named = (String) -> PullRequestDetailState

    private static func verdicts(_ expect: Say, _ state: Named) {
        let a = state("failed").verdict
        expect(a.face == .notYet && a.title.hasPrefix("Suggests: don"), "failed: suggests not yet (\(a.title))")
        expect(a.lines.first?.text == "1 thing must change: guests from other towers can be found", "failed: the first reason names what must change")
        expect(a.lines.contains { $0.text.hasPrefix("Unit tests failed") }, "failed: names the failing step")
        expect(a.lines.count <= 3, "at most three reasons")
        expect(a.approve == "Approve with 1 failing step", "failed: approve is offered and says what is wrong")
        expect(a.requestChanges && a.main == .requestChanges, "failed: request changes is the drawn one")
        let b = state("elsewhere").verdict
        expect(b.face == .approve && b.title == "Suggests: approve" && b.main == .approve, "elsewhere: suggests approve on a red pipeline the PR did not cause")
        let c = state("passed").verdict
        expect(c.face == .approve && c.approve == "Approve" && c.lines.first?.text == "All 6 pipeline steps passed", "passed: plain approve, all steps")
        let old = state("new-commits").verdict
        expect(old.face == .newCommits && old.approve == nil && !old.requestChanges && old.reviewAgain == "Review again", "new commits: neither button, Review again instead")
        expect(old.title == "New commits since this review", "new commits: says so")
        let late = state("out-of-date").verdict
        expect(late.lines.first?.text == "Out of date: the pipeline passed after this check" && late.approve == "Approve", "pipeline moved: out of date is said first, approve stays")
        expect(late.main == nil, "out of date: neither button is drawn as the main one")
        let none = state("not-reviewed")
        expect(none.verdict.face == .none && none.verdict.approve == nil && !none.verdict.requestChanges && none.verdict.main == nil, "not reviewed: no approve")
        expect(none.review.kind == .notReviewed && none.review.start == "Start review", "not reviewed: one Start review")
        expect(none.verdict.lines.first?.text == "Unit tests failed", "not reviewed: facts only")
        let mine = state("mine").verdict
        expect(mine.approve == nil && !mine.requestChanges && mine.note?.text == "For you only", "my own: nothing to approve")
        expect(state("reviewing").verdict.approve == nil, "while reviewing: no approve")
        // Every state: Approve is offered only on a finished review of the current commit that is not mine.
        for name in PullRequestDetailFixture.names {
            let i = PullRequestDetailFixture.input(name), v = PullRequestDetailState.make(i).verdict
            let may = i.record?.phase == .done && i.record?.verdict != nil && i.record?.own != true && ReviewGate.sameCommit(i.record?.head, i.pr.head)
            expect((v.approve != nil) == may && v.requestChanges == may, "\(name): buttons follow the review")
        }
    }

    private static func pipelines(_ expect: Say, _ state: Named) {
        let a = state("failed").pipeline
        expect(a.kind == .steps && a.steps.map(\.name) == PullRequestDetailFixture.order, "every step, in order")
        expect(a.steps.map(\.time) == ["1 min 10 s", "40 s", "1 min 52 s", "Failed after 3 min 8 s", "Did not run", "Did not run"], "each step's time or that it did not run (\(a.steps.map(\.time)))")
        expect(a.note == "Failed 12 min ago", "when it failed (\(a.note))")
        let f = a.steps[3].failure
        expect(a.steps.filter { $0.failure != nil }.count == 1, "only the failed step has an error")
        expect(f?.tests.count == 2 && f?.lines.first == "Expected 1 guest, received 0", "test names and error lines")
        expect(f?.cause == .related && f?.causeText == "Looks related: this PR changes VisitorList.tsx", "the cause, from the review (\(f?.causeText ?? "none"))")
        expect(f?.main == "main passed this step at 2:40\u{A0}PM" || f?.main?.hasPrefix("main passed this step at ") == true, "main's own run of the step")
        expect(f?.log?.absoluteString.hasSuffix("/pipelines/results/482/steps/%7Bs3%7D") == true, "a link to the step's log")
        let b = state("elsewhere").pipeline.steps[3].failure
        expect(b?.cause == .unrelated && b?.main?.hasPrefix("main fails at this step too") == true, "elsewhere: unrelated, main fails too")
        // Without the review's own word or a run on main nothing is guessed.
        var bare = PullRequestDetailFixture.input("failed")
        bare.record?.mergeGate?.ci?.cause = nil; bare.record?.mergeGate?.ci?.causeReason = nil; bare.targetRun = nil
        let unjudged = PullRequestDetailState.make(bare).pipeline.steps[3].failure
        expect(unjudged?.causeText == "The review did not check the cause" && unjudged?.main == nil, "an older review: the cause was not checked, main is not named")
        let plain = state("not-reviewed").pipeline.steps[3].failure
        expect(plain?.causeText.isEmpty == true && plain?.main != nil, "not reviewed: no cause, only the fact about main")
        expect(state("passed").pipeline.kind == .passed && state("passed").pipeline.steps.count == 6, "passed: one line, steps behind a click")
        let running = state("running").pipeline
        expect(running.kind == .steps && running.steps[3].state == .running && running.steps[4].time == "Waiting" && running.printed != nil, "running: the step it is on")
        let stopped = state("stopped").pipeline
        expect(stopped.steps[2].time == "Stopped after 1 min" && stopped.steps[3].time == "Did not run", "stopped: where, and what never ran (\(stopped.steps.map(\.time)))")
        expect(state("no-pipeline").pipeline.kind == .none, "no pipeline has run")
        if case .unread = state("unread").pipeline.kind {} else { expect(false, "couldn't read the pipeline is said") }
        var gone = PullRequestDetailFixture.input("unread")
        gone.run = OpenedRun(answer: .notFound)
        if case .unread(let why) = PullRequestDetailState.make(gone).pipeline.kind { expect(why.contains("not among the newest"), "a run that can't be found says so") } else { expect(false, "not found is said") }
        // Mocha's log: the failed test and its error, never one of the passing lines before them.
        let mocha = state("mocha").pipeline.steps[3].failure
        expect(mocha?.count == "1 test failed" && mocha?.tests == ["P0: Visitor passes \u{203A} GET /visitor-passes \u{203A} returns the newest pass first"] && mocha?.more == 0, "mocha: how many failed and which (\(mocha?.tests ?? []))")
        expect(mocha?.lines == ["AssertionError [ERR_ASSERTION]: Expected values to be strictly equal:", "'pass-2' !== 'pass-7'"] && mocha?.over == nil, "mocha: the error (\(mocha?.lines ?? []))")
        let unnamed = state("no-names").pipeline.steps[3].failure
        expect(unnamed?.count == "1 test failed" && unnamed?.tests.isEmpty == true && unnamed?.over == "The log doesn\u{2019}t name the failing test. Its last lines:" && unnamed?.lines.last == "1 failing", "a log cut before the names says so (\(unnamed?.lines ?? []))")
        expect((unnamed?.lines ?? ["\u{2714}"]).allSatisfy { !$0.contains("\u{2714}") && !$0.contains("passing") }, "no passing test is shown as the evidence")
        var many = PullRequestDetailFixture.input("mocha")
        many.run?.tests["{s3}"] = (1...9).map { "test \($0)" }; many.run?.failed["{s3}"] = 12
        many.facts = OpenedRun.facts(many.run, build: many.pr.build, held: nil)
        let lots = PullRequestDetailState.make(many).pipeline.steps[3].failure
        expect(lots?.count == "12 tests failed" && lots?.tests.count == 6 && lots?.more == 6, "many failed tests: six names and how many more")
        // A log that could not be read is no empty error.
        var noLog = PullRequestDetailFixture.input("failed")
        noLog.run?.tests = [:]; noLog.run?.lines = [:]; noLog.run?.noLog = true
        noLog.facts = OpenedRun.facts(noLog.run, build: noLog.pr.build, held: nil)
        expect(PullRequestDetailState.make(noLog).pipeline.steps[3].failure?.note == "The log couldn\u{2019}t be read", "no log: said")
    }

    /// The red card of my own failed pull request, and "Run again", which only opens Bitbucket.
    private static func failedCard(_ expect: Say, _ state: Named) {
        let mine = state("mine")
        expect(mine.failed?.title == "Unit tests failed" && mine.failed?.line == "2 tests failed, 12 min ago", "mine, failed: what and when (\(mine.failed?.title ?? "none"), \(mine.failed?.line ?? ""))")
        expect(mine.failed?.run == PullRequestDetailFixture.runURL && mine.failed?.run != nil, "Run again opens the failed run's own page")
        expect(mine.failed?.run?.host == "bitbucket.org" && SafeLink.checked(mine.failed?.run, for: .bitbucket) != nil, "Run again is a Bitbucket page the app may open")
        expect(PRDetailFailed.runHelp.hasPrefix("Opens the failed pipeline in Bitbucket.") && PRDetailFailed.runHelp.contains("Nothing is started from here"), "Run again says it opens Bitbucket")
        expect(!mine.showsVerdict && mine.failed?.reasons.map(\.text) == ["The review suggests: not ready yet", "1 thing must change: guests from other towers can be found", "Sam Poe\u{2019}s comment is still open"], "mine, reviewed: one card with the review's other reasons (\(mine.failed?.reasons.map(\.text) ?? []))")
        expect(state("mine-not-reviewed").failed?.reasons == [] && !state("mine-not-reviewed").showsVerdict, "mine, not reviewed: one card, nothing said twice")
        var newer = PullRequestDetailFixture.input("mine")
        newer.outdated = true; newer.behind = "2 new commits since the review"
        expect(PullRequestDetailState.make(newer).showsVerdict && PullRequestDetailState.make(newer).verdict.reviewAgain == "Review again", "mine, new commits: Review again stays")
        let two = state("mine-two-steps").failed
        expect(two?.title == "2 steps failed" && two?.line == "Lint, Unit tests, 12 min ago", "two failed steps are both named (\(two?.line ?? "none"))")
        expect(state("mine-unread").failed?.title == "The pipeline failed", "steps not read: only that it failed (\(state("mine-unread").failed?.line ?? "none"))")
        for name in PullRequestDetailFixture.names where !name.hasPrefix("mine") { expect(state(name).failed == nil && state(name).showsVerdict, "\(name): someone else's pull request has no red card") }
        var green = PullRequestDetailFixture.input("mine")
        green.facts = PipelineFacts(state: .passed)
        expect(PullRequestDetailState.make(green).failed == nil, "mine, passed: no red card")
        // What the button does: the page address and nothing else.
        var opened: [URL] = []
        var actions = PullRequestDetailActions()
        actions.open = { opened.append($0) }
        if let run = mine.failed?.run { actions.open(run) }
        expect(opened.map(\.absoluteString) == ["https://bitbucket.org/acme/mobile-app/pipelines/results/482"], "Run again hands over one address")
    }

    private static func reviews(_ expect: Say, _ state: Named) {
        let r = state("failed").review
        expect(r.kind == .ready && r.findings.count == 3 && r.findings[0].must && !r.findings[1].must, "findings: must change first")
        expect(r.counts == "1 must change, 2 small", "the count (\(r.counts))")
        expect(r.findings[0].place == "visitorApi.ts:31" && r.findings[0].url != nil, "file and line, with a link")
        expect(r.post == "Post 3 comments" && r.canPost && r.postNote == "Nothing is posted until you confirm.", "post says it asks first")
        let written = "\u{1F7E2} **Low \u{2014} The `limit` is never read**\n\nPass `limit` on.\n\n**Fix:** use it."
        expect(PullRequestDetailState.plain(written, under: "The `limit` is never read") == "Pass limit on.\nFix: use it.", "a comment without marks, title said once")
        expect(PullRequestDetailState.plain("Two calls race.\nThe last one wins.", under: "Search") == "Two calls race.\nThe last one wins.", "a plain comment stays whole")
        let mine = state("mine").review
        expect(mine.post == nil && !mine.canPost, "my own: nothing to post")
        if case .running = state("reviewing").review.kind {} else { expect(false, "reviewing: running") }
        expect(state("reviewing").review.cancel == "Stop review", "reviewing: can be stopped")
    }

    private static func details(_ expect: Say, _ state: Named) {
        let d = state("files").details
        expect(d.filesWord == "14" && d.fileRows[0].tag == "New" && d.fileRows[7].tag == "Deleted" && d.added == 420, "changed files (\(d.filesWord), +\(d.added))")
        expect(d.commitsWord == "4" && d.approvals == 1 && d.reviewers.count == 2 && d.commit == "3f9a1c2", "commits, reviewers, commit")
        let unread = state("files-unread").details
        expect(unread.files == .unread && unread.filesWord == "not read" && unread.commitsWord == "4", "files that could not be read are never 0")
        var off = PullRequestDetailFixture.input("failed")
        off.changes = nil
        expect(PullRequestDetailState.make(off).details.filesWord == "reading", "before the answer: reading")
        off.changesUnread = true
        expect(PullRequestDetailState.make(off).details.filesWord == "not read", "nothing answered: not read")
    }

    private static func confirms(_ expect: Say) {
        let c = PullRequestDetailFixture.shown("confirm").confirm
        let texts = c?.cautions.map(\.text) ?? []
        expect(texts.first == "Unit tests failed", "confirm: the failing step first (\(texts))")
        expect(texts.contains("Build the app, Bundle check"), "confirm: what never ran")
        expect(texts.contains { $0.hasPrefix("Must change: Guests from other towers") }, "confirm: what must change")
        expect(texts.contains("Sam Poe\u{2019}s comment is still open"), "confirm: open comments")
        expect(texts.contains("The review suggests: don\u{2019}t approve yet"), "confirm: against the suggestion")
        expect(c?.hasWarnings == true, "confirm: warns")
        let late = PullRequestDetailFixture.input("out-of-date")
        if let record = late.record {
            let facts = ConfirmFacts(action: .approve, record: record, currentHead: late.pr.head, pipeline: late.facts, cards: late.cards)
            expect(facts.cautions.contains { $0.kind == .outOfDate && $0.value == "The pipeline passed after this check" }, "confirm: a suggestion that is out of date")
        }
        expect(PRReviewActionQuestion.sentence(.blocked(ReviewGate.staleText)) == "New commits since this review.", "a refusal is a sentence")
    }

    private static func side(_ expect: Say, _ state: Named) {
        let s = state("failed").side
        expect(s.groups.map(\.title) == ["Yours to fix or review", "Not ready yet", "Waiting on others"] && s.old.count == 6, "the list: three groups, old ones apart (\(s.groups.map(\.title)))")
        expect(s.groups[0].items.map(\.line) == ["Reviewed, tests passed", "Not reviewed"], "needs you: a few words each (\(s.groups[0].items.map(\.line)))")
        expect(s.groups[2].items.map(\.line) == ["Tests are running", "Needs one approval", "Author is fixing"], "waiting: a few words each (\(s.groups[2].items.map(\.line)))")
        expect(s.groups[1].items.map(\.line) == ["Unit tests failed", "Tests are running"], "not ready yet: someone else\u{2019}s, not counted and not lost (\(s.groups[1].items.map(\.line)))")
        expect(s.selected == state("failed").id, "the open one is marked")
        // An unchanged second is an unchanged page: the board is not drawn again.
        var later = PullRequestDetailFixture.input("failed")
        let before = PullRequestDetailState.make(later)
        later.now += 1
        expect(PullRequestDetailState.make(later) == before, "a second later the page is the same value")
    }
}
