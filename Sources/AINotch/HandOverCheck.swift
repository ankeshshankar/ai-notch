import AppKit
import BoardCore
import Foundation
import NotchCore

/// "Send to agent" on a failure's card, part of `--notch-selfcheck`: when it is offered, what is queued, and what the
/// button says afterwards. A stub reads the log; the queue is the real one, in a session folder of its own.
@MainActor
enum HandOverCheck {
    static func run(_ expect: (Bool, String) -> Void) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("handover-check-\(UUID().uuidString)", isDirectory: true)
        let before = getenv("CLAUDE_NOTCH_SESSIONS").map { String(cString: $0) }
        let log = NotchLog.url
        setenv("CLAUDE_NOTCH_SESSIONS", base.path, 1)
        NotchLog.url = base.appendingPathComponent("notch.log")
        defer {
            NotchLog.url = log
            if let before { setenv("CLAUDE_NOTCH_SESSIONS", before, 1) } else { unsetenv("CLAUDE_NOTCH_SESSIONS") }
            try? FileManager.default.removeItem(at: base)
        }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let now = Date().timeIntervalSince1970, secret = "ghp_" + String(repeating: "a1B2", count: 9)
        func chat(_ id: String, _ phase: Phase) -> SessionState {
            var s = SessionState(id: id, cwd: "/tmp/\(id)", now: now - 900)
            s.phase = phase; s.turnStartedAt = now - 900; s.updatedAt = now - 60
            return s
        }
        var failed = BoardFixtures.pr(70, "Parcel reminders", build: .failed), fine = BoardFixtures.pr(71, "Fine", build: .succeeded)
        failed.newComments = 2; failed.source = "feat/reminders"; fine.source = "feat/fine"
        let git = { (branch: String) in var g = SessionGit(); g.repo = failed.ref.repoKey; g.branch = branch; return g }
        let links = SessionPRStore(), board = NSPasteboard(name: .init("handover-check-\(getpid())"))
        links.pasteboard = board
        defer { board.releaseGlobally() }
        var asked: [(build: Bool, comments: Int)] = []
        links.feedback = { _, build, comments in
            asked.append((build, comments))
            return PRFeedbackData(step: "Unit tests", log: ["first line", "FAIL reminders.test.ts", "token=\(secret)"], comments: [])
        }
        func at(_ phase: Phase) { links.injectForCheck([chat("one", phase), chat("fine", .working)], gits: ["/tmp/one": git("feat/reminders"), "/tmp/fine": git("feat/fine")], mine: [failed, fine]) }
        at(.working)
        expect(links.handOver("m1", pullRequest: failed.id, session: "one") == .ready, "a failure whose chat is at work can be sent to it")
        expect(links.handOver("m1", pullRequest: nil, session: "one") == nil && links.handOver("m1", pullRequest: failed.id, session: nil) == nil && links.handOver("m1", pullRequest: fine.id, session: "fine") == nil,
               "not one with no pull request, with no chat of its own, or whose build did not fail")
        at(.idle)
        expect(links.handOver("m1", pullRequest: failed.id, session: "one") == nil, "nor when the chat has finished: nothing would read it")
        at(.working)
        links.handOver("m1", to: "one"); links.handOver("m1", to: "one")
        expect(links.handOver("m1", pullRequest: failed.id, session: "one") == .sending, "one click, and it says so")
        let end = Date().addingTimeInterval(3)
        while links.handed["m1"]?.state == .sending, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let queued = SessionControl.read("one")
        expect(links.handOver("m1", pullRequest: failed.id, session: "one") == .sent && asked.count == 1 && asked[0] == (true, 0), "then sent, once, with only the failure read")
        let text = queued?.feedback ?? ""
        expect(queued?.feedbackPR == 70 && text.contains("step \"Unit tests\"") && text.contains("FAIL reminders.test.ts") && !text.contains("comment"), "the queue holds the failure and the end of its log, nothing else")
        expect(!text.isEmpty && !text.contains(secret), "and no secret")
        expect(links.handOver("m2", pullRequest: failed.id, session: "one") == .ready, "the next failure of the same work can be sent again")
        // The chat's request ended before its next step: the text is taken back, and the card says where it is.
        at(.idle)
        expect(links.handOver("m1", pullRequest: failed.id, session: "one") == .copied && (SessionControl.read("one")?.feedback ?? "").isEmpty && board.string(forType: .string)?.contains("Unit tests") == true,
               "a chat that finished first: copied, not sent")
    }
}
