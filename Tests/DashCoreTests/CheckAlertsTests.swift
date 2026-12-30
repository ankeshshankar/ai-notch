import XCTest
@testable import DashCore

/// When a health check is told. Times are passed in, in minutes.
final class CheckAlertsTests: XCTestCase {
    /// The minutes at which a run of readings was told.
    private func told(_ readings: [(Double, LHue)], locked: Bool = true, _ alerts: inout CheckAlerts) -> [Double] {
        readings.filter { alerts.take("newSpeed", $0.1, now: $0.0 * 60, canPost: locked) }.map(\.0)
    }
    private func told(_ readings: [(Double, LHue)], locked: Bool = true) -> [Double] {
        var alerts = CheckAlerts()
        return told(readings, locked: locked, &alerts)
    }

    func testFlappingIsToldOnce() {
        // Over the limit and back every 2 minutes for 4 hours, as the app speed check did 111 times.
        let readings = stride(from: 0.0, to: 240, by: 2).map { ($0, Int($0 / 2).isMultiple(of: 2) ? LHue.warn : .ok) }
        XCTAssertEqual(told(readings), [0])
    }

    func testSteadyFaultIsToldOnce() {
        XCTAssertEqual(told(stride(from: 0.0, to: 2880, by: 1).map { ($0, LHue.bad) }), [0])
    }

    func testRecoveryJustUnderAndJustOver15Minutes() {
        XCTAssertEqual(told([(0, .warn), (1, .ok), (8, .ok), (15.9, .ok), (16, .warn)]), [0])
        XCTAssertEqual(told([(0, .warn), (1, .ok), (8, .ok), (16.1, .ok), (16.2, .warn)]), [0, 16.2])
        // 15 minutes in a row: a bad reading in between starts the count again.
        XCTAssertEqual(told([(0, .warn), (1, .ok), (10, .ok), (11, .warn), (12, .ok), (20, .ok), (21, .warn)]), [0])
    }

    func testWatchToActNow() {
        XCTAssertEqual(told([(0, .warn), (5, .bad)]), [0, 5])
        // Down to Watch and up again within the same fault is not news.
        XCTAssertEqual(told([(0, .warn), (5, .bad), (6, .warn), (7, .bad), (8, .ok), (9, .bad)]), [0, 5])
        XCTAssertEqual(told([(0, .bad), (5, .warn)]), [0])
    }

    func testNotMeasuredIsNotFine() {
        XCTAssertEqual(told([(0, .warn), (1, .grey), (30, .grey), (31, .warn)]), [0])
        XCTAssertEqual(told([(0, .warn), (1, .ok), (2, .grey), (30, .ok), (31, .warn)]), [0])
        XCTAssertEqual(told([(0, .grey), (1, .ok), (2, .warn)]), [2])
    }

    func testARestartInBetweenTellsNothingTwice() throws {
        var before = CheckAlerts()
        XCTAssertEqual(told([(0, .warn), (3, .ok)], &before), [0])
        var after = try JSONDecoder().decode(CheckAlerts.self, from: JSONEncoder().encode(before))
        XCTAssertEqual(after, before)
        // The new run has read nothing at first.
        XCTAssertEqual(told([(4, .grey), (5, .warn), (6, .bad)], &after), [6])
        // Fine since before the restart and still fine after it: the 15 minutes hold.
        var fine = try JSONDecoder().decode(CheckAlerts.self, from: JSONEncoder().encode(before))
        XCTAssertEqual(told([(18.1, .ok), (19, .warn)], &fine), [19])
    }

    func testSeenAtTheMacIsNotSentLater() {
        // It turned while the owner was at the Mac and stayed: locking the screen does not tell it.
        var alerts = CheckAlerts()
        XCTAssertEqual(told([(0, .warn), (1, .warn)], locked: false, &alerts), [])
        XCTAssertEqual(told([(2, .warn)], &alerts), [])
        XCTAssertEqual(told([(3, .bad)], &alerts), [3])
        // Nothing was sent for a turn seen at the Mac, so the next one is told without the wait.
        var other = CheckAlerts()
        XCTAssertEqual(told([(0, .warn), (1, .ok)], locked: false, &other), [])
        XCTAssertEqual(told([(2, .warn)], &other), [2])
    }

    func testChecksAreCountedEachOnItsOwn() {
        var alerts = CheckAlerts()
        XCTAssertTrue(alerts.take("api", .warn, now: 0, canPost: true))
        XCTAssertTrue(alerts.take("newSpeed", .warn, now: 1, canPost: true))
        XCTAssertFalse(alerts.take("api", .warn, now: 2, canPost: true))
    }
}
