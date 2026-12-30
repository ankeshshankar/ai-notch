import BoardCore
import Foundation

/// Dev checks of the Linear sign-in and read, never the app: `AINotch --linear-auth <command>`.
/// Runs only against scripts/dev/linear-stub.py (CLAUDE_NOTCH_LINEAR_STUB, CLAUDE_NOTCH_LINEAR_DIR and
/// CLAUDE_NOTCH_LINEAR_TEST_BROWSER; scripts/dev/test-linear.py sets them). Never prints a token.
///
///     status      the state in words
///     sign-in     the browser round trip; waits until it ends
///     read        one read of the issues, and what the board keeps and says after it
///     sign-out
enum LinearAuthDev {
    static func runIfAsked(_ arguments: [String]) {
        guard let index = arguments.firstIndex(of: "--linear-auth") else { return }
        let command = index + 1 < arguments.count ? arguments[index + 1] : ""
        guard LinearEndpoint.stub != nil, LinearEndpoint.testDir != nil else {
            FileHandle.standardError.write(Data("--linear-auth runs only with CLAUDE_NOTCH_LINEAR_STUB and CLAUDE_NOTCH_LINEAR_DIR (a stub); the real sign-in is the app's.\n".utf8))
            exit(2)
        }
        Task { @MainActor in
            let auth = LinearAuth.shared
            switch command {
            case "status": say(await auth.describe())
            case "sign-in":
                await auth.signIn(host: LinearEndpoint.host)
                while await auth.isSigningIn { try? await Task.sleep(for: .milliseconds(50)) }
                say(await auth.describe())
            case "read":
                let board = ReleaseBoardStore()
                let before = board.linearReadAt
                await board.readLinearOnly()
                say("state \(board.linearState)")
                say("list \(board.linear.count) of \(board.linearTotal == LinearReader.moreThanListed ? "more" : "\(board.linearTotal)"), \(board.linearReadAt > before ? "new" : board.linearReadAt > 0 ? "kept" : "none")")
                if let first = board.linear.first { say("first \(first.identifier) \(first.stateKind.rawValue) priority \(first.priority)") }
                if let notice = LinearNotice.of(board.linearState, readAt: board.linearReadAt) { say("notice \(notice.title) reconnect=\(notice.reconnect)") }
            case "sign-out":
                await auth.signOut()
                say(await auth.describe())
            default: say("usage: AINotch --linear-auth status|sign-in|read|sign-out")
            }
            exit(0)
        }
        RunLoop.main.run()
    }

    private static func say(_ text: String) { FileHandle.standardOutput.write(Data((text + "\n").utf8)) }
}
