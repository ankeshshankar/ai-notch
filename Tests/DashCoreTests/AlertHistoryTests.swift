import XCTest
@testable import DashCore

final class AlertHistoryTests: XCTestCase {
    func testDurationAndLimit() {
        XCTAssertEqual(AlertHistory.duration(40), "40 s"); XCTAssertEqual(AlertHistory.duration(29 * 60), "29 min")
        XCTAssertEqual(AlertHistory.duration(3_900), "1 h 5 min"); XCTAssertEqual(AlertHistory.duration(2 * 86_400 + 3 * 3_600), "2 d 3 h")
        XCTAssertEqual(AlertHistory.limit(inQuery: "avg(last_5m):avg:trace.http.request.duration{service:api} > 800"), "800")
        XCTAssertEqual(AlertHistory.limit(inQuery: "avg(last_10m):x{*} <= 0.5"), "0.5")
        XCTAssertNil(AlertHistory.limit(inQuery: "logs(\"status:error\").index(\"*\").rollup(\"count\").last(\"5m\") >"))
    }

    func testOpenAlertsAreTheOnesInAlertOrWarn() {
        XCTAssertEqual(["Alert", "OK", "No Data", "Warn", "OK"].filter { AlertHistory.isOpen(status: $0) }.count, 2)
    }
}
