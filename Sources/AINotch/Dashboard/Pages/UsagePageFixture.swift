import Foundation
import NotchCore

/// Made-up usage for the Usage page's pictures and checks. It goes through the page's own `make`.
/// "normal" is the approved picture; "now" is the same page from what the scanner hands out: checkouts and whose they are.
/// "live" is "now" with the few cents of T3-Code that are in the real files.
@MainActor
enum UsagePageFixture {
    static let names = ["normal", "now", "close", "near", "gone", "early", "old", "missing", "reading", "counting", "empty", "many", "live"]
    static var clock: Double { ProductionFixture.clock }

    static func state(_ name: String, span: UsageSpan = .fortnight, query: String = "", measure: UsageMeasure = .cost) -> UsagePageState { .make(input(name, span: span, query: query, measure: measure)) }

    /// The colours of the picture's chats.
    static func seat() {
        for (k, kin) in [1, 0, 8, 4, 2, 3, 7, 5].enumerated() { _ = StudioCast.seat("c\(k)", not: Set(StudioKin.all.indices).subtracting([kin])) }
    }

    static func input(_ name: String, span: UsageSpan = .fortnight, query: String = "", measure: UsageMeasure = .cost) -> UsagePageState.Input {
        let now = clock, today = UsageScanner.day(of: now)
        var i = UsagePageState.Input()
        i.span = span; i.query = query; i.measure = measure; i.now = now
        i.usage.isScanning = name == "reading"
        if name == "reading" { return i }
        if name == "empty" { return i }

        // The costs: the two weeks of the picture, and a year before them.
        let recent: [Double] = [188, 205, 22, 41, 240, 276, 268, 231, 264, 50, 66, 281, 330, 198], days = 150
        /// `much`: a cheaper model gives more tokens for a dollar.
        func tally(_ cost: Double, _ much: Double) -> TokenTally {
            let k = cost * much
            return TokenTally(input: Int(k * 9000), output: Int(k * 6000), cacheWrite: Int(k * 40_000), cacheRead: Int(k * 900_000), cost: cost)
        }
        // Claude Code's two models together.
        let both = 0.7 + 0.3 * 3
        func add(_ day: String, _ source: String, _ model: String, _ cost: Double, _ much: Double = 1) {
            guard cost > 0 else { return }
            let t = tally(cost, much)
            i.usage.rows.append(UsageRow(day: day, source: source, model: model, tally: t))
            i.usage.byDay[day, default: TokenTally()].add(t)
        }
        for back in 0..<days {
            let day = UsageScanner.day(of: now - Double(back) * 86_400), cost = back < 14 ? recent[13 - back] : 90 + Double((back * 37) % 140) - (back % 7 < 2 ? 80 : 0)
            // Of the last seven days: Claude Code 1,102, Cursor 214, Codex 104.
            let claude = back == 0 ? 178 : cost * 924 / 1222, cursor = back == 0 || name == "missing" ? 0 : cost * 214 / 1222
            add(day, "claude-vscode", "claude-opus-5-6", claude * 0.7); add(day, "cli", "claude-haiku-4-5", claude * 0.3, 3)
            add(day, "cursor", "composer-2", cursor, 1.5); add(day, "codex", "gpt-5.5-codex", back == 0 ? 20 : cost * 84 / 1222, 1.2)
            if name == "many" { add(day, "opencode", "some-model", 3); add(day, "qwen", "qwen3-coder", 2); add(day, "another-tool-with-a-rather-long-name", "x", 1) }
            let t3 = name == "live" ? 0.02 : 0
            add(day, "t3-code", "claude-opus-5-6", t3)
            let backend = claude * (name == "many" ? 0.1 : 0.45)
            i.usage.repoCost[day] = ["/r/backend": tally(backend * 0.6, both), "/r/backend-payment-fix": tally(backend * 0.3, both), "/a/reviews/backend-214-a1/wt": tally(backend * 0.06, both),
                                     "/a/reviews/backend-214-b2/wt": tally(backend * 0.04, both), "/r/mobile-app": tally(claude * (name == "many" ? 0.06 : 0.3), both),
                                     "/r/design-kit": tally(claude * 0.15, both), "/r/website": tally(claude * 0.06, both), "": tally(claude * 0.04, both)]
            i.usage.repoCost[day]?["/r/backend"]?.add(tally(t3, 1))
            if name == "many" { for k in 0..<60 { i.usage.repoCost[day]?["/r/a-repository-with-a-rather-long-name-number-\(k)"] = tally(claude * 0.35 / 60 * (1 + Double(k) / 200) / 1.1475, both) } }
            if name == "many" { for k in 0..<12 { i.usage.repoCost[day]?["/r/mobile-app-a-copy-with-a-rather-long-name-\(k)"] = tally(claude * 0.02, both) } }
        }
        i.usage.repoHomes = RepoHome.homes(of: Set(i.usage.repoCost.values.flatMap(\.keys)).sorted(), known: ["/r/backend": "/r/backend", "/r/backend-payment-fix": "/r/backend", "/a/reviews/backend-214-a1/wt": "/r/backend", "/a/reviews/backend-214-b2/wt": "/r/backend", "/r/mobile-app": "/r/mobile-app"])
        i.usage.earliestDay = UsageScanner.day(of: now - Double(days - 1) * 86_400)
        for h in 8...15 { i.usage.byHour[today + String(format: " %02d", h)] = TokenTally(input: 4_700_000 * (3 + (h * 5) % 11), cost: Double(h)) }
        i.usage.cursor = .ok

        // Today's chats.
        let chats: [(String, Double)] = name == "now" || name == "live" ? [("Booking payment fix", name == "live" ? 120.02 : 120), ("Parcel search", 58), ("Meter reading export", 20)]
            : name == "many" ? (0..<55).map { ("A chat with a rather long name about the visitor list, number \($0)", 3) }
            : [("Booking payment fix", 52), ("Visitor list redesign", 44), ("Meter reading export", 26), ("Guest pass sharing", 23), ("Faster home screen", 21), ("Parcel search", 19), ("Dark mode icons", 9), ("Push message wording", 4)]
        let all = i.usage.byDay[today] ?? TokenTally(), much = Double(all.total) / max(all.cost, 1)
        for (k, chat) in chats.enumerated() {
            i.usage.chats["c\(k)"] = ChatUse(cost: [today: chat.1], tokens: [today: Int(chat.1 * much)]); i.names["c\(k)"] = chat.0
        }
        // The first began the day before; another was not used today.
        let before = UsageScanner.day(of: now - 86_400)
        i.usage.chats["c0"]?.cost[before] = 300
        i.usage.chats["old"] = ChatUse(cost: [before: 400]); i.names["old"] = "A chat of the days before"

        // Lines: 18,240 in the last seven days.
        for back in 0..<days { i.usage.lines[UsageScanner.day(of: now - Double(back) * 86_400)] = ["/r/backend": LineTally(added: 1800, removed: 700), "/r/mobile-app": LineTally(added: back == 0 ? 1440 : 700, removed: 90)] }

        // The picture's repositories, with their working copies.
        if !["now", "live", "many"].contains(name), span == .fortnight {
            let week = Set((0..<7).map { UsageScanner.day(of: now - Double($0) * 86_400) })
            let one = i.usage.repoCost.filter { week.contains($0.key) }.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + measure.of($1) } } / 1102
            func copies(_ list: [(String, Double)]) -> [UsageRepositories.Copy] { list.map { .init(id: $0.0, name: $0.0, amount: $0.1 * one) } }
            i.repositories = UsageRepositories(rows: [
                .init(id: "backend", name: "Backend", amount: 475 * one, copies: copies([("Main copy", 295), ("Payment fix", 110), ("Parcel search", 70)])),
                .init(id: "app", name: "Mobile app", amount: 456 * one, copies: copies([("Main copy", 166), ("Visitor list", 152), ("Home screen", 92), ("Dark icons", 46)])),
                .init(id: "kit", name: "Design kit", amount: 103 * one, copies: copies([("Main copy", 103)])), .init(id: "web", name: "Website", amount: 68 * one, copies: copies([("Main copy", 68)]))])
        }

        // The limits: the week ends tonight at 9:30, the five hours at 5:10.
        let reset = Calendar.current.date(bySettingHour: 21, minute: 30, second: 0, of: Date(timeIntervalSince1970: now))!.timeIntervalSince1970, five = now + 5400
        func limits(_ week: Double, _ hours: Double, resets: Double = reset, at: Double = 60) {
            i.limits = ToolLimits(fiveHour: LimitWindow(usedPercent: hours, resetsAt: five, minutes: 300), weekly: LimitWindow(usedPercent: week, resetsAt: resets, minutes: 10_080), plan: "max", at: now - at, source: "statusline")
        }
        switch name {
        case "close": limits(92, 71)
        case "near": limits(96, 88)
        case "gone": limits(100, 100)
        case "early": limits(2, 6, resets: now + 7 * 86_400 - 7200)
        case "old": limits(86, 42, at: 3 * 3600)
        case "missing": i.usage.cursor = .unavailable("Cursor is signed out.")
        case "counting": limits(86, 42); i.usage.isScanning = true
        default: limits(86, 42)
        }
        return i
    }
}
