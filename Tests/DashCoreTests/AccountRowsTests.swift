import NotchCore
import XCTest
@testable import DashCore

final class AccountRowsTests: XCTestCase {
    private var calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Kolkata")!; return c }()
    /// Friday 1 January 2027, 4:10 PM.
    private let now = 1_798_800_000.0

    private func week(_ used: Double, _ reset: Double? = nil) -> AccountWindow { AccountWindow(id: "week", label: "Week", kind: .weekly, used: used, resetsAt: reset, minutes: 10_080) }
    private func five(_ used: Double, _ reset: Double? = nil) -> AccountWindow { AccountWindow(id: "session", label: "5-hour", kind: .session, used: used, resetsAt: reset, minutes: 300) }
    private func model(_ name: String, _ used: Double) -> AccountWindow { AccountWindow(id: "model-" + name, label: name + " week", kind: .model, used: used, resetsAt: now + 90_000, minutes: 10_080) }
    private func rows(_ all: [(AIAccount, AccountReading?)]) -> [AccountRow] {
        AccountRows.make(AccountMatch.groups(all.map(\.0), Dictionary(uniqueKeysWithValues: all.compactMap { a, r in r.map { (a.id, $0) } })), now: now, calendar: calendar)
    }
    private let work = AIAccount(id: "claude-work", tool: .claude, name: "Work", folder: "/tmp/made-up/work")

    func testTheWordsOfARow() {
        let r = rows([(.standard(.claude), AccountReading(windows: [five(42, now + 7_200), model("Fable", 1), week(16.4, now + 2 * 86_400)], at: now - 30, plan: "max"))])[0]
        XCTAssertEqual(r.title, "Claude Code"); XCTAssertNil(r.name); XCTAssertEqual(r.about, "Max"); XCTAssertNil(r.asOf); XCTAssertNil(r.note)
        XCTAssertEqual(r.limits.map { "\($0.left) \($0.of)" }, ["84% left of the week", "58% left of 5 hours", "99% left of the Fable week"])
        XCTAssertEqual(r.limits[0].part, 0.84, accuracy: 0.001)
        XCTAssertEqual(r.limits.map(\.reset), ["resets Sun\u{00A0}4:10\u{00A0}PM", "resets 6:10\u{00A0}PM", "resets Sat\u{00A0}5:10\u{00A0}PM"])
        XCTAssertEqual(r.limits[1].help, "42% used, 58% left of 5 hours. Resets 6:10\u{00A0}PM.")
    }

    func testTheShorterWordsOfASmallWindow() {
        let r = rows([(.standard(.claude), AccountReading(windows: [five(42, now + 7_200), model("Fable", 1), week(16.4, now + 2 * 86_400)], at: now - 30))])[0]
        XCTAssertEqual(r.limits.map(\.brief), ["of the week", "of 5 hours", "of Fable"])
        XCTAssertEqual(r.limits.map { AccountRow.clock($0.reset) }, ["Sun\u{00A0}4:10\u{00A0}PM", "6:10\u{00A0}PM", "Sat\u{00A0}5:10\u{00A0}PM"])
        // A clock with no day is today's, and stays.
        XCTAssertEqual(r.limits.map { AccountRow.day($0.reset) }, ["resets Sun", "resets 6:10\u{00A0}PM", "resets Sat"])
        let far = rows([(.standard(.codex), AccountReading(windows: [week(1, now + 16 * 86_400)], at: now))])[0].limits[0]
        XCTAssertEqual(AccountRow.day(far.reset), "resets 17 Jan"); XCTAssertEqual(AccountRow.clock(AccountRow.day(far.reset)), "17 Jan")
        XCTAssertEqual(AccountRow.day(""), ""); XCTAssertEqual(AccountRow.clock(""), "")
    }

    func testAmberAndRedAreAtTheAppsOwnLevels() {
        let levels = [0, 69, 69.6, 70, 89, 90, 100].map { AccountRow.Level.of(used: $0) }
        XCTAssertEqual(levels, [.calm, .calm, .amber, .amber, .amber, .red, .red])
        let out = rows([(.standard(.codex), AccountReading(windows: [week(99.7, now + 60)], at: now))])[0].limits[0]
        XCTAssertEqual(out.left, "Nothing left"); XCTAssertEqual(out.part, 0); XCTAssertEqual(out.help, "100% used, nothing left of the week. Resets 4:11\u{00A0}PM.")
    }

    func testOtherLimitsComeTightestFirst() {
        let r = rows([(.standard(.claude), AccountReading(windows: [model("Opus", 20), model("Fable", 71), week(50), five(1)], at: now))])[0]
        XCTAssertEqual(r.limits.map(\.id), ["week", "session", "model-Fable", "model-Opus"])
        let c = rows([(.standard(.cursor), AccountReading(windows: [AccountWindow(id: "total", label: "Overall", kind: .monthly, used: 30), AccountWindow(id: "auto", label: "Cursor models", kind: .monthly, used: 10),
                                                                    AccountWindow(id: "api", label: "Other models", kind: .monthly, used: 92)], at: now))])[0]
        XCTAssertEqual(c.limits.map { "\($0.left) \($0.of)" }, ["70% left of the month", "8% left for other models", "90% left for Cursor models"])
        let credit = rows([(.standard(.codex), AccountReading(windows: [AccountWindow(id: "credit", label: "Monthly credit limit", kind: .monthly, used: 25)], at: now, plan: "self_serve_business_usage_based"))])[0]
        XCTAssertEqual(credit.limits[0].of, "of the month\u{2019}s credits"); XCTAssertEqual(credit.plan, "Business")
    }

    func testOldNumbersSayWhen() {
        func one(_ r: AccountReading) -> AccountRow { rows([(.standard(.codex), r)])[0] }
        XCTAssertNil(one(AccountReading(windows: [week(2)], at: now - 3_500)).asOf)
        let old = one(AccountReading(windows: [week(2)], at: now - 7_200, plan: "plus"))
        XCTAssertEqual(old.about, "Plus \u{00B7} as of 2:10\u{00A0}PM"); XCTAssertTrue(old.isOld)
        // A log's reading always says when, and a failed try why.
        XCTAssertEqual(one(AccountReading(windows: [week(2)], at: now - 60, source: .log)).asOf, "as of 4:09\u{00A0}PM")
        let out = one(AccountReading(windows: [week(2)], at: now - 86_400, plan: "plus", failure: .signedOut, triedAt: now))
        XCTAssertEqual(out.about, "Signed out \u{00B7} as of Thu\u{00A0}4:10\u{00A0}PM")
    }

    func testAWindowThatIsOverIsNotShown() {
        let r = rows([(.standard(.claude), AccountReading(windows: [five(90, now - 10), week(40, now + 500)], at: now - 20_000))])[0]
        XCTAssertEqual(r.limits.map(\.id), ["week"])
        let gone = rows([(.standard(.claude), AccountReading(windows: [week(100, now - 10)], at: now - 20_000))])[0]
        XCTAssertTrue(gone.limits.isEmpty); XCTAssertEqual(gone.note, "Started over since it was read"); XCTAssertNil(gone.asOf)
    }

    func testWhatStandsWhereThereAreNoLimits() {
        func note(_ account: AIAccount, _ f: LimitFailure, at: Double = 0) -> AccountRow? { rows([(account, AccountReading(at: at, failure: f, triedAt: now))]).first }
        XCTAssertNil(note(.standard(.codex), .signedOut), "A tool that was never signed in is not an account")
        XCTAssertNil(note(.standard(.claude), .notInstalled))
        XCTAssertEqual(note(.standard(.codex), .signedOut, at: now - 9e5)?.note, "Signed out of Codex")
        XCTAssertEqual(note(work, .noFolder)?.note, "Not signed in yet"); XCTAssertEqual(note(work, .noFolder)?.needsSetup, true)
        XCTAssertEqual(note(.standard(.codex), .apiKey, at: now)?.note, "Signed in with an API key, which has no plan limits")
        XCTAssertEqual(note(.standard(.codex), .noAnswer)?.note, "Codex did not answer")
        XCTAssertEqual(note(.standard(.cursor), .noKey, at: now)?.isQuiet, true)
        XCTAssertEqual(note(.standard(.cursor), .noPercent, at: now)?.note, "Cursor gives no percentage for this plan")
        XCTAssertEqual(rows([(.standard(.codex), nil)])[0].note, "Reading\u{2026}")
    }

    func testNames() {
        let fine = AccountReading(windows: [week(2)], at: now)
        XCTAssertEqual(rows([(.standard(.claude), fine), (work, fine), (.standard(.codex), fine)]).map(\.name), ["Main", "Work", nil])
        XCTAssertEqual(rows([(.standard(.claude, name: "Home"), fine)]).map(\.fullName), ["Claude Code, Home"])
        XCTAssertEqual(["max", "prolite", "enterprise_cbp_usage_based", "", "something_new"].map { AccountRows.plan($0) }, ["Max", "Pro Lite", "Enterprise", nil, nil])
    }
}
