import Foundation
import NotchCore

/// What is left of one account, in the words the Usage page shows. Pure, so it is checked
/// without a screen.
public struct AccountRow: Equatable, Identifiable, Sendable {
    /// As the app's other limit meters: amber from 70% used, red from 90%.
    public enum Level: Int, Comparable, Sendable {
        case calm, amber, red
        public static func of(used: Double) -> Level { used.rounded() >= 90 ? .red : used.rounded() >= 70 ? .amber : .calm }
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    public struct Limit: Equatable, Identifiable, Sendable {
        public var id: String
        public var kind: LimitKind
        /// "Week", "5-hour", "Fable week".
        public var label: String
        /// "84% left", or "Nothing left".
        public var left: String
        /// "of the week".
        public var of: String
        /// The same where there is little room: "of Fable" for "of the Fable week".
        public var brief: String
        /// What is left, from 0 to 1.
        public var part: Double
        /// As the tool gave it, in percent.
        public var used: Double
        public var level: Level
        public var resetsAt: Double?
        /// How long its window is.
        public var minutes: Double?
        /// "resets Wed 9:30 PM"; "" when the tool did not say.
        public var reset: String
        /// "16% used, 84% left of the week. Resets Wed 9:30 PM."
        public var help: String
    }

    public var id: String
    /// It and the folders that hold the same login: their use counts against the same limits.
    public var ids: [String] = []
    public var tool: AccountTool
    /// The user's name for it. An unnamed first account is "Main" beside another of its tool, and has none alone.
    public var name: String?
    public var plan: String?
    /// The week first, then the short window, then the others, the tightest of them first.
    public var limits: [Limit] = []
    /// "as of 4:10 PM", when the numbers are not from now.
    public var asOf: String?
    /// Why they are not, in two or three words: "Signed out".
    public var trouble: String?
    /// What stands in the limits' place when there are none.
    public var note: String?
    /// Over an hour old: shown dimmer.
    public var isOld = false
    public var isReading = false
    /// Setup is where this is put right.
    public var needsSetup = false

    /// A tool that could be added, with nothing wrong: one quiet line.
    public var isQuiet: Bool { limits.isEmpty && needsSetup }
    public var title: String { tool.title }
    public var fullName: String { [title, name].compactMap { $0 }.joined(separator: ", ") }
    /// Under the name: "Max", "Plus · as of 4:10 PM", "Signed out · as of 4:10 PM".
    public var about: String { [trouble ?? plan, asOf].compactMap { $0 }.joined(separator: " \u{00B7} ") }
    /// The time it resets alone: "Wed 9:30 PM".
    public static func clock(_ reset: String) -> String { reset.hasPrefix("resets ") ? String(reset.dropFirst(7)) : reset }
    /// Its day alone, where the clock has no room: "resets Wed", "resets 17 Jan". The time itself when it is today.
    public static func day(_ reset: String) -> String {
        // `ClockTime` ties the day, the clock and its half together with no-break spaces.
        let parts = reset.split(separator: "\u{00A0}")
        guard parts.count == 3 else { return reset }
        return String(parts[0].hasSuffix(",") ? parts[0].dropLast() : parts[0])
    }
    /// For VoiceOver and the tooltip of the name.
    public var spoken: String { ([plan, trouble, asOf, note].compactMap { $0 } + limits.map(\.help)).joined(separator: ", ") }
}

public enum AccountRows {
    /// A limit read longer ago than this says when.
    public static let freshFor = 3600.0

    public static func make(_ groups: [AccountMatch.Group], now: Double, calendar: Calendar = .current) -> [AccountRow] {
        let several = Dictionary(grouping: groups, by: \.account.tool).mapValues { $0.count > 1 }
        return groups.compactMap { group in
            var made = row(group.account, group.reading, isOneOfMany: several[group.account.tool] == true, now: now, calendar: calendar)
            made?.ids = group.ids
            return made
        }
    }

    /// Its name as the page has it: "Codex", or "Codex, Work" where the user named it or the tool has others.
    static func name(_ account: AIAccount, isOneOfMany: Bool) -> String { AccountRow(id: account.id, tool: account.tool, name: own(account, isOneOfMany)).fullName }
    private static func own(_ account: AIAccount, _ isOneOfMany: Bool) -> String? { account.name ?? (isOneOfMany ? "Main" : nil) }

    private static func row(_ account: AIAccount, _ reading: AccountReading?, isOneOfMany: Bool, now: Double, calendar: Calendar) -> AccountRow? {
        var row = AccountRow(id: account.id, tool: account.tool, name: own(account, isOneOfMany))
        guard let reading else {
            row.note = "Reading\u{2026}"; row.isReading = true
            return row
        }
        let isNever = reading.at == 0, isOut = [.signedOut, .noFolder, .notInstalled].contains(reading.failure)
        // The tool is here but was never signed in: not one of the user's accounts.
        if account.isStandard, isNever, isOut { return nil }
        row.plan = plan(reading.plan)
        row.limits = limits(reading.current(now: now), now: now, calendar: calendar)
        guard !row.limits.isEmpty else {
            switch reading.failure {
            case .noKey: row.note = LimitFailure.noKey.words(account.tool); row.needsSetup = true
            case .badKey: row.note = LimitFailure.badKey.words(account.tool); row.needsSetup = true
            case .signedOut, .noFolder:
                row.note = isNever ? "Not signed in yet" : reading.failure?.words(account.tool)
                row.needsSetup = !account.isStandard
            case .some(let failure): row.note = failure.words(account.tool)
            case nil: row.note = reading.windows.isEmpty ? "No limits given" : "Started over since it was read"
            }
            return row
        }
        let age = now - reading.at
        row.isOld = age > freshFor
        row.trouble = reading.failure.map(short)
        if row.isOld || reading.failure != nil || reading.source == .log { row.asOf = "as of " + ClockTime.day(reading.at, now: now, calendar: calendar) }
        return row
    }

    private static func limits(_ windows: [AccountWindow], now: Double, calendar: Calendar) -> [AccountRow.Limit] {
        func place(_ w: AccountWindow) -> Int { w.kind == .weekly ? 0 : w.kind == .session ? 1 : w.id == "total" ? 0 : 2 }
        let sorted = windows.enumerated().sorted { a, b in
            let p = place(a.element), q = place(b.element)
            if p != q { return p < q }
            return p == 2 && a.element.used != b.element.used ? a.element.used > b.element.used : a.offset < b.offset
        }
        return sorted.map { _, w in
            let used = w.percent, rest = max(0, 100 - used), of = of(w), reset = w.resetsAt.map { ClockTime.day($0, now: now, calendar: calendar) }
            // Something is used, though it rounds to nothing: "100% left" would say that nothing is.
            let little = rest == 100 ? small(w.used) : nil
            return AccountRow.Limit(id: w.id, kind: w.kind, label: w.label, left: rest == 0 ? "Nothing left" : little != nil ? "Over 99% left" : "\(rest)% left", of: of, brief: w.kind == .model ? "of " + w.label.replacing(" week", with: "") : of, part: Double(rest) / 100, used: w.used, level: .of(used: w.used),
                                    resetsAt: w.resetsAt, minutes: w.minutes, reset: reset.map { "resets " + $0 } ?? "",
                                    help: "\(little ?? "\(used)%") used, \(rest == 0 ? "nothing" : little != nil ? "over 99%" : "\(rest)%") left \(of)." + (reset.map { " Resets \($0)." } ?? ""))
        }
    }

    /// "0.07%", for a use that is there and still rounds to 0%; nil for none, and for one that a whole number says.
    static func small(_ used: Double) -> String? {
        guard used > 0, used.rounded() == 0 else { return nil }
        return used < 0.001 ? "less than 0.001%" : String(format: "%.2g", locale: Locale(identifier: "en_US_POSIX"), used) + "%"
    }

    /// What the limit is of, after "84% left".
    static func of(_ w: AccountWindow) -> String {
        switch w.kind {
        case .weekly: return "of the week"
        case .model: return "of the \(w.label)"
        case .session:
            // "5-hour", "30-minute".
            let part = w.label.split(separator: "-")
            guard part.count == 2, let n = Int(part[0]) else { return "of the \(w.label) limit" }
            return "of \(n) \(part[1])\(n == 1 ? "" : "s")"
        case .monthly:
            return switch w.id {
            case "credit": "of the month\u{2019}s credits"
            case "auto": "for Cursor models"
            case "api": "for other models"
            default: "of the month"
            }
        }
    }

    /// Beside older numbers.
    private static func short(_ failure: LimitFailure) -> String {
        switch failure {
        case .notInstalled: "Not found"
        case .signedOut: "Signed out"
        case .noAnswer: "No answer"
        case .unreadable: "Answer not read"
        case .offline: "Not reached"
        case .noFolder: "Folder gone"
        case .apiKey: "API key"
        case .noLimits, .noPercent: "No limits"
        case .noKey, .badKey: "Key not accepted"
        }
    }

    /// The tool's own name for a plan as people know it; nil for one that is not known, rather than a code.
    public static func plan(_ raw: String?) -> String? {
        guard let raw = raw?.lowercased(), !raw.isEmpty else { return nil }
        let known = ["max": "Max", "pro": "Pro", "plus": "Plus", "prolite": "Pro Lite", "pro_lite": "Pro Lite", "free": "Free", "go": "Go", "team": "Team",
                     "business": "Business", "enterprise": "Enterprise", "edu": "Edu", "education": "Edu"]
        if let name = known[raw] { return name }
        for (part, name) in [("business", "Business"), ("enterprise", "Enterprise"), ("edu", "Edu"), ("team", "Team")] where raw.contains(part) { return name }
        return nil
    }
}
