import XCTest
import NotchCore
@testable import DashCore

final class AgentCountsTests: XCTestCase {
    func testTitleFallsBackToFirstPrompt() {
        var s = SessionState(id: "a", cwd: "/work/web-app", now: 1000)
        XCTAssertEqual(AgentCounts.title(of: s), "")
        s.firstPrompt = String(repeating: "x", count: 80)
        XCTAssertEqual(AgentCounts.title(of: s).count, 60)
        s.sessionTitle = "Add order filters"
        XCTAssertEqual(AgentCounts.title(of: s), "Add order filters")
    }
}
