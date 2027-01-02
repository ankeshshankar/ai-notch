import Foundation

/// The test servers' addresses, from the environment (`CLAUDE_NOTCH_…`). The app sends its tokens to what they name, so
/// only a server on this Mac is accepted; anything else is ignored, said once in the log, and the real service is used.
enum StubAddress {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var refused: Set<String> = []

    /// Whether this run talks to a test server: it then never reads or writes the real Keychain (`KeychainGuard`), so no
    /// real token reaches the test server.
    static var inUse: Bool { names.contains { read($0) != nil } }
    static let names = ["CLAUDE_NOTCH_BITBUCKET_API", "CLAUDE_NOTCH_DATADOG_API", "CLAUDE_NOTCH_EAS_GRAPHQL", "CLAUDE_NOTCH_LINEAR_STUB", "CLAUDE_NOTCH_POSTHOG_STUB", "CLAUDE_NOTCH_CURSOR_API"]

    static func read(_ name: String) -> String? {
        guard let text = ProcessInfo.processInfo.environment[name], !text.isEmpty else { return nil }
        if isLocal(text) { return text }
        if lock.withLock({ refused.insert(name).inserted }) { noteBuildLog("\(name) is not an address on this Mac (http://127.0.0.1:<port>): ignored") }
        return nil
    }

    /// `http://127.0.0.1:<port>` and any path. A user name before the host is refused: "http://127.0.0.1:1@example.com" is example.com.
    static func isLocal(_ text: String) -> Bool {
        guard let url = URLComponents(string: text) else { return false }
        return url.scheme == "http" && url.host == "127.0.0.1" && url.port != nil && url.user == nil && url.password == nil
    }

    /// Tests: the sign-in page's address goes to a file a fake browser reads; no browser opens.
    static func browse(_ url: URL, file: String?) {
        guard let file else { return }
        let line = Data((url.absoluteString + "\n").utf8)
        if let handle = FileHandle(forWritingAtPath: file) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            FileManager.default.createFile(atPath: file, contents: line, attributes: [.posixPermissions: 0o600])
        }
    }
}
