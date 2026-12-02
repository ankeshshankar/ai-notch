import Foundation
import ReviewCore

/// `--review-selfcheck`: "Hard review" on scratch folders. The queue is held (nothing starts, no process, no network).
extension PRReviewDev {
    @MainActor
    static func selfCheckHard(expect: (Bool, String) -> Void) {
        let a = "aaaaaaaaaaaa1111", b = "bbbbbbbbbbbb2222"
        let fm = FileManager.default
        let target = PullRequestRef(workspace: "acme", repo: "web-app", id: 214)
        let short = PullRequestRef(workspace: "acme", repo: "web-app", id: 21)
        let other = PullRequestRef(workspace: "acme", repo: "api", id: 214)
        func done(_ ref: PullRequestRef, _ head: String) -> ReviewRecord {
            var r = ReviewRecord(key: ref.key, head: head, phase: .done, auto: true, queuedAt: 1)
            r.verdict = .approve; r.finishedAt = 5
            return r
        }
        func pull(_ ref: PullRequestRef, head: String) -> PullRequest {
            PullRequest(ref: ref, title: "t", isDraft: false, author: PRPerson(uuid: nil, name: "Jane Doe"), source: "f", destination: "main",
                        role: .reviewing, participants: [], myReview: .none, taskCount: 0, commentCount: 0, updatedOn: "", updatedAt: 0, url: nil, head: head)
        }
        func fill(_ ref: PullRequestRef, _ head: String) {
            let folder = PRReviewStore.folder(ref, head: head)
            try? fm.createDirectory(at: folder.appendingPathComponent("runs/1"), withIntermediateDirectories: true)
            for name in ["report.md", "comments.json", "gate.json", "chat.json", "replies.json", "runs/1/out.json"] { try? Data("x".utf8).write(to: folder.appendingPathComponent(name)) }
        }
        func exists(_ ref: PullRequestRef, _ head: String) -> Bool { fm.fileExists(atPath: PRReviewStore.folder(ref, head: head).path) }

        var ledger = ReviewLedger()
        for (ref, head) in [(target, a), (target, b), (short, a), (other, a)] { ledger.set(done(ref, head)); fill(ref, head) }
        let store = PRReviewStore()
        store.injectLedgerForCheck(ledger)
        store.holdQueueForCheck()
        var started: [(String, Bool)] = []
        let start: (ReviewPick) -> Void = { _ in started.append((target.key, true)); store.enqueueForCheck(target, head: b, auto: false, full: true) }

        // Before the button nothing is changed; a pull request with no finished review is refused.
        expect(started.isEmpty && exists(target, a) && exists(target, b) && store.ledger.records.count == 4, "hard: cancelling the confirm changes nothing")
        let fresh = PullRequestRef(workspace: "acme", repo: "web-app", id: 300)
        expect(!store.clearAndStart(pull(fresh, head: a), start: start) && started.isEmpty, "hard: no finished review, nothing cleared or started")

        expect(store.clearAndStart(pull(target, head: b), start: start), "hard: runs on a pull request with finished reviews")
        expect(!exists(target, a) && !exists(target, b), "hard: every commit's folder of the pull request is gone")
        expect(exists(short, a), "hard: #21 survives clearing #214, and the reverse prefix cannot match")
        expect(exists(other, a) && store.ledger.record(other.key, head: a) != nil, "hard: the same number in another repository survives")
        expect(store.ledger.record(short.key, head: a) != nil, "hard: another pull request's ledger record survives")
        expect(store.ledger.record(target.key, head: a) == nil && store.ledger.record(target.key, head: b)?.phase == .queued, "hard: the old records are gone, one new queued")
        expect(started.count == 1 && store.queuedForCheck.map(\.full) == [true], "hard: a full review is queued")
        if case .full = ReviewPolicy.plan(key: target.key, head: "cccccccccccc3333", ledger: { var l = store.ledger; l.drop(target.key, head: b); return l }()) {} else { expect(false, "hard: the plan after a clear is full") }

        // Clearing #21 leaves #214 (a second store, so the queue is empty).
        var again = ReviewLedger()
        for (ref, head) in [(target, a), (short, a)] { again.set(done(ref, head)); fill(ref, head) }
        let second = PRReviewStore()
        second.injectLedgerForCheck(again)
        second.holdQueueForCheck()
        expect(second.clearAndStart(pull(short, head: a), start: { _ in }), "hard: #21 on its own")
        expect(!exists(short, a) && exists(target, a) && second.ledger.record(target.key, head: a) != nil, "hard: #21 cleared, #214 untouched")

        // Not while one is running.
        var busy = ReviewLedger()
        busy.set(done(target, a))
        var run = ReviewRecord(key: target.key, head: b, phase: .reviewing, auto: true, queuedAt: 2); run.startedAt = 3
        busy.set(run)
        let third = PRReviewStore()
        third.injectLedgerForCheck(busy)
        third.holdQueueForCheck()
        expect(!third.clearAndStart(pull(target, head: b), start: { _ in }) && exists(target, a), "hard: refused while a review of it runs, nothing cleared")
        for ref in [target, short, other] { for head in [a, b] { try? fm.removeItem(at: PRReviewStore.folder(ref, head: head)) } }
    }
}
