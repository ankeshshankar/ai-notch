import AppKit
import NotchCore
import SwiftUI

// `AINotch --usage-check`: the Usage page's rules on made-up usage, and every state laid out at three sizes.
@MainActor
enum UsagePageCheck {
    /// `--dashboard-render usage <out.png> --real`: the page on this Mac's own transcripts, scanned into the ledger that
    /// CLAUDE_NOTCH_LEDGER names. Only where Cursor cannot be asked (a home folder of its own), so nothing goes out for it.
    /// Prints numbers only; the picture has the chats' names, so it is private.
    static func real(_ span: UsageSpan, _ measure: UsageMeasure) -> UsagePageState? {
        guard getenv("CLAUDE_NOTCH_LEDGER") != nil, !CursorUsageSource.isInstalled else { print("--real needs CLAUDE_NOTCH_LEDGER and CFFIXED_USER_HOME, see scripts/dev/README.md"); return nil }
        final class Box: @unchecked Sendable { let lock = NSLock(); var all: [UsageSnapshot] = [] }
        let box = Box(), started = Date()
        let scanner = UsageScanner { s in box.lock.withLock { box.all.append(s) } }
        scanner.start()
        while !(box.lock.withLock { box.all.contains { !$0.isScanning } }), -started.timeIntervalSinceNow < 900 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        guard let usage = box.lock.withLock({ box.all.first { !$0.isScanning } }) else { return nil }
        var i = UsagePageState.Input(); i.usage = usage; i.span = span; i.measure = measure; i.now = Date().timeIntervalSince1970
        i.limits = (try? Data(contentsOf: NotchPaths.sessions.deletingLastPathComponent().appendingPathComponent("limits.json"))).flatMap { try? JSONDecoder().decode(ToolLimits.self, from: $0) }
        // The names as the page reads them for chats that are not open.
        final class Names: @unchecked Sendable { var found: [String: String]? }
        let names = Names(), today = usage.chats(on: UsageScanner.day(of: i.now)), titles = ChatTitles(), asked = Date()
        titles.names(in: today.compactMapValues(\.path)) { names.found = $0 }
        while names.found == nil, -asked.timeIntervalSinceNow < 60 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        i.names = names.found ?? [:]
        let s = UsagePageState.make(i), sum = { (v: [Double]) in v.reduce(0, +) }
        print("read in \(Int(-started.timeIntervalSinceNow)) s, \(box.lock.withLock { box.all.filter(\.isScanning).count }) answers before it")
        print(String(format: "total %.2f, tools %.2f, bars %.2f", s.chart.total, sum(s.tools.compactMap(\.amount)), sum(s.chart.bars.filter { $0.weight > 0 }.compactMap(\.amount))))
        print(String(format: "repositories %.2f in %d rows, their tools %.2f", s.repositoryTotal, s.repositories.rows.count, sum(s.tools.filter { s.repositoryTools.contains($0.id) }.compactMap(\.amount))))
        print(String(format: "today %.2f, chats %.2f in %d rows", s.today, sum(s.chats.compactMap(\.amount)), s.chats.count), "lines \(s.lines.added ?? -1)")
        print(String(format: "of today %.2f is tied to a chat, %d of %d named", sum(s.chats.filter { !$0.rest }.compactMap(\.amount)), i.names.count, today.count), s.chats.filter(\.rest).map { "\($0.name) \(String(format: "%.2f", $0.amount ?? 0))" })
        print("working copies in \(s.repositories.rows.filter { !$0.copies.isEmpty }.count) repositories, \(s.repositories.rows.map(\.copies.count).max() ?? 0) rows at most;", String(format: "furthest from its repository %.4f; outside %.2f", s.repositories.rows.filter { !$0.copies.isEmpty }.map { r in abs(sum(r.copies.map(\.amount)) - r.amount) }.max() ?? 0, sum(s.outside.compactMap(\.amount))))
        print("limit: \(s.weekly.title). \(s.weekly.detail)")
        return s
    }

    static func run() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }
        typealias F = UsagePageFixture
        typealias S = UsagePageState

        // Will the week last.
        let fine = F.state("normal")
        expect(fine.weekly.outlook == .fine && fine.weekly.title == "You should make it to the reset" && fine.weekly.detail == "86% of the weekly Claude limit is used. At today's pace it ends at about 91%.", "normal: \(fine.weekly.detail)")
        expect(fine.weekly.left == "14% left" && fine.weekly.reset?.hasPrefix("Resets tonight at ") == true && !fine.weekly.basis.isEmpty, "normal: what is left, when it resets, and the basis")
        expect(F.state("close").weekly.outlook == .close, "close: \(F.state("close").weekly.detail)")
        let near = F.state("near")
        expect(near.weekly.outlook == .short && near.weekly.detail.contains("runs out at about ") && near.weekly.expectedWords.hasSuffix("all of it"), "near: \(near.weekly.detail)")
        expect(F.state("gone").weekly.outlook == .gone && F.state("gone").weekly.expected == nil && F.state("gone").weekly.detail.hasPrefix("Claude works again tonight at "), "gone: says when it works again")
        for name in ["early", "old"] { let w = F.state(name).weekly; expect(w.outlook == .unclear && w.expected == nil && w.used != nil && !w.detail.isEmpty, "\(name): the number stays, without a forecast") }
        expect(!F.state("old").weekly.source.isFresh && !F.state("old").fiveHour.source.isFresh, "old: both limits say how old they are")
        let missing = F.state("missing")
        expect(missing.weekly.used == nil && missing.weekly.outlook == .unknown && missing.fiveHour.used == nil && !missing.fiveHour.why.isEmpty, "missing: no limit is not 0%")
        func changed(_ edit: (inout S.Input) -> Void) -> UsagePageState { var i = F.input("normal"); edit(&i); return .make(i) }
        expect(changed { $0.limits?.weekly?.resetsAt = $0.now - 60 }.weekly.used == nil, "a week that is over shows no number")
        expect(changed { $0.limits?.weekly?.resetsAt = nil }.weekly.outlook == .unclear, "no reset time, no forecast")
        expect(changed { let day = UsageScanner.day(of: $0.now); $0.usage.rows.removeAll { $0.day == day } }.weekly.outlook == .unclear, "no use today, no pace")
        expect(changed { $0.limits?.fiveHour?.resetsAt = $0.now - 60 }.fiveHour.used == nil && changed { $0.limits?.fiveHour = nil }.fiveHour.used == nil, "five hours that are over, or not reported, show no number")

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
            let room = PageRoom(size), width = UsageBoard.columns(room).long
            for (name, span) in [("normal", UsageSpan.fortnight), ("normal", .month), ("normal", .year), ("live", .fortnight), ("live", .month), ("many", .month), ("many", .year)] {
                let s = F.state(name, span: span), note = UsageBoard.repositoryNote(s, width: width, isBig: room.isBig), left = PageHeading.noteRoom("By repository", total: UsageMeasure.cost.words(s.repositoryTotal), width: width, isBig: room.isBig)
                expect((note.hasPrefix("Claude Code") || note.hasSuffix(" tools")) == (UsageMeasure.cost.words(s.repositoryTotal) != UsageMeasure.cost.words(s.chart.total)) && PageHeading.noteWidth(note, isBig: room.isBig) <= left, "\(name), \(span.rawValue) at \(Int(size.width)): \"\(note)\" has \(Int(left)) points")
            }
        }

        // The names of the tools and models are whole in the smallest window, in both measures.
        for size in [CGSize(width: 1440, height: 900), CGSize(width: 1240, height: 800), CGSize(width: 980, height: 620)] {
            let room = PageRoom(size), big = room.isBig, text: CGFloat = big ? 13.5 : 12.5
            for measure in UsageMeasure.allCases {
                let s = F.state("live", measure: measure)
                for r in s.tools + s.models {
                    let need = DKFit.width(r.name, text, .regular) + 8 + DKFit.width(measure.words(r.amount ?? 0), text, .regular) + 50
                    expect(need <= UsageBoard.columns(room).short, "\(r.name) in \(measure.title) at \(Int(size.width)) needs \(Int(need)) of \(Int(UsageBoard.columns(room).short))")
                }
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
                expect(same(s.chats.reduce(0) { $0 + ($1.amount ?? 0) }, s.today) && same(s.today, s.chart.bars.last?.amount ?? 0) || span == .year, "\(what): the chats add up to today")
                expect(S.top(s.chart.bars.compactMap(\.amount)) >= (s.chart.bars.compactMap(\.amount).max() ?? 0), "\(what): every bar is inside the plot")
                expect(s.chart.bars.last?.weight == 2 && s.chart.bars.filter { $0.weight == 2 }.count == 1, "\(what): one bar is still going")
            }
        }
        expect(UsageMeasure.cost.words(fine.chart.total) == "$1,420" && fine.chart.compare == "$180 more than the 7 days before" && fine.chart.before == "7 days before, $1,240" && fine.today == 198, "the picture's own numbers")
        let tokens = F.state("normal", measure: .tokens)
        expect(tokens.chart.total > 1e9 && tokens.chart.compare?.contains("$") == false && !tokens.chart.before.contains("$"), "in tokens the picture has no prices: \(UsageMeasure.tokens.sum(tokens.chart.total)), \(tokens.chart.compare ?? "")")
        expect(tokens.weekly.detail == fine.weekly.detail && tokens.lines.added == fine.lines.added, "the limit and the lines do not depend on the switch")
        expect(tokens.tools.count == fine.tools.count && Set(tokens.models.map(\.name)) == Set(fine.models.map(\.name)) && !fine.models.isEmpty, "the same tools and models in both: \(fine.models.map(\.name))")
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
            let at = UsagePlace(PageRoom(size))
            for cost in stride(from: 5.0, through: 900, by: 7) {
                var data = UsageStreetData(bars: fine.chart.bars); data.bars[data.bars.count - 1].amount = cost
                let set = UsageHouses(data, place: at), house = set.houses[set.now!], middle = at.floor - house.height - set.sumLift
                for k in 1...2 {
                    let line = at.floor - at.line * CGFloat(k) / 2, isClear = abs(line - middle) >= 11
                    expect(set.lineEnd(k) == (isClear ? at.x1 : house.x - 28), "$\(Int(cost)): line \(k) ends before the number")
                }
            }
        }

        // What is not known.
        expect(missing.withoutCursor && missing.tools.last?.id == "Cursor" && missing.tools.last?.amount == nil, "Cursor that could not be read is not $0, and the total says it is without it")
        expect(F.state("reading").source == .reading && !F.state("reading").isEmpty && F.state("empty").isEmpty && F.state("counting").isCounting, "still reading is not empty")
        let now = F.state("now")
        expect(now.repositories.rows.first?.copies.map(\.name) == ["Main copy", "Payment fix", "Review of 214"] && now.repositories.rows.last?.name == "No repository known" && now.repositories.rows.last?.copies.isEmpty == true, "now: a repository's working copies, a pull request's checkouts as one, and the cost no repository is known for: \(now.repositories.rows.first?.copies.map(\.name) ?? [])")
        let app = F.state("many").repositories.rows.first { $0.name == "Mobile app" }
        expect(app?.copies.count == 7 && app?.copies.last?.name == "7 more copies" && app?.copies.last?.help.isEmpty == false, "many copies: the dearest, and the others as one row: \(app?.copies.map(\.name) ?? [])")
        // Lines: the days of the range, never 0 while the transcripts are still read, and what is left out is said.
        expect(now.lines.added == 18_240 && fine.lines.added == 18_240 && (F.state("now", span: .month).lines.added ?? 0) > 18_240, "lines: \(now.lines.added ?? -1) in the last 7 days, more in 30")
        expect(F.state("reading").lines.added == nil && F.state("empty").lines.added == nil, "lines: not read yet is not 0")
        for word in ["shell commands", "helper", "other tools"] { expect(UsageLines.left.contains(word), "lines: the page says \(word) are left out") }
        // A new version of the ledger is read from the start: until its first answer the store holds only this.
        var rebuilding = S.Input(); rebuilding.now = F.clock; rebuilding.usage = UsageSnapshot()
        expect(S.make(rebuilding).source == .reading && !S.make(rebuilding).isEmpty && S.make(rebuilding).tools.isEmpty, "while the ledger is rebuilt the page says it is reading")
        expect(now.chats.map(\.name) == ["Booking payment fix", "Parcel search", "Meter reading export"] && now.chats.first?.amount == 120, "a chat begun earlier has today's cost only, and one not used today no row")
        let rest = F.state("many").chats.filter(\.rest)
        expect(rest.map(\.name) == ["Deleted chats", "OpenCode, all chats"] && rest.allSatisfy { !$0.help.isEmpty }, "what no chat is known for says so: \(rest.map(\.name))")
        UsageScanCheck.run(expect)
        UsageCopyCheck.run(expect)
        expect(changed { $0.names = [:] }.chats.first?.name == "Chat without a name", "a chat whose name is not known says so")
        let found = F.state("normal", query: "parcel")
        expect(found.chats.map(\.name) == ["Parcel search"] && found.repositories.rows.map(\.name) == ["Backend"] && found.chart.total == fine.chart.total && found.repositoryTotal == fine.repositoryTotal, "search narrows the lists, not the totals")
        expect(UsageMeasure.cost.words(0) == "$0" && UsageMeasure.cost.words(0.2) == "under $1" && UsageMeasure.cost.words(1420.4) == "$1,420", "whole dollars, and little is not nothing")

        // Laid out: nothing wider than its place.
        func scrolls(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(scrolls) }
        // The room under the bar in windows of 1440 by 900, 1240 by 800 and 980 by 620. The picture is as wide as the window, so
        // the empty strips begin where the lists do.
        for size in [CGSize(width: 1440, height: 900 - DK.bar), CGSize(width: 1240, height: 800 - DK.bar), CGSize(width: 980, height: 620 - DK.bar)] {
            let room = PageRoom(CGSize(width: size.width, height: size.height + DK.bar)), lists = UsagePlace(room).ground + 12 - DK.bar
            for (name, measure) in F.names.flatMap({ n in UsageMeasure.allCases.map { (n, $0) } }) {
                let host = NSHostingView(rootView: UsageBoard(state: F.state(name, measure: measure), span: .constant(.fortnight)).environment(\.dkSmall, size.width < DK.smallWidth))
                host.frame = CGRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)); host.layoutSubtreeIfNeeded()
                let all = scrolls(host), wide = all.filter { ($0.documentView?.frame.width ?? 0) > $0.frame.width + 1 }
                expect(!all.isEmpty && wide.isEmpty, "\(name), \(measure.title) at \(Int(size.width)): \(wide.map { "\(Int($0.documentView?.frame.width ?? 0)) in \(Int($0.frame.width))" })")
                for span in name == "many" ? UsageSpan.allCases : [.fortnight] {
                    expect(!ProductionCheck.strayed(UsageBoard(state: F.state(name, span: span, measure: measure), span: .constant(span)), size: size, at: [room.pad / 2, size.width - room.pad / 2], below: lists), "\(name), \(span.title), \(measure.title) at \(Int(size.width)): nothing is drawn past the lists")
                }
            }
        }
        print("usage page: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }
}
