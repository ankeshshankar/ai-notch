import Darwin
import Foundation

/// One thing that happened in a chat, as the day's log keeps it: one JSON line. `DayFold` turns a chat's events into
/// its requests, steps and waits. No prompt, command, path or tool output is ever in one: only the plain words
/// `DayWords` makes of them.
public struct DayEvent: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        /// First line of a file: the chat's id, and as its tool how the chat was started. Its time is when recording of the
        /// chat began that day.
        case header = "b"
        /// You asked for something.
        case request = "r"
        /// The chat went on by itself: a background agent reported back, another agent wrote to it.
        case carryOn = "c"
        /// A step (a tool call, or a subagent's whole run) began, or ended.
        case step = "s"
        case stepEnd = "e"
        /// It stopped for an answer from you, and went on.
        case wait = "w"
        case waitEnd = "v"
        /// The turn ended.
        case turnEnd = "z"
        /// You pressed Esc. (Claude Code tells its transcript only, never a hook.)
        case interrupt = "x"
        /// A process opened the chat, or closed it: what was still open before is over.
        case opened = "o"
        case closed = "q"
        /// The chat's name.
        case name = "n"
        /// Not a chat to show: a pull-request review the app runs itself.
        case hidden = "h"
        /// Who started it, as its tool, in `Starter`'s words: you, a script, or another chat (its id, when known).
        case started = "a"
    }

    public var k: Kind
    /// When, in seconds since 1970.
    public var t: Double
    /// The step's, request's or wait's id (the chat's own id in a header).
    public var id: String?
    /// The plain words: a request's title, a step's phrase, a wait's reason, the chat's name.
    public var text: String?
    /// The repository the chat works in, when it asks for something.
    public var repo: String?
    public var kind: DayStepKind?
    /// The tool's name, to pair a permission prompt (which names no call) with its call.
    public var tool: String?
    /// The subagent a wait belongs to; nil for the main thread.
    public var agent: String?
    /// On a step's end: when it really began to run (after your answer to its prompt).
    public var ran: Double?
    public var outcome: DayOutcome?

    enum CodingKeys: String, CodingKey { case k, t, id, text = "x", repo = "r", kind = "c", tool = "n", agent = "a", ran = "b", outcome = "o" }

    public init(_ k: Kind, _ t: Double, id: String? = nil, text: String? = nil, repo: String? = nil, kind: DayStepKind? = nil,
                tool: String? = nil, agent: String? = nil, ran: Double? = nil, outcome: DayOutcome? = nil) {
        self.k = k; self.t = t; self.id = id; self.text = text; self.repo = repo; self.kind = kind
        self.tool = tool; self.agent = agent; self.ran = ran; self.outcome = outcome
    }
}

/// The day's log: `~/.claude/notch/history/<yyyy-MM-dd>/<chat>.jsonl`, readable by you only. The hook appends to it and
/// never reads or rewrites it, so several hooks at once cannot lose each other's lines and a crash can only spoil the
/// line it was writing.
public enum DayLog {
    /// Whole days kept, today included.
    public static let keepDays = 8

    /// Beside the sessions; inside the folder a dev run was given.
    public static var root: URL {
        if let dir = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_SESSIONS"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("history", isDirectory: true)
        }
        return NotchPaths.sessions.deletingLastPathComponent().appendingPathComponent("history", isDirectory: true)
    }

    /// The local day a time falls on, "2026-12-23" (no DateFormatter: the hook makes one of these per event).
    public static func day(of time: Double) -> String {
        var seconds = time_t(time), parts = tm()
        localtime_r(&seconds, &parts)
        func two(_ n: Int32) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return "\(parts.tm_year + 1900)-\(two(parts.tm_mon + 1))-\(two(parts.tm_mday))"
    }

    /// When the local day `offset` days after the one `time` falls on begins.
    public static func startOfDay(_ time: Double, offset: Int32 = 0) -> Double {
        var seconds = time_t(time), parts = tm()
        localtime_r(&seconds, &parts)
        parts.tm_hour = 0; parts.tm_min = 0; parts.tm_sec = 0; parts.tm_mday += offset; parts.tm_isdst = -1
        return Double(mktime(&parts))
    }

    public static func file(_ chat: String, day: String, root: URL = root) -> URL {
        root.appendingPathComponent(day, isDirectory: true).appendingPathComponent(NotchPaths.safe(chat) + ".jsonl")
    }

    /// Appends the events in one write. Each line starts with a newline of its own, so a line cut short by a crash
    /// spoils nothing after it. `onlyIfKnown`: not when the chat has no log today or yesterday (opening and closing a
    /// chat nobody used is not history). `lead`: written after the header of a file this begins. Any failure is silent: the
    /// day misses a line, the chat goes on.
    @discardableResult
    public static func append(_ events: [DayEvent], chat: String, source: String? = nil, lead: DayEvent? = nil, onlyIfKnown: Bool = false, root: URL = root) -> Bool {
        guard let first = events.first else { return true }
        let url = file(chat, day: day(of: first.t), root: root)
        if onlyIfKnown, access(url.path, F_OK) != 0,
           access(file(chat, day: day(of: startOfDay(first.t, offset: -1)), root: root).path, F_OK) != 0 { return false }
        let flags = O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC
        var fd = open(url.path, flags, 0o600)
        if fd < 0, errno == ENOENT {
            let folder = url.deletingLastPathComponent()
            mkdir(root.deletingLastPathComponent().path, 0o755)
            mkdir(root.path, 0o700)
            mkdir(folder.path, 0o700)
            fd = open(url.path, flags, 0o600)
        }
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid() else { return false }
        var data = Data()
        let encoder = JSONEncoder()
        let isNew = info.st_size == 0
        for event in (isNew ? [DayEvent(.header, first.t, id: chat, tool: source), lead].compactMap { $0 } : []) + events.filter({ !isNew || $0 != lead }) {
            guard let line = try? encoder.encode(event) else { continue }
            data.append(0x0A)
            data.append(line)
        }
        data.append(0x0A)
        return data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) } == data.count
    }

    /// Whether this chat was an automatic run before `start`, by today's and yesterday's log: false when one of them has it as
    /// yours, nil when neither knows it from then. `start` is when its process began: what it did in there says nothing new. But
    /// the line that says you went on with it counts whenever it was written: a service may have begun long before.
    public static func wasAutomatic(_ chat: String, before start: Double, now: Double, root: URL = root) -> Bool? {
        let days = [Int32(0), -1].compactMap { try? Data(contentsOf: file(chat, day: day(of: startOfDay(now, offset: $0)), root: root)) }.map(parse)
        if days.joined().contains(where: { $0.k == .started && $0.tool == Starter.person.rawValue }) { return false }
        let folds = days.map { DayFold($0.filter { $0.t < start }) }.filter { !$0.isHidden && !$0.requests.isEmpty }
        return folds.isEmpty ? nil : folds.allSatisfy(\.isAutomatic)
    }

    /// The events in a file's bytes; a broken or unknown line is skipped.
    public static func parse(_ data: Data) -> [DayEvent] {
        let decoder = JSONDecoder()
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(DayEvent.self, from: Data($0)) }
    }

    /// Removes whole days older than `keepDays`. Only folders named as a day are touched.
    public static func prune(now: Double, root: URL = root) {
        let oldest = day(of: startOfDay(now, offset: Int32(1 - keepDays)))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
            let isDay = name.count == 10 && name.enumerated().allSatisfy { i, c in i == 4 || i == 7 ? c == "-" : ("0"..."9").contains(c) }
            if isDay, name < oldest { try? FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
        }
    }
}
