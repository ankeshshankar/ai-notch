import XCTest
@testable import ReviewCore

final class ReviewSummaryTests: XCTestCase {
    private func progress(_ findings: [ReportedFinding]) -> ReviewProgress {
        var p = ReviewProgress.read(folder: FileManager.default.temporaryDirectory.appendingPathComponent("summary-\(UUID().uuidString)"), kind: .full)
        p.reported = findings
        return p
    }

    private func finding(_ area: String, _ path: String, _ line: Int?, _ severity: FindingSeverity = .shouldFix) -> ReportedFinding {
        ReportedFinding(severity: severity, path: path, line: line, title: "t", reviewer: area + " 1", area: area)
    }

    private func card(_ id: String, _ path: String?, _ line: Int?) -> SuggestedComment {
        SuggestedComment(id: id, severity: .shouldFix, path: path, line: line, title: "x", body: "b", include: true)
    }

    func testACardTakesTheKindOfTheFindingOnItsLine() {
        let p = progress([finding("correctness", "a.ts", 10), finding("security", "b.ts", 5), finding("security", "a.ts", 99)])
        let s = ReviewSummary.make(progress: p, gate: .notReady, cards: [card("1", "a.ts", 10), card("2", "b.ts", 5), card("3", "c.ts", 1)], seconds: 1450)
        XCTAssertEqual(s.cardKinds, ["1": "correctness", "2": "security"])
        XCTAssertEqual(s.kinds.map(\.area), ["correctness", "security"])
        XCTAssertEqual(s.kinds.map(\.cards), [1, 1])
        XCTAssertEqual(s.raised, 3)
        XCTAssertEqual(s.kept, 3)
        XCTAssertEqual(s.timeText, "24m")
        XCTAssertTrue(s.shows("3", area: nil), "an unmatched card shows under All")
        XCTAssertFalse(s.shows("3", area: "security"))
        XCTAssertTrue(s.shows("2", area: "security"))
    }

    func testTwoKindsOnOneFileWithoutALineMatchTieNobody() {
        let p = progress([finding("correctness", "a.ts", 1), finding("security", "a.ts", 2)])
        let s = ReviewSummary.make(progress: p, gate: nil, cards: [card("1", "a.ts", 50), card("2", "a.ts", nil)], seconds: nil)
        XCTAssertTrue(s.cardKinds.isEmpty)
        XCTAssertNil(s.timeText)
    }

    func testTwoKindsOnTheSameLineGoToTheWorse() {
        let p = progress([finding("correctness", "a.ts", 3, .nit), finding("security", "a.ts", 3, .blocking)])
        let s = ReviewSummary.make(progress: p, gate: nil, cards: [card("1", "a.ts", 3)], seconds: 3700)
        XCTAssertEqual(s.cardKinds["1"], "security")
        XCTAssertEqual(s.timeText, "1h 01m")
    }

    func testTheReasonIsTheGatesFirstReasonOrAPlainLine() {
        XCTAssertEqual(ReviewSummary.reason(gate: .notReady, first: "1 blocking finding open", kept: 2), "1 blocking finding open")
        XCTAssertEqual(ReviewSummary.reason(gate: .ready, first: nil, kept: 0), "Nothing blocking was found.")
        XCTAssertEqual(ReviewSummary.reason(gate: .notReady, first: "", kept: 1), "1 comment to post.")
    }

    func testTheRingFollowsThePhaseAndTheCommits() {
        func record(_ phase: ReviewPhase, verdict: ReviewVerdict? = nil) -> ReviewRecord {
            var r = ReviewRecord(key: "k", head: "h", phase: phase, auto: false, queuedAt: 0)
            r.verdict = verdict
            return r
        }
        XCTAssertEqual(ReviewRing.of(record: nil, fraction: nil, outdated: false), .none)
        XCTAssertEqual(ReviewRing.of(record: record(.failed), fraction: nil, outdated: false), .none)
        XCTAssertEqual(ReviewRing.of(record: record(.reviewing), fraction: 0.4, outdated: false), .reviewing(0.4))
        XCTAssertEqual(ReviewRing.of(record: record(.reviewing), fraction: 7, outdated: false), .reviewing(1))
        XCTAssertEqual(ReviewRing.of(record: record(.done, verdict: .approve), fraction: nil, outdated: false).tone, .green)
        XCTAssertEqual(ReviewRing.of(record: record(.done, verdict: .requestChanges), fraction: nil, outdated: false).tone, .red)
        XCTAssertEqual(ReviewRing.of(record: record(.done, verdict: .approve), fraction: nil, outdated: true).tone, .amber, "new commits since the review")
        XCTAssertEqual(ReviewRing.none.tone, .grey)
    }
}
