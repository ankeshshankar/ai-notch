import NotchCore
import XCTest
@testable import DashCore

/// The bars at the top of the Usage page and the headline under them.
final class LimitBarsTests: XCTestCase {
    private var calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Kolkata")!; return c }()
    /// Friday 1 January 2027, 4:10 PM.
    private let now = 1_798_800_000.0, hour = 3600.0, day = 86_400.0
    private let space = "\u{00A0}"

    private func week(_ used: Double, _ reset: Double?) -> AccountWindow { AccountWindow(id: "week", label: "Week", kind: .weekly, used: used, resetsAt: reset, minutes: 10_080) }
    private func five(_ used: Double, _ reset: Double?) -> AccountWindow { AccountWindow(id: "session", label: "5-hour", kind: .session, used: used, resetsAt: reset, minutes: 300) }
    private func fable(_ used: Double, _ reset: Double?) -> AccountWindow { AccountWindow(id: "model-Fable", label: "Fable week", kind: .model, used: used, resetsAt: reset, minutes: 10_080) }
    private func month(_ id: String, _ label: String, _ used: Double, _ reset: Double?) -> AccountWindow { AccountWindow(id: id, label: label, kind: .monthly, used: used, resetsAt: reset, minutes: 44_640) }
    private func cursor(_ total: Double, _ own: Double, _ others: Double, _ reset: Double) -> [AccountWindow] { [month("total", "Overall", total, reset), month("auto", "Cursor models", own, reset), month("api", "Other models", others, reset)] }

    private func account(_ tool: AccountTool, _ name: String? = nil) -> AIAccount {
        name.map { AIAccount(id: "\(tool.rawValue)-\($0)", tool: tool, name: $0, folder: "/tmp/made-up/\(tool.rawValue)-\($0)") } ?? .standard(tool)
    }
    private func rows(_ all: [(AIAccount, AccountReading?)]) -> [AccountRow] {
        AccountRows.make(AccountMatch.groups(all.map(\.0), Dictionary(uniqueKeysWithValues: all.compactMap { a, r in r.map { (a.id, $0) } })), now: now, calendar: calendar)
    }
    /// Accounts with one weekly limit each, and where each leads.
    private func lines(_ all: [(AIAccount, AccountWindow, LimitPace)]) -> [LimitLine] {
        let paces = Dictionary(uniqueKeysWithValues: all.map { ($0.0.id, $0.2) })
        return LimitLines.make(rows(all.map { ($0.0, AccountReading(windows: [$0.1], at: now - 30)) })).map { var l = $0; l.pace = paces[l.id]!; return l }
    }
    private func headline(_ lines: [LimitLine], without: [AccountRow] = []) -> LimitHeadline { .make(lines, without: without, now: now, calendar: calendar) }
    private func lasts(_ end: Double) -> LimitPace { .ends(at: end, runsOut: nil, day: "today") }
    private func short(_ hours: Double, _ day: String = "today") -> LimitPace { .ends(at: 130, runsOut: now + hours * hour, day: day) }

    // MARK: Folding

    func testCursorsTwoPartsAlwaysHaveABarEach() {
        let reset = now + 31 * day
        func line(_ w: [AccountWindow]) -> LimitLine { LimitLines.make(rows([(account(.cursor), AccountReading(windows: w, at: now - 30))]))[0] }
        // Nothing used, all alike: three bars all the same, and always in one order.
        for w in [cursor(0, 0, 0, reset), cursor(1, 0, 1, reset), cursor(4, 2, 9, reset), cursor(4, 9, 2, reset)] {
            XCTAssertEqual(line(w).bars.map(\.id), ["total", "auto", "api"]); XCTAssertEqual(line(w).main?.folded, [])
        }
        let l = line(cursor(0, 0, 0, reset))
        XCTAssertEqual(l.bars.map { l.card($0).title }, ["100% left of the month", "100% left for Cursor models", "100% left for other models"])
        XCTAssertEqual(l.card(l.bars[0]).line, "Cursor, resets 1 Feb,\(space)4:10\(space)PM.")
        XCTAssertEqual(l.card(l.bars[1]).line, "Cursor, resets 1 Feb,\(space)4:10\(space)PM.\nCursor\u{2019}s own models: Auto and Composer.")
        let spoken = l.spoken(l.bars[2])
        XCTAssertEqual(spoken.label, "Cursor, Other models"); XCTAssertTrue(spoken.value.contains("Models of other companies, such as GPT, Claude and Gemini.")); XCTAssertFalse(spoken.value.contains("\n"))
        // A part Cursor does not give is not made up.
        XCTAssertEqual(line([month("total", "Overall", 3, reset), month("api", "Other models", 1, reset)]).bars.map(\.id), ["total", "api"])
    }

    func testAUseThatRoundsToNothingIsNotCalledUnused() {
        let l = LimitLines.make(rows([(account(.cursor), AccountReading(windows: cursor(0.014, 0.005, 0.07, now + 31 * day), at: now - 30))]))[0]
        XCTAssertEqual(l.bars.map(\.limit.left), ["Over 99% left", "Over 99% left", "Over 99% left"])
        XCTAssertEqual(l.bars.map { l.card($0).line.split(separator: "\n")[1] }, ["Only 0.014% of it is used.", "Only 0.005% of it is used.", "Only 0.07% of it is used."])
        XCTAssertTrue(l.bars[2].limit.help.hasPrefix("0.07% used, over 99% left for other models."))
        XCTAssertEqual([0, 0.0002, 0.005, 0.014, 0.07, 0.4, 0.49, 0.5, 1, 99].map(AccountRows.small), [nil, "less than 0.001%", "0.005%", "0.014%", "0.07%", "0.4%", "0.49%", nil, nil, nil])
    }

    func testLimitsThatSayTheSameAreOneBar() {
        // Claude's week of one model beside the week of all.
        func bars(_ used: Double, _ one: Double, _ reset: Double?) -> [[String]] {
            LimitLines.make(rows([(account(.claude), AccountReading(windows: [week(used, now + 3 * day), fable(one, reset)], at: now - 30))]))[0].bars.map { [$0.id] + $0.folded.map(\.id) }
        }
        XCTAssertEqual(bars(0, 0, now + 3 * day), [["week", "model-Fable"]])
        XCTAssertEqual(bars(0.4, 0, now + 3 * day), [["week", "model-Fable"]], "a use that rounds to nothing is no reason for a second bar")
        XCTAssertEqual(bars(4, 2, now + 3 * day), [["week"], ["model-Fable"]])
        XCTAssertEqual(bars(0, 0, now + 4 * day), [["week"], ["model-Fable"]], "the same share, another reset")
        XCTAssertEqual(bars(0, 0, now + 3 * day + 20), [["week", "model-Fable"]], "seconds apart is one reset")
        XCTAssertEqual(bars(0, 0, nil), [["week"], ["model-Fable"]], "a reset that is not known is not the same")
        let l = LimitLines.make(rows([(account(.claude), AccountReading(windows: [week(0, now + 3 * day), fable(0, now + 3 * day)], at: now - 30))]))[0]
        XCTAssertTrue(l.card(l.bars[0]).line.hasSuffix("The same for: Fable week."))
    }

    func testAWeekAndFiveHoursAtZeroStayTwoBars() {
        let l = LimitLines.make(rows([(account(.claude), AccountReading(windows: [five(0, now + 2 * hour), week(0, now + 3 * day), fable(0, now + 3 * day)], at: now))]))[0]
        XCTAssertEqual(l.bars.map(\.id), ["week", "session"]); XCTAssertEqual(l.main?.folded.map(\.id), ["model-Fable"])
    }

    // MARK: Which rows, and their order

    func testTheLongestLimitIsTheMainBar() {
        func main(_ tool: AccountTool, _ w: [AccountWindow]) -> String? { LimitLines.make(rows([(account(tool), AccountReading(windows: w, at: now))]))[0].main?.id }
        XCTAssertEqual(main(.claude, [five(90, now + hour), fable(80, now + day), week(1, now + day)]), "week")
        XCTAssertEqual(main(.codex, [five(3, now + hour), month("credit", "Monthly credit limit", 9, now + day)]), "credit")
        XCTAssertEqual(main(.cursor, cursor(5, 90, 1, now + day)), "total")
        XCTAssertEqual(main(.codex, [five(3, now + hour)]), "session", "the only one it gives")
    }

    func testRowsKeepTheAccountsOwnOrder() {
        let all = rows([(account(.claude), AccountReading(windows: [week(10, now + day)], at: now)), (account(.claude, "Work"), nil), (account(.codex), AccountReading(at: now - 9e5, failure: .signedOut, triedAt: now)),
                        (account(.codex, "Team"), AccountReading(windows: [week(99, now + day)], at: now)), (account(.cursor), AccountReading(failure: .noKey, triedAt: now))])
        let l = LimitLines.make(all), without = LimitLines.without(all)
        // The one with the least left does not jump to the top, and one that is being read keeps its place.
        XCTAssertEqual(l.map(\.account.fullName), ["Claude Code, Main", "Claude Code, Work", "Codex, Team"]); XCTAssertNil(l[1].main)
        XCTAssertEqual(without.map(\.fullName), ["Codex, Main", "Cursor"], "every account is in one of the two")
        XCTAssertEqual(without.map(LimitLines.note), ["Codex, Main: signed out of Codex", "Cursor: add an API key to see what is left"])
        let notes = LimitLines.notes(without)
        XCTAssertEqual(notes.first, "Codex, Main: signed out of Codex \u{00B7} Cursor: add an API key to see what is left")
        XCTAssertEqual(Array(notes.dropFirst()), ["No numbers now: Codex, Main \u{00B7} Cursor", "2 accounts have no numbers now"])
        XCTAssertEqual(LimitLines.notes([]), [])
    }

    func testOldNumbersStayABarAndSayWhen() {
        let l = LimitLines.make(rows([(account(.codex), AccountReading(windows: [week(40, now + day)], at: now - 2.5 * hour, failure: .signedOut, triedAt: now))]))[0]
        XCTAssertTrue(l.account.isOld); XCTAssertEqual(l.card(l.bars[0]).line, "Codex, resets Sat\(space)4:10\(space)PM.\nSigned out, as of 1:40\(space)PM.")
    }

    // MARK: Columns

    func testTheMainBarsAreAlikeFromOneAccountToSix() {
        for isBig in [true, false] {
            let width: Double = isBig ? 1400 : 940
            var last = Double.infinity
            for n in 1...6 {
                for others in 0...7 {
                    let g = LimitGrid(rows: n, others: others, width: width, isBig: isBig), what = "\(n) rows, \(others) others"
                    XCTAssertEqual(g.columns.count, min(others, LimitGrid.mostOthers) + 1, what)
                    XCTAssertEqual(g.columns[0].x, 0, what); XCTAssertEqual(g.columns.last!.x + g.columns.last!.width, width, accuracy: 0.001, "\(what): the whole width is used")
                    for (a, b) in zip(g.columns, g.columns.dropFirst()) {
                        XCTAssertEqual(b.x - a.x - a.width, isBig ? 10 : 8, accuracy: 1, "\(what): one space between"); XCTAssertEqual(b.x, b.x.rounded(), "\(what): a sharp edge")
                        XCTAssertGreaterThan(g.columns[0].width, b.width * 1.2, "\(what): the main bar is the longest")
                        XCTAssertEqual(b.width, g.columns[1].width, accuracy: 1, "\(what): the others are alike")
                    }
                    // The columns do not depend on how many accounts there are.
                    XCTAssertEqual(g.columns, LimitGrid(rows: 1, others: others, width: width, isBig: isBig).columns, what)
                }
                let g = LimitGrid(rows: n, others: 2, width: width, isBig: isBig)
                XCTAssertLessThanOrEqual(g.height, last, "more rows are never thicker"); last = g.height
                XCTAssertGreaterThanOrEqual(g.height, 15, "and always hold their words")
                XCTAssertEqual(g.foot, g.y(n - 1) + g.height, accuracy: 0.001)
                XCTAssertLessThanOrEqual(g.foot, isBig ? 130 : 110, "\(n) rows stay a small part of the page")
            }
        }
    }

    /// A row with one limit beside its main one does not leave the place of a second one empty.
    func testARowWithFewerLimitsUsesTheWholeWidth() {
        for (width, isBig) in [(1400.0, true), (940.0, false)] {
            let g = LimitGrid(rows: 3, others: 2, width: width, isBig: isBig)
            XCTAssertEqual(g.columns(beside: 2), g.columns); XCTAssertEqual(g.columns(beside: 9).count, LimitGrid.mostOthers + 1)
            XCTAssertEqual(g.columns(beside: 0), [g.columns[0]], "a main bar alone is as long as the others'")
            let one = g.columns(beside: 1)
            XCTAssertEqual(one.count, 2); XCTAssertEqual(one[0], g.columns[0], "the main bars end at one edge")
            XCTAssertEqual(one[1].x, g.columns[1].x); XCTAssertEqual(one[1].x + one[1].width, width, accuracy: 0.001)
        }
    }

    func testTheGridIsThatOfTheRowWithMostLimits() {
        let all = LimitLines.make(rows([(account(.claude), AccountReading(windows: [week(10, now + day), five(1, now + hour), fable(3, now + day)], at: now)), (account(.codex), AccountReading(windows: [week(2, now + day)], at: now)), (account(.cursor), AccountReading(windows: cursor(0, 0, 0, now + day), at: now))]))
        XCTAssertEqual(all.map(\.bars.count), [3, 1, 3])
        XCTAssertEqual(LimitGrid(all, width: 1000, isBig: true), LimitGrid(rows: 3, others: 2, width: 1000, isBig: true))
        XCTAssertEqual(LimitGrid([], width: 1000, isBig: true).columns, [.init(x: 0, width: 1000)], "no account: one row")
    }

    func testStripesAreWhatThePaceWillUse() {
        var l = lines([(account(.claude), week(60, now + day), lasts(85))])[0]
        XCTAssertEqual(l.keep!, 0.15, accuracy: 0.001)
        XCTAssertEqual(l.card(l.bars[0]).title, "40% left of the week, about 15% at the reset"); XCTAssertTrue(l.card(l.bars[0]).line.hasSuffix("The striped part is what today\u{2019}s pace will still use."))
        l.pace = .ends(at: 180, runsOut: now + hour, day: "the last 7 days")
        XCTAssertEqual(l.keep, 0); XCTAssertEqual(l.card(l.bars[0]).title, "40% left of the week, nothing at the reset"); XCTAssertTrue(l.card(l.bars[0]).line.contains("what the pace of the last 7 days will"))
        l.pace = .none(.justBegun)
        XCTAssertEqual(l.keep!, 0.4, accuracy: 0.001); XCTAssertFalse(l.card(l.bars[0]).line.contains("striped"), "no pace, no stripes")
    }

    // MARK: The headline

    func testItNamesTheOneThatRunsOutFirst() {
        let h = headline(lines([(account(.claude), week(95, now + 3 * day), lasts(99)), (account(.codex), week(40, now + 5 * day), short(50)), (account(.codex, "Team"), week(60, now + 4 * day), short(5, "yesterday"))]))
        XCTAssertEqual(h.outlook, .short); XCTAssertEqual(h.account, "codex-Team"); XCTAssertEqual(h.title, "Codex, Team may run out before its reset")
        XCTAssertEqual(h.line, "At yesterday\u{2019}s pace it ends at about 9:10\(space)PM. It works again Tuesday at 4:10\(space)PM. Codex, Main may be next, on Sunday.")
        let one = headline(lines([(account(.claude), week(60, now + 4 * day), short(30))]))
        XCTAssertEqual(one.title, "The limit may run out before the reset"); XCTAssertTrue(one.line.contains("Claude Code works again Tuesday"), one.line)
        // More than a day away the hour is left out, and the next day is still "tomorrow".
        XCTAssertTrue(one.line.contains("pace it ends tomorrow. "), one.line)
    }

    func testOneThatIsUsedUpComesBeforeOneThatWillBe() {
        let l = lines([(account(.claude), week(60, now + 3 * day), short(20)), (account(.codex), week(100, now + 5 * hour), .none(.unread))])
        let h = headline(l)
        XCTAssertEqual(h.outlook, .gone); XCTAssertEqual(h.title, "Codex is used up"); XCTAssertEqual(h.line, "It works again tonight at 9:10\(space)PM. Claude Code may run out tomorrow at about 12:10\(space)PM.")
        let both = lines([(account(.claude), week(100, now + 3 * day), .none(.unread)), (account(.codex), week(100, now + 5 * hour), .none(.unread)), (account(.cursor), month("total", "Overall", 100, now + 9 * day), .none(.unread))])
        XCTAssertEqual(headline(both).title, "All accounts are used up"); XCTAssertEqual(headline(both).account, "codex", "the first to come back")
        XCTAssertEqual(headline(both, without: out).title, "3 accounts are used up", "\u{201C}all\u{201D} is not said where one is not known")
        XCTAssertEqual(headline(Array(both.prefix(2))).title, "Codex and Claude Code are used up")
    }

    func testOnlyTheShortWindowIsUsedUp() {
        let l = LimitLines.make(rows([(account(.claude), AccountReading(windows: [five(100, now + hour), week(30, now + day)], at: now)), (account(.codex), AccountReading(windows: [week(1, now + day)], at: now))]))
        let h = headline(l)
        XCTAssertEqual(h.title, "Claude Code has used up its 5 hours"); XCTAssertEqual(h.line, "It works again tonight at 5:10\(space)PM.")
    }

    func testAllLast() {
        let l = lines([(account(.claude), week(30, now + 3 * day), lasts(70)), (account(.codex), week(2, now + 6 * day), .none(.little)), (account(.cursor), month("total", "Overall", 0, now + 31 * day), .none(.little))])
        let h = headline(l)
        XCTAssertEqual(h.outlook, .fine); XCTAssertEqual(h.title, "All should last until their reset"); XCTAssertEqual(h.line, "Claude Code is the tightest. At today\u{2019}s pace about 30% is left at the reset.")
        XCTAssertEqual(headline(Array(l.dropFirst())).line, "Hardly anything is used yet.", "nobody has a pace, and none is made up")
        XCTAssertEqual(headline(lines([(account(.claude), week(91, now + 3 * day), lasts(97)), (account(.codex), week(2, now + 6 * day), .none(.little))])).title, "It will be close for Claude Code")
    }

    /// The longest limits last, and one beside them is amber or red: that one is named, whatever account it is of.
    func testALimitBesideTheLongestThatIsNearlyUsedUpIsNotPassedOver() {
        func all(_ claude: [AccountWindow], _ cursor: [AccountWindow], _ pace: LimitPace) -> [LimitLine] {
            var l = LimitLines.make(rows([(account(.claude), AccountReading(windows: claude, at: now - 30)), (account(.cursor), AccountReading(windows: cursor, at: now - 30))]))
            l[0].pace = pace; l[1].pace = .none(.little)
            return l
        }
        let claude = [five(20, now + hour), week(30, now + 3 * day)], reset = now + 19 * day
        let red = headline(all(claude, cursor(2, 1, 91, reset), lasts(70)))
        XCTAssertEqual(red.title, "Cursor has 9% left for other models"); XCTAssertEqual(red.line, "It starts again on 20 January at 4:10\(space)PM. Everything else should last until its reset.")
        XCTAssertEqual(red.outlook, .low); XCTAssertEqual(red.account, "cursor")
        XCTAssertEqual(headline(all(claude, cursor(2, 1, 70, reset), lasts(70))).title, "Cursor has 30% left for other models", "amber")
        XCTAssertEqual(headline(all(claude, cursor(2, 1, 69, reset), lasts(70))).title, "All should last until their reset", "and not before it")
        XCTAssertEqual(headline(all(claude, cursor(2, 1, 100, reset), lasts(70))).title, "Cursor has nothing left for other models")
        // Without a pace, and where one account is not known.
        XCTAssertEqual(headline(all([week(2, now + 3 * day)], cursor(2, 1, 91, reset), .none(.little))).title, red.title)
        XCTAssertEqual(headline(all([week(60, now + 3 * day)], cursor(2, 1, 91, reset), .none(.elsewhere))).line, "It starts again on 20 January at 4:10\(space)PM.", "nobody is said to have the least left")
        XCTAssertEqual(headline(all(claude, cursor(2, 1, 91, reset), lasts(70)), without: out).line, "It starts again on 20 January at 4:10\(space)PM. Claude Code should last until its reset.")
        // Two, and more.
        let two = headline(all(claude + [fable(75, now + 3 * day)], cursor(2, 1, 91, reset), lasts(70)))
        XCTAssertEqual(two.title, red.title); XCTAssertEqual(two.line, "It starts again on 20 January at 4:10\(space)PM. Claude Code has 25% left of Fable. Everything else should last until its reset.")
        XCTAssertTrue(headline(all(claude + [fable(75, now + 3 * day)], cursor(2, 88, 91, reset), lasts(70))).line.contains(" 2 other limits are low as well. "))
        // What is worse comes first.
        XCTAssertEqual(headline(all(claude, cursor(2, 1, 91, reset), lasts(97))).title, "It will be close for Claude Code")
        XCTAssertEqual(headline(all(claude, cursor(2, 1, 91, reset), short(5))).outlook, .short)
        // One account alone.
        func alone(_ w: [AccountWindow], _ pace: LimitPace) -> LimitHeadline { var l = LimitLines.make(rows([(account(.claude), AccountReading(windows: w, at: now - 30))])); l[0].pace = pace; return headline(l) }
        let h = alone(claude + [fable(78, nil)], lasts(70))
        XCTAssertEqual(h.title, "Claude Code has 22% left of Fable"); XCTAssertEqual(h.line, "Claude Code did not say when it starts again. Its week should last until the reset.")
        XCTAssertEqual(alone([five(91, now + hour), week(30, now + 3 * day)], lasts(70)).title, "Claude Code has 9% left of 5 hours")
        XCTAssertEqual(alone(claude + [fable(78, nil)], .none(.reading)).title, "70% of the weekly limit is left", "says nothing of lasting")
        XCTAssertEqual(alone(claude, lasts(70)).title, "You should make it to the reset")
    }

    /// Signed out, with nothing to show.
    private var out: [AccountRow] { rows([(account(.codex), AccountReading(at: now - 9e5, failure: .signedOut, triedAt: now))]) }

    func testAllIsNotSaidWhereOneIsNotKnown() {
        let two = lines([(account(.claude), week(30, now + 3 * day), lasts(70)), (account(.cursor), month("total", "Overall", 0, now + 31 * day), .none(.little))])
        XCTAssertEqual(headline(two).title, "All should last until their reset")
        XCTAssertEqual(headline(two, without: out).title, "Claude Code should last until its reset")
        let reading = two + LimitLines.make(rows([(account(.codex), nil)]))
        XCTAssertEqual(headline(reading).title, "Claude Code should last until its reset", "one is being read for the first time")
        XCTAssertEqual(headline([two[0]], without: out).title, "Claude Code should last until its reset"); XCTAssertEqual(headline([two[1]], without: out).title, "Cursor should last until its reset")
        // A tool that could be added is no second account: "the limit" is clear.
        let key = rows([(account(.cursor), AccountReading(failure: .noKey, triedAt: now))])
        XCTAssertEqual(headline([two[0]], without: key).title, "You should make it to the reset")
    }

    func testAnAccountWithoutAPaceIsNamedAndNotCalledSafe() {
        let l = lines([(account(.claude), week(30, now + 3 * day), lasts(70)), (account(.codex), week(50, now + 6 * day), .none(.elsewhere))])
        let h = headline(l)
        XCTAssertEqual(h.title, "Claude Code should last until its reset"); XCTAssertEqual(h.line, "At today\u{2019}s pace about 30% is left at the reset. No forecast for Codex.")
        // With little left it comes first, and the line says why there is no pace.
        let heavy = headline(lines([(account(.claude), week(30, now + 3 * day), lasts(70)), (account(.codex), week(88, now + 6 * day), .none(.elsewhere))]))
        XCTAssertEqual(heavy.outlook, .unclear); XCTAssertEqual(heavy.title, "Codex has 12% left"); XCTAssertEqual(heavy.line, "Too little of it was used on this Mac for a forecast. It starts again on 7 January at 4:10\(space)PM.")
    }

    /// Next to nothing used: the headline says what the bar under it says, and not "100%".
    func testTheHeadlineHasTheWordsOfItsBar() {
        let one = lines([(account(.cursor), month("total", "Overall", 0.07, now + 31 * day), .none(.little))])
        XCTAssertEqual(one[0].main?.limit.left, "Over 99% left"); XCTAssertEqual(headline(one).title, "Over 99% of the monthly limit is left")
        XCTAssertEqual(headline(lines([(account(.claude), week(12, now + 3 * day), .none(.little))])).title, "88% of the weekly limit is left")
        let two = headline(lines([(account(.claude), week(0.07, now + 3 * day), .none(.elsewhere)), (account(.codex), week(0.02, now + 6 * day), .none(.elsewhere))]))
        XCTAssertFalse((two.title + two.line).contains("100%"), two.title + ". " + two.line); XCTAssertEqual(two.title, "Claude Code has the least left, over 99%")
    }

    func testNoPaceIsMadeUp() {
        for why in [LimitPace.Why.noReset, .old, .justBegun, .reading, .little, .idle("today"), .elsewhere, .unread] {
            let h = headline(lines([(account(.claude), week(50, now + 3 * day), .none(why))]))
            XCTAssertEqual(h.title, "50% of the weekly limit is left", "\(why)"); XCTAssertFalse(h.line.contains(" pace about") || h.line.contains("it ends") || h.line.isEmpty, "\(why): \(h.line)")
        }
    }

    func testNothingIsKnown() {
        XCTAssertEqual(headline([]).title, "No limit is known"); XCTAssertEqual(headline([], without: out).title, "Codex\u{2019}s limit is not known")
        XCTAssertEqual(headline(LimitLines.make(rows([(account(.claude), nil)]))).title, "The limits are being read")
        XCTAssertEqual(headline([]).outlook, .unknown)
    }

    func testALongNameIsCutInTheHeadline() {
        let h = headline(lines([(account(.claude), week(3, now + day), .none(.little)), (account(.claude, "The client project of this winter"), week(60, now + 4 * day), short(5))]))
        XCTAssertEqual(h.title, "Claude Code, The client project o\u{2026} may run out before its reset")
    }
}
