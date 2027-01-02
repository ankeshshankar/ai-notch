import XCTest
@testable import NotchCore

final class ParentLinksTests: XCTestCase {
    private func session(_ id: String, pid: Int32?, started: Double, parent: String? = nil) -> SessionState {
        var s = SessionState(id: id, cwd: "/work/app", now: started)
        s.pid = pid; s.parentId = parent
        return s
    }
    /// pid -> parent pid, as the process table would say.
    private func table(_ t: [Int32: Int32]) -> (Int32) -> Int32? { { t[$0] } }

    func testEnvValueMustBeAPlainId() {
        XCTAssertEqual(ParentLinks.explicit("2ef3ede0-aa", own: "x"), "2ef3ede0-aa")
        XCTAssertNil(ParentLinks.explicit("", own: "x"))
        XCTAssertNil(ParentLinks.explicit("x", own: "x"), "never its own id")
        XCTAssertNil(ParentLinks.explicit("a b; rm -rf /", own: "x"))
        XCTAssertNil(ParentLinks.explicit(String(repeating: "a", count: 200), own: "x"))
        XCTAssertNil(ParentLinks.explicit(nil, own: "x"))
    }

    func testWalkReachesTheLauncherThroughShells() {
        // child claude 44949 -> claude -p 44900 -> bash 44800 -> zsh 44700 -> launcher claude 42779
        let tree: [Int32: Int32] = [44949: 44900, 44900: 44800, 44800: 44700, 44700: 42779, 42779: 6597]
        let launcher = session("L", pid: 42779, started: 100)
        let child = session("C", pid: 44949, started: 200)
        var links = ParentLinks()
        let out = links.apply([launcher, child], now: 1000, parentOf: table(tree))
        XCTAssertEqual(out.first { $0.id == "C" }?.parentId, "L")
        XCTAssertNil(out.first { $0.id == "L" }?.parentId)
    }

    func testHopCapAndStopAtPidOne() {
        var tree: [Int32: Int32] = [:]
        for p in Int32(10)..<Int32(30) { tree[p] = p + 1 }       // a 20-hop chain
        let far = session("L", pid: 30, started: 1), child = session("C", pid: 10, started: 2)
        var links = ParentLinks()
        XCTAssertNil(links.apply([far, child], now: 0, parentOf: table(tree)).first { $0.id == "C" }?.parentId, "more than \(ParentLinks.maxHops) hops")
        let orphan = session("O", pid: 50, started: 2)
        var l2 = ParentLinks()
        XCTAssertNil(l2.apply([session("L", pid: 1, started: 1), orphan], now: 0, parentOf: table([50: 1])).last?.parentId)
    }

    func testPidReuseIsRejected() {
        // The "launcher" session began after the child: its pid is a reused number, not the launcher.
        let tree: [Int32: Int32] = [20: 10]
        var links = ParentLinks()
        let out = links.apply([session("L", pid: 10, started: 500), session("C", pid: 20, started: 100)], now: 0, parentOf: table(tree))
        XCTAssertNil(out.first { $0.id == "C" }?.parentId)
    }

    func testExplicitWinsOverTheTree() {
        let tree: [Int32: Int32] = [20: 10]
        var links = ParentLinks()
        let out = links.apply([session("L", pid: 10, started: 1), session("E", pid: 99, started: 1), session("C", pid: 20, started: 2, parent: "E")],
                              now: 0, parentOf: table(tree))
        XCTAssertEqual(out.first { $0.id == "C" }?.parentId, "E")
    }

    func testARunYouWentOnWithLeavesItsChat() {
        let launcher = session("L", pid: 10, started: 1), table = table([20: 10])
        var run = session("C", pid: 20, started: 2), links = ParentLinks()
        XCTAssertEqual(links.apply([launcher, run], now: 0, parentOf: table).last?.parentId, "L")
        run.startedBy = Starter.person.rawValue
        XCTAssertNil(links.apply([launcher, run], now: 100, parentOf: table).last?.parentId)
    }

    func testARunStartedAnewByNoChatLeavesTheOneBefore() {
        let launcher = session("L", pid: 10, started: 1)
        var links = ParentLinks()
        XCTAssertEqual(links.apply([launcher, session("C", pid: 20, started: 2, parent: "L")], now: 0, parentOf: table([:])).last?.parentId, "L")
        var run = session("C", pid: 21, started: 2)
        run.startedBy = Starter.script.rawValue
        XCTAssertNil(links.apply([launcher, run], now: 1, parentOf: table([:])).last?.parentId)
        XCTAssertNil(links.seen["C"])
    }

    func testLinkSurvivesTheLauncherProcessExiting() {
        let tree: [Int32: Int32] = [20: 10]
        let launcher = session("L", pid: 10, started: 1), child = session("C", pid: 20, started: 2)
        var links = ParentLinks()
        _ = links.apply([launcher, child], now: 0, parentOf: table(tree))
        // The launcher exits: the child is re-parented to pid 1 and the walk finds nothing, the link stays.
        let out = links.apply([launcher, child], now: 100, parentOf: table([20: 1]))
        XCTAssertEqual(out.first { $0.id == "C" }?.parentId, "L")
    }

    func testLinkOfAGoneChildIsForgottenAndUnlinkedSessionsAreRetriedLater() {
        let launcher = session("L", pid: 10, started: 1), child = session("C", pid: 20, started: 2)
        var links = ParentLinks()
        _ = links.apply([launcher, child], now: 0, parentOf: table([20: 10]))
        _ = links.apply([launcher], now: 5, parentOf: table([:]))
        XCTAssertTrue(links.seen.isEmpty)
        // A session with no parent now is looked at again only after `retryAfter`.
        var l2 = ParentLinks()
        let loner = session("N", pid: 30, started: 2)
        _ = l2.apply([launcher, loner], now: 0, parentOf: table([:]))
        XCTAssertNil(l2.apply([launcher, loner], now: 10, parentOf: table([30: 10])).last?.parentId)
        XCTAssertEqual(l2.apply([launcher, loner], now: 31, parentOf: table([30: 10])).last?.parentId, "L")
    }

    func testParentIdRoundTripsAndOldFilesStillDecode() throws {
        var s = session("C", pid: 1, started: 1, parent: "L")
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(SessionState.self, from: data).parentId, "L")
        s.parentId = nil
        let old = try JSONEncoder().encode(s)
        XCTAssertNil(try JSONDecoder().decode(SessionState.self, from: old).parentId)
    }
}
