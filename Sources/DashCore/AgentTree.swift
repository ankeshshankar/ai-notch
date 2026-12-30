import Foundation
import NotchCore

/// What a row in the session tree is doing, as its icon and words say it.
public enum TreeState: String, Equatable, Sendable {
    case working, waitingOnAgents, needsYou, idle, failed
}

/// One session in the tree: a launcher (orchestrator) or a session it started, or a standalone one.
public struct TreeNode: Equatable, Identifiable, Sendable {
    public var id: String
    /// The packet or ticket id the session was started for ("A9"), when its first prompt begins with one.
    public var tag: String?
    public var title: String
    public var project: String
    /// Where it started when that is not where it works.
    public var from: String?
    public var state: TreeState
    public var stateText: String
    public var tools: Int
    /// The start of its turn; when it is idle, the time it finished.
    public var since: Double
    public var subs: [SubagentDetail]
    /// The session itself has no turn running (a launcher's wait on its sessions is shown over it).
    public var isIdle: Bool
    /// This step, this request and the whole chat, kept apart (`since` is one number for a row with room for one).
    public var times: AgentTimes
    /// Its background tasks, attached by `AgentTree.attach`.
    public var tasks: [AgentTask] = []

    /// The short name the strip and sentences use: the tag, else the title cut short.
    public var shortName: String { tag ?? (title.count > 24 ? String(title.prefix(24)) + "\u{2026}" : title) }
}

public struct TreeGroup: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable { case orchestrator, standalone }
    public var kind: Kind
    /// The orchestrator, which heads its group even while idle; nil for the standalone group.
    public var head: TreeNode?
    public var children: [TreeNode]
    public var id: String { head?.id ?? "standalone" }

    /// "orchestrating 4" (chats it started), or "5 helpers" for a chat that only launched subagents.
    public var badge: String? {
        guard kind == .orchestrator else { return nil }
        if children.isEmpty, let n = head?.subs.count, n > 0 { return "\(n) helper\(n == 1 ? "" : "s")" }
        return "orchestrating \(children.count)"
    }
    /// A chat that launched subagents and no sessions.
    public var ownsAgentsOnly: Bool { kind == .orchestrator && children.isEmpty && !(head?.subs.isEmpty ?? true) }
    /// "Waiting on 4 chats": what the orchestrator waits on; nil when none of its sessions still runs.
    /// For a chat with subagents only: "3 running · 2 done".
    public var trailing: String? {
        guard kind == .orchestrator else { return nil }
        if ownsAgentsOnly, let subs = head?.subs {
            let running = subs.filter { !$0.done }.count, done = subs.count - running
            let parts = [running > 0 ? "\(running) running" : nil, done > 0 ? "\(done) done" : nil].compactMap { $0 }
            return parts.joined(separator: " \u{00B7} ")
        }
        let n = children.filter { $0.state != .idle && $0.state != .failed }.count
        return n == 0 ? nil : "Waiting on \(n) chat\(n == 1 ? "" : "s")"
    }
    /// "2 chats, started by hand".
    public var summary: String? { kind == .standalone ? "\(children.count) chat\(children.count == 1 ? "" : "s"), started by hand" : nil }
}

/// The counts of the strip, the opened notch, the Agents pane and the Overview. One function, so they agree.
public struct TreeCounts: Equatable, Sendable {
    public var orchestrators = 0
    /// Sessions that a launcher started.
    public var sessions = 0
    /// Subagents running under the launchers and their sessions.
    public var agents = 0
    /// Sessions with no launcher.
    public var solo = 0
    /// Subagents running anywhere in the list.
    public var agentsAll = 0
    /// Sessions working or waiting on a prompt, in the whole list.
    public var running = 0
    public var total: Int { orchestrators + sessions + solo }
    public init() {}
}

public struct AgentTree: Equatable, Sendable {
    public var groups: [TreeGroup] = []
    public var counts = TreeCounts()
    /// The sessions that need you (a prompt, a failure), in list order.
    public var needs: [TreeNode] = []

    /// With no launcher the words name the sessions alone ("2 chats"), never "0 orchestrators".
    private var plain: Bool { counts.orchestrators == 0 }
    /// Subagents the closed strip shows a dot for: those under the launchers, or all of them when there is none.
    public var stripAgents: Int { plain ? counts.agentsAll : counts.agents }

    /// The launcher of each session in `sessions`: its `parentId` when that session is listed, is not itself
    /// and does not lead back to it; a launcher that is itself launched is a session of the top one.
    public static func roots(_ sessions: [SessionState]) -> [String: String] {
        let byId = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [String: String] = [:]
        for s in sessions {
            var seen: Set<String> = [s.id]
            var top: String?
            var at = s
            while let p = at.parentId, let parent = byId[p], !seen.contains(p) {
                seen.insert(p); top = p; at = parent
            }
            if let top { out[s.id] = top }
        }
        return out
    }

    /// Sessions that head a group: a launcher of other sessions, or a chat that launched subagents (the Agent tool runs them inside it).
    public static func heads(_ sessions: [SessionState], roots root: [String: String], now: Double) -> Set<String> {
        // Subagents still listed: running, or ended within `SubagentDetail.doneFor`.
        func lists(_ s: SessionState) -> Bool { s.agents.contains { $0.endedAt.map { now - $0 <= SubagentDetail.doneFor } ?? true } }
        return Set(root.values).union(sessions.filter { root[$0.id] == nil && lists($0) }.map(\.id))
    }

    public static func counts(of sessions: [SessionState], now: Double = Date().timeIntervalSince1970) -> TreeCounts {
        var c = TreeCounts()
        let root = roots(sessions)
        let heads = heads(sessions, roots: root, now: now)
        for s in sessions {
            let live = s.runningAgents.count
            c.agentsAll += live
            if s.phase != .idle { c.running += 1 }
            if heads.contains(s.id) { c.orchestrators += 1; c.agents += live }
            else if root[s.id] != nil { c.sessions += 1; c.agents += live }
            else { c.solo += 1 }
        }
        return c
    }

    public static func make(_ sessions: [SessionState], now: Double, title: (SessionState) -> String = AgentCounts.title(of:), models: [String: String] = [:]) -> AgentTree {
        var tree = AgentTree()
        tree.counts = counts(of: sessions, now: now)
        let root = roots(sessions)
        let heads = heads(sessions, roots: root, now: now)
        let ordered = sessions.sorted { $0.startedAt != $1.startedAt ? $0.startedAt < $1.startedAt : $0.id < $1.id }
        func node(_ s: SessionState, kids: [SessionState]) -> TreeNode {
            let raw = title(s)
            let name = raw.isEmpty ? s.project : raw
            let tag = Self.tag(of: s)
            var shown = name
            if let tag, shown.hasPrefix(tag) {
                shown = String(shown.dropFirst(tag.count)).trimmingCharacters(in: CharacterSet(charactersIn: ",: \u{2014}-").union(.whitespaces))
                if shown.isEmpty { shown = name }
            }
            var state: TreeState
            switch s.phase {
            case .waiting: state = .needsYou
            case .working: state = StepText.current(of: s) == "Waiting on helpers" ? .waitingOnAgents : .working
            case .idle: state = s.isFailed ? .failed : .idle
            }
            var text = StepText.current(of: s)
            if state == .needsYou { text = "Waiting for you" }
            else if state == .working { text = "Working" }
            else if state == .idle { text = "Idle" }
            else if state == .failed { text = "Failed" }
            // A launcher whose sessions still run waits on them, whether it is idle or in a tool call.
            let running = kids.filter { $0.phase != .idle }.count
            if running > 0, state != .needsYou, state != .failed { state = .waitingOnAgents; text = "Waiting on \(running) chat\(running == 1 ? "" : "s")" }
            return TreeNode(id: s.id, tag: tag, title: shown, project: s.project, from: s.secondaryProject, state: state, stateText: text,
                            tools: s.toolCount, since: s.phase == .idle ? (s.finishedAt ?? s.updatedAt) : (s.turnStartedAt ?? s.startedAt),
                            subs: SubagentDetail.make(of: s, now: now, models: models), isIdle: s.phase == .idle, times: AgentTimes(s))
        }
        var solo: [TreeNode] = []
        for s in ordered where heads.contains(s.id) {
            let kids = ordered.filter { root[$0.id] == s.id }
            tree.groups.append(TreeGroup(kind: .orchestrator, head: node(s, kids: kids), children: kids.map { node($0, kids: []) }))
        }
        for s in ordered where !heads.contains(s.id) && root[s.id] == nil { solo.append(node(s, kids: [])) }
        if !solo.isEmpty { tree.groups.append(TreeGroup(kind: .standalone, head: nil, children: solo)) }
        tree.needs = ordered.filter { $0.phase == .waiting || ($0.phase == .idle && $0.isFailed) }.map { node($0, kids: []) }
        return tree
    }

    /// "A9" from a first prompt that begins "A9, the ..." or "A9: ..."; needs a letter or two and a number.
    public static func tag(of s: SessionState) -> String? {
        guard let p = s.firstPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let chars = Array(p.prefix(8))
        var i = 0
        while i < chars.count, i < 3, chars[i].isASCII, chars[i].isUppercase { i += 1 }
        guard i >= 1 else { return nil }
        var d = i
        while d < chars.count, d - i < 3, chars[d].isASCII, chars[d].isNumber { d += 1 }
        guard d > i else { return nil }
        if d < chars.count, !(chars[d] == "," || chars[d] == ":" || chars[d] == " " || chars[d] == "\u{2014}") { return nil }
        return String(chars[0..<d])
    }

    // MARK: Words

    static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) " + (n == 1 ? one : (many ?? one + "s")) }

    /// "1 orchestrator, 4 chats, 4 helpers".
    public var headline: String {
        if plain { return counts.solo == 0 ? "No chats" : Self.plural(counts.solo, "standalone chat") }
        var p = [Self.plural(counts.orchestrators, "orchestrator")]
        if counts.sessions > 0 { p.append(Self.plural(counts.sessions, "chat")) }
        if counts.agents > 0 { p.append(Self.plural(counts.agents, "helper")) }
        return p.joined(separator: ", ")
    }

    /// "+ 2 standalone chats · 6 helpers running in all".
    public var subline: String? {
        var p: [String] = []
        if counts.solo > 0, !plain { p.append("+ " + Self.plural(counts.solo, "standalone chat")) }
        if counts.agentsAll > 0 { p.append("\(Self.plural(counts.agentsAll, "helper")) running in all") }
        return p.isEmpty ? nil : p.joined(separator: " \u{00B7} ")
    }

    /// "M1-20 Invoice Export is idle and waiting on A1, A3, A9 and M3"; nil unless one launcher waits on sessions.
    public var detail: String? {
        let launchers = groups.filter { $0.kind == .orchestrator }
        guard launchers.count == 1, let g = launchers.first, let head = g.head else { return nil }
        let names = g.children.filter { $0.state != .idle && $0.state != .failed }.map(\.shortName)
        guard !names.isEmpty else { return nil }
        let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        return "\(head.title) is \(head.isIdle ? "idle" : "working") and waiting on \(list)"
    }

    /// The notch header: "1 orchestrator · 4 chats · 4 helpers · 2 solo".
    public var strip: String {
        if plain { return counts.solo == 0 ? "No chats" : ([Self.plural(counts.solo, "chat")] + (counts.agentsAll > 0 ? [Self.plural(counts.agentsAll, "helper")] : [])).joined(separator: " \u{00B7} ") }
        var p = [Self.plural(counts.orchestrators, "orchestrator")]
        if counts.sessions > 0 { p.append(Self.plural(counts.sessions, "chat")) }
        if counts.agents > 0 { p.append(Self.plural(counts.agents, "helper")) }
        if counts.solo > 0 { p.append("\(counts.solo) solo") }
        return p.joined(separator: " \u{00B7} ")
    }

    /// The closed strip's two sides: "1 orchestrator · 4 chats", and "4 helpers · 2 solo".
    public var closedLeft: String {
        if plain { return counts.solo == 0 ? "No chats" : Self.plural(counts.solo, "chat") }
        return Self.plural(counts.orchestrators, "orchestrator") + (counts.sessions > 0 ? " \u{00B7} " + Self.plural(counts.sessions, "chat") : "")
    }
    public var closedRight: String? {
        if plain { return counts.agentsAll > 0 ? Self.plural(counts.agentsAll, "helper") : nil }
        var p: [String] = []
        if counts.agents > 0 { p.append(Self.plural(counts.agents, "helper")) }
        if counts.solo > 0 { p.append("\(counts.solo) solo") }
        return p.isEmpty ? nil : p.joined(separator: " \u{00B7} ")
    }

    /// "A9 needs you" for one session that needs you; "2 need you" for more.
    public var needsText: String? {
        switch needs.count {
        case 0: return nil
        case 1: return "\(needs[0].shortName) needs you"
        default: return "\(needs.count) need you"
        }
    }
}
