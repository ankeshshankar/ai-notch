import XCTest
@testable import DashCore

/// Git is asked once for a pair of commits, and an answer that is not in yet is never a "no".
final class CommitAnswersTests: XCTestCase {
    private let pair = CommitAnswers.Pair(commit: "abc1234", build: "def5678", repo: "/r")

    func testFirstLookAsksOnceAndSaysItIsAsking() {
        var a = CommitAnswers()
        var first = a.look(pair, now: 0)
        XCTAssertEqual(first.answer, .asking); XCTAssertTrue(first.ask)
        first = a.look(pair, now: 1)
        XCTAssertEqual(first.answer, .asking); XCTAssertFalse(first.ask, "one question is out")
    }

    func testYesIsKeptForGood() {
        var a = CommitAnswers()
        _ = a.look(pair, now: 0)
        XCTAssertTrue(a.take(pair, true, now: 1))
        for t in [2.0, 700, 1e9] { let look = a.look(pair, now: t); XCTAssertEqual(look.answer, .known(true)); XCTAssertFalse(look.ask) }
    }

    func testNoIsShownWhileItIsAskedAgain() {
        var a = CommitAnswers()
        _ = a.look(pair, now: 0); _ = a.take(pair, false, now: 1)
        XCTAssertFalse(a.look(pair, now: 600).ask)
        let due = a.look(pair, now: 601)
        XCTAssertEqual(due.answer, .known(false)); XCTAssertTrue(due.ask)
        XCTAssertFalse(a.take(pair, false, now: 602), "nothing to work out again")
        _ = a.look(pair, now: 1300)
        XCTAssertTrue(a.take(pair, true, now: 1301), "the clone got the missing history")
    }

    func testCannotTellIsNeverANoAndIsAskedAgainSoon() {
        var a = CommitAnswers()
        _ = a.look(pair, now: 0); XCTAssertTrue(a.take(pair, nil, now: 1))
        XCTAssertEqual(a.look(pair, now: 30).answer, .known(nil)); XCTAssertFalse(a.look(pair, now: 60).ask)
        XCTAssertTrue(a.look(pair, now: 61).ask)
        XCTAssertTrue(a.take(pair, true, now: 62))
    }

    func testAnotherBuildIsItsOwnQuestion() {
        var a = CommitAnswers()
        _ = a.look(pair, now: 0); _ = a.take(pair, true, now: 1)
        XCTAssertTrue(a.look(.init(commit: "abc1234", build: "0000000", repo: "/r"), now: 2).ask)
        XCTAssertTrue(a.look(.init(commit: "fffffff", build: "def5678", repo: "/r"), now: 2).ask)
    }

    /// A look every second for an hour: 700 git runs before, one now.
    func testAnHourOfLooksAsksOnce() {
        var a = CommitAnswers(), runs = 0
        for t in 0..<3600 where a.look(pair, now: Double(t)).ask { runs += 1; _ = a.take(pair, true, now: Double(t)) }
        XCTAssertEqual(runs, 1)
    }
}
