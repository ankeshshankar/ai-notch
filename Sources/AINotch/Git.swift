import Foundation

/// Every git run of the app goes through here: with a time limit, never a prompt, and never git's own optional locks,
/// so a read is never in the way of the git the user runs by hand in the same folder.
enum Git {
    /// The app's own environment without the `GIT_*` names a shell or a git hook may have left in it (they point git at
    /// another repository). Built once: it does not change while the app runs.
    static let environment: [String: String] = {
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_OPTIONAL_LOCKS"] = "0"
        return env
    }()

    /// Runs git in `folder` and waits for it, at most `timeout` seconds: only off the main thread. Nil when it could not start.
    @discardableResult
    static func run(_ folder: String, _ arguments: [String], timeout: Double = 15) -> ProcessResult? {
        runProcess("/usr/bin/git", ["-C", folder] + arguments, environment: environment, timeout: timeout)
    }

    /// What git printed, or nil when it failed, was stopped at the time limit or could not start.
    static func text(_ folder: String, _ arguments: [String], timeout: Double = 15) -> String? {
        guard let result = run(folder, arguments, timeout: timeout), result.status == 0, !result.timedOut else { return nil }
        return String(decoding: result.output, as: UTF8.self)
    }

    /// The same for async code: git runs on a background queue, and a folder that is gone starts nothing.
    static func text(_ folder: String, _ arguments: [String], timeout: Double = 15) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            DispatchQueue.global(qos: .utility).async {
                guard FileManager.default.fileExists(atPath: folder) else { return continuation.resume(returning: nil) }
                let answer: String? = text(folder, arguments, timeout: timeout)
                continuation.resume(returning: answer)
            }
        }
    }
}
