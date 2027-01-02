import XCTest
@testable import NotchCore

final class JSONChildTests: XCTestCase {
    private func ask(_ script: String, timeout: Double = 5, take: (([String: Any], ([String: Any]) -> Void) -> Int?)? = nil) -> JSONChild.Outcome<Int> {
        JSONChild.ask("/bin/sh", ["-c", script], environment: ["PATH": "/usr/bin:/bin"], folder: "/", first: [["id": 1]], timeout: timeout,
                      take: take ?? { m, _ in m["answer"] as? Int })
    }
    private func text(_ o: JSONChild.Outcome<Int>) -> String { switch o { case .answer(let n): "answer \(n)"; case .ended: "ended"; case .timedOut: "timed out" } }

    func testTalksInLines() {
        XCTAssertEqual(text(ask(#"read a; echo 'not json'; echo '{"answer":"no"}'; echo '{"answer":4}'"#)), "answer 4")
        let both = ask(#"read a; echo "$a"; read b; echo '{"answer":7}'"#) { m, send in
            if m["id"] as? Int == 1 { send(["id": 2]) }
            return m["answer"] as? Int
        }
        XCTAssertEqual(text(both), "answer 7")
        XCTAssertEqual(text(ask("exit 3")), "ended")
        XCTAssertEqual(text(JSONChild.ask("/no/such/command", [], environment: [:], folder: "/", first: [], timeout: 1) { _, _ in 1 }), "ended")
    }

    func testEveryProcessIsEnded() {
        let file = NSTemporaryDirectory() + "json-child-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: file) }
        let started = Date()
        // The child ignores SIGTERM and has a child of its own, as the Node script has.
        XCTAssertEqual(text(ask("trap '' TERM; sleep 60 & echo $! > \(file); echo $$ >> \(file); wait; sleep 60", timeout: 0.5)), "timed out")
        XCTAssertLessThan(-started.timeIntervalSinceNow, 3)
        let pids = ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { pid_t($0) }
        XCTAssertEqual(pids.count, 2)
        usleep(100_000)
        for pid in pids { XCTAssertNotEqual(kill(pid, 0), 0, "a process was left behind") }
    }

    func testVersionsSort() {
        XCTAssertEqual(ToolFinder.version("codex-cli 0.99.0-alpha.5"), [0, 99, 0, 0, 5]); XCTAssertEqual(ToolFinder.version("codex-cli 0.99.0\n"), [0, 99, 0, 1, 0]); XCTAssertNil(ToolFinder.version("codex"))
        XCTAssertEqual(ToolFinder.newestFirst([("old", [0, 9, 0, 1, 0]), ("none", nil), ("alpha", [0, 99, 0, 0, 5]), ("new", [0, 99, 0, 1, 0]), ("later alpha", [0, 100, 0, 0, 1])]), ["later alpha", "new", "alpha", "old"])
    }

    func testASlowVersionIsAskedAgain() {
        var versions = ToolVersions()
        XCTAssertTrue(versions.isDue("codex", now: 1000))
        versions.took(nil, for: "codex", at: 1000)
        XCTAssertNil(versions.version("codex")); XCTAssertFalse(versions.isDue("codex", now: 1000 + ToolVersions.retry - 1), "not at every look")
        XCTAssertTrue(versions.isDue("codex", now: 1000 + ToolVersions.retry)); XCTAssertTrue(versions.isDue("codex", now: 900), "a clock that was wrong")
        versions.took([1, 2, 3, 1, 0], for: "codex", at: 1100)
        XCTAssertEqual(versions.version("codex"), [1, 2, 3, 1, 0]); XCTAssertFalse(versions.isDue("codex", now: 99_999), "said once, kept")
    }

    func testFindsCodexWithoutAPath() throws {
        let home = RealPath.of(NSTemporaryDirectory()) + "/finder-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: home) }
        let wanted = [".nvm/versions/node/v24.13.0/bin/codex", ".vscode/extensions/openai.chatgpt-26.1.1-darwin-arm64/bin/macos-aarch64/codex"]
        for path in wanted + [".vscode/extensions/other.tool-1/bin/macos-aarch64/codex"] {
            let full = home + "/" + path
            try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: full, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        }
        XCTAssertEqual(ToolFinder.codexCandidates(home: home).filter { $0.hasPrefix(home) }, wanted.map { home + "/" + $0 })
    }

    func testEnvironment() {
        let base = ["HOME": "/Users/sam", "CODEX_HOME": "/elsewhere", "CLAUDE_CONFIG_DIR": "/elsewhere", "PATH": "/x"]
        let own = ToolFinder.environment(for: "/n/v24/bin/codex", tool: .codex, folder: nil, base: base)
        XCTAssertNil(own["CODEX_HOME"]); XCTAssertNil(own["CLAUDE_CONFIG_DIR"]); XCTAssertEqual(own["HOME"], "/Users/sam", "HOME never changes: the Keychain login hangs on it")
        XCTAssertTrue(own["PATH"]!.hasPrefix("/n/v24/bin:/opt/homebrew/bin:"))
        let work = ToolFinder.environment(for: "/b/claude", tool: .claude, folder: "/w", base: base)
        XCTAssertEqual(work["CLAUDE_CONFIG_DIR"], "/w"); XCTAssertNil(work["CODEX_HOME"])
    }
}
