import Foundation
import NotchCore

/// A tool's plan limits, asked of the tool itself. Every call blocks, for 20 seconds at most: off the main thread only.
/// No prompt and no model call, ever.
enum LimitProbe {
    static let timeout = 20.0

    static func read(_ account: AIAccount) -> Result<AccountReading, LimitFailure> {
        // Asking Claude Code about a folder that is not there would make it.
        if let folder = account.folder, !FileManager.default.fileExists(atPath: folder) { return .failure(.noFolder) }
        return switch account.tool {
        case .claude: UsageProbe.read(folder: account.folder)
        case .codex: CodexProbe.limits(folder: account.folder)
        case .cursor: CursorLimitSource.read()
        }
    }

    /// A folder both tools may start in: theirs is where they look for a project's settings.
    static var folder: String {
        let own = NotchPaths.sessions.deletingLastPathComponent().path
        return FileManager.default.fileExists(atPath: own) ? own : "/"
    }
    static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }
}

/// Claude Code's plan limits, asked of Claude Code itself: a short-lived `claude` in SDK mode,
/// one `get_usage` request (what the editor extension's usage panel sends), then it quits. No
/// prompt, no model call, no MCP servers, no session. Not a documented interface: it may stop working, and
/// then the meters only update from the terminal's status line.
enum UsageProbe {
    private static let candidates = [".local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]

    static var executable: String? {
        candidates.map { $0.hasPrefix("/") ? $0 : "\(LimitProbe.home)/\($0)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// `folder`: an added account's `CLAUDE_CONFIG_DIR`; nil: Claude Code's own.
    static func read(folder: String?) -> Result<AccountReading, LimitFailure> {
        guard let path = executable else { return .failure(.notInstalled) }
        func request(_ id: String, _ body: [String: Any]) -> [String: Any] { ["type": "control_request", "request_id": id, "request": body] }
        var account: [String: Any]?, organization: String?
        let outcome = JSONChild.ask(path, ["--output-format", "stream-json", "--verbose", "--input-format", "stream-json", "--strict-mcp-config"],
                                    environment: ToolFinder.environment(for: path, tool: .claude, folder: folder, base: ProcessInfo.processInfo.environment), folder: LimitProbe.folder,
                                    first: [request("notch-init", ["subtype": "initialize"]), request("notch-usage", ["subtype": "get_usage", "skip_behaviors": true])],
                                    timeout: LimitProbe.timeout) { message, _ -> Result<AccountReading, LimitFailure>? in
            guard let response = message["response"] as? [String: Any], let id = response["request_id"] as? String else { return nil }
            let body = response["response"] as? [String: Any] ?? [:]
            if id == "notch-init" {
                account = body["account"] as? [String: Any]
                organization = body["stored_login_organization_uuid"] as? String
                return nil
            }
            guard id == "notch-usage" else { return nil }
            // Nobody is signed in: it says so by naming no account.
            let signedOut = account?["email"] == nil && account?["subscriptionType"] == nil
            if response["subtype"] as? String == "error" { return .failure(signedOut ? .signedOut : .unreadable) }
            let result = ClaudeLimits.parse(body, account: account, organization: organization, at: Date().timeIntervalSince1970)
            if case .failure = result, signedOut { return .failure(.signedOut) }
            return result
        }
        return switch outcome { case .answer(let result): result; case .ended, .timedOut: .failure(.noAnswer) }
    }

    /// "2026-10-09T08:20:00.003518+00:00", without the fraction.
    static func time(of text: String) -> Double? { ISODate.seconds(text)?.rounded(.down) }
}

/// Codex's limits, sign-in and hooks, asked of `codex app-server` (what Codex's editor extension talks to).
enum CodexProbe {
    nonisolated(unsafe) private static var versions = ToolVersions()
    private static let lock = NSLock()

    /// Each `codex` on this Mac that says its version, the newest first. nil: there is none at all.
    private static func executables(before deadline: Date) -> [String]? {
        let found = ToolFinder.codexCandidates(home: LimitProbe.home)
        return found.isEmpty ? nil : ToolFinder.newestFirst(found.map { path in
            let real = RealPath.of(path)
            let mtime = ((try? FileManager.default.attributesOfItem(atPath: real)[.modificationDate]) as? Date)?.timeIntervalSince1970 ?? 0
            let key = "\(real)|\(mtime)"
            let left = min(5, deadline.timeIntervalSinceNow)
            let (known, isDue) = lock.withLock { (versions.version(key), versions.isDue(key, now: Date().timeIntervalSince1970)) }
            guard isDue, left > 0.5 else { return (path, known) }
            var version: [Int]?
            if case .answer(let said) = JSONChild.lines(path, ["--version"], environment: environment(path, folder: nil), folder: LimitProbe.folder, timeout: left,
                                                        take: { line, _ in ToolFinder.version(String(decoding: line, as: UTF8.self)) }) { version = said }
            lock.withLock { versions.took(version, for: key, at: Date().timeIntervalSince1970) }
            return (path, version)
        })
    }

    private static func environment(_ path: String, folder: String?) -> [String: String] {
        ToolFinder.environment(for: path, tool: .codex, folder: folder, base: ProcessInfo.processInfo.environment)
    }

    /// `folder`: an added account's `CODEX_HOME`; nil: Codex's own.
    static func limits(folder: String?) -> Result<AccountReading, LimitFailure> {
        ask(folder: folder, requests: ["account/read": [:], "account/rateLimits/read": NSNull()]) {
            var answers = CodexAnswers()
            return { answers.take($0, $1, at: Date().timeIntervalSince1970) }
        } ?? .failure(.noAnswer)
    }

    /// Whether Codex runs the app's hooks. Only asked: the approval is the user's to give, in Codex.
    static func trust(folder: String? = nil) -> CodexTrust {
        switch ask(folder: folder, requests: ["hooks/list": ["cwds": [LimitProbe.folder]]], answers: { { _, result in .success(result.map(CodexTrust.parse) ?? .couldNotAsk) } }) {
        case .success(let trust): trust
        default: .couldNotAsk
        }
    }

    /// Sends the requests to the newest `codex` that answers; nil: none did. `answers` starts anew with each `codex`: it
    /// gets each result (nil: an error), and returns what was asked for.
    private static func ask<T>(folder: String?, requests: [String: Any], answers: () -> (String, [String: Any]?) -> Result<T, LimitFailure>?) -> Result<T, LimitFailure>? {
        let deadline = Date().addingTimeInterval(LimitProbe.timeout)
        guard let found = executables(before: deadline) else { return .failure(.notInstalled) }
        for path in found {
            let left = deadline.timeIntervalSinceNow, take = answers()
            guard left > 1 else { break }
            let methods = requests.keys.sorted()
            let hello: [String: Any] = ["id": 1, "method": "initialize", "params": [
                "clientInfo": ["name": "ai-notch", "title": "AI Notch", "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"],
                "capabilities": ["experimentalApi": true]]]
            let outcome = JSONChild.ask(path, ["app-server"], environment: environment(path, folder: folder), folder: LimitProbe.folder, first: [hello], timeout: left) { message, send -> Result<T, LimitFailure>? in
                guard let id = message["id"] as? Int, message["method"] == nil else { return nil }
                if id == 1 {
                    send(["method": "initialized"])
                    for (i, method) in methods.enumerated() { send(["id": i + 2, "method": method, "params": requests[method]!]) }
                    return nil
                }
                guard methods.indices.contains(id - 2) else { return nil }
                return take(methods[id - 2], message["result"] as? [String: Any])
            }
            switch outcome {
            case .answer(let result): return result
            case .timedOut: return nil
            case .ended: continue // this one does not work: the next newest
            }
        }
        return nil
    }
}
