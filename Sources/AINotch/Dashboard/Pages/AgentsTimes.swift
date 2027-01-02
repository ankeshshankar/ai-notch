import Foundation
import DashCore
import NotchCore

// The page's times are the shared `AgentTimes`; its background tasks are the shared `AgentTask`s.

/// What runs under an agent: a helper (a subagent) or a background task (a shell, a watcher).
struct AgentsKid: Identifiable, Equatable {
    var id: String
    var name: String
    var isBackground: Bool
    var doing: String
    var tone: DKTone = .working
    var start: Double?
    var end: Double?
    /// The rest, on hover.
    var note: String?
    /// The helper that started it, when that one runs too: it stands under it.
    var under: String?
}

enum AgentsKids {
    /// Ended ones stay for five minutes behind "more"; a failed one is always there.
    static let keep: Double = 300

    /// `tasks`: this chat's own; nil when its log was not read. `rows`: the same ones by id, for the command and the ports, which `AgentTask` leaves out.
    @MainActor
    static func of(_ s: SessionState, tasks: [AgentTask]?, rows: [String: CommandsStore.TaskRow] = [:], now: Double) -> [AgentsKid] {
        func isOld(_ end: Double?) -> Bool { end.map { now - $0 > keep } ?? false }
        // Running first, then failed, then the rest.
        func ranked(_ kids: [AgentsKid]) -> [AgentsKid] {
            func rank(_ k: AgentsKid) -> Int { k.tone == .working ? 0 : k.tone == .failed ? 1 : 2 }
            return kids.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        }
        let mine = named(tasks ?? [], of: s).filter { !isOld($0.endedAt) }.map { (task: $0, kid: kid($0, rows[$0.id])) }
        let helpers = s.agents.filter { !isOld($0.endedAt) }.map { a -> AgentsKid in
            let failed = a.outcome == .failed, tool = (a.current ?? a.lastTool)?.name
            var kid = AgentsKid(id: "helper-" + a.id, name: a.description.flatMap { $0.isEmpty ? nil : $0 } ?? a.type, isBackground: false,
                                doing: a.isRunning ? AgentsWords.doing(tool: a.current) ?? "Thinking" : failed ? "Failed" : "Finished",
                                tone: a.isRunning ? .working : failed ? .failed : .done, start: a.startedAt, end: a.endedAt)
            kid.note = [a.type, a.toolCount == 1 ? "1 tool call" : "\(a.toolCount) tool calls", tool.map { "last tool \($0)" }, a.model.map(modelName)].compactMap { $0 }.joined(separator: ", ")
            return kid
        }
        // What a running helper started stands right under it; a helper that is over holds nothing, so its task is the chat's.
        let holders = Set(s.agents.filter(\.isRunning).map(\.id))
        func helper(_ t: AgentTask) -> String? { t.agent.flatMap { holders.contains($0) ? "helper-" + $0 : nil } }
        var out = ranked(helpers + mine.filter { helper($0.task) == nil }.map { m in
            var kid = m.kid
            if m.task.agent != nil { kid.note = ["Started by a helper that is over", kid.note].compactMap { $0 }.joined(separator: "\n") }
            return kid
        }).flatMap { k in
            [k] + ranked(mine.filter { helper($0.task) == k.id }.map { var kid = $0.kid; kid.under = k.name; return kid })
        }
        // Nothing could be named (the watch is off, or not a Claude Code chat): the chat's last Stop event said how many.
        if tasks == nil, s.backgroundTasks > 0 {
            out.append(AgentsKid(id: "tasks-" + s.id, name: s.backgroundTasks == 1 ? "1 background task" : "\(s.backgroundTasks) background tasks", isBackground: true,
                                 doing: "Not read by name", note: "The chat said how many when it last stopped."))
        }
        return out
    }

    /// A background helper is in both lists; it is a helper here.
    private static func named(_ tasks: [AgentTask], of s: SessionState) -> [AgentTask] {
        let helpers = Set(s.agents.map(\.id))
        return tasks.filter { !($0.kind == .agent && helpers.contains($0.id)) }
    }

    @MainActor
    private static func kid(_ t: AgentTask, _ row: CommandsStore.TaskRow?) -> AgentsKid {
        let failed = t.end == .failed, ports = (row?.ports ?? []).map(String.init).joined(separator: ", ")
        let running = t.kind == .monitor ? "Watching" : ports.isEmpty ? "Running" : "Running on port \(ports)"
        return AgentsKid(id: "task-" + t.id, name: t.title, isBackground: t.kind != .agent,
                         doing: t.isRunning ? running : failed ? "Failed" : t.end == .completed ? "Finished" : "Stopped",
                         tone: t.isRunning ? .working : failed ? .failed : .done, start: t.start, end: t.endedAt, note: row?.command == t.title ? nil : row?.command)
    }

    /// The header's counts: what runs now.
    static func running(_ sessions: [SessionState], tasks: [String: [AgentTask]]) -> (helpers: Int, background: Int) {
        sessions.reduce(into: (0, 0)) { sum, s in
            sum.0 += s.runningAgents.count
            guard let all = tasks[s.id] else { sum.1 += s.backgroundTasks; return }
            for t in named(all, of: s) where t.isRunning { if t.kind == .agent { sum.0 += 1 } else { sum.1 += 1 } }
        }
    }
}

/// The page's words for times, tools and prompts.
enum AgentsWords {
    /// "4 min", "7 h 10 min", "9 days".
    static func length(_ seconds: Double) -> String {
        let m = Int(max(0, seconds) / 60)
        if m < 1 { return "under 1 min" }
        if m < 60 { return "\(m) min" }
        if m < 48 * 60 { return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min" }
        return "\(m / 1440) days"
    }
    /// One unit only, so it fits a narrow column.
    static func ago(_ seconds: Double) -> String {
        let m = Int(max(0, seconds) / 60)
        if m < 1 { return "just now" }
        return m < 60 ? "\(m) min ago" : m < 48 * 60 ? "\(m / 60) h ago" : "\(m / 1440) days ago"
    }
    static func clock(_ t: Double) -> String { ClockTime.at(t) }

    /// A tool in plain words; nil when there are none.
    static func doing(tool: ToolNow?) -> String? {
        guard let tool else { return nil }
        if let server = tool.server { return DayWords.step(tool: "mcp__\(server)__x").phrase ?? "Using connected tools" }
        return DayWords.step(tool: tool.name).phrase ?? (["Bash", "BashOutput", "Shell"].contains(tool.name) ? "Running a command" : nil)
    }

    /// What an agent does now: its own to-do line, then the step's phrase in the history, then the tool.
    static func doing(_ s: SessionState, lane: DayLane?) -> String {
        switch s.phase {
        case .waiting: return "Waiting for you"
        case .idle: return s.isFailed ? "Stopped by an error" : s.finishedAt == nil ? "Idle" : "Finished"
        case .working:
            if let own = s.todos?.first(where: { $0.status == .inProgress })?.activeForm, !own.isEmpty { return own }
            if let r = lane?.requests.last, r.end == nil, let phrase = r.steps.last(where: { $0.end == nil })?.phrase { return phrase }
            return doing(tool: s.current) ?? (s.current == nil ? "Thinking" : "Using a tool")
        }
    }

    /// A file's name in a width: parts of it are left out whole, at a dot, a dash or an underscore.
    static func file(_ name: String, width: CGFloat, size: CGFloat = 13) -> String {
        func fits(_ t: String) -> Bool { DKFit.width(t, size, .regular) <= width }
        if fits(name) { return name }
        var parts: [String] = [], part = ""
        for ch in name { if ".-_ ".contains(ch), !part.isEmpty { parts.append(part); part = "" }; part.append(ch) }
        parts.append(part)
        let end = parts.count > 1 ? parts.removeLast() : ""
        while parts.count > 1 { parts.removeLast(); let t = parts.joined() + "\u{2026}" + end; if fits(t) { return t } }
        return (parts.first ?? name) + "\u{2026}" + end
    }
}
