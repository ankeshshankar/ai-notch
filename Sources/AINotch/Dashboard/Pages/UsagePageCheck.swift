import AppKit
import DashCore
import NotchCore
import SwiftUI

// `AINotch --usage-check`: the Usage page's rules on made-up usage, and every state laid out at three sizes.
@MainActor
enum UsagePageCheck {
    /// `--dashboard-render usage <out.png> --real`: the page on this Mac's own transcripts, scanned into the ledger that
    /// CLAUDE_NOTCH_LEDGER names. Only where Cursor cannot be asked (a home folder of its own), so nothing goes out for it.
    /// Prints numbers only; the picture has the chats' names, so it is private.
    static func real(_ span: UsageSpan, _ measure: UsageMeasure, _ only: String?) -> UsagePageState? {
        guard getenv("CLAUDE_NOTCH_LEDGER") != nil, !CursorUsageSource.isInstalled else { print("--real needs CLAUDE_NOTCH_LEDGER and CFFIXED_USER_HOME, see scripts/dev/README.md"); return nil }
        final class Box: @unchecked Sendable { let lock = NSLock(); var all: [UsageSnapshot] = [] }
        let box = Box(), started = Date()
        let scanner = UsageScanner { s in box.lock.withLock { box.all.append(s) } }
        scanner.start()
        while !(box.lock.withLock { box.all.contains { !$0.isScanning } }), -started.timeIntervalSinceNow < 900 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        guard let usage = box.lock.withLock({ box.all.first { !$0.isScanning } }) else { return nil }
        var i = UsagePageState.Input(); i.usage = usage; i.span = span; i.measure = measure; i.only = only; i.now = Date().timeIntervalSince1970
        // The names as the page reads them for chats that are not open.
        final class Names: @unchecked Sendable { var found: [String: String]? }
        let names = Names(), today = usage.chats(on: UsageScanner.day(of: i.now)), titles = ChatTitles(), asked = Date()
        titles.names(in: today.compactMapValues(\.path)) { names.found = $0 }
        while names.found == nil, -asked.timeIntervalSinceNow < 60 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        i.names = names.found ?? [:]
        // And which of them no person started.
        let history = DayHistoryStore(root: DayLog.root, projects: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true), writes: false)
        history.updateNow([], now: i.now)
        let known = UsagePageFeed.today(today, in: history, now: i.now)
        i.names.merge(known.names) { _, day in day }; i.runs = known.runs
        let s = UsagePageState.make(i), sum = { (v: [Double]) in v.reduce(0, +) }
        print("read in \(Int(-started.timeIntervalSinceNow)) s, \(box.lock.withLock { box.all.filter(\.isScanning).count }) answers before it")
        print(String(format: "total %.2f, tools %.2f, bars %.2f", s.chart.total, sum(s.tools.compactMap(\.amount)), sum(s.chart.bars.filter { $0.weight > 0 }.compactMap(\.amount))))
        print(String(format: "repositories %.2f in %d rows, their tools %.2f", s.repositoryTotal, s.repositories.rows.count, sum(s.tools.filter { s.repositoryTools.contains($0.id) }.compactMap(\.amount))))
        print(String(format: "today %.2f, chats %.2f in %d rows", s.today, sum((s.chats + s.runs).compactMap(\.amount)), s.chats.count), "automatic runs \(s.runs.count), lines \(s.lines?.added ?? -1)")
        print(String(format: "of today %.2f is tied to a chat, %d of %d named", sum(s.chats.filter { !$0.rest }.compactMap(\.amount)), i.names.count, today.count), s.chats.filter(\.rest).map { "\($0.name) \(String(format: "%.2f", $0.amount ?? 0))" })
        print("working copies in \(s.repositories.rows.filter { !$0.copies.isEmpty }.count) repositories, \(s.repositories.rows.map(\.copies.count).max() ?? 0) rows at most;", String(format: "furthest from its repository %.4f; outside %.2f", s.repositories.rows.filter { !$0.copies.isEmpty }.map { r in abs(sum(r.copies.map(\.amount)) - r.amount) }.max() ?? 0, sum(s.outside.compactMap(\.amount))))
        print("limits: \(s.headline.title). \(s.headline.line)")
        return s
    }

    static func run() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }
        typealias F = UsagePageFixture
        typealias S = UsagePageState

        // Who runs out first, and the bars. Their rules on plain values are in LimitBarsTests.
        let fine = F.state("normal")
        expect(fine.headline.outlook == .fine && fine.headline.title == "You should make it to the reset" && fine.headline.line == "At today\u{2019}s pace about 9% is left at the reset.", "normal: \(fine.headline)")
        expect(fine.limits.map { $0.bars.map(\.limit.left) } == [["14% left", "58% left"]] && fine.without.isEmpty && !fine.basis.isEmpty, "normal: one row with the week and the five hours")
        expect(F.state("close").headline.outlook == .close, "close: \(F.state("close").headline)")
        let near = F.state("near")
        expect(near.headline.outlook == .short && near.headline.line.contains("it ends at about "), "near: \(near.headline)")
        expect(F.state("gone").headline.outlook == .gone && F.state("gone").headline.line.hasPrefix("Claude Code works again tonight at "), "gone: says when it works again, \(F.state("gone").headline)")
        for name in ["early", "old"] { let h = F.state(name).headline; expect(h.outlook == .unclear && h.title.hasSuffix("is left") && !h.line.isEmpty && F.state(name).limits[0].keep.map { same($0, F.state(name).limits[0].main!.limit.part) } == true, "\(name): the number stays, without a forecast, \(h)") }
        expect(F.state("old").limits[0].account.isOld && F.state("old").limits[0].account.asOf != nil, "old: its row says how old it is")
        let missing = F.state("missing")
        expect(missing.limits.isEmpty && missing.headline.outlook == .unknown && missing.without.count == 1, "missing: no limit is not 0%, and the quiet line says why, \(missing.headline)")
        func changed(_ edit: (inout S.Input) -> Void) -> UsagePageState { var i = F.input("normal"); edit(&i); return .make(i) }
        func cursor(_ status: CursorUsageStatus, newest: Double? = 1_796_026_483, used: Bool = false, unread: Double? = nil) -> (row: S.Row?, note: String?) {
            let s = changed { i in i.usage.cursor = status; i.usage.cursorNewest = newest; i.usage.cursorUnread = unread; if !used { i.usage.rows.removeAll { $0.source == "cursor" } } }
            return (s.tools.first { $0.id == "Cursor" }, s.cursorNote)
        }
        let sealed = cursor(.unavailable(CursorUsageSource.sealedReason)), idle = cursor(.ok), cut = cursor(.unavailable(CursorUsageSource.sealedReason), used: true), away = cursor(.unavailable("Can't reach cursor.com"))
        expect(sealed.row?.amount == nil && sealed.row?.missing == "Not read since 30 Nov" && sealed.row?.help.contains("is not counted") == true && sealed.note == "without Cursor", "Cursor that is not read: since when and why, and the total is without it: \(sealed)")
        expect(idle.row?.amount == nil && idle.row?.missing == "Not used" && idle.row?.help.contains("30 Nov") == true && idle.note == nil, "Cursor that is read and was not used: in words, and nothing is missing from the total: \(idle)")
        expect((cut.row?.amount ?? 0) > 0 && cut.row?.help.hasPrefix("Only to 30 Nov.") == true && cut.note == "Cursor only to 30 Nov", "Cursor read for a part of the time: what was read, and how far it goes: \(cut)")
        expect(away.row?.missing == "Could not be read" && missing.tools.last?.missing == "Could not be read" && !(away.row?.help.contains("not counted") ?? true), "out of reach for now is not \u{201C}since\u{201D}: \(away)")
        let gap = 1_796_026_483.0, offline = CursorUsageStatus.unavailable("Can't reach Cursor")
        let none = cursor(offline, unread: gap), some = cursor(offline, used: true, unread: gap), reading = cursor(.ok, used: true, unread: gap), refused = cursor(.unavailable(CursorUsageSource.refusedReason), used: true, unread: gap)
        expect(none.row?.missing == "Not read since 30 Nov" && none.row?.help == "Can't reach Cursor. What you used in Cursor after 30 Nov is not counted yet. It goes on by itself." && none.note == "without Cursor", "no connection before anything after 30 Nov was read: \(none)")
        expect((some.row?.amount ?? 0) > 0 && some.row?.help == "Can't reach Cursor. Some of what you used in Cursor after 30 Nov is not counted yet. It goes on by itself." && some.note == "Cursor not complete since 30 Nov", "a long reading that was broken off: what there is of it, and since when some is missing: \(some)")
        expect(reading.row?.help.hasPrefix("Some of what") == true && reading.note == some.note && refused.row?.help.hasSuffix("is not counted yet.") == true, "the same while it goes on, and when the key is refused: \(reading), \(refused)")
        expect(cursor(offline, used: true, unread: F.input("normal").now - 30).note == nil, "today\u{2019}s use is always still coming in: no remark")
        expect(cursor(.ok, newest: nil).row == nil && cursor(.off).row == nil && cursor(.ok, used: true).row?.amount != nil, "Cursor that was never used, or is not here, has no row")
        func limit(_ edit: @escaping (inout AccountRow.Limit) -> Void) -> UsagePageState { changed { edit(&$0.accounts[0].limits[0]) } }
        expect(limit { $0.resetsAt = nil }.headline.outlook == .unclear, "no reset time, no forecast")
        expect(changed { let day = UsageScanner.day(of: $0.now); $0.usage.accountCost["claude"]?[day] = nil }.headline.outlook == .unclear, "no use today, no pace")
        expect(changed { $0.usage.accountCost = ["codex": $0.usage.accountCost["claude"]!] }.headline.line.contains("on this Mac"), "a pace comes from the account's own use only")

        // The rows: one for each account with numbers, the others in the quiet line, and nothing said twice or lost.
        for (name, rows, without, bars) in [("key", 1, 1, 3), ("two", 2, 1, 5), ("five", 5, 0, 13), ("six", 6, 0, 15), ("stale", 3, 0, 6), ("failed", 2, 3, 3), ("model", 1, 1, 3), ("real", 3, 0, 7), ("out", 3, 0, 7), ("side", 3, 0, 7), ("signedout", 2, 2, 6), ("aged", 3, 0, 8), ("first", 3, 0, 5), ("empty", 0, 0, 0)] {
            let s = F.state(name)
            expect(s.limits.count == rows && s.without.count == without && s.limits.flatMap(\.bars).count == bars, "\(name): \(s.limits.count) rows, \(s.without.count) without numbers and \(s.limits.flatMap(\.bars).count) bars, \(rows), \(without) and \(bars) expected")
        }
        let real = F.state("real")
        expect(real.limits.map { $0.main?.limit.left } == ["88% left", "98% left", "Over 99% left"], "the real day: a bar that is nearly full does not say 100%: \(real.limits.map { $0.main?.limit.left ?? "" })")
        // Cursor's row always has its month and both its parts, in one order, whatever they say.
        for name in F.names {
            for r in F.state(name).limits where r.account.tool == .cursor {
                expect(r.bars.map(\.limit.label) == ["Overall", "Cursor models", "Other models"], "\(name): Cursor's three limits: \(r.bars.map(\.limit.label))")
                for bar in r.bars { let card = r.card(bar); expect(card.title.contains(bar.limit.left) && !card.line.contains("The same for"), "\(name): each has its own words: \(card)") }
            }
        }
        expect(real.limits[2].bars.map(\.limit.left) == ["Over 99% left", "Over 99% left", "Over 99% left"], "0.07% used is not nothing: \(real.limits[2].bars.map(\.limit.left))")
        expect(F.state("out").headline.title == "Codex may run out before its reset", "one running out: \(F.state("out").headline)")
        let side = F.state("side").headline
        expect(side.outlook == .low && side.title == "Cursor has 9% left for other models" && side.line.hasPrefix("It starts again on ") && side.line.hasSuffix(" Everything else should last until its reset."), "one limit beside the longest is nearly used up: \(side)")
        for name in F.names {
            let s = F.state(name)
            for r in s.without { expect(r.note?.isEmpty == false && LimitLines.note(r).contains(r.title), "\(name): \(r.fullName) says why it has no numbers") }
            for r in F.input(name).accounts { expect(!r.spoken.contains("@"), "\(name): no address on the page") }
            expect(!s.headline.title.isEmpty && !s.headline.line.isEmpty, "\(name): there is a headline")
            for (a, b) in zip(s.limits, s.limits.dropFirst()) { expect(a.id != b.id, "\(name): one row for each account") }
        }

        // Before noon it goes by the day before.
        var cal = Calendar.current; cal.timeZone = .current
        let start = cal.startOfDay(for: Date()).timeIntervalSince1970, morning = start + 9 * 3600, d = { (b: Double) in UsageScanner.day(of: start + 43_200 - b * 86_400) }
        if case .ends(let at, let out, let day) = UsageForecast.make(used: 50, resetsAt: morning + 86_400, minutes: 10_080, byDay: [d(0): 1, d(1): 24, d(2): 75], byHour: [:], now: morning) {
            expect(day == "yesterday" && same(at, 62) && out == nil, "in the morning: yesterday's pace, \(at)")
        } else { expect(false, "in the morning there is a forecast") }

        // Another tool can write its chats into Claude's files: the heading then names it.
        let shared = changed { let day = UsageScanner.day(of: $0.now)
            $0.usage.rows.append(UsageRow(day: day, source: "t3-code", model: "x", tally: TokenTally(cost: 7))); $0.usage.byDay[day, default: TokenTally()].cost += 7
            $0.usage.repoCost[day]?["/r/backend"]?.cost += 7; $0.repositories = nil }
        expect(shared.repositoryTools == ["Claude Code", "T3-Code"] && shared.repositoryNote == "Only Claude Code and T3-Code" && same(shared.repositoryTotal, shared.tools.filter { shared.repositoryTools.contains($0.id) }.reduce(0) { $0 + ($1.amount ?? 0) }), "a second tool in the repositories is named: \(shared.repositoryNote)")
        expect(fine.repositoryNote == "Claude Code only. Includes working copies" && changed { $0.repositories = nil; $0.usage.repoCost = $0.usage.repoCost.mapValues { _ in [:] } }.repositoryNote == "Claude Code only", "one tool, and working copies only where there are some: \(fine.repositoryNote)")
        let live = F.state("live")
        expect(live.repositoryNote == "Only Claude Code and T3-Code" && live.repositories.hasCopies && live.repositoryHelp.contains("Codex $104"), "live: every tool inside is named, and what is outside with its cost: \(live.repositoryNote)")

        // Two sums stand on the page. When they differ, the heading says whose part the smaller one is, in words that fit.
        var alone = fine; alone.repositoryTotal = alone.chart.total
        expect(fine.repositoryNotes == ["Claude Code, last 7 days", "Claude Code"] && alone.repositoryNotes == ["last 7 days"], "the heading of the repositories: \(fine.repositoryNotes), and \(alone.repositoryNotes) when it is all of it")
        expect(live.repositoryNotes == ["Claude Code and T3-Code, last 7 days", "Claude Code and T3-Code", "Claude Code and 1 more, last 7 days", "Claude Code and 1 more", "2 tools"], "both tools are named: \(live.repositoryNotes)")
        var crowd = fine; crowd.repositoryTools = ["Claude Code", "Qwen Code", "T3-Code", "Deleted chats"]
        expect(crowd.repositoryNotes == ["Claude Code and 3 more, last 7 days", "Claude Code and 3 more", "4 tools"], "many tools are counted: \(crowd.repositoryNotes)")
        for size in [CGSize(width: 1440, height: 900), CGSize(width: 1240, height: 800), CGSize(width: 980, height: 620)] {
            let room = PageRoom(size), width = UsageBoard.column(room).width
            for (name, span) in [("normal", UsageSpan.fortnight), ("normal", .month), ("normal", .year), ("live", .fortnight), ("live", .month), ("many", .month), ("many", .year)] {
                let s = F.state(name, span: span), note = UsageBoard.repositoryNote(s, width: width, isBig: room.isBig), left = PageHeading.noteRoom("By repository", total: UsageMeasure.cost.words(s.repositoryTotal), width: width, isBig: room.isBig)
                expect((note.hasPrefix("Claude Code") || note.hasSuffix(" tools")) == (UsageMeasure.cost.words(s.repositoryTotal) != UsageMeasure.cost.words(s.chart.total)) && PageHeading.noteWidth(note, isBig: room.isBig) <= left, "\(name), \(span.rawValue) at \(Int(size.width)): \"\(note)\" has \(Int(left)) points")
            }
        }

        // The names of the tools and models are whole in the smallest window, in both measures, and a bar has room beside them.
        for size in [CGSize(width: 1440, height: 900), CGSize(width: 1240, height: 800), CGSize(width: 980, height: 620)] {
            let room = PageRoom(size), width = UsageBoard.column(room).width
            for (name, measure) in ["normal", "live", "many"].flatMap({ n in UsageMeasure.allCases.map { (n, $0) } }) {
                let s = F.state(name, measure: measure), rows = UsageLists.tools(s, .init(height: 400, row: 26, part: 22), turned: Set(s.tools.map { UsageLists.models($0.id) })), c = UsageList.Columns(rows, width: width, isBig: room.isBig, hasDots: false, measure: measure)
                for r in rows where !["Another-Tool-With-A-Rather-Long-Name", "Some New Model Nobody Named Yet"].contains(r.name) { expect(UsageList.need(r, room.isBig) <= c.names, "\(name): \(r.name) at \(Int(size.width)) needs \(Int(UsageList.need(r, room.isBig))) of \(Int(c.names))") }
                expect(width - c.names - c.values - 18 >= 40, "\(name), \(measure.title) at \(Int(size.width)): \(Int(width - c.names - c.values - 18)) points for the bars")
            }
        }

        // The totals agree.
        for name in ["normal", "now", "many", "live"] {
            for (span, measure) in UsageSpan.allCases.flatMap({ s in UsageMeasure.allCases.map { (s, $0) } }) {
                let s = F.state(name, span: span, measure: measure), what = "\(name), \(span.title), \(measure.title)"
                // The made-up tokens are cut to whole ones at each step.
                func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < (measure == .cost ? 0.01 : 1000) }
                expect(same(s.models.reduce(0) { $0 + ($1.amount ?? 0) }, s.chart.total), "\(what): the models add up to the total")
                expect(same(s.tools.reduce(0) { $0 + ($1.amount ?? 0) }, s.chart.total), "\(what): the tools add up to the total")
                expect(same(s.chart.bars.filter { $0.weight > 0 }.reduce(0) { $0 + ($1.amount ?? 0) }, s.chart.total), "\(what): so do the bars")
                expect(same(s.repositories.rows.reduce(0) { $0 + $1.amount }, s.repositoryTotal) && same(s.repositoryTotal, s.tools.filter { s.repositoryTools.contains($0.id) }.reduce(0) { $0 + ($1.amount ?? 0) }), "\(what): the repositories add up to the tools they name")
                expect(s.repositories.rows.allSatisfy { r in r.copies.isEmpty || same(r.copies.reduce(0) { $0 + $1.amount }, r.amount) } && (name == "normal" && span == .fortnight || same(s.repositoryTotal + s.outside.reduce(0) { $0 + ($1.amount ?? 0) }, s.chart.total)), "\(what): the copies add up to their repository, and with what is outside to the total")
                expect(name == "many" || s.repositoryTools == (name == "live" ? ["Claude Code", "T3-Code"] : ["Claude Code"]), "\(what): and that is \(s.repositoryTools)")
                expect(same((s.chats + s.runs).reduce(0) { $0 + ($1.amount ?? 0) }, s.today) && same(s.today, s.chart.bars.last?.amount ?? 0) || span == .year, "\(what): the chats and the automatic runs add up to today")
                expect(S.top(s.chart.bars.compactMap(\.amount)) >= (s.chart.bars.compactMap(\.amount).max() ?? 0), "\(what): every bar is inside the plot")
                expect(s.chart.bars.last?.weight == 2 && s.chart.bars.filter { $0.weight == 2 }.count == 1, "\(what): one bar is still going")
            }
        }
        expect(UsageMeasure.cost.words(fine.chart.total) == "$1,420" && fine.chart.compare == "$180 more than the 7 days before" && fine.chart.before == "7 days before, $1,240" && fine.today == 198, "the picture's own numbers")
        let tokens = F.state("normal", measure: .tokens)
        expect(tokens.chart.total > 1e9 && tokens.chart.compare?.contains("$") == false && !tokens.chart.before.contains("$"), "in tokens the picture has no prices: \(UsageMeasure.tokens.sum(tokens.chart.total)), \(tokens.chart.compare ?? "")")
        expect(tokens.headline == fine.headline && tokens.limits == fine.limits && tokens.lines?.added == fine.lines?.added, "the limit and the lines do not depend on the switch")
        expect(tokens.tools.count == fine.tools.count && Set(tokens.models.map(\.id)) == Set(fine.models.map(\.id)) && !fine.models.isEmpty, "the same tools and models in both: \(fine.models.map(\.name))")
        expect((tokens.ever ?? 0) >= tokens.chart.total && (fine.ever ?? 0) >= fine.chart.total, "all time is at least the range")
        for (v, words) in [(0.0, "0"), (940, "940"), (31_200, "31.2K"), (370e6, "370M"), (999.96e6, "1B"), (2.1e9, "2.1B"), (48.24e9, "48.2B")] {
            expect(UsageMeasure.tokens.words(v) == words, "\(Int(v)) tokens are \(words), not \(UsageMeasure.tokens.words(v))")
        }
        expect(UsageMeasure.tokens.sum(2.1e9) == "2.1B tokens" && UsageMeasure.cost.sum(1420) == "$1,420", "a sum says what it counts")
        expect(fine.chart.bars.count == 14 && F.state("normal", span: .month).chart.bars.count == 30 && F.state("normal", span: .year).chart.bars.count <= 12, "14 days, 30 days, and a year in months")
        let year = F.state("normal", span: .year)
        expect(year.chart.compare?.hasPrefix("On record since ") == true || year.chart.bars.count < 5, "a year that is not whole says since when")
        let short = changed { $0.usage.earliestDay = UsageScanner.day(of: $0.now - 8 * 86_400) }
        expect(short.chart.bars.prefix(5).allSatisfy { $0.amount == nil } && short.chart.compare?.hasPrefix("On record since ") == true && short.chart.before == "7 days before", "days before the record are not $0, and nothing is compared with them")
        for v in [[0.0], [0.2], [9.9], [330], [101_000]] { let t = S.top(v); expect(t > (v.max() ?? 0) && t.isFinite, "the axis for \(v): \(t)") }

        // A line does not go through the number over today's house.
        for size in [CGSize(width: 1440, height: 900), CGSize(width: 980, height: 620)] {
            let at = UsagePlace(PageRoom(size), fine)
            for cost in stride(from: 5.0, through: 900, by: 7) {
                var data = UsageStreetData(bars: fine.chart.bars); data.bars[data.bars.count - 1].amount = cost
                let set = UsageHouses(data, place: at), house = set.houses[set.now!], middle = at.floor - house.height - set.sumLift
                for k in 1...2 {
                    let line = at.floor - at.line * CGFloat(k) / 2, isClear = abs(line - middle) >= 11
                    expect(set.lineEnd(k) == (isClear ? at.x1 : house.x - 28), "$\(Int(cost)): line \(k) ends before the number")
                }
            }
        }

        // From one account to six, at the smallest window, the usual ones and a full screen: whole rows, words that stand whole on one
        // ground, and room under them for the street and the lists.
        for size in [CGSize(width: 980, height: 620), CGSize(width: 1240, height: 800), CGSize(width: 1440, height: 900), CGSize(width: 1728, height: 1117), CGSize(width: 2560, height: 1440)] {
            let room = PageRoom(size), six = F.state("six")
            for n in 1...6 {
                let lines = Array(six.limits.prefix(n)), at = UsagePlace(room, rows: lines, headline: six.headline.line, hasNote: true), what = "\(n) accounts at \(Int(size.width))"
                expect(at.bands >= at.headline + room.pick(57, 44) && at.grid.height >= 15, "\(what): the bars are under the headline")
                expect(at.chips >= at.bands + at.grid.foot + 8, "\(what): the tools are under the bars")
                expect(at.floor - at.line * 1.25 >= at.chips + UsagePlace.chip(room) && at.line >= room.pick(110, 56), "\(what): the street's upper line, \(Int(at.line)) high, and the highest house are under the tools")
                expect(size.height - at.ground >= room.pick(190, 150), "\(what): \(Int(size.height - at.ground)) points for the lists")
                for line in lines {
                    for (k, bar) in line.bars.prefix(LimitGrid.mostOthers + 1).enumerated() {
                        let w = at.grid.columns(beside: line.others.count)[k].width, f = UsageBandWords.fit(line, bar, width: w, isBig: room.isBig), zones = UsageBandWords.zones(line, bar, width: w, isDay: false)
                        let isWhole = { (a: CGFloat, b: CGFloat) in zones.contains { $0.from <= a && $0.to >= b } }
                        expect(f.x >= 0 && f.x + f.mine <= w && isWhole(f.x, f.x + f.mine) && f.bold.contains(bar.limit.left.replacing(" left", with: "")) && (k == 0 || !f.rest.isEmpty), "\(what): \(line.account.fullName), \(bar.limit.label) says \(f) in \(Int(w))")
                        expect(f.end.isEmpty || f.endX >= f.x + f.mine + 14 && f.endX + f.theirs <= w && isWhole(f.endX, f.endX + f.theirs), "\(what): \(line.account.fullName), \(bar.limit.label): when it resets runs over nothing, \(f) in \(Int(w))")
                    }
                }
            }
        }

        // What is not known.
        expect(missing.cursorNote == "without Cursor" && missing.tools.last?.id == "Cursor" && missing.tools.last?.amount == nil, "Cursor that could not be read is not $0, and the total says it is without it")
        let unread = F.state("real", only: "Cursor"), unreadWords = UsageWords(state: unread)
        expect(unread.unknown?.why == "not read since 30 Nov" && unreadWords.total == "Cursor" && unreadWords.after == "not read since 30 Nov" && unreadWords.before.isEmpty && !UsageChartWords(unread).spoken.contains("$"), "Cursor alone, while it is not read, never says $0: \(unreadWords.total) \(unreadWords.after), \(UsageChartWords(unread).spoken)")
        expect(F.state("normal", only: "Codex").unknown == nil && F.state("real").unknown == nil && UsageChartWords(F.state("normal", only: "Codex")).title == "Cost, Codex", "a tool that is read has its sums, and VoiceOver says which tool it is")
        expect(F.state("reading").source == .reading && !F.state("reading").isEmpty && F.state("empty").isEmpty && F.state("counting").isCounting, "still reading is not empty")
        let now = F.state("now")
        expect(now.repositories.rows.first?.copies.map(\.name) == ["Main copy", "Payment fix", "Review of 214"] && now.repositories.rows.last?.name == "No repository known" && now.repositories.rows.last?.copies.isEmpty == true, "now: a repository's working copies, a pull request's checkouts as one, and the cost no repository is known for: \(now.repositories.rows.first?.copies.map(\.name) ?? [])")
        let app = F.state("many").repositories.rows.first { $0.name == "Mobile app" }
        expect(app?.copies.count == 13, "every working copy is known: \(app?.copies.count ?? 0)")
        // Lines: the days of the range, never 0 while the transcripts are still read, and what is left out is said.
        expect(now.lines?.added == 18_240 && fine.lines?.added == 18_240 && (F.state("now", span: .month).lines?.added ?? 0) > 18_240, "lines: \(now.lines?.added ?? -1) in the last 7 days, more in 30")
        expect(F.state("reading").lines == UsageLines() && F.state("empty").lines == UsageLines(), "lines: not read yet is not 0")
        for word in ["shell commands", "helper", "other tools"] { expect(UsageLines.left.contains(word), "lines: the page says \(word) are left out") }
        // A new version of the ledger is read from the start: until its first answer the store holds only this.
        var rebuilding = S.Input(); rebuilding.now = F.clock; rebuilding.usage = UsageSnapshot()
        expect(S.make(rebuilding).source == .reading && !S.make(rebuilding).isEmpty && S.make(rebuilding).tools.isEmpty, "while the ledger is rebuilt the page says it is reading")
        expect(now.chats.map(\.name) == ["Booking payment fix", "Parcel search", "Meter reading export"] && now.chats.first?.amount == 120, "a chat begun earlier has today's cost only, and one not used today no row")
        let rest = F.state("many").chats.filter(\.rest)
        expect(rest.map(\.name) == ["Deleted chats", "OpenCode, all chats"] && rest.allSatisfy { !$0.help.isEmpty }, "what no chat is known for says so: \(rest.map(\.name))")
        lists(expect); tools(expect); words(expect)
        UsageScanCheck.run(expect)
        UsageCopyCheck.run(expect); UsageAccountCheck.run(expect)
        expect(changed { $0.names = [:] }.chats.first?.name == "Chat without a name", "a chat whose name is not known says so")
        let found = F.state("normal", query: "parcel")
        expect(found.chats.map(\.name) == ["Parcel search"] && found.repositories.rows.map(\.name) == ["Backend"] && same(found.chart.total, fine.chart.total) && same(found.repositoryTotal, fine.repositoryTotal), "search narrows the lists, not the totals")
        expect(UsageMeasure.cost.words(0) == "$0" && UsageMeasure.cost.words(0.2) == "under $1" && UsageMeasure.cost.words(1420.4) == "$1,420", "whole dollars, and little is not nothing")

        // Laid out: nothing wider than its place.
        func scrolls(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(scrolls) }
        // The room under the bar in windows of 1440 by 900, 1240 by 800 and 980 by 620. The picture is as wide as the window, so
        // the empty strips begin where the lists do.
        for size in [CGSize(width: 1440, height: 900 - DK.bar), CGSize(width: 1240, height: 800 - DK.bar), CGSize(width: 980, height: 620 - DK.bar)] {
            let room = PageRoom(CGSize(width: size.width, height: size.height + DK.bar))
            for (name, measure) in F.names.flatMap({ n in UsageMeasure.allCases.map { (n, $0) } }) {
                let lists = UsagePlace(room, F.state(name)).ground + 12 - DK.bar
                let host = NSHostingView(rootView: UsageBoard(state: F.state(name, measure: measure), span: .constant(.fortnight), only: .constant(nil)).environment(\.dkSmall, size.width < DK.smallWidth))
                host.frame = CGRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)); host.layoutSubtreeIfNeeded()
                let all = scrolls(host), wide = all.filter { ($0.documentView?.frame.width ?? 0) > $0.frame.width + 1 }
                expect(!all.isEmpty && wide.isEmpty, "\(name), \(measure.title) at \(Int(size.width)): \(wide.map { "\(Int($0.documentView?.frame.width ?? 0)) in \(Int($0.frame.width))" })")
                for span in name == "many" ? UsageSpan.allCases : [.fortnight] {
                    expect(!ProductionCheck.strayed(UsageBoard(state: F.state(name, span: span, measure: measure), span: .constant(span), only: .constant(nil)), size: size, at: [room.pad / 2, size.width - room.pad / 2], below: lists), "\(name), \(span.title), \(measure.title) at \(Int(size.width)): nothing is drawn past the lists")
                }
            }
        }
        print("usage page: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }

    /// The three lists: what has no room is behind a row that says so and opens, and with it the rows still add up.
    private static func lists(_ expect: (Bool, String) -> Void) {
        typealias F = UsagePageFixture
        typealias L = UsageLists
        func sum(_ rows: [UsageListRow]) -> Double { rows.reduce(0) { $0 + ($1.amount ?? 0) } }
        for size in [CGSize(width: 1658, height: 935), CGSize(width: 1240, height: 800), CGSize(width: 980, height: 620)] {
            let room = PageRoom(size)
            for (name, span, measure) in ["normal", "now", "many", "live", "real", "missing"].flatMap({ n in UsageSpan.allCases.flatMap { s in UsageMeasure.allCases.map { (n, s, $0) } } }) {
                let s = F.state(name, span: span, measure: measure), at = UsagePlace(room, s), place = L.Room(room, top: at.ground), what = "\(name), \(span.title), \(measure.title) at \(Int(size.width))", near = measure == .cost ? 0.01 : 1000.0
                func height(_ rows: [UsageListRow]) -> CGFloat { rows.reduce(0) { $0 + ($1.kind == .row || $1.id.hasSuffix("\n" + L.chats) || $1.id.hasSuffix("\n" + L.repositories) ? place.row : place.part) } }

                // The models: each in its tool, and none lost.
                let closed = L.tools(s, place, turned: []), open = L.tools(s, place, turned: Set(s.tools.map { L.models($0.id) }))
                expect(Set(open.filter { $0.id.hasPrefix("m\n") }.map(\.id)) == Set(s.models.map { "m\n" + $0.id }) && open.filter { $0.id.hasPrefix("m\n") }.count == s.models.count, "\(what): every model is in the list when it is opened")
                for t in s.tools {
                    let shown = closed.filter { $0.id.hasPrefix("m\n" + t.id + "\n") }, more = closed.first { $0.turns == L.models(t.id) }
                    expect(shown.count == t.parts.count && more == nil || more.map { shown.isEmpty ? $0.kind == .row && $0.note.hasPrefix("\(t.parts.count) model") : $0.kind == .more && $0.name == "\(t.parts.count - shown.count) more" } == true, "\(what): \(t.name) shows \(shown.count) of \(t.parts.count) models, and says how many more there are: \(more?.name ?? "nothing")")
                    if !t.parts.isEmpty { expect(abs(sum(shown) + (more?.amount ?? 0) - (t.amount ?? 0)) < near, "\(what): the models of \(t.name) add up to it") }
                }
                expect(abs(sum(closed.filter { $0.id.hasPrefix("t\n") }) - s.chart.total) < near, "\(what): the tools in the list add up to the houses")
                // With more tools than there is room for, the list scrolls.
                let isAtItsLeast = !closed.contains { $0.id.hasPrefix("m\n") }
                expect(height(closed) <= place.height + 0.5 || isAtItsLeast, "\(what): the models fit, \(Int(height(closed))) in \(Int(place.height))")

                // The chats of today, with the automatic runs in one row that opens.
                let chats = L.chats(s, place, turned: []), all = L.chats(s, place, turned: [L.chats, L.runs])
                expect(span == .year || abs(sum(chats) - s.today) < near, "\(what): the chats in the list add up to today")
                expect(chats.count <= place.rows && chats.filter { $0.id == L.runs }.count <= (s.runs.isEmpty ? 0 : 1) && !chats.contains { r in s.runs.contains { $0.id == r.id } }, "\(what): \(chats.count) rows of \(place.rows), and no automatic run between the chats")
                expect(Set((s.chats + s.runs).map(\.id)).isSubset(of: Set(all.map(\.id))), "\(what): every chat and every run is there when it is opened")

                let repositories = L.repositories(s, place, turned: []), whole = L.repositories(s, place, turned: [L.repositories])
                expect(abs(sum(repositories.filter { $0.kind != .part && $0.turns?.hasPrefix("all copies") != true }) - s.repositoryTotal) < near, "\(what): the repositories in the list add up")
                expect(height(repositories) <= place.height + 0.5 || repositories.count <= 2, "\(what): the repositories fit, \(Int(height(repositories))) in \(Int(place.height))")
                expect(Set(s.repositories.rows.map { "r\n" + $0.id }).isSubset(of: Set(whole.map(\.id))), "\(what): every repository is there when it is opened")
                for list in [closed, open, chats, all, repositories, whole] { expect(Set(list.map(\.id)).count == list.count, "\(what): each row of a list has a name of its own") }

                // Today's house is as high as today, whatever its floors are.
                let floors = UsageBoard.streetData(s).floors
                expect(span == .year || abs(floors.reduce(0) { $0 + $1.amount } - s.today) < max(near, s.today * 0.003), "\(what): the floors add up to today")
            }
        }
        // A tool of its own does not hide the others, and a copy list that is long has its own row.
        let many = F.state("many"), place = L.Room(height: 210, row: 26, part: 22), backend = many.repositories.rows.first { $0.name == "Mobile app" }!
        let opened = L.repositories(many, place, turned: [L.repositories, L.copies(backend.id)])
        expect(opened.contains { $0.name == "7 more copies" } && L.repositories(many, place, turned: [L.repositories, L.copies(backend.id), L.allCopies(backend.id)]).filter { $0.kind == .part && $0.id.hasPrefix("r\n" + backend.id + "\n") }.count == 13, "many copies: the dearest, and the others behind a row that opens")
        expect(L.fit([12, 5, 9], .init(height: 300, row: 26, part: 22)) == [3, 2, 2] && L.fit([12, 5, 9], .init(height: 130, row: 26, part: 22)) == [1, 0, 0] && L.fit([2, 1], .init(height: 300, row: 26, part: 22)) == [2, 1], "every tool shows some of its models: \(L.fit([12, 5, 9], .init(height: 300, row: 26, part: 22)))")
        // A name stays whole before the number of copies beside it does, in the narrowest list.
        let long = UsageListRow(id: "a", name: "Mobile ecosystem samples", amount: 582, note: "22 copies", turns: "a"), short = UsageListRow(id: "b", name: "Mobile app", amount: 206, note: "19 copies", turns: "b")
        for (width, big) in [(CGFloat(293), false), (354, true), (494, true)] {
            let c = UsageList.Columns([long, short], width: width, isBig: big, hasDots: false, measure: .cost), notes = [long, short].map { UsageList.note($0, big, within: c.names) }
            expect(zip([long, short], notes).allSatisfy { UsageList.need($0, big, note: $1) <= c.names } && notes[1] == "19 copies" && (width < 400 || notes[0] == "22 copies") && width - c.names - c.values > 50, "the names in a list \(Int(width)) wide are whole: \(notes), \(Int(c.names))")
        }
        let found = L.tools(F.state("many", query: "luna"), place, turned: [])
        expect(found.map(\.name) == ["Cursor", "GPT-6 Luna low", "Codex", "GPT-6 Luna low"] || found.map(\.name) == ["Codex", "GPT-6 Luna low", "Cursor", "GPT-6 Luna low"], "a search finds a model in every tool: \(found.map(\.name))")
    }

    /// One tool alone: everything on the page that says what was used is its part, and the parts add up to all of it.
    private static func tools(_ expect: (Bool, String) -> Void) {
        typealias F = UsagePageFixture
        for (name, span, measure) in ["normal", "now", "many", "live"].flatMap({ n in UsageSpan.allCases.flatMap { s in UsageMeasure.allCases.map { (n, s, $0) } } }) {
            let all = F.state(name, span: span, measure: measure), near = measure == .cost ? 0.01 : 1000.0, what = "\(name), \(span.title), \(measure.title)"
            expect(all.choices.starts(with: ["Claude Code", "Codex", "Cursor"]) && all.only == nil, "\(what): the tools to choose from: \(all.choices)")
            var sum = 0.0, today = 0.0
            // A chat in T3 Code is a chat of Claude Code: its files do not say where it was held, only each answer does.
            let inT3 = all.choices.contains("T3-Code") ? F.state(name, span: span, measure: measure, only: "T3-Code").today : 0
            for tool in all.choices {
                let s = F.state(name, span: span, measure: measure, only: tool), own = all.tools.first { $0.id == tool }
                sum += s.chart.total; today += s.today
                expect(abs(s.chart.total - (own?.amount ?? 0)) < near && s.tools.map(\.id) == [tool] && s.models == own?.parts, "\(what): \(tool) alone is its part, with the same models")
                expect(abs(s.chart.bars.filter { $0.weight > 0 }.reduce(0) { $0 + ($1.amount ?? 0) } - s.chart.total) < near && s.chart.bars.allSatisfy(\.tools.isEmpty), "\(what): \(tool)'s houses add up to it")
                expect(span == .year || abs((s.chats + s.runs).reduce(0) { $0 + ($1.amount ?? 0) } - s.today) < near + (tool == "Claude Code" ? inT3 : 0), "\(what): \(tool)'s chats add up to its today")
                expect(s.limits == all.limits && s.headline == all.headline && s.choices == all.choices, "\(what): with \(tool) alone the limits and the tools stay")
                // "Hours and totals", and the last line: this tool's own, the same as its line in the card of all tools.
                expect(s.more.spans == all.more.tools.first { $0.name == tool }?.spans && s.more.tools.isEmpty && s.ever == s.more.spans.last.map { measure == .cost ? $0.cost : Double($0.tokens) }, "\(what): the card of \(tool) alone: \(s.more.spans)")
                let week = measure == .cost ? s.more.spans[1].cost : Double(s.more.spans[1].tokens), month = measure == .cost ? s.more.spans[2].cost : Double(s.more.spans[2].tokens)
                expect(span == .year || abs((span == .fortnight ? week : month) - s.chart.total) < near, "\(what): the card of \(tool) and its houses say one sum")
                expect((s.lines != nil) == (tool == "Claude Code"), "\(what): the lines AI wrote are only counted for Claude Code, so \(tool) alone \(s.lines == nil ? "has none" : "has them")")
                expect(s.past.days.isEmpty == (tool == "Claude Code") && s.kinds.isEmpty == (tool == "Claude Code"), "\(what): \(tool) day by day, where there are no repositories")
                if tool != "Claude Code", let day = s.past.days.last(where: { !$0.isAhead }) {
                    expect(abs((day.amount ?? 0) - s.today) < near && s.past.days.count == 53 * 7 && abs(s.past.days.suffix(7 + 7).reduce(0) { $0 + ($1.amount ?? 0) }) <= s.past.days.suffix(21).reduce(0) { $0 + ($1.amount ?? 0) } + near, "\(what): \(tool)'s last window is today")
                    expect(measure == .cost || abs(s.kinds.reduce(0) { $0 + ($1.amount ?? 0) } - s.chart.total) < near, "\(what): what \(tool)'s tokens were adds up to them")
                }
                expect((s.repositoryGap == nil) == (tool == "Claude Code") && (s.repositories.rows.isEmpty == (tool != "Claude Code")), "\(what): \(tool) and the repositories: \(s.repositoryGap ?? "listed")")
            }
            for k in all.more.spans.indices {
                expect(abs(all.more.tools.reduce(0) { $0 + $1.spans[k].cost } - all.more.spans[k].cost) < 0.01 && all.more.tools.reduce(0) { $0 + $1.spans[k].tokens } == all.more.spans[k].tokens, "\(what): the tools in the card add up to \(all.more.spans[k].name)")
            }
            let record = F.input(name, span: span, measure: measure).usage.byDay.values.reduce(into: TokenTally()) { $0.add($1) }
            expect(abs((all.more.spans.last?.cost ?? 0) - record.cost) < 0.01 && all.more.spans.last?.tokens == record.total && all.more.tools.count >= 3, "\(what): the card's all time is the whole record")
            let gone = all.tools.filter { !all.choices.contains($0.id) }.reduce(0) { $0 + ($1.amount ?? 0) }
            expect(abs(sum + gone - all.chart.total) < near && abs(today - all.today) < near, "\(what): the tools, each alone, add up to all of them")
            for b in all.chart.bars where b.amount != nil { expect(abs(b.tools.reduce(0) { $0 + $1.amount } - b.amount!) < max(near, 0.05), "\(what): the tools of \(b.full) add up to it") }
        }
        for size in [CGSize(width: 1658, height: 935), CGSize(width: 1240, height: 800), CGSize(width: 980, height: 620)] {
            for name in F.names { for only in [nil] + F.state(name).choices.map(Optional.some) {
                let s = F.state(name, only: only), c = UsageBoard.chips(s, PageRoom(size))
                expect(Set(c.shown + c.more) == Set(s.choices) && c.shown.count + c.more.count == s.choices.count && only.map(c.shown.contains) ?? true, "\(name) at \(Int(size.width)): every tool can be chosen, and the one shown stands in the row: \(c)")
            } }
        }
    }

    /// What the page says must be so, and what was opened by hand stays.
    private static func words(_ expect: (Bool, String) -> Void) {
        typealias F = UsagePageFixture
        typealias S = UsagePageState
        typealias L = UsageLists
        // A repository that was pressed stays as it is: in a lower and a higher window, and with more rows.
        let now = F.state("now"), many = F.state("many"), high = L.Room(height: 900, row: 26, part: 22), low = L.Room(height: 130, row: 22, part: 18)
        func isOpen(_ s: S, _ room: L.Room, _ turned: Set<String>, _ name: String) -> Bool? { L.repositories(s, room, turned: turned).first { $0.name == name && $0.kind == .row }?.isOpen }
        func pressed(_ s: S, _ room: L.Room, _ turned: Set<String>, _ name: String) -> Set<String> { L.repositories(s, room, turned: turned).first { $0.name == name && $0.kind == .row }?.turns.map { L.press($0, turned) } ?? turned }
        expect(isOpen(now, high, [], "Backend") == true && isOpen(now, low, [], "Backend") == false, "where there is room a repository stands open by itself")
        for (from, name) in [(high, "high"), (low, "low")] {
            var turned = Set<String>()
            for press in 1...3 {
                let before = isOpen(now, from, turned, "Backend")
                turned = pressed(now, from, turned, "Backend")
                let after = isOpen(now, from, turned, "Backend"), all = [(now, high), (now, low), (many, high), (many, low)].map { isOpen($0.0, $0.1, turned.union([L.repositories]), "Backend") }
                expect(after != before && all.allSatisfy { $0 == after }, "press \(press) in the \(name) room: it turns, and stays so in every room and with other rows: \(all)")
            }
            expect(L.stays(turned) == turned && L.stays([L.chats, L.models("Codex")]).isEmpty, "another tool and back: the repositories are as they were")
        }
        // The rows behind "N more" say whose they are to VoiceOver.
        for row in L.tools(many, low, turned: []) + L.repositories(many, high, turned: [L.repositories]) where row.kind == .more && row.turns != L.repositories {
            expect(row.spoken?.contains(" in ") == true || row.spoken?.contains(" of ") == true, "\(row.name) says whose they are: \(row.spoken ?? "nothing")")
        }

        // A band is calm while plenty is left, amber at 30% and red at 10%, in both looks.
        for isDay in [true, false] {
            func light(_ left: Double) -> SIMD3<Double> { UsageBand.light(left / 100, .of(used: 100 - left), isMain: true, isDay: isDay) }
            func isAmber(_ c: SIMD3<Double>) -> Bool { c.x > c.y * 1.7 && c.y > c.z * 2 }
            func isRed(_ c: SIMD3<Double>) -> Bool { c.x > c.y * 3 }
            let look = isDay ? "by day" : "by night"
            for left in [100.0, 98, 88, 60] { expect(!isAmber(light(left)) && !isRed(light(left)), "\(look) \(Int(left))% left is calm: \(light(left))") }
            for left in [30.0, 14, 11] where isDay { expect(isAmber(light(left)) && !isRed(light(left)), "\(look) \(Int(left))% left is amber: \(light(left))") }
            for left in [10.0, 5, 0] { expect(isRed(light(left)), "\(look) \(Int(left))% left is red: \(light(left))") }
            expect(light(98) != light(14), "\(look) much and little left are two colours")
            if isDay { expect(!isAmber(light(31)), "by day 31% left does not warn yet") }
        }

        // Claude Code alone: where its repositories come to more than it, the page says how much is whose.
        func input(_ name: String, span: UsageSpan = .fortnight, measure: UsageMeasure = .cost, only: String? = nil, _ change: (inout S.Input) -> Void) -> S {
            var i = F.input(name, span: span, measure: measure, only: only); change(&i)
            i.usage.byDay = i.usage.rows.reduce(into: [:]) { $0[$1.day, default: TokenTally()].add($1.tally) }
            return .make(i)
        }
        let today = UsageScanner.day(of: F.clock)
        let shared = input("now", only: "Claude Code") { $0.usage.rows += [UsageRow(day: today, source: "archived", model: "", tally: TokenTally(input: 9000, cost: 4)), UsageRow(day: today, source: "t3-code", model: "claude-opus-5-6", tally: TokenTally(input: 9000, cost: 3))] }
        expect(shared.repositoryTotal.rounded() - shared.chart.total.rounded() == 7 && shared.repositoryNotes.allSatisfy { $0.contains("$7") } && shared.repositoryNotes[0] == "last 7 days, $7 of it from T3-Code and deleted chats", "$7 more by repository than in Claude Code, and whose it is: \(shared.repositoryNotes)")
        for size in [CGSize(width: 1658, height: 935), CGSize(width: 980, height: 620)] {
            let room = PageRoom(size), note = UsageBoard.repositoryNote(shared, width: UsageBoard.column(room).width, isBig: room.isBig)
            expect(note.contains("$7"), "at \(Int(size.width)) the heading says so: \(note)")
        }
        expect(F.state("now", only: "Claude Code").repositoryNotes == ["last 7 days"], "the same sum twice needs no word")

        // Codex's files do say where it worked; it is the app that does not read it.
        for tool in ["Codex", "Cursor"] { expect(F.state("normal", only: tool).repositoryGap == "AI Notch does not read which repository \(tool) worked in.", "why \(tool) has no repositories") }
        expect(!now.repositoryHelp.contains("do not say") && now.repositoryHelp.contains("AI Notch does not read"), "the help says the same: \(now.repositoryHelp)")

        // Cursor is not read since a day: nothing is compared with days that have it. Where no day has it, both sides are alike.
        func unread(_ span: UsageSpan, only: String? = nil) -> S {
            input("normal", span: span, only: only) { i in
                let last = F.clock - 10 * 86_400, day = UsageScanner.day(of: last)
                i.usage.cursor = .unavailable(CursorUsageSource.sealedReason); i.usage.cursorNewest = last
                i.usage.rows.removeAll { $0.source == "cursor" && $0.day > day }
            }
        }
        for span in [UsageSpan.fortnight, .month] {
            let s = unread(span)
            expect(s.cursorNote != nil && s.chart.compare == nil && !UsageWords(state: s).after.contains(" more") && !UsageWords(state: s).after.contains(" less"), "\(span.title) without some of Cursor are not compared: \(UsageWords(state: s).after)")
            expect(unread(span, only: "Codex").chart.compare != nil, "\(span.title) of Codex alone are")
        }
        expect(F.state("real").cursorNote != nil && F.state("real").chart.compare != nil, "with no Cursor on either side the two are compared")
        let card = unread(.fortnight).more
        expect(card.tools.first { $0.name == "Cursor" }?.spans.map(\.missing) == ["not read", "not read", "", ""] && card.gap != nil, "the card does not say $0 for days that were not read: \(card.tools.first { $0.name == "Cursor" }?.spans.map(\.missing) ?? [])")

        // Use without a known price: its row says so, never $0 and never nothing.
        let free = TokenTally(input: 2_000_000, output: 1000)
        func priced(_ measure: UsageMeasure, _ only: String? = nil) -> S {
            input("normal", measure: measure, only: only) { $0.usage.rows += [UsageRow(day: today, source: "codex", model: "gpt-9-nobody", tally: free), UsageRow(day: today, source: "qwen", model: "qwen9-local", tally: free), UsageRow(day: today, source: "cursor", model: "grok-4.7-medium", tally: free)] }
        }
        let cost = priced(.cost), codex = cost.tools.first { $0.id == "Codex" }, qwen = cost.tools.first { $0.id == "Qwen Code" }, grok = cost.tools.first { $0.id == "Cursor" }?.parts.first { $0.name.hasPrefix("Grok") }
        expect(codex?.note == "not all priced" && codex?.parts.last?.amount == nil && codex?.parts.last?.missing == "No price known" && codex?.help.contains("2M tokens") == true, "a model without a price: \(codex?.parts.last?.name ?? "") \(codex?.parts.last?.missing ?? "")")
        expect(qwen?.amount == nil && qwen?.missing == "No price known" && grok?.amount != nil && grok?.note == "not all priced" && grok?.help.contains("Cursor gave no cost") == true, "a tool without a price, and a model of Cursor that has one for a part")
        expect(priced(.tokens).tools.allSatisfy { $0.amount != nil && $0.note.isEmpty && $0.parts.allSatisfy { $0.amount != nil && $0.note.isEmpty } } && F.state("normal").tools.allSatisfy { $0.note.isEmpty }, "in tokens, and where every price is known, there is nothing to say")
        for room in [high, low] {
            let rows = L.tools(cost, room, turned: [])
            expect(rows.first { $0.name == "Codex" }?.note.hasSuffix("not all priced") == true && rows.first { $0.name == "Qwen Code" }?.missing == "No price known", "its rows on the page: \(rows.map { $0.name + " " + $0.note })")
        }
        expect(priced(.cost, "Qwen Code").unknown?.why == "no price known", "that tool alone: no $0")
        expect(cost.more.tools.first { $0.name == "Qwen Code" }?.spans.last?.missing == "no price", "and in the card")

        // The houses of a tool day by day: they fit, and every window can be pointed at.
        for (width, isBig) in [(CGFloat(492), true), (460, true), (295, false)] {
            let days = F.state("normal", only: "Codex").past, plan = UsageQuay.Plan(width: width, isBig: isBig, weeks: 53), shown = UsageQuay.shown(days, plan)
            expect(plan.size.width <= width + 0.5 && shown.count == plan.weeks * 7 && plan.weeks >= 20 && shown.indices.allSatisfy { k in let r = plan.window(k); return plan.find(CGPoint(x: r.midX, y: r.midY)) == k }, "\(plan.weeks) weeks in \(Int(width)) points")
            expect(UsageQuay.words(shown, .cost).hasPrefix("Most on "), "and in words: \(UsageQuay.words(shown, .cost))")
            let months = UsageQuay.months(shown, plan)
            expect(months.count >= 4 && zip(months, months.dropFirst()).allSatisfy { CGFloat($1.week - $0.week) * plan.slot >= 32 } && months.allSatisfy { CGFloat(plan.weeks - $0.week) * plan.slot >= 24 }, "\(months.count) months under it, none on another")
        }
    }
}
