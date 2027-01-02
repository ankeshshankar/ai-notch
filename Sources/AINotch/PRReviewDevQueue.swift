import Foundation
import ReviewCore

/// `--review-selfcheck`: what the review queue does with a new commit while a review of the same pull request waits or runs.
/// The queue is held (nothing starts, no process, no network); the ledger and folders are the self-check's scratch ones.
extension PRReviewDev {
    @MainActor
    static func selfCheckQueue(expect: (Bool, String) -> Void) async {
        let a = "aaaaaaaaaaaa1111", b = "bbbbbbbbbbbb2222", c = "cccccccccccc3333"
        let ref = PullRequestRef(workspace: "acme", repo: "web-app", id: 41)
        let other = PullRequestRef(workspace: "acme", repo: "api", id: 12)
        let third = PullRequestRef(workspace: "acme", repo: "mobile-app", id: 5)

        func runningRecord(_ head: String, own: Bool = false, follow: Bool = false) -> ReviewRecord {
            var r = ReviewRecord(key: ref.key, head: head, phase: .reviewing, auto: true, queuedAt: 1)
            r.startedAt = 2
            if own { r.own = true }
            if follow { r.baseHead = "older" }
            return r
        }
        func fresh(running record: ReviewRecord?, stage: ReviewProgressFixture.Stage?) -> PRReviewStore {
            let store = PRReviewStore()
            var ledger = ReviewLedger()
            if let record {
                ledger.set(record)
                let folder = PRReviewStore.folder(ref, head: record.head)
                try? FileManager.default.removeItem(at: folder)
                if let stage { ReviewProgressFixture.writeFull(stage, to: folder) }
            }
            store.injectLedgerForCheck(ledger)
            store.holdQueueForCheck(running: record.map { (ref, $0.head) })
            return store
        }
        func pull(_ head: String, draft: Bool = false) -> PullRequest {
            PullRequest(ref: ref, title: "t", isDraft: draft, author: PRPerson(uuid: nil, name: "Jane Doe"), source: "f", destination: "main",
                        role: .reviewing, participants: [], myReview: .none, taskCount: 0, commentCount: 0, updatedOn: "", updatedAt: 0, url: nil, head: head)
        }

        // Rule 2: pushes in a row leave one waiting review, for the newest head, and no record of the older ones.
        let rows = fresh(running: nil, stage: nil)
        rows.enqueueForCheck(ref, head: a, auto: true)
        rows.enqueueForCheck(ref, head: b, auto: true)
        rows.enqueueForCheck(ref, head: c, auto: true)
        expect(rows.queuedForCheck.map(\.head) == [c], "queue: three pushes leave one waiting review, the newest: \(rows.queuedForCheck.map(\.head))")
        expect(rows.ledger.record(ref.key, head: a) == nil && rows.ledger.record(ref.key, head: b) == nil && rows.ledger.record(ref.key, head: c)?.phase == .queued, "queue: the older queued records are gone")

        // It takes the older item's place, and another pull request's item keeps its own.
        let order = fresh(running: nil, stage: nil)
        order.enqueueForCheck(other, head: a, auto: true)
        order.enqueueForCheck(ref, head: a, auto: true)
        order.enqueueForCheck(third, head: a, auto: true)
        order.enqueueForCheck(ref, head: b, auto: true)
        expect(order.queuedForCheck.map(\.key) == [other.key, ref.key, third.key] && order.queuedForCheck[1].head == b, "queue: the newer head keeps the older one's place in line")

        // Intent survives: by hand, in full, for me only.
        let intent = fresh(running: nil, stage: nil)
        intent.enqueueForCheck(ref, head: a, auto: false, full: true, own: true)
        intent.enqueueForCheck(ref, head: b, auto: true)
        let kept = intent.queuedForCheck.first
        expect(kept?.head == b && kept?.auto == false && kept?.full == true && kept?.own == true, "queue: the replacement keeps manual, full and own")
        expect(intent.ledger.record(ref.key, head: b)?.auto == false && intent.ledger.record(ref.key, head: b)?.own == true, "queue: and so does its record")
        let auto = fresh(running: nil, stage: nil)
        auto.enqueueForCheck(ref, head: a, auto: true)
        auto.enqueueForCheck(ref, head: b, auto: true)
        expect(auto.queuedForCheck.first?.auto == true && auto.queuedForCheck.first?.full == false, "queue: an automatic pair stays automatic")

        // A branch review is left alone: it never replaces, and is never replaced.
        let branch = fresh(running: nil, stage: nil)
        let branchRef = PullRequestRef(fullName: "acme/web-app", id: ReviewBranch.pseudoID(repoKey: "acme/web-app", branch: "feature/x"))!
        _ = branch.reviewBranch(repoKey: "acme/web-app", branch: "feature/x", target: "main", head: a)
        _ = branch.reviewBranch(repoKey: "acme/web-app", branch: "feature/x", target: "main", head: b)
        expect(branch.queuedForCheck.filter { $0.key == branchRef.key }.count == 2, "queue: branch reviews are not merged")

        // Rule 3: an early review is stopped for the new head, and recorded as such.
        for (stage, label) in [(ReviewProgressFixture.Stage.gather, "gathering"), (.listed, "listed"), (.halfDone, "4 of 9 reports")] {
            let early = fresh(running: runningRecord(a), stage: stage)
            early.enqueueForCheck(ref, head: b, auto: true)
            expect(early.ledger.record(ref.key, head: a)?.supersededBy == b, "stop: early (\(label)) is marked as replaced")
            expect(early.queuedForCheck.map(\.head) == [b], "stop: the new head waits for it (\(label))")
            expect(early.queueView(for: pull(b)) == .previousRunning(running: early.ledger.record(ref.key, head: a)!, restarts: true), "stop: the page says it restarts (\(label))")
        }
        let stopped = fresh(running: runningRecord(a), stage: .gather)
        var alerts = 0
        stopped.onFinished = { _, _, _ in alerts += 1 }
        stopped.enqueueForCheck(ref, head: b, auto: true)
        stopped.finishForCheck(ref, head: a, outcome: .cancelled)
        let after = stopped.ledger.record(ref.key, head: a)
        expect(after?.phase == .cancelled && after?.supersededBy == b && after?.error == nil, "stop: recorded as cancelled with the reason, not failed: \(String(describing: after?.phase))")
        expect(alerts == 0, "stop: no alert")
        expect(!ReviewLedger.shouldResume(after, head: a, isDraft: false, iReview: true, myReviewDone: false, autoOn: true), "stop: not an interruption to resume")
        expect(ReviewPolicy.plan(key: ref.key, head: b, ledger: stopped.ledger) == .full, "stop: the new head then runs as a full review")

        // A run that ended another way before the stop took hold is just what it ended as.
        let raced = fresh(running: runningRecord(a), stage: .gather)
        raced.enqueueForCheck(ref, head: b, auto: true)
        raced.finishForCheck(ref, head: a, outcome: .failed("boom"))
        expect(raced.ledger.record(ref.key, head: a)?.phase == .failed && raced.ledger.record(ref.key, head: a)?.supersededBy == nil, "stop: a run that failed on its own stays failed")

        // Further along, unknown, the final seconds, a follow-up, my own, a draft: it finishes first.
        let far = fresh(running: runningRecord(a), stage: .finalCheck)
        far.enqueueForCheck(ref, head: b, auto: true)
        expect(far.ledger.record(ref.key, head: a)?.supersededBy == nil && far.ledger.record(ref.key, head: a)?.phase == .reviewing, "keep: the final check is never stopped")
        expect(far.queueView(for: pull(b)) == .previousRunning(running: far.ledger.record(ref.key, head: a)!, restarts: false), "keep: the page says it is reviewed next")
        let closing = fresh(running: runningRecord(a), stage: .finished)
        closing.enqueueForCheck(ref, head: b, auto: true)
        expect(closing.ledger.record(ref.key, head: a)?.supersededBy == nil, "keep: finished, closing is not stopped")
        let unknown = fresh(running: runningRecord(a), stage: nil)
        unknown.enqueueForCheck(ref, head: b, auto: true)
        expect(unknown.ledger.record(ref.key, head: a)?.supersededBy == nil, "keep: unknown progress is never stopped")
        let follow = fresh(running: runningRecord(a, follow: true), stage: .gather)
        follow.enqueueForCheck(ref, head: b, auto: true)
        expect(follow.ledger.record(ref.key, head: a)?.supersededBy == nil, "keep: a follow-up is not stopped")
        let mine = fresh(running: runningRecord(a, own: true), stage: .gather)
        mine.enqueueForCheck(ref, head: b, auto: false, own: true)
        expect(mine.ledger.record(ref.key, head: a)?.supersededBy == nil, "keep: my own review is not stopped")
        let draft = fresh(running: runningRecord(a), stage: .gather)
        draft.enqueueForCheck(ref, head: b, auto: false, isDraft: true)
        expect(draft.ledger.record(ref.key, head: a)?.supersededBy == nil, "keep: a draft is not stopped")
        let elsewhere = fresh(running: runningRecord(a), stage: .gather)
        elsewhere.enqueueForCheck(other, head: b, auto: true)
        expect(elsewhere.ledger.record(ref.key, head: a)?.supersededBy == nil, "keep: another pull request's push does not stop it")

        // Several pushes while one runs far along: one waiting item, for the newest.
        let many = fresh(running: runningRecord(a), stage: .finalCheck)
        many.enqueueForCheck(ref, head: b, auto: true)
        many.enqueueForCheck(ref, head: c, auto: true)
        expect(many.queuedForCheck.map(\.head) == [c] && many.ledger.record(ref.key, head: b) == nil, "queue: pushes while one runs leave one waiting item")
        expect({ if case .previousRunning(_, false) = many.queueView(for: pull(c)) { true } else { false } }(), "page: the older commit's run is what is said")
        expect(many.queueView(for: pull(a)) == .plain, "page: the running commit's own page is plain")

        // The page's two buttons: skipping the waiting commit leaves the run alone.
        many.cancel(pull(c))
        expect(many.queuedForCheck.isEmpty && many.ledger.record(ref.key, head: c)?.phase == .cancelled && many.ledger.record(ref.key, head: a)?.phase == .reviewing, "buttons: Skip drops the waiting commit, the run goes on")

        // Waiting behind another pull request's review.
        var behind = ReviewLedger()
        var run = ReviewRecord(key: other.key, head: a, phase: .reviewing, auto: true, queuedAt: 1)
        run.startedAt = 2
        behind.set(run)
        behind.set(ReviewRecord(key: ref.key, head: b, phase: .queued, auto: true, queuedAt: 3))
        let wait = PRReviewStore()
        wait.injectLedgerForCheck(behind)
        expect(wait.queueView(for: pull(b)).behindText == "It waits for the review of api #12; one runs at a time.", "page: waiting behind another pull request names it")
    }
}

extension PRReviewDev {
    /// `--review-window-preview --queue previous|restart|behind` (PR 214 selected): its newest commit waits while an older
    /// commit of it runs (`previous`), while an early run is being replaced (`restart`), or behind another pull request's review.
    @MainActor
    static func queuePreview(mode: String, ledger: inout ReviewLedger, heads: [String], env: [String: String]) {
        let now = Date().timeIntervalSince1970
        let ref = PullRequestRef(workspace: "acme", repo: "web-app", id: 214)
        var waiting = ReviewRecord(key: ref.key, head: heads[0], phase: .queued, auto: true, queuedAt: now - 60)
        waiting.own = nil
        try? FileManager.default.removeItem(at: PRReviewStore.folder(ref, head: heads[0]))
        ledger.set(waiting)
        func session(_ title: String, started: Double, transcript: String?) {
            guard let sessions = env["CLAUDE_NOTCH_SESSIONS"], !sessions.isEmpty else { return }
            try? FileManager.default.createDirectory(atPath: sessions, withIntermediateDirectories: true)
            let data = ReviewProgressFixture.sessionJSON(title: title, startedAt: started, updatedAt: now - 2, tool: "Read", agentsRunning: 3, transcript: transcript)
            try? data.write(to: URL(fileURLWithPath: sessions).appendingPathComponent("preview-queue.json"))
        }
        if mode == "behind" {
            let other = PullRequestRef(workspace: "acme", repo: "web-app", id: 207)
            var run = ReviewRecord(key: other.key, head: heads[1], phase: .reviewing, auto: true, queuedAt: now - 400)
            run.startedAt = now - 300
            let folder = PRReviewStore.folder(other, head: heads[1])
            try? FileManager.default.removeItem(at: folder)
            ReviewProgressFixture.writeFull(.halfDone, to: folder)
            ledger.set(run)
            return
        }
        let older = "9f8e7d6c5b4a"
        var run = ReviewRecord(key: ref.key, head: older, phase: .reviewing, auto: true, queuedAt: now - 500)
        run.startedAt = now - (mode == "restart" ? 40 : 420)
        let folder = PRReviewStore.folder(ref, head: older)
        try? FileManager.default.removeItem(at: folder)
        if mode == "restart" {
            run.supersededBy = heads[0]
            ReviewProgressFixture.writeFull(.gather, to: folder)
            session("PR review #214 · web-app", started: run.startedAt ?? now, transcript: nil)
        } else if let scenario = ReviewLiveFixture.named("small") {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ai-notch-live-preview", isDirectory: true)
            let transcript = ReviewLiveFixture.write(scenario, folder: folder, transcriptDir: dir, now: now).path
            session("PR review #214 · web-app", started: run.startedAt ?? now, transcript: transcript)
        }
        ledger.set(run)
    }
}
