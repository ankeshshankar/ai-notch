import Foundation
import NotchCore

/// How long an agent has been at it, as three separate times: this step, this request, the whole chat. Each is
/// the time it began; nil when it is not known, never another one of the three in its place.
public struct AgentTimes: Equatable, Sendable {
    /// The last change of what it does: the tool it runs, the prompt it waits on, the thinking since the last
    /// tool; once it is idle, when it finished or failed.
    public var step: Double?
    /// Your last message, while it is being answered; nil when no turn runs.
    public var request: Double?
    /// The chat's first line. A chat resumed later keeps it (the state file starts again, its transcript does not).
    public var chat: Double
    /// When its last turn ended; nil while one runs, and for a chat that has had none.
    public var ended: Double?
    /// The turn ended on an error.
    public var failed: Bool

    public init(_ s: SessionState, chatStart: Double? = nil) {
        chat = min(chatStart.flatMap { $0 > 0 ? $0 : nil } ?? s.startedAt, s.startedAt)
        failed = s.phase == .idle && s.isFailed
        switch s.phase {
        case .idle:
            ended = s.failedAt ?? s.finishedAt
            step = ended
        case .waiting:
            request = s.turnStartedAt
            step = s.waits?.first?.since ?? s.waitingSince
        case .working:
            request = s.turnStartedAt
            // With no tool running, the last event began the thinking, unless a subagent's events move that time.
            step = s.compactingSince ?? s.current?.since ?? (s.runningAgents.isEmpty ? s.updatedAt : nil)
        }
    }

    /// The row's one time, always with what it counts: "this request 12 m", "finished 5 m ago", "chat open 2 h".
    public func label(now: Double, _ words: (Double) -> String) -> String {
        if let request { return "this request " + words(now - request) }
        if let ended { return (failed ? "failed " : "finished ") + words(now - ended) + " ago" }
        return "chat open " + words(now - chat)
    }

    /// All three, for the tooltip, one a line.
    public func detail(now: Double, _ words: (Double) -> String) -> String {
        [ended == nil ? step.map { "This step: " + words(now - $0) } : nil,
         request.map { "This request: " + words(now - $0) },
         ended.map { (failed ? "Failed: " : "Finished: ") + words(now - $0) + " ago" },
         "Whole chat: " + words(now - chat)].compactMap { $0 }.joined(separator: "\n")
    }
}

/// A background task of one agent: a shell, a monitor or a background agent, with the subagent that started it.
public struct AgentTask: Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: BackgroundKind
    public var title: String
    public var start: Double
    public var end: BackgroundEnd?
    public var endedAt: Double?
    /// The subagent that started it; nil for the chat itself.
    public var agent: String?
    public var isRunning: Bool { end == nil }

    public init(id: String, kind: BackgroundKind, title: String, start: Double, end: BackgroundEnd? = nil, endedAt: Double? = nil, agent: String? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.start = start; self.end = end; self.endedAt = endedAt; self.agent = agent
    }
}

extension TreeNode {
    /// Its running tasks. A background agent that already has a row under the session is not listed twice.
    public var runningTasks: [AgentTask] {
        let rows = Set(subs.map(\.id))
        return tasks.filter { $0.isRunning && !($0.kind == .agent && rows.contains($0.id)) }
    }
    /// "2 shells · 1 monitor"; nil when none run.
    public var tasksLine: String? {
        var c = BackgroundTasks.Counts()
        for t in runningTasks { switch t.kind { case .shell: c.shells += 1; case .monitor: c.monitors += 1; case .agent: c.agents += 1 } }
        return c.line
    }
    /// What one subagent started.
    public func tasks(ofAgent id: String) -> [AgentTask] { tasks.filter { $0.agent == id } }
}

extension AgentTree {
    public func node(_ id: String) -> TreeNode? {
        for g in groups { if let n = ([g.head].compactMap { $0 } + g.children).first(where: { $0.id == id }) { return n } }
        return nil
    }

    /// Gives each session its background tasks and its chat's real start, both by session id.
    public mutating func attach(tasks: [String: [AgentTask]], chatStarts: [String: Double] = [:]) {
        func fill(_ n: inout TreeNode) {
            n.tasks = tasks[n.id] ?? []
            if let t = chatStarts[n.id], t > 0 { n.times.chat = min(t, n.times.chat) }
        }
        for g in groups.indices {
            if var h = groups[g].head { fill(&h); groups[g].head = h }
            for c in groups[g].children.indices { fill(&groups[g].children[c]) }
        }
        for i in needs.indices { fill(&needs[i]) }
    }
}
