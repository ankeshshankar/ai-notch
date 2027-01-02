import Foundation

/// What one hook event adds to the day's log. The waits and the subagents are read off the session's state before and
/// after the event, so the log follows the very rules the notch's row does.
public enum DayRecorder {
    /// Records `event` for `after.id`. Never throws, never prints.
    public static func record(event name: String, input event: [String: Any], before: SessionState, after: SessionState, now: Double,
                              root: URL = DayLog.root) {
        let out = events(event: name, input: event, before: before, after: after, now: now)
        // Opening a chat nobody has used yet starts no history.
        let isNews = !out.allSatisfy { $0.k == .opened }
        // Each day's file says who started it; one begun before that was known is told now.
        let start = started(after, now), isLearned = start != nil && started(before, now).map { ($0.id, $0.tool) == (start!.id, start!.tool) } != true
        DayLog.append((isLearned ? [start!] : []) + out, chat: after.id, source: after.entrypoint, lead: start, onlyIfKnown: !isNews, root: root)
    }

    /// Who started the chat; nil when that is not known.
    public static func started(_ chat: SessionState, _ now: Double) -> DayEvent? {
        guard let starter = chat.startedBy.flatMap(Starter.init) else { return nil }
        return DayEvent(.started, now, id: starter == .chat ? chat.parentId : nil, tool: starter.rawValue)
    }

    /// The chat was closed: what was still open in its log is over.
    public static func closed(chat: String, source: String? = nil, now: Double, root: URL = DayLog.root) {
        DayLog.append([DayEvent(.closed, now)], chat: chat, source: source, onlyIfKnown: true, root: root)
    }

    /// A review the app runs itself is not one of your chats.
    public static func hide(chat: String, now: Double, root: URL = DayLog.root) {
        DayLog.append([DayEvent(.hidden, now)], chat: chat, root: root)
    }

    static func events(event name: String, input event: [String: Any], before: SessionState, after: SessionState, now: Double) -> [DayEvent] {
        func text(_ key: String) -> String? { (event[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let agent = text("agent_id"), tool = text("tool_name")
        let input = event["tool_input"] as? [String: Any] ?? [:]
        let id = text("tool_use_id")
        var out: [DayEvent] = []

        switch name {
        case "UserPromptSubmit", "beforeSubmitPrompt", "BeforeAgent":
            let prompt = text("prompt") ?? ""
            // A background agent's report, another agent's message: the chat goes on with what you asked before.
            if prompt.hasPrefix("<"), text("source") ?? "user" != "user" || prompt.contains("<task-notification>") {
                out.append(DayEvent(.carryOn, now, repo: after.project))
            } else {
                out.append(DayEvent(.request, now, id: "r\(Int(now * 1000))", text: DayWords.title(prompt: prompt), repo: after.project))
            }
        case "PreToolUse", "BeforeTool":
            // A subagent's own calls are inside its run, which is one step.
            guard agent == nil, let tool, tool != "Agent", tool != "Task" else { break }
            let step = DayWords.step(tool: tool, input: input)
            out.append(DayEvent(.step, now, id: id ?? after.current?.id, text: step.phrase, kind: step.kind, tool: tool))
        case "PostToolUse", "PostToolUseFailure", "PermissionDenied", "AfterTool":
            guard agent == nil, let tool, tool != "Agent", tool != "Task" else { break }
            let outcome: DayOutcome = name == "PostToolUseFailure" ? .failed : name == "PermissionDenied" ? .stopped : .finished
            // Claude Code says how long the tool itself ran, without the time its prompt stood open.
            let ran = number(event["duration_ms"]).map { now - $0 / 1000 }
            let step = DayWords.step(tool: tool, input: input)
            out.append(DayEvent(.stepEnd, now, id: id ?? before.current?.id, text: step.phrase, kind: step.kind, tool: tool, ran: step.kind == .ask ? nil : ran, outcome: outcome))
        case "postToolUse", "postToolUseFailure":
            // Cursor tells of a tool once it is over, with how long it took.
            guard let tool, tool != "Task" else { break }
            let step = DayWords.step(tool: tool, input: input)
            out.append(DayEvent(.stepEnd, now, id: id ?? "c\(Int(now * 1000))-\(getpid())", text: step.phrase, kind: step.kind, tool: tool,
                                ran: now - (number(event["duration"]) ?? 0) / 1000, outcome: name == "postToolUse" ? .finished : .failed))
        case "Stop", "AfterAgent": out.append(DayEvent(.turnEnd, now, outcome: .finished))
        case "StopFailure": if agent == nil { out.append(DayEvent(.turnEnd, now, outcome: .failed)) }
        case "stop":
            let status = text("status") ?? "completed"
            out.append(DayEvent(.turnEnd, now, outcome: status == "completed" ? .finished : status == "error" ? .failed : .stopped))
        case "Interrupt": out.append(DayEvent(.interrupt, now))
        // Not a compaction, which happens in the middle of a turn.
        case "SessionStart", "sessionStart": if text("source") != "compact" { out.append(DayEvent(.opened, now)) }
        default: break
        }
        // Subagents and waits come before a turn's end in the log, so an agent the turn's end stopped is not left open.
        let changes = agentChanges(before, after, now) + waitChanges(before, after, now)
        if out.last?.k == .turnEnd || out.last?.k == .interrupt { return changes + out }
        return out + changes
    }

    /// A subagent's step has the id of the call that started it, when the hook knows it: the transcript names the same.
    public static func key(_ agent: AgentNow) -> String { agent.toolUseId ?? "agent-" + agent.id }

    static func agentChanges(_ before: SessionState, _ after: SessionState, _ now: Double) -> [DayEvent] {
        func outcome(_ agent: AgentNow) -> DayOutcome? {
            switch agent.outcome { case .done: .finished; case .failed: .failed; case .stopped: .stopped; case nil: nil }
        }
        var out: [DayEvent] = []
        let was = Dictionary(before.agents.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for agent in after.agents {
            let old = was[agent.id]
            if old == nil, agent.isRunning { out.append(DayEvent(.step, agent.startedAt, id: key(agent), text: DayStepKind.agent.phrase, kind: .agent, tool: "Agent")) }
            if old?.isRunning != false, let end = agent.endedAt {
                // Cursor tells of a subagent once it is over: `ran` gives its start.
                out.append(DayEvent(.stepEnd, end, id: key(agent), text: DayStepKind.agent.phrase, kind: .agent, tool: "Agent",
                                    ran: old == nil ? agent.startedAt : nil, outcome: outcome(agent)))
            }
        }
        // One that left the list still running (too many at once): it is not known to run any more.
        let still = Set(after.agents.map(\.id))
        for agent in before.agents where agent.isRunning && !still.contains(agent.id) { out.append(DayEvent(.stepEnd, now, id: key(agent), kind: .agent)) }
        return out
    }

    /// You answered in the notch: the wait is over now, before the tool's own event says so.
    public static func answered(before: SessionState, after: SessionState, now: Double, root: URL = DayLog.root) {
        DayLog.append(waitChanges(before, after, now), chat: after.id, source: after.entrypoint, lead: started(after, now), root: root)
    }

    static func waitId(_ wait: WaitingOn) -> String { "w\(Int(wait.since * 1000))-\(wait.agent ?? "")" }

    static func waitChanges(_ before: SessionState, _ after: SessionState, _ now: Double) -> [DayEvent] {
        let old = before.waits ?? [], new = after.waits ?? []
        guard old != new else { return [] }
        // The same prompt told of again is no end; its new start is written, and counts only if the first is over.
        func same(_ a: WaitingOn, _ b: WaitingOn) -> Bool { a.agent == b.agent && a.tool == b.tool && a.reason == b.reason }
        return old.filter { a in !new.contains { same(a, $0) } }.map { DayEvent(.waitEnd, now, text: plain($0.reason), tool: $0.tool, agent: $0.agent) }
            + new.filter { !old.contains($0) }.map { DayEvent(.wait, $0.since, id: waitId($0), text: plain($0.reason), tool: $0.tool, agent: $0.agent) }
    }

    /// "permission: run_shell_command · rm x": the command after the dot stays out.
    static func plain(_ reason: String) -> String { reason.components(separatedBy: " · ")[0] }

    static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
}
