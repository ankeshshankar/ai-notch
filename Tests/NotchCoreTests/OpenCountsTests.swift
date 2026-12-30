import XCTest
@testable import NotchCore

final class OpenCountsTests: XCTestCase {
    func testCountsPerDayAndName() {
        var counts = OpenCounts()
        counts.add("panel Agents", day: "2026-12-30")
        counts.add("panel Agents", day: "2026-12-30")
        counts.add("page today", day: "2026-12-30")
        counts.add("panel Agents", day: "2026-12-31")
        XCTAssertEqual(counts.days, ["2026-12-30": ["panel Agents": 2, "page today": 1], "2026-12-31": ["panel Agents": 1]])
        XCTAssertEqual(OpenCounts(data: counts.data), counts, "what is written reads back the same")
    }

    func testOldDaysGoAndABrokenFileCountsAsNone() {
        var counts = OpenCounts()
        for i in 0..<(OpenCounts.kept + 5) { counts.add("page usage", day: String(format: "2026-%04d", i)) }
        XCTAssertEqual(counts.days.count, OpenCounts.kept)
        XCTAssertNil(counts.days["2026-0004"])
        XCTAssertNotNil(counts.days["2026-0005"])
        XCTAssertEqual(OpenCounts(data: Data("{".utf8)), OpenCounts())
        XCTAssertEqual(OpenCounts(data: nil), OpenCounts())
    }
}
