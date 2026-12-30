import XCTest
@testable import NotchCore

/// One limit alert per window and mark. Reset times are in minutes, as the ids hold them.
final class LimitMarksTests: XCTestCase {
    /// The ids sent for a run of readings, each a window, a mark and a reset minute (with its seconds).
    private func ids(_ readings: [(String, Int, Double)], sent: [String] = []) -> [String] {
        var sent = sent, out: [String] = []
        for (window, mark, minute) in readings {
            guard let id = LimitMarks.fresh(window: window, mark: mark, resetsAt: minute * 60, at: 0, sent: sent) else { continue }
            sent.append(id)
            out.append(id)
        }
        return out
    }

    func testAResetThatMovesAFewMinutesIsTheSameWindow() {
        // As logged: the same window's reset fell on both sides of a minute, and was told each time.
        XCTAssertEqual(ids([("5-hour", 80, 29_896_309.98), ("5-hour", 80, 29_896_310.02), ("5-hour", 80, 29_896_309.99)]), ["5-hour-80-29896309"])
        XCTAssertEqual(ids([("weekly", 95, 29_957_279), ("weekly", 95, 29_957_280), ("weekly", 95, 29_957_285)]), ["weekly-95-29957279"])
    }

    func testTheNextWindowIsToldAgain() {
        XCTAssertEqual(ids([("5-hour", 80, 1_000_000), ("5-hour", 80, 1_000_300)]).count, 2)
        XCTAssertEqual(ids([("weekly", 80, 1_000_000), ("weekly", 80, 1_010_080)]).count, 2)
    }

    func testEachMarkAndEachWindowOnItsOwn() {
        XCTAssertEqual(ids([("5-hour", 80, 1_000_000), ("5-hour", 95, 1_000_001), ("weekly", 80, 1_000_002), ("5-hour", 95, 1_000_003)]),
                       ["5-hour-80-1000000", "5-hour-95-1000001", "weekly-80-1000002"])
    }

    func testIdsKeptByAnOlderVersionStillCount() {
        XCTAssertEqual(ids([("5-hour", 80, 29_896_310)], sent: ["5-hour-80-29896309"]), [])
        XCTAssertEqual(ids([("5-hour", 80, 29_896_310)], sent: ["5-hour-80-", "junk", "5-hour-80-x"]).count, 1)
    }

    func testNoResetKnownIsOnceADay() {
        let day = 20_000.0 * 86400
        let id = LimitMarks.fresh(window: "weekly", mark: 80, resetsAt: nil, at: day + 60, sent: [])
        XCTAssertEqual(id, "weekly-80-20000")
        XCTAssertNil(LimitMarks.fresh(window: "weekly", mark: 80, resetsAt: nil, at: day + 7200, sent: [id!]))
        XCTAssertNotNil(LimitMarks.fresh(window: "weekly", mark: 80, resetsAt: nil, at: day + 86400, sent: [id!]))
    }
}
