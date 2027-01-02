import Foundation

/// A background task of a Claude Code chat, read from its transcript: a shell (Bash with
/// `run_in_background`), a monitor (the Monitor tool) or a background agent (Agent with
/// `run_in_background`). The app reads the transcript itself, so no hook change is needed.
public enum BackgroundKind: String, Sendable, CaseIterable {
    case shell, monitor, agent
}

/// How a task ended, as its task-notification says (`completed`, `failed`, `killed`, `stopped`).
public enum BackgroundEnd: String, Sendable {
    case completed, failed, killed, stopped
}

public struct ChatBackgroundTask: Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: BackgroundKind
    /// The plain line: Claude's own description of the call, cleaned (see `CommandPlain.clean`).
    public var plain: String?
    /// The raw command (shells and monitors); the app masks it before showing it.
    public var command: String?
    public var startedAt: Double
    /// When the chat was told that it runs: its process began just before.
    public var answeredAt: Double?
    /// The chat waited for it first: its process may have begun long before the chat was told that it runs in the background.
    public var wasMoved = false
    /// A monitor's timeout in ms, and whether it never times out.
    public var timeoutMs: Int?
    public var persistent = false
    public var outputFile: String?
    public var end: BackgroundEnd?
    public var endedAt: Double?
    /// The subagent whose transcript started it; nil for the chat itself.
    public var agent: String?

    public init(id: String, kind: BackgroundKind, plain: String? = nil, command: String? = nil, startedAt: Double,
                timeoutMs: Int? = nil, persistent: Bool = false, outputFile: String? = nil, end: BackgroundEnd? = nil, endedAt: Double? = nil) {
        self.id = id; self.kind = kind; self.plain = plain; self.command = command; self.startedAt = startedAt
        self.timeoutMs = timeoutMs; self.persistent = persistent; self.outputFile = outputFile; self.end = end; self.endedAt = endedAt
    }

    public var isRunning: Bool { end == nil }
}

public enum BackgroundTasks {
    /// A finished task stays as a faint line this long, then drops (failed ones too).
    public static let keepFinished: Double = 180

    // MARK: Transcript

    /// The tasks in `tail` (the last part of a transcript, JSON lines), in the order they started.
    /// A task's end is its task-notification (`<task-id>`, `<status>`) or a TaskStop call; a monitor
    /// also ends at its timeout (see `resolved`). The notification comes in three shapes: a message of its own (the
    /// chat was idle), an attachment (it was working, or the task is a helper's), and the chat's queue, which holds
    /// every helper's too.
    public static func parse(tail: String) -> [ChatBackgroundTask] {
        var reader = BackgroundTaskReader()
        for line in tail.split(separator: "\n") { _ = reader.take(Data(line.utf8)) }
        return reader.tasks
    }

    static func notificationText(_ content: Any?) -> String {
        if let s = content as? String { return s }
        if let items = content as? [[String: Any]] { return items.compactMap { $0["text"] as? String }.joined(separator: "\n") }
        return ""
    }

    /// The first word after `marker` in `text` (letters, digits, `_`, `-`; a trailing `,` `.` `)` is not part of it).
    static func after(_ marker: String, in text: String) -> String? {
        guard let range = text.range(of: marker) else { return nil }
        let word = text[range.upperBound...].drop { $0 == " " }.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        return word.isEmpty ? nil : String(word)
    }

    static func path(after marker: String, in text: String) -> String? {
        guard let range = text.range(of: marker) else { return nil }
        let word = text[range.upperBound...].drop { $0 == " " }.prefix { !$0.isWhitespace }
        return word.hasPrefix("/") ? String(word) : nil
    }

    static func tag(_ name: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(name)>"), let close = text.range(of: "</\(name)>", range: open.upperBound..<text.endIndex) else { return nil }
        let value = text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    // MARK: Lifecycle

    /// A helper can go on after it said that it had finished: its own background command ended and woke it, or another helper
    /// wrote to it. The chat's log does not say so, its own log does: nothing is written there after an end that stands.
    /// `written`: when each helper's log was last written, by its id.
    public static func woken(_ tasks: [ChatBackgroundTask], written: [String: Double]) -> [ChatBackgroundTask] {
        tasks.map { task in
            guard task.kind == .agent, let ended = task.endedAt, let last = written[task.id], last > ended + 5 else { return task }
            var out = task
            out.end = nil; out.endedAt = nil
            return out
        }
    }

    /// `tasks` as of `now`: a monitor past its timeout (and not persistent) has ended there.
    public static func resolved(_ tasks: [ChatBackgroundTask], now: Double) -> [ChatBackgroundTask] {
        tasks.map { task in
            guard task.kind == .monitor, task.end == nil, !task.persistent, let ms = task.timeoutMs, ms > 0 else { return task }
            let due = task.startedAt + Double(ms) / 1000
            guard now >= due else { return task }
            var out = task
            out.end = .completed; out.endedAt = due
            return out
        }
    }

    /// How long a new shell or monitor may be without a process before that means something.
    public static let processGrace: Double = 20

    /// Whether a task without a known end may be called running. A task dies with the process of its chat; a shell or a
    /// monitor runs in a process of its own. `hasProcess`: nil when the processes were not all looked at.
    public static func mayRun(_ task: ChatBackgroundTask, chatStart: Double?, hasProcess: Bool?, now: Double) -> Bool {
        if let chatStart, task.startedAt < chatStart - 5 { return false }
        guard task.kind != .agent, hasProcess == false else { return true }
        return now - (task.answeredAt ?? task.startedAt) < processGrace
    }

    /// What stays in the list: the running, and the finished for `keepFinished` after they ended.
    public static func visible(_ tasks: [ChatBackgroundTask], now: Double) -> [ChatBackgroundTask] {
        tasks.filter { $0.end == nil || now - ($0.endedAt ?? now) < keepFinished }
    }

    /// The subagent a transcript belongs to: "abc" for `subagents/agent-abc.jsonl`, nil for a chat's own.
    public static func agent(ofTranscript path: String) -> String? {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        guard ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent == "subagents", name.hasPrefix("agent-") else { return nil }
        return String(name.dropFirst(6))
    }

    /// Merges the same tasks read from several transcripts (a chat and its subagents): an end seen anywhere counts.
    public static func merged(_ lists: [[ChatBackgroundTask]]) -> [ChatBackgroundTask] {
        var byId: [String: ChatBackgroundTask] = [:]
        var order: [String] = []
        for task in lists.joined() {
            if var have = byId[task.id] {
                if have.end == nil, task.end != nil { have.end = task.end; have.endedAt = task.endedAt }
                if have.plain == nil { have.plain = task.plain }
                if have.command == nil { have.command = task.command }
                byId[task.id] = have
            } else { byId[task.id] = task; order.append(task.id) }
        }
        return order.compactMap { byId[$0] }.sorted { $0.startedAt < $1.startedAt }
    }

    // MARK: Words

    public struct Counts: Equatable, Sendable {
        public var shells = 0, monitors = 0, agents = 0
        public init(shells: Int = 0, monitors: Int = 0, agents: Int = 0) { self.shells = shells; self.monitors = monitors; self.agents = agents }
        public var total: Int { shells + monitors + agents }
        /// "2 commands · 1 monitor · 1 helper"; nil when none run.
        public var line: String? {
            let parts = [shells > 0 ? "\(shells) \(shells == 1 ? "command" : "commands")" : nil,
                         monitors > 0 ? "\(monitors) \(monitors == 1 ? "monitor" : "monitors")" : nil,
                         agents > 0 ? "\(agents) \(agents == 1 ? "helper" : "helpers")" : nil].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }

    /// The running tasks by type.
    public static func counts(_ tasks: [ChatBackgroundTask]) -> Counts {
        var c = Counts()
        for task in tasks where task.isRunning {
            switch task.kind { case .shell: c.shells += 1; case .monitor: c.monitors += 1; case .agent: c.agents += 1 }
        }
        return c
    }
}
