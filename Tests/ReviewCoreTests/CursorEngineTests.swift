import XCTest
@testable import ReviewCore

final class CursorEngineTests: XCTestCase {
    // MARK: Guard (runs the generated script with node)

    private var node: String? {
        ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func makeRunner() throws -> (scratch: String, run: (String, [String: Any]) throws -> (allowed: Bool, events: String)) {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("cursor-guard-\(UUID().uuidString)").resolvingSymlinksInPath().path
        try FileManager.default.createDirectory(atPath: scratch + "/out", withIntermediateDirectories: true)
        let plan = CursorRunner.Plan(scratch: scratch, repo: "/repo", skillDir: "/skill", home: "/home/x", node: node ?? "/usr/bin/node", bbget: "/home/x/bbget", model: "m", agentFiles: [])
        XCTAssertTrue(CursorRunner.write(plan))
        let guardPath = scratch + "/cursor-runner/.cursor/hooks/guard.mjs"
        let node = self.node ?? "/usr/bin/node"
        let run: (String, [String: Any]) throws -> (Bool, String) = { tool, input in
            let payload: [String: Any] = ["hook_event_name": "preToolUse", "conversation_id": "c1", "user_email": "someone@example.com", "tool_name": tool, "tool_input": input]
            return try Self.invoke(node: node, guardPath: guardPath, stdin: try JSONSerialization.data(withJSONObject: payload), events: scratch + "/cursor-events.jsonl")
        }
        return (scratch, run)
    }

    private static func invoke(node: String, guardPath: String, stdin: Data, events: String) throws -> (allowed: Bool, events: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: node)
        process.arguments = [guardPath]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        input.fileHandleForWriting.write(stdin)
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let answer = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["permission"] as? String
        return (answer == "allow", (try? String(contentsOfFile: events, encoding: .utf8)) ?? "")
    }

    func testGuardAllowsAWriteInTheScratchFolderOnly() throws {
        try XCTSkipIf(node == nil, "node is not installed")
        let (scratch, run) = try makeRunner()
        XCTAssertTrue(try run("Write", ["path": scratch + "/review.md", "contents": "x"]).allowed)
        XCTAssertFalse(try run("Write", ["path": "/tmp/outside.md", "contents": "x"]).allowed)
        XCTAssertFalse(try run("Write", ["path": scratch + "/../escape.md", "contents": "x"]).allowed)
        XCTAssertFalse(try run("Write", ["path": scratch + "/out.json", "contents": "x"]).allowed, "the app's own files are not writable")
        XCTAssertFalse(try run("Write", ["path": scratch + "/cursor-runner/.cursor/hooks/guard.mjs", "contents": "x"]).allowed, "the guard cannot rewrite itself")
    }

    func testGuardRefusesOutputFlagsRedirectsAndTee() throws {
        try XCTSkipIf(node == nil, "node is not installed")
        let (scratch, run) = try makeRunner()
        XCTAssertTrue(try run("Shell", ["command": "git -C /repo log --oneline -5"]).allowed)
        XCTAssertTrue(try run("Shell", ["command": "git -C /repo diff main...HEAD --stat | head -20"]).allowed)
        XCTAssertFalse(try run("Shell", ["command": "git -C /repo diff --output=\(scratch)/x main"]).allowed)
        XCTAssertFalse(try run("Shell", ["command": "git log > \(scratch)/x"]).allowed)
        XCTAssertFalse(try run("Shell", ["command": "git log | tee \(scratch)/x"]).allowed)
        XCTAssertFalse(try run("Shell", ["command": "curl https://example.com"]).allowed)
        XCTAssertFalse(try run("Shell", ["command": "echo $(whoami)"]).allowed)
        XCTAssertFalse(try run("Shell", ["command": "git commit -m x"]).allowed)
    }

    func testGuardRefusesBadInputAndUnknownTools() throws {
        try XCTSkipIf(node == nil, "node is not installed")
        let (scratch, run) = try makeRunner()
        let guardPath = scratch + "/cursor-runner/.cursor/hooks/guard.mjs"
        for bad in ["not json", "{}", #"{"hook_event_name":"preToolUse","tool_name":5,"tool_input":{}}"#, #"{"hook_event_name":"preToolUse","tool_name":"Write"}"#] {
            let answer = try Self.invoke(node: node!, guardPath: guardPath, stdin: Data(bad.utf8), events: scratch + "/cursor-events.jsonl")
            XCTAssertFalse(answer.allowed, bad)
        }
        XCTAssertFalse(try run("WebFetch", ["url": "https://example.com"]).allowed)
        XCTAssertTrue(try run("Read", ["path": "/repo/a.ts"]).allowed)
    }

    func testGuardLogsLaneEventsWithoutTheEmailOrACommandLine() throws {
        try XCTSkipIf(node == nil, "node is not installed")
        let (_, run) = try makeRunner()
        _ = try run("Shell", ["command": "git -C /repo log --oneline -5 --author secret-person"])
        let events = try run("Read", ["path": "/repo/a.ts"]).events
        XCTAssertFalse(events.contains("example.com"))
        XCTAssertFalse(events.contains("secret-person"))
        let first = try XCTUnwrap(events.split(separator: "\n").first.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] })
        XCTAssertEqual(first["conversation_id"] as? String, "c1")
        XCTAssertEqual(first["tool"] as? String, "Shell")
    }

    // MARK: cli.json, hooks.json, agents

    func testCliJSONAllowsTheClaudeAllowListAndNothingBroader() throws {
        let json = CursorRunner.cliJSON(scratch: "/s", repo: "/r", skillDir: "/k", bbget: "/h/bbget", home: "/h")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let permissions = try XCTUnwrap(object["permissions"] as? [String: [String]])
        let allow = try XCTUnwrap(permissions["allow"]), deny = try XCTUnwrap(permissions["deny"])
        for rule in ["Shell(git:log*)", "Shell(git:-C * diff*)", "Shell(git:worktree add*)", "Shell(rg)", "Shell(/h/bbget)", "Write(/s/**)", "Read(/r/**)"] {
            XCTAssertTrue(allow.contains(rule), rule)
        }
        for rule in ["Shell(git)", "Shell(git:*)", "Shell(git:commit*)", "Shell(git:push*)", "Shell(git:checkout*)", "Shell(curl)", "Shell(*)", "Write(**)", "Write(/r/**)"] {
            XCTAssertFalse(allow.contains(rule), rule)
        }
        XCTAssertTrue(deny.contains("Write(/r/**)"))
        XCTAssertTrue(deny.contains("Write(/h/.cursor/**)"))
        XCTAssertTrue(deny.contains("Shell(curl)"))
        XCTAssertNil(object["approvalMode"], "the project file cannot set it: the schema rejects the key")
    }

    func testHooksJSONQuotesPathsAndFailsClosed() throws {
        let text = CursorRunner.hooksJSON(node: "/opt/homebrew/bin/node", guardPath: "/Users/x/Library/Application Support/AINotch/g's.mjs")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let hook = try XCTUnwrap(((object["hooks"] as? [String: Any])?["preToolUse"] as? [[String: Any]])?.first)
        XCTAssertEqual(hook["failClosed"] as? Bool, true)
        XCTAssertEqual(hook["command"] as? String, "'/opt/homebrew/bin/node' '/Users/x/Library/Application Support/AINotch/g'\\''s.mjs'")
    }

    func testAgentFileIsConvertedWithTheModelAndWithoutClaudeKeys() throws {
        let source = "---\nname: homes-pr-lens\ndescription: Reviews one area: correctness, security.\ntools: Read, Grep, Glob, Bash, Write\nmodel: opus\neffort: high\n---\nUse Bash for git. Write the report.\n"
        let agent = try XCTUnwrap(CursorRunner.convertAgent(source, model: "composer-2.5"))
        XCTAssertEqual(agent.name, "homes-pr-lens")
        XCTAssertTrue(agent.text.contains("model: composer-2.5"))
        XCTAssertTrue(agent.text.contains("readonly: false"))
        XCTAssertTrue(agent.text.contains(#"description: "Reviews one area: correctness, security.""#))
        XCTAssertFalse(agent.text.contains("tools:"))
        XCTAssertFalse(agent.text.contains("effort:"))
        XCTAssertTrue(agent.text.contains("Use Shell for git."))
        XCTAssertNil(CursorRunner.convertAgent("---\nname: ../evil\n---\nbody", model: "m"))
        XCTAssertNil(CursorRunner.convertAgent("no front matter", model: "m"))
    }

    func testArgumentsNeverCarryForceOrYolo() {
        let args = CursorRunner.arguments(model: "composer-2.5", scratch: "/s", repo: "/r", skillDir: "/k", prompt: "do it")
        XCTAssertFalse(args.contains("--force") || args.contains("--yolo") || args.contains("-f"))
        XCTAssertEqual(args.last, "do it")
        XCTAssertEqual(args[args.firstIndex(of: "--workspace")! + 1], "/s/cursor-runner")
        XCTAssertTrue(args.contains("--trust"))
    }

    func testApprovalModeMustBeAllowlist() {
        func mode(_ json: String) -> CursorRunner.Approval { CursorRunner.approval(configData: Data(json.utf8)) }
        XCTAssertEqual(mode(#"{"approvalMode":"allowlist"}"#), .allowlist)
        XCTAssertEqual(mode("{}"), .allowlist)
        XCTAssertNotNil(mode(#"{"approvalMode":"unrestricted"}"#).refusal)
        XCTAssertNotNil(mode(#"{"approvalMode":"auto-review"}"#).refusal)
        XCTAssertNil(CursorRunner.approval(configData: nil).refusal)
    }

    // MARK: Models

    private let sample = """
    Available models

    auto - Auto (default)
    claude-opus-5-thinking-high - Opus 5 Thinking High
    claude-fable-5 - Fable 5 (NO ZDR)
    composer-2.5 - Composer 2.5 (current)
    not a model line
    """

    func testModelListIsParsedAndNoZDRIsHiddenByDefault() {
        let models = CursorModels.parse(sample)
        XCTAssertEqual(models.map(\.id), ["auto", "claude-opus-5-thinking-high", "claude-fable-5", "composer-2.5"])
        XCTAssertEqual(models.first { $0.id == "claude-fable-5" }?.zdr, false)
        XCTAssertEqual(models.first { $0.id == "claude-fable-5" }?.name, "Fable 5")
        XCTAssertEqual(models.first { $0.id == "composer-2.5" }?.name, "Composer 2.5")
        XCTAssertFalse(CursorModels.visible(models, showNoZDR: false).contains { $0.id == "claude-fable-5" })
        XCTAssertTrue(CursorModels.visible(models, showNoZDR: true).contains { $0.id == "claude-fable-5" })
        let split = CursorModels.split(models, showNoZDR: false)
        XCTAssertEqual(split.top.map(\.id), ["claude-opus-5-thinking-high", "composer-2.5"])
        XCTAssertEqual(split.more.map(\.id), ["auto"])
    }

    func testDefaultModelIsOpusWhenListedElseFirstWithZDR() {
        let models = CursorModels.parse(sample)
        XCTAssertEqual(CursorModels.defaultID(models, showNoZDR: false), "claude-opus-5-thinking-high")
        XCTAssertEqual(CursorModels.defaultID(models, showNoZDR: false, saved: "composer-2.5"), "composer-2.5")
        XCTAssertEqual(CursorModels.defaultID(models, showNoZDR: false, saved: "claude-fable-5"), "claude-opus-5-thinking-high", "a hidden model is not kept as the default")
        let without = models.filter { $0.id != "claude-opus-5-thinking-high" && !$0.id.hasPrefix("auto") }
        XCTAssertEqual(CursorModels.defaultID(without, showNoZDR: false), "composer-2.5")
        XCTAssertNil(CursorModels.defaultID([], showNoZDR: false))
    }

    // MARK: Ledger

    func testEngineIsStoredOnTheRecordAndOldRecordsReadAsClaude() throws {
        var record = ReviewRecord(key: "w/r#1", head: "aaaaaaaaaaaa", phase: .done, auto: false, queuedAt: 1)
        record.engine = ReviewEngine.cursor.rawValue
        record.model = "composer-2.5"
        let back = try JSONDecoder().decode(ReviewRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(back.pick, ReviewPick(engine: .cursor, model: "composer-2.5"))
        let old = try JSONDecoder().decode(ReviewRecord.self, from: JSONEncoder().encode(ReviewRecord(key: "w/r#2", head: "bbbbbbbbbbbb", phase: .done, auto: false, queuedAt: 1)))
        XCTAssertEqual(old.reviewEngine, .claude)
        XCTAssertEqual(old.pick.engine, .claude)
        XCTAssertEqual(ReviewPick.resolve(picked: nil, last: back.pick, fallback: ReviewPick(.standard)), back.pick, "a re-review reuses the last engine and model")
        XCTAssertEqual(ReviewPick.resolve(picked: ReviewPick(.standard), last: back.pick, fallback: ReviewPick(.standard)).engine, .claude)
    }

    // MARK: Stream and lanes

    private func write(_ lines: [String], to url: URL) throws { try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8) }

    func testResultLineBecomesTheReviewOutputWithRefusals() throws {
        let stream = Data("""
        {"type":"system","subtype":"init","session_id":"s1"}
        {"type":"result","subtype":"success","is_error":false,"duration_ms":4200,"result":"VERDICT: APPROVE","session_id":"s1"}
        """.utf8)
        let events = Data("""
        {"ts":1,"conversation_id":"s1","tool":"Shell","target":"git","decision":"deny: output option"}
        {"ts":2,"conversation_id":"s1","tool":"Write","target":"x.md","decision":"deny: writes are limited"}
        {"ts":3,"conversation_id":"s1","tool":"Read","target":"a.ts","decision":"allow"}
        """.utf8)
        let out = try XCTUnwrap(CursorStream.output(stream: stream, events: events))
        XCTAssertEqual(out.text, "VERDICT: APPROVE")
        XCTAssertFalse(out.isError)
        XCTAssertEqual(out.durationSeconds, 4.2)
        XCTAssertEqual(out.sessionID, "s1")
        XCTAssertEqual(out.denied, ["Bash", "Write"])
        XCTAssertEqual(out.deniedDetail, ["Shell git", "Write x.md"])
        XCTAssertNil(CursorStream.output(stream: Data(#"{"type":"system","subtype":"init","session_id":"s1"}"#.utf8)))
    }

    func testLanesAreBuiltFromTheStreamTaskCallsAndTheEventsFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cursor-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stream = dir.appendingPathComponent("cursor-stream.jsonl"), events = dir.appendingPathComponent("cursor-events.jsonl")
        let prompt = "Review. REPORT: /s/lens-correctness-1.md now"
        try write([
            #"{"type":"system","subtype":"init","session_id":"lead"}"#,
            #"{"type":"tool_call","subtype":"started","call_id":"t1","timestamp_ms":1000000,"tool_call":{"taskToolCall":{"args":{"agentId":"call-id","prompt":"\#(prompt)","subagentType":{"custom":{"name":"homes-pr-lens"}}}}}}"#,
            #"{"type":"tool_call","subtype":"started","call_id":"r1","timestamp_ms":1001000,"tool_call":{"readToolCall":{"args":{"path":"/repo/main.ts"}}}}"#,
        ], to: stream)
        try write([
            #"{"ts":1000.5,"conversation_id":"lead","tool":"Read","target":"/repo/main.ts","decision":"allow"}"#,
            #"{"ts":1001.5,"conversation_id":"agent-1","tool":"Read","target":"/repo/util.ts","decision":"allow"}"#,
            #"{"ts":1002.5,"conversation_id":"agent-1","tool":"Shell","target":"git","decision":"allow"}"#,
            #"{"ts":1003.5,"conversation_id":"agent-1","tool":"Write","target":"/s/x","decision":"deny: writes are limited"}"#,
        ], to: events)
        let tracker = CursorLiveTracker()
        let live = tracker.update(stream: stream, events: events, now: 1004)
        XCTAssertTrue(live.found)
        let agent = try XCTUnwrap(live.agents[LivePassKey(area: "correctness", chunk: 1, pass: 1)])
        XCTAssertEqual(agent.steps, 2, "a refused call is not a step")
        XCTAssertEqual(agent.action, LiveAction(.run, "git"))
        XCTAssertEqual(live.mainSteps, 2, "the lead: a Task start and a Read from the stream, its events are not counted twice")
        XCTAssertFalse(live.mainEnded)
        // Finished: the result names the conversation the events carry, and the lane ends.
        let handle = try FileHandle(forWritingTo: stream)
        try handle.seekToEnd()
        handle.write(Data((#"{"type":"tool_call","subtype":"completed","call_id":"t1","timestamp_ms":1005000,"tool_call":{"taskToolCall":{"args":{"agentId":"call-id","prompt":"\#(prompt)"},"result":{"success":{"agentId":"agent-1"}}}}}"# + "\n").utf8))
        try handle.close()
        let after = tracker.update(stream: stream, events: events, now: 1006)
        let ended = try XCTUnwrap(after.agents[LivePassKey(area: "correctness", chunk: 1, pass: 1)])
        XCTAssertTrue(ended.ended)
        XCTAssertEqual(ended.steps, 2)
    }
}
