import Foundation

/// One notification: what passed 80% or 95% of one account in one reading.
public struct LimitAlert: Equatable, Sendable {
    public var account: AIAccount
    /// Its tool has other accounts too.
    public var isOneOfMany: Bool
    /// The highest mark passed.
    public var mark: Int
    /// The limits that passed a mark, the one with the least left first.
    public var windows: [AccountWindow]
    /// When a limit that passed alone runs out at the pace of its last readings; nil: not before it resets, or not known.
    public var runsOutAt: Double?

    public init(account: AIAccount, isOneOfMany: Bool = false, mark: Int, windows: [AccountWindow], runsOutAt: Double? = nil) {
        self.account = account
        self.isOneOfMany = isOneOfMany
        self.mark = mark
        self.windows = windows
        self.runsOutAt = runsOutAt
    }
}

/// Which limits were told about, so each says each mark once until it resets. It only decides: `take` is given the
/// readings and the time, and answers what to send; its caller sends, and keeps it for the next start of the app.
public struct LimitMarks: Codable, Equatable, Sendable {
    public static let marks = [80, 95]
    /// A reading older than this tells nothing: an account is asked at least this often while its tool works.
    static let freshFor = ReadPlan.busyAge

    /// A mark that one window of one limit was told of.
    public struct Told: Codable, Equatable, Sendable {
        var window: String
        var mark: Int
        var at: Double
        /// The most that was seen used, for a limit that does not say when it resets.
        var used: Double
        var resetsAt: Double?

        /// Kept a while longer than the window, for a reading whose reset is a little later.
        func isPast(_ now: Double) -> Bool { resetsAt.map { $0 + LimitMarks.sameWindow < now } ?? false }

        /// Two resets close together are one window. Two apart are two, and both are kept: a terminal that was quiet for
        /// long still repeats the window of its last answer.
        func isOf(_ now: AccountWindow) -> Bool {
            guard let mine = resetsAt, let theirs = now.resetsAt else { return true }
            return LimitMarks.isSame(mine, theirs, now)
        }

        /// Where one of the two resets is not known: whether the window ended between them, as far as can be told.
        func hasStartedOver(_ now: AccountWindow, at time: Double) -> Bool {
            if let resetsAt { return now.resetsAt == nil && resetsAt <= time }
            if used - now.used >= 10 { return true }
            guard let minutes = now.minutes else { return false }
            return at < (now.resetsAt ?? time) - minutes * 60
        }

        /// The same window read again. Seconds are not worth keeping.
        mutating func follow(_ now: AccountWindow) {
            if let reset = now.resetsAt {
                if resetsAt.map({ abs($0 - reset) > 60 }) ?? true { resetsAt = reset }
            } else if resetsAt == nil {
                used = max(used, now.used)
            }
        }
    }

    /// By account. One that is not here was never read: what it has over a mark then is where it starts, and no news.
    public private(set) var told: [String: [Told]] = [:]

    /// What a pace is counted from, by account and limit. Not kept: the time the app was closed is no pace.
    private struct Seen: Equatable, Sendable {
        /// A reading with more used than any before it in its window. `wait`: how long after the reading before it, so how long
        /// it may have stood there already; nil for the first, of which nobody knows.
        struct Rise: Equatable, Sendable { var used: Double, at: Double, wait: Double? }
        var rises: [Rise], at: Double, resetsAt: Double?
    }
    private var seen: [String: Seen] = [:]
    /// A pace over less time is of one request, not of your work.
    static let paceTime = 600.0

    private enum CodingKeys: String, CodingKey { case told }

    public init() {}

    /// What the version that knew only Claude Code's own two limits had sent: "5-hour-80-<the reset's minute>", "weekly-95-…".
    public init(sent: [String]) {
        guard !sent.isEmpty else { return }
        told[AccountTool.claude.rawValue] = sent.compactMap { id in
            let parts = id.split(separator: "-")
            guard parts.count > 2, let minute = Double(parts[parts.count - 1]), let mark = Int(parts[parts.count - 2]), Self.marks.contains(mark),
                  let window = ["5-hour": "session", "weekly": "week"][parts.dropLast(2).joined(separator: "-")] else { return nil }
            return Told(window: window, mark: mark, at: minute * 60, used: Double(mark), resetsAt: minute * 60)
        }
    }

    /// One alert at most for each account: several limits that pass in one reading are told together.
    public mutating func take(_ groups: [AccountMatch.Group], now: Double) -> [LimitAlert] {
        let count = Dictionary(grouping: groups, by: \.account.tool).mapValues(\.count)
        var alerts: [LimitAlert] = []
        for group in groups {
            if let alert = take(group, isOneOfMany: count[group.account.tool, default: 0] > 1, now: now) { alerts.append(alert) }
        }
        return alerts
    }

    private mutating func take(_ group: AccountMatch.Group, isOneOfMany: Bool, now: Double) -> LimitAlert? {
        guard let reading = group.reading, Self.isNews(reading, now: now) else { return nil }
        // Two folders with one sign-in share their limits, and keep what was told should they part again.
        let isKnown = group.ids.contains { told[$0] != nil }
        var kept: [Told] = []
        for mark in group.ids.flatMap({ told[$0] ?? [] }) where !mark.isPast(now) && !kept.contains(mark) { kept.append(mark) }
        var passed: [(window: AccountWindow, mark: Int, runsOutAt: Double?)] = []
        // A model's own limit is on the Usage page only: with it used up, the other models still work.
        for window in reading.current(now: now) where window.kind != .model {
            let runsOutAt = runsOut(window, of: group.account.id, at: reading.at)
            kept.removeAll { $0.window == window.id && $0.hasStartedOver(window, at: reading.at) }
            // By the number that is shown: what reads "5% left" has passed 95%.
            guard let mark = Self.marks.last(where: { window.percent >= $0 }) else { continue }
            if let i = kept.indices.filter({ kept[$0].window == window.id && kept[$0].isOf(window) }).max(by: { kept[$0].mark < kept[$1].mark }) {
                kept[i].follow(window)
                guard kept[i].mark < mark else { continue }
                kept[i].mark = mark
            } else {
                kept.append(Told(window: window.id, mark: mark, at: reading.at, used: window.used, resetsAt: window.resetsAt))
            }
            passed.append((window, mark, runsOutAt))
        }
        for id in group.ids { told[id] = kept }
        guard isKnown, let mark = passed.map(\.mark).max() else { return nil }
        let windows = passed.map(\.window).enumerated().sorted { ($1.element.used, $0.offset) < ($0.element.used, $1.offset) }.map(\.element)
        return LimitAlert(account: group.account, isOneOfMany: isOneOfMany, mark: mark, windows: windows, runsOutAt: passed.count == 1 ? passed[0].runsOutAt : nil)
    }

    /// Whether its numbers are from now. After a try that failed they are the ones from before, unless a chat's log or
    /// the status line brought newer ones since. A time ahead of now is from a clock that was wrong.
    static func isNews(_ reading: AccountReading, now: Double) -> Bool {
        guard now - reading.at <= freshFor, reading.at - now <= 60 else { return false }
        return reading.failure == nil || reading.at > reading.triedAt ?? .infinity
    }

    /// A tool gives the same window's reset a little earlier or later from one reading to the next, by seconds or by
    /// minutes: half an hour, and a quarter of a window shorter than two hours.
    static let sameWindow = 1800.0
    static func isSame(_ a: Double, _ b: Double, _ window: AccountWindow) -> Bool {
        abs(a - b) <= min(sameWindow, window.minutes.map { $0 * 60 / 4 } ?? sameWindow)
    }

    /// When the limit runs out at the pace of its last rises; nil when they do not tell one. The tools give whole numbers: 79%
    /// may be all but 80%, and one more point a minute later is no pace. So it is counted from a reading that came soon after
    /// the number rose, or else over two points, and never over less than ten minutes.
    private mutating func runsOut(_ window: AccountWindow, of account: String, at time: Double) -> Double? {
        let key = account + "/" + window.id
        guard let reset = window.resetsAt, var last = seen[key], let top = last.rises.last, last.resetsAt.map({ Self.isSame($0, reset, window) }) == true else {
            seen[key] = Seen(rises: [.init(used: window.used, at: time, wait: nil)], at: time, resetsAt: window.resetsAt)
            return nil
        }
        // Less than before in one window is an old number.
        guard window.used >= top.used, time > last.at else { return nil }
        let wait = time - last.at
        (last.at, last.resetsAt) = (time, reset)
        defer { seen[key] = last }
        guard window.used > top.used else { return nil }
        // The latest one that will do. It will at the next reading too: none before it is needed again.
        let start = last.rises.lastIndex { rise in
            let passed = time - rise.at
            return passed >= Self.paceTime && (rise.wait.map { $0 <= passed } == true || window.used - rise.used >= 2)
        }
        let base = start.map { last.rises[$0] }
        last.rises.removeFirst(start ?? 0)
        last.rises.append(.init(used: window.used, at: time, wait: wait))
        guard let base, window.used < 99.5 else { return nil }
        let end = time + (100 - window.used) * (time - base.at) / (window.used - base.used)
        return end < reset ? end : nil
    }
}
