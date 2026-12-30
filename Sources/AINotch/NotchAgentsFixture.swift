import Foundation
import DashCore
import NotchCore

/// `--preview --notch-state open-agents|open-agents-heavy|open-agents-heavy-expanded|open-agents-reviewing|open-agents-reviewing-folded|`
/// `open-agents-idle|open-agents-idle-open|closed-agents`: running sessions with their live subagents, and the idle line.
enum AgentsFixture {
    static let lightCount = 3, heavyCount = 12
    static func heavy(_ name: String) -> Bool { name.contains("heavy") || name.contains("reviewing") }

    private static func sub(_ id: Int, _ type: String, _ desc: String, _ tool: String, _ seconds: Double, quiet: Bool = false) -> SubagentDetail {
        SubagentDetail(id: "fx-\(id)", type: type, task: desc, lastTool: quiet ? nil : tool, toolCount: 3 + id * 2, model: id % 2 == 0 ? "Sonnet 5.5" : "Haiku 5.5",
                       elapsed: seconds, background: id % 3 == 0, done: false, failed: false)
    }

    private static var light: [SubagentDetail] { [
        sub(1, "code-finder", "Where the dashboard window is built", "Grep", 72),
        sub(2, "notch-developer", "Hard review for the PR actions", "Edit", 243),
        sub(3, "web-researcher", "Full-screen flags on NSWindow", "WebFetch", 38),
    ] }

    private static var many: [SubagentDetail] { [
        sub(1, "feature-builder", "Visitors list screen", "Edit", 380),
        sub(2, "feature-builder", "Visitor detail sheet", "Bash", 348),
        sub(3, "code-finder", "Where approvals are stored", "Grep", 151),
        sub(4, "code-finder", "Who calls the OTP endpoint", "Read", 150),
        sub(5, "web-researcher", "Expo SDK 55 push changes", "WebSearch", 122),
        sub(6, "pr-lens", "Correctness, chunk 1 of 3", "Read", 115),
        sub(7, "pr-lens", "Security, chunk 1 of 3", "Read", 115),
        sub(8, "pr-lens", "Tests, chunk 2 of 3", "Grep", 100, quiet: true),
        sub(9, "quick-fixer", "Rename the flag in three files", "Edit", 58),
        sub(10, "forge-component-reviewer", "Chip against its spec", "Read", 44),
        sub(11, "live-data-reader", "Datadog 5xx for the last hour", "Datadog", 31),
        sub(12, "pr-verifier", "Re-open every finding", "Read", 12),
    ] }

    static func queue(_ name: String) -> NotchQueue {
        var q = NotchQueue()
        let first = heavy(name)
        q.running = [
            .init(id: "f1", name: first ? "Visitors and entries v2" : "Notch dashboard for prod and dev", kind: "Claude Code", model: "Opus 5.5",
                  step: "Waiting on helpers", since: Date().timeIntervalSince1970 - (first ? 401 : 422), takesReply: true, subs: first ? many : light),
            .init(id: "f2", name: "Catalogue v2 APIs", kind: "Claude Code", model: "Opus 5.5", step: "Running a command", since: Date().timeIntervalSince1970 - 56, takesReply: true),
        ]
        if name.contains("reviewing") { q.reviewing = 1 }
        if name.contains("idle") {
            let now = Date().timeIntervalSince1970
            q.idle = [.init(id: "i1", name: "design-system", kind: "Claude Code", since: now - 12 * 60),
                      .init(id: "i2", name: "api-service", kind: "Claude Code", since: now - 41 * 60),
                      .init(id: "i3", name: "mobile-app", kind: "Cursor", since: now - 65 * 60),
                      .init(id: "i4", name: "Visitors list screen", kind: "Claude Code", since: now - 3 * 60),
                      .init(id: "i5", name: "Docs: sidebar rewrite", kind: "Cursor", since: now - 9 * 60)]
        }
        return q
    }
}

/// `--preview --notch-state open-tree|open-tree-needs-you|closed-tree|closed-tree-needs-you`: a tree of chats and
/// helpers, drawn from made-up sessions through the real `AgentTree`, so the words and counts are the app's own.
enum TreeFixture {
    static func isTree(_ name: String) -> Bool { name.contains("-tree") }
    static func needsYou(_ name: String) -> Bool { name.contains("needs-you") }

    static func sessions(needsYou: Bool, now: Double = Date().timeIntervalSince1970) -> [SessionState] {
        func make(_ id: String, _ title: String, prompt: String? = nil, parent: String? = nil, minutes: Double, tools: Int, subs: [(String, Double)] = [],
                  phase: Phase = .working, from: String? = nil) -> SessionState {
            var s = SessionState(id: id, cwd: "/work/" + (from ?? "ecosystem"), now: now - minutes * 60)
            s.sessionTitle = title; s.firstPrompt = prompt; s.parentId = parent
            s.phase = phase; s.toolCount = tools; s.turnStartedAt = now - minutes * 60; s.startedAt = now - minutes * 60 - 120
            if phase == .waiting { s.waitingFor = "Allow Bash"; s.waitingSince = now - 90 }
            if phase == .idle { s.finishedAt = now - 60 }
            for (i, sub) in subs.enumerated() { s.agents.append(AgentNow(id: "\(id)-\(i)", type: sub.0, startedAt: now - sub.1 * 60)) }
            return s
        }
        return [
            make("L", "M1-20 Invoice Export", minutes: 41, tools: 80, phase: .idle),
            make("A1", "A1, Invoice export V1 build", prompt: "A1, Invoice export V1 build", parent: "L", minutes: 38, tools: 24, subs: [("feature-builder", 14)], from: "A1-wt"),
            make("A3", "A3, ExportPushRuntime, nullable push route", prompt: "A3, ExportPushRuntime", parent: "L", minutes: 37, tools: 20, subs: [("feature-builder", 9)], from: "A3-wt"),
            make("A9", "A9, History filter and settings row", prompt: "A9, History filter", parent: "L", minutes: 36, tools: 35, subs: [("code-reviewer", 6)],
                 phase: needsYou ? .waiting : .working, from: "A9-wt"),
            make("M3", "M3, InvoiceTotalsTable and Row in packages/ui", prompt: "M3, InvoiceTotalsTable", parent: "L", minutes: 35, tools: 21, subs: [("feature-builder", 11)], from: "M3-wt"),
            make("MP", "Catalogue filter at region level", minutes: 45, tools: 35, subs: [("quick-fixer", 3)], from: "design-kit"),
            make("PR", "New app production readiness", minutes: 30, tools: 35, subs: [("planner", 5)], from: "design-kit"),
        ]
    }

    static func tree(_ name: String) -> AgentTree { AgentTree.make(sessions(needsYou: needsYou(name)), now: Date().timeIntervalSince1970) }

    static func queue(_ name: String) -> NotchQueue {
        var q = NotchQueue()
        q.tree = tree(name)
        return q
    }
}
