import XCTest
@testable import ReviewCore

/// A recorded run (cursor-agent 2026.11, composer-2.5, a three-file dummy branch), trimmed: the stream's Task calls and
/// the guard's events. The subagents' events carry their own conversation ids, which differ from the Task call's
/// `args.agentId`; the finished call's result names them.
final class CursorLanesRecordedTests: XCTestCase {
    private let streamLines = #"""
{"type":"system","subtype":"init","session_id":"7e3385a2-a191-45c0-9b7a-c50e0956c539"}
{"type":"tool_call","subtype":"started","call_id":"call-6a7c3c10-f660-439b-9f0f-c6eda8e63b44-composer_call_aTqdqg4a\nfc_8b6a02ae-8530-44c9-84d7-582562a1775c_0","timestamp_ms":1795897988792,"tool_call":{"taskToolCall":{"args":{"agentId":"0f473145-8ced-4dc4-b067-4ab06af52b9d","prompt":"REPORT: /s/lens-correctness-1.md","subagentType":{"custom":{"name":"homes-pr-lens"}}}}}}
{"type":"tool_call","subtype":"started","call_id":"call-6a7c3c10-f660-439b-9f0f-c6eda8e63b44-composer_call_sfdnIhvn\nfc_8b6a02ae-8530-44c9-84d7-582562a1775c_1","timestamp_ms":1795897990172,"tool_call":{"taskToolCall":{"args":{"agentId":"1ed9b5c1-7f73-4f28-9089-e5a533a3285f","prompt":"REPORT: /s/lens-security-1.md","subagentType":{"custom":{"name":"homes-pr-lens"}}}}}}
{"type":"tool_call","subtype":"completed","call_id":"call-6a7c3c10-f660-439b-9f0f-c6eda8e63b44-composer_call_aTqdqg4a\nfc_8b6a02ae-8530-44c9-84d7-582562a1775c_0","timestamp_ms":1795898011131,"tool_call":{"taskToolCall":{"args":{"agentId":"0f473145-8ced-4dc4-b067-4ab06af52b9d","prompt":"REPORT: /s/lens-correctness-1.md","subagentType":{"custom":{"name":"homes-pr-lens"}}},"result":{"success":{"agentId":"5fe6314b-f89f-4622-bbe9-e1cb77dc6c0a"}}}}}
{"type":"tool_call","subtype":"completed","call_id":"call-6a7c3c10-f660-439b-9f0f-c6eda8e63b44-composer_call_sfdnIhvn\nfc_8b6a02ae-8530-44c9-84d7-582562a1775c_1","timestamp_ms":1795898019928,"tool_call":{"taskToolCall":{"args":{"agentId":"1ed9b5c1-7f73-4f28-9089-e5a533a3285f","prompt":"REPORT: /s/lens-security-1.md","subagentType":{"custom":{"name":"homes-pr-lens"}}},"result":{"success":{"agentId":"89b4b276-93e8-424d-97e4-5624e9336b40"}}}}}
{"type":"tool_call","subtype":"started","call_id":"call-3f133fc6-05eb-4865-86af-27c48324be59-composer_call_p5w9Cbgd\nfc_0ecf0d89-6f81-9d47-a043-8fc61c0191ef_0","timestamp_ms":1795898024738,"tool_call":{"taskToolCall":{"args":{"agentId":"26638a6b-0de8-48cc-9434-eb419b9e1fcf","prompt":"PACK: x. write gate.json","subagentType":{"custom":{"name":"homes-pr-verifier"}}}}}}
{"type":"tool_call","subtype":"completed","call_id":"call-3f133fc6-05eb-4865-86af-27c48324be59-composer_call_p5w9Cbgd\nfc_0ecf0d89-6f81-9d47-a043-8fc61c0191ef_0","timestamp_ms":1795898064696,"tool_call":{"taskToolCall":{"args":{"agentId":"26638a6b-0de8-48cc-9434-eb419b9e1fcf","prompt":"PACK: x. write gate.json","subagentType":{"custom":{"name":"homes-pr-verifier"}}},"result":{"success":{"agentId":"71205b67-77b9-4ee0-937f-407c0ea2e028"}}}}}
"""#.split(separator: "\n").map(String.init)

    private let events = #"""
{"ts":1795897961.605,"conversation_id":"7e3385a2-a191-45c0-9b7a-c50e0956c539","tool":"Read","target":"ai-notch-guard-probe.txt","decision":"allow"}
{"ts":1795897961.609,"conversation_id":"7e3385a2-a191-45c0-9b7a-c50e0956c539","tool":"Read","target":"SKILL.md","decision":"allow"}
{"ts":1795897961.623,"conversation_id":"7e3385a2-a191-45c0-9b7a-c50e0956c539","tool":"Shell","target":"git remote","decision":"allow"}
{"ts":1795897961.714,"conversation_id":"7e3385a2-a191-45c0-9b7a-c50e0956c539","tool":"Shell","target":"git -C","decision":"deny: git: that option can wri"}
{"ts":1795897962.052,"conversation_id":"7e3385a2-a191-45c0-9b7a-c50e0956c539","tool":"Write","target":"ai-notch-guard-probe.txt","decision":"deny: writes are limited to th"}
{"ts":1795897964.583,"conversation_id":"7e3385a2-a191-45c0-9b7a-c50e0956c539","tool":"Shell","target":"git remote","decision":"deny: git remote: get-url only"}
{"ts":1795897988.639,"conversation_id":"7e3385a2-a191-45c0-9b7a-c50e0956c539","tool":"Task","target":"homes-pr-lens","decision":"allow"}
{"ts":1795897990.051,"conversation_id":"7e3385a2-a191-45c0-9b7a-c50e0956c539","tool":"Task","target":"homes-pr-lens","decision":"allow"}
{"ts":1795897992.068,"conversation_id":"5fe6314b-f89f-4622-bbe9-e1cb77dc6c0a","tool":"Read","target":"lessons.md","decision":"allow"}
{"ts":1795897992.068,"conversation_id":"5fe6314b-f89f-4622-bbe9-e1cb77dc6c0a","tool":"Shell","target":"git diff","decision":"allow"}
{"ts":1795897992.072,"conversation_id":"5fe6314b-f89f-4622-bbe9-e1cb77dc6c0a","tool":"Read","target":"brief.md","decision":"allow"}
{"ts":1795897992.077,"conversation_id":"5fe6314b-f89f-4622-bbe9-e1cb77dc6c0a","tool":"Shell","target":"git diff","decision":"allow"}
{"ts":1795897992.086,"conversation_id":"5fe6314b-f89f-4622-bbe9-e1cb77dc6c0a","tool":"Read","target":"generic.md","decision":"allow"}
{"ts":1795897992.133,"conversation_id":"5fe6314b-f89f-4622-bbe9-e1cb77dc6c0a","tool":"Shell","target":"git diff","decision":"allow"}
{"ts":1795897993.477,"conversation_id":"89b4b276-93e8-424d-97e4-5624e9336b40","tool":"Read","target":"generic.md","decision":"allow"}
{"ts":1795897993.486,"conversation_id":"89b4b276-93e8-424d-97e4-5624e9336b40","tool":"Read","target":"brief.md","decision":"allow"}
{"ts":1795897993.488,"conversation_id":"89b4b276-93e8-424d-97e4-5624e9336b40","tool":"Grep","target":"^## dummy|^### dummy|PR #none","decision":"allow"}
{"ts":1795897993.654,"conversation_id":"89b4b276-93e8-424d-97e4-5624e9336b40","tool":"Shell","target":"git diff","decision":"allow"}
{"ts":1795897993.891,"conversation_id":"89b4b276-93e8-424d-97e4-5624e9336b40","tool":"Shell","target":"git diff","decision":"allow"}
{"ts":1795897994.177,"conversation_id":"89b4b276-93e8-424d-97e4-5624e9336b40","tool":"Shell","target":"git diff","decision":"allow"}
{"ts":1795898024.614,"conversation_id":"7e3385a2-a191-45c0-9b7a-c50e0956c539","tool":"Task","target":"homes-pr-verifier","decision":"allow"}
{"ts":1795898028.87,"conversation_id":"71205b67-77b9-4ee0-937f-407c0ea2e028","tool":"Read","target":"ledger.json","decision":"allow"}
{"ts":1795898028.874,"conversation_id":"71205b67-77b9-4ee0-937f-407c0ea2e028","tool":"Read","target":"brief.md","decision":"allow"}
{"ts":1795898028.877,"conversation_id":"71205b67-77b9-4ee0-937f-407c0ea2e028","tool":"Read","target":"generic.md","decision":"allow"}
{"ts":1795898028.968,"conversation_id":"71205b67-77b9-4ee0-937f-407c0ea2e028","tool":"Read","target":"others.json","decision":"allow"}
{"ts":1795898029.127,"conversation_id":"71205b67-77b9-4ee0-937f-407c0ea2e028","tool":"Read","target":"lens-correctness-1.md","decision":"allow"}
{"ts":1795898029.364,"conversation_id":"71205b67-77b9-4ee0-937f-407c0ea2e028","tool":"Read","target":"lens-security-1.md","decision":"allow"}
"""#

    private func files(streamLines lines: [String]) throws -> (URL, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cursor-rec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stream = dir.appendingPathComponent("s.jsonl"), events = dir.appendingPathComponent("e.jsonl")
        try (lines.joined(separator: "\n") + "\n").write(to: stream, atomically: true, encoding: .utf8)
        try (self.events + "\n").write(to: events, atomically: true, encoding: .utf8)
        return (stream, events)
    }

    func testRunningReviewersAreMatchedByOrder() throws {
        // Up to the second Task start: both reviewers run, no result names a conversation yet.
        let running = Array(streamLines.prefix { !$0.contains(#""subtype":"completed""#) })
        let (stream, events) = try files(streamLines: running)
        let live = CursorLiveTracker().update(stream: stream, events: events, now: 1_795_898_000)
        let correctness = try XCTUnwrap(live.agents[LivePassKey(area: "correctness", chunk: 1, pass: 1)])
        let security = try XCTUnwrap(live.agents[LivePassKey(area: "security", chunk: 1, pass: 1)])
        XCTAssertGreaterThan(correctness.steps, 0)
        XCTAssertGreaterThan(security.steps, 0)
        XCTAssertFalse(correctness.ended)
    }

    func testFinishedRunNamesEveryLane() throws {
        let (stream, events) = try files(streamLines: streamLines)
        let live = CursorLiveTracker().update(stream: stream, events: events, now: 1_795_898_050)
        let correctness = try XCTUnwrap(live.agents[LivePassKey(area: "correctness", chunk: 1, pass: 1)])
        let security = try XCTUnwrap(live.agents[LivePassKey(area: "security", chunk: 1, pass: 1)])
        XCTAssertTrue(correctness.ended && security.ended)
        XCTAssertGreaterThan(correctness.steps, 0)
        let final = try XCTUnwrap(live.finalCheck, "the final check is its own lane")
        XCTAssertGreaterThan(final.steps, 0)
        XCTAssertEqual(live.agents.count, 2)
        XCTAssertGreaterThan(live.mainSteps, 0)
    }
}
