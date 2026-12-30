import NotchCore
import XCTest
@testable import DashCore

final class WorkCountsTests: XCTestCase {
    let now: Double = 10_000_000
    let day: Double = 86_400

    private func pr(_ n: Int, mine: Bool = false, draft: Bool = false, tests: WorkTests = .passed, run: String? = nil, answer: WorkAnswer = .none, changes: Bool = false,
                    merge: Bool = false, days: Double = 2, updated: Double = 0, branch: String? = nil) -> WorkPullRequest {
        .init(id: "ws/app#\(n)", repo: "ws/app", number: n, branch: branch ?? "feat/\(n)", title: "PR \(n)", mine: mine, isDraft: draft, tests: tests, testRun: run, answer: answer,
              changesAsked: changes, readyToMerge: merge, openedAt: now - days * day, updatedAt: now - updated * day)
    }
    private func run(_ id: String, mine: Bool = true, lane: String? = nil, branch: String? = nil, pr: Int? = nil, state: WorkTests = .failed, kind: WorkCounts.Failure.Kind = .tests, ago: Double = 600, by: [String] = []) -> WorkRun {
        .init(id: id, repo: "ws/app", title: id, mine: mine, lane: lane ?? id, branch: branch, pullRequest: pr, state: state, kind: kind, startedAt: now - ago - 60, finishedAt: now - ago, startedBy: by)
    }
    private func session(_ id: String, _ phase: Phase, failed: Bool = false) -> SessionState {
        var s = SessionState(id: id, cwd: "/w/\(id)", now: now - 100); s.phase = phase
        if failed { s.failure = "api_error"; s.finishedAt = now - 50; s.failedAt = now - 50 }
        return s
    }
    private func make(_ prs: [WorkPullRequest] = [], runs: [WorkRun] = [], sessions: [SessionState] = [], issues: [WorkIssue] = [], production: Int = 0, closed: Set<String> = [],
                      places: [String: WorkCounts.Place] = [:], hidden: Set<String> = []) -> WorkCounts {
        .make(sessions: sessions, pullRequests: prs, runs: runs, issues: issues, production: production, closed: closed, places: places, hidden: hidden, now: now)
    }

    /// The old rule counted every unanswered request, red and 90 days old included.
    func testOnlyReadyRequestsCountAndTheRestStay() {
        let c = make([pr(1), pr(2, tests: .failed, days: 90), pr(3, draft: true), pr(4, tests: .running), pr(5, tests: .stopped), pr(6, tests: .unknown), pr(7, days: 31), pr(8, answer: .approved), pr(9, answer: .changesRequested)])
        XCTAssertEqual(c.toReview, ["ws/app#1"])
        XCTAssertEqual(c.notReady.count, 6, "requests outside the rule are kept")
        func why(_ n: Int) -> [NotReady]? { c.notReady.first { $0.id == "ws/app#\(n)" }?.why }
        XCTAssertEqual(why(2), [.testsFailed, .old(days: 90)])
        XCTAssertEqual(why(3), [.draft])
        XCTAssertEqual(why(4), [.testsRunning])
        XCTAssertEqual(why(5), [.testsStopped])
        XCTAssertEqual(why(6), [.testsUnknown], "no result is not a pass")
        XCTAssertEqual(why(7), [.old(days: 31)])
        XCTAssertEqual(c.approved, ["ws/app#8"]); XCTAssertEqual(c.authorFixing, ["ws/app#9"])
        XCTAssertEqual(c.needsYou, 0, "a review request is not in Needs you")
    }

    /// Every agent that looks stuck is one thing, unless its chat is gone or already counts as waiting.
    func testStuckAgents() {
        func stop(_ s: String, _ agent: String?, _ ago: Double) -> AgentStop { .init(kind: .stuck, session: s, agent: agent, name: "n", chat: s, since: now - ago) }
        let c = WorkCounts.make(sessions: [session("a", .waiting), session("b", .working)], pullRequests: [], runs: [], issues: [], stuck: [stop("b", nil, 700), stop("b", "x", 900), stop("a", "y", 800), stop("a", nil, 800), stop("gone", nil, 900)], now: now)
        XCTAssertEqual(c.stuck.map { "\($0.session)/\($0.agent ?? "")" }, ["b/x", "a/y", "b/"])
        XCTAssertEqual(c.needsYou, 4)
    }

    func testThirtyDaysIsFromTheOpeningNotTheLastChange() {
        XCTAssertEqual(ReviewRule.reasons(pr(1, days: 29.9), now: now), [])
        XCTAssertEqual(ReviewRule.reasons(pr(1, days: 30, updated: 0.1), now: now), [.old(days: 30)])
        var unknown = pr(1); unknown.openedAt = nil; unknown.updatedAt = now - 40 * day
        XCTAssertEqual(ReviewRule.reasons(unknown, now: now), [.old(days: 40)])
        XCTAssertNil(ReviewRule.reasons(pr(1, mine: true), now: now))
    }

    /// An open production alert, an agent that waits, one stopped by an error and failed work: each is something to act on.
    func testNeedsYouIsProductionAgentsAndFailures() {
        let c = make([pr(1, mine: true, tests: .failed), pr(2)], runs: [run("dep", lane: "deploy", kind: .deploy)],
                     sessions: [session("a", .waiting), session("b", .working), session("c", .idle, failed: true), session("d", .idle)], issues: [.init(id: "A-1", inProgress: true, updatedAt: now - 9 * day)], production: 3)
        XCTAssertEqual(c.agents, ["a"]); XCTAssertEqual(c.stopped.map(\.session), ["c"])
        XCTAssertEqual(Set(c.failures.map(\.id)), ["ws/app#1", "dep"])
        XCTAssertEqual(c.failures.first { $0.id == "dep" }?.kind, .deploy)
        XCTAssertEqual(c.needsYou, 5, "three open alerts are one item"); XCTAssertEqual(c.toReviewCount, 1); XCTAssertEqual(c.oldIssuesCount, 1)
        XCTAssertEqual(c.pullRequestsNeedingYou, ["ws/app#1", "ws/app#2"])
        XCTAssertEqual(make(production: 0).needsYou, 0)
    }

    func testAStoppedAgentLeavesWhenItGoesOnIsClosedOrHidden() {
        let stopped = session("c", .idle, failed: true)
        let c = make(sessions: [stopped])
        XCTAssertEqual(c.needsYou, 1)
        XCTAssertEqual(make(sessions: [stopped], closed: ["c"]).needsYou, 0)
        XCTAssertEqual(make(sessions: [stopped], hidden: [c.stopped[0].id]).needsYou, 0)
        var again = stopped; again.failedAt = now - 10
        XCTAssertEqual(make(sessions: [again], hidden: [c.stopped[0].id]).needsYou, 1, "a later error is a new one")
        // The hook clears the failure with the next prompt; until then a running turn is no stopped agent either.
        var on = stopped; on.phase = .working
        XCTAssertEqual(make(sessions: [on]).needsYou, 0)
        var next = stopped; next.failure = nil; next.failedAt = nil
        XCTAssertEqual(make(sessions: [next]).needsYou, 0)
        var older = session("z", .idle, failed: true); older.failedAt = now - 500
        XCTAssertEqual(make(sessions: [older, stopped]).stopped.map(\.session), ["c", "z"])
    }

    func testAFailedStepAndItsStoppedAgentCountOnce() {
        let stopped = session("c", .idle, failed: true), red = pr(1, mine: true, tests: .failed)
        let here = ["c": WorkCounts.Place(repo: "WS/app", branch: "feat/1")]
        let c = make([red], sessions: [stopped], places: here)
        XCTAssertEqual(c.needsYou, 1); XCTAssertTrue(c.stopped.isEmpty); XCTAssertEqual(c.failures[0].stopped.map(\.session), ["c"])
        XCTAssertEqual(make(runs: [run("r", branch: "feat/1")], sessions: [stopped], places: here).needsYou, 1, "a run with no pull request too")
        // Tests and a deploy of one branch are two failures; the agent belongs to one of them.
        XCTAssertEqual(make([red], runs: [run("d", branch: "feat/1", kind: .deploy)], sessions: [stopped], places: here).needsYou, 2)
        XCTAssertEqual(make([red], sessions: [stopped], places: ["c": .init(repo: "ws/app", branch: "feat/2")]).needsYou, 2, "another branch is other work")
        XCTAssertEqual(make([red], sessions: [stopped], places: ["c": .init(repo: "ws/web", branch: "feat/1")]).needsYou, 2, "another repository is other work")
        XCTAssertEqual(make(runs: [run("r", branch: "main")], sessions: [stopped], places: ["c": .init(repo: "ws/app", branch: "main")]).needsYou, 2, "a branch everyone shares ties nothing")
        XCTAssertEqual(make([red], sessions: [stopped]).needsYou, 2, "not known: both stay")
        // Hiding the item hides both; hiding only the failure leaves the agent.
        XCTAssertEqual(make([red], sessions: [stopped], places: here, hidden: c.failures[0].hides).needsYou, 0)
        XCTAssertEqual(make([red], sessions: [stopped], places: here, hidden: ["ws/app#1"]).stopped.map(\.session), ["c"])
        // An agent that waits on that branch asks its own question.
        XCTAssertEqual(make([red], sessions: [session("c", .waiting)], places: here).needsYou, 2)
    }

    /// One red pipeline shows as a pull request status, a run and the app build it started: one failure.
    func testOneFailureCountsOnce() {
        let red = pr(1, mine: true, tests: .failed, run: "r1")
        let c = make([red, red], runs: [run("r1", pr: 1), run("r2", branch: "feat/1"), run("r3", pr: 1), run("build", kind: .build, by: ["r1"])])
        XCTAssertEqual(c.failures.map(\.id), ["ws/app#1"])
        XCTAssertEqual(make(runs: [run("r1"), run("build", kind: .build, by: ["r1"])]).failures.map(\.id), ["r1"])
        // A deploy from that branch is its own failure.
        XCTAssertEqual(make([red], runs: [run("d", branch: "feat/1", kind: .deploy)]).failures.count, 2)
    }

    func testARerunClearsTheFailure() {
        XCTAssertEqual(make(runs: [run("old", lane: "L", ago: 900), run("new", lane: "L", state: .passed, ago: 100)]).needsYou, 0)
        XCTAssertEqual(make(runs: [run("old", lane: "L", ago: 900), run("new", lane: "L", state: .running, ago: 100)]).needsYou, 0)
        XCTAssertEqual(make(runs: [run("old", lane: "L", state: .passed, ago: 900), run("new", lane: "L", ago: 100)]).needsYou, 1)
        XCTAssertEqual(make(runs: [run("theirs", mine: false)]).needsYou, 0)
        XCTAssertEqual(make(runs: [run("yesterday", ago: WorkCounts.loneRunFor + 1)]).needsYou, 0)
    }

    func testHiddenLeavesEveryCount() {
        let c = make([pr(1, mine: true, tests: .failed)], runs: [run("d", kind: .deploy)], hidden: ["ws/app#1", "d"])
        XCTAssertEqual(c.needsYou, 0); XCTAssertTrue(c.pullRequestsNeedingYou.isEmpty)
        XCTAssertEqual(c.yoursToMove, ["ws/app#1"], "still on the page")
    }

    func testWaitingOnOthers() {
        let c = make([pr(1, mine: true), pr(2, mine: true, tests: .running), pr(3, mine: true, draft: true), pr(4, mine: true, changes: true), pr(5, mine: true, merge: true), pr(6, mine: true, tests: .failed),
                      pr(7, answer: .changesRequested), pr(8, answer: .approved)])
        XCTAssertEqual(Set(c.yoursInReview), ["ws/app#1", "ws/app#2"]); XCTAssertEqual(c.waitingOnOthers, 3)
        XCTAssertEqual(Set(c.yoursToMove), ["ws/app#3", "ws/app#4", "ws/app#5"])
        // Every pull request is in exactly one place.
        let all = c.pullRequestsNeedingYou + c.notReady.map(\.id) + c.yoursInReview + c.authorFixing + c.yoursToMove + c.approved
        XCTAssertEqual(all.count, 8); XCTAssertEqual(Set(all).count, 8)
    }

    func testOldIssues() {
        func i(_ id: String, _ going: Bool, _ days: Double?) -> WorkIssue { .init(id: id, inProgress: going, updatedAt: days.map { now - $0 * day }) }
        let c = make(issues: [i("A-1", true, 7), i("A-2", true, 6.9), i("A-3", false, 30), i("A-4", true, 20), i("A-5", true, nil)])
        XCTAssertEqual(c.oldIssues, ["A-4", "A-1"]); XCTAssertEqual(c.oldIssuesCount, 2); XCTAssertEqual(c.needsYou, 0)
    }

    /// Seven days from when the tests failed, not from the last change; an old one is kept, never counted.
    func testFailedTestsOfAPullRequestCountForSevenDays() {
        let week = WorkCounts.failedTestsFor
        func red(failed: Double? = nil, updated: Double = 0, run: String? = nil) -> WorkPullRequest {
            var p = pr(1, mine: true, tests: .failed, run: run, days: 90, updated: updated); p.testsFailedAt = failed.map { now - $0 }; return p
        }
        func check(_ p: WorkPullRequest, _ runs: [WorkRun] = [], counts: Bool, _ why: String, line: UInt = #line) {
            let c = make([p], runs: runs)
            XCTAssertEqual(c.needsYou, counts ? 1 : 0, why, line: line)
            XCTAssertEqual(c.pullRequestsNeedingYou, counts ? [p.id] : [], why, line: line)
            XCTAssertEqual(c.oldFailures.map(\.id), counts ? [] : [p.id], why, line: line)
            XCTAssertEqual(c.yoursToMove, counts ? [] : [p.id], why, line: line)
        }
        XCTAssertEqual(week, 7 * day)
        check(red(failed: week - 1, updated: 40), counts: true, "just under")
        check(red(failed: week), counts: false, "seven days")
        check(red(failed: week + 1), counts: false, "just over, though it was changed today")
        check(red(run: "r"), [run("r", pr: 1, ago: week - 1)], counts: true, "by its run, just under")
        check(red(run: "r"), [run("r", pr: 1, ago: week + 1)], counts: false, "by its run, just over")
        // No failure time: the last update. Neither: it stays.
        check(red(updated: 6.9), counts: true, "last update under"); check(red(updated: 7.1), counts: false, "last update over")
        var none = red(); none.updatedAt = 0
        check(none, counts: true, "nothing known")
        // A new failed run on an old pull request, told by its mark or only by the list of runs, and one item either way.
        check(red(failed: 60, updated: 40), counts: true, "failed again")
        let old = red(failed: week + 1, updated: 40, run: "r")
        check(old, [run("r", lane: "L", pr: 1, ago: week + 1), run("r2", lane: "L", pr: 1, ago: 60)], counts: true, "run again and failed")
        XCTAssertEqual(make([old], runs: [run("r2", pr: 1, ago: 60)]).failures.first?.run, "r2")
        check(old, [run("r", lane: "L", pr: 1, ago: week + 1), run("r2", lane: "L", state: .running, ago: 60)], counts: false, "running again is no failure yet")
        check(old, [run("other", branch: "feat/2", pr: 2, ago: 2 * day)], counts: false, "another pull request's run")
    }

    /// Only failed tests of a pull request age out.
    func testAnOldFailureTakesNothingElseWithIt() {
        var old = pr(1, mine: true, tests: .failed); old.testsFailedAt = now - 30 * day
        var stopped = session("s", .idle, failed: true); stopped.failedAt = now - 30 * day
        let c = make([old], runs: [run("d", branch: "feat/1", kind: .deploy)], sessions: [stopped, session("w", .waiting)], production: 1, places: ["s": .init(repo: "ws/app", branch: "feat/1")])
        XCTAssertEqual(c.failures.map(\.id), ["d"], "its deploy counts")
        XCTAssertEqual(c.needsYou, 4 - c.failures[0].stopped.count); XCTAssertEqual(c.stopped.count + c.failures[0].stopped.count, 1)
        XCTAssertEqual(make([old], sessions: [stopped], places: ["s": .init(repo: "ws/app", branch: "feat/1")]).stopped.map(\.session), ["s"], "its stopped agent counts by itself")
        XCTAssertEqual(make([old], hidden: ["ws/app#1"]).oldFailures, [])
    }

    /// Hiding by the failure's own name: the same pull request's next failure is another one.
    func testAHiddenPullRequestComesBackWhenItFailsAgain() {
        var red = pr(1, mine: true, tests: .failed)
        red.testKey = "a"
        let mark = make([red]).failures[0].mark
        XCTAssertEqual(make([red], hidden: [mark]).needsYou, 0); XCTAssertEqual(make([red], hidden: [mark]).yoursToMove, ["ws/app#1"])
        red.updatedAt = now
        XCTAssertEqual(make([red], hidden: [mark]).needsYou, 0, "a comment is no new failure")
        red.testKey = "b"
        XCTAssertEqual(make([red], hidden: [mark]).needsYou, 1); XCTAssertEqual(make([red], hidden: [mark]).yoursToMove, [])
        XCTAssertEqual(make(runs: [run("d")]).failures[0].mark, "d")
    }

    /// A prompt that can be answered from here counts even before its session says that it waits, and once.
    func testAPendingPromptIsAnAgentThatWaits() {
        let c = WorkCounts.make(sessions: [session("a", .waiting), session("b", .working), session("c", .idle, failed: true)], pullRequests: [], runs: [], issues: [], asking: ["a", "b", "c", "x"], now: now)
        XCTAssertEqual(Set(c.agents), ["a", "b", "c", "x"]); XCTAssertEqual(c.agents.count, 4); XCTAssertEqual(c.stopped, []); XCTAssertEqual(c.needsYou, 4)
    }

    func testASnoozeQuietsOnlyWhatWasOpen() {
        let old = WorkAlert(id: "m:1", startedAt: now - 600), new = WorkAlert(id: "m:2", startedAt: now + 60), dateless = WorkAlert(id: "i:1", startedAt: nil)
        let snooze = WorkSnooze(from: now, until: now + 3600, known: ["m:1", "i:1"])
        func ids(_ at: Double, _ s: WorkSnooze? = nil) -> [String] { WorkSnooze.asking([old, new, dateless], snooze: s ?? snooze, now: at).map(\.id) }
        XCTAssertEqual(ids(now + 120), ["m:2"], "one that opened during the snooze counts")
        XCTAssertEqual(ids(now + 3600), ["m:1", "m:2", "i:1"], "all of them when it ends")
        XCTAssertEqual(WorkSnooze.asking([old, new], snooze: nil, now: now), [old, new])
        XCTAssertEqual(WorkSnooze.asking([WorkAlert(id: "m:9", startedAt: now - 5)], snooze: snooze, now: now + 30).count, 1, "one nobody had seen yet counts")
        XCTAssertEqual(WorkSnooze.asking([WorkAlert(id: "m:1", startedAt: now + 5)], snooze: snooze, now: now + 30).count, 1, "opened again, it is new")
        XCTAssertEqual(ids(now + 120, WorkSnooze(from: now, until: now + 3600, known: nil)), ["m:2"])
    }
}
