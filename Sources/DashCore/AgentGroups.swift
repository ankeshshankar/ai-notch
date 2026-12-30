import Foundation
import NotchCore

/// The sessions of the notch and the Agents pane, sorted into the groups they are drawn in. One rule for
/// both, so the notch and the dashboard never disagree about which session is where.
public struct AgentGroups: Equatable, Sendable {
    /// A session waits on you (a prompt, a question): the first group.
    public var needs: [SessionState] = []
    public var working: [SessionState] = []
    /// A turn that ended a short while ago, with nothing failed: ready for you to look at.
    public var ready: [SessionState] = []
    /// Open, no turn running, quiet for a while.
    public var idle: [SessionState] = []

    public init() {}

    /// A finished turn is "ready for review" for this long, then the session counts as idle.
    public static let readyFor: Double = 2 * 3600

    public static func make(_ sessions: [SessionState], now: Double) -> AgentGroups {
        var g = AgentGroups()
        // A stable order (when it began, then its id): a row never jumps when a state changes.
        let ordered = sessions.sorted { $0.startedAt != $1.startedAt ? $0.startedAt < $1.startedAt : $0.id < $1.id }
        for s in ordered {
            switch s.phase {
            case .waiting: g.needs.append(s)
            case .working: g.working.append(s)
            case .idle:
                if s.isFailed { g.needs.append(s) }
                else if let f = s.finishedAt, now - f < readyFor, now >= f { g.ready.append(s) }
                else { g.idle.append(s) }
            }
        }
        // Newest finish first among the ready ones.
        g.ready.sort { ($0.finishedAt ?? 0) > ($1.finishedAt ?? 0) }
        return g
    }

    public var running: Int { working.count + needs.filter { $0.phase == .waiting }.count }
    public var total: Int { needs.count + working.count + ready.count + idle.count }
}

/// One subagent as the notch and the Agents pane draw it: what it was asked, its last tool, its tool count,
/// model, time, whether it runs in the background, and whether it has finished.
public struct SubagentDetail: Equatable, Sendable, Identifiable {
    public var id: String
    public var type: String
    public var task: String?
    /// The tool it runs now, else the last one it finished; nil before its first tool.
    public var lastTool: String?
    public var toolCount: Int
    public var model: String?
    public var elapsed: Double
    public var background: Bool
    public var done: Bool
    public var failed: Bool
    /// The repository it acts in when that is not the session's own; nil otherwise.
    public var repo: String?

    public init(id: String, type: String, task: String?, lastTool: String?, toolCount: Int, model: String?, elapsed: Double, background: Bool, done: Bool, failed: Bool, repo: String? = nil) {
        self.repo = repo
        self.id = id; self.type = type; self.task = task; self.lastTool = lastTool; self.toolCount = toolCount; self.model = model
        self.elapsed = elapsed; self.background = background; self.done = done; self.failed = failed
    }

    /// "last Grep · 14 tools · Haiku 5.5 · background", or "done · 9 tools · ...".
    public var line: String {
        var p: [String] = [done ? (failed ? "failed" : "done") : lastTool.map { "last \($0)" } ?? "thinking"]
        p.append(toolCount == 1 ? "1 tool" : "\(toolCount) tools")
        if let model { p.append(model) }
        if background { p.append("background") }
        return p.joined(separator: " \u{00B7} ")
    }

    /// Finished subagents stay listed this long, so a tick is seen before the row goes.
    public static let doneFor: Double = 300

    public static func make(of s: SessionState, now: Double, models: [String: String] = [:]) -> [SubagentDetail] {
        let rows: [SubagentDetail] = s.agents.compactMap { a in
            if let end = a.endedAt, now - end > doneFor { return nil }
            let raw = a.model ?? models[a.id]
            return SubagentDetail(id: a.id, type: a.type, task: a.description.flatMap { $0.isEmpty ? nil : $0 },
                                  lastTool: (a.current ?? a.lastTool)?.shortName, toolCount: a.toolCount, model: raw.map(modelName),
                                  elapsed: max(0, (a.endedAt ?? now) - a.startedAt), background: a.isBackground == true,
                                  done: a.endedAt != nil, failed: a.outcome == .failed,
                                  repo: a.actingRoot.map { ActingRepo.name(of: $0) }.flatMap { $0 == s.project ? nil : $0 })
        }
        // Running first (oldest first, so a row keeps its place), then the finished ones.
        return rows.enumerated().sorted { l, r in
            if l.element.done != r.element.done { return !l.element.done }
            return l.offset < r.offset
        }.map(\.element)
    }
}

/// The words for what a session does now.
public enum StepText {
    public static func current(of s: SessionState) -> String {
        switch s.phase {
        case .waiting: return "Waiting for you"
        case .idle: return s.isFailed ? "Failed" : "Finished"
        case .working:
            guard let tool = s.current?.shortName else { return "Thinking" }
            return verb(tool)
        }
    }

    public static func verb(_ tool: String) -> String {
        switch tool {
        case "Edit", "Write", "MultiEdit", "NotebookEdit": return "Editing"
        case "Read": return "Reading"
        case "Bash": return "Running a command"
        case "Grep", "Glob": return "Searching"
        case "WebFetch", "WebSearch": return "Browsing the web"
        case "Task", "Agent": return "Waiting on helpers"
        case "TodoWrite": return "Planning"
        default: return tool
        }
    }
}

/// The closed strip's words and the opened notch's header counts.
public enum AgentStrip {
    /// "3 running · 5 helpers"; "5 helpers" alone, or nil, when nothing runs.
    public static func counts(running: Int, agents: Int) -> String? {
        let a = agents > 0 ? (agents == 1 ? "1 helper" : "\(agents) helpers") : nil
        let r = running > 0 ? "\(running) running" : nil
        let s = [r, a].compactMap { $0 }.joined(separator: " \u{00B7} ")
        return s.isEmpty ? nil : s
    }

    /// "1 needs you", "3 need you"; nil for none.
    public static func needsYou(_ n: Int) -> String? { n == 0 ? nil : n == 1 ? "1 needs you" : "\(n) need you" }
}
