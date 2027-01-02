import XCTest
@testable import DashCore
@testable import NotchCore

/// What a limit's notification says.
final class LimitWordsTests: XCTestCase {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Kolkata")!; return c }
    private func time(_ text: String) -> Double { ISO8601DateFormatter().date(from: text + ":00+05:30")!.timeIntervalSince1970 }
    /// Saturday.
    private var now: Double { time("2027-01-02T14:00") }
    private func words(_ account: AIAccount, _ windows: [AccountWindow], many: Bool = false, out: Double? = nil) -> [String] {
        let alert = LimitAlert(account: account, isOneOfMany: many, mark: 80, windows: windows, runsOutAt: out)
        return [LimitWords.title(alert), LimitWords.body(alert, now: now, calendar: calendar)].map { $0.replacingOccurrences(of: "\u{00A0}", with: " ") }
    }
    private func five(_ used: Double, _ reset: Double?) -> AccountWindow { AccountWindow(id: "session", label: "5-hour", kind: .session, used: used, resetsAt: reset, minutes: 300) }
    private func week(_ used: Double, _ reset: Double?) -> AccountWindow { AccountWindow(id: "week", label: "Week", kind: .weekly, used: used, resetsAt: reset, minutes: 10080) }
    private func month(_ id: String, _ used: Double, _ reset: Double?) -> AccountWindow { AccountWindow(id: id, label: id, kind: .monthly, used: used, resetsAt: reset) }

    func testOneLimit() {
        XCTAssertEqual(words(.standard(.claude), [five(82.3, time("2027-01-02T18:30"))], out: time("2027-01-02T17:10")),
                       ["Claude Code: 18% left of 5 hours", "82% used. Resets 6:30 PM. At this pace it runs out at about 5:10 PM."])
        XCTAssertEqual(words(.standard(.codex), [week(80, time("2027-01-06T21:30"))]), ["Codex: 20% left of the week", "80% used. Resets Wed 9:30 PM."])
        XCTAssertEqual(words(.standard(.codex), [week(100, nil)]), ["Codex: nothing left of the week", "100% used."])
    }

    func testWhoseItIs() {
        let work = AIAccount(id: "codex-1", tool: .codex, name: "Work", folder: "/work"), reset = time("2027-01-06T21:30")
        XCTAssertEqual(words(work, [week(95, reset)], many: true)[0], "Codex, Work: 5% left of the week")
        XCTAssertEqual(words(.standard(.claude), [week(95, reset)], many: true)[0], "Claude Code, Main: 5% left of the week", "as the Usage page calls the one without a name")
    }

    func testSeveralLimits() {
        let reset = time("2027-01-17T05:30")
        XCTAssertEqual(words(.standard(.cursor), [month("api", 96, reset), month("auto", 88, reset), month("total", 82, reset)]),
                       ["Cursor: 4% left for other models", "Also 12% left for Cursor models and 18% left of the month. All reset 17 Jan, 5:30 AM."])
        XCTAssertEqual(words(.standard(.cursor), [month("api", 96, nil), month("total", 82, nil)])[1], "Also 18% left of the month.")
        XCTAssertEqual(words(.standard(.cursor), [month("api", 96, reset), month("total", 82, reset)])[1], "Also 18% left of the month. Both reset 17 Jan, 5:30 AM.")
        XCTAssertEqual(words(.standard(.codex), [five(96, time("2027-01-02T18:30")), week(82, time("2027-01-06T21:30"))]),
                       ["Codex: 4% left of 5 hours", "Resets 6:30 PM. Also 18% left of the week, which resets Wed 9:30 PM."])
        XCTAssertEqual(words(.standard(.codex), [five(96, nil), week(82, time("2027-01-06T21:30"))])[1], "Also 18% left of the week, which resets Wed 9:30 PM.")
    }
}
