import AppKit
import BoardCore
import DashCore
import SwiftUI

// `AINotch --production-check`: the Production page's rules on made-up answers, and every state laid out at both sizes.
@MainActor
enum ProductionCheck {
    static func run() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        typealias F = ProductionFixture

        // Healthy or not.
        let fine = F.state("healthy")
        expect(fine.health == .fine && fine.title == "Production is healthy" && fine.detail == "Nothing to do. All 52 monitors are fine.", "healthy: \(fine.title), \(fine.detail)")
        expect(fine.cards.isEmpty && fine.count.open == 0 && fine.groups.reduce(0) { $0 + $1.monitors.count } == fine.count.total, "healthy: one monitor number, and the groups add up to it")
        expect(fine.errors.value == "0.1%" && fine.reply.value == "180 ms" && fine.errors.minutes == 60 && fine.people == 3860, "healthy: the three figures")
        let bad = F.state("alert")
        expect(bad.health == .bad && bad.count.open == 1 && bad.detail.contains("1 alert is open.") && bad.detail.contains("51 of 52"), "alert: \(bad.detail)")
        expect(bad.cards.count == 1 && bad.cards[0].tone == .bad && bad.cards[0].over == "Production for 9 min" && bad.cards[0].url != nil, "alert: one red card with its time and page")
        expect(bad.cards[0].detail.contains("after Backend 1.2.0 was released") && bad.cards[0].release != nil, "alert: names the release just before it: \(bad.cards[0].detail)")
        expect(bad.groups[0].tone == .failed && !bad.past.contains { $0.id.contains("m:100") }, "alert: its group is first, and it is not a past alert")
        let look = F.state("look")
        expect(look.health == .look && look.cards.count == 3 && look.cards.allSatisfy { $0.tone == .look }, "look: a warning, a worse release and a Watchdog story")
        expect(look.count.noData == 1 && look.detail.contains("1 has no data"), "look: a monitor without data is not called fine")
        expect(F.state("quiet").snoozedUntil != nil && look.snoozedUntil == nil, "quiet: says until when")
        snooze(expect)

        // The server, by launch.json's limits: over the hour, and a sudden problem over the last 15 minutes.
        let sudden = F.state("sudden")
        expect(sudden.health == .bad && sudden.title == "Production has a problem" && sudden.detail.contains("last 15 minutes"), "sudden: \(sudden.title), \(sudden.detail)")
        expect(sudden.errors.value == "3.1%" && sudden.errors.minutes == 15 && sudden.reply.minutes == 60, "sudden: each figure says its own time: \(sudden.errors)")
        expect(fine.errors.help.contains("Needs a look above 0.5%, a problem above 2%") && fine.reply.help.contains("Needs a look above 300 ms, a problem above 1 s"), "both limits are said: \(fine.errors.help) \(fine.reply.help)")
        if let c = LaunchConfig.sampleForReleases {
            // A lock-screen alert keeps the hour alone: no sooner, no later.
            expect(LaunchRules.api(F.hour(errors: 0.8, ms: 210), c).hue == .warn && LaunchRules.api(F.hour(errors: 2.1, ms: 210), c).hue == .bad, "the alert reads the hour only")
            func server(_ now: APIReading, _ sudden: APIReading?) -> ProductionState { var i = F.input("healthy"); i.server = F.server(now, sudden: sudden); return .make(i) }
            expect(server(F.hour(errors: 0.1, ms: 480), nil).health == .look && server(F.hour(errors: 0.1, ms: 1200), nil).health == .bad && server(F.hour(errors: 0.6, ms: 180), nil).health == .look, "480 ms is a look, 1.2 s a problem, 0.6% a look")
            expect(server(F.hour(errors: 0.1, ms: 180), APIReading(hits: 12, hits5xx: 6, p95Seconds: 3, baselineHits: nil)).health == .fine, "a few requests cannot raise it")
            expect(server(F.hour(errors: 0.1, ms: 180), APIReading(hits: 5000, hits5xx: 50, p95Seconds: 0.6, baselineHits: nil)).health == .fine, "15 minutes count for a problem only, never for a look")
        }

        // Not known is never a number.
        for name in ["missing", "reading", "failed"] {
            let s = F.state(name)
            expect(s.health == .unknown && s.errors.value == nil && s.reply.value == nil && s.cards.isEmpty, "\(name): production is not called healthy")
        }
        let missing = F.state("missing"), reading = F.state("reading"), failed = F.state("failed")
        expect(missing.needsSetup && missing.groups.isEmpty && missing.people == nil && !missing.chart.source.hasData && !missing.pastSource.hasData, "missing: nothing shown as zero")
        expect(reading.monitors == .reading && reading.chart.source == .reading && reading.usage.people == .reading, "reading: says so")
        expect(failed.monitors.hasData && !failed.monitors.isFresh && failed.chart.source.hasData && !failed.chart.source.isFresh && failed.chart.gaps && failed.people == nil, "failed: old answers stay, with their age; missing bars are admitted")
        let empty = F.state("empty")
        expect(empty.health == .unknown && empty.count.total == 0 && empty.usage.versions.isEmpty && empty.signIn.problem != nil, "empty: no monitor is not healthy")
        let many = F.state("many")
        expect(many.count.unread == 40 && many.detail.contains("40 more were not read") && many.groups.count == 26 && many.usage.versions.count == 4 && many.pastCut == false, "many: a cut list is known, versions are gathered")
        expect(abs(many.usage.versions.reduce(0) { $0 + $1.share } - 1) < 1e-9 && abs(fine.usage.versions.reduce(0) { $0 + $1.share } - 1) < 1e-9, "the versions' shares add up to all people")
        var old = F.input("healthy"); old.snapshot.monitorsAt = old.now - ProdStore.staleAfter
        expect(ProductionState.make(old).health == .unknown, "an answer of 10 minutes ago does not say healthy")

        // The chart.
        expect(fine.chart.title == "Server errors, last 24 hours" && F.state("healthy", range: .week).chart.title == "Server errors, last 7 days" && F.state("healthy", range: .month).chart.title == "Server errors, last 30 days", "the title follows the range")
        expect(fine.chart.limit == 0.8 && empty.chart.limit == nil, "the line is the monitor's own limit, never the amber mark")
        expect(fine.chart.values.count == 48 && F.state("healthy", range: .week).chart.values.count == 42 && !fine.chart.gaps, "one bar for each number read")
        expect(fine.chart.marks.count == 1 && F.state("healthy", range: .week).chart.marks.count == 2, "the releases of the range")
        func monitor(_ q: String) -> [ProdMonitor] { [ProdMonitor(id: 1, name: "m", status: "OK", query: q)] }
        expect(ProductionLimit.percent(of: F.errorQueries, monitors: monitor(F.errorMonitor.replacingOccurrences(of: "100 * ", with: "").replacingOccurrences(of: "0.8", with: "0.02"))) == 2, "a limit given as a part of one is shown in percent")
        expect(ProductionLimit.percent(of: F.errorQueries, monitors: monitor(F.errorMonitor.replacingOccurrences(of: "service:api", with: "service:web"))) == nil, "another service's monitor draws no line")
        expect(ProductionLimit.percent(of: F.errorQueries, monitors: monitor(F.errorMonitor.replacingOccurrences(of: "> 0.8", with: "< 0.8"))) == nil && ProductionLimit.percent(of: [], monitors: monitor(F.errorMonitor)) == nil, "a lower limit, or no query, draws no line")
        let plain = F.input("healthy").snapshot.allMonitors[1], alert = F.state("alert").cards.first
        expect(ProductionLimit.words(monitor(F.errorMonitor)[0]) == "0.8%" && alert?.detail.contains("Limit 0.8%.") == true, "a limit in percent says so: \(alert?.detail ?? "no card")")
        expect(ProductionLimit.words(plain).flatMap(Double.init) != nil && ProductionLimit.words(monitor("avg(last_5m):sum:a.b{x:y} / sum:a.c{x:y} > 0.02")[0]) == "0.02" && ProductionLimit.words(monitor("no limit here")[0]) == nil, "a limit whose unit is not known stays a bare number")
        let change = "change(avg(last_5m),last_1h):" + F.errorMonitor.replacingOccurrences(of: "sum(last_15m):", with: "")
        expect(ProductionLimit.words(monitor(change)[0]) == "0.8" && ProductionLimit.percent(of: F.errorQueries, monitors: monitor(change)) == nil, "the limit of a change is not a limit of the errors")
        for (values, limit) in [([0.3, 0.1], 0.8 as Double?), ([0, 0], nil), ([12, 99], nil), ([0.004], 5), ([1.4], 0.8)] {
            let s = ProductionState.scale(values, limit: limit)
            expect(s.top >= (values.max() ?? 0) && s.top > 0 && (!s.line || s.top > limit!), "bars and line stay inside the plot: \(values)")
        }

        // Sign-in.
        expect(fine.signIn.getIn.map(ProductionState.percent) == "88%" && fine.signIn.steps.map(\.lost) == [0, 62, 74, 13], "sign-in: the same people, and how many left at each step")
        let real = F.liveEvents, live = F.state("live").signIn
        expect(live.steps.map(\.name) == ["Sent their number", "Entered the code", "Got in"] && live.steps.map(\.people) == [1178, 1104, 1091] && live.steps.map(\.lost) == [0, 74, 13] && live.getIn.map(ProductionState.percent) == "93%", "sign-in: the three steps of launch.json, from the people of the first one")
        expect(real.map(ProductionSignIn.name) == ["Sent their number", "Entered the code", "Got in"] && ProductionSignIn.name("wallet_opened") == "Wallet opened", "sign-in: plain names, and an unknown event keeps its own words")
        expect(ProductionSignIn(events: real, people: [10, 12, 30], source: .fresh).steps.map(\.people) == [10, 10, 10], "sign-in: a later step never has more people")
        let unread = ProductionSignIn(events: real, people: nil, source: .reading), nobody = ProductionSignIn(events: real, people: [0, 0, 0], source: .fresh)
        expect(unread.steps.isEmpty && unread.source == .reading && nobody.steps.isEmpty && nobody.problem != nil, "sign-in: not read is not nobody")
        expect(!ProductionSignIn(events: real, people: [4, 3], source: .fresh).source.isFresh && ProductionSignIn(events: [], people: nil, source: .reading).problem != nil, "sign-in: an answer of other steps, or no steps, is said")
        typealias R = ProductionSignInFeed
        expect(R.source(at: 0, failure: nil, now: 9000) == .reading && R.source(at: 8900, failure: nil, now: 9000) == .fresh && R.source(at: 1000, failure: nil, now: 9000) == .old(at: 1000)
            && R.source(at: 1000, failure: "x", now: 9000) == .failed(reason: "x", lastGood: 1000), "sign-in: reading, fresh, old and failed")
        func config(_ steps: [String]) -> Result<LaunchConfig, LaunchConfigError> {
            guard var c = LaunchConfig.sampleForReleases else { return .failure(.init("no sample")) }
            c.newApp.funnel = steps
            return .success(c)
        }
        let feed = R(), a = config(["phone", "code"]), b = config(["phone", "code", "session"])
        expect(feed.steps(a, now: 100).source == .reading, "sign-in: nothing read yet is reading, not nobody")
        feed.take(events: ["phone", "code"], people: [10, 8], failure: nil, now: 100)
        expect(feed.steps(a, now: 200).steps.map(\.people) == [10, 8] && feed.steps(a, now: 200).source == .fresh, "sign-in: the launch store's own read is shown")
        feed.take(events: ["phone", "code"], people: nil, failure: "x", now: 300)
        expect(feed.steps(a, now: 300).steps.map(\.people) == [10, 8] && feed.steps(a, now: 300).source == .failed(reason: "x", lastGood: 100), "sign-in: a failed read keeps the last counts and says so")
        expect(feed.steps(b, now: 300).steps.isEmpty && feed.steps(b, now: 300).source == .reading, "sign-in: counts of other steps are not shown")
        expect(feed.steps(.failure(.init("x")), now: 300).problem != nil, "sign-in: without launch.json the page says why")
        // The app's one count of the monitors, on every state.
        for name in F.names {
            let i = F.input(name), s = ProductionState.make(i), t = MonitorTally(statuses: i.snapshot.allMonitors.map(\.status), total: i.snapshot.monitorTotal)
            expect(s.count.tally == t && s.count.open == t.open && s.count.total == t.total && s.count.fine + s.count.unread == t.ok, "\(name): the monitors are counted as everywhere: \(t.line)")
        }

        // "Open the alert" in the notch: that one is first and marked, wherever it stood.
        let several = F.state("many").cards
        if let last = several.last {
            let aimed = ProductionAim.ordered(several, aimed: last.id)
            expect(several.count > 2 && aimed.first?.id == last.id && aimed.dropFirst().map(\.id) == several.dropLast().map(\.id), "the alert aimed at comes first, the others keep their order")
        }
        expect(ProductionAim.ordered(several, aimed: "m0").map(\.id) == several.map(\.id) && ProductionAim.ordered(several, aimed: nil).map(\.id) == several.map(\.id), "one that is over changes nothing")
        expect(ProductionAim.card("m:12") == "m12" && ProductionAim.card("i:a:b") == "ia:b", "the notch's alert and the page's card are the same one")
        // Past alerts.
        expect(fine.past.count == 3 && fine.past.map(\.lasted) == [360, 840, 180] && fine.longest == 840, "past alerts, newest first, with how long")
        var cutOff = F.input("healthy"); cutOff.timeline.removeAll { $0.kind == .recovered && $0.key == "m:130" }
        expect(ProductionState.make(cutOff).past.first?.lasted == nil, "an alert whose end was not seen has no length")
        var again = F.input("healthy"); let turns: [(ProdTimelineEntry.Kind, Double)] = [(.alert, 1900), (.recovered, 1300), (.alert, 1000), (.recovered, 880)]; again.timeline = turns.map { ProdTimelineEntry(kind: $0.0, at: again.now - $0.1, title: "Again", detail: nil, key: "m:7") }
        expect(ProductionState.make(again).past.map(\.lasted) == [120, 600], "an alert that came back is paired with its own end each time")
        // What is pointed at lies over the bars: it knows where each one stands, also half way through a turn.
        let quay = ProductionPlace(PageRoom(CGSize(width: 1440, height: 900))), stand = ProductionSteps(fine.chart, past: fine.past, place: quay)
        let made = { (goal: Double, turn: Double) in ProductionBars(steps: stand, before: nil, from: quay.start(false), home: quay.start(false), to: quay.end, floor: quay.floor, height: quay.ground, isBig: true, turnGoal: goal, turnAt: turn, ledger: ProductionTurn(), numbers: stand.numbers) }
        let rest = made(0, 0), boxes = stand.heights.indices.compactMap { rest.bar($0, rest.moment) }, half = made(1, 0.75)
        expect([0, 1.9, 7.2, 40.5, 172.51].map(ProductionRow.high) == [2, 2, 7.5, 40.5, 173], "a bar ends on a half point, so all of them stand on one line")
        expect(rest == made(0, 0) && rest != half, "the bars are drawn again for a turn, and not for the pointer")
        expect(boxes.count == stand.heights.count && boxes.allSatisfy { abs($0.maxY - quay.floor) < 0.01 && $0.minX > quay.start(false) && $0.maxX < quay.end } && zip(boxes, boxes.dropFirst()).allSatisfy { $0.maxX < $1.minX }, "\(boxes.count) bars stand on the quay, side by side")
        expect(stand.heights.indices.allSatisfy { i in half.bar(i, half.moment).map { abs($0.height - max(1, stand.heights[i] / 2)) < 0.01 } == true }, "half way up, each is half as high")
        var older = F.input("alert"); for n in older.timeline.indices where older.timeline[n].kind == .deploy { older.timeline[n].at -= 7200 }
        for n in older.updates.indices { older.updates[n].createdAt -= 7200 }
        expect(!ProductionState.make(older).cards[0].detail.contains("was released"), "a release more than an hour before is not named: \(ProductionState.make(older).cards[0].detail)")
        // Their marks under the bars have a word that says what they are, and it lies on none of them.
        let word = { (at: [CGRect]) in ProductionBars.word(at, wide: 60, from: 100, to: 500) }, mark = { (x: CGFloat, w: CGFloat) in CGRect(x: x, y: 0, width: w, height: 5) }
        expect(word([mark(300, 5)]) == 100 && word([mark(110, 5)]) == 123 && word([mark(190, 5), mark(100, 20)]) == 203 && word([mark(110, 370)]) == nil, "the word stands at the start of the line, or after the marks that lie there")
        for size in [CGSize(width: 1440, height: 900), CGSize(width: 1240, height: 800), CGSize(width: 980, height: 620)] {
            let at = ProductionPlace(PageRoom(size)), wide = ProductionBoard.pastWide(at)
            for (name, range) in [("healthy", DashRange.day), ("healthy", .week), ("healthy", .month), ("alert", .day), ("many", .day)] {
                let s = F.state(name, range: range), steps = ProductionSteps(s.chart, past: s.past, place: at), from = at.start(name == "alert"), what = "\(name), \(range.rawValue) at \(Int(size.width))"
                let marks = steps.past.map { ProductionBars.past($0, from: from, width: at.end - from, floor: at.floor, isBig: at.room.isBig) }, x = ProductionBoard.pastWord(steps, at, from: from)
                expect((x != nil) == !marks.isEmpty && marks.allSatisfy { $0.maxX < (x ?? 0) || $0.minX > (x ?? 0) + wide }, "\(what): \(marks.count) marks, and their word at \(x ?? -1) is on none")
                expect(marks.allSatisfy { $0.minY > at.floor && $0.maxY < at.times && $0.midY == at.word + 7 }, "\(what): the word is level with the marks, and both are over the times")
            }
        }
        expect(ProductionBoard.pastWord(ProductionSteps(), ProductionPlace(PageRoom(CGSize(width: 1440, height: 900))), from: 0) == nil, "no past alert, no word")
        let named = ProductionState.makeGroups(["store-api", "ai_gateway", "sign-in"].enumerated().map { ProdMonitor(id: Int64($0.offset), name: $0.element, status: "OK", tags: ["service:" + $0.element]) }).map(\.name)
        expect(Set(named) == ["Store API", "AI gateway", "Sign in"], "services are written like repositories: \(named)")
        expect(F.state("healthy", query: "parcel").past.count == 1 && F.state("healthy", query: "parcel").groups.map(\.name) == ["Parcels"] && F.state("healthy", query: "parcel").count.total == 52, "search narrows the lists, not the totals")
        expect(ProductionState.name("p95") == "Slowest 5%" && ProductionState.name("p50") == "Typical reply", "only the middle value is called typical")

        expect(ProductionName.shorter("store-notification-service") == ["store-notification-service", "store\u{2026}service", "store\u{2026}"] && ProductionName.shorter("Sign-in codes late")[1] == "Sign-in codes\u{2026}" && ProductionName.shorter("x") == ["x"], "a name is cut between whole parts")

        // The strips really show a row that is too wide.
        let row = { (w: CGFloat) in Rectangle().fill(DK.ink1).frame(width: w, height: 1) }, place = CGSize(width: 400, height: 100)
        expect(strayed(row(260), size: place, at: [], gutters: [300]) && !strayed(row(160), size: place, at: [], gutters: [300]), "a line between two parts of a panel is seen")
        expect(strayed(row(390), size: place, at: [10]) && !strayed(row(360), size: place, at: [10]), "a line past its panel is seen")

        // Laid out: nothing wider than its place, in both sizes.
        func scrolls(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(scrolls) }
        // The room under the bar in windows of 1440 by 900, 1240 by 800 and 980 by 620. The picture is as wide as the window, so
        // the empty strips begin where the lists do.
        for size in [CGSize(width: 1440, height: 900 - DK.bar), CGSize(width: 1240, height: 800 - DK.bar), CGSize(width: 980, height: 620 - DK.bar)] {
            let room = PageRoom(CGSize(width: size.width, height: size.height + DK.bar)), lists = ProductionPlace(room).ground + 12 - DK.bar
            for name in F.names {
                let host = NSHostingView(rootView: ProductionBoard(state: F.state(name), range: .constant(.day), actions: .init()).environment(\.dkSmall, size.width < DK.smallWidth))
                host.frame = CGRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)); host.layoutSubtreeIfNeeded()
                let all = scrolls(host), wide = all.filter { ($0.documentView?.frame.width ?? 0) > $0.frame.width + 1 }
                expect(!all.isEmpty && wide.isEmpty, "\(name) at \(Int(size.width)): \(wide.map { "\(Int($0.documentView?.frame.width ?? 0)) in \(Int($0.frame.width))" })")
                expect(!strayed(ProductionBoard(state: F.state(name), range: .constant(.day), actions: .init()), size: size, at: [room.pad / 2, size.width - room.pad / 2], below: lists), "\(name) at \(Int(size.width)): nothing is drawn past the lists")
            }
        }
        print("production page: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }

    /// "Snooze 1 h" is there whenever production is on and not quiet yet, whatever the page speaks of; "End snooze" in its place while it is.
    private static func snooze(_ expect: (Bool, String) -> Void) {
        typealias F = ProductionFixture
        for name in F.names { expect(F.state(name).canSnooze == !["quiet", "missing"].contains(name), "\(name): Snooze 1 h is there whenever production is on and not quiet") }
        for (what, id) in [("a worse release", "d"), ("a Watchdog story", "w")] {
            var i = F.input("look")
            i.snapshot.allMonitors[9].status = "OK"
            if id == "d" { i.snapshot.watchdog = [] } else { i.snapshot.deploys = [] }
            let s = ProductionState.make(i)
            expect(s.cards.count == 1 && s.cards[0].id.hasPrefix(id) && s.canSnooze, "\(what) in front: Snooze 1 h is still there: \(s.cards.map(\.id))")
        }
        var unwell = F.input("healthy"); unwell.server = F.server(F.hour(errors: 0.1, ms: 480), sudden: nil)
        let s = ProductionState.make(unwell)
        expect(s.health == .look && s.cards.isEmpty && s.canSnooze, "slow with no card: Snooze 1 h is still there")
        var off = F.input("healthy"); off.snapshot.access = .notConfigured
        expect(!ProductionState.make(off).canSnooze, "production that is not set up has nothing to quiet")
    }

    /// Draws the page off the screen and looks at strips that must stay empty: the columns `at`, in points.
    /// `gutters`: strips inside a panel, between two of its parts, where a panel's edge may be and nothing brighter.
    /// `below`: where the strips begin.
    static func strayed(_ view: some View, size: CGSize, at columns: [CGFloat], gutters: [CGFloat] = [], below: CGFloat = 1) -> Bool {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -30000, y: -30000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua); window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view.environment(\.dkSmall, size.width < DK.smallWidth).frame(width: size.width, height: size.height).background(DK.window))
        host.frame = CGRect(origin: .zero, size: size); window.contentView = host
        for _ in 0..<4 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return true }
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / size.width
        if gutters.contains(where: { x in (0..<rep.pixelsHigh).contains { (rep.colorAt(x: Int(x * scale), y: $0)?.brightnessComponent ?? 1) > 0.3 } }) { return true }
        return columns.contains { x in
            guard let empty = rep.colorAt(x: Int(x * scale), y: Int(below * (below > 1 ? scale : 1))) else { return true }
            return (Int(below > 1 ? below * scale : 0)..<rep.pixelsHigh).contains { y in
                guard let c = rep.colorAt(x: Int(x * scale), y: y) else { return true }
                return abs(c.redComponent - empty.redComponent) + abs(c.greenComponent - empty.greenComponent) + abs(c.blueComponent - empty.blueComponent) > 0.03
            }
        }
    }
}
