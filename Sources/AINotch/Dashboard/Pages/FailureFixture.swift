import Foundation
import NotchCore
import ReviewCore

/// Made-up states of "Send to agent" for the pictures and the check. The agent's line is made by
/// `FailureLine.make` from a made-up chat, like the real one.
@MainActor
enum FailureFixture {
    static let sheets = ["mine-send", "mine-send-reading", "mine-send-missing", "mine-send-none", "mine-send-other", "mine-send-branch", "mine-send-unsaved", "mine-send-unsaved-here",
                         "mine-send-older", "mine-send-copy", "mine-send-copy-new", "mine-send-starting", "mine-send-failed", "mine-send-failed-copy"]
    static let lines = ["mine-agent-starting", "mine-agent-working", "mine-agent-terminal", "mine-agent-question", "mine-agent-permission", "mine-agent-reading", "mine-agent-finished",
                        "mine-agent-pushed", "mine-agent-unchanged", "mine-agent-failed", "mine-agent-closed"]

    static let branch = "feature/visitor-search"
    static var place: String { NSHomeDirectory() + "/Projects/mobile-app" }

    static func sheet(_ name: String) -> FailureSheetState? {
        guard name.hasPrefix("mine-send") else { return nil }
        var s = FailureSheetState(branch: branch, folder: AgentFolder(path: place, branch: branch), reading: false)
        s.choices = [.init(path: place, branch: branch), .init(path: place + "-guard-list", branch: "feature/guard-list")]
        let same = AgentCopy(path: place + "-feature-visitor-search", branch: branch, isNewBranch: false, arguments: [])
        let own = AgentCopy(path: same.path, branch: branch + "-agent", isNewBranch: true, arguments: [])
        s.copy = own
        switch name.dropFirst("mine-send".count) {
        case "-reading": s.reading = true; s.copy = nil
        case "-missing": s.folder?.exists = false; s.copy = nil
        case "-none": s.folder = nil; s.copy = nil; s.choices = []
        case "-other": s.folder?.isRepository = false; s.copy = nil
        case "-branch": s.folder?.branch = "main"; s.copy = same
        case "-unsaved": s.folder?.unsaved = 4
        case "-unsaved-here": s.folder?.unsaved = 4; s.accepted = .unsaved(4)
        case "-older": s.folder?.hasCommit = false
        case "-copy": s.folder?.branch = "main"; s.copy = same; s.usesCopy = true
        case "-copy-new": s.folder?.unsaved = 4; s.usesCopy = true
        case "-starting": s.step = .starting
        case "-failed": s.step = .failed(.init(title: "Claude Code is signed out on this Mac", line: "Sign in in a terminal window, then try again.", offersTerminal: true))
        case "-failed-copy": s.usesCopy = true; s.step = .failed(.init(title: "The terminal window did not start it", line: "It gave no answer in time.", copy: own.path))
        default: break
        }
        return s
    }

    static func line(_ name: String, now: Double) -> FailureLine? {
        guard name.hasPrefix("mine-agent-") else { return nil }
        var run = FailureRun(id: "a1", pr: "acme/mobile-app#201", commit: PullRequestDetailFixture.head, branch: branch, folder: place, model: FailureModel.opus.rawValue, startedAt: now - 70, pid: 0, pidStart: 0)
        var chat = SessionState(id: "a1", cwd: place, now: now - 70)
        chat.phase = .working
        var ask: AgentsAsk?, hasChat = true, alive = true
        func asked(_ tool: String, _ detail: String, _ questions: [ApprovalRequest.Question]? = nil) {
            chat.phase = .waiting
            let r = ApprovalRequest(id: "p1", session: "a1", agent: nil, agentType: nil, tool: tool, server: nil, detail: detail, sessionRules: [], since: now - 40, questions: questions)
            ask = AgentsAsk(id: "p1", session: "a1", chat: "Visitor search", since: r.since, pending: .init(request: r, shownAt: now), plain: nil)
        }
        func ended(_ files: Int, _ said: String, pushed: Bool = false) {
            run.startedAt = now - 14 * 60
            chat.phase = .idle; chat.finishedAt = now - 120
            run.end = .init(kind: .finished, at: now - 120, files: files, pushed: pushed, said: said)
        }
        switch name.dropFirst("mine-agent-".count) {
        case "starting": return .starting
        case "working": chat.current = ToolNow(id: "t", name: "Read", server: nil, since: now - 3)
        case "terminal": hasChat = false
        case "question": asked("AskUserQuestion", "", [.init(text: "Should guests from other towers be hidden or shown in grey?", header: "Guests", options: ["Hidden", "Shown in grey"])])
        case "permission": asked("Bash", "npm test -- VisitorList")
        case "reading": chat.phase = .idle; chat.finishedAt = now - 1
        case "finished": ended(2, "The list now waits for the search before it draws; both failing tests pass here.")
        case "pushed": ended(2, "Both failing tests pass here.", pushed: true)
        case "unchanged": ended(0, "The tests pass here, so the cause may be the pipeline\u{2019}s own time zone.")
        case "failed": chat.phase = .idle; chat.failure = "rate_limit"; chat.failedAt = now - 60
        case "closed":
            hasChat = false; alive = false
            run.end = .init(kind: .closed, at: now - 30, files: 1)
        default: return nil
        }
        return .make(run, session: hasChat ? chat : nil, ask: ask, alive: alive, now: now)
    }
}
