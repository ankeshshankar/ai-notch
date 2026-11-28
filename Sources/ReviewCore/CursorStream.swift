import Foundation

// What a Cursor review leaves behind, read: the stream (`cursor-stream.jsonl`, one JSON object per line from
// `--output-format stream-json`) gives the session, the lead's steps, the Task calls that start reviewers and the
// result; the guard's `cursor-events.jsonl` gives every tool call of every agent, each under its `conversation_id`
// (a subagent's equals its Task call's `agentId`; the lead's equals the stream's `session_id`). No AppKit, no network.

public enum CursorStream {
    /// The run's answer in the shape the Claude path produces: the `result` line's text, error flag and duration, the
    /// session id, and the calls the guard refused (a tool and a program or file name, never an argument).
    public static func output(stream: Data, events: Data? = nil) -> ReviewOutput? {
        var session: String?
        var result: [String: Any]?
        for line in lines(stream) {
            guard let object = json(line) else { continue }
            if let id = object["session_id"] as? String, session == nil { session = id }
            if object["type"] as? String == "result" { result = object }
        }
        guard let result else { return nil }
        let refused = refusals(events ?? Data())
        let failed = (result["is_error"] as? Bool ?? false) || (result["subtype"] as? String).map { $0 != "success" } ?? false
        return ReviewOutput(text: result["result"] as? String ?? "", isError: failed, costUSD: nil,
                            durationSeconds: (result["duration_ms"] as? NSNumber).map { $0.doubleValue / 1000 },
                            denied: refused.names, sessionID: result["session_id"] as? String ?? session, deniedDetail: refused.detail)
    }

    /// The refused calls of the events file, each once: tool names, and "Shell git" / "Write out.json" lines.
    public static func refusals(_ events: Data) -> (names: [String], detail: [String]) {
        var names: [String] = [], detail: [String] = []
        for line in lines(events) {
            guard let object = json(line), (object["decision"] as? String)?.hasPrefix("deny") == true, let tool = object["tool"] as? String else { continue }
            let name = tool == "Shell" ? "Bash" : tool
            if !names.contains(name) { names.append(name) }
            let target = (object["target"] as? String).map { String($0.prefix(40)) } ?? ""
            let text = target.isEmpty ? tool : tool + " " + target
            if !detail.contains(text) { detail.append(text) }
        }
        return (names, detail)
    }

    static func lines(_ data: Data) -> [Data] { data.split(separator: 10, omittingEmptySubsequences: true).map { Data($0) } }
    static func json(_ line: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] }

    /// The error text of a run that printed one on stderr, in words: a missing login, or the first line.
    public static func failure(stderr: String) -> String? {
        let text = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.contains("not logged in") || lower.contains("log in") || lower.contains("login") || lower.contains("authenticat") {
            return "Cursor is not logged in. Run cursor-agent login in a terminal, then try again."
        }
        return String(text.split(whereSeparator: \.isNewline).first.map(String.init)?.prefix(160) ?? "")
    }
}

/// Folds the stream and the events file into the same `ReviewLive` the Claude path gives the lanes. Call `update` from one
/// queue at a time.
public final class CursorLiveTracker: @unchecked Sendable {
    private var streamTail = JSONLTail()
    private var eventsTail = JSONLTail()
    private var session: String?
    private var main = LiveAgent()
    private var mainTimes: [Double] = []
    private var mainEnded = false
    private var finalAgent: LiveAgent?
    private var finalID: String?
    /// Task calls in the order they started: the reviewer each belongs to, and its agent id once known.
    private struct Dispatch { var callID: String; var key: LensReportName?; var isFinal: Bool; var agentID: String? }
    private var dispatches: [Dispatch] = []
    private var agents: [String: LiveAgent] = [:]
    private var times: [String: [Double]] = [:]
    private var order: [String] = []
    private let lock = NSLock()
    static let keep: Double = 900

    public init() {}

    public func update(stream: URL, events: URL, now: Double) -> ReviewLive {
        lock.lock(); defer { lock.unlock() }
        var live = ReviewLive()
        guard FileManager.default.fileExists(atPath: stream.path) else { return live }
        live.found = true
        // Events first: a finished Task call ends its lane, and the calls it made all came before.
        for line in eventsTail.readNew(events) { foldEvent(line) }
        for line in streamTail.readNew(stream) { foldStream(line, now: now) }
        var all = mainTimes
        for (id, var stamps) in times {
            stamps.removeAll { $0 < now - Self.keep }
            times[id] = stamps
            all += stamps
        }
        mainTimes.removeAll { $0 < now - Self.keep }
        live.stepTimes = (all.filter { $0 >= now - Self.keep }).sorted()
        live.mainEnded = mainEnded
        live.mainLastAt = main.lastAt > 0 ? main.lastAt : nil
        live.mainSteps = main.steps
        live.mainDoing = main.doing
        live.mainAction = main.action
        live.mainTimes = mainTimes
        for dispatch in dispatches {
            guard let id = dispatch.agentID ?? claimed(dispatch) else { continue }
            var agent = agents[id] ?? LiveAgent()
            agent.times = times[id] ?? []
            if dispatch.isFinal { live.finalCheck = agent; continue }
            if let key = dispatch.key { live.agents[LivePassKey(area: key.area, chunk: key.chunk, pass: key.pass)] = agent }
        }
        return live
    }

    /// A subagent id that no finished Task call named yet: given to the oldest dispatch that has no id (the events of a subagent
    /// start after its Task call does, so the order matches).
    private func claimed(_ dispatch: Dispatch) -> String? {
        let taken = Set(dispatches.compactMap(\.agentID))
        let open = dispatches.filter { $0.agentID == nil }
        guard let index = open.firstIndex(where: { $0.callID == dispatch.callID }) else { return nil }
        let free = order.filter { !taken.contains($0) && $0 != session }
        return index < free.count ? free[index] : nil
    }

    private func foldStream(_ line: Data, now: Double) {
        guard let object = CursorStream.json(line) else { return }
        let type = object["type"] as? String
        if type == "system", object["subtype"] as? String == "init" { session = object["session_id"] as? String; return }
        if type == "result" { mainEnded = true; return }
        guard type == "tool_call", let call = object["tool_call"] as? [String: Any], let (kind, body) = call.first(where: { $0.key.hasSuffix("ToolCall") }) else { return }
        let args = (body as? [String: Any])?["args"] as? [String: Any] ?? [:]
        let callID = object["call_id"] as? String ?? ""
        let at = (object["timestamp_ms"] as? NSNumber).map { $0.doubleValue / 1000 } ?? Date().timeIntervalSince1970
        let started = object["subtype"] as? String == "started"
        if kind == "taskToolCall" {
            let prompt = (args["prompt"] as? String).flatMap { $0.data(using: .utf8) }
            let key = prompt.flatMap { LensReportName.fromPrompt($0) }
            // `args.agentId` is the call's own id; the id the guard's events carry (the subagent's conversation) is only in the
            // finished call's result. A running dispatch is matched by order (`claimed`).
            let agentID = started ? nil : ((body as? [String: Any])?["result"] as? [String: Any]).flatMap(Self.agentID)
            if started, !dispatches.contains(where: { $0.callID == callID }) {
                let final = key == nil && (args["prompt"] as? String)?.contains("gate.json") == true
                dispatches.append(Dispatch(callID: callID, key: key, isFinal: final, agentID: agentID))
                step(&main, &mainTimes, at: at, action: LiveAction(.start), doing: "starting a reviewer")
            } else if let index = dispatches.firstIndex(where: { $0.callID == callID }) {
                if dispatches[index].agentID == nil { dispatches[index].agentID = agentID }
                if !started, let id = dispatches[index].agentID ?? claimed(dispatches[index]) { agents[id, default: LiveAgent()].ended = true }
            }
            return
        }
        guard started else { return }
        let target = args["path"] as? String ?? args["command"] as? String ?? args["pattern"] as? String ?? args["globPattern"] as? String
        let (action, doing) = Self.words(kind: kind, target: target)
        step(&main, &mainTimes, at: at, action: action, doing: doing)
    }

    private static func agentID(_ result: [String: Any]) -> String? {
        if let id = result["agentId"] as? String { return id }
        for value in result.values { if let inner = value as? [String: Any], let id = agentID(inner) { return id } }
        return nil
    }

    private func foldEvent(_ line: Data) {
        guard let object = CursorStream.json(line), let id = object["conversation_id"] as? String, let tool = object["tool"] as? String else { return }
        if !order.contains(id) { order.append(id) }
        guard id != session, (object["decision"] as? String)?.hasPrefix("allow") != false else { return }
        let at = (object["ts"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970
        let (action, doing) = Self.words(kind: tool, target: object["target"] as? String)
        var agent = agents[id] ?? LiveAgent()
        var stamps = times[id] ?? []
        step(&agent, &stamps, at: at, action: action, doing: doing)
        agents[id] = agent
        times[id] = stamps
    }

    private func step(_ agent: inout LiveAgent, _ stamps: inout [Double], at: Double, action: LiveAction, doing: String) {
        agent.steps += 1
        agent.lastAt = max(agent.lastAt, at)
        agent.ended = false
        agent.action = action
        agent.doing = doing
        stamps.append(at)
    }

    /// A Cursor tool (a stream key such as `shellToolCall`, or the guard's name such as `Shell`) as the lane's step.
    static func words(kind: String, target: String?) -> (LiveAction, String) {
        let name = kind.replacingOccurrences(of: "ToolCall", with: "").lowercased()
        switch name {
        case "read", "readfile": return (LiveAction(.read, target), LiveWords.doing(tool: "Read", file: target, command: nil))
        case "grep", "glob", "semanticsearch", "ls", "listdir":
            return (LiveAction(.search, target.map { String($0.prefix(80)) }), "searching")
        case "shell", "bash": return (LiveAction(.run, target.flatMap(LiveWords.program)), LiveWords.doing(tool: "Bash", file: nil, command: target))
        case "write", "edit", "strreplace", "multiedit", "applypatch", "delete": return (LiveAction(.write, target), "writing the report")
        case "task": return (LiveAction(.start), "starting a reviewer")
        default: return (LiveAction(.other, name), name)
        }
    }
}
