import Foundation

public enum LimitKind: String, Codable, Sendable {
    /// The short window (five hours on Claude Code and Codex).
    case session
    case weekly
    /// One model's own weekly limit.
    case model
    case monthly
}

/// One limit of an account, as the tool gave it.
public struct AccountWindow: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var kind: LimitKind
    /// 0–100.
    public var used: Double
    /// Epoch seconds.
    public var resetsAt: Double?
    /// The window's length.
    public var minutes: Double?

    public init(id: String, label: String, kind: LimitKind, used: Double, resetsAt: Double? = nil, minutes: Double? = nil) {
        self.id = id
        self.label = label
        self.kind = kind
        self.used = min(100, max(0, used))
        self.resetsAt = resetsAt
        self.minutes = minutes
    }

    /// How much is used, as it is shown.
    public var percent: Int { Int(used.rounded()) }

    /// Whether the window has started over since it was read at `at`: what was used then says nothing now.
    public func isOver(at: Double, now: Double) -> Bool {
        if let resetsAt { return resetsAt <= now }
        if let minutes { return at + minutes * 60 <= now }
        return false
    }
}

/// Why an account's limits could not be read. Only these words are ever shown or kept, never a tool's own error text.
public enum LimitFailure: String, Codable, Error, Sendable {
    case notInstalled, signedOut, noAnswer, unreadable, offline, noFolder
    /// Answers, not faults: the account has no percentages to show.
    case apiKey, noLimits, noPercent
    /// Cursor's API key.
    case noKey, badKey

    /// The tool answered, and the answer is that there is nothing to show: older numbers go.
    public var isAnswer: Bool { self == .apiKey || self == .noLimits || self == .noPercent || self == .noKey }

    public func words(_ tool: AccountTool) -> String {
        let name = tool.title
        return switch self {
        case .notInstalled: "\(name) was not found on this Mac"
        case .signedOut: "Signed out of \(name)"
        case .noAnswer: "\(name) did not answer"
        case .unreadable: "\(name)'s answer could not be read"
        case .offline: "\(name) could not be reached"
        case .noFolder: "The account's folder is gone"
        case .apiKey: "Signed in with an API key, which has no plan limits"
        case .noLimits: "\(name) gives no limits for this account"
        case .noPercent: "\(name) gives no percentage for this plan"
        case .noKey: "Add an API key to see what is left"
        case .badKey: "\(name) did not accept the API key"
        }
    }
}

/// What an account's limits were when they were last read, and how the last try went.
public struct AccountReading: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable {
        /// The tool itself was asked.
        case asked
        /// Claude Code's status line, which only the terminal runs.
        case statusLine
        /// The newest event in the folder's own chat logs.
        case log
    }

    public var windows: [AccountWindow]
    /// When `windows` were read; 0: never.
    public var at: Double
    public var source: Source
    public var plan: String?
    public var email: String?
    /// The workspace or organisation, as a mark (`Fingerprint`).
    public var workspace: String?
    /// The last try failed: the numbers are from before.
    public var failure: LimitFailure?
    /// The last try, good or not.
    public var triedAt: Double?

    public init(windows: [AccountWindow] = [], at: Double = 0, source: Source = .asked, plan: String? = nil, email: String? = nil,
                workspace: String? = nil, failure: LimitFailure? = nil, triedAt: Double? = nil) {
        self.windows = windows
        self.at = at
        self.source = source
        self.plan = plan
        self.email = email
        self.workspace = workspace
        self.failure = failure
        self.triedAt = triedAt
    }

    /// The limits that still hold: one whose reset has passed is left out.
    public func current(now: Double) -> [AccountWindow] { windows.filter { !$0.isOver(at: at, now: now) } }

    /// This reading after a try that failed: the numbers stay, unless the tool said there are none.
    public static func failed(_ failure: LimitFailure, at now: Double, before: AccountReading?) -> AccountReading {
        var next = before ?? AccountReading()
        next.failure = failure
        next.triedAt = now
        if failure.isAnswer {
            next.windows = []
            next.at = now
        }
        return next
    }

    /// What to show for a Codex folder: what Codex said, or its newest log event when Codex could not be asked. A log
    /// reading never replaces a newer answer, nor one on another plan (it is from before the plan changed).
    public static func codex(asked: AccountReading?, log: AccountReading?) -> AccountReading? {
        guard let log else { return asked }
        guard let asked else { return log }
        guard let failure = asked.failure, !failure.isAnswer, log.at > asked.at else { return asked }
        if let plan = asked.plan, let logged = log.plan, plan != logged { return asked }
        var next = log
        next.plan = log.plan ?? asked.plan
        next.email = asked.email
        next.workspace = asked.workspace
        next.failure = failure
        next.triedAt = asked.triedAt
        return next
    }

    /// Claude Code's own folder: the status line writes the session and weekly limits as a chat runs, the per-model
    /// ones come only from asking. The newer of each is shown; a per-model one older than an hour beside them is left out.
    public static func claude(asked: AccountReading?, feed: ToolLimits?) -> AccountReading? {
        guard let feed, feed.at > (asked?.at ?? 0) else { return asked }
        var next = asked ?? AccountReading()
        next.windows = [feed.fiveHour.map { ClaudeLimits.session($0.usedPercent, $0.resetsAt) },
                        feed.weekly.map { ClaudeLimits.week($0.usedPercent, $0.resetsAt) } ?? asked?.windows.first { $0.kind == .weekly }].compactMap { $0 }
            + (asked.map { feed.at - $0.at <= 3600 ? $0.windows.filter { $0.kind == .model } : [] } ?? [])
        next.at = feed.at
        next.source = feed.source == "usage" ? .asked : .statusLine
        next.plan = feed.plan ?? asked?.plan
        // A newer number came in since the failed try: the sign-in works.
        if let tried = next.triedAt, tried < feed.at { next.failure = nil }
        return next
    }

    /// The default Claude account as `limits.json` keeps it, for everything that reads the two main limits.
    public var toolLimits: ToolLimits? {
        func window(_ kind: LimitKind) -> LimitWindow? {
            windows.first { $0.kind == kind }.map { LimitWindow(usedPercent: $0.used, resetsAt: $0.resetsAt, minutes: $0.minutes.map { Int($0) }) }
        }
        let five = window(.session), week = window(.weekly)
        guard five != nil || week != nil else { return nil }
        return ToolLimits(fiveHour: five, weekly: week, plan: plan, at: at, source: "usage")
    }
}

/// `~/.claude/notch/account-limits.json`: each account's last reading, so one that is signed out still says what it was.
public enum AccountReadings {
    public static var url: URL { NotchPaths.sessions.deletingLastPathComponent().appendingPathComponent("account-limits.json") }

    /// One reading this version can't read costs only itself.
    public static func load(_ url: URL = url) -> [String: AccountReading] {
        struct Lossy: Decodable { var value: AccountReading?; init(from decoder: Decoder) throws { value = try? AccountReading(from: decoder) } }
        return ((try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: Lossy].self, from: $0) } ?? [:]).compactMapValues(\.value)
    }

    @discardableResult public static func save(_ readings: [String: AccountReading], to url: URL = url) -> Bool { PrivateFile.write(readings, to: url) }
}

/// Accounts that are one sign-in in two folders, shown once.
public enum AccountMatch {
    /// The same tool and e-mail, and the same workspace. Where one does not say which, the same plan: an e-mail can have
    /// a plan of its own and another at work, and showing one account twice is better than hiding one.
    public static func same(_ a: (tool: AccountTool, reading: AccountReading?), _ b: (tool: AccountTool, reading: AccountReading?)) -> Bool {
        guard a.tool == b.tool, let x = a.reading?.email?.lowercased(), let y = b.reading?.email?.lowercased(), !x.isEmpty, x == y else { return false }
        guard let p = a.reading?.workspace, let q = b.reading?.workspace else { return a.reading?.plan?.lowercased() == b.reading?.plan?.lowercased() }
        return p == q
    }

    public struct Group: Equatable, Sendable {
        /// The first folder's; its name is the first one the user gave.
        public var account: AIAccount
        public var reading: AccountReading?
        /// Every folder in it.
        public var ids: [String]
    }

    public static func groups(_ accounts: [AIAccount], _ readings: [String: AccountReading]) -> [Group] {
        var groups: [Group] = []
        for account in accounts {
            let reading = readings[account.id]
            if let i = groups.firstIndex(where: { same(($0.account.tool, $0.reading), (account.tool, reading)) }) {
                groups[i].ids.append(account.id)
                if groups[i].account.name == nil { groups[i].account.name = account.name }
                if let reading, better(reading, than: groups[i].reading) { groups[i].reading = reading }
            } else {
                groups.append(Group(account: account, reading: reading, ids: [account.id]))
            }
        }
        return groups
    }

    /// One that was read over one that could not be, then the newer.
    static func better(_ a: AccountReading, than b: AccountReading?) -> Bool {
        guard let b else { return true }
        if (a.failure == nil) != (b.failure == nil) { return a.failure == nil }
        return a.at > b.at
    }
}

/// How an account's sign-in stands, for Setup.
public enum AccountSign: Equatable, Sendable {
    /// Not asked yet.
    case checking
    case signedIn
    /// Signed out, or its folder is not there yet: signing in makes it.
    case signedOut
    /// The same sign-in as an account above it in the list.
    case same(AIAccount)
    /// An API key: it has no plan, so nothing to be left of.
    case apiKey
    case unknown(LimitFailure)

    /// `asked`: the tool's last answer for the account itself, not a log's or the status line's.
    public static func of(_ account: AIAccount, asked: AccountReading?, groups: [AccountMatch.Group]) -> AccountSign {
        guard let asked else { return .checking }
        switch asked.failure {
        case nil, .noLimits, .noPercent:
            guard let group = groups.first(where: { $0.ids.contains(account.id) }), group.ids.first != account.id else { return .signedIn }
            return .same(group.account)
        case .signedOut, .noFolder: return .signedOut
        case .apiKey: return .apiKey
        case .some(let failure): return .unknown(failure)
        }
    }
}

/// When each account is asked.
public enum ReadPlan {
    /// With the numbers on screen; while the tool works; never sooner than; at most at once.
    public static let openAge = 180.0, busyAge = 900.0, gap = 120.0, atOnce = 2

    public struct Item: Equatable, Sendable {
        public var id: String
        public var tool: AccountTool
        /// The last answer, and the last try.
        public var at: Double
        public var tried: Double

        public init(id: String, tool: AccountTool, at: Double, tried: Double) {
            self.id = id
            self.tool = tool
            self.at = at
            self.tried = tried
        }
    }

    /// The last try, for the pace. An account whose folder was not there was never really asked: nil while it still is
    /// not, now (0) once a sign-in is in it, and else two minutes after the folder was made, for the user may be signing in.
    public static func tried(_ asked: AccountReading?, folder: () -> FolderState?) -> Double? {
        guard let asked else { return 0 }
        guard asked.failure == .noFolder, let state = folder() else { return asked.triedAt ?? 0 }
        return switch state {
        case .missing: nil
        case .signedIn: 0
        case .there(let since): since
        }
    }

    /// The accounts to ask now, the longest unread first.
    public static func due(_ items: [Item], now: Double, open: Bool, busy: Set<AccountTool>, running: Int) -> [String] {
        items.filter { item in
            guard now - item.tried >= gap else { return false }
            if open, now - item.at > openAge { return true }
            return busy.contains(item.tool) && now - max(item.at, item.tried) > busyAge
        }
        .sorted { ($0.at, $0.id) < ($1.at, $1.id) }
        .prefix(max(0, atOnce - running)).map(\.id)
    }
}
