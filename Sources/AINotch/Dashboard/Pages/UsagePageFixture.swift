import DashCore
import Foundation
import NotchCore

/// Made-up usage for the Usage page's pictures and checks. It goes through the page's own `make`.
/// "normal" is the approved picture; "now" is the same page from what the scanner hands out: checkouts and whose they are.
/// "live" is "now" with the few cents of T3-Code that are in the real files. "many" has many of everything: chats, runs,
/// repositories, working copies, and the models of a real year, some with names nobody has explained.
@MainActor
enum UsagePageFixture {
    static let names = ["normal", "now", "close", "near", "gone", "early", "old", "missing", "reading", "counting", "empty", "many", "live"] + accounts
    /// More than one account, or one that says more than its week and its five hours. "real" has the numbers of a real day.
    static let accounts = ["key", "two", "five", "stale", "failed", "model", "real", "six", "out", "side", "signedout", "aged", "first"]
    static var clock: Double { ProductionFixture.clock }

    static func state(_ name: String, span: UsageSpan = .fortnight, query: String = "", measure: UsageMeasure = .cost, only: String? = nil) -> UsagePageState { .make(input(name, span: span, query: query, measure: measure, only: only)) }

    /// The colours of the picture's chats.
    static func seat() {
        for (k, kin) in [1, 0, 8, 4, 2, 3, 7, 5].enumerated() { _ = StudioCast.seat("c\(k)", not: Set(StudioKin.all.indices).subtracting([kin])) }
    }

    static func input(_ name: String, span: UsageSpan = .fortnight, query: String = "", measure: UsageMeasure = .cost, only: String? = nil) -> UsagePageState.Input {
        let now = clock, today = UsageScanner.day(of: now)
        var i = UsagePageState.Input()
        i.span = span; i.query = query; i.measure = measure; i.only = only; i.now = now
        i.usage.isScanning = name == "reading"
        if name == "empty" { return i }
        // The limits: the week ends tonight at 9:30, the five hours at 5:10.
        let reset = Calendar.current.date(bySettingHour: 21, minute: 30, second: 0, of: Date(timeIntervalSince1970: now))!.timeIntervalSince1970
        i.accounts = rows(name, now: now, reset: reset, five: now + 5400)
        if name == "reading" { return i }

        // The costs: the two weeks of the picture, and a year before them.
        let recent: [Double] = [188, 205, 22, 41, 240, 276, 268, 231, 264, 50, 66, 281, 330, 198], days = 150
        /// `much`: a cheaper model gives more tokens for a dollar.
        func tally(_ cost: Double, _ much: Double) -> TokenTally {
            let k = cost * much
            return TokenTally(input: Int(k * 9000), output: Int(k * 6000), cacheWrite: Int(k * 40_000), cacheRead: Int(k * 900_000), cost: cost)
        }
        // Each tool's models, with their parts of it. Opus and Luna are used in two tools.
        typealias Mix = [(model: String, part: Double, much: Double)]
        func mix(_ main: Mix, _ more: [String]) -> Mix {
            guard name == "many" else { return main }
            let sum = Double(more.count * (more.count + 1)) / 2
            return main.map { ($0.model, $0.part * 0.88, $0.much) } + more.enumerated().map { ($0.element, 0.12 * Double(more.count - $0.offset) / sum, 1) }
        }
        let claudes = mix([("claude-opus-5-6", 0.52, 1), ("claude-sonnet-5-6", 0.22, 1.5), ("claude-haiku-4-5-20251001", 0.16, 3), ("claude-fable-5-2", 0.10, 0.8)],
                          ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5", "claude-fable-5-1", "claude-opus-5", "claude-sonnet-5", "claude-opus-4-8-thinking-high", "claude-4.6-sonnet-medium-thinking", "default"])
        let codexes = mix([("gpt-6-sol", 0.6, 1.2), ("gpt-6-luna-low", 0.3, 2), ("gpt-5.5", 0.1, 1.2)], ["gpt-6.3-astra", "gpt-5.6-terra-medium", "gpt-5.3-codex-high", "codex-auto-review", "gpt-5.2"])
        let cursors = mix([("composer-2.5", 0.5, 1.5), ("grok-4.7-medium", 0.25, 1.5), ("claude-opus-5-6", 0.15, 1), ("gpt-6-luna-low", 0.07, 2), ("kimi-k3-high", 0.03, 2)],
                          ["composer-2.5-fast", "cursor-grok-4.6-high-fast", "gemini-3.1-pro-preview", "grok-4.7-xhigh-fast", "claude-4.5-haiku-thinking", "composer-1.5", "some-new-model-nobody-named-yet"])
        // Claude Code's models together.
        let both = claudes.reduce(0) { $0 + $1.part * $1.much }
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
            for (k, m) in claudes.enumerated() { add(day, k == 0 ? "claude-vscode" : "cli", m.model, claude * m.part, m.much) }
            for m in cursors { add(day, "cursor", m.model, cursor * m.part, m.much) }
            for m in codexes { add(day, "codex", m.model, (back == 0 ? 20 : cost * 84 / 1222) * m.part, m.much) }
            // What each account's own folder cost.
            let parts: [String: Double] = ["claude": claude, "codex": back == 0 ? 20.0 : cost * 84 / 1222, "cursor": cursor, "claude-work": claude * 0.2, "claude-research": claude * 0.1, "codex-client": cost * 0.05]
            for (account, part) in parts { i.usage.accountCost[account, default: [:]][day] = part }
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
        let chats: [(String, Double)] = name == "now" || name == "live" ? [("Booking payment fix", 120), ("Parcel search", 58), ("Meter reading export", 20)]
            : name == "many" ? (0..<55).map { ("A chat with a rather long name about the visitor list, number \($0)", 3) }
            : [("Booking payment fix", 52), ("Visitor list redesign", 44), ("Meter reading export", 26), ("Guest pass sharing", 23), ("Faster home screen", 21), ("Parcel search", 14), ("Dark mode icons", 6), ("Push message wording", 3)]
        // Codex's 20 of today are a chat or two of its own; the others are Claude Code's.
        let codexOnes = name == "many" ? Set(49..<55) : name == "now" || name == "live" ? [2] : [5, 6]
        func perDollar(_ isCodex: Bool) -> Double {
            let t = i.usage.rows.filter { $0.day == today && (isCodex ? $0.source == "codex" : ["cli", "claude-vscode"].contains($0.source)) }.reduce(into: TokenTally()) { $0.add($1.tally) }
            return Double(t.total) / max(t.cost, 1)
        }
        let much = perDollar(false), codexMuch = perDollar(true)
        for (k, chat) in chats.enumerated() {
            let isCodex = codexOnes.contains(k)
            i.usage.chats["c\(k)"] = ChatUse(cost: [today: chat.1], tokens: [today: Int(chat.1 * (isCodex ? codexMuch : much))], kind: isCodex ? "codex" : nil); i.names["c\(k)"] = chat.0
        }
        if name == "live" { let t = tally(0.02, 1); i.usage.chats["c0"]?.cost[today]? += t.cost; i.usage.chats["c0"]?.tokens[today]? += t.total }
        // What those chats and some scripts started by themselves.
        let runs: [(String, Double)] = name == "now" || name == "live" ? [] : name == "many" ? (0..<28).map { ("Check part \($0) of the long list", 1) } : [("Look for the payment rules", 3), ("Run the meter tests", 3), ("Read the pass screens", 2), ("Check the icons", 1)]
        for (k, run) in runs.enumerated() {
            i.usage.chats["run\(k)"] = ChatUse(cost: [today: run.1], tokens: [today: Int(run.1 * much)]); i.names["run\(k)"] = run.0; i.runs.insert("run\(k)")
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

        switch name {
        case "missing": i.usage.cursor = .unavailable("Cursor is signed out.")
        case "counting": i.usage.isScanning = true
        // Cursor as it is on a Mac where its sign-in can't be read: nothing of it in the last weeks.
        case "real":
            i.usage.cursor = .unavailable(CursorUsageSource.sealedReason); i.usage.cursorNewest = Calendar.current.nextDate(after: Date(timeIntervalSince1970: now), matching: DateComponents(month: 11, day: 30, hour: 13, minute: 44), matchingPolicy: .nextTime, direction: .backward)!.timeIntervalSince1970
            i.usage.rows.removeAll { $0.source == "cursor" }; i.usage.accountCost["cursor"] = nil
            i.usage.byDay = [:]
            for row in i.usage.rows { i.usage.byDay[row.day, default: TokenTally()].add(row.tally) }
        default: break
        }
        return i
    }

    /// Made-up accounts, as the store would hand them out.
    static func rows(_ name: String, now: Double, reset: Double, five: Double) -> [AccountRow] {
        let day = 86_400.0, cal = Calendar.current
        func week(_ used: Double, _ resets: Double) -> AccountWindow { AccountWindow(id: "week", label: "Week", kind: .weekly, used: used, resetsAt: resets, minutes: 10_080) }
        func hours(_ used: Double, _ resets: Double) -> AccountWindow { AccountWindow(id: "session", label: "5-hour", kind: .session, used: used, resetsAt: resets, minutes: 300) }
        func model(_ name: String, _ used: Double, _ resets: Double) -> AccountWindow { AccountWindow(id: "model-" + name, label: name + " week", kind: .model, used: used, resetsAt: resets, minutes: 10_080) }
        /// The next time it is this weekday, or this day of a month, at this hour.
        func next(_ hour: Int, _ minute: Int, weekday: Int? = nil, day: Int? = nil) -> Double { cal.nextDate(after: Date(timeIntervalSince1970: now + (weekday ?? day == nil ? 0 : 86_400)), matching: DateComponents(day: day, hour: hour, minute: minute, weekday: weekday), matchingPolicy: .nextTime)!.timeIntervalSince1970 }
        func months(_ total: Double, _ auto: Double, _ api: Double, _ resets: Double? = nil) -> [AccountWindow] {
            [("total", "Overall", total), ("auto", "Cursor models", auto), ("api", "Other models", api)].map { AccountWindow(id: $0.0, label: $0.1, kind: .monthly, used: $0.2, resetsAt: resets ?? now + 16 * day, minutes: 43_200) }
        }
        func read(_ ago: Double, _ plan: String?, _ windows: [AccountWindow], _ failure: LimitFailure? = nil) -> AccountReading { AccountReading(windows: windows, at: now - ago, plan: plan, failure: failure, triedAt: now - 60) }
        func other(_ id: String, _ tool: AccountTool, _ name: String) -> AIAccount { AIAccount(id: id, tool: tool, name: name, folder: "/made-up/" + id) }
        let main = AIAccount.standard(.claude), codex = AIAccount.standard(.codex), cursor = AIAccount.standard(.cursor)
        let work = other("claude-work", .claude, "Work"), research = other("claude-research", .claude, "Research"), client = other("codex-client", .codex, "Client project")
        let own = read(40, "max", [hours(42, five), week(86, reset), model("Fable", name == "model" ? 92 : 31, reset)]), plus = read(70, "plus", [hours(16, now + 3 * 3600), week(2, now + 6.4 * day)])
        let noKey = AccountReading.failed(.noKey, at: now, before: nil), team = read(80, "team", [hours(4, now + 4 * 3600), week(38, now + 2.2 * day), model("Fable", 12, now + 2.2 * day)])
        let business = read(20, "business", [week(100, now + 1.3 * day), hours(64, now + 2 * 3600)]), pro = read(90, "pro", months(72, 35, 91))
        let all: [(AIAccount, AccountReading?)] = switch name {
        case "close": [(main, read(40, "max", [hours(71, five), week(92, reset)]))]
        case "near": [(main, read(40, "max", [hours(88, five), week(96, reset)]))]
        case "gone": [(main, read(40, "max", [hours(100, five), week(100, reset)]))]
        case "early": [(main, read(40, "max", [hours(6, five), week(2, now + 7 * day - 7200)]))]
        case "old": [(main, read(3 * 3600, "max", [hours(42, five), week(86, reset)]))]
        case "missing": [(main, .failed(.noAnswer, at: now, before: nil))]
        case "reading": [(main, nil)]
        case "key", "model": [(main, own), (cursor, noKey)]
        case "two": [(main, own), (codex, plus), (cursor, noKey)]
        case "five": [(main, own), (work, team), (codex, plus), (client, business), (cursor, pro)]
        case "six": [(main, own), (work, team), (research, read(30, "pro", [hours(71, now + 1800), week(77, now + 1.4 * day)])), (codex, plus), (client, read(20, "business", [week(52, now + 2.6 * day), hours(64, now + 2 * 3600)])), (cursor, pro)]
        case "stale": [(main, own), (work, read(2 * 3600, "pro", [week(61, now + 1.2 * day), hours(20, now + 600)], .signedOut)), (codex, read(4 * 3600, "plus", [week(44, now + 3 * day)], .offline))]
        // The real day: of Cursor's month next to nothing is used, and each of its limits still has its bar.
        case "real":
            [(main, read(40, "max", [week(12, next(21, 30, weekday: 4)), model("Fable", 2, next(21, 30, weekday: 4))])), (codex, read(70, "plus", [hours(16, next(23, 49)), week(2, next(18, 49, weekday: 6))])), (cursor, read(90, nil, months(0.014, 0.005, 0.07, next(18, 34, day: 1))))]
        case "out": [(main, read(40, "max", [hours(12, five), week(31, now + 2.6 * day)])), (codex, read(70, "plus", [hours(58, now + 3 * 3600), week(74, now + 3.1 * day)])), (cursor, read(90, "pro", months(18, 9, 31)))]
        // The longest limits all last, and one beside them is nearly used up.
        case "side": [(main, read(40, "max", [hours(12, five), week(31, now + 2.6 * day)])), (codex, read(70, "plus", [hours(16, now + 3 * 3600), week(2, now + 6.4 * day)])), (cursor, read(90, "pro", months(18, 9, 91)))]
        // Codex had numbers, and they are over.
        case "signedout": [(main, own), (work, .failed(.signedOut, at: now, before: nil)), (codex, read(30 * 3600, "plus", [hours(40, now - 20 * 3600)], .signedOut)), (cursor, pro)]
        case "aged": [(main, own), (codex, read(3 * 3600, "plus", [week(44, now + 3 * day), hours(20, now + 600)])), (cursor, pro)]
        // An account that was just added.
        case "first": [(main, own), (work, nil), (codex, plus)]
        case "failed": [(main, own), (work, .failed(.signedOut, at: now, before: nil)), (codex, .failed(.offline, at: now, before: nil)), (client, nil), (cursor, .failed(.badKey, at: now, before: nil))]
        default: [(main, read(40, "max", [hours(42, five), week(86, reset)]))]
        }
        return AccountRows.make(AccountMatch.groups(all.map(\.0), Dictionary(uniqueKeysWithValues: all.compactMap { a, r in r.map { (a.id, $0) } })), now: now)
    }
}
