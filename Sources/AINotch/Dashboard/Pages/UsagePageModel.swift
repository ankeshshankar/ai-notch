import Foundation
import NotchCore

// What the Usage page says, from plain values: whether the weekly limit lasts, the cost or the tokens of a day, a week, a
// month and a year, today by chat, and the same by repository, by model and by tool. Nothing here reads a file or the network.

/// What the page counts. The switch in the bar picks it, and every number on the page but the limits follows.
enum UsageMeasure: String, CaseIterable, Sendable {
    case cost, tokens
    /// Where the last choice is kept.
    static let key = "dashboard.usage.measure"
    var title: String { self == .cost ? "Cost" : "Tokens" }
    func of(_ t: TokenTally) -> Double { self == .cost ? t.cost : Double(t.total) }
    func of(_ c: ChatUse, on day: String) -> Double { self == .cost ? c.cost[day] ?? 0 : Double(c.tokens[day] ?? 0) }
    /// What is left over and smaller than this is rounding, not use.
    var least: Double { self == .cost ? 0.005 : 1000 }
    /// "$1,420", "2.1B": whole dollars, and tokens in three figures.
    func words(_ v: Double) -> String {
        if self == .cost { return v <= 0 ? "$0" : v < 0.5 ? "under $1" : "$" + Int(v.rounded()).formatted() }
        for (unit, letter) in [(1e9, "B"), (1e6, "M"), (1e3, "K")] where v >= unit * 0.9995 {
            let n = v / unit, tenths = String(format: "%.1f", n)
            return (n >= 99.95 ? Int(n.rounded()).formatted() : tenths.hasSuffix(".0") ? String(tenths.dropLast(2)) : tenths) + letter
        }
        return "\(Int(max(v, 0).rounded()))"
    }
    /// The same where nothing beside it says what it counts.
    func sum(_ v: Double) -> String { self == .cost ? words(v) : words(v) + " tokens" }
}

/// Claude Code's use by repository, and in each by working copy: its main folder and its worktrees (`RepoHome`).
struct UsageRepositories: Equatable, Sendable {
    struct Copy: Equatable, Sendable, Identifiable { var id: String; var name: String; var amount: Double; var help = "" }
    struct Repository: Equatable, Sendable, Identifiable { var id: String; var name: String; var amount: Double; var copies: [Copy] = [] }
    var rows: [Repository] = []
    var hasCopies: Bool { rows.contains { !$0.copies.isEmpty } }

    /// The use from the day `from` to `last`, `homes` saying whose each checkout is. The folder "" is work outside any repository.
    static func read(_ byDay: [String: [String: TokenTally]], homes: [String: String], from day: String, to last: String, in measure: UsageMeasure) -> UsageRepositories {
        var use: [String: [String: Double]] = [:]
        for (key, roots) in byDay where key >= day && key <= last { for (root, tally) in roots { use[homes[root] ?? root, default: [:]][root, default: 0] += measure.of(tally) } }
        return UsageRepositories(rows: use.map { home, roots in
            Repository(id: home, name: home.isEmpty ? "" : RepoName.shown(ActingRepo.name(of: home)), amount: roots.values.reduce(0, +), copies: home.isEmpty ? [] : copies(roots, of: home))
        })
    }

    /// Largest first; a pull request's checkouts are one. Two others that would have one name go by their folders.
    private static func copies(_ roots: [String: Double], of home: String) -> [Copy] {
        func short(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }
        let used = roots.filter { $0.value > 0 }, isReview = { (root: String) in root.hasSuffix("/wt") && root.contains("/reviews/") }
        let named = Dictionary(grouping: used.keys) { RepoHome.copyName(of: $0, in: home) }
        return named.flatMap { name, all -> [Copy] in
            if all.count == 1 { return [Copy(id: all[0], name: name, amount: used[all[0]]!, help: short(all[0]))] }
            if all.allSatisfy(isReview) { return [Copy(id: name, name: name, amount: all.reduce(0) { $0 + used[$1]! }, help: "\(all.count) checkouts the app made for reviews")] }
            return all.map { Copy(id: $0, name: ($0 as NSString).pathComponents.suffix(2).joined(separator: "/"), amount: used[$0]!, help: short($0)) }
        }.sorted { ($0.amount, $1.name) > ($1.amount, $0.name) }
    }

    /// A repository with many copies shows its largest, and the others as one row, so its rows still add up.
    static let most = 6
    static func gathered(_ copies: [Copy], in measure: UsageMeasure) -> [Copy] {
        guard copies.count > most + 1 else { return copies }
        let rest = copies.dropFirst(most), listed = rest.prefix(12).map { "\($0.name), \(measure.words($0.amount))" }
        return copies.prefix(most) + [Copy(id: "rest", name: "\(rest.count) more copies", amount: rest.reduce(0) { $0 + $1.amount },
                                           help: (listed + (rest.count > 12 ? ["and \(rest.count - 12) more"] : [])).joined(separator: "\n"))]
    }
}

/// The lines Claude Code and its subagents added (`EditLines`), and what that count leaves out.
struct UsageLines: Equatable, Sendable {
    /// Nil until the transcripts are read.
    var added: Int?
    static let left = "Not counted: shell commands, files a helper overwrote, other tools."
    static let help = "Lines added by the edits and new files of Claude Code and its helpers. A file written by a shell command, a whole file a helper wrote over an earlier one, and what Cursor, Codex and other tools wrote are not in it, so the real number is higher."

    static func read(_ byDay: [String: [String: LineTally]], from day: String, to last: String) -> UsageLines {
        UsageLines(added: byDay.reduce(0) { sum, d in d.key >= day && d.key <= last ? d.value.values.reduce(sum) { $0 + $1.added } : sum })
    }
}

/// The time the chart shows; the panels under it follow.
enum UsageSpan: String, CaseIterable, Sendable {
    case fortnight = "14d", month = "30d", year = "year"
    var title: String { switch self { case .fortnight: "14 days"; case .month: "30 days"; case .year: "This year" } }
    /// The days its total covers: the two weeks are shown side by side, and the total is the newer one's.
    var words: String { switch self { case .fortnight: "last 7 days"; case .month: "last 30 days"; case .year: "this year" } }
}

/// Where the weekly limit will stand at its reset. The limit is a percentage and the days are known in dollars, so this
/// week's own dollars say what one percent is worth; the pace is a day's dollars an hour, nights and breaks included.
enum UsageForecast: Equatable, Sendable {
    case ends(at: Double, runsOut: Double?, day: String)
    case unclear(String)

    static func make(used: Double, resetsAt: Double?, minutes: Int?, byDay: [String: Double], byHour: [String: TokenTally], now: Double, calendar: Calendar = .current) -> UsageForecast {
        guard let resetsAt else { return .unclear("Claude Code did not say when it starts again, so there is no forecast.") }
        let from = resetsAt - Double(minutes ?? 10_080) * 60
        guard now - from >= 12 * 3600 else { return .unclear("This week has just begun, so it is too early for a forecast.") }
        // The week's dollars; of its first day only the hours after it began.
        let first = UsageScanner.day(of: from), hours = UsageBuckets.hours(of: first, in: byHour).map(\.cost), all = hours.reduce(0, +)
        let begin = calendar.component(.hour, from: Date(timeIntervalSince1970: from))
        let part = all > 0 ? hours.dropFirst(begin).reduce(0, +) / all : Double(24 - begin) / 24
        let week = byDay.reduce(0) { $1.key > first ? $0 + $1.value : $1.key == first ? $0 + $1.value * part : $0 }
        guard used >= 3, week >= 1 else { return .unclear("Too little was used this week for a forecast.") }
        // Until noon a day says little about itself, so the day before is used.
        let start = calendar.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970, sofar = (now - start) / 3600
        let isToday = sofar >= 12, day = isToday ? "today" : "yesterday"
        let spent = byDay[UsageScanner.day(of: isToday ? now : start - 3600)] ?? 0
        guard spent > 0 else { return .unclear("Nothing was used \(day), so there is no pace to go by.") }
        let anHour = spent / (isToday ? sofar : 24) * used / week
        let end = used + anHour * max(0, resetsAt - now) / 3600
        return .ends(at: end, runsOut: end >= 100 && used < 100 ? now + (100 - used) / anHour * 3600 : nil, day: day)
    }
}

struct UsagePageState: Equatable {
    /// What the page is made from.
    struct Input {
        var usage = UsageSnapshot()
        var limits: ToolLimits?
        /// The chats' names, by session id.
        var names: [String: String] = [:]
        /// Nil: read from the usage.
        var repositories: UsageRepositories?
        var span = UsageSpan.fortnight
        var measure = UsageMeasure.cost
        var query = ""
        var now = Date().timeIntervalSince1970
    }

    enum Outlook: Equatable { case fine, close, short, gone, unclear, unknown }
    struct Weekly: Equatable {
        var outlook = Outlook.unknown
        var title = "", detail = ""
        var reset: String?
        var used: Double?
        var expected: Double?
        var expectedWords = ""
        var basis = ""
        var source = DKSource.fresh
        var left: String? { used.map { "\(Int(max(0, 100 - $0.rounded())))% left" } }
    }
    struct FiveHour: Equatable { var used: Double?; var reset: String?; var why = ""; var source = DKSource.fresh }

    struct Bar: Equatable, Identifiable {
        var id: String
        var label: String
        var full: String
        /// Nil: before the first day on record.
        var amount: Double?
        /// 0 the days before, 1 the days counted, 2 the one still going.
        var weight = 1
    }
    struct ChartData: Equatable {
        var total = 0.0
        var compare: String?
        var bars: [Bar] = []
        /// The bar the newer half starts at, with both halves' words.
        var split: Int?
        var before = "", after = ""
    }
    struct Row: Equatable, Identifiable {
        var id: String
        var name: String
        /// Nil: could not be read.
        var amount: Double?
        /// Gathered from many, so it comes last and quieter.
        var rest = false
        var help = ""
    }
    struct More: Equatable {
        struct Line: Equatable, Identifiable { var id: String { name }; var name: String; var cost: Double; var tokens: Int }
        /// Today, seven days, thirty days, and at the end all time.
        var spans: [Line] = []
        /// Today's tokens by hour, up to this one.
        var hours: [Int] = []
        var since: String?
    }

    var weekly = Weekly()
    var fiveHour = FiveHour()
    /// The use: read, or still being read.
    var source = DKSource.reading
    var isEmpty = false
    var isCounting = false
    var withoutCursor = false
    var chart = ChartData()
    var today = 0.0
    var chats: [Row] = []
    var repositories = UsageRepositories()
    var repositoryTotal = 0.0
    /// The tools inside `repositoryTotal`, in words when it is more than Claude Code.
    var repositoryTools = ["Claude Code"]
    /// What the chart's total has besides, by tool.
    var outside: [Row] = []
    var repositoryHelp: String {
        let rest = outside.map { "\($0.name) \($0.amount.map(measure.words) ?? "not read")" }.joined(separator: ", ")
        return "Inside: \(repositoryTools.joined(separator: ", ")). A repository's working copies add up to it. "
            + (rest.isEmpty ? "" : "Not in it, because these tools do not say where they worked: \(rest).")
    }
    /// The words beside "By repository", longest first: the page takes the first that fits. When the sum is not all that was used,
    /// they say whose part it is, as both sums stand on the page.
    var repositoryNotes: [String] {
        guard measure.words(repositoryTotal) != measure.words(chart.total) else { return [span.words] }
        let first = "Claude Code", more = repositoryTools.count - 1
        guard more > 0 else { return ["\(first), \(span.words)", first] }
        let short = "\(first) and \(more) more", names = repositoryTools.map { $0 == "Deleted chats" ? "deleted chats" : $0 }.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
        return (more > 2 ? [] : ["\(names), \(span.words)", names]) + ["\(short), \(span.words)", short, "\(repositoryTools.count) tools"]
    }
    var repositoryNote: String {
        repositoryTools == ["Claude Code"] ? "Claude Code only" + (repositories.hasCopies ? ". Includes working copies" : "") : repositoryTools.count > 3 ? "Claude Code and \(repositoryTools.count - 1) other tools" : "Only " + repositoryTools.map { $0 == "Deleted chats" ? "deleted chats" : $0 }.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
    }
    var tools: [Row] = []
    var models: [Row] = []
    var lines = UsageLines()
    var more = More()
    /// All of it since the record began, in the measure shown.
    var ever: Double? { more.spans.last.map { measure == .cost ? $0.cost : Double($0.tokens) } }
    var span = UsageSpan.fortnight
    var measure = UsageMeasure.cost
    var query = ""

    // MARK: Words

    /// "tonight at 9:30 PM", "tomorrow at 9:30 AM", "Thursday at 9:30 AM".
    static func when(_ t: Double, now: Double, calendar: Calendar = .current) -> String {
        let d = Date(timeIntervalSince1970: t), n = Date(timeIntervalSince1970: now), clock = ClockTime.at(t, calendar: calendar)
        if calendar.isDate(d, inSameDayAs: n) { return (calendar.component(.hour, from: d) >= 17 ? "tonight at " : "today at ") + clock }
        if let next = calendar.date(byAdding: .day, value: 1, to: n), calendar.isDate(d, inSameDayAs: next) { return "tomorrow at " + clock }
        return (t - now < 6 * 86_400 ? d.formatted(.dateTime.weekday(.wide)) : d.formatted(.dateTime.day().month(.wide))) + " at " + clock
    }

    /// The top of the chart: two even steps over the highest bar, with room for its number.
    static func top(_ values: [Double]) -> Double {
        let need = max((values.max() ?? 0) * 1.12, 0.5) / 2, unit = pow(10, floor(log10(need)))
        return 2 * unit * ([1, 2, 2.5, 5, 10].first { $0 * unit >= need } ?? 10)
    }

    // MARK: Making it

    /// Tools that do not say where they worked.
    private static let folderless: Set = ["Codex", "Cursor", "OpenCode", "Qwen Code"]
    /// A limit read longer ago than this makes no forecast.
    static let limitAge = 3600.0

    static func make(_ i: Input, calendar: Calendar = .current) -> UsagePageState {
        var s = UsagePageState()
        let m = i.measure
        s.span = i.span; s.query = i.query; s.measure = m
        let u = i.usage, now = i.now, today = UsageScanner.day(of: now)
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date(timeIntervalSince1970: now)) ?? Date(timeIntervalSince1970: now)
        let back: (Int) -> String = { UsageScanner.day(of: (calendar.date(byAdding: .day, value: -$0, to: noon) ?? noon).timeIntervalSince1970) }
        func tool(_ source: String) -> String {
            if source == "archived" { return "Deleted chats" }
            let name = UsagePanel.sourceName(source).components(separatedBy: " \u{00B7} ")[0]
            return name == "Unknown" ? "Other" : name
        }
        var claude: [String: Double] = [:]
        for r in u.rows where tool(r.source) == "Claude Code" { claude[r.day, default: 0] += r.tally.cost }
        s.weekly = weekly(i, claude: claude, calendar: calendar)
        s.fiveHour = fiveHour(i, calendar: calendar)

        guard !u.byDay.isEmpty else {
            s.source = u.isScanning ? .reading : .fresh; s.isEmpty = !u.isScanning
            return s
        }
        s.source = .fresh; s.isCounting = u.isScanning
        if case .unavailable = u.cursor { s.withoutCursor = true }
        let firstDay = u.earliestDay ?? today
        let amount: (String) -> Double? = { $0 < firstDay ? nil : u.byDay[$0].map(m.of) ?? 0 }
        let sum: (ClosedRange<String>) -> Double = { days in u.byDay.reduce(0) { days.contains($1.key) ? $0 + m.of($1.value) : $0 } }
        let from: String
        let date: (String) -> Date = { UsageScanner.date(of: $0) ?? noon }

        // The chart, its total, and the days before it when all of them are on record.
        switch i.span {
        case .fortnight, .month:
            let n = i.span == .month ? 30 : 7, shown = i.span == .month ? 30 : 14
            from = back(n - 1)
            s.chart.bars = (0..<shown).reversed().map { b in
                let day = back(b), d = date(day)
                let label = b == 0 ? "Today" : i.span == .month ? (b % 5 == 0 ? d.formatted(.dateTime.day().month(.abbreviated)) : "") : d.formatted(.dateTime.weekday(.abbreviated))
                return Bar(id: day, label: label, full: b == 0 ? "Today" : d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)), amount: amount(day), weight: b == 0 ? 2 : b < n ? 1 : 0)
            }
            s.chart.total = sum(from...today)
            let before = sum(back(2 * n - 1)...back(n)), known = firstDay <= back(2 * n - 1)
            if known {
                let more = s.chart.total.rounded() - before.rounded()
                s.chart.compare = more == 0 ? "The same as the \(n) days before" : "\(m.words(abs(more))) \(more > 0 ? "more" : "less") than the \(n) days before"
            } else { s.chart.compare = "On record since \(date(firstDay).formatted(.dateTime.day().month(.wide)))" }
            if i.span == .fortnight {
                s.chart.split = 7
                s.chart.before = known ? "7 days before, \(m.sum(before))" : "7 days before"
                s.chart.after = "Last 7 days, \(m.sum(s.chart.total))"
            }
        case .year:
            let year = String(today.prefix(4)), month = Int(today.dropFirst(5).prefix(2)) ?? 1
            from = year + "-01-01"
            let start = firstDay > from ? Int(firstDay.dropFirst(5).prefix(2)) ?? 1 : 1
            s.chart.bars = (min(start, month)...month).map { m in
                let key = String(format: "%@-%02d", year, m), d = date(key + "-01")
                return Bar(id: key, label: d.formatted(.dateTime.month(.abbreviated)), full: d.formatted(.dateTime.month(.wide)) + (m == month ? " so far" : ""), amount: sum((key + "-01")...(key + "-31")), weight: m == month ? 2 : 1)
            }
            s.chart.total = sum(from...today)
            if firstDay > from { s.chart.compare = "On record since \(date(firstDay).formatted(.dateTime.day().month(.wide)))" }
        }

        let matches: (String) -> Bool = { i.query.isEmpty || $0.localizedCaseInsensitiveContains(i.query) }

        // Tools. All of them add up to the chart's total.
        var tools: [String: Double] = [:], todays: [String: Double] = [:]
        for r in u.rows where r.day >= from && r.day <= today { tools[tool(r.source), default: 0] += m.of(r.tally); if r.day == today { todays[tool(r.source), default: 0] += m.of(r.tally) } }
        s.tools = tools.filter { $0.value > 0 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { Row(id: $0.key, name: $0.key, amount: $0.value, help: $0.key == "Deleted chats" ? "Chats whose files are gone. Their totals are kept, not which tool they came from." : "") }
        if case .unavailable(let why) = u.cursor {
            s.tools.removeAll { $0.id == "Cursor" }; s.tools.append(Row(id: "Cursor", name: "Cursor", amount: nil, help: why))
        } else if u.cursor == .partial, let k = s.tools.firstIndex(where: { $0.id == "Cursor" }) { s.tools[k].help = "Some of Cursor's history could not be read, so this may be low." }

        // Models. They add up to the same total.
        var models: [String: Double] = [:]
        for r in u.rows where r.day >= from && r.day <= today { models[r.source == "archived" ? "Deleted chats" : modelName(r.model), default: 0] += m.of(r.tally) }
        s.models = models.filter { $0.value > 0 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { Row(id: $0.key, name: $0.key, amount: $0.value, help: $0.key == "Deleted chats" ? "Chats whose files are gone. Their totals are kept, not which model it was." : "") }

        s.lines = UsageLines.read(u.lines, from: from, to: today)

        // Repositories: Claude Code, and any other tool that writes its chats into Claude's own files. What they used
        // without a folder on record gets a row of its own, so they add up.
        var repos = i.repositories ?? UsageRepositories.read(u.repoCost, homes: u.repoHomes, from: from, to: today, in: m)
        let inside = tools.filter { !folderless.contains($0.key) && $0.value > 0 }, claudeUse = inside.values.reduce(0, +)
        s.repositoryTools = ["Claude Code"] + inside.keys.filter { $0 != "Claude Code" }.sorted { ($0 == "Deleted chats" ? 1 : 0, $0) < ($1 == "Deleted chats" ? 1 : 0, $1) }
        let loose = repos.rows.filter { $0.id.isEmpty }.reduce(0) { $0 + $1.amount } + max(0, claudeUse - repos.rows.reduce(0) { $0 + $1.amount })
        repos.rows = repos.rows.filter { !$0.id.isEmpty && $0.amount > 0 }.sorted { ($0.amount, $1.name) > ($1.amount, $0.name) }
        if loose >= m.least { repos.rows.append(.init(id: "", name: "No repository known", amount: loose)) }
        s.repositoryTotal = repos.rows.reduce(0) { $0 + $1.amount }
        // Its own spelling finds it too: "mobile-app" for "Mobile app".
        let words = RepoName.words(i.query)
        repos.rows = repos.rows.compactMap { r in
            var r = r
            let isIt = matches(r.name) || words.allSatisfy(r.name.lowercased().contains)
            guard isIt || r.copies.contains(where: { matches($0.name) }) else { return nil }
            if isIt { r.copies = UsageRepositories.gathered(r.copies, in: m) }
            return r
        }
        s.repositories = repos
        s.outside = s.tools.filter { folderless.contains($0.id) }

        // Today by chat: what each used today, whenever it began. What no chat is known for is in lines of its own, and
        // all of them add up to today.
        s.today = u.byDay[today].map(m.of) ?? 0
        let chats = u.chats(on: today).map { (id: $0.key, amount: m.of($0.value, on: today), kind: $0.value.kind) }.filter { $0.amount > 0 }.sorted { ($0.amount, $1.id) > ($1.amount, $0.id) }
        s.chats = chats.map { Row(id: $0.id, name: i.names[$0.id] ?? "\($0.kind == "codex" ? "Codex chat" : $0.kind == "qwen" ? "Qwen Code chat" : "Chat") without a name", amount: $0.amount) }.filter { matches($0.name) }
        let apart = ["Cursor", "OpenCode"].compactMap { name in todays[name].flatMap { $0 > 0 ? (name, $0) : nil } }
        let deleted = s.today - chats.reduce(0) { $0 + $1.amount } - apart.reduce(0) { $0 + $1.1 }
        if i.query.isEmpty {
            if deleted >= m.least { s.chats.append(Row(id: "deleted", name: "Deleted chats", amount: deleted, rest: true, help: "Chats used today whose files are gone. Their sum is kept, not which chat it was.")) }
            s.chats += apart.map { Row(id: $0.0, name: "\($0.0), all chats", amount: $0.1, rest: true, help: "\($0.0) does not say which chat its use belongs to.") }
        }

        // The rest of what the earlier page had.
        func line(_ name: String, _ first: String) -> More.Line { let t = u.byDay.reduce(into: TokenTally()) { if $1.key >= first && $1.key <= today { $0.add($1.value) } }; return .init(name: name, cost: t.cost, tokens: t.total) }
        s.more.spans = [line("Today", today), line("Last 7 days", back(6)), line("Last 30 days", back(29)), line("All time", "")]
        s.more.since = date(firstDay).formatted(.dateTime.day().month(.wide).year())
        s.more.hours = Array(UsageBuckets.hours(of: today, in: u.byHour).map(\.total).prefix(calendar.component(.hour, from: Date(timeIntervalSince1970: now)) + 1))
        return s
    }

    private static func weekly(_ i: Input, claude: [String: Double], calendar: Calendar) -> Weekly {
        var w = Weekly()
        guard let limits = i.limits, let window = limits.weekly else {
            w.title = "The weekly limit is not known"; w.detail = "Claude Code has not reported it yet. It comes with its next reply."
            return w
        }
        if let r = window.resetsAt, r <= i.now {
            w.title = "A new week has begun"; w.detail = "The limit started again \(when(r, now: i.now, calendar: calendar)). The new number comes with Claude Code's next reply."
            return w
        }
        let used = window.usedPercent, shown = "\(Int(used.rounded()))% of the weekly Claude limit is used."
        w.used = used
        w.reset = window.resetsAt.map { "Resets \(when($0, now: i.now, calendar: calendar))" }
        if i.now - limits.at > limitAge { w.source = .old(at: limits.at) }
        if used.rounded() >= 100 {
            w.outlook = .gone; w.title = "The weekly limit is used up"
            w.detail = window.resetsAt.map { "Claude works again \(when($0, now: i.now, calendar: calendar))." } ?? "Claude Code did not say when it starts again."
            return w
        }
        w.outlook = .unclear; w.title = "\(Int(used.rounded()))% of the weekly limit is used"
        guard w.source.isFresh else { w.detail = "The number is too old for a forecast."; return w }
        switch UsageForecast.make(used: used, resetsAt: window.resetsAt, minutes: window.minutes, byDay: claude, byHour: i.usage.byHour, now: i.now, calendar: calendar) {
        case .unclear(let why): w.detail = why
        case .ends(let end, let out, let day):
            let e = Int(end.rounded()), pace = "At \(day)'s pace"
            w.expected = end
            w.basis = "The pace is what Claude Code cost \(day), spread over the \(day == "today" ? "hours since midnight" : "whole day"). This week's cost says how much of the limit that is. Claude used outside Claude Code is not seen until the limit is read again."
            if let r = window.resetsAt {
                let d = Date(timeIntervalSince1970: r)
                w.expectedWords = "Expected by \(r - i.now < 86_400 ? ClockTime.at(r, calendar: calendar) : d.formatted(.dateTime.weekday(.wide))), \(e >= 100 ? "all of it" : "\(e)%")"
            }
            if e >= 100 {
                w.outlook = .short; w.title = "The limit may run out before the reset"
                w.detail = "\(shown) \(pace) it runs out \(runsOut(out ?? window.resetsAt ?? i.now, now: i.now, calendar: calendar))."
            } else {
                w.outlook = e >= 95 ? .close : .fine
                w.title = e >= 95 ? "It will be close" : "You should make it to the reset"
                w.detail = "\(shown) \(pace) it ends at about \(e)%."
            }
        }
        return w
    }

    /// Roughly when: more than a day away, an hour would promise too much.
    private static func runsOut(_ t: Double, now: Double, calendar: Calendar) -> String {
        let d = Date(timeIntervalSince1970: t), clock = "at about " + ClockTime.at(t, calendar: calendar)
        if t - now > 86_400 { return "on " + d.formatted(.dateTime.weekday(.wide)) }
        return calendar.isDate(d, inSameDayAs: Date(timeIntervalSince1970: now)) ? clock : "tomorrow " + clock
    }

    private static func fiveHour(_ i: Input, calendar: Calendar) -> FiveHour {
        guard let limits = i.limits, let window = limits.fiveHour else { return FiveHour(why: i.limits == nil ? "Claude Code has not reported it yet." : "Claude Code does not report one now.") }
        if let r = window.resetsAt, r <= i.now { return FiveHour(why: "The last one has ended. A new one begins with your next message.") }
        return FiveHour(used: window.usedPercent, reset: window.resetsAt.map { "Resets at \(ClockTime.at($0, calendar: calendar))" },
                        source: i.now - limits.at > limitAge ? .old(at: limits.at) : .fresh)
    }
}
