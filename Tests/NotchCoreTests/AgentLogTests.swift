import XCTest
@testable import NotchCore

/// The steps of an agent read from its log, on made-up lines.
final class AgentLogTests: XCTestCase {
    private var path = ""
    override func setUp() { path = NSTemporaryDirectory() + "agent-log-\(UUID().uuidString).jsonl" }
    override func tearDown() { try? FileManager.default.removeItem(atPath: path) }

    private let zero = 1_800_000_000.0
    private func stamp(_ s: Double) -> String { DayTranscript.stamp(zero + s) + ".000Z" }
    private func json(_ value: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self) }
    private func call(_ id: String, _ tool: String, _ input: [String: Any], at s: Double, reply: String? = nil, output: Int = 0) -> String {
        json(["type": "assistant", "timestamp": stamp(s), "isSidechain": true,
              "message": ["id": reply ?? "m\(id)", "model": "claude-haiku-4-5", "usage": ["input_tokens": 0, "output_tokens": output], "content": [["type": "tool_use", "id": id, "name": tool, "input": input]]]])
    }
    private func answer(_ id: String, at s: Double, text: String = "ok") -> String {
        json(["type": "user", "timestamp": stamp(s), "isSidechain": true, "message": ["content": [["type": "tool_result", "tool_use_id": id, "content": text]]]])
    }
    private func says(_ text: String, at s: Double, stop: String = "end_turn") -> String {
        json(["type": "assistant", "timestamp": stamp(s), "isSidechain": true, "message": ["id": "t\(s)", "model": "claude-haiku-4-5", "stop_reason": stop, "content": [["type": "text", "text": text]]]])
    }
    private func told(_ text: String, at s: Double) -> String { json(["type": "user", "timestamp": stamp(s), "isSidechain": true, "message": ["content": text]]) }
    private func write(_ lines: [String], end: String = "\n") {
        let data = Data((lines.joined(separator: "\n") + end).utf8)
        if let handle = FileHandle(forWritingAtPath: path) { handle.seekToEndOfFile(); handle.write(data); try? handle.close() } else { try? data.write(to: URL(fileURLWithPath: path)) }
    }

    func testStepsWithTheirTimesAndWords() {
        write([told("Build the slot list. Then stop.", at: 0), call("a", "Read", ["file_path": "/x/y/TimeSlots.tsx"], at: 5), answer("a", at: 6),
               call("b", "Edit", ["file_path": "/x/y/rules.ts"], at: 8), answer("b", at: 9),
               call("c", "Bash", ["command": "npx jest --token=abc", "description": "Run tests"], at: 10), answer("c", at: 70), says("Made the list.", at: 72)])
        let log = AgentLog(path: path)
        XCTAssertTrue(log.refresh())
        let h = log.history
        XCTAssertEqual(h.steps.map(\.sort), [.read, .edit, .run])
        XCTAssertEqual(h.steps.map(\.did), ["Read TimeSlots.tsx", "Edited rules.ts", "Ran the tests"])
        XCTAssertEqual(h.steps.map { $0.at - zero }, [5, 8, 10])
        XCTAssertEqual(h.steps[2].end.map { $0 - zero }, 70)
        XCTAssertEqual(h.task, "Build the slot list. Then stop.")
        XCTAssertEqual(h.ended.map { $0 - zero }, 72)
        XCTAssertEqual(h.result, "Made the list")
    }

    func testOnlyTheNewPartIsReadAndAHalfLineWaits() {
        write([told("Go", at: 0), call("a", "Read", ["file_path": "a.ts"], at: 1)])
        let log = AgentLog(path: path)
        XCTAssertTrue(log.refresh())
        XCTAssertFalse(log.refresh())
        let read = log.bytesRead, line = answer("a", at: 3), cut = line.index(line.startIndex, offsetBy: 60)
        write([String(line[..<cut])], end: "")
        XCTAssertFalse(log.refresh())
        XCTAssertNil(log.history.steps[0].end)
        write([String(line[cut...])])
        XCTAssertTrue(log.refresh())
        XCTAssertEqual(log.history.steps[0].end.map { $0 - zero }, 3)
        XCTAssertLessThan(log.bytesRead - read, 400)
    }

    func testAHugeAnswerEndsItsStepWithoutBeingParsed() {
        write([call("a", "Read", ["file_path": "a.png"], at: 1), answer("a", at: 4, text: String(repeating: "x", count: AgentLog.bigLine + 10))])
        let log = AgentLog(path: path)
        _ = log.refresh()
        XCTAssertEqual(log.history.steps[0].end.map { $0 - zero }, 4)
    }

    func testARepliesUsageCountsOnce() {
        write([call("a", "Read", ["file_path": "a.ts"], at: 1, reply: "m", output: 1000), call("b", "Read", ["file_path": "b.ts"], at: 1, reply: "m", output: 1000)])
        let log = AgentLog(path: path)
        _ = log.refresh()
        let once = Pricing.tally(model: "claude-haiku-4-5", usage: ["input_tokens": 0, "output_tokens": 1000]).cost
        XCTAssertGreaterThan(once, 0)
        XCTAssertEqual(log.history.cost, once, accuracy: 1e-9)
        XCTAssertEqual(log.history.spends.map { $0.at - zero }, [1])
        // The reply goes on with more words: the latest usage takes the place of the one before; a new reply is one more.
        write([call("c", "Read", ["file_path": "c.ts"], at: 2, reply: "m", output: 3000), call("d", "Read", ["file_path": "d.ts"], at: 9, reply: "n", output: 1000)])
        _ = log.refresh()
        XCTAssertEqual(log.history.spends.map { ($0.cost ?? -1) / once }, [3, 1])
    }

    func testAModelWithoutAPriceIsNotFree() {
        write([json(["type": "assistant", "timestamp": stamp(1), "message": ["id": "m", "model": "some-new-model", "usage": ["output_tokens": 10], "content": []]])])
        let log = AgentLog(path: path)
        _ = log.refresh()
        XCTAssertEqual(log.history.spends, [AgentSpend(at: zero + 1, cost: nil)])
    }

    func testASentOnAgentBeginsAnewAfterARest() {
        write([told("First", at: 0), says("Done one.", at: 60), told("Second", at: 200), says("Done two.", at: 260), told("Third", at: 90_000), call("a", "Read", ["file_path": "a.ts"], at: 90_010)])
        let log = AgentLog(path: path)
        _ = log.refresh()
        XCTAssertEqual(log.history.from.map { $0 - zero }, 90_000)
        XCTAssertNil(log.history.ended)
        XCTAssertEqual(log.history.task, "First")
    }

    func testALogThatStoppedShortBeginsAnewToo() {
        write([told("First", at: 0), call("a", "Read", ["file_path": "a.ts"], at: 10), answer("a", at: 11), told("Go on", at: 50_000), call("b", "Read", ["file_path": "b.ts"], at: 50_010)])
        let log = AgentLog(path: path)
        _ = log.refresh()
        XCTAssertEqual(log.history.from.map { $0 - zero }, 50_000)
        // A command that ran three quarters of an hour is no rest.
        write([answer("b", at: 50_011), call("c", "Bash", ["command": "x"], at: 50_020), told("Also this", at: 52_720)])
        _ = log.refresh()
        XCTAssertEqual(log.history.from.map { $0 - zero }, 50_000)
    }

    func testACallThatNeverCameBackIsOverWithTheNextReply() {
        write([call("a", "Bash", ["command": "sleep 5"], at: 1), call("b", "Read", ["file_path": "b.ts"], at: 90)])
        let log = AgentLog(path: path)
        _ = log.refresh()
        XCTAssertEqual(log.history.steps[0].end.map { $0 - zero }, 90)
        XCTAssertNil(log.history.steps[1].end)
    }

    func testAChatTellsWhatYouAskedAndNotItsReports() {
        func line(_ text: String, _ origin: String?, at s: Double) -> String {
            var e: [String: Any] = ["type": "user", "timestamp": stamp(s), "message": ["content": text]]
            if let origin { e["origin"] = ["kind": origin] }
            return json(e)
        }
        write([line("Build the booking page", "human", at: 0), line("<task-notification><status>completed</status></task-notification>", "task-notification", at: 20)])
        let log = AgentLog(path: path, isChat: true)
        _ = log.refresh()
        XCTAssertEqual(log.history.asks.map(\.text), ["Build the booking page"])
    }

    func testTheLastThingYouWroteIsFoundHoweverLongAgo() {
        func line(_ fields: [String: Any], at s: Double) -> String { json(fields.merging(["timestamp": stamp(s)]) { $1 }) }
        func mine(_ text: String, at s: Double, _ more: [String: Any] = [:]) -> String { line(["type": "user", "origin": ["kind": "human"], "message": ["content": text]].merging(more) { $1 }, at: s) }
        // Sent while it worked, with a picture: its words are one of several parts.
        let queued = line(["type": "attachment", "attachment": ["type": "queued_command", "origin": ["kind": "human"], "prompt": [["type": "text", "text": "Now fix the map"], ["type": "image", "source": ["data": "x"]]]]], at: 100)
        write([mine("The first message", at: 0), mine("The second", at: 50), queued])
        // Everything that is not yours, and more than one part of the file of it.
        let filler = String(repeating: "y", count: 60_000)
        var noise = (0..<160).map { answer("n\($0)", at: 110 + Double($0), text: filler) }
        noise += [mine("<task-notification>done</task-notification>", at: 300), mine("A summary of it all", at: 301, ["isCompactSummary": true]), mine("A reminder", at: 302, ["isMeta": true]),
                  mine("A report", at: 303, ["origin": ["kind": "task-notification"]]), mine("[Request interrupted by user]", at: 304), mine("Another agent's", at: 305, ["isSidechain": true]),
                  line(["type": "attachment", "attachment": ["type": "queued_command", "origin": ["kind": "task-notification"], "prompt": "A queued report"]], at: 306)]
        write(noise + [mine("After it", at: 900)])
        func last(_ s: Double) -> String? { AgentLog.lastAsk(in: path, before: zero + s)?.text }
        XCTAssertEqual(last(800), "Now fix the map")
        XCTAssertEqual(last(99), "The second")
        XCTAssertEqual(last(1000), "After it")
        XCTAssertNil(last(-1))
        XCTAssertNil(AgentLog.lastAsk(in: path + "none", before: zero))
        let log = AgentLog(path: path, isChat: true)
        _ = log.refresh()
        XCTAssertEqual(log.history.asks.map(\.text), ["The first message", "The second", "Now fix the map", "After it"])
    }

    func testWhatYouWroteBetweenVeryLongLinesIsFound() {
        func mine(_ text: String, at s: Double) -> String { json(["type": "user", "timestamp": stamp(s), "origin": ["kind": "human"], "message": ["content": text]]) }
        // Megabytes without a time in them: the place a time is looked up at lies far before the words.
        let long = String(repeating: "y", count: 3_600_000)
        write([mine("The first message", at: 0), answer("a", at: 10, text: long), mine("The one that counts", at: 20), answer("b", at: 30, text: long), mine("After it", at: 900)])
        XCTAssertEqual(AgentLog.lastAsk(in: path, before: zero + 800)?.text, "The one that counts")
    }

    func testWhatYouSaidToAPrompt() {
        func back(_ id: String, at s: Double, _ more: [String: Any], error: Bool = false) -> String {
            json(["type": "user", "timestamp": stamp(s), "message": ["content": [["type": "tool_result", "tool_use_id": id, "content": "x", "is_error": error] as [String: Any]]]].merging(more) { $1 })
        }
        func reply(_ more: [String: Any], tool: String = "Bash", error: Bool = false) -> AgentReply? {
            try? FileManager.default.removeItem(atPath: path)
            write([call("a", tool, tool == "AskUserQuestion" ? ["questions": [["question": "Which one?"]]] : ["command": "x"], at: 1), back("a", at: 9, more, error: error)])
            let log = AgentLog(path: path); _ = log.refresh()
            XCTAssertEqual(log.history.steps.count, 1)
            return log.history.steps.first?.reply
        }
        XCTAssertEqual(reply(["permissionDecision": ["decision": "accept", "source": "user_temporary"]]), .allowed)
        XCTAssertEqual(reply(["permissionDecision": ["decision": "reject", "source": "user_reject"], "toolDenialKind": "user-rejected"], error: true), .refused)
        XCTAssertNil(reply([:]), "nothing recorded: not known")
        XCTAssertNil(reply([:], error: true), "a command that failed is not a no")
        XCTAssertEqual(reply(["toolUseResult": ["answers": ["Which one?": "The red one"]]], tool: "AskUserQuestion"), .said(["The red one"]))
        XCTAssertEqual(reply(["toolDenialKind": "user-rejected"], tool: "AskUserQuestion", error: true), .closed)
    }

    func testAPromptIsAskedWithoutItsCommand() {
        XCTAssertEqual(AgentStepWords.asking(tool: "Bash", doing: "Running the tests"), "Run the tests?")
        XCTAssertEqual(AgentStepWords.asking(tool: "Edit", doing: "Editing rules.ts"), "Change rules.ts?")
        XCTAssertFalse(AgentStepWords.asking(tool: "Bash", doing: nil).isEmpty)
        XCTAssertFalse(AgentStepWords.asking(tool: "", doing: nil).isEmpty)
    }

    func testNothingSecretIsEverShown() {
        let secret = "sk_live_4f9aK2mQ8zR7tY1w"
        for words in [AgentStepWords.of(tool: "Bash", input: ["command": "curl -H 'Authorization: Bearer \(secret)' https://a.b", "description": "Call https://a.b with \(secret) for me@example.com"]),
                      .of(tool: "Bash", input: ["command": "./x \(secret)"]), .of(tool: "Bash", input: ["command": "./x", "description": "Use password hunter2"]),
                      .of(tool: "Read", input: ["file_path": "/a/\(secret)"]), .of(tool: "Read", input: ["file_path": "/a/me@example.com.txt"]),
                      .of(tool: "Edit", input: ["file_path": "/Users/someone/a/ba24bfa0-6c35-4ad8-8461-f8bd8bfc6445"])] {
            for text in [words.doing, words.did] {
                for bad in [secret, "me@", "hunter2", "https", "Bearer", "curl", "/Users", "ba24bfa0"] { XCTAssertFalse(text.contains(bad), "\(text) has \(bad)") }
            }
        }
        let closing = "Signed in with token \(secret) and password hunter2 as me@example.com, see https://a.b/c and /Users/someone/x/rules.ts."
        let line = AgentText.line(closing) ?? ""
        for bad in [secret, "hunter2", "me@", "https", "/Users"] { XCTAssertFalse(line.contains(bad), "\(line) has \(bad)") }
        XCTAssertTrue(line.contains("rules.ts"), line)
    }

    func testTheClosingLineIsItsOwnFirstSentence() {
        XCTAssertEqual(AgentText.line("## Result\n\n**All 41 tests pass.** I also read v1.2 of the plan."), "All 41 tests pass")
        XCTAssertEqual(AgentText.line("```\ncode here\n```\n| a | b |\n- Fixed `rules.ts` and the list"), "Fixed rules.ts and the list")
        XCTAssertEqual(AgentText.line("# Two prices fixed"), "Two prices fixed")
        XCTAssertNil(AgentText.line("```\nonly code here\n```"))
        XCTAssertNil(AgentText.line(nil))
        XCTAssertEqual(AgentText.line(String(repeating: "word ", count: 60), limit: 20)?.count ?? 99, 20, accuracy: 6)
    }
}

private func XCTAssertEqual(_ a: Int, _ b: Int, accuracy: Int, file: StaticString = #filePath, line: UInt = #line) { XCTAssertLessThanOrEqual(abs(a - b), accuracy, file: file, line: line) }
