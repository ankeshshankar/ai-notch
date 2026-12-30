import XCTest
import NotchCore
@testable import DashCore

final class AgentTimesTests: XCTestCase {
    private func words(_ s: Double) -> String { "\(Int(s)) s" }
    private func working() -> SessionState {
        var s = SessionState(id: "a", cwd: "/work/app", now: 1000)
        s.phase = .working; s.turnStartedAt = 8000; s.updatedAt = 8950
        s.current = ToolNow(id: "t", name: "Bash", server: nil, since: 8940)
        return s
    }

    func testStepRequestAndChatAreThreeTimes() {
        let t = AgentTimes(working())
        XCTAssertEqual(t.step, 8940); XCTAssertEqual(t.request, 8000); XCTAssertEqual(t.chat, 1000); XCTAssertNil(t.ended)
        XCTAssertEqual(t.label(now: 9000, words), "this request 1000 s", "the row says what its number counts")
        XCTAssertEqual(t.detail(now: 9000, words), "This step: 60 s\nThis request: 1000 s\nWhole chat: 8000 s")
    }

    func testAnUnknownTimeIsNotReplacedByAnother() {
        var s = working()
        s.turnStartedAt = nil; s.current = nil
        s.agents = [AgentNow(id: "x", type: "builder", startedAt: 8100)]
        let t = AgentTimes(s)
        XCTAssertNil(t.request, "the chat's start is not the request's")
        XCTAssertNil(t.step, "a subagent's event is not the main agent's step")
        XCTAssertEqual(t.label(now: 9000, words), "chat open 8000 s")
    }

    func testWaitingAndIdle() {
        var s = working()
        s.phase = .waiting; s.waitingSince = 8970
        XCTAssertEqual(AgentTimes(s).step, 8970)
        s.phase = .idle; s.waitingSince = nil; s.current = nil; s.finishedAt = 8990
        let t = AgentTimes(s)
        XCTAssertNil(t.request, "no request is being answered")
        XCTAssertEqual(t.label(now: 9000, words), "finished 10 s ago")
    }

    func testAResumedChatKeepsItsRealStart() {
        let head = #"{"type":"queue"}"# + "\n" + #"{"type":"user","timestamp":"2026-01-01T00:00:00.000Z"}"# + "\n" + #"{"type":"user","timestamp":"2026-01-02T00:00:00.000Z"}"#
        let start = ChatStart.parse(head: head)
        XCTAssertEqual(start, 1_767_225_600)
        XCTAssertNil(ChatStart.parse(head: #"{"type":"queue"}"#))
        var s = working(); s.startedAt = 1_767_300_000
        XCTAssertEqual(AgentTimes(s, chatStart: start).chat, 1_767_225_600)
        var tree = AgentTree.make([s], now: 1_767_300_100)
        tree.attach(tasks: [:], chatStarts: ["a": start!])
        XCTAssertEqual(tree.node("a")?.times.chat, 1_767_225_600)
    }

    func testTasksHangUnderTheirAgent() {
        var a = working(); a.agents = [AgentNow(id: "sub1", type: "builder", startedAt: 8100)]
        var b = working(); b.id = "b"
        var tree = AgentTree.make([a, b], now: 9000)
        tree.attach(tasks: ["a": [AgentTask(id: "t1", kind: .shell, title: "Build", start: 8200, agent: "sub1"),
                                  AgentTask(id: "t2", kind: .monitor, title: "Watch", start: 8300),
                                  AgentTask(id: "sub1", kind: .agent, title: "builder", start: 8100),
                                  AgentTask(id: "t3", kind: .shell, title: "Old", start: 8000, end: .completed, endedAt: 8100)]])
        XCTAssertEqual(tree.node("a")?.tasksLine, "1 command · 1 monitor", "running only, and the agent has a row already")
        XCTAssertEqual(tree.node("a")?.tasks(ofAgent: "sub1").map(\.id), ["t1"])
        XCTAssertNil(tree.node("b")?.tasksLine)
        XCTAssertEqual(BackgroundTasks.agent(ofTranscript: "/x/chat/subagents/agent-sub1.jsonl"), "sub1")
        XCTAssertNil(BackgroundTasks.agent(ofTranscript: "/x/chat.jsonl"))
    }
}
