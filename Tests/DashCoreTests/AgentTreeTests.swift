import XCTest
import NotchCore
@testable import DashCore

final class AgentTreeTests: XCTestCase {
    private func s(_ id: String, _ phase: Phase = .working, parent: String? = nil, started: Double = 0, prompt: String? = nil,
                   title: String? = nil, subs: Int = 0, failed: Bool = false) -> SessionState {
        var x = SessionState(id: id, cwd: "/work/app", now: started)
        x.phase = phase; x.parentId = parent; x.startedAt = started; x.firstPrompt = prompt; x.sessionTitle = title
        if failed { x.failure = "api_error" }
        for i in 0..<subs { x.agents.append(AgentNow(id: "\(id)-a\(i)", type: "feature-builder", startedAt: 1)) }
        return x
    }
    private var sample: [SessionState] { [
        s("L", .idle, started: 1, title: "M1-20 Invoice Export"),
        s("A1", parent: "L", started: 2, prompt: "A1, the export build", title: "A1, Invoice export V1 build", subs: 1),
        s("A9", parent: "L", started: 3, prompt: "A9, history filter", title: "History filter", subs: 1),
        s("MP", started: 4, title: "Catalogue filter"),
    ] }

    func testGroupsAndCountsAgree() {
        let t = AgentTree.make(sample, now: 100)
        XCTAssertEqual(t.groups.map(\.id), ["L", "standalone"])
        XCTAssertEqual(t.groups[0].children.map(\.id), ["A1", "A9"])
        XCTAssertEqual(t.groups[1].children.map(\.id), ["MP"])
        XCTAssertEqual(t.counts.orchestrators, 1); XCTAssertEqual(t.counts.sessions, 2); XCTAssertEqual(t.counts.solo, 1)
        XCTAssertEqual(t.counts.agents, 2); XCTAssertEqual(t.counts.agentsAll, 2)
        XCTAssertEqual(t.counts.total, sample.count, "every session is counted once")
        XCTAssertEqual(t.counts.running, 3, "the idle launcher is not running")
        XCTAssertEqual(t.counts, AgentTree.counts(of: sample), "strip, notch and overview read one function")
        XCTAssertEqual(AgentGroups.make(sample, now: 100).running, t.counts.running, "same running number as the flat groups")
    }

    func testAChatWithSubagentsHeadsItsOwnGroup() {
        var main = s("M", started: 1, title: "Notch fixes", subs: 5)
        for i in 3..<5 { main.agents[i].end(.done, at: 50) }
        let plain = s("P", started: 2, title: "Catalogue filter")
        let t = AgentTree.make([main, plain], now: 100)
        XCTAssertEqual(t.groups.map(\.id), ["M", "standalone"])
        XCTAssertEqual(t.groups[0].kind, .orchestrator)
        XCTAssertEqual(t.groups[0].badge, "5 helpers")
        XCTAssertEqual(t.groups[0].trailing, "3 running \u{00B7} 2 done")
        XCTAssertEqual(t.groups[1].children.map(\.id), ["P"], "a chat with no subagents and no child sessions stays plain")
        XCTAssertEqual(t.counts.orchestrators, 1); XCTAssertEqual(t.counts.solo, 1); XCTAssertEqual(t.counts.total, 2)
        XCTAssertEqual(t.headline, "1 orchestrator, 3 helpers")
    }

    func testASessionALauncherStartedStaysItsChildEvenWithSubagents() {
        let t = AgentTree.make(sample + [s("A2", parent: "L", started: 5, subs: 2)], now: 100)
        XCTAssertEqual(t.groups.map(\.id), ["L", "standalone"])
        XCTAssertEqual(t.groups[0].children.map(\.id), ["A1", "A9", "A2"])
    }

    func testIdleOrchestratorHeadsItsGroupAndWaits() {
        let t = AgentTree.make(sample, now: 100)
        let head = t.groups[0].head
        XCTAssertEqual(head?.id, "L")
        XCTAssertEqual(head?.state, .waitingOnAgents)
        XCTAssertEqual(head?.stateText, "Waiting on 2 chats")
        XCTAssertEqual(t.groups[0].trailing, "Waiting on 2 chats")
        XCTAssertEqual(t.groups[0].badge, "orchestrating 2")
        XCTAssertEqual(t.detail, "M1-20 Invoice Export is idle and waiting on A1 and A9")
    }

    func testOrchestratorWithNothingRunningShowsItsOwnState() {
        var l = sample
        l[1].phase = .idle; l[2].phase = .idle
        let t = AgentTree.make(l, now: 100)
        XCTAssertEqual(t.groups[0].head?.state, .idle)
        XCTAssertNil(t.groups[0].trailing)
        XCTAssertNil(t.detail)
    }

    func testNoLinksIsOneStandaloneGroupInPlainWords() {
        let t = AgentTree.make([s("a"), s("b")], now: 0)
        XCTAssertEqual(t.groups.map(\.kind), [.standalone])
        XCTAssertEqual(t.counts.solo, 2)
        XCTAssertEqual(t.headline, "2 standalone chats")
        XCTAssertEqual(t.strip, "2 chats")
        XCTAssertEqual(t.closedLeft, "2 chats")
        XCTAssertNil(t.closedRight)
        let none = AgentTree.make([], now: 0)
        XCTAssertTrue(none.groups.isEmpty)
        XCTAssertEqual(none.headline, "No chats")
        XCTAssertEqual(none.strip, "No chats")
        XCTAssertEqual(none.closedLeft, "No chats")
    }

    func testNeedsYouNamesTheSessionAndTagsComeFromThePrompt() {
        var l = sample
        l[2].phase = .waiting
        let t = AgentTree.make(l, now: 100)
        XCTAssertEqual(t.needsText, "A9 needs you")
        XCTAssertEqual(t.groups[0].children[1].state, .needsYou)
        XCTAssertEqual(t.groups[0].children[0].title, "Invoice export V1 build", "the tag is not said twice")
        l[3].phase = .waiting
        XCTAssertEqual(AgentTree.make(l, now: 100).needsText, "2 need you")
        XCTAssertEqual(AgentTree.tag(of: s("x", prompt: "I need a fix")), nil)
        XCTAssertEqual(AgentTree.tag(of: s("x", prompt: "M3: table")), "M3")
        XCTAssertEqual(AgentTree.tag(of: s("x", prompt: "A9, the")), "A9")
        XCTAssertNil(AgentTree.tag(of: s("x", prompt: "A9z")))
    }

    func testFailedSessionNeedsYou() {
        var l = sample
        l[1].phase = .idle; l[1].finishedAt = 5; l[1].failure = "api_error"
        let t = AgentTree.make(l, now: 100)
        XCTAssertEqual(t.groups[0].children[0].state, .failed)
        XCTAssertEqual(t.needs.map(\.id), ["A1"])
    }

    func testCyclesAndMissingParentsAreSafe() {
        let l = [s("a", parent: "b"), s("b", parent: "a"), s("c", parent: "gone")]
        let t = AgentTree.make(l, now: 0)
        XCTAssertEqual(t.counts.total, 3, "each is counted once whatever the links say")
        XCTAssertTrue(t.groups.flatMap(\.children).contains { $0.id == "c" }, "a session whose launcher is not listed stands alone")
        XCTAssertNil(AgentTree.roots([s("a", parent: "a")])["a"])
    }

    func testNestedLauncherJoinsTheTopOne() {
        let l = [s("top", .idle, started: 1), s("mid", parent: "top", started: 2), s("leaf", parent: "mid", started: 3)]
        let c = AgentTree.counts(of: l)
        XCTAssertEqual(c.orchestrators, 1)
        XCTAssertEqual(c.sessions, 2)
        XCTAssertEqual(AgentTree.make(l, now: 0).groups[0].children.map(\.id), ["mid", "leaf"])
    }

    func testWords() {
        let t = AgentTree.make(sample, now: 100)
        XCTAssertEqual(t.headline, "1 orchestrator, 2 chats, 2 helpers")
        XCTAssertEqual(t.subline, "+ 1 standalone chat \u{00B7} 2 helpers running in all")
        XCTAssertEqual(t.strip, "1 orchestrator \u{00B7} 2 chats \u{00B7} 2 helpers \u{00B7} 1 solo")
        XCTAssertEqual(t.closedLeft, "1 orchestrator \u{00B7} 2 chats")
        XCTAssertEqual(t.closedRight, "2 helpers \u{00B7} 1 solo")
    }
}
