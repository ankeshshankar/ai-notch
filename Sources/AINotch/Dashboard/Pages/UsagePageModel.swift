import DashCore
import Foundation
import NotchCore

// What the Usage page says, from plain values: whether the weekly limit lasts, the cost or the tokens of a day, a week, a
// month and a year, today by chat, and the same by repository and by tool with its models. One tool can be shown alone.
// Nothing here reads a file or the network.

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

/// Where a limit will stand at its reset. The limit is a percentage and the days are known in dollars, so the dollars since it
/// began say what one percent is worth; the pace is dollars an hour, nights and breaks included.
enum UsageForecast {
    /// `byDay`: what this account cost on each day. Of the limit's first day only the hours after it began count, by how the
    /// day was spread over its hours (`byHour`, all accounts together).
    static func make(used: Double, resetsAt: Double?, minutes: Double?, byDay: [String: Double], byHour: [String: TokenTally], now: Double, calendar: Calendar = .current) -> LimitPace {
        guard let resetsAt else { return .none(.noReset) }
        let length = (minutes ?? 10_080) * 60, from = resetsAt - length
        guard now - from >= 12 * 3600 else { return .none(.justBegun) }
        guard used >= 3 else { return .none(.little) }
        let first = UsageScanner.day(of: from), hours = UsageBuckets.hours(of: first, in: byHour).map(\.cost), all = hours.reduce(0, +)
        let begin = calendar.component(.hour, from: Date(timeIntervalSince1970: from))
        let part = all > 0 ? hours.dropFirst(begin).reduce(0, +) / all : Double(24 - begin) / 24
        let since = byDay.reduce(0) { $1.key > first ? $0 + $1.value : $1.key == first ? $0 + $1.value * part : $0 }
        guard since >= 1 else { return .none(.elsewhere) }
        let start = calendar.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970, sofar = (now - start) / 3600
        // A month goes by the last seven days: one day says little about the weeks to come. A week goes by today, and until noon,
        // when that says little about itself, by the day before.
        let isLong = length > 8 * 86_400, isToday = sofar >= 12, day = isLong ? "the last 7 days" : isToday ? "today" : "yesterday"
        let oldest = UsageScanner.day(of: start - 6 * 86_400 + 43_200), today = UsageScanner.day(of: now)
        let spent = isLong ? byDay.reduce(0) { $1.key >= oldest && $1.key <= today ? $0 + $1.value : $0 } : byDay[isToday ? today : UsageScanner.day(of: start - 3600)] ?? 0
        guard spent > 0 else { return .none(.idle(isLong ? "in the last 7 days" : day)) }
        let anHour = spent / (isLong ? 144 + sofar : isToday ? sofar : 24) * used / since
        let end = used + anHour * max(0, resetsAt - now) / 3600
        return .ends(at: end, runsOut: end >= 100 && used < 100 ? now + (100 - used) / anHour * 3600 : nil, day: day)
    }
}

struct UsagePageState: Equatable {
    /// What the page is made from.
    struct Input {
        var usage = UsageSnapshot()
        /// What is left of every account: the bars at the top.
        var accounts: [AccountRow] = []
        /// The chats' names, by session id.
        var names: [String: String] = [:]
        /// The chats that other chats and scripts start by themselves: they are one line in the list of today.
        var runs: Set<String> = []
        /// The one tool to show, by its name. Nil: all of them.
        var only: String?
        /// Nil: read from the usage.
        var repositories: UsageRepositories?
        var span = UsageSpan.fortnight
        var measure = UsageMeasure.cost
        var query = ""
        var now = Date().timeIntervalSince1970
    }

    struct Bar: Equatable, Identifiable {
        var id: String
        var label: String
        var full: String
        /// Nil: before the first day on record.
        var amount: Double?
        /// 0 the days before, 1 the days counted, 2 the one still going.
        var weight = 1
        /// What each tool has of it, the largest first. Empty where only one is shown.
        var tools: [Part] = []
        struct Part: Equatable { var name: String; var amount: Double }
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
        /// What stands in the amount's place then.
        var missing = "Could not be read"
        /// Gathered from many, so it comes last and quieter.
        var rest = false
        var help = ""
        /// Quiet words after the name: what its sum leaves out.
        var note = ""
        /// A tool's models, which add up to it.
        var parts: [Row] = []
    }
    struct More: Equatable {
        struct Line: Equatable, Identifiable {
            var id: String { name }
            var name: String, cost: Double, tokens: Int
            /// In the cost's or in both numbers' place, where $0 would be wrong: "no price", "not read".
            var missing = ""
        }
        struct Tool: Equatable, Identifiable { var id: String { name }; var name: String; var spans: [Line] }
        /// Today, seven days, thirty days, and at the end all time: of every tool, or of the one that is shown.
        var spans: [Line] = []
        /// The same for each tool, the largest first. They add up to `spans`. Empty while one is shown.
        var tools: [Tool] = []
        /// What a tool's sums leave out: "Cursor only to 30 Nov".
        var gap: String?
        /// Today's tokens by hour, up to this one, of all tools.
        var hours: [Int] = []
        var since: String?
    }
    /// The one tool shown, day by day: whole weeks up to this one, the first day of a week first.
    struct Past: Equatable {
        struct Day: Equatable, Identifiable {
            var id: String
            /// Nil: not known, as it is before the record, after the last day that was read, or still to come.
            var amount: Double?
            var isAhead = false
        }
        var days: [Day] = []
    }

    /// The bars at the top, a row for each account, and the accounts that have no numbers.
    var limits: [LimitLine] = []
    var without: [AccountRow] = []
    var headline = LimitHeadline()
    /// How its pace was reached.
    var basis = ""
    /// The use: read, or still being read.
    var source = DKSource.reading
    var isEmpty = false
    var isCounting = false
    /// What the total leaves out, or has only a part of: "without Cursor", "Cursor only to 30 Nov".
    var cursorNote: String?
    var chart = ChartData()
    var today = 0.0
    var chats: [Row] = []
    /// Today's automatic runs. With the chats they add up to today.
    var runs: [Row] = []
    var repositories = UsageRepositories()
    var repositoryTotal = 0.0
    /// The tools inside `repositoryTotal`, in words when it is more than Claude Code.
    var repositoryTools = ["Claude Code"]
    /// What the chart's total has besides, by tool.
    var outside: [Row] = []
    var repositoryHelp: String {
        let rest = outside.map { "\($0.name) \($0.amount.map(measure.words) ?? "not read")" }.joined(separator: ", ")
        return "Inside: \(repositoryTools.joined(separator: ", ")). A repository's working copies add up to it. "
            + (rest.isEmpty ? "" : "Not in it, because AI Notch does not read where these tools worked: \(rest).")
    }
    /// The words beside "By repository", longest first: the page takes the first that fits. When the sum is not all that was used,
    /// they say whose part it is, as both sums stand on the page.
    var repositoryNotes: [String] {
        guard measure.words(repositoryTotal) != measure.words(chart.total) else { return [span.words] }
        if only != nil {
            // The sum beside it is this tool's alone; here the others that share its files are inside.
            let more = repositoryTools.dropFirst().map { $0 == Self.deleted ? "deleted chats" : $0 }, much = measure.words(measure == .cost ? repositoryTotal.rounded() - chart.total.rounded() : repositoryTotal - chart.total)
            guard !more.isEmpty else { return [span.words] }
            return ["\(span.words), \(much) of it from \(Self.list(more))", "with \(much) from \(Self.list(more))", "\(much) from \(Self.list(more))", "\(much) from others"]
        }
        let first = "Claude Code", more = repositoryTools.count - 1
        guard more > 0 else { return ["\(first), \(span.words)", first] }
        let short = "\(first) and \(more) more", names = Self.list(repositoryTools.map { $0 == Self.deleted ? "deleted chats" : $0 })
        return (more > 2 ? [] : ["\(names), \(span.words)", names]) + ["\(short), \(span.words)", short, "\(repositoryTools.count) tools"]
    }
    /// The one tool shown, when what it used is not known: "Cursor", "not read since 30 Nov". Then no sum of it is shown: $0 would be wrong.
    var unknown: (tool: String, why: String)? {
        guard only != nil, let row = tools.first, row.amount == nil, row.missing != Self.notUsed else { return nil }
        return (row.name, row.missing.prefix(1).lowercased() + row.missing.dropFirst())
    }
    private static let notUsed = "Not used"
    /// Why there are no repositories for the one tool shown. Another tool that writes into Claude's own files is counted with it.
    var repositoryGap: String? { only.flatMap { $0 == "Claude Code" ? nil : Self.folderless.contains($0) ? "AI Notch does not read which repository \($0) worked in." : "Its repositories are counted together with Claude Code\u{2019}s." } }
    var repositoryNote: String {
        repositoryTools == ["Claude Code"] ? "Claude Code only" + (repositories.hasCopies ? ". Includes working copies" : "") : repositoryTools.count > 3 ? "Claude Code and \(repositoryTools.count - 1) other tools" : "Only " + Self.list(repositoryTools.map { $0 == Self.deleted ? "deleted chats" : $0 })
    }
    private static func list(_ names: [String]) -> String { names.formatted(.list(type: .and).locale(Locale(identifier: "en_GB"))) }
    /// The tools, the largest first, each with its models. All of them add up to the chart's total.
    var tools: [Row] = []
    /// Every model, each in the tool it was used in: the same one in two tools is two rows.
    var models: [Row] { tools.flatMap(\.parts) }
    /// The tools that can be shown alone, in one order; empty where there is only one. And the one that is.
    var choices: [String] = []
    var only: String?
    /// Nil where the one tool shown has none that are counted: they are Claude Code's.
    var lines: UsageLines? = UsageLines()
    var more = More()
    /// Where there are no repositories to show: each day of the one tool, and what its tokens were.
    var past = Past()
    var kinds: [Row] = []
    /// All of it since the record began, or all of the one tool's, in the measure shown.
    var ever: Double? { more.spans.last.map { measure == .cost ? $0.cost : Double($0.tokens) } }
    var span = UsageSpan.fortnight
    var measure = UsageMeasure.cost
    var query = ""

    /// The top of the chart: two even steps over the highest bar, with room for its number.
    static func top(_ values: [Double]) -> Double {
        let need = max((values.max() ?? 0) * 1.12, 0.5) / 2, unit = pow(10, floor(log10(need)))
        return 2 * unit * ([1, 2, 2.5, 5, 10].first { $0 * unit >= need } ?? 10)
    }

    // MARK: Making it

    /// Tools whose files are not read for where they worked. Codex writes it in its own.
    private static let folderless: Set = ["Codex", "Cursor", "OpenCode", "Qwen Code"]
    /// Whose chats they are, by the ledger's word for it. What other tools write into Claude's own files is Claude Code's.
    private static func tool(ofChat kind: String?) -> String { kind == "codex" ? "Codex" : kind == "qwen" ? "Qwen Code" : "Claude Code" }
    private static let deleted = "Deleted chats"

    static func make(_ i: Input, calendar: Calendar = .current) -> UsagePageState {
        var s = UsagePageState()
        let m = i.measure
        s.span = i.span; s.query = i.query; s.measure = m; s.only = i.only
        let u = i.usage, now = i.now, today = UsageScanner.day(of: now)
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date(timeIntervalSince1970: now)) ?? Date(timeIntervalSince1970: now)
        let back: (Int) -> String = { UsageScanner.day(of: (calendar.date(byAdding: .day, value: -$0, to: noon) ?? noon).timeIntervalSince1970) }
        var known: [String: String] = ["archived": deleted]
        func tool(_ source: String) -> String {
            if let name = known[source] { return name }
            let full = UsagePanel.sourceName(source).components(separatedBy: " \u{00B7} ")[0], name = full == "Unknown" ? "Other" : full
            known[source] = name
            return name
        }
        s.limits = LimitLines.make(i.accounts).map { var line = $0; line.pace = pace(line, u, now: now, calendar: calendar); return line }
        s.without = LimitLines.without(i.accounts)
        s.headline = LimitHeadline.make(s.limits, without: s.without, now: now, calendar: calendar)
        s.basis = s.limits.first { $0.id == s.headline.account }.map(basis) ?? ""

        guard !u.byDay.isEmpty else {
            s.source = u.isScanning ? .reading : .fresh; s.isEmpty = !u.isScanning
            return s
        }
        s.source = .fresh; s.isCounting = u.isScanning
        let firstDay = u.earliestDay ?? today
        let from = switch i.span { case .fortnight: back(6); case .month: back(29); case .year: String(today.prefix(4)) + "-01-01" }
        // In one walk over the record: each day by tool, each tool's sums for the card, and its models in the time shown.
        struct Use { var all = TokenTally(), free = 0 }
        let begins = [today, back(6), back(29), ""]
        var ofDay: [String: [String: Double]] = [:], sums: [String: [Use]] = [:], ofModel: [String: [String: Use]] = [:]
        for r in u.rows where r.day <= today {
            let name = tool(r.source), free = r.tally.cost > 0 ? 0 : r.tally.total
            ofDay[r.day, default: [:]][name, default: 0] += m.of(r.tally)
            for (k, begin) in begins.enumerated() where r.day >= begin { sums[name, default: Array(repeating: Use(), count: begins.count)][k].all.add(r.tally) }
            guard r.day >= from else { continue }
            ofModel[name, default: [:]][r.model, default: Use()].all.add(r.tally)
            if free > 0 { ofModel[name]?[r.model]?.free += free }
        }
        let used = i.only.map { only in ofDay.compactMapValues { $0[only] } } ?? u.byDay.mapValues(m.of)
        let amount: (String) -> Double? = { $0 < firstDay ? nil : used[$0] ?? 0 }
        let sum: (ClosedRange<String>) -> Double = { days in used.reduce(0) { days.contains($1.key) ? $0 + $1.value : $0 } }
        func parts(_ all: [String: Double]?) -> [Bar.Part] {
            guard i.only == nil, let all else { return [] }
            return all.filter { $0.value >= m.least }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { Bar.Part(name: $0.key, amount: $0.value) }
        }
        let date: (String) -> Date = { UsageScanner.date(of: $0) ?? noon }

        // The chart, its total, and the days before it when all of them are on record.
        switch i.span {
        case .fortnight, .month:
            let n = i.span == .month ? 30 : 7, shown = i.span == .month ? 30 : 14
            s.chart.bars = (0..<shown).reversed().map { b in
                let day = back(b), d = date(day)
                let label = b == 0 ? "Today" : i.span == .month ? (b % 5 == 0 ? d.formatted(.dateTime.day().month(.abbreviated)) : "") : d.formatted(.dateTime.weekday(.abbreviated))
                return Bar(id: day, label: label, full: b == 0 ? "Today" : d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)), amount: amount(day), weight: b == 0 ? 2 : b < n ? 1 : 0, tools: parts(ofDay[day]))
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
            let ofMonth = ofDay.reduce(into: [String: [String: Double]]()) { $0[String($1.key.prefix(7)), default: [:]].merge($1.value, uniquingKeysWith: +) }
            let start = firstDay > from ? Int(firstDay.dropFirst(5).prefix(2)) ?? 1 : 1
            s.chart.bars = (min(start, month)...month).map { m in
                let key = String(format: "%@-%02d", year, m), d = date(key + "-01")
                return Bar(id: key, label: d.formatted(.dateTime.month(.abbreviated)), full: d.formatted(.dateTime.month(.wide)) + (m == month ? " so far" : ""), amount: sum((key + "-01")...(key + "-31")), weight: m == month ? 2 : 1, tools: parts(ofMonth[key]))
            }
            s.chart.total = sum(from...today)
            if firstDay > from { s.chart.compare = "On record since \(date(firstDay).formatted(.dateTime.day().month(.wide)))" }
        }

        let matches: (String) -> Bool = { i.query.isEmpty || $0.localizedCaseInsensitiveContains(i.query) }

        // The tools, and the models in each. All of them add up to the chart's total, or to what one tool has of it.
        let tools = ofModel.mapValues { $0.values.reduce(0) { $0 + m.of($1.all) } }
        // In cost: the tokens that no price is known for. They would stand as $0 without a word.
        let free = m == .cost ? ofModel.mapValues { $0.values.reduce(0) { $0 + $1.free } } : [:]
        func noPrice(_ tool: String, _ tokens: Int) -> String {
            let n = UsageMeasure.tokens.sum(Double(tokens))
            return tool == "Cursor" ? "Cursor gave no cost for \(n), or did not charge them." : "No price is known for \(n), so they are in no cost on this page."
        }
        func unpriced(_ tool: String) -> String { tool == "Cursor" ? "No cost from Cursor" : "No price known" }
        func modelRows(_ name: String) -> [Row] {
            guard name != deleted else { return [] }
            var models: [String: (amount: Double, free: Int, ids: [String])] = [:]
            for (id, use) in ofModel[name] ?? [:] {
                let amount = m.of(use.all), free = m == .cost ? use.free : 0
                guard amount > 0 || free > 0 else { continue }
                let model = ModelNames.name(id, isCursor: name == "Cursor"), old = models[model] ?? (0, 0, [])
                models[model] = (old.amount + amount, old.free + free, old.ids + [id])
            }
            return models.sorted { ($0.value.amount, $0.value.free, $1.key) > ($1.value.amount, $1.value.free, $0.key) }.map { model, use in
                Row(id: name + "\n" + model, name: model, amount: use.amount > 0 ? use.amount : nil, missing: unpriced(name),
                    help: (use.free > 0 ? noPrice(name, use.free) + " " : "") + "\(model) in \(name). In its own files: \(use.ids.filter { !$0.isEmpty }.sorted().joined(separator: ", "))", note: use.free > 0 && use.amount > 0 ? Self.notAll : "")
            }
        }
        let first = ["Claude Code", "Codex", "Cursor"], others = tools.filter { $0.value > 0 && !first.contains($0.key) && $0.key != deleted && $0.key != "Other" }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        s.choices = first.filter { (tools[$0] ?? 0) > 0 || $0 == i.only } + others
        if let only = i.only, !s.choices.contains(only) { s.choices.append(only) }
        if s.choices.count < 2, i.only == nil { s.choices = [] }
        s.tools = tools.filter { ($0.value > 0 || (free[$0.key] ?? 0) > 0) && (i.only == nil || $0.key == i.only) }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { name, amount in
            let free = free[name] ?? 0, help = [name == deleted ? "Chats whose files are gone. Their totals are kept, not which tool or model it was." : "", free > 0 ? noPrice(name, free) : ""].filter { !$0.isEmpty }.joined(separator: " ")
            return Row(id: name, name: name, amount: amount > 0 ? amount : nil, missing: unpriced(name), help: help, note: free > 0 && amount > 0 ? Self.notAll : "", parts: modelRows(name))
        }
        // Only a day before this one is worth a word: today's use is always still coming in.
        let unread = u.cursorUnread.flatMap { UsageScanner.day(of: $0) < today ? Self.date($0) : nil }
        let before = s.tools.first { $0.id == "Cursor" }
        if i.only == nil || i.only == "Cursor", var row = cursorRow(u, amount: tools["Cursor"] ?? 0, unread: unread), before == nil || row.missing != notUsed {
            row.parts = modelRows("Cursor")
            if let before { row.note = before.note; row.help = [row.help, before.help].filter { !$0.isEmpty }.joined(separator: " ") }
            s.tools.removeAll { $0.id == "Cursor" }
            if let k = s.tools.firstIndex(where: { ($0.amount ?? 0) < (row.amount ?? 0) }) { s.tools.insert(row, at: k) } else { s.tools.append(row) }
        }
        // While Cursor is only out of reach for a moment, what was read a minute ago stands without a remark.
        if i.only != nil, i.only != "Cursor" { s.cursorNote = nil }
        else if case .unavailable = u.cursor, (tools["Cursor"] ?? 0) <= 0 { s.cursorNote = "without Cursor" }
        else if let unread { s.cursorNote = "Cursor not complete since \(unread)" }
        else if case .unavailable(let why) = u.cursor, CursorUsageSource.isForGood(why) { s.cursorNote = u.cursorNewest.map { "Cursor only to \(Self.date($0))" } }

        // Two sums are only compared when the same tools are in both: what is not read of Cursor would look like a saving.
        if s.cursorNote != nil, i.span != .year, s.chart.compare != nil {
            let first = back(i.span == .month ? 59 : 13)
            if ofDay.contains(where: { $0.key >= first && $0.key <= today && ($0.value["Cursor"] ?? 0) > 0 }), firstDay <= first { s.chart.compare = nil }
        }

        s.lines = i.only == nil || i.only == "Claude Code" ? UsageLines.read(u.lines, from: from, to: today) : nil

        // Repositories: Claude Code, and any other tool that writes its chats into Claude's own files. What they used
        // without a folder on record gets a row of its own, so they add up.
        var repos = i.repositories ?? UsageRepositories.read(u.repoCost, homes: u.repoHomes, from: from, to: today, in: m)
        let inside = tools.filter { !folderless.contains($0.key) && $0.value > 0 }, claudeUse = inside.values.reduce(0, +)
        s.repositoryTools = ["Claude Code"] + inside.keys.filter { $0 != "Claude Code" }.sorted { ($0 == deleted ? 1 : 0, $0) < ($1 == deleted ? 1 : 0, $1) }
        let loose = repos.rows.filter { $0.id.isEmpty }.reduce(0) { $0 + $1.amount } + max(0, claudeUse - repos.rows.reduce(0) { $0 + $1.amount })
        repos.rows = repos.rows.filter { !$0.id.isEmpty && $0.amount > 0 }.sorted { ($0.amount, $1.name) > ($1.amount, $0.name) }
        if loose >= m.least { repos.rows.append(.init(id: "", name: "No repository known", amount: loose)) }
        s.repositoryTotal = repos.rows.reduce(0) { $0 + $1.amount }
        // Its own spelling finds it too: "mobile-app" for "Mobile app".
        let words = RepoName.words(i.query)
        repos.rows = repos.rows.compactMap { r in
            var r = r
            if matches(r.name) || words.allSatisfy(r.name.lowercased().contains) { return r }
            r.copies = r.copies.filter { matches($0.name) }
            return r.copies.isEmpty ? nil : r
        }
        s.repositories = repos
        s.outside = s.tools.filter { folderless.contains($0.id) }
        if s.repositoryGap != nil { s.repositories = UsageRepositories(); s.repositoryTotal = 0 }

        // Today by chat: what each used today, whenever it began. What no chat is known for is in lines of its own, and
        // all of them, with the automatic runs, add up to today.
        s.today = used[today] ?? 0
        let chats = u.chats(on: today).map { (id: $0.key, amount: m.of($0.value, on: today), tool: Self.tool(ofChat: $0.value.kind)) }.filter { $0.amount > 0 && (i.only == nil || $0.tool == i.only) }.sorted { ($0.amount, $1.id) > ($1.amount, $0.id) }
        let named = chats.map { Row(id: $0.id, name: i.names[$0.id] ?? "\($0.tool == "Claude Code" ? "Chat" : $0.tool + " chat") without a name", amount: $0.amount, help: i.only == nil ? $0.tool : "") }
        s.chats = named.filter { !i.runs.contains($0.id) && matches($0.name) }
        s.runs = named.filter { i.runs.contains($0.id) && matches($0.name) }
        // A tool whose chats are not known one by one has one line for all.
        let apart = (["Cursor", "OpenCode"] + [i.only].compactMap { $0 }.filter { !(first + ["OpenCode", "Qwen Code"]).contains($0) }).filter { i.only == nil || $0 == i.only }
            .compactMap { name in ofDay[today]?[name].flatMap { $0 > 0 ? (name, $0) : nil } }
        let gone = s.today - chats.reduce(0) { $0 + $1.amount } - apart.reduce(0) { $0 + $1.1 }
        if i.query.isEmpty {
            if gone >= m.least { s.chats.append(Row(id: "deleted", name: deleted, amount: gone, rest: true, help: "Chats used today whose files are gone. Their sum is kept, not which chat it was.")) }
            s.chats += apart.map { Row(id: $0.0, name: "\($0.0), all chats", amount: $0.1, rest: true, help: "AI Notch does not read which chat \($0.0)\u{2019}s use belongs to.") }
        }

        // The rest of what the earlier page had.
        // Every tool with its sums of each span; the card shows all of them, or the one that is shown.
        let spans = ["Today", "Last 7 days", "Last 30 days", "All time"], unreadSince = s.cursorNote == nil ? nil : u.cursorUnread.map { UsageScanner.day(of: $0) } ?? u.cursorNewest.map { UsageScanner.day(of: $0) } ?? ""
        func lines(_ name: String, _ uses: [Use]) -> [More.Line] {
            zip(spans, uses).enumerated().map { k, one in
                let t = one.1.all, isUnread = name == "Cursor" && t.total == 0 && unreadSince != nil
                return .init(name: one.0, cost: t.cost, tokens: t.total, missing: isUnread ? "not read" : t.total > 0 && t.cost <= 0 ? "no price" : "")
            }
        }
        var every = sums.map { More.Tool(name: $0.key, spans: lines($0.key, $0.value)) }.filter { ($0.spans.last?.tokens ?? 0) > 0 }
        every.sort { (m == .cost ? $0.spans[3].cost : 0, $0.spans[3].tokens, $1.name) > (m == .cost ? $1.spans[3].cost : 0, $1.spans[3].tokens, $0.name) }
        if let only = i.only { s.more.spans = every.first { $0.name == only }?.spans ?? lines(only, Array(repeating: Use(), count: spans.count)) } else {
            s.more.tools = every
            s.more.spans = spans.indices.map { k in every.reduce(into: More.Line(name: spans[k], cost: 0, tokens: 0)) { $0.cost += $1.spans[k].cost; $0.tokens += $1.spans[k].tokens } }
        }
        s.more.gap = s.cursorNote
        if s.repositoryGap != nil, let only = i.only {
            s.past = past(used, from: firstDay, read: only == "Cursor" ? unreadSince : nil, today: today, back: back, calendar: calendar, noon: noon)
            s.kinds = kinds((ofModel[only] ?? [:]).values.reduce(into: TokenTally()) { $0.add($1.all) })
        }
        s.more.since = date(firstDay).formatted(.dateTime.day().month(.wide).year())
        s.more.hours = Array(UsageBuckets.hours(of: today, in: u.byHour).map(\.total).prefix(calendar.component(.hour, from: Date(timeIntervalSince1970: now)) + 1))
        return s
    }

    /// Whole weeks up to this one, a year of them: the page shows as many as it has room for. `read`: the last day that was read.
    private static func past(_ used: [String: Double], from first: String, read: String?, today: String, back: (Int) -> String, calendar: Calendar, noon: Date) -> Past {
        let day = (calendar.component(.weekday, from: noon) - calendar.firstWeekday + 7) % 7, weeks = 53
        return Past(days: (0..<weeks * 7).map { k in
            let ago = (weeks - 1) * 7 + day - k, id = back(ago), amount = used[id]
            return Past.Day(id: id, amount: ago < 0 || id < first || amount == nil && read.map { id > $0 } ?? false ? nil : amount ?? 0, isAhead: ago < 0)
        })
    }
    /// What the tokens of a tool were, the largest first.
    private static func kinds(_ t: TokenTally) -> [Row] {
        let all: [(name: String, tokens: Int, help: String)] = [("Read again", t.cacheRead, "What it had read before and took from its memory. This costs the least."), ("Read for the first time", t.input, "New text: your words, files and answers of commands."),
         ("Kept to read again", t.cacheWrite, "New text that was also put in its memory."), ("Written", t.output, "What it wrote, thinking included. This costs the most.")]
        let used = all.filter { $0.tokens > 0 }.sorted { $0.tokens > $1.tokens }
        return used.map { Row(id: $0.name, name: $0.name, amount: Double($0.tokens), help: $0.help) }
    }
    private static let notAll = "not all priced"

    /// "30 Nov".
    private static func date(_ t: Double) -> String { Date(timeIntervalSince1970: t).formatted(.dateTime.day().month(.abbreviated)) }

    /// A reason as a sentence that others can follow.
    private static func sentence(_ why: String) -> String { why.hasSuffix(".") ? why : why + "." }

    /// Cursor's row where its sum alone would mislead; nil where the sum is all there is to say. It keeps three things apart: it
    /// was not used, it is not read since a day, and it could not be read just now. `unread`: the day from which on some is missing.
    private static func cursorRow(_ u: UsageSnapshot, amount: Double, unread: String?) -> Row? {
        func row(_ missing: String, _ help: String) -> Row { Row(id: "Cursor", name: "Cursor", amount: nil, missing: missing, help: help) }
        let last = u.cursorNewest.map(date)
        if let unread, u.cursor != .off {
            var why = "", then = " It goes on by itself."
            if case .unavailable(let reason) = u.cursor { why = sentence(reason) + " "; if CursorUsageSource.isForGood(reason) { then = "" } }
            return amount > 0 ? Row(id: "Cursor", name: "Cursor", amount: amount, help: "\(why)Some of what you used in Cursor after \(unread) is not counted yet.\(then)")
                : row("Not read since \(unread)", "\(why)What you used in Cursor after \(unread) is not counted yet.\(then)")
        }
        switch u.cursor {
        case .off: return nil
        case .ok where amount <= 0:
            guard let last else { return nil }
            return row(notUsed, "Cursor is read, and it was not used in this time. Its last use was on \(last).")
        case .ok: return nil
        case .partial:
            return Row(id: "Cursor", name: "Cursor", amount: amount > 0 ? amount : nil, help: "Some of Cursor\u{2019}s history could not be read, so this may be low.")
        case .unavailable(let why):
            // What was read before it stopped stays in the totals.
            if amount > 0, let last { return Row(id: "Cursor", name: "Cursor", amount: amount, help: CursorUsageSource.isForGood(why) ? "Only to \(last). \(sentence(why))" : "\(sentence(why)) It is tried again on its own.") }
            guard CursorUsageSource.isForGood(why), let last else { return row("Could not be read", sentence(why)) }
            let key = why == CursorUsageSource.sealedReason ? " With an API key in Setup, Accounts, it may be read again." : ""
            return row("Not read since \(last)", "\(sentence(why)) What you used in Cursor after \(last) is not counted.\(key)")
        }
    }

    /// Where a row's longest limit leads, by what its account cost on this Mac.
    private static func pace(_ line: LimitLine, _ u: UsageSnapshot, now: Double, calendar: Calendar) -> LimitPace {
        guard let limit = line.main?.limit, limit.used.rounded() < 100 else { return .none(.unread) }
        guard !line.account.isOld else { return .none(.old) }
        if u.byDay.isEmpty, u.isScanning { return .none(.reading) }
        if line.account.tool == .cursor, limit.used >= 3 {
            switch u.cursor { case .ok: break; default: return .none(.unread) }
        }
        let cost = line.account.ids.reduce(into: [String: Double]()) { sum, id in sum.merge(u.accountCost[id] ?? [:], uniquingKeysWith: +) }
        return UsageForecast.make(used: limit.used, resetsAt: limit.resetsAt, minutes: limit.minutes, byDay: cost, byHour: u.byHour, now: now, calendar: calendar)
    }
    private static func basis(_ line: LimitLine) -> String {
        guard case .ends(_, _, let day) = line.pace else { return "" }
        let tool = line.account.title, span = day == "today" ? "the hours since midnight" : day == "yesterday" ? "the whole day" : "all their hours"
        return "The pace is what \(line.account.fullName) cost \(day == "today" || day == "yesterday" ? day : "in " + day), spread over \(span). The cost since the limit began says how much of it that is. \(tool) used elsewhere is not seen until the limit is read again."
    }
}
