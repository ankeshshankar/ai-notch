import Foundation
import NotchCore

// The bars at the top of the Usage page: which there are, where they stand, and what the headline under them says. Pure,
// so it is checked without a screen.

/// A limit as one bar, with those that say the same folded into it.
public struct LimitBar: Equatable, Identifiable, Sendable {
    public var limit: AccountRow.Limit
    public var folded: [AccountRow.Limit] = []
    public var id: String { limit.id }
}

/// Where a limit leads at the pace of its use.
public enum LimitPace: Equatable, Sendable {
    /// How much is used at its reset, when nothing is left if that is before it, and the days the pace is from: "today",
    /// "yesterday" or "the last 7 days".
    case ends(at: Double, runsOut: Double?, day: String)
    case none(Why)

    public enum Why: Equatable, Sendable {
        case noReset, old, justBegun
        /// The use is still being counted.
        case reading
        /// Hardly any of the limit is used.
        case little
        /// Nothing was used in the days a pace would come from: "today", "yesterday", "in the last 7 days".
        case idle(String)
        /// It is used, but hardly from this Mac.
        case elsewhere
        /// What the tool used can't be read.
        case unread
    }
}

/// An account's row: its longest limit, wide, and its other limits beside it. No bars: it is being read for the first time.
public struct LimitLine: Equatable, Identifiable, Sendable {
    public var account: AccountRow
    public var bars: [LimitBar] = []
    /// Of its longest limit.
    public var pace = LimitPace.none(.unread)
    public var id: String { account.id }
    public var main: LimitBar? { bars.first }
    public var others: ArraySlice<LimitBar> { bars.dropFirst() }
    /// What is striped on the main bar: used by its reset at this pace.
    public var keep: Double? {
        guard let used = main?.limit.used else { return nil }
        guard case .ends(let end, _, _) = pace else { return max(0, 1 - used / 100) }
        return min(max(1 - end / 100, 0), max(0, 1 - used / 100))
    }
}

public enum LimitLines {
    /// A row for every account with numbers, in the accounts' own order, and for one that is being read.
    public static func make(_ rows: [AccountRow]) -> [LimitLine] {
        rows.filter { !$0.limits.isEmpty || $0.isReading }.map { LimitLine(account: $0, bars: bars($0.limits)) }
    }

    /// The accounts with nothing to show: one quiet line says why.
    public static func without(_ rows: [AccountRow]) -> [AccountRow] { rows.filter { $0.limits.isEmpty && !$0.isReading } }

    /// "Signed out of Codex", or with whose it is where that is not in it: "Claude Code, Work: not signed in yet".
    public static func note(_ row: AccountRow) -> String {
        let why = row.note ?? "No limits given"
        if row.name == nil, why.contains(row.title) { return why }
        // "Codex" twice in one sentence says nothing more.
        return "\(row.fullName): " + (why.hasPrefix(row.title) ? why : why.prefix(1).lowercased() + why.dropFirst())
    }
    /// What the quiet line says, the longest first: the page takes the first that fits. All of it is in its tooltip.
    public static func notes(_ rows: [AccountRow]) -> [String] {
        guard rows.count > 1 else { return rows.map(note) }
        return [rows.map(note).joined(separator: " \u{00B7} "), "No numbers now: " + rows.map(\.fullName).joined(separator: " \u{00B7} "), "\(rows.count) accounts have no numbers now"]
    }

    /// The two parts Cursor gives beside the month's total: its own models, and other companies' models.
    static let parts = ["auto", "api"]

    /// The longest limit first: the week, or the month where there is none. The others as the account has them, without those
    /// that say the same as it. Cursor's two parts always have a bar each, in one order: which of them is left is why one looks
    /// at the row, and the total alone does not say it.
    static func bars(_ limits: [AccountRow.Limit]) -> [LimitBar] {
        guard let main = limits.first(where: { $0.kind == .weekly }) ?? limits.first(where: { $0.id == "total" }) ?? limits.first(where: { $0.kind == .monthly }) ?? limits.first else { return [] }
        let rest = limits.filter { $0.id != main.id }, own = parts.compactMap { part in rest.first { $0.id == part } }, others = rest.filter { !parts.contains($0.id) }
        return [LimitBar(limit: main, folded: others.filter { same($0, main) })] + others.filter { !same($0, main) }.map { LimitBar(limit: $0) } + own.map { LimitBar(limit: $0) }
    }

    /// The same whole share left and the same reset. Two readings of one reset can be some seconds apart.
    static func same(_ a: AccountRow.Limit, _ b: AccountRow.Limit) -> Bool {
        guard a.part == b.part else { return false }
        guard let x = a.resetsAt, let y = b.resetsAt else { return a.resetsAt == nil && b.resetsAt == nil }
        return abs(x - y) < 60
    }
}

/// Where the bars stand. The main bar is as long in every row, so that one length is one share from row to row; what is left of
/// the width is shared by the other limits of that row, so every row with others ends at the same edge.
public struct LimitGrid: Hashable, Sendable {
    public struct Column: Hashable, Sendable { public var x: Double, width: Double }
    /// Of the row with the most limits.
    public var columns: [Column] = []
    public var rows: Int
    public var height: Double
    public var gap: Double
    public var foot: Double { Double(rows) * height + Double(max(rows - 1, 0)) * gap }
    public func y(_ row: Int) -> Double { Double(row) * (height + gap) }

    private let width: Double, space: Double

    /// More limits than this beside the main one are named in its tooltip only.
    public static let mostOthers = 5
    /// The main bar's part of the width, by how many stand beside it at most.
    static let shares = [1, 0.62, 0.50, 0.42, 0.37, 0.34]

    public init(rows: Int, others: Int, width: Double, isBig: Bool) {
        self.rows = max(rows, 1); self.width = width; space = isBig ? 10 : 8
        // More rows are thinner rows; words of 11.5 points stand in the thinnest.
        let k = self.rows
        height = isBig ? (k <= 3 ? 22 : k == 4 ? 20 : k == 5 ? 18 : 16) : k <= 2 ? 18 : k == 3 ? 17 : k == 4 ? 16 : 15
        gap = isBig ? (k <= 3 ? 7 : k == 4 ? 6 : 5) : k <= 2 ? 6 : k == 3 ? 5 : 4
        let n = min(max(others, 0), Self.mostOthers)
        columns = [Column(x: 0, width: n == 0 ? width : ((width - space) * Self.shares[n]).rounded(.down))]
        columns = columns(beside: n)
    }
    /// Of a row with this many limits beside its main one.
    public func columns(beside others: Int) -> [Column] {
        let n = min(max(others, 0), Self.mostOthers), main = columns[0].width
        var columns = [columns[0]]
        guard n > 0, width - main > space * Double(n) else { return columns }
        let one = (width - main - space * Double(n)) / Double(n)
        for i in 0..<n {
            // The edges are on whole points; the last one ends where the main bar would without it.
            let x = (main + space + Double(i) * (one + space)).rounded(), end = i == n - 1 ? width : (main + Double(i + 1) * (one + space)).rounded()
            columns.append(Column(x: x, width: end - x))
        }
        return columns
    }
    /// For these rows.
    public init(_ lines: [LimitLine], width: Double, isBig: Bool) { self.init(rows: lines.count, others: lines.map(\.others.count).max() ?? 0, width: width, isBig: isBig) }
}

extension LimitLine {
    /// "today\u{2019}s pace", or nil without one.
    var paceWords: String? {
        guard case .ends(_, _, let day) = pace else { return nil }
        return day == "the last 7 days" ? "the pace of the last 7 days" : day + "\u{2019}s pace"
    }
    /// What is left at the reset, in words; nil without a pace.
    var atReset: String? {
        guard case .ends(let end, _, _) = pace else { return nil }
        let rest = 100 - Int(end.rounded())
        return rest <= 0 ? "nothing" : "about \(rest)%"
    }

    /// The card of one of its bars: what is left, and under it whose it is, when it starts again, what is folded into it, what its
    /// stripes are, and how old it is.
    public func card(_ bar: LimitBar) -> (title: String, line: String) {
        let l = bar.limit, isMain = bar.id == main?.id, whose = [account.fullName, account.plan.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        var title = l.left + " " + l.of
        if isMain, l.used.rounded() < 100, let atReset { title += ", \(atReset) at the reset" }
        var lines = [whose + (l.reset.isEmpty ? "" : ", " + l.reset) + "."]
        if let used = AccountRows.small(l.used) { lines.append("Only \(used) of it is used.") }
        switch l.id {
        case "auto": lines.append("Cursor\u{2019}s own models: Auto and Composer.")
        case "api": lines.append("Models of other companies, such as GPT, Claude and Gemini.")
        default: break
        }
        if !bar.folded.isEmpty { lines.append("The same for: " + bar.folded.map(\.label).joined(separator: ", ") + ".") }
        if isMain, let keep, l.part - keep > 0.004, let paceWords { lines.append("The striped part is what \(paceWords) will still use.") }
        if isMain { for b in others.dropFirst(LimitGrid.mostOthers) { lines.append("\(b.limit.label): \(b.limit.left.lowercased()).") } }
        let age = [account.trouble, account.asOf].compactMap { $0 }.joined(separator: ", ")
        if !age.isEmpty { lines.append(age.prefix(1).uppercased() + age.dropFirst() + ".") }
        return (title, lines.joined(separator: "\n"))
    }
    /// The same for VoiceOver, whose it is first.
    public func spoken(_ bar: LimitBar) -> (label: String, value: String) {
        let c = card(bar)
        return ("\(account.fullName), \(bar.limit.label)", c.title + ". " + c.line.replacing("\n", with: " "))
    }
}

/// What the page says about all accounts at once: who is out, or who will be first, or that all last.
public struct LimitHeadline: Equatable, Sendable {
    public enum Outlook: Equatable, Sendable { case fine, close, short, gone, low, unclear, unknown }
    public var outlook = Outlook.unknown
    public var title = "", line = ""
    /// The account the line is about.
    public var account: String?
    public init() {}
    private init(outlook: Outlook = .unknown, title: String = "", line: String = "", account: String? = nil) { self.outlook = outlook; self.title = title; self.line = line; self.account = account }

    public static func make(_ lines: [LimitLine], without: [AccountRow], now: Double, calendar: Calendar = .current) -> LimitHeadline {
        // "The limit" is enough where there is only one. A tool that could be added is not a second one.
        let isAlone = lines.count == 1 && without.allSatisfy(\.isQuiet)
        let all = lines.compactMap { l in l.main.map { One(line: l, limit: $0.limit, isAlone: isAlone) } }
        guard let first = all.first else { return nothing(lines, without) }
        // "All" is said only when there is a number for every account.
        let words = Words(now: now, calendar: calendar), isEvery = without.isEmpty && all.count == lines.count
        if let bad = gone(all, isEvery, words) ?? short(all, words) ?? heavy(all, words) { return bad }
        let usual = paced(all, isEvery) ?? unpaced(all, first, isEvery)
        return low(all, usual, words) ?? usual
    }

    /// The longest limits may last, and still one beside them is nearly used up. That one has no forecast: it is named, and only
    /// the others are said to last.
    private static func low(_ all: [One], _ usual: LimitHeadline, _ words: Words) -> LimitHeadline? {
        guard usual.outlook == .fine || usual.outlook == .unclear && all.count > 1 else { return nil }
        let low = all.flatMap { one in one.line.others.filter { $0.limit.level > .calm }.map { (one: one, limit: $0.limit) } }.sorted { $0.limit.used > $1.limit.used }
        guard let (one, limit) = low.first else { return nil }
        func left(_ l: AccountRow.Limit) -> String { "has \(l.left.lowercased()) \(l.brief)" }
        var line = [limit.resetsAt.flatMap { $0 > words.now ? "It starts again \(words.when($0))." : nil } ?? "\(one.tool) did not say when it starts again."]
        if low.count == 2 { line.append("\(low[1].one.id == one.id ? "It also" : low[1].one.name) \(left(low[1].limit)).") }
        if low.count > 2 { line.append("\(low.count - 1) other limits are low as well.") }
        if usual.outlook == .fine {
            // What is said of one account is said of its longest limit.
            line.append(usual.title.hasPrefix("All ") ? "Everything else should last until its reset." : usual.account == one.id ? "Its \(one.kind) should last until the reset." : usual.title + ".")
        }
        return LimitHeadline(outlook: .low, title: "\(one.name) \(left(limit))", line: line.joined(separator: " "), account: one.id)
    }

    /// Somebody can't be used now.
    private static func gone(_ all: [One], _ isEvery: Bool, _ words: Words) -> LimitHeadline? {
        let out = all.filter { $0.back != nil }.sorted { ($0.back ?? 0) < ($1.back ?? 0) }
        guard let o = out.first else { return nil }
        func again(_ one: One) -> String? { one.back.flatMap { $0 < .infinity ? words.when($0) : nil } }
        var h = LimitHeadline(outlook: .gone, account: o.id)
        if out.count == 1 {
            h.title = o.isOutOfSession ? "\(o.name) has used up its \(o.session)" : o.isAlone ? "The \(o.which) limit is used up" : "\(o.name) is used up"
            h.line = again(o).map { "\(o.isAlone ? o.tool : "It") works again \($0)." } ?? "\(o.tool) did not say when it starts again."
        } else {
            h.title = out.count == 2 ? "\(out[0].name) and \(out[1].name) are used up" : isEvery && out.count == all.count ? "All accounts are used up" : "\(out.count) accounts are used up"
            h.line = again(o).map { "\(o.name) works again \($0)" + (out.count == 2 ? again(out[1]).map { ", \(out[1].name) \($0)" } ?? "" : ", before the others") + "." } ?? "They did not say when they start again."
        }
        if let next = running(all.filter { $0.back == nil }).first { h.line += " \(next.name) may run out \(words.soon(next.runsOut ?? 0))." }
        return h
    }

    /// Somebody runs out before the reset: the first one.
    private static func short(_ all: [One], _ words: Words) -> LimitHeadline? {
        let short = running(all)
        guard let s = short.first else { return nil }
        var line = "\(s.pace) it ends \(words.soon(s.runsOut ?? 0))." + (s.limit.resetsAt.map { " \(s.isAlone ? s.tool : "It") works again \(words.when($0))." } ?? "")
        if short.count > 1 { line += " \(short[1].name) may be next, \(words.soon(short[1].runsOut ?? 0))." }
        return LimitHeadline(outlook: .short, title: s.isAlone ? "The limit may run out before the reset" : "\(s.name) may run out before its reset", line: line, account: s.id)
    }

    /// An account with little left and no pace is not passed over for one that is safe.
    private static func heavy(_ all: [One], _ words: Words) -> LimitHeadline? {
        guard all.count > 1, let h = all.filter({ !$0.isSafe && $0.end == nil && $0.limit.level > .calm }).max(by: { $0.limit.used < $1.limit.used }) else { return nil }
        return LimitHeadline(outlook: .unclear, title: "\(h.name) has \(h.left) left", line: h.why + (h.limit.resetsAt.map { " It starts again \(words.when($0))." } ?? ""), account: h.id)
    }

    /// Who comes nearest to the end. All are called safe only when nothing is known against one.
    private static func paced(_ all: [One], _ isEvery: Bool) -> LimitHeadline? {
        guard let p = all.filter({ $0.end != nil }).max(by: { ($0.end ?? 0) < ($1.end ?? 0) }), let end = p.end else { return nil }
        let isClose = end >= 95, rest = 100 - Int(end.rounded()), open = all.filter { !$0.isSafe && $0.end == nil }
        var h = LimitHeadline(outlook: isClose ? .close : .fine, line: "\(p.pace) \(rest <= 0 ? "hardly anything" : "about \(rest)%") is left at the reset.", account: p.id)
        if p.isAlone { h.title = isClose ? "It will be close" : "You should make it to the reset" }
        else if isClose { h.title = "It will be close for \(p.name)" }
        else if open.isEmpty, isEvery { h.title = "All should last until their reset"; h.line = "\(p.name) is the tightest. " + h.line }
        else { h.title = "\(p.name) should last until its reset" }
        if !open.isEmpty { h.line += " No forecast for \(open.count > 2 ? "\(open.count) others" : open.map(\.name).joined(separator: " and "))." }
        return h
    }

    /// Nobody has a pace.
    private static func unpaced(_ all: [One], _ first: One, _ isEvery: Bool) -> LimitHeadline {
        if first.isAlone { return LimitHeadline(outlook: .unclear, title: "\(first.left.prefix(1).uppercased() + first.left.dropFirst()) of the \(first.which) limit is left", line: first.why, account: first.id) }
        let least = all.min { $0.limit.part < $1.limit.part } ?? first
        if all.allSatisfy(\.isSafe) { return LimitHeadline(outlook: .fine, title: isEvery ? "All should last until their reset" : all.count == 1 ? "\(least.name) should last until its reset" : "\(all.count) accounts should last until their reset", line: least.limit.used < 3 ? "Hardly anything is used yet." : "\(least.name) has the least left, \(least.left).", account: least.id) }
        return LimitHeadline(outlook: .unclear, title: "\(least.name) has the least left, \(least.left)", line: least.why, account: least.id)
    }

    /// Those that will run out, the soonest first.
    private static func running(_ all: [One]) -> [One] { all.filter { $0.runsOut != nil }.sorted { ($0.runsOut ?? 0) < ($1.runsOut ?? 0) } }

    /// No account has a number. The quiet line over the headline says why.
    private static func nothing(_ lines: [LimitLine], _ without: [AccountRow]) -> LimitHeadline {
        if !lines.isEmpty { return LimitHeadline(title: "The limits are being read", line: "The first numbers come in a moment.") }
        if without.isEmpty { return LimitHeadline(title: "No limit is known", line: "Sign in to Claude Code or Codex, or add an account in Setup.") }
        return LimitHeadline(title: without.count == 1 ? "\(One.name(without[0]))\u{2019}s limit is not known" : "No limit is known", line: "What you use is still counted below.")
    }

    /// One account as the headline sees it.
    private struct One {
        let line: LimitLine, limit: AccountRow.Limit, isAlone: Bool
        var id: String { line.id }
        var tool: String { line.account.title }
        var name: String { Self.name(line.account) }
        /// A long name of the user's own is cut, so that the sentence stays whole.
        static func name(_ row: AccountRow) -> String {
            ([row.title] + (row.name.map { [$0.count > 22 ? $0.prefix(20).trimmingCharacters(in: .whitespaces) + "\u{2026}" : $0] } ?? [])).joined(separator: ", ")
        }
        var kind: String { switch limit.kind { case .monthly: "month"; case .weekly: "week"; default: "window" } }
        /// "weekly", "monthly", "5-hour".
        var which: String { switch limit.kind { case .monthly: "monthly"; case .weekly: "weekly"; default: limit.label } }
        /// As its bar says it: "12%", "over 99%".
        var left: String { limit.left.replacing(" left", with: "").lowercased() }
        var end: Double? { if case .ends(let at, _, _) = line.pace { at } else { nil } }
        var runsOut: Double? { if case .ends(_, let out, _) = line.pace { out } else { nil } }
        var pace: String { "At " + (line.paceWords ?? "this pace") }

        private var short: AccountRow.Limit? { line.bars.flatMap { [$0.limit] + $0.folded }.first { $0.kind == .session && $0.id != limit.id } }
        private func isOut(_ l: AccountRow.Limit?) -> Bool { l.map { $0.used.rounded() >= 100 } ?? false }
        /// Only its short window is used up.
        var isOutOfSession: Bool { !isOut(limit) && isOut(short) }
        /// "5 hours".
        var session: String { (short?.of ?? "").replacing("of the ", with: "").replacing("of ", with: "") }
        /// When it can be used again; nil when it can be now. Not known comes last.
        var back: Double? {
            let out = [limit, short].compactMap { $0 }.filter { isOut($0) }
            return out.isEmpty ? nil : out.map { $0.resetsAt ?? .infinity }.max()
        }
        /// It lasts, for all that is known.
        var isSafe: Bool {
            switch line.pace {
            case .ends(let at, _, _): at < 95
            case .none(.little): true
            case .none(.idle): limit.used < 90
            // In its first hours.
            case .none(.justBegun): limit.used <= 10
            case .none: false
            }
        }
        /// Why there is no pace, as a sentence.
        var why: String {
            guard case .none(let w) = line.pace else { return "" }
            return switch w {
            case .noReset: "\(tool) did not say when it starts again, so there is no forecast."
            case .old: "The number is too old for a forecast."
            case .justBegun: "This \(kind) has just begun, so it is too early for a forecast."
            case .reading: "What you use is still being counted. The forecast comes after it."
            case .little: "Too little was used this \(kind) for a forecast."
            case .idle(let day): "Nothing was used \(day), so there is no pace to go by."
            case .elsewhere: "Too little of it was used on this Mac for a forecast."
            case .unread: "What you use in \(tool) is not read, so there is no forecast."
            }
        }
    }

    private struct Words {
        let now: Double, calendar: Calendar
        private var today: Date { Date(timeIntervalSince1970: now) }
        private func format(_ d: Date, _ pattern: String) -> String {
            let f = DateFormatter()
            f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = pattern
            return f.string(from: d)
        }
        private func isToday(_ t: Double) -> Bool { calendar.isDate(Date(timeIntervalSince1970: t), inSameDayAs: today) }
        private func isTomorrow(_ t: Double) -> Bool { calendar.date(byAdding: .day, value: 1, to: today).map { calendar.isDate(Date(timeIntervalSince1970: t), inSameDayAs: $0) } ?? false }

        /// "tonight at 9:30 PM", "tomorrow at 9:30 AM", "Thursday at 9:30 AM", "on 1 February at 6:34 PM".
        func when(_ t: Double) -> String {
            let d = Date(timeIntervalSince1970: t), clock = ClockTime.at(t, calendar: calendar)
            if isToday(t) { return (calendar.component(.hour, from: d) >= 17 ? "tonight at " : "today at ") + clock }
            if isTomorrow(t) { return "tomorrow at " + clock }
            return (t - now < 6 * 86_400 ? format(d, "EEEE") : "on " + format(d, "d MMMM")) + " at " + clock
        }
        /// Roughly when: more than a day away, an hour would promise too much.
        func soon(_ t: Double) -> String {
            let d = Date(timeIntervalSince1970: t)
            if t - now > 86_400 { return isTomorrow(t) ? "tomorrow" : "on " + format(d, t - now < 6 * 86_400 ? "EEEE" : "d MMMM") }
            return (isToday(t) ? "" : "tomorrow ") + "at about " + ClockTime.at(t, calendar: calendar)
        }
    }
}
