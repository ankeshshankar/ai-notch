import XCTest
@testable import ReviewCore

final class ReviewSessionMatchTests: XCTestCase {
    private let tree: [Int32: Int32] = [500: 400, 400: 300, 300: 200, 200: 100, 100: 1, 900: 800, 800: 1]

    func testTheReviewsOwnProcessMatches() {
        XCTAssertTrue(ReviewSessionMatch.isReview(pid: 500, livePIDs: [500]) { self.tree[$0] })
    }

    func testAChildOfTheReviewsProcessMatches() {
        XCTAssertTrue(ReviewSessionMatch.isReview(pid: 500, livePIDs: [400]) { self.tree[$0] })
        XCTAssertTrue(ReviewSessionMatch.isReview(pid: 500, livePIDs: [200]) { self.tree[$0] })
    }

    func testAnotherSessionDoesNotMatch() {
        // Another SDK session, with its own process tree, stays in Running.
        XCTAssertFalse(ReviewSessionMatch.isReview(pid: 900, livePIDs: [500]) { self.tree[$0] })
        XCTAssertFalse(ReviewSessionMatch.isReview(pid: 500, livePIDs: [900]) { self.tree[$0] })
    }

    func testNoReviewRunningOrNoPidIsNeverAMatch() {
        XCTAssertFalse(ReviewSessionMatch.isReview(pid: 500, livePIDs: []) { self.tree[$0] })
        XCTAssertFalse(ReviewSessionMatch.isReview(pid: nil, livePIDs: [500]) { self.tree[$0] })
        XCTAssertFalse(ReviewSessionMatch.isReview(pid: 1, livePIDs: [1]) { self.tree[$0] })
    }

    func testTheWalkIsBoundedAndSurvivesALoop() {
        let loop: [Int32: Int32] = [10: 11, 11: 10]
        XCTAssertFalse(ReviewSessionMatch.isReview(pid: 10, livePIDs: [99]) { loop[$0] })
        // Five parents up is beyond the walk.
        XCTAssertFalse(ReviewSessionMatch.isReview(pid: 500, livePIDs: [100], depth: 3) { self.tree[$0] })
    }
}
