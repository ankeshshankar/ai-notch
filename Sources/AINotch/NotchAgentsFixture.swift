import Foundation
import NotchCore

/// `--preview --notch-state open-agents|open-agents-heavy|open-agents-heavy-expanded|open-agents-reviewing|open-agents-reviewing-folded|`
/// `open-agents-idle|open-agents-idle-open|closed-agents`: running sessions with their live subagents, and the idle line.
enum AgentsFixture {
    static let lightCount = 3, heavyCount = 12
    static func heavy(_ name: String) -> Bool { name.contains("heavy") || name.contains("reviewing") }

    private static func sub(_ id: Int, _ type: String, _ desc: String, _ tool: String, _ seconds: Double, quiet: Bool = false) -> NotchQueue.Sub {
        .init(id: "fx-\(id)", type: type, desc: desc, tool: tool, quiet: quiet, since: Date().timeIntervalSince1970 - seconds)
    }

    private static var light: [NotchQueue.Sub] { [
        sub(1, "code-finder", "Where the dashboard window is built", "Grep", 72),
        sub(2, "notch-developer", "Hard review for the PR actions", "Edit", 243),
        sub(3, "web-researcher", "Full-screen flags on NSWindow", "WebFetch", 38),
    ] }

    private static var many: [NotchQueue.Sub] { [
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
            .init(id: "f1", name: first ? "Visitors and entries v2" : "Notch dashboard for prod and dev", kind: "Claude Code",
                  line: first ? "Agent \u{00B7} 6m41s" : "Agent \u{00B7} 7m02s", takesReply: true, subs: first ? many : light),
            .init(id: "f2", name: "Marketplace v2 APIs on old app", kind: "Claude Code", line: "Bash \u{00B7} 56s", takesReply: true),
        ]
        if name.contains("reviewing") { q.reviewing = 1 }
        if name.contains("idle") {
            let now = Date().timeIntervalSince1970
            q.idle = [.init(id: "i1", name: "design-system", kind: "Claude Code", since: now - 12 * 60),
                      .init(id: "i2", name: "api-service", kind: "Claude Code", since: now - 41 * 60),
                      .init(id: "i3", name: "mobile-app", kind: "Cursor", since: now - 65 * 60)]
        }
        return q
    }
}
