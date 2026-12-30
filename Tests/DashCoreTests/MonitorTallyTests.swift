import XCTest
@testable import DashCore

final class MonitorTallyTests: XCTestCase {
    private var c: LaunchConfig { try! LaunchConfig.decode(Data(LaunchTests.json.utf8)).get() }

    func testNoDataIsNeitherOKNorFiring() {
        let t = MonitorTally(statuses: ["OK", "OK", "Alert", "Warn", "No Data"])
        XCTAssertEqual([t.total, t.ok, t.open, t.noData], [5, 2, 2, 1])
        XCTAssertEqual(t.line, "2 of 5 monitors OK \u{00B7} 1 has no data")
        XCTAssertEqual(t.head, "5 \u{00B7} 2 OK \u{00B7} 2 firing \u{00B7} 1 no data")
        XCTAssertEqual(MonitorTally(statuses: ["OK", "OK"]).line, "All 2 monitors OK")
        XCTAssertEqual(MonitorTally(statuses: []).line, "No monitors")
    }

    func testAListCutAtAPageKeepsTheSearchTotal() {
        XCTAssertEqual(MonitorTally(statuses: ["Alert"], total: 140).total, 140)
        XCTAssertEqual(MonitorTally(statuses: ["Alert"], total: 140).ok, 139)
    }

    func testTheOverviewRowSaysTheSameNumbers() {
        let list = [MonitorLite(name: "a", status: "OK", tags: []), MonitorLite(name: "b", status: "No Data", tags: [])]
        // Before: "All 2 monitors OK · 1 have no data".
        XCTAssertEqual(LaunchRules.monitors(list, c).value, "1 of 2 monitors OK \u{00B7} 1 has no data")
        XCTAssertEqual(LaunchRules.monitors(list, total: 52, c).value, "51 of 52 monitors OK \u{00B7} 1 has no data")
        XCTAssertTrue(LaunchRules.monitors(list + [MonitorLite(name: "c", status: "Alert", tags: [])], total: 52, c).value.hasPrefix("1 of 52 not OK: c"))
        XCTAssertTrue(LaunchRules.monitors(list, c).rule.contains("same list as Alerts"))
    }

    func testLaunchFileNeedsNoMonitorSearchOfItsOwn() {
        let json = LaunchTests.json.replacingOccurrences(of: #""query":"env:prod","envTags":["prod","production"],"#, with: "")
        guard case .success(let c) = LaunchConfig.decode(Data(json.utf8)) else { return XCTFail("a second monitor search is still asked for") }
        XCTAssertEqual(c.monitors.pushMatch, "FCM")
    }
}
