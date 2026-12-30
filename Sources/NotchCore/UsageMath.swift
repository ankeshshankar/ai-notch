import Foundation

/// Tokens and their price at Anthropic's API rates, added up over replies.
public struct TokenTally: Codable, Equatable, Sendable {
    public var input = 0
    public var output = 0
    public var cacheWrite = 0
    public var cacheRead = 0
    public var cost = 0.0

    public init(input: Int = 0, output: Int = 0, cacheWrite: Int = 0, cacheRead: Int = 0, cost: Double = 0) {
        self.input = input; self.output = output; self.cacheWrite = cacheWrite; self.cacheRead = cacheRead; self.cost = cost
    }

    public var total: Int { input + output + cacheWrite + cacheRead }
    public var isEmpty: Bool { total == 0 }

    public mutating func add(_ other: TokenTally, sign: Int = 1) {
        input += sign * other.input
        output += sign * other.output
        cacheWrite += sign * other.cacheWrite
        cacheRead += sign * other.cacheRead
        cost += Double(sign) * other.cost
    }
}

/// Per-million-token rates (input, output, cache read) from the Claude API model table (checked 2026-12-07 against
/// the claude-api skill's table cached 2026-11-03). Cache writes cost 1.25x input for the 5-minute cache and 2x for
/// the 1-hour cache; fast mode doubles. Haiku 5.5 is priced per request: $0.10/$0.50 up to 100K prompt tokens,
/// $0.50/$2.50 beyond.
public enum Pricing {
    public static func rates(_ model: String, fast: Bool, promptTokens: Int = 0) -> (input: Double, output: Double, cacheRead: Double)? {
        let id = model.lowercased()
        let base: (Double, Double, Double)
        if id.contains("fable-5-2") || id.contains("mythos-5-2") { base = (8, 40, 0.20) }
        else if id.contains("fable") || id.contains("mythos") { base = (10, 50, 0.25) }
        else if id.contains("opus-5-5") || id.contains("opus-5-6") { base = (4, 20, 0.20) }
        else if id.contains("opus-5") || id.contains("opus-4-8") || id.contains("opus-4-7") || id.contains("opus-4-6") || id.contains("opus-4-5") { base = (5, 25, 0.50) }
        else if id.contains("opus") { base = (15, 75, 1.50) }
        else if id.contains("sonnet-5-5") || id.contains("sonnet-5-6") { base = (2, 10, 0.10) }
        else if id.contains("sonnet-5") { base = (2, 10, 0.20) }
        else if id.contains("sonnet") { base = (3, 15, 0.30) }
        else if id.contains("haiku-5") { base = promptTokens > 100_000 ? (0.5, 2.5, 0.05) : (0.1, 0.5, 0.01) }
        else if id.contains("haiku-4") { base = (1, 5, 0.10) }
        else if id.contains("haiku") { base = (0.8, 4, 0.08) }
        else { return nil }
        let scale = fast ? 2.0 : 1.0
        return (base.0 * scale, base.1 * scale, base.2 * scale)
    }

    public static func tally(model: String, usage: [String: Any]) -> TokenTally {
        func int(_ value: Any?) -> Int { (value as? Int) ?? (value as? NSNumber)?.intValue ?? 0 }
        var tally = TokenTally()
        tally.input = int(usage["input_tokens"])
        tally.output = int(usage["output_tokens"])
        tally.cacheRead = int(usage["cache_read_input_tokens"])
        tally.cacheWrite = int(usage["cache_creation_input_tokens"])
        let creation = usage["cache_creation"] as? [String: Any]
        let write1h = int(creation?["ephemeral_1h_input_tokens"])
        let write5m = creation == nil ? tally.cacheWrite : int(creation?["ephemeral_5m_input_tokens"])
        guard let rate = rates(model, fast: (usage["speed"] as? String) == "fast",
                               promptTokens: tally.input + tally.cacheRead + tally.cacheWrite) else { return tally }
        let perToken = 1.0 / 1_000_000
        tally.cost = (Double(tally.input) * rate.input
            + Double(tally.output) * rate.output
            + Double(tally.cacheRead) * rate.cacheRead
            + Double(write5m) * rate.input * 1.25
            + Double(write1h) * rate.input * 2) * perToken
        return tally
    }
}

/// The ledger's finer buckets: tokens per local hour ("yyyy-MM-dd HH") and cost per repository per day. Pure, so
/// rollover and attribution are tested without a ledger.
public enum UsageBuckets {
    /// How many days of hours the ledger keeps (the Usage pane reads today; the rest is spare).
    public static let keepHourDays = 8

    private static func formatter(_ pattern: String, _ zone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.dateFormat = pattern
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        return f
    }

    public static func dayKey(_ time: Double, zone: TimeZone = .current) -> String {
        formatter("yyyy-MM-dd", zone).string(from: Date(timeIntervalSince1970: time))
    }
    public static func hourKey(_ time: Double, zone: TimeZone = .current) -> String {
        formatter("yyyy-MM-dd HH", zone).string(from: Date(timeIntervalSince1970: time))
    }

    /// Adds (or with `sign` -1 takes away) one reply to the hour it happened in and to its repository's day.
    /// `repo` nil: the hour only (a tool that does not say where it worked).
    public static func add(_ tally: TokenTally, at time: Double, repo: String?, sign: Int = 1,
                           byHour: inout [String: TokenTally], byDayRepo: inout [String: [String: TokenTally]], zone: TimeZone = .current) {
        byHour[hourKey(time, zone: zone), default: TokenTally()].add(tally, sign: sign)
        if let repo { byDayRepo[dayKey(time, zone: zone), default: [:]][repo, default: TokenTally()].add(tally, sign: sign) }
    }

    /// The 24 hours of `day`, midnight first.
    public static func hours(of day: String, in byHour: [String: TokenTally]) -> [TokenTally] {
        (0..<24).map { byHour[day + " " + String(format: "%02d", $0)] ?? TokenTally() }
    }

    /// Drops hours older than `keepHourDays` days before `day`.
    public static func pruned(_ byHour: [String: TokenTally], keepingSince day: String) -> [String: TokenTally] {
        byHour.filter { String($0.key.prefix(10)) >= day }
    }
}

/// Which repository each reply of one transcript belongs to: where the agent last acted (a write, a shell folder,
/// a change of working folder) before the reply was written; else the folder the lines name, else the first one.
public struct RepoTracker: Codable, Equatable, Sendable {
    public var actingRoot: String?
    public var lastCwd: String?
    public var firstCwd: String?

    public init() {}

    /// The repository root of a folder (nil outside any repository); the caller may remember answers.
    public typealias Resolve = (String) -> String?

    /// A line's working folder: the first is remembered, and a change of it is an acting signal.
    public mutating func noteCwd(_ cwd: String?, resolve: Resolve) {
        guard let cwd else { return }
        if firstCwd == nil { firstCwd = cwd }
        if let last = lastCwd, last != cwd, let root = resolve(cwd) { actingRoot = root }
        lastCwd = cwd
    }

    /// The repository a reply written now belongs to ("" when none is known).
    public func repo(lineCwd: String?, resolve: Resolve) -> String {
        actingRoot ?? lineCwd.flatMap(resolve) ?? firstCwd.flatMap(resolve) ?? ""
    }

    /// What a finished reply did: a write or a shell folder in a repository moves the agent there.
    public mutating func noteToolUses(_ blocks: [[String: Any]], lineCwd: String?, resolve: Resolve) {
        for block in blocks where block["type"] as? String == "tool_use" {
            let input = block["input"] as? [String: Any] ?? [:]
            let name = block["name"] as? String
            if let path = ActingRepo.writePath(tool: name, input: input) {
                if let root = resolve((path as NSString).deletingLastPathComponent) { actingRoot = root }
            } else if name == "Bash", let command = input["command"] as? String,
                      command.contains("cd ") || command.contains("-C") || command.contains("worktree") {
                for folder in WorkTree.folders(inCommand: command, cwd: lineCwd ?? firstCwd ?? "/").reversed() {
                    if let root = resolve(folder) { actingRoot = root; break }
                }
            }
        }
    }
}
