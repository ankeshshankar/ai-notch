import XCTest
@testable import ReviewCore

/// When a finished review notifies: the first result, a changed one, or new replies.
final class ReviewNewsTests: XCTestCase {
    private let key = "acme/web-app#7"

    private func result(_ head: String, _ verdict: ReviewVerdict = .requestChanges, blocking: Int = 1, shouldFix: Int = 2, nits: Int = 0,
                        at: Double, own: Bool? = nil, key: String? = nil) -> ReviewRecord {
        var r = ReviewRecord(key: key ?? self.key, head: head, phase: .done, auto: true, queuedAt: at - 60)
        r.verdict = verdict
        r.findings = ReviewFindings(blocking: blocking, shouldFix: shouldFix, nits: nits)
        r.finishedAt = at
        r.own = own
        return r
    }

    /// The runs of a pull request in order, as the app sees them end: which ones are told.
    private func told(_ runs: [ReviewRecord], replies: [Int] = [], restartAfter: Int? = nil) throws -> [Bool] {
        var ledger = ReviewLedger(), out: [Bool] = []
        for (i, done) in runs.enumerated() {
            var running = done
            (running.phase, running.verdict, running.findings, running.finishedAt) = (.reviewing, nil, nil, nil)
            ledger.set(running)
            let previous = ReviewNews.previous(to: done, in: ledger)
            out.append(ReviewNews.isNews(done, previous: previous, newReplies: i < replies.count ? replies[i] : 0))
            ledger.set(done)
            if i == restartAfter {
                ledger = try JSONDecoder().decode(ReviewLedger.self, from: JSONEncoder().encode(ledger))
                ledger.settleAfterRestart(now: done.finishedAt! + 1)
            }
        }
        return out
    }

    func testFirstThenTheSameResultStaysSilent() throws {
        XCTAssertEqual(try told([result("a", at: 100), result("b", at: 200), result("c", at: 300)]), [true, false, false])
    }

    func testAChangedVerdictOrCountIsTold() throws {
        XCTAssertEqual(try told([result("a", at: 100), result("b", blocking: 0, at: 200), result("c", blocking: 0, shouldFix: 3, at: 300),
                                 result("d", .approve, blocking: 0, shouldFix: 3, at: 400)]), [true, true, true, true])
        XCTAssertEqual(try told([result("a", at: 100), result("b", blocking: 0, at: 200), result("c", at: 300)]), [true, true, true], "and back again")
    }

    func testNitsAreNoChange() throws {
        XCTAssertEqual(try told([result("a", nits: 1, at: 100), result("b", nits: 9, at: 200)]), [true, false])
    }

    func testNewRepliesAreTold() throws {
        XCTAssertEqual(try told([result("a", at: 100), result("b", at: 200), result("c", at: 300)], replies: [0, 2, 0]), [true, true, false])
    }

    func testARunOfTheSameCommitComparesWithTheOneBefore() throws {
        XCTAssertEqual(try told([result("a", at: 100), result("a", at: 200), result("a", .approve, blocking: 0, at: 300)]), [true, false, true])
    }

    func testARestartInBetweenForgetsNothing() throws {
        XCTAssertEqual(try told([result("a", at: 100), result("b", at: 200)], restartAfter: 0), [true, false])
    }

    func testOtherPullRequestsAndReviewsForMeDoNotCount() throws {
        XCTAssertEqual(try told([result("a", at: 100, key: "acme/web-app#8"), result("a", at: 200), result("b", .approve, at: 250, own: true), result("c", at: 300)]),
                       [true, true, true, false])
    }

    func testAFailedRunBetweenIsNoResult() {
        var ledger = ReviewLedger()
        ledger.set(result("a", at: 100))
        var failed = ReviewRecord(key: key, head: "b", phase: .failed, auto: true, queuedAt: 150)
        failed.finishedAt = 200
        ledger.set(failed)
        XCTAssertEqual(ReviewNews.previous(to: result("c", at: 300), in: ledger)?.head, "a")
        XCTAssertNil(ReviewNews.previous(to: result("c", at: 300), in: ReviewLedger()))
    }

    func testRepliesCountOnlyWhenNewUnseenAndNotMine() {
        func reply(_ id: Int, _ at: String?, mine: Bool = false) -> ThreadReply { ThreadReply(id: id, parentID: 1, author: "Jane", byMe: mine, text: "ok", createdOn: at) }
        let threads = [ReplyThread(id: 1, text: "Guard this.", replies: [
            reply(10, "2026-12-30T09:00:00.120000+00:00"), reply(11, "2026-12-30T11:00:00.120000+00:00"), reply(12, "2026-12-30T11:05:00+00:00"),
            reply(13, "2026-12-30T11:06:00+00:00", mine: true), reply(14, nil)])]
        let before = result("a", at: 1_798_624_800) // 10:00 UTC that day
        XCTAssertEqual(ReviewNews.newReplies(threads, seen: [], since: before), 2)
        XCTAssertEqual(ReviewNews.newReplies(threads, seen: [11], since: before), 1)
        XCTAssertEqual(ReviewNews.newReplies(threads, seen: [], since: nil), 3)
    }
}
