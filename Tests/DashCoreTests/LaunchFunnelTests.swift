import XCTest
@testable import DashCore

final class LaunchFunnelTests: XCTestCase {
    private var c: LaunchConfig { try! LaunchConfig.decode(Data(LaunchTests.json.utf8)).get() }

    func testTheQueryCountsPeopleInOrder() {
        let q = LaunchFunnel.query(steps: ["phone", "code", "it's in"], lib: "rn")
        XCTAssertTrue(q.contains("windowFunnel(86400)(toDateTime(timestamp), event = 'phone', event = 'code', event = 'it\\'s in')"), q)
        XCTAssertTrue(q.contains("countIf(level >= 1), countIf(level >= 2), countIf(level >= 3)"))
        XCTAssertTrue(q.contains("GROUP BY person_id"))
        // The old query counted each event on its own, by an id that changes at login.
        XCTAssertFalse(q.contains("uniqIf")); XCTAssertFalse(q.contains("distinct_id"))
        XCTAssertFalse(LaunchFunnel.query(steps: [], lib: "rn").contains("windowFunnel"))
    }

    func testAStepIsNeverAboveTheOneBefore() {
        XCTAssertEqual(LaunchFunnel.ordered([2, 2, 6]), [2, 2, 2])
        XCTAssertEqual(LaunchFunnel.ordered([10, 9, 8]), [10, 9, 8])
        XCTAssertEqual(LaunchFunnel.ordered([]), [])
    }

    func testTheRowNeverPassesAHundredPercent() {
        let r = NewAppReading(observeUsers: 0, observeEvents: 0, errorUsers: nil, coldP90: nil, ttiP90: nil, posthogEvents: 100, funnel: [50, 45, 150])
        let row = LaunchRules.funnel(r, c)
        XCTAssertEqual(row.value, "90% reach a session \u{00B7} 50 \u{2192} 45 \u{2192} 45 users")
        XCTAssertTrue(row.rule.contains("who also did the step before: a"))
    }
}
