import XCTest
@testable import ReviewCore

final class ReviewQueueTests: XCTestCase {
    private let key = "acme/web-app#7"
    private let a = "aaaaaaaaaaaa1111", b = "bbbbbbbbbbbb2222", c = "cccccccccccc3333"

    private func done(_ head: String, finished: Double, own: Bool = false) -> ReviewRecord {
        var r = ReviewRecord(key: key, head: head, phase: .done, auto: true, queuedAt: 1)
        r.verdict = .approve; r.finishedAt = finished; r.sessionID = "s-" + head.prefix(1)
        if own { r.own = true }
        return r
    }

    private func running(_ head: String, follow: Bool = false, own: Bool = false) -> ReviewRecord {
        var r = ReviewRecord(key: key, head: head, phase: .reviewing, auto: true, queuedAt: 1)
        r.startedAt = 2
        if follow { r.baseHead = "old" }
        if own { r.own = true }
        return r
    }

    private func progress(total: Int, done count: Int, step: String = "reviewers", checked: Bool = false, gate: Bool = false) -> ReviewProgress {
        let rows = (0..<total).map { i in
            ReviewerRowInfo(area: "a\(i)", chunk: 1, chunks: 1, state: i < count ? .done : .running, filesGiven: 1, filesReported: nil, findings: nil)
        }
        var p = ReviewProgress(kind: .full, steps: [ReviewStepRow(id: step, title: step, state: .current, fact: nil)], reviewers: rows, filesTotal: 0,
                               filesReported: 0, liveFindings: ReportedFindings(), checked: checked, activity: nil)
        p.gateWritten = gate
        return p
    }

    // MARK: Rule 1: decided at start

    func testAFollowUpOnTheFinishedBaseOnceItExists() {
        var ledger = ReviewLedger()
        // Queued while A ran: no finished review then, a full one.
        XCTAssertEqual(ReviewPolicy.plan(key: key, head: b, ledger: ledger), .full)
        // At its turn A has finished: the same call now says follow-up.
        ledger.set(done(a, finished: 10))
        guard case .followUp(let base) = ReviewPolicy.plan(key: key, head: b, ledger: ledger) else { return XCTFail("expected a follow-up") }
        XCTAssertEqual(base.head, a)
    }

    func testAFullRequestStaysFullAtStart() {
        var ledger = ReviewLedger()
        ledger.set(done(a, finished: 10))
        XCTAssertEqual(ReviewPolicy.plan(key: key, head: b, ledger: ledger, full: true), .full)
    }

    func testARebasedBaseIsNotFollowedUp() {
        var ledger = ReviewLedger()
        ledger.set(done(a, finished: 10))
        XCTAssertEqual(ReviewPolicy.plan(key: key, head: b, ledger: ledger, ancestry: [a: false]), .full)
        // Unknown ancestry keeps today's behaviour.
        XCTAssertNotEqual(ReviewPolicy.plan(key: key, head: b, ledger: ledger, ancestry: [:]), .full)
        XCTAssertNotEqual(ReviewPolicy.plan(key: key, head: b, ledger: ledger, ancestry: [a: true]), .full)
    }

    func testAnOlderAncestorBaseIsUsedWhenTheNewestIsNotOne() {
        var ledger = ReviewLedger()
        ledger.set(done(a, finished: 10))
        ledger.set(done(b, finished: 20))
        guard case .followUp(let base) = ReviewPolicy.plan(key: key, head: c, ledger: ledger, ancestry: [b: false, a: true]) else { return XCTFail("expected a follow-up") }
        XCTAssertEqual(base.head, a)
        XCTAssertEqual(ReviewPolicy.plan(key: key, head: c, ledger: ledger, ancestry: [b: false, a: false]), .full)
    }

    func testACancelledOrFailedRunIsNoBase() {
        var ledger = ReviewLedger()
        var cancelled = done(a, finished: 10); cancelled.phase = .cancelled; cancelled.supersededBy = b
        ledger.set(cancelled)
        XCTAssertEqual(ReviewPolicy.plan(key: key, head: b, ledger: ledger), .full)
    }

    // MARK: Rule 2: one waiting review per pull request

    func testTheNewerWaitingReviewKeepsEveryIntent() {
        let old = WaitingReview(key: key, head: a, auto: false, full: true, own: false)
        let new = WaitingReview(key: key, head: b, auto: true)
        let merged = ReviewQueueRules.merged(old: old, new: new)
        XCTAssertEqual(merged.head, b)
        XCTAssertFalse(merged.auto, "a manual request stays manual")
        XCTAssertTrue(merged.full, "a full request stays full")
        XCTAssertTrue(ReviewQueueRules.merged(old: WaitingReview(key: key, head: a, auto: true, own: true), new: new).own)
        XCTAssertTrue(ReviewQueueRules.merged(old: WaitingReview(key: key, head: a, auto: true), new: WaitingReview(key: key, head: b, auto: true)).auto)
    }

    // MARK: Rule 3: a new commit while a review runs

    func testStageOfARunFromItsProgress() {
        XCTAssertEqual(ReviewQueueRules.stage(of: nil), .unknown)
        XCTAssertEqual(ReviewQueueRules.stage(of: progress(total: 0, done: 0, step: "reading")), .early)
        XCTAssertEqual(ReviewQueueRules.stage(of: progress(total: 0, done: 0, step: "listing")), .early)
        XCTAssertEqual(ReviewQueueRules.stage(of: progress(total: 9, done: 0)), .early)
        XCTAssertEqual(ReviewQueueRules.stage(of: progress(total: 9, done: 4)), .early, "4 of 9 is fewer than half")
        XCTAssertEqual(ReviewQueueRules.stage(of: progress(total: 9, done: 5)), .farAlong)
        XCTAssertEqual(ReviewQueueRules.stage(of: progress(total: 4, done: 1)), .early)
        XCTAssertEqual(ReviewQueueRules.stage(of: progress(total: 4, done: 2)), .farAlong, "exactly half is far along")
        XCTAssertEqual(ReviewQueueRules.stage(of: progress(total: 9, done: 9, step: "final")), .farAlong)
        XCTAssertEqual(ReviewQueueRules.stage(of: progress(total: 9, done: 2, step: "final")), .farAlong, "the final check is never stopped")
        XCTAssertEqual(ReviewQueueRules.stage(of: progress(total: 9, done: 1, checked: true)), .farAlong)
        XCTAssertEqual(ReviewQueueRules.stage(of: progress(total: 9, done: 1, gate: true)), .farAlong, "finished, closing")
        XCTAssertEqual(ReviewQueueRules.stage(of: progress(total: 0, done: 0, step: "reviewers")), .unknown)
        var followUp = progress(total: 0, done: 0, step: "reading"); followUp.kind = .followUp
        XCTAssertEqual(ReviewQueueRules.stage(of: followUp), .unknown)
    }

    func testStageFromRealFolders() throws {
        for (stage, expected) in [(ReviewProgressFixture.Stage.gather, RunStage.early), (.listed, .early), (.halfDone, .early), (.finalCheck, .farAlong), (.finished, .farAlong)] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("queue-test-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: url) }
            ReviewProgressFixture.writeFull(stage, to: url)
            XCTAssertEqual(ReviewQueueRules.stage(of: ReviewProgress.read(folder: url, kind: .full)), expected, "\(stage)")
        }
    }

    func testOnlyAnEarlyFullReviewIsStopped() {
        func decide(_ r: ReviewRecord, _ stage: RunStage, own: Bool = false, draft: Bool = false) -> RunningDecision {
            ReviewQueueRules.decide(running: r, newHead: b, newIsOwn: own, newIsDraft: draft, stage: stage)
        }
        XCTAssertEqual(decide(running(a), .early), .stopForNewHead)
        XCTAssertEqual(decide(running(a), .farAlong), .letFinish)
        XCTAssertEqual(decide(running(a), .unknown), .letFinish, "never on a guess")
        XCTAssertEqual(decide(running(a, follow: true), .early), .letFinish, "a follow-up is not stopped")
        XCTAssertEqual(decide(running(a, own: true), .early), .letFinish, "my own work is not stopped")
        XCTAssertEqual(decide(running(a), .early, own: true), .letFinish)
        XCTAssertEqual(decide(running(a), .early, draft: true), .letFinish, "a draft is not stopped")
        var branch = running(a); branch.branch = "feature"
        XCTAssertEqual(decide(branch, .early), .letFinish)
        var again = running(a); again.supersededBy = b
        XCTAssertEqual(decide(again, .early), .letFinish, "already being stopped")
        XCTAssertEqual(ReviewQueueRules.decide(running: running(a), newHead: String(a.prefix(12)), newIsOwn: false, newIsDraft: false, stage: .early), .letFinish, "the same commit")
        var finished = running(a); finished.phase = .done
        XCTAssertEqual(decide(finished, .early), .letFinish)
    }

    func testAStoppedRunIsCancelledNotAnInterruption() {
        var r = running(a)
        r.supersededBy = b
        r.phase = .cancelled
        r.finishedAt = 5
        XCTAssertTrue(ReviewQueueRules.isSuperseded(r))
        XCTAssertFalse(ReviewLedger.shouldResume(r, head: a, isDraft: false, iReview: true, myReviewDone: false, autoOn: true))
        var ledger = ReviewLedger()
        ledger.set(r)
        ledger.settleAfterRestart(now: 9)
        XCTAssertEqual(ledger.record(key, head: a)?.phase, .cancelled, "a restart does not turn it into a failure")
        XCTAssertNil(ledger.record(key, head: a)?.error)
        // Still the record's own words on disk.
        let data = try? JSONEncoder().encode(r)
        XCTAssertEqual(data.flatMap { try? JSONDecoder().decode(ReviewRecord.self, from: $0) }?.supersededBy, b)
        // An older ledger file has no such field.
        let plain = try? JSONEncoder().encode(running(a))
        XCTAssertNil(plain.flatMap { try? JSONDecoder().decode(ReviewRecord.self, from: $0) }?.supersededBy)
    }

    func testAutoReviewOffQueuesNothingOnItsOwn() {
        var ledger = ReviewLedger()
        ledger.set(done(a, finished: 10))
        let repos = ReviewRepos(entries: ["acme/web-app"])
        // A new commit on a pull request reviewed by hand: the poll queues it only with auto review on, as before.
        XCTAssertFalse(ReviewPolicy.shouldAutoQueue(key: key, head: b, isDraft: false, iReview: true, myReviewDone: false, updatedAt: 0, now: 5, ledger: ledger, autoOn: false, repos: repos))
        XCTAssertTrue(ReviewPolicy.shouldAutoQueue(key: key, head: b, isDraft: false, iReview: true, myReviewDone: false, updatedAt: 0, now: 5, ledger: ledger, autoOn: true, repos: repos))
        // And a draft is never queued by the poll.
        XCTAssertFalse(ReviewPolicy.shouldAutoQueue(key: key, head: b, isDraft: true, iReview: true, myReviewDone: false, updatedAt: 0, now: 5, ledger: ledger, autoOn: true, repos: repos))
    }

    // MARK: Rule 4: what the window shows

    func testTheNewestCommitWaitsBehindTheOlderCommitsRun() {
        var ledger = ReviewLedger()
        ledger.set(running(a))
        var waiting = ReviewRecord(key: key, head: b, phase: .queued, auto: true, queuedAt: 3)
        ledger.set(waiting)
        guard case .previousRunning(let run, let restarts) = PRQueueView.of(key: key, head: b, ledger: ledger) else { return XCTFail("expected previousRunning") }
        XCTAssertEqual(run.head, a)
        XCTAssertFalse(restarts)
        XCTAssertEqual(PRQueueView.of(key: key, head: b, ledger: ledger).previousCommitText, "Reviewing · previous commit")
        // Being stopped for it.
        var stopping = running(a); stopping.supersededBy = b
        ledger.set(stopping)
        XCTAssertEqual(PRQueueView.of(key: key, head: b, ledger: ledger), .previousRunning(running: stopping, restarts: true))
        XCTAssertEqual(PRQueueView.of(key: key, head: b, ledger: ledger).previousCommitText, "Restarting · new commit")
        // The older commit's own page is not the waiting one.
        XCTAssertEqual(PRQueueView.of(key: key, head: a, ledger: ledger), .plain)
        waiting.phase = .reviewing
        ledger.set(waiting)
        XCTAssertEqual(PRQueueView.of(key: key, head: b, ledger: ledger), .plain)
    }

    func testWaitingBehindAnotherPullRequestSaysWhich() {
        var ledger = ReviewLedger()
        var other = ReviewRecord(key: "acme/api#12", head: a, phase: .reviewing, auto: true, queuedAt: 1)
        other.startedAt = 2
        ledger.set(other)
        ledger.set(ReviewRecord(key: key, head: b, phase: .queued, auto: true, queuedAt: 3))
        let view = PRQueueView.of(key: key, head: b, ledger: ledger)
        XCTAssertEqual(view, .behind(other))
        XCTAssertEqual(view.behindText, "It waits for the review of api #12; one runs at a time.")
        XCTAssertNil(view.previousCommitText)
        // Nothing runs: plain.
        var idle = ReviewLedger()
        idle.set(ReviewRecord(key: key, head: b, phase: .queued, auto: true, queuedAt: 3))
        XCTAssertEqual(PRQueueView.of(key: key, head: b, ledger: idle), .plain)
    }

    func testTheNewCommitLine() {
        XCTAssertEqual(ReviewQueueRules.newCommitLine(newHead: b, restarts: false), "New commit bbbbbbb arrived. It is reviewed next, as a follow-up.")
        XCTAssertEqual(ReviewQueueRules.newCommitLine(newHead: b, restarts: true), "New commit bbbbbbb arrived. This review restarts on it.")
    }
}
