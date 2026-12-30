import XCTest
import NotchCore
@testable import DashCore

final class AgentGroupsTests: XCTestCase {
    private func session(_ id: String, _ phase: Phase, started: Double = 0, finished: Double? = nil) -> SessionState {
        var s = SessionState(id: id, cwd: "/work/web-app", now: started)
        s.phase = phase; s.startedAt = started; s.finishedAt = finished
        return s
    }

    func testGroupsByPhaseAndRecency() {
        let now = 100_000.0
        let list = [session("w", .working, started: 3), session("a", .waiting, started: 2),
                    session("r", .idle, started: 1, finished: now - 600),
                    session("o", .idle, started: 4, finished: now - 3 * 3600),
                    session("n", .idle, started: 5)]
        let g = AgentGroups.make(list, now: now)
        XCTAssertEqual(g.needs.map(\.id), ["a"])
        XCTAssertEqual(g.working.map(\.id), ["w"])
        XCTAssertEqual(g.ready.map(\.id), ["r"])
        XCTAssertEqual(g.idle.map(\.id), ["o", "n"])
        XCTAssertEqual(g.running, 2)
        XCTAssertEqual(g.total, 5)
    }

    func testFailedIdleNeedsYouAndOrderIsStable() {
        var f = session("f", .idle, started: 9, finished: 50)
        f.failure = "api_error"
        let g = AgentGroups.make([session("b", .working, started: 5), session("a", .working, started: 5), f], now: 60)
        XCTAssertEqual(g.needs.map(\.id), ["f"])
        XCTAssertEqual(g.working.map(\.id), ["a", "b"])
    }

    func testSubagentDetail() {
        var s = session("s", .working)
        var run = AgentNow(id: "r", type: "code-finder", startedAt: 900)
        run.description = "Find schema usages"; run.toolCount = 14; run.model = "claude-haiku-4-5-20251001"; run.isBackground = true
        run.current = ToolNow(id: "t", name: "Grep", server: nil, since: 990)
        var done = AgentNow(id: "d", type: "test-runner", startedAt: 800)
        done.toolCount = 9; done.lastTool = ToolNow(id: "x", name: "Bash", server: nil, since: 850); done.end(.done, at: 950)
        var old = AgentNow(id: "o", type: "old", startedAt: 100); old.end(.done, at: 200)
        s.agents = [done, run, old]
        let rows = SubagentDetail.make(of: s, now: 1000)
        XCTAssertEqual(rows.map(\.id), ["r", "d"], "running first, finished long ago dropped")
        XCTAssertEqual(rows[0].line, "last Grep \u{00B7} 14 tools \u{00B7} Haiku 4.5 \u{00B7} background")
        XCTAssertEqual(rows[0].elapsed, 100)
        XCTAssertEqual(rows[1].line, "done \u{00B7} 9 tools")
        XCTAssertEqual(rows[1].elapsed, 150)
    }

    func testStepAndStripWords() {
        var s = session("s", .working)
        XCTAssertEqual(StepText.current(of: s), "Thinking")
        s.current = ToolNow(id: "t", name: "mcp__x__Edit", server: "x", since: 0)
        XCTAssertEqual(StepText.current(of: s), "Editing")
        XCTAssertEqual(StepText.current(of: session("w", .waiting)), "Waiting for you")
        XCTAssertEqual(AgentStrip.counts(running: 3, agents: 5), "3 running \u{00B7} 5 helpers")
        XCTAssertEqual(AgentStrip.counts(running: 0, agents: 1), "1 helper")
        XCTAssertNil(AgentStrip.counts(running: 0, agents: 0))
        XCTAssertEqual(AgentStrip.needsYou(1), "1 needs you")
        XCTAssertEqual(AgentStrip.needsYou(3), "3 need you")
        XCTAssertNil(AgentStrip.needsYou(0))
    }
}
