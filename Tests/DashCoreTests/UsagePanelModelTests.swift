import XCTest
@testable import DashCore

final class UsagePanelModelTests: XCTestCase {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    func testResetWords() {
        let now = 1_700_000_000.0
        XCTAssertEqual(UsagePanelModel.resetText(now + 2 * 3600 + 10 * 60, now: now), "resets in 2 h 10 min")
        XCTAssertEqual(UsagePanelModel.resetText(now + 3 * 3600, now: now), "resets in 3 h")
        XCTAssertEqual(UsagePanelModel.resetText(now + 25 * 60, now: now), "resets in 25 min")
        XCTAssertEqual(UsagePanelModel.resetText(now - 1, now: now), "reset")
        XCTAssertEqual(UsagePanelModel.resetText(nil, now: now), "")
        // 1_700_000_000 is Tue 14 Nov 2023 22:13 UTC; two days on is Thu.
        XCTAssertEqual(UsagePanelModel.resetText(now + 2 * 86_400, now: now, calendar: utc), "resets Thu\u{00A0}10:13\u{00A0}PM")
    }

    func testModelKeepsMetersAndOrdersTools() {
        let m = UsagePanelModel.make(five: (22, 1_700_007_800), week: (38, nil), now: 1_700_000_000, cost: 41.8, tokens: 14_200_000, lines: 1240,
                                     tokensByDay: [("2026-12-05", "5", 2), ("2026-12-06", "6", 4)],
                                     toolCost: [("Codex", 8.1), ("Claude Code", 29.3), ("Cursor", 0), ("Cursor tab", 4.4)])
        XCTAssertEqual(m.meters.map(\.name), ["5-hour limit", "Weekly limit"])
        XCTAssertEqual(m.meters[1].reset, "")
        XCTAssertEqual(m.tools.map(\.name), ["Claude Code", "Codex", "Cursor tab"], "by cost, a zero tool dropped")
        XCTAssertEqual(m.tools[0].fraction, 1)
        XCTAssertEqual(m.tools[1].fraction, 8.1 / 29.3, accuracy: 1e-9)
        XCTAssertEqual(m.days.map(\.value), [2, 4])
    }

    func testNoLimitsNoMeters() {
        let m = UsagePanelModel.make(five: nil, week: nil, now: 0, cost: 0, tokens: 0, lines: 0, tokensByDay: [], toolCost: [])
        XCTAssertTrue(m.meters.isEmpty); XCTAssertTrue(m.tools.isEmpty)
    }

    func testTodayByHourHas24BarsMidnightFirst() {
        var hours = Array(repeating: 0, count: 24); hours[0] = 5; hours[13] = 900
        let m = UsagePanelModel.make(five: nil, week: nil, now: 0, cost: 0, tokens: 0, lines: 0, tokensByDay: [], toolCost: [], tokensByHour: hours)
        XCTAssertEqual(m.hours.count, 24)
        XCTAssertEqual(m.hours[0].label, "12\u{00A0}AM"); XCTAssertEqual(m.hours[13].value, 900); XCTAssertEqual(m.hours[23].id, "23")
        XCTAssertTrue(UsagePanelModel.make(five: nil, week: nil, now: 0, cost: 0, tokens: 0, lines: 0, tokensByDay: [], toolCost: []).hours.isEmpty)
    }
}
