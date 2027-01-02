import Foundation
import NotchCore
import SQLite3

/// Lines of code changed: what Claude Code's edits added and removed, and in how many files.
struct LineTally: Codable, Equatable, Sendable {
    var added = 0
    var removed = 0
    var files = 0

    var isEmpty: Bool { added == 0 && removed == 0 }

    mutating func add(_ other: LineTally) {
        added += other.added
        removed += other.removed
        files += other.files
    }
}

/// Where a changed file belongs: its git repository's root, found by walking up, else nil.
final class RepoResolver: @unchecked Sendable {
    private var roots: [String: String?] = [:]

    func root(of file: String) -> String? {
        var dir = (file as NSString).deletingLastPathComponent
        var visited: [String] = []
        while dir.count > 1 {
            if let known = roots[dir] {
                for path in visited { roots[path] = known }
                return known
            }
            visited.append(dir)
            if FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent(".git")) {
                for path in visited { roots[path] = dir }
                return dir
            }
            dir = (dir as NSString).deletingLastPathComponent
        }
        for path in visited { roots[path] = .some(nil) }
        return nil
    }
}

/// What one transcript has added up to, and where reading it stopped.
private struct FileUsage: Codable {
    var offset: UInt64 = 0
    var sessionId: String
    var isAgent: Bool
    var firstAt: Double?
    /// How Claude Code was started: `claude-vscode` (the VS Code / Cursor extension) or `cli`.
    var entrypoint: String?
    var byDay: [String: TokenTally] = [:]
    /// The same, split by model: day → model → tally.
    var byDayModel: [String: [String: TokenTally]] = [:]
    /// Lines its edits changed: day → repository root ("" outside any repository) → lines.
    var byDayLines: [String: [String: LineTally]] = [:]
    /// Tokens per local hour ("yyyy-MM-dd HH"), for the Usage pane's today-by-hour chart.
    var byHour: [String: TokenTally] = [:]
    /// Claude Code: cost and tokens per day per repository root ("" when no repository is known), by the repository
    /// the session acted in when the reply was written (its last write or shell folder, else its working folder).
    var byDayRepo: [String: [String: TokenTally]] = [:]
    /// Where the transcript's agent last acted (a repository root), the folder its last line named, and the first
    /// folder it named: the fallbacks for a reply written before any signal.
    var tracker = RepoTracker()
    /// The last replies seen, by message id: a reply is written once per content block, so a
    /// repeat replaces the earlier count instead of adding to it.
    var recent: [String: Recent] = [:]
    var recentOrder: [String] = []
    /// Edit and Write calls whose result is still to come, by call id (see `EditLines`).
    var pendingEdits: [String: EditLines.Call]?
    /// `codex` for a Codex session log; nil for a Claude Code transcript.
    var kind: String?
    /// Codex: the model the latest turn ran on, and the session's running token total
    /// (input, cached input, cache writes, output) as of the last event read.
    var codexModel: String?
    var codexTotal: [Int]?
    /// Codex: the service tier the thread runs on (`priority` costs more), whether the log has
    /// per-response usage records (then they alone count), and the responses already counted.
    var codexTier: String?
    var codexUsesRecords: Bool?
    var seenIds: [String]?
    /// Codex: the log's own thread and start; a forked thread's log first replays its parent's
    /// events, which are neither this thread's nor this log's to count.
    var codexThread: String?
    var codexStart: Double?
    /// Claude Code: the replies counted here, and those another file counts, which this one began with (`ReplyIndex`).
    var replies: Data?
    var copied: Data?
    /// In an added account's folder: that account. nil: a tool's own folder.
    var account: String?
    /// Codex, a log that began as a copy of one in an earlier folder: the bytes they share, which that one counts.
    var copiedBytes: UInt64?
    /// Claude Code, in an added folder: edits of replies another file counts, whose results are still to come.
    var othersEdits: [String]?

    struct Recent: Codable { var day: String; var model: String; var tally: TokenTally; var time: Double?; var repo: String? }
}

private struct Ledger: Codable {
    /// Bumped when what a file records changes; an older ledger is rebuilt from the transcripts.
    /// 11: lines written by subagents, whose transcripts hold no recorded patch, and the subagents of a workflow; a reply that
    /// is in several transcripts counts once.
    static let currentVersion = 11
    var version = Ledger.currentVersion
    var files: [String: FileUsage] = [:]
    /// Daily totals of transcripts that are gone (Claude Code deletes them after 30 days by
    /// default), so the history keeps growing past what is on disk.
    var archive: [String: TokenTally] = [:]
    var archiveLines: [String: [String: LineTally]] = [:]
    /// The same for cost per repository, day → repository root → tally.
    var archiveRepo: [String: [String: TokenTally]] = [:]
    /// The replies inside the archive, by the day their file went, for `UsageScanner.keepGoneDays`: a copy, found later or
    /// read again, must not count them. After that only those a file on disk still holds (`archiveCopied`).
    var archiveReplies: [String: Data] = [:]
    var archiveCopied = Data()
    /// OpenCode's usage, read whole from its database each scan: day → model → tally. A day the
    /// database no longer holds stays as it was.
    var openCode: [String: [String: TokenTally]] = [:]
    /// Cursor's usage events folded into day → model totals. Not in any transcript, so a rebuild
    /// keeps it (the dashboard could be read again, but only a page at a time).
    var cursor: CursorLedger?
    /// Codex's plan limits from the newest `token_count` event of each account's logs (not a total: no version bump).
    var codexLog: [String: AccountReading]?
    /// Each checkout's repository, noted while the folder exists, so a removed worktree keeps its place (no total: no version bump).
    var repoHomes: [String: String]?
}

/// A session's recent spend and its prompt cache, kept in memory only.
struct LiveSpend: Equatable, Sendable {
    /// Reply id → (time, cost), for the last `LiveSpend.window` seconds.
    var replies: [String: SpendPoint] = [:]
    /// The main thread's last reply, and the cache lifetime its last cache write asked for.
    var lastReplyAt: Double?
    var cacheTTL: Double?

    struct SpendPoint: Equatable, Sendable { var time: Double; var cost: Double }
    static let window: Double = 15 * 60

    /// Dollars per minute over the last ten minutes, or since `since` (the turn's start) when that
    /// is later; nil with nothing spent.
    func perMinute(now: Double, since: Double?) -> Double? {
        let start = max(now - 600, since ?? 0)
        let spent = replies.values.filter { $0.time >= start }.reduce(0) { $0 + $1.cost }
        guard spent > 0 else { return nil }
        return spent / max(1, (now - start) / 60)
    }

    /// When the prompt cache goes cold: its lifetime after the last reply (each use renews it).
    var coldAt: Double? {
        guard let lastReplyAt, let cacheTTL else { return nil }
        return lastReplyAt + cacheTTL
    }
}

/// One day's tokens for one place Claude Code ran and one model.
struct UsageRow: Equatable, Sendable {
    var day: String
    var source: String
    var model: String
    var tally: TokenTally
}

/// The part of any ledger version a rebuild keeps.
private struct ArchiveOnly: Decodable {
    var archive: [String: TokenTally]?
    var archiveLines: [String: [String: LineTally]]?
    var archiveRepo: [String: [String: TokenTally]]?
    var archiveReplies: [String: Data]?
    var archiveCopied: Data?
    var cursor: CursorLedger?
    var repoHomes: [String: String]?
    var files: [String: Checkouts]?

    /// The checkouts one transcript's totals were kept under.
    struct Checkouts: Decodable {
        var byDayRepo: [String: [String: TokenTally]]?
        var byDayLines: [String: [String: LineTally]]?
        var roots: [String] { (byDayRepo?.values.flatMap(\.keys) ?? []) + (byDayLines?.values.flatMap(\.keys) ?? []) }
    }
}

/// What one chat used on each day, its subagents included.
struct ChatUse: Equatable, Sendable {
    var cost: [String: Double] = [:]
    var tokens: [String: Int] = [:]
    /// As in the ledger: nil Claude Code, `codex`, `qwen`.
    var kind: String?
    /// Its own transcript.
    var path: String?
}

/// What the app shows: per session (its own transcript and its subagents'), and per day.
struct UsageSnapshot: Equatable, Sendable {
    var rows: [UsageRow] = []
    var sessions: [String: TokenTally] = [:]
    var agentShare: [String: TokenTally] = [:]
    var firstAt: [String: Double] = [:]
    var byDay: [String: TokenTally] = [:]
    var earliestDay: String?
    var isScanning = true
    /// Lines Claude Code changed: day → repository root ("" outside any repository) → lines.
    var lines: [String: [String: LineTally]] = [:]
    /// Tokens per local hour ("yyyy-MM-dd HH") of the last days, Claude Code, Codex and Qwen Code (not Cursor or OpenCode).
    var byHour: [String: TokenTally] = [:]
    /// Claude Code's cost per day per checkout ("" when unknown), worktrees apart; `repoHomes` says whose they are.
    var repoCost: [String: [String: TokenTally]] = [:]
    /// Checkout → its repository's main folder.
    var repoHomes: [String: String] = [:]
    /// What each account cost per day, by its id: Claude Code's and Codex's, each from its own folder, and Cursor's.
    var accountCost: [String: [String: Double]] = [:]
    /// The use of each chat on the last days (`UsageBuckets.keepHourDays`), by the id its hooks give it.
    var chats: [String: ChatUse] = [:]
    /// Each session's last minutes: its replies' cost (subagents included) and its prompt cache.
    var live: [String: LiveSpend] = [:]
    /// The newest limits in each Codex account's own logs, by account.
    var codexLog: [String: AccountReading] = [:]
    /// Whether Cursor's usage could be read (shown as a line in the Usage page).
    var cursor: CursorUsageStatus = .off
    /// The time of Cursor's newest usage event the ledger holds (nil: none yet).
    var cursorNewest: Double?
    /// Since when some of Cursor's requests are still to be read: the API key could not read yet, or not to the end.
    var cursorUnread: Double?

    /// The chats used on a day, also with a model whose price is not known.
    func chats(on day: String) -> [String: ChatUse] { chats.filter { ($0.value.cost[day] ?? 0) > 0 || ($0.value.tokens[day] ?? 0) > 0 } }

    func total(sinceDay day: String) -> TokenTally {
        var sum = TokenTally()
        for (key, tally) in byDay where key >= day { sum.add(tally) }
        return sum
    }

}

/// Reads Claude Code's transcripts in the background, only the lines added since the last
/// read, and keeps the running totals in `~/.claude/notch/usage-ledger.json`.
final class UsageScanner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ai-notch.usage", qos: .utility)
    private let root: URL
    private let ledgerURL: URL
    private var ledger = Ledger()
    private var isRunning = false
    /// Whether this scan changed the ledger: only then is it written and a snapshot sent.
    private var isDirty = false
    private var hasSentSnapshot = false
    /// Recent spend and caches per session, in memory: seeded from the ends of recently written
    /// transcripts at launch, then from each scan's new lines.
    private var live: [String: LiveSpend] = [:]
    /// OpenCode's database and its write-ahead log as last read (size and time of each).
    private var openCodeStamp: [Double]?
    /// Cursor's dashboard, polled at most once a minute; nothing else waits on it.
    private let cursorSource = CursorUsageSource()
    private var cursorStatus: CursorUsageStatus = .off
    private var isPollingCursor = false
    /// There is an API key, and it has read nothing yet.
    private var isKeyWaiting = false
    /// After a poll that got nowhere, no new request until then (further apart each time).
    private var cursorNotBefore = Date.distantPast
    /// The key the ledger was last told of. A newer one may be in use already: it must not go on where the ledger still stands.
    private var cursorTurn = CursorLimitSource.turn
    /// A file untouched this long has written its last reply: its dedupe lists can go.
    /// (Repeats of one reply were at most 538 s apart in 1,169 transcripts.)
    private let settledAfter: Double = 3600
    private let repos = RepoResolver()
    private let prices: PriceBook
    /// Codex's configured `service_tier` (`~/.codex/config.toml`): the tier of a thread that does
    /// not record its own, as logs from before Codex recorded it.
    /// By account: each folder has its own configuration.
    private var codexDefaultTier: [String: String] = [:]
    private let home: URL
    /// The folders of the accounts added in Setup, read beside the tools' own.
    private var folders: [LogFolder]
    private let onUpdate: @Sendable (UsageSnapshot) -> Void

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    static func day(of time: Double) -> String { dayFormatter.string(from: Date(timeIntervalSince1970: time)) }
    static func date(of day: String) -> Date? { dayFormatter.date(from: day) }

    /// `home` and `prices` are a check's own: made-up transcripts, and no price list from the network. `folders`: nil reads
    /// the accounts the user added.
    init(ledger: URL? = nil, home: URL = FileManager.default.homeDirectoryForCurrentUser, folders: [LogFolder]? = nil, prices: PriceBook = PriceBook(),
         onUpdate: @escaping @Sendable (UsageSnapshot) -> Void) {
        self.home = home
        self.folders = folders ?? LogFolder.added(AccountList.load().accounts, home: home.path)
        self.prices = prices
        root = home.appendingPathComponent(".claude/projects")
        // CLAUDE_NOTCH_LEDGER: a dev run (a preview) keeps its totals in a file of its own, never the real ledger.
        ledgerURL = ledger ?? ProcessInfo.processInfo.environment["CLAUDE_NOTCH_LEDGER"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".claude/notch/usage-ledger.json")
        self.onUpdate = onUpdate
    }

    /// One whole scan, now, for a check: the ledger is read, brought up to date and written.
    func scanForCheck() -> UsageSnapshot {
        queue.sync {
            load()
            scan()
            writeLedger()
            return snapshot(scanning: false)
        }
    }

    /// `AINotch --scan-usage <ledger>`: one scan into that ledger file, then a summary on
    /// stdout. A dev check: run it on a copy holding only the archive to time a full rebuild.
    static func scanOnce(ledger: URL) {
        let scanner = UsageScanner(ledger: ledger) { _ in }
        let started = Date()
        var again = 0.0
        scanner.queue.sync {
            scanner.load()
            scanner.scan()
            // A second pass with nothing new: the cost of the scan every 15 seconds.
            let second = Date()
            scanner.scan()
            again = -second.timeIntervalSinceNow
        }
        var byKind: [String: TokenTally] = [:]
        for usage in scanner.ledger.files.values {
            for tally in usage.byDay.values { byKind[usage.kind ?? "claude", default: TokenTally()].add(tally) }
        }
        for models in scanner.ledger.openCode.values { for tally in models.values { byKind["opencode", default: TokenTally()].add(tally) } }
        if let cursor = scanner.ledger.cursor { byKind["cursor", default: TokenTally()].add(cursor.total) }
        for (kind, tally) in byKind.sorted(by: { $0.key < $1.key }) {
            print("\(kind)\t\(tally.total)\t\(String(format: "%.4f", tally.cost))")
        }
        // Claude Code's last 7 days by repository: where each session started (before) and where its replies acted (after).
        let firstDay = Self.day(of: Date().timeIntervalSince1970 - 6 * 86_400)
        var before: [String: Double] = [:], after: [String: Double] = [:]
        for usage in scanner.ledger.files.values where usage.kind == nil {
            let start = usage.tracker.firstCwd.flatMap { ActingRepo.root(of: $0) } ?? usage.tracker.firstCwd ?? ""
            for (day, tally) in usage.byDay where day >= firstDay { before[start, default: 0] += tally.cost }
            for (day, repos) in usage.byDayRepo where day >= firstDay { for (repo, tally) in repos { after[repo, default: 0] += tally.cost } }
        }
        for repo in Set(before.keys).union(after.keys).sorted(by: { (after[$0] ?? 0) + (before[$0] ?? 0) > (after[$1] ?? 0) + (before[$1] ?? 0) }) {
            print("repo7\t\(repo)\t\(String(format: "%.2f", before[repo] ?? 0))\t\(String(format: "%.2f", after[repo] ?? 0))")
        }
        // The last 7 days of AI-written lines, all and by repository as the panes show them.
        let shown = scanner.snapshot(scanning: false)
        for day in shown.lines.keys.filter({ $0 >= firstDay }).sorted() {
            let all = shown.lines[day]!.values.reduce(into: LineTally()) { $0.add($1) }
            print("lines7\t\(day)\t+\(all.added)\t-\(all.removed)\t\(all.files) edits\t\(shown.lines[day]!.keys.filter { !$0.isEmpty }.count) repos")
        }
        var raw = TokenTally(), folded = TokenTally(), rows = Set<String>(), rawRows = Set<String>()
        for repos in scanner.ledger.archiveRepo.values { for (k, t) in repos { raw.add(t); rawRows.insert(k) } }
        for usage in scanner.ledger.files.values { for repos in usage.byDayRepo.values { for (k, t) in repos { raw.add(t); rawRows.insert(k) } } }
        for repos in RepoHome.fold(shown.repoCost, shown.repoHomes, add: { $0.add($1) }).values { for (k, t) in repos { folded.add(t); rows.insert(k) } }
        print("noted\t\(scanner.ledger.repoHomes?.count ?? 0) checkouts on disk")
        print("grouped\t\(rawRows.count) checkouts\t\(rows.count) repositories\ttokens \(raw.total) = \(folded.total)\tcost \(String(format: "%.4f = %.4f", raw.cost, folded.cost))")
        let todayHours = UsageBuckets.hours(of: Self.day(of: Date().timeIntervalSince1970), in: scanner.snapshot(scanning: false).byHour)
        print("hours today\t" + todayHours.map { String($0.total) }.joined(separator: ","))
        for (account, log) in (scanner.ledger.codexLog ?? [:]).sorted(by: { $0.key < $1.key }) {
            print("limits in the logs of \(account)\t\(log.windows.map { "\($0.label) \($0.used)%" }.joined(separator: "\t"))\tplan \(log.plan ?? "-")\tas of \(Int(Date().timeIntervalSince1970 - log.at))s ago")
        }
        let now = Date().timeIntervalSince1970
        for (session, entry) in scanner.live.sorted(by: { ($0.value.lastReplyAt ?? 0) > ($1.value.lastReplyAt ?? 0) }) {
            let rate = entry.perMinute(now: now, since: nil).map { String(format: "$%.3f/min", $0) } ?? "-"
            let cold = entry.coldAt.map { "cache cold in \(Int(($0 - now) / 60))m (ttl \(Int(entry.cacheTTL ?? 0))s)" } ?? "cache -"
            print("live\t\(session.prefix(8))\t\(entry.replies.count) replies\t\(rate)\t\(cold)")
        }
        print("files\t\(scanner.ledger.files.count)\tseconds\t\(String(format: "%.1f", -started.timeIntervalSinceNow - again))\trescan\t\(String(format: "%.3f", again))")
    }

    func start() {
        queue.async { [self] in
            load()
            scan()
            pollCursor()
        }
        Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.queue.async { self?.scan() }
        }.tolerance = 1.5
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.queue.async { self?.pollCursor() }
        }.tolerance = 6
    }

    private func load() {
        defer {
            if ledger.codexLog == nil { ledger.codexLog = backfillCodexLimits() }
            seedLive()
        }
        guard let data = try? Data(contentsOf: ledgerURL) else { return }
        if let saved = try? JSONDecoder().decode(Ledger.self, from: data), saved.version == Ledger.currentVersion {
            ledger = saved
            indexReplies()
            onUpdate(snapshot(scanning: true))
        } else if let saved = try? JSONDecoder().decode(ArchiveOnly.self, from: data) {
            // An older format is rebuilt from the transcripts, but the totals of transcripts
            // already deleted exist nowhere else: they carry over.
            ledger.archive = saved.archive ?? [:]
            ledger.archiveLines = saved.archiveLines ?? [:]
            ledger.archiveRepo = saved.archiveRepo ?? [:]
            ledger.archiveReplies = saved.archiveReplies ?? [:]
            ledger.archiveCopied = saved.archiveCopied ?? Data()
            indexReplies()
            ledger.cursor = saved.cursor
            ledger.repoHomes = saved.repoHomes
            // Worktrees removed since: their transcripts still name them, the disk no longer says they were checkouts.
            formerRoots = Set(saved.files?.values.flatMap(\.roots) ?? []).filter { !$0.isEmpty && !FileManager.default.fileExists(atPath: $0 + "/.git") }
        }
    }

    /// A rescan now, off the main thread (the dashboard's Refresh).
    func scanNow() { queue.async { [self] in scan() } }

    /// An account was added or removed.
    func setFolders(_ next: [LogFolder]) {
        queue.async { [self] in
            guard next != folders else { return }
            folders = next
            scan()
        }
    }

    /// An account that was removed takes its chats out of the totals. Nothing of it goes to the archive, so adding the folder
    /// again counts it once.
    private func dropRemoved() {
        let known = Set(folders.map(\.account))
        let gone = ledger.files.filter { $0.value.account.map { !known.contains($0) } ?? false }
        guard !gone.isEmpty else { return }
        for path in gone.keys { ledger.files[path] = nil }
        var lost = Set<ReplyIndex.Key>()
        for (path, usage) in gone {
            let replies = usage.replies.map(ReplyIndex.keys) ?? []
            index.release(replies, of: path)
            lost.formUnion(replies.filter { index.owner(of: $0) == nil })
        }
        recountFiles(holding: lost)
        // A copy of one of its Codex logs counts the part they share from now on.
        let names = Set(gone.filter { $0.value.kind == "codex" }.keys.map { ($0 as NSString).lastPathComponent })
        for (path, usage) in ledger.files where usage.copiedBytes != nil && names.contains((path as NSString).lastPathComponent) { recount.insert(path) }
        ledger.codexLog = ledger.codexLog?.filter { $0.key == AccountTool.codex.rawValue || known.contains($0.key) }
        isDirty = true
    }

    /// Replies nobody counts now: a file that left one to another counts it.
    private func recountFiles(holding lost: Set<ReplyIndex.Key>) {
        guard !lost.isEmpty else { return }
        for (path, usage) in ledger.files where usage.copied.map({ !lost.isDisjoint(with: ReplyIndex.keys($0)) }) == true { recount.insert(path) }
    }

    private func scan() {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        prices.waitForFirstLoad()

        for (account, folder) in [(AccountTool.codex.rawValue, home.appendingPathComponent(".codex").path)] + folders.filter({ $0.tool == .codex }).map({ ($0.account, ($0.path as NSString).deletingLastPathComponent) }) {
            if let config = try? String(contentsOfFile: folder + "/config.toml", encoding: .utf8),
               let line = config.split(separator: "\n").first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("service_tier") }),
               let value = line.split(separator: "=").last?.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) {
                codexDefaultTier[account] = value
            }
        }
        dropRemoved()
        var seen = Set<String>()
        // An added folder that can't be reached now (a disk that is away) keeps what was read of it.
        let away = Set(folders.filter { !FileManager.default.fileExists(atPath: $0.path) }.map(\.account))
        if !away.isEmpty { seen.formUnion(ledger.files.filter { $0.value.account.map(away.contains) ?? false }.keys) }
        // Parsing leaves autoreleased objects behind; one pool per file keeps a rebuild's peak
        // to the largest file instead of the sum of them all.
        for (path, sessionId, isAgent, account) in transcripts() {
            seen.insert(path)
            autoreleasepool { read(path, sessionId: sessionId, isAgent: isAgent, kind: nil, account: account) }
        }
        // By name, which holds the thread: where a log of that name was first.
        codexByName = [:]
        for (path, account) in codexLogs() {
            seen.insert(path)
            let name = (path as NSString).lastPathComponent
            if codexByName[name] == nil { codexByName[name] = path } else if Self.isSameFile(path, codexByName[name]!) { continue }
            autoreleasepool { read(path, sessionId: name, isAgent: false, kind: "codex", account: account) }
        }
        for path in qwenLogs() {
            seen.insert(path)
            autoreleasepool { read(path, sessionId: (path as NSString).lastPathComponent, isAgent: false, kind: "qwen") }
        }
        // A file whose replies turned out to be another's is counted anew without them.
        while let path = recount.popFirst() {
            guard let known = ledger.files[path], seen.contains(path) else { continue }
            autoreleasepool { read(path, sessionId: known.sessionId, isAgent: known.isAgent, kind: known.kind, account: known.account, anew: true) }
        }
        readOpenCode()
        archiveReplies(of: ledger.files.keys.filter { !seen.contains($0) })
        // A transcript that is gone leaves its daily totals behind in the archive.
        for (path, usage) in ledger.files where !seen.contains(path) {
            for (day, tally) in usage.byDay { ledger.archive[day, default: TokenTally()].add(tally) }
            for (day, repos) in usage.byDayLines {
                for (repo, lines) in repos { ledger.archiveLines[day, default: [:]][repo, default: LineTally()].add(lines) }
            }
            for (day, repos) in usage.byDayRepo {
                for (repo, tally) in repos { ledger.archiveRepo[day, default: [:]][repo, default: TokenTally()].add(tally) }
            }
            ledger.files[path] = nil
            isDirty = true
        }
        publish()
    }

    /// Who counts each reply that is in a transcript, from what the ledger says each file counted.
    private var index = ReplyIndex()
    /// Files to read again from their start: a reply they counted is another's, or one they left out is nobody's now.
    private var recount: Set<String> = []
    /// Claude Code deletes a chat 30 days after its last use, so a copy that is still to be read turns up well before.
    private static let keepGoneDays = 30

    private func indexReplies() {
        index = ReplyIndex()
        index.reserve(ledger.files.values.reduce(0) { $0 + ($1.replies?.count ?? 0) } / 6)
        for data in Array(ledger.archiveReplies.values) + [ledger.archiveCopied] { for key in ReplyIndex.keys(data) { index.set(key, .archive) } }
        for (path, usage) in ledger.files { for key in usage.replies.map(ReplyIndex.keys) ?? [] { index.set(key, .file(path)) } }
    }

    /// Files are gone and their totals go to the archive: what they counted stays counted there.
    private func archiveReplies(of gone: [String]) {
        let now = Date().timeIntervalSince1970
        let oldest = Self.day(of: now - Double(Self.keepGoneDays) * 86_400)
        for path in gone {
            guard let data = ledger.files[path]?.replies else { continue }
            ledger.archiveReplies[Self.day(of: now), default: Data()].append(data)
            for key in ReplyIndex.keys(data) { index.set(key, .archive) }
        }
        let past = ledger.archiveReplies.keys.filter { $0 < oldest }
        guard !past.isEmpty else { return }
        let left = Set(gone)
        let copied = Set(ledger.files.filter { !left.contains($0.key) }.values.flatMap { $0.copied.map(ReplyIndex.keys) ?? [] })
        for day in past {
            for key in ReplyIndex.keys(ledger.archiveReplies.removeValue(forKey: day)!) {
                if copied.contains(key) { ReplyIndex.append(key, to: &ledger.archiveCopied) } else { index.release([key], of: nil) }
            }
        }
        isDirty = true
    }

    private func rank(_ path: String, _ usage: FileUsage) -> ReplyIndex.Rank? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        // A tool's own folder comes before an added one, whatever a copy says of its age: its chats are counted whole.
        return .init(began: (usage.firstAt ?? .infinity) + (usage.account == nil ? 0 : 1e12), isAgent: usage.isAgent,
                     made: Double(info.st_birthtimespec.tv_sec) + Double(info.st_birthtimespec.tv_nsec) / 1e9, path: path)
    }

    /// Whether this file counts the reply. A copy is noted, and a file that counted it wrongly is read again.
    private func counts(_ key: ReplyIndex.Key, in path: String, _ usage: inout FileUsage) -> Bool {
        switch index.owner(of: key) {
        case .file(path): return true
        case nil: break
        case .file(let other):
            // Gone since it was counted: the archive is about to take it, count and all.
            if let known = ledger.files[other], let theirs = rank(other, known), let mine = rank(path, usage), mine < theirs {
                recount.insert(other)
                break
            }
            fallthrough
        case .archive:
            if usage.copied.map({ ReplyIndex.keys($0.suffix(6)).first != key }) ?? true { ReplyIndex.append(key, to: &usage.copied) }
            return false
        }
        index.set(key, .file(path))
        ReplyIndex.append(key, to: &usage.replies)
        return true
    }

    /// Writes the ledger and sends a snapshot when something changed.
    private func publish() {
        // First: it notes each checkout's repository in the ledger, which is then written with it.
        let update = isDirty || !hasSentSnapshot ? snapshot(scanning: false) : nil
        if isDirty { unsavedSince = unsavedSince ?? Date() }
        // The whole ledger is one file, about 15 MB and growing: written at most every `Self.minWriteGap` seconds
        // while it changes, and at once on quit or sleep (`flush`). A crash loses at most that much; the scan reads
        // the transcripts again from the offsets the saved ledger holds.
        if let since = unsavedSince, Self.shouldWrite(unsavedSince: since, lastWrite: lastWrite, now: Date()) { writeLedger() }
        if let update { onUpdate(update) }
        hasSentSnapshot = true
        isDirty = false
    }

    /// Only `scripts/dev/compare-ccusage.py` and the usage-reporting agent read the file from outside, for totals per
    /// day: they may be ten minutes behind. The app itself shows the numbers it holds, not the file.
    static let minWriteGap: TimeInterval = 600
    private var unsavedSince: Date?
    private var lastWrite = Date.distantPast

    /// Whether a ledger changed since `unsavedSince` is written now: the first write at once,
    /// then no sooner than `minWriteGap` after the last one.
    static func shouldWrite(unsavedSince: Date?, lastWrite: Date, now: Date, gap: TimeInterval = minWriteGap) -> Bool {
        unsavedSince != nil && now.timeIntervalSince(lastWrite) >= gap
    }

    private func writeLedger() {
        if let data = try? JSONEncoder().encode(ledger) {
            try? data.write(to: ledgerURL, options: .atomic)
        }
        unsavedSince = nil
        lastWrite = Date()
    }

    /// Whether the ledger's file, where there is one, now has a copy beside it.
    private func keepLedgerCopy() -> Bool {
        guard FileManager.default.fileExists(atPath: ledgerURL.path) else { return true }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.dateFormat = "yyyyMMdd-HHmmss"
        let name = ledgerURL.lastPathComponent + ".bak-cursor-key-" + stamp.string(from: Date()), folder = ledgerURL.deletingLastPathComponent()
        var copy = folder.appendingPathComponent(name), number = 2
        while FileManager.default.fileExists(atPath: copy.path) { copy = folder.appendingPathComponent("\(name)-\(number)"); number += 1 }
        return (try? FileManager.default.copyItem(at: ledgerURL, to: copy)) != nil
    }

    /// Writes a ledger not yet saved (quit, sleep).
    /// Waits at most 3 seconds, so a scan in progress cannot hold up quitting.
    func flush() {
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            if unsavedSince != nil { writeLedger() }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 3)
    }

    /// Reads Cursor's newest usage events (all of its history the first time, in chunks), then
    /// folds them into the ledger. The request runs off this queue; only the merge comes back.
    private func pollCursor() {
        guard !isPollingCursor, Date() >= cursorNotBefore else { return }
        guard CursorUsageSource.isInstalled else {
            setCursorStatus(.off)
            return
        }
        isPollingCursor = true
        let state = ledger.cursor ?? CursorLedger()
        let first = state.nextRequest()
        let cutoff = first.cutoff
        let pages = state.complete ? 40 : 20
        let turn = cursorTurn
        Task.detached(priority: .utility) { [self, cursorSource] in
            let poll = await cursorSource.poll(from: first.page, stopBefore: cutoff, maxPages: pages, held: state, turn: turn)
            queue.async { self.mergeCursor(poll, cutoff: cutoff) }
        }
    }

    private func mergeCursor(_ poll: CursorUsageSource.Poll, cutoff: Double?) {
        isPollingCursor = false
        if let key = poll.key { return mergeByKey(key.reading, turn: key.turn, poll.status) }
        isKeyWaiting = false
        var state = ledger.cursor ?? CursorLedger()
        let outcome = state.take(poll.events, nextPage: poll.nextPage, ok: poll.status == .ok, cutoff: cutoff,
                                 repeated: poll.repeated, pageFailed: poll.pageFailed)
        if outcome.changed || ledger.cursor != state {
            ledger.cursor = state
            isDirty = true
        }
        if outcome.stalled, !outcome.gaveUp {
            // Two, four, eight minutes between tries.
            cursorNotBefore = Date().addingTimeInterval(60 * Double(1 << min(state.failures, 4)) - 5)
        } else {
            cursorNotBefore = .distantPast
        }
        var status = poll.status
        if outcome.gaveUp {
            status = .ok
        } else if poll.repeated || (outcome.stalled && status == .ok) {
            status = .unavailable(CursorUsageSource.repeatedReason + (state.complete ? "" : "; retrying"))
        }
        let statusChanged = effectiveCursorStatus(status) != effectiveCursorStatus(cursorStatus)
        cursorStatus = status
        if isDirty { publish() } else if statusChanged { onUpdate(snapshot(scanning: false)) }
        // More pages to read and Cursor is answering: go on now, not in a minute.
        if outcome.goOn { pollCursor() }
    }

    /// What the API key gave, or why it gave nothing.
    private func mergeByKey(_ reading: CursorKeyReading, turn: Int, _ status: CursorUsageStatus) {
        // Another key since it was asked: nothing of it counts.
        guard turn == CursorLimitSource.turn else { return }
        cursorNotBefore = .distantPast
        if reading.tells {
            var state = ledger.cursor ?? CursorLedger()
            // The first time, the file as it was is kept beside it, and the ledger is written at once: with the floor.
            if state.byKey != true {
                guard keepLedgerCopy() else {
                    cursorNotBefore = Date().addingTimeInterval(900)
                    isKeyWaiting = true
                    return setCursorStatus(.unavailable("The usage file could not be copied first, so nothing was added"))
                }
                lastWrite = .distantPast
            }
            state.take(reading)
            if ledger.cursor != state {
                ledger.cursor = state
                isDirty = true
            }
        }
        if case .unavailable(let why) = status { isKeyWaiting = ledger.cursor?.byKey != true && !CursorUsageSource.isForGood(why) } else { isKeyWaiting = false }
        let statusChanged = effectiveCursorStatus(status) != effectiveCursorStatus(cursorStatus)
        cursorStatus = status
        if isDirty { publish() } else if statusChanged { onUpdate(snapshot(scanning: false)) }
        // More pages to read and Cursor is answering: go on now, not in a minute.
        if status == .ok, reading.run != nil { pollCursor() }
    }

    /// The API key was saved, replaced or removed. Written at once, or a restart would go on with what the old one had.
    func cursorKeyChanged() {
        let turn = CursorLimitSource.turn
        queue.async { [self] in
            cursorTurn = turn
            cursorNotBefore = .distantPast
            guard var state = ledger.cursor else { return }
            state.keyChanged()
            guard ledger.cursor != state else { return }
            ledger.cursor = state
            isDirty = true
            writeLedger()
        }
    }

    /// Read fine, but with part of the history left out: the panel keeps saying so.
    private func effectiveCursorStatus(_ status: CursorUsageStatus) -> CursorUsageStatus {
        status == .ok && ledger.cursor?.partial == true ? .partial : status
    }

    private func setCursorStatus(_ status: CursorUsageStatus) {
        guard cursorStatus != status else { return }
        cursorStatus = status
        onUpdate(snapshot(scanning: false))
    }

    /// `--cursor-usage-run <copy of a ledger>`: Cursor's part of the scan alone, as the app does it, into that file; then what
    /// changed in it. Never the app's own ledger. `--key-changed`: first the key was changed in Setup. `--key-changes-in <s>`: that
    /// happens while it reads. `--key-changes-at-poll before|after`: just then, while
    /// the scanner's queue is held as by a scan. `--polls <n>`: that many, one after the other, and `--minute <s>`: the waits
    /// between them in a test.
    static func readCursorOnce(ledger: URL, _ args: [String] = []) -> Int32 {
        guard ledger.resolvingSymlinksInPath() != FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/notch/usage-ledger.json").resolvingSymlinksInPath(),
              FileManager.default.fileExists(atPath: ledger.path) else { print("needs a copy of a ledger"); return 2 }
        let scanner = UsageScanner(ledger: ledger, home: ledger.deletingLastPathComponent(), folders: []) { _ in }
        func number(_ name: String) -> Double? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } }
        let change: @Sendable () -> Void = { CursorLimitSource.forget(); scanner.cursorKeyChanged() }
        let changesAt = args.firstIndex(of: "--key-changes-at-poll").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        CursorUsageSource.minute = number("--minute") ?? 60
        let before = scanner.queue.sync { scanner.load(); return scanner.ledger.cursor ?? CursorLedger() }
        if args.contains("--key-changed") { change() }
        if let wait = number("--key-changes-in") { DispatchQueue.global().asyncAfter(deadline: .now() + wait, execute: change) }
        for poll in 0..<Int(number("--polls") ?? 1) {
            if poll > 0 { usleep(UInt32(CursorUsageSource.minute * 1_000_000)) }
            scanner.queue.sync {
                if poll == 0, changesAt == "before" { change() }
                scanner.pollCursor()
                if poll == 0, changesAt == "after" { change() }
            }
            while scanner.queue.sync(execute: { scanner.isPollingCursor }) { usleep(50_000) }
        }
        let (after, status) = scanner.queue.sync { scanner.writeLedger(); return (scanner.ledger.cursor ?? CursorLedger(), scanner.effectiveCursorStatus(scanner.cursorStatus)) }
        print("status: \(status)\nrequests: \(before.events) before, \(after.events) now\nby key: \(after.byKey == true ? "yes" : "no")")
        for day in Set(before.byDay.keys).union(after.byDay.keys).sorted() where before.byDay[day] != after.byDay[day] {
            func sum(_ l: CursorLedger) -> String { let t = (l.byDay[day] ?? [:]).values.reduce(into: TokenTally()) { $0.add($1) }; return "\(t.total) tokens $\(String(format: "%.2f", t.cost))" }
            print("changed: \(day), \(sum(before)) before, \(sum(after)) now")
        }
        return 0
    }

    /// Every main transcript (`<project>/<session>.jsonl`) and subagent transcript, each with the session that started
    /// it: `<project>/<session>/subagents/agent-*.jsonl`, and a workflow's in folders below (`…/workflows/<run>/`).
    /// The added accounts' after Claude Code's own, each with its account.
    private func transcripts() -> [(String, String, Bool, String?)] {
        var found: [(String, String, Bool, String?)] = []
        for (root, account) in [(root, nil)] + folders.filter({ $0.tool == .claude }).map({ (URL(fileURLWithPath: $0.path), Optional($0.account)) }) {
            for project in listing(root) {
                for entry in listing(project) {
                    if entry.pathExtension == "jsonl" {
                        found.append((entry.path, entry.deletingPathExtension().lastPathComponent, false, account))
                    } else {
                        for file in agentLogs(entry.appendingPathComponent("subagents")) { found.append((file.path, entry.lastPathComponent, true, account)) }
                    }
                }
            }
        }
        return found
    }

    /// A workflow's `journal.jsonl` lists what it ran and holds no reply.
    private func agentLogs(_ folder: URL, depth: Int = 0) -> [URL] {
        listing(folder).flatMap { entry -> [URL] in
            if entry.pathExtension == "jsonl" { return entry.lastPathComponent == "journal.jsonl" ? [] : [entry] }
            return entry.pathExtension.isEmpty && depth < 4 ? agentLogs(entry, depth: depth + 1) : []
        }
    }

    /// A folder's entries, read again only when the folder itself changed (an entry added or
    /// removed moves its modification time; a file growing inside does not). About 600 folders are
    /// walked every 15 s, nearly all unchanged.
    private var listings: [String: (mtime: Double, entries: [URL])] = [:]
    private func listing(_ folder: URL) -> [URL] {
        var info = stat()
        guard stat(folder.path, &info) == 0 else { listings[folder.path] = nil; return [] }
        let mtime = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        // A change within the last two seconds may not be complete: read it again next time.
        if let hit = listings[folder.path], hit.mtime == mtime { return hit.entries }
        // By path: the call that takes a URL does not follow a folder that is a link.
        let entries = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { folder.appendingPathComponent($0, isDirectory: false) }
        if Date().timeIntervalSince1970 - mtime > 2 { listings[folder.path] = (mtime, entries) } else { listings[folder.path] = nil }
        return entries
    }

    /// Codex's session logs: `~/.codex/sessions/<year>/<month>/<day>/*.jsonl`, then those of the added accounts.
    private func codexLogs() -> [(String, String?)] {
        // An added folder can be a link; the walk does not follow one it starts at.
        ([(home.appendingPathComponent(".codex/sessions"), nil)] + folders.filter { $0.tool == .codex }.map { (URL(fileURLWithPath: RealPath.of($0.path)), Optional($0.account)) }).flatMap { root, account -> [(String, String?)] in
            guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
            return walker.compactMap { ($0 as? URL).flatMap { $0.pathExtension == "jsonl" ? ($0.path, account) : nil } }
        }
    }

    private var codexByName: [String: String] = [:]
    private static func isSameFile(_ a: String, _ b: String) -> Bool {
        var x = stat(), y = stat()
        return stat(a, &x) == 0 && stat(b, &y) == 0 && x.st_dev == y.st_dev && x.st_ino == y.st_ino
    }

    /// How many bytes two logs share from their start, up to a whole line: a folder copied for a second account holds the first one's logs.
    private static func shared(_ a: String, _ b: String) -> UInt64 {
        guard let x = FileHandle(forReadingAtPath: a), let y = FileHandle(forReadingAtPath: b) else { return 0 }
        defer { try? x.close(); try? y.close() }
        var same: UInt64 = 0, line: UInt64 = 0
        while true {
            let isDone: Bool = autoreleasepool {
                let p = (try? x.read(upToCount: chunkSize)) ?? Data(), q = (try? y.read(upToCount: chunkSize)) ?? Data()
                let n = min(p.count, q.count)
                let equal = p.prefix(n) == q.prefix(n) ? n : zip(p, q).prefix { $0 == $1 }.count
                if let end = p.prefix(equal).lastIndex(of: 0x0A) { line = same + UInt64(p.distance(from: p.startIndex, to: end)) + 1 }
                same += UInt64(equal)
                return equal < chunkSize
            }
            if isDone { return line }
        }
    }

    /// Qwen Code's chats: `~/.qwen/projects/<project>/chats/*.jsonl`.
    private func qwenLogs() -> [String] {
        let root = home.appendingPathComponent(".qwen/projects")
        var found: [String] = []
        for project in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            let chats = project.appendingPathComponent("chats")
            for file in (try? FileManager.default.contentsOfDirectory(at: chats, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "jsonl" {
                found.append(file.path)
            }
        }
        return found
    }

    private func fresh(_ sessionId: String, _ isAgent: Bool, _ kind: String?, _ account: String?) -> FileUsage {
        var usage = FileUsage(sessionId: sessionId, isAgent: isAgent)
        usage.kind = kind
        usage.account = account
        if let kind { usage.entrypoint = kind }
        return usage
    }

    /// Whether `id` was counted already in this log; remembers the last 64.
    private func isRepeat(_ id: String, in usage: inout FileUsage) -> Bool {
        var seen = usage.seenIds ?? []
        if seen.contains(id) { return true }
        seen.append(id)
        if seen.count > 64 { seen.removeFirst(seen.count - 64) }
        usage.seenIds = seen
        return false
    }

    private func count(_ tally: TokenTally, model: String, at time: Double, into usage: inout FileUsage) {
        if usage.firstAt == nil { usage.firstAt = time }
        let day = Self.day(of: time)
        usage.byDay[day, default: TokenTally()].add(tally)
        usage.byDayModel[day, default: [:]][model, default: TokenTally()].add(tally)
        var noRepo: [String: [String: TokenTally]] = [:]
        UsageBuckets.add(tally, at: time, repo: nil, byHour: &usage.byHour, byDayRepo: &noRepo)
    }

    /// A tally priced from the list: on Codex's tier, at the long-request rate past 272K input.
    private func priced(_ tally: TokenTally, model: String, tier: String?, inputTotal: Int) -> TokenTally {
        var tally = tally
        guard let rate = prices.rate(model) else { return tally }
        let isLong = inputTotal > 272_000
        tally.cost = Double(tally.input) * rate.price("input", tier: tier, isLong: isLong)
            + Double(tally.cacheRead) * rate.price("cacheRead", tier: tier, isLong: isLong)
            + Double(tally.cacheWrite) * rate.price("cacheWrite", tier: tier, isLong: isLong)
            + Double(tally.output) * rate.price("output", tier: tier, isLong: isLong)
        return tally
    }

    /// A Qwen Code reply's `usageMetadata`: its prompt counts the cached part too, and the reply
    /// is the rest of the total.
    private func takeQwen(_ line: Data.SubSequence, into usage: inout FileUsage) {
        guard line.range(of: Data("\"usageMetadata\"".utf8)) != nil,
              let entry = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
              let meta = entry["usageMetadata"] as? [String: Any] ?? (entry["message"] as? [String: Any])?["usageMetadata"] as? [String: Any],
              let stamp = entry["timestamp"] as? String, let time = ISODate.exact(stamp)?.timeIntervalSince1970 else { return }
        if let id = entry["uuid"] as? String, isRepeat(id, in: &usage) { return }
        let prompt = meta["promptTokenCount"] as? Int ?? 0
        let cached = meta["cachedContentTokenCount"] as? Int ?? 0
        let total = meta["totalTokenCount"] as? Int ?? prompt + (meta["candidatesTokenCount"] as? Int ?? 0)
        var tally = TokenTally()
        tally.input = max(0, prompt - cached)
        tally.cacheRead = cached
        tally.output = max(0, total - prompt)
        guard tally.total > 0 else { return }
        let model = entry["model"] as? String ?? "qwen"
        count(priced(tally, model: model, tier: nil, inputTotal: prompt), model: model, at: time, into: &usage)
    }

    private func read(_ path: String, sessionId: String, isAgent: Bool, kind: String?, account: String? = nil, anew: Bool = false) {
        // A file the ledger already holds, not grown and not yet settled, needs no open: one stat
        // (about 5,000 files are checked every 15 s, most of them long finished).
        if !anew, let known = ledger.files[path] {
            var info = stat()
            if stat(path, &info) == 0, UInt64(info.st_size) == known.offset {
                let mtime = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
                if !Self.hasDedupeLists(known) || Date().timeIntervalSince1970 - mtime <= settledAfter { return }
            }
        }
        var usage = ledger.files[path] ?? fresh(sessionId, isAgent, kind, account)
        guard let handle = FileHandle(forReadingAtPath: path) else { return }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        var former: [ReplyIndex.Key] = []
        if size > 0, anew || size < usage.offset { // rewritten
            former = usage.replies.map(ReplyIndex.keys) ?? []
            index.release(former, of: path)
            usage = fresh(sessionId, isAgent, kind, account)
        }
        guard size > usage.offset else {
            if ledger.files[path] != nil, Self.hasDedupeLists(usage), Self.age(handle) > settledAfter {
                usage.recent = [:]
                usage.recentOrder = []
                usage.seenIds = nil
                usage.pendingEdits = nil
                usage.othersEdits = nil
                ledger.files[path] = usage
                isDirty = true
            }
            return
        }
        isDirty = true
        if usage.kind == "codex", usage.offset == 0 {
            // Whether the log has per-response records at all decides how it is counted, and the
            // first records can come after a replayed history's totals, so look before reading.
            if Self.contains(handle, Data("\"token_usage_record\"".utf8)) { usage.codexUsesRecords = true }
            if account != nil, let first = codexByName[sessionId], first != path { usage.copiedBytes = Self.shared(path, first) }
        }
        try? handle.seek(toOffset: usage.offset)

        var pending = Data()
        var isDone = false
        while !isDone {
            autoreleasepool {
                guard let chunk = try? handle.read(upToCount: Self.chunkSize), !chunk.isEmpty else {
                    isDone = true
                    return
                }
                pending.append(chunk)
                // Only whole lines: a line still being written is read next time.
                guard let lastNewline = pending.lastIndex(of: 0x0A) else { return }
                let complete = pending[pending.startIndex...lastNewline]
                for line in complete.split(separator: 0x0A) {
                    switch usage.kind {
                    case "codex": takeCodex(line, isCopy: usage.offset + UInt64(line.startIndex - complete.startIndex) < usage.copiedBytes ?? 0, into: &usage)
                    case "qwen": takeQwen(line, into: &usage)
                    default: take(line, of: path, into: &usage)
                    }
                }
                usage.offset += UInt64(complete.count)
                pending = Data(pending[pending.index(after: lastNewline)...])
            }
        }
        ledger.files[path] = usage
        // Replies it no longer holds: a file that left one to it counts it now.
        recountFiles(holding: Set(former.filter { index.owner(of: $0) == nil }))
    }

    private static let chunkSize = 4 << 20

    private static func hasDedupeLists(_ usage: FileUsage) -> Bool {
        !usage.recent.isEmpty || !usage.recentOrder.isEmpty || !(usage.seenIds ?? []).isEmpty
    }

    /// Seconds since the open file was last written.
    private static func age(_ handle: FileHandle) -> Double {
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0 else { return 0 }
        let mtime = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        return Date().timeIntervalSince1970 - mtime
    }

    /// Whether the file holds `needle`, read a chunk at a time (a Codex log can pass 400 MB).
    private static func contains(_ handle: FileHandle, _ needle: Data) -> Bool {
        try? handle.seek(toOffset: 0)
        var carry = Data()
        while true {
            let found: Bool? = autoreleasepool {
                guard let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty else { return nil }
                var window = carry
                window.append(chunk)
                if window.range(of: needle) != nil { return true }
                // A match can straddle two chunks.
                carry = Data(window.suffix(needle.count - 1))
                return false
            }
            guard let found else { return false }
            if found { return true }
        }
    }

    private func take(_ line: Data.SubSequence, of path: String, into usage: inout FileUsage) {
        // Most lines carry no usage; a byte search is far cheaper than parsing them.
        let wantsStart = usage.firstAt == nil || usage.entrypoint == nil
        let isEdit = line.range(of: Data("\"toolUseResult\"".utf8)) != nil && line.range(of: Data("\"filePath\"".utf8)) != nil
        let endsEdit = usage.pendingEdits?.isEmpty == false && line.range(of: Data("\"tool_result\"".utf8)) != nil
        guard wantsStart || isEdit || endsEdit || line.range(of: Data("\"usage\"".utf8)) != nil else { return }
        guard let entry = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { return }
        let time = (entry["timestamp"] as? String).flatMap { ISODate.exact($0) }?.timeIntervalSince1970
        if usage.firstAt == nil, let time { usage.firstAt = time }
        if usage.entrypoint == nil, let entrypoint = entry["entrypoint"] as? String { usage.entrypoint = entrypoint }
        let lineCwd = entry["cwd"] as? String
        usage.tracker.noteCwd(lineCwd, resolve: resolveRoot)
        // A call's result: the recorded patch counts when there is one, else the call itself.
        let results = isEdit || endsEdit ? EditLines.results((entry["message"] as? [String: Any])?["content"]) : []
        let ended = results.compactMap { r in usage.pendingEdits?.removeValue(forKey: r.id).map { (call: $0, result: r) } }
        if isEdit, let time, let result = entry["toolUseResult"] as? [String: Any], let file = result["filePath"] as? String,
           let (added, removed) = Self.lineCounts(result) {
            if results.contains(where: { r in usage.othersEdits?.contains(r.id) == true }) {
                usage.othersEdits?.removeAll { id in results.contains { $0.id == id } }
                return
            }
            let repo = repoRoot(ofFile: file)
            usage.byDayLines[Self.day(of: time), default: [:]][repo, default: LineTally()]
                .add(LineTally(added: added, removed: removed, files: 1))
            return
        }
        if let time {
            for (call, result) in ended where EditLines.counts(call, isError: result.isError, text: result.text) && call.added + call.removed > 0 {
                usage.byDayLines[Self.day(of: time), default: [:]][repoRoot(ofFile: call.file), default: LineTally()]
                    .add(LineTally(added: call.added, removed: call.removed, files: 1))
            }
        }
        guard entry["type"] as? String == "assistant" else { return }
        // A reply another file counts: neither its tokens nor its edits are this one's, but it moved the agent.
        if let message = entry["message"] as? [String: Any], message["usage"] is [String: Any], let id = message["id"] as? String,
           (message["model"] as? String)?.hasPrefix("<") == false, time != nil,
           !counts(ReplyIndex.key(message: id, request: entry["requestId"] as? String), in: path, &usage) {
            usage.tracker.noteToolUses(message["content"] as? [[String: Any]] ?? [], lineCwd: lineCwd, resolve: resolveRoot)
            // A folder copied for a second account holds the first one's chats: their edits are counted there too.
            if usage.account != nil {
                let calls = (message["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "tool_use" }.compactMap { $0["id"] as? String }
                if !calls.isEmpty { usage.othersEdits = Array(((usage.othersEdits ?? []) + calls).suffix(64)) }
            }
            return
        }
        for block in (entry["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? [] where block["type"] as? String == "tool_use" {
            if let id = block["id"] as? String, let call = EditLines.call(tool: block["name"] as? String, input: block["input"] as? [String: Any] ?? [:]) {
                usage.pendingEdits = (usage.pendingEdits ?? [:]).merging([id: call]) { $1 }
            }
        }
        guard let message = entry["message"] as? [String: Any],
              let counts = message["usage"] as? [String: Any],
              let model = message["model"] as? String, !model.hasPrefix("<"),
              let time else { return }
        let id = message["id"] as? String ?? (entry["uuid"] as? String ?? UUID().uuidString)
        let tally = Pricing.tally(model: model, usage: counts)
        let day = Self.day(of: time)
        // The repository this reply belongs to: where the agent acted before it wrote this reply (a reply repeated
        // per content block keeps the repository of its first block, so one request lands in one repository).
        var repo = usage.tracker.repo(lineCwd: lineCwd, resolve: resolveRoot)
        if let earlier = usage.recent[id] {
            usage.byDay[earlier.day, default: TokenTally()].add(earlier.tally, sign: -1)
            usage.byDayModel[earlier.day, default: [:]][earlier.model, default: TokenTally()].add(earlier.tally, sign: -1)
            repo = earlier.repo ?? repo
            UsageBuckets.add(earlier.tally, at: earlier.time ?? time, repo: earlier.repo ?? repo, sign: -1, byHour: &usage.byHour, byDayRepo: &usage.byDayRepo)
        } else {
            usage.recentOrder.append(id)
            if usage.recentOrder.count > 16 { usage.recent[usage.recentOrder.removeFirst()] = nil }
        }
        usage.recent[id] = FileUsage.Recent(day: day, model: model, tally: tally, time: time, repo: repo)
        usage.byDay[day, default: TokenTally()].add(tally)
        usage.byDayModel[day, default: [:]][model, default: TokenTally()].add(tally)
        UsageBuckets.add(tally, at: time, repo: repo, byHour: &usage.byHour, byDayRepo: &usage.byDayRepo)
        // Then what this reply did moves the agent.
        usage.tracker.noteToolUses(message["content"] as? [[String: Any]] ?? [], lineCwd: lineCwd, resolve: resolveRoot)
        noteLive(session: usage.sessionId, isAgent: usage.isAgent, id: id, time: time, cost: tally.cost, counts: counts)
    }

    /// The repository root of a folder or a file's folder, remembered (a scan reads millions of lines).
    private var rootCache: [String: String?] = [:]
    /// During a rebuild: checkouts the old ledger knew that are gone from the disk.
    private var formerRoots: Set<String> = []
    private func repoRoot(ofFile file: String) -> String { RepoHome.checkout(of: file, found: repos.root(of: file), former: formerRoots) ?? "" }
    private func repoRoot(ofFolder folder: String) -> String? {
        if let known = rootCache[folder] { return known }
        let root = RepoHome.checkout(of: folder, found: ActingRepo.root(of: folder), former: formerRoots)
        rootCache[folder] = .some(root)
        return root
    }
    private lazy var resolveRoot: RepoTracker.Resolve = { [unowned self] in self.repoRoot(ofFolder: $0) }

    /// A reply of the last minutes: its cost toward the session's burn rate, and, on the main
    /// thread, its time and cache lifetime (1 hour if it wrote to the 1-hour cache, else 5 minutes).
    private func noteLive(session: String, isAgent: Bool, id: String, time: Double, cost: Double, counts: [String: Any]) {
        let now = Date().timeIntervalSince1970
        // The cache lives up to an hour after a reply; the burn rate looks at a quarter of that.
        guard time > now - 4200 else { return }
        var entry = live[session] ?? LiveSpend()
        if time > now - LiveSpend.window { entry.replies[id] = LiveSpend.SpendPoint(time: time, cost: cost) }
        if !isAgent, time >= (entry.lastReplyAt ?? 0) {
            entry.lastReplyAt = time
            let creation = counts["cache_creation"] as? [String: Any]
            let oneHour = LimitsFile.number(creation?["ephemeral_1h_input_tokens"]) ?? 0
            let fiveMinutes = LimitsFile.number(creation?["ephemeral_5m_input_tokens"]) ?? 0
            if oneHour > 0 { entry.cacheTTL = 3600 } else if fiveMinutes > 0 { entry.cacheTTL = 300 }
            // A reply that only read the cache renews it on the lifetime it already had.
        }
        live[session] = entry
    }

    /// The live figures of transcripts written in the last 70 minutes, from their last 1 MB, so a
    /// relaunch knows the burn rate and the caches at once. Only `live` is touched, never the ledger.
    private func seedLive() {
        let now = Date().timeIntervalSince1970
        for (path, sessionId, isAgent, _) in transcripts() {
            guard let date = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date,
                  now - date.timeIntervalSince1970 < 4200,
                  let handle = FileHandle(forReadingAtPath: path) else { continue }
            defer { try? handle.close() }
            autoreleasepool {
                let size = (try? handle.seekToEnd()) ?? 0
                try? handle.seek(toOffset: size > 1 << 20 ? size - (1 << 20) : 0)
                let tail = (try? handle.readToEnd()) ?? Data()
                for line in tail.split(separator: 0x0A) where line.range(of: Data("\"usage\"".utf8)) != nil {
                    guard let entry = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                          entry["type"] as? String == "assistant", let message = entry["message"] as? [String: Any],
                          let counts = message["usage"] as? [String: Any], let model = message["model"] as? String, !model.hasPrefix("<"),
                          let time = (entry["timestamp"] as? String).flatMap({ ISODate.exact($0) })?.timeIntervalSince1970,
                          let id = message["id"] as? String else { continue }
                    noteLive(session: sessionId, isAgent: isAgent, id: id, time: time, cost: Pricing.tally(model: model, usage: counts).cost, counts: counts)
                }
            }
        }
    }

    /// Codex's limits from the ends of each account's newest logs, for a ledger from before it kept them.
    private func backfillCodexLimits() -> [String: AccountReading] {
        var best: [String: AccountReading] = [:]
        for (account, logs) in Dictionary(grouping: codexLogs(), by: { $0.1 ?? AccountTool.codex.rawValue }) {
            let newest = logs.compactMap { path, _ -> (String, Double)? in
                guard let date = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date else { return nil }
                return (path, date.timeIntervalSince1970)
            }.sorted { $0.1 > $1.1 }.prefix(12)
            for (path, _) in newest {
                guard let handle = FileHandle(forReadingAtPath: path) else { continue }
                defer { try? handle.close() }
                autoreleasepool {
                    let size = (try? handle.seekToEnd()) ?? 0
                    try? handle.seek(toOffset: size > 512 << 10 ? size - (512 << 10) : 0)
                    let tail = (try? handle.readToEnd()) ?? Data()
                    for line in tail.split(separator: 0x0A) where line.range(of: Data("\"rate_limits\"".utf8)) != nil {
                        guard let entry = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                              let payload = entry["payload"] as? [String: Any], let limits = Self.codexLimits(payload, entry: entry),
                              limits.at > (best[account]?.at ?? 0) else { continue }
                        best[account] = limits
                    }
                }
            }
        }
        return best
    }

    /// A `token_count` event's `rate_limits`.
    private static func codexLimits(_ payload: [String: Any], entry: [String: Any]) -> AccountReading? {
        (entry["timestamp"] as? String).flatMap { ISODate.exact($0) }.flatMap { CodexLimits.fromLog(payload, at: $0.timeIntervalSince1970) }
    }

    /// A Codex log line. Newer logs carry one `token_usage_record` per API response, and those
    /// alone count: in multi-agent threads `token_count` re-reports usage already counted. Older
    /// logs have only `token_count`, whose running total grows by one request each time. Input
    /// counts the cached part too, so that is split out; the price follows the thread's tier.
    /// `isCopy`: the line is in another folder's log too, which counts it; it still says what the thread runs on.
    private func takeCodex(_ line: Data.SubSequence, isCopy: Bool, into usage: inout FileUsage) {
        let isTurn = line.range(of: Data("\"turn_context\"".utf8)) != nil
        let isRecord = line.range(of: Data("\"token_usage_record\"".utf8)) != nil
        let isSettings = line.range(of: Data("\"thread_settings_applied\"".utf8)) != nil
        let isMeta = usage.codexThread == nil && line.range(of: Data("\"session_meta\"".utf8)) != nil
        guard isTurn || isRecord || isSettings || isMeta || line.range(of: Data("\"token_count\"".utf8)) != nil else { return }
        guard let entry = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
              let payload = entry["payload"] as? [String: Any] else { return }
        if isMeta, entry["type"] as? String == "session_meta" {
            // Only the log's first session_meta is its own; a fork replays its parent's after it.
            usage.codexThread = payload["id"] as? String ?? payload["session_id"] as? String
            if let stamp = entry["timestamp"] as? String ?? payload["timestamp"] as? String {
                usage.codexStart = ISODate.exact(stamp)?.timeIntervalSince1970
            }
            return
        }
        if isTurn {
            if let model = payload["model"] as? String { usage.codexModel = model }
            return
        }
        if isSettings {
            if let tier = (payload["thread_settings"] as? [String: Any])?["service_tier"] as? String { usage.codexTier = tier }
            return
        }
        guard let stamp = entry["timestamp"] as? String, let time = ISODate.exact(stamp)?.timeIntervalSince1970 else { return }
        if let start = usage.codexStart, time < start - 1 { return } // replayed from the parent
        func counts(_ usage: [String: Any]?) -> [Int] {
            ["input_tokens", "cached_input_tokens", "cache_write_input_tokens", "output_tokens"].map { (usage?[$0] as? Int) ?? 0 }
        }
        var delta: [Int]
        if entry["type"] as? String == "token_usage_record" {
            usage.codexUsesRecords = true
            if let own = usage.codexThread, let thread = payload["thread_id"] as? String, thread != own { return }
            if let id = payload["response_id"] as? String, isRepeat(id, in: &usage) { return }
            delta = counts(payload["usage"] as? [String: Any])
        } else {
            let account = usage.account ?? AccountTool.codex.rawValue
            if !isCopy, payload["type"] as? String == "token_count", let limits = Self.codexLimits(payload, entry: entry),
               limits.at > (ledger.codexLog?[account]?.at ?? 0) {
                ledger.codexLog = (ledger.codexLog ?? [:]).merging([account: limits]) { $1 }
            }
            guard payload["type"] as? String == "token_count", let info = payload["info"] as? [String: Any],
                  let total = info["total_token_usage"] as? [String: Any] else { return }
            let now = counts(total)
            let before = usage.codexTotal ?? [0, 0, 0, 0]
            usage.codexTotal = now
            guard usage.codexUsesRecords != true else { return }
            delta = zip(now, before).map { $0 - $1 }
            if delta.contains(where: { $0 < 0 }) { delta = counts(info["last_token_usage"] as? [String: Any]) } // a reset total
        }
        guard !isCopy, delta.contains(where: { $0 > 0 }) else { return }
        var tally = TokenTally()
        tally.cacheRead = delta[1]
        tally.input = max(0, delta[0] - delta[1])
        tally.cacheWrite = delta[2]
        tally.output = delta[3]
        let model = usage.codexModel ?? "codex"
        count(priced(tally, model: model, tier: usage.codexTier ?? codexDefaultTier[usage.account ?? AccountTool.codex.rawValue], inputTotal: delta[0]), model: model, at: time, into: &usage)
    }

    /// OpenCode's assistant messages from its database, read-only: tokens, model, and the cost it
    /// recorded (priced from the list when it recorded none).
    private func readOpenCode() {
        let path = home.appendingPathComponent(".local/share/opencode/opencode.db").path
        guard FileManager.default.fileExists(atPath: path) else { return }
        // The database is hundreds of MB: read it again only once it or its log has changed.
        let stamp = [path, path + "-wal"].flatMap { file -> [Double] in
            let attributes = try? FileManager.default.attributesOfItem(atPath: file)
            return [(attributes?[.size] as? NSNumber)?.doubleValue ?? -1,
                    (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1]
        }
        guard stamp != openCodeStamp else { return }
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); return }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT data FROM message WHERE data LIKE '%\"tokens\"%'", -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        var fresh: [String: [String: TokenTally]] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let text = sqlite3_column_text(statement, 0),
                  let message = (try? JSONSerialization.jsonObject(with: Data(String(cString: text).utf8))) as? [String: Any],
                  message["role"] as? String == "assistant",
                  let tokens = message["tokens"] as? [String: Any],
                  let created = (message["time"] as? [String: Any])?["created"] as? Double else { continue }
            let cache = tokens["cache"] as? [String: Any]
            var tally = TokenTally()
            tally.input = tokens["input"] as? Int ?? 0
            tally.output = (tokens["output"] as? Int ?? 0) + (tokens["reasoning"] as? Int ?? 0)
            tally.cacheRead = cache?["read"] as? Int ?? 0
            tally.cacheWrite = cache?["write"] as? Int ?? 0
            guard tally.total > 0 else { continue }
            let model = message["modelID"] as? String ?? "opencode"
            if let cost = message["cost"] as? Double, cost > 0 {
                tally.cost = cost
            } else {
                tally = priced(tally, model: model, tier: nil, inputTotal: tally.input + tally.cacheRead + tally.cacheWrite)
            }
            fresh[Self.day(of: created / 1000), default: [:]][model, default: TokenTally()].add(tally)
        }
        for (day, models) in fresh where ledger.openCode[day] != models {
            ledger.openCode[day] = models
            isDirty = true
        }
        // Stamped only once read whole, so a busy database is tried again next scan.
        openCodeStamp = stamp
    }

    /// An Edit or Write result's lines: its diff's + and − lines, or a new file's every line.
    static func lineCounts(_ result: [String: Any]) -> (Int, Int)? {
        if let hunks = result["structuredPatch"] as? [[String: Any]], !hunks.isEmpty {
            var added = 0, removed = 0
            for hunk in hunks {
                for line in hunk["lines"] as? [String] ?? [] {
                    if line.hasPrefix("+") { added += 1 } else if line.hasPrefix("-") { removed += 1 }
                }
            }
            return (added, removed)
        }
        if result["type"] as? String == "create", let content = result["content"] as? String {
            return (EditLines.lines(of: content), 0)
        }
        return nil
    }

    /// Each checkout's repository, worked out again only when a checkout is new.
    private var homesCache: (roots: Set<String>, homes: [String: String]) = ([], [:])
    private func homes(of roots: Set<String>) -> [String: String] {
        if homesCache.roots == roots { return homesCache.homes }
        var known = ledger.repoHomes ?? [:]
        for root in roots where !root.isEmpty { if let home = RepoHome.main(of: root) { known[root] = home } }
        if known != ledger.repoHomes ?? [:] { ledger.repoHomes = known; isDirty = true }
        homesCache = (roots, RepoHome.homes(of: Array(roots), known: known))
        return homesCache.homes
    }

    private func snapshot(scanning: Bool) -> UsageSnapshot {
        var snap = UsageSnapshot(isScanning: scanning)
        snap.byDay = ledger.archive
        snap.lines = ledger.archiveLines
        snap.repoCost = ledger.archiveRepo
        var rows: [String: UsageRow] = [:]
        for (day, tally) in ledger.archive {
            rows["\(day)|archived|"] = UsageRow(day: day, source: "archived", model: "earlier transcripts", tally: tally)
        }
        for (day, models) in ledger.openCode {
            for (model, tally) in models {
                snap.byDay[day, default: TokenTally()].add(tally)
                rows["\(day)|opencode|\(model)"] = UsageRow(day: day, source: "opencode", model: model, tally: tally)
            }
        }
        for (day, models) in ledger.cursor?.byDay ?? [:] {
            for (model, tally) in models where !tally.isEmpty || tally.cost > 0 {
                snap.byDay[day, default: TokenTally()].add(tally)
                snap.accountCost[AccountTool.cursor.rawValue, default: [:]][day, default: 0] += tally.cost
                rows["\(day)|cursor|\(model)"] = UsageRow(day: day, source: "cursor", model: model, tally: tally)
            }
        }
        let recent = Self.day(of: Date().timeIntervalSince1970 - Double(UsageBuckets.keepHourDays) * 86_400)
        // The hooks name a Codex chat by its thread.
        func chat(_ u: FileUsage) -> String { u.kind == "codex" ? "codex-" + (u.codexThread ?? u.sessionId) : u.sessionId }
        for usage in ledger.files.values {
            var fileTotal = TokenTally()
            // A file without an account is in the tool's own folder.
            let account = usage.kind == nil ? usage.account ?? AccountTool.claude.rawValue : usage.kind == "codex" ? usage.account ?? AccountTool.codex.rawValue : nil
            for (day, tally) in usage.byDay {
                if let account { snap.accountCost[account, default: [:]][day, default: 0] += tally.cost }
                if day >= recent {
                    snap.chats[chat(usage), default: ChatUse(kind: usage.kind)].cost[day, default: 0] += tally.cost
                    snap.chats[chat(usage)]?.tokens[day, default: 0] += tally.total
                }
                snap.byDay[day, default: TokenTally()].add(tally)
                fileTotal.add(tally)
            }
            for (day, repos) in usage.byDayLines {
                for (repo, lines) in repos { snap.lines[day, default: [:]][repo, default: LineTally()].add(lines) }
            }
            for (day, repos) in usage.byDayRepo {
                for (repo, tally) in repos { snap.repoCost[day, default: [:]][repo, default: TokenTally()].add(tally) }
            }
            for (hour, tally) in usage.byHour { snap.byHour[hour, default: TokenTally()].add(tally) }
            let source = usage.entrypoint ?? "unknown"
            for (day, models) in usage.byDayModel {
                for (model, tally) in models {
                    let key = "\(day)|\(source)|\(model)"
                    var row = rows[key] ?? UsageRow(day: day, source: source, model: model, tally: TokenTally())
                    row.tally.add(tally)
                    rows[key] = row
                }
            }
            snap.sessions[usage.sessionId, default: TokenTally()].add(fileTotal)
            if usage.isAgent { snap.agentShare[usage.sessionId, default: TokenTally()].add(fileTotal) }
            if !usage.isAgent, let first = usage.firstAt { snap.firstAt[usage.sessionId] = first }
        }
        for (path, usage) in ledger.files where !usage.isAgent && (usage.account == nil || snap.chats[chat(usage)]?.path == nil) { snap.chats[chat(usage)]?.path = path }
        // Lines by repository, its worktrees added to it; the cost keeps them apart, with whose they are beside it.
        let homes = homes(of: Set(snap.lines.values.flatMap(\.keys)).union(snap.repoCost.values.flatMap(\.keys)))
        snap.lines = RepoHome.fold(snap.lines, homes) { $0.add($1) }
        snap.repoHomes = homes
        let cutoff = Date().timeIntervalSince1970 - LiveSpend.window
        for (session, entry) in live {
            var kept = entry
            kept.replies = entry.replies.filter { $0.value.time > cutoff }
            live[session] = kept
        }
        snap.live = live
        snap.codexLog = ledger.codexLog ?? [:]
        snap.cursor = effectiveCursorStatus(cursorStatus)
        snap.cursorNewest = ledger.cursor.flatMap { $0.newestAt > 0 ? $0.newestAt : nil }
        snap.cursorUnread = ledger.cursor?.unreadSince ?? (isKeyWaiting ? snap.cursorNewest : nil)
        snap.byHour = UsageBuckets.pruned(snap.byHour, keepingSince: recent)
        snap.earliestDay = snap.byDay.filter { !$0.value.isEmpty }.keys.min()
        snap.rows = Array(rows.values)
        return snap
    }
}

/// 820, 12.4K, 84.2M, 1.2B.
func compactTokens(_ n: Int) -> String {
    let value = Double(n)
    if value >= 1e9 { return String(format: "%.1fB", value / 1e9) }
    if value >= 1e6 { return String(format: "%.1fM", value / 1e6) }
    if value >= 1e3 { return String(format: "%.1fK", value / 1e3) }
    return "\(n)"
}

/// $0.42, $41.20, $1,240.
func money(_ amount: Double) -> String {
    if amount >= 1000 {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return "$" + (formatter.string(from: NSNumber(value: amount)) ?? String(format: "%.0f", amount))
    }
    return String(format: "$%.2f", amount)
}
