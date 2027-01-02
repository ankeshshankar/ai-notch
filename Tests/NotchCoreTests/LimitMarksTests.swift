import XCTest
@testable import NotchCore

/// What a limit's alert is sent for: each account's readings go in, one after the other, and the alerts come out.
final class LimitMarksTests: XCTestCase {
    private let start = 1_800_000_000.0, day = 86400.0
    private var marks = LimitMarks()
    override func setUp() { marks = LimitMarks() }

    private let claude = AIAccount.standard(.claude), codex = AIAccount.standard(.codex), cursor = AIAccount.standard(.cursor)
    private let work = AIAccount(id: "claude-1", tool: .claude, name: "Work", folder: "/work")

    private func five(_ used: Double, _ reset: Double?) -> AccountWindow { AccountWindow(id: "session", label: "5-hour", kind: .session, used: used, resetsAt: reset, minutes: 300) }
    private func week(_ used: Double, _ reset: Double?) -> AccountWindow { AccountWindow(id: "week", label: "Week", kind: .weekly, used: used, resetsAt: reset, minutes: 10080) }
    private func months(_ used: [Double], _ reset: Double?) -> [AccountWindow] {
        zip([("total", "Overall"), ("auto", "Cursor models"), ("api", "Other models")], used).map { AccountWindow(id: $0.0, label: $0.1, kind: .monthly, used: $1, resetsAt: reset, minutes: 43200) }
    }
    private func group(_ account: AIAccount, _ windows: [AccountWindow], at: Double, failure: LimitFailure? = nil, tried: Double? = nil, ids: [String]? = nil) -> AccountMatch.Group {
        .init(account: account, reading: AccountReading(windows: windows, at: at, failure: failure, triedAt: tried ?? at), ids: ids ?? [account.id])
    }
    /// What one reading tells, a moment after it was made: "80 week", "95 total api".
    @discardableResult private func read(_ account: AIAccount, _ windows: [AccountWindow], at: Double) -> [String] { said([group(account, windows, at: at)], now: at + 1) }
    private func said(_ groups: [AccountMatch.Group], now: Double) -> [String] {
        marks.take(groups, now: now).map { ([String($0.mark)] + $0.windows.map(\.id)).joined(separator: " ") }
    }

    // MARK: Once for each mark and window

    func testEachMarkOnce() {
        let reset = start + 5 * day
        XCTAssertEqual(read(codex, [week(70, reset)], at: start), [])
        XCTAssertEqual(read(codex, [week(79.4, reset)], at: start + 900), [])
        XCTAssertEqual(read(codex, [week(80, reset)], at: start + 1800), ["80 week"])
        XCTAssertEqual(read(codex, [week(88, reset)], at: start + 2700), [])
        XCTAssertEqual(read(codex, [week(95, reset)], at: start + 3600), ["95 week"])
        XCTAssertEqual(read(codex, [week(100, reset)], at: start + 4500), [])
    }

    /// What is told is a whole number: by that number it is told, so "5% left" comes once.
    func testAMarkIsPassedByTheNumberThatIsShown() {
        let reset = start + 5 * day
        read(codex, [week(94.4, reset)], at: start)
        XCTAssertEqual(read(codex, [week(94.49, reset)], at: start + 900), [])
        let alert = marks.take([group(codex, [week(94.6, reset)], at: start + 1800)], now: start + 1801)
        XCTAssertEqual(alert.map(\.mark), [95])
        XCTAssertEqual(alert.first?.windows.map(\.percent), [95])
        XCTAssertEqual(read(codex, [week(95.1, reset)], at: start + 2700), [])
        read(work, [week(10, reset)], at: start)
        XCTAssertEqual(read(work, [week(79.5, reset)], at: start + 900), ["80 week"])
        XCTAssertEqual(read(work, [week(80.4, reset)], at: start + 1800), [])
    }

    func testAJumpPastBothIsOneAlert() {
        let reset = start + 5 * day
        read(codex, [week(40, reset)], at: start)
        XCTAssertEqual(read(codex, [week(97, reset)], at: start + 900), ["95 week"])
        XCTAssertEqual(read(codex, [week(97, reset)], at: start + 1800), [], "and the 80% one does not come after it")
    }

    func testEachMarkAndEachWindowOnItsOwn() {
        let near = start + 4 * 3600, far = start + 5 * day
        read(claude, [five(10, near), week(10, far)], at: start)
        XCTAssertEqual(read(claude, [five(81, near), week(10, far)], at: start + 900), ["80 session"])
        XCTAssertEqual(read(claude, [five(96, near), week(10, far)], at: start + 1800), ["95 session"])
        XCTAssertEqual(read(claude, [five(96, near), week(82, far)], at: start + 2700), ["80 week"])
        XCTAssertEqual(read(claude, [five(97, near), week(83, far)], at: start + 3600), [])
    }

    func testAResetThatMovesAFewMinutesIsTheSameWindow() {
        // As logged: the same window's reset fell on both sides of a minute, and was told each time.
        let reset = 29_896_310 * 60.0, at = reset - 3 * 3600
        read(claude, [five(10, reset)], at: at)
        XCTAssertEqual([-1.2, 1.2, -0.6, 300, -300, 3].enumerated().flatMap { read(claude, [five(85, reset + $1)], at: at + 900 * Double($0 + 1)) }, ["80 session"])
    }

    func testAResetThatCreepsIsStillTheSameWindow() {
        let reset = start + 5 * day
        read(codex, [week(10, reset)], at: start)
        XCTAssertEqual((1...60).flatMap { read(codex, [week(85, reset + Double($0) * 50)], at: start + 900 * Double($0)) }, ["80 week"], "fifty minutes in all")
    }

    func testAResetThatMovesAsItPasses() {
        let reset = start + 3600
        read(codex, [five(10, reset)], at: start)
        XCTAssertEqual(read(codex, [five(90, reset)], at: start + 3000), ["80 session"])
        XCTAssertEqual(read(codex, [five(90, reset + 8)], at: reset + 2), [], "the same window, for six seconds more")
        XCTAssertEqual(read(codex, [five(90, reset - 8)], at: reset + 2), [], "over: what was used says nothing now")
    }

    func testTheNextWindowIsToldAgain() {
        let reset = start + 3600
        read(claude, [five(10, reset)], at: start)
        XCTAssertEqual(read(claude, [five(96, reset)], at: start + 900), ["95 session"])
        XCTAssertEqual(read(claude, [five(3, reset + 5 * 3600)], at: reset + 60), [])
        XCTAssertEqual(read(claude, [five(83, reset + 5 * 3600)], at: reset + 7200), ["80 session"])
        XCTAssertEqual(read(claude, [five(83, reset + 10 * 3600)], at: reset + 5 * 3600 + 60), ["80 session"], "also with no reading in between")
    }

    func testAShortWindowFollowsAnother() {
        func half(_ used: Double, _ reset: Double) -> AccountWindow { AccountWindow(id: "session", label: "30-minute", kind: .session, used: used, resetsAt: reset, minutes: 30) }
        read(codex, [half(10, start + 1000)], at: start)
        XCTAssertEqual(read(codex, [half(85, start + 1000)], at: start + 600), ["80 session"])
        XCTAssertEqual(read(codex, [half(85, start + 1005)], at: start + 700), [])
        XCTAssertEqual(read(codex, [half(85, start + 2800)], at: start + 1700), ["80 session"])
    }

    func testATerminalThatRepeatsItsLastAnswer() {
        // The status line of a quiet terminal gives the numbers of its last answer as new ones.
        let old = start + 2 * day, new = start + 6 * day
        read(claude, [week(70, old)], at: start)
        XCTAssertEqual(read(claude, [week(86, old)], at: start + 900), ["80 week"])
        XCTAssertEqual(read(claude, [week(70, old)], at: start + 1000), [])
        XCTAssertEqual(read(claude, [week(86, old)], at: start + 1100), [], "less and more again in one window")
        XCTAssertEqual(read(claude, [week(81, new)], at: start + 1200), ["80 week"], "the week began anew before its time")
        XCTAssertEqual(read(claude, [week(86, old)], at: start + 1300), [], "and the old one comes back")
        XCTAssertEqual(read(claude, [week(82, new)], at: start + 1400), [])
    }

    // MARK: A limit that does not say when it resets

    func testNoResetKnownIsOnceAWindow() {
        read(codex, [week(10, nil)], at: start)
        XCTAssertEqual(read(codex, [week(84, nil)], at: start + day), ["80 week"])
        XCTAssertEqual(read(codex, [week(83, nil)], at: start + 2 * day), [], "not each day")
        XCTAssertEqual(read(codex, [week(96, nil)], at: start + 3 * day), ["95 week"])
        XCTAssertEqual(read(codex, [week(97, nil)], at: start + 7 * day), [])
        XCTAssertEqual(read(codex, [week(85, nil)], at: start + 7.5 * day), ["80 week"], "much less is used: it started over")
        XCTAssertEqual(read(codex, [week(85, nil)], at: start + 15 * day), ["80 week"], "its length has passed since")
    }

    func testNoResetKnownFallsInBetween() {
        func credit(_ used: Double) -> [AccountWindow] { [AccountWindow(id: "credit", label: "Monthly credit limit", kind: .monthly, used: used)] }
        read(codex, credit(10), at: start)
        XCTAssertEqual(read(codex, credit(80.2), at: start + 900), ["80 credit"])
        XCTAssertEqual(read(codex, credit(79.4), at: start + 1800), [])
        XCTAssertEqual(read(codex, credit(80.1), at: start + 2700), [], "a little less is no reset")
        XCTAssertEqual(read(codex, credit(2), at: start + 3600), [])
        XCTAssertEqual(read(codex, credit(81), at: start + 4500), ["80 credit"])
    }

    func testAResetThatIsSaidOnlySometimes() {
        let reset = start + 2 * day
        read(codex, [week(10, reset)], at: start)
        XCTAssertEqual(read(codex, [week(85, nil)], at: start + 900), ["80 week"])
        XCTAssertEqual(read(codex, [week(86, reset)], at: start + 1800), [])
        XCTAssertEqual(read(codex, [week(87, nil)], at: start + 2700), [])
        XCTAssertEqual(read(codex, [week(87, nil)], at: reset + 60), ["80 week"], "the reset that was said has passed")
        XCTAssertEqual(read(codex, [week(87, reset + 14 * day)], at: reset + 7 * day + 60), ["80 week"], "that window began after the last one was told")
    }

    // MARK: The first reading, the update, a start of the app

    func testWhatIsOverAtFirstIsNoNews() {
        let reset = start + 5 * day
        XCTAssertEqual(said([group(codex, [five(99, start + 3600), week(85, reset)], at: start), group(cursor, months([90, 97, 85], reset), at: start), group(work, [week(96, reset)], at: start)], now: start + 1), [],
                       "the update, with every limit over a mark")
        XCTAssertEqual(read(codex, [five(99, start + 3600), week(86, reset)], at: start + 900), [])
        XCTAssertEqual(read(codex, [week(95, reset)], at: start + 1800), ["95 week"], "the next mark is told")
        XCTAssertEqual(read(cursor, months([96, 98, 86], reset), at: start + 1800), ["95 total"])
        XCTAssertEqual(read(work, [week(81, reset + 7 * day)], at: reset + day), ["80 week"], "and so is the next window")
    }

    func testAnOldReadingIsNoFirstOne() {
        let reset = start + 5 * day
        XCTAssertEqual(said([group(codex, [week(40, reset)], at: start)], now: start + day), [])
        XCTAssertEqual(read(codex, [week(85, reset)], at: start + day + 60), [])
        XCTAssertEqual(read(codex, [week(96, reset)], at: start + day + 960), ["95 week"])
    }

    func testAStartOfTheAppDoesNotRepeat() throws {
        let reset = start + 5 * day
        read(codex, [week(10, reset)], at: start)
        XCTAssertEqual(read(codex, [week(85, reset)], at: start + 900), ["80 week"])
        marks = try JSONDecoder().decode(LimitMarks.self, from: JSONEncoder().encode(marks))
        XCTAssertEqual(read(codex, [week(85, reset + 2)], at: start + 1800), [])
        XCTAssertEqual(read(codex, [week(96, reset)], at: start + 2700), ["95 week"])
    }

    func testAMarkPassedWhileTheAppWasClosed() throws {
        let reset = start + 5 * day
        read(codex, [week(70, reset)], at: start)
        marks = try JSONDecoder().decode(LimitMarks.self, from: JSONEncoder().encode(marks))
        XCTAssertEqual(read(codex, [week(85, reset)], at: start + day), ["80 week"])
    }

    func testIdsKeptByAnOlderVersionStillCount() {
        let five = { self.five($0, 29_896_310 * 60 + 20) }, week = { self.week($0, 29_901_000 * 60) }, at = 29_896_200 * 60.0
        func old(_ sent: [String], _ windows: [AccountWindow]) -> [String] {
            marks = LimitMarks(sent: sent)
            return read(claude, windows, at: at)
        }
        XCTAssertEqual(old(["5-hour-80-29896309", "weekly-80-29901000"], [five(85), week(96)]), ["95 week"])
        XCTAssertEqual(old(["5-hour-80-29896309", "5-hour-95-29896309", "weekly-95-29901000"], [five(96), week(96)]), [])
        XCTAssertEqual(old(["5-hour-80-29896010"], [five(85)]), ["80 session"], "the window before")
        XCTAssertEqual(old(["5-hour-80-", "junk", "5-hour-80-x", "-", "", "weekly-80-20000"], [five(85)]), ["80 session"])
        XCTAssertEqual(old([], [five(85), week(96)]), [], "nothing was sent before: the first reading is where it starts")
    }

    // MARK: Readings that say nothing

    func testAnOldReadingTellsNothing() {
        let reset = start + 5 * day
        read(codex, [week(10, reset)], at: start)
        let over = group(codex, [week(96, reset)], at: start + 900)
        XCTAssertEqual(said([over], now: start + 900 + LimitMarks.freshFor + 1), [])
        XCTAssertEqual(said([over], now: start + 900 - 61), [], "from a clock that was wrong")
        XCTAssertEqual(said([over], now: start + 900 + LimitMarks.freshFor), ["95 week"])
    }

    func testAFailedReadingTellsNothing() {
        let reset = start + 5 * day
        read(codex, [week(10, reset)], at: start)
        XCTAssertEqual(said([group(codex, [week(96, reset)], at: start + 900, failure: .offline, tried: start + 960)], now: start + 961), [], "the numbers from before")
        XCTAssertEqual(said([group(codex, [], at: start + 970, failure: .signedOut, tried: start + 970)], now: start + 971), [])
        XCTAssertEqual(said([.init(account: codex, reading: nil, ids: ["codex"])], now: start + 971), [])
        let logged = AccountReading.codex(asked: .failed(.offline, at: start + 960, before: nil), log: AccountReading(windows: [week(96, reset)], at: start + 1000, source: .log))
        XCTAssertEqual(said([.init(account: codex, reading: logged, ids: ["codex"])], now: start + 1001), ["95 week"], "newer numbers from a chat's log count")
    }

    func testAReadingThatGoesMissing() {
        let near = start + 4 * 3600, far = start + 5 * day
        read(codex, [five(10, near), week(10, far)], at: start)
        XCTAssertEqual(read(codex, [five(85, near), week(85, far)], at: start + 900), ["80 session week"])
        XCTAssertEqual(read(codex, [five(86, near)], at: start + 1800), [], "one limit is not given")
        XCTAssertEqual(said([group(codex, [], at: start + 2700, failure: .noLimits)], now: start + 2701), [], "nor any")
        XCTAssertEqual(said([], now: start + 2800), [], "nor the account")
        XCTAssertEqual(read(codex, [five(87, near), week(86, far)], at: start + 3600), [], "they are back")
    }

    // MARK: Several accounts, several limits

    func testTwoAccountsOfOneTool() {
        let reset = start + 5 * day
        XCTAssertEqual(said([group(claude, [week(10, reset)], at: start), group(work, [week(10, reset)], at: start)], now: start + 1), [])
        let alerts = marks.take([group(claude, [week(20, reset)], at: start + 900), group(work, [week(85, reset)], at: start + 900)], now: start + 901)
        XCTAssertEqual(alerts.map(\.account), [work])
        XCTAssertEqual(alerts.map(\.isOneOfMany), [true])
        XCTAssertEqual(said([group(claude, [week(85, reset)], at: start + 1800), group(work, [week(86, reset)], at: start + 1800)], now: start + 1801), ["80 week"], "the other one, by itself")
        XCTAssertEqual(said([group(claude, [week(96, reset)], at: start + 2700), group(work, [week(96, reset)], at: start + 2700)], now: start + 2701), ["95 week", "95 week"], "one for each")
    }

    func testOneSignInInTwoFolders() {
        let reset = start + 5 * day, both = ["claude", "claude-1"]
        read(claude, [week(10, reset)], at: start)
        XCTAssertEqual(said([group(claude, [week(85, reset)], at: start + 900, ids: both)], now: start + 901), ["80 week"])
        XCTAssertEqual(said([group(claude, [week(86, reset)], at: start + 1800), group(work, [week(86, reset)], at: start + 1800)], now: start + 1801), [], "one folder's sign-in could not be read: it is the same plan")
        XCTAssertEqual(said([group(claude, [week(96, reset)], at: start + 2700, ids: both)], now: start + 2701), ["95 week"])
        XCTAssertEqual(said([group(claude, [week(97, reset)], at: start + 3600, ids: both)], now: start + 3601), [])
    }

    func testThreeCursorLimitsAreOneAlert() {
        let reset = start + 12 * day
        read(cursor, months([70, 60, 75], reset), at: start)
        XCTAssertEqual(read(cursor, months([82, 88, 96], reset), at: start + 900), ["95 api auto total"])
        XCTAssertEqual(read(cursor, months([83, 89, 97], reset), at: start + 1800), [])
        XCTAssertEqual(read(cursor, months([95, 95, 99], reset), at: start + 2700), ["95 total auto"], "only what passed now")
    }

    func testAModelsOwnLimitIsNotTold() {
        func model(_ used: Double) -> AccountWindow { AccountWindow(id: "model-x", label: "X week", kind: .model, used: used, resetsAt: start + 5 * day, minutes: 10080) }
        read(claude, [model(10)], at: start)
        XCTAssertEqual(read(claude, [model(99)], at: start + 900), [])
    }

    // MARK: The pace

    /// Readings of one limit, each so many seconds after the start: what the last one that is told says of its end, in seconds too.
    private func end(_ readings: [(at: Double, used: Double)], reset: Double = 4 * 3600) -> Double? {
        marks = LimitMarks()
        var told: [Double?] = []
        for reading in readings { told += marks.take([group(claude, [five(reading.used, start + reset)], at: start + reading.at)], now: start + reading.at).map(\.runsOutAt) }
        XCTAssertFalse(told.isEmpty, "nothing was told at all")
        return told.last.flatMap { $0 }.map { ($0 - start).rounded() }
    }

    func testWhenItRunsOut() {
        // 10% in 30 minutes: the last 20% in an hour.
        XCTAssertEqual(end([(0, 70), (1800, 80)]), 5400)
        XCTAssertNil(end([(0, 70), (1800, 80)], reset: 5000), "the reset comes first")
        XCTAssertEqual(end([(0, 70), (1700, 60), (1800, 80)]), 5400, "an old number in the same window does not make the pace look fast")
        XCTAssertNil(end([(0, 70), (1800, 99.7)]), "it is used up")
        marks = LimitMarks()
        read(claude, [five(70, start + 4 * 3600)], at: start)
        let next = marks.take([group(claude, [five(85, start + 9 * 3600)], at: start + 1800)], now: start + 1800)
        XCTAssertEqual(next.map(\.mark), [80])
        XCTAssertNil(next.first?.runsOutAt, "another window")
    }

    /// The tools give whole numbers: a first 79% may be all but 80%.
    func testOnePointMoreIsNoPace() {
        XCTAssertNil(end([(0, 79), (90, 80)]), "ninety seconds after the first reading")
        XCTAssertNil(end([(0, 79), (900, 80)]), "nor with a quarter of an hour: when it rose to 79% is not known")
        XCTAssertNil(end([(0, 79), (600, 79), (1200, 79), (1290, 80)]), "it stood there from the first")
        XCTAssertEqual(end([(0, 78), (900, 80)]), 9900, "two points are one and more")
    }

    func testAPaceFromWhenItRose() {
        // Seen to rise to 79% within a minute, and to 80% a quarter of an hour later: a point in 15 minutes.
        XCTAssertEqual(end([(0, 78), (60, 79), (120, 79), (900, 79), (960, 80)], reset: 9 * 3600), 960 + 20 * 900)
        // It may have stood at 79% for two hours before it was read.
        XCTAssertNil(end([(0, 78.6), (7200, 79), (8100, 80)], reset: 90 * 3600))
        XCTAssertEqual(end([(0, 78.6), (7200, 79), (8100, 79), (14_400, 80)], reset: 90 * 3600), 14_400 + 20 * 7200, "two hours later that says enough")
        XCTAssertEqual(end([(0, 78), (7200, 79), (8100, 80)], reset: 90 * 3600), 8100 + 20 * 4050, "two points since the first")
    }

    func testAPaceOverTooShortATime() {
        XCTAssertNil(end([(0, 70), (60, 71), (300, 80)]), "one big request")
        XCTAssertEqual(end([(0, 70), (60, 71), (300, 76), (700, 80)]), 700 + (20 * 640 / 9).rounded(), "over the last ten minutes and more, not since the first")
        XCTAssertNil(end([(0, 70.2), (30, 74.1), (599, 80.4)]))
        XCTAssertEqual(end([(0, 70), (600, 80)]), 1800)
    }
}
