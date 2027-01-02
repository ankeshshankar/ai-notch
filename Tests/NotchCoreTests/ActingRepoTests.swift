import XCTest
@testable import NotchCore

/// Real git folders under the home folder (the temp folders are ignored on purpose), made fresh for each test.
final class ActingRepoTests: XCTestCase {
    private var base = ""

    override func setUpWithError() throws {
        base = NSHomeDirectory() + "/.claude/notch/test-acting-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: base) }

    @discardableResult private func repo(_ name: String) throws -> String {
        let path = base + "/" + name
        try FileManager.default.createDirectory(atPath: path + "/.git", withIntermediateDirectories: true)
        return WorkTree.real(path)
    }
    /// A linked worktree of `main`: a `.git` file pointing into main's `.git/worktrees/<name>`.
    private func linked(_ folder: String, of main: String, name: String) throws -> String {
        let path = base + "/" + folder
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: main + "/.git/worktrees/" + name, withIntermediateDirectories: true)
        try "gitdir: \(main)/.git/worktrees/\(name)\n".write(toFile: path + "/.git", atomically: true, encoding: .utf8)
        return WorkTree.real(path)
    }
    private func edit(_ path: String) -> (String, [String: Any]) { ("Edit", ["file_path": path + "/f.swift"]) }

    func testClaudeSessionStartedInAEditingBLabelsB() throws {
        let a = try repo("api-service"), b = try repo("design-system")
        var s = SessionState(id: "t-1", cwd: a, now: 0)
        XCTAssertEqual(s.project, "api-service"); XCTAssertNil(s.secondaryProject)
        let (tool, input) = edit(b)
        s.noteToolCall(tool: tool, input: input, cwd: a, agentId: nil)
        XCTAssertEqual(s.actingRoot, b)
        XCTAssertEqual(s.project, "design-system")
        XCTAssertEqual(s.secondaryProject, "api-service")
        XCTAssertEqual(s.windowNames, ["api-service", "design-system"], "the window is titled by the start folder")
    }

    func testAReadInBNeverSwitches() throws {
        let a = try repo("a"), b = try repo("b")
        var s = SessionState(id: "t-2", cwd: a, now: 0)
        for tool in ["Read", "Grep", "Glob"] {
            s.noteToolCall(tool: tool, input: ["file_path": b + "/x.txt", "path": b], cwd: a, agentId: nil)
        }
        XCTAssertNil(s.actingRoot); XCTAssertEqual(s.project, "a")
        // A write in A after one in B comes back (last signal wins); a later read in B does not undo it.
        s.noteToolCall(tool: "Write", input: ["file_path": b + "/n.txt"], cwd: a, agentId: nil)
        s.noteToolCall(tool: "Write", input: ["file_path": a + "/n.txt"], cwd: a, agentId: nil)
        s.noteToolCall(tool: "Read", input: ["file_path": b + "/n.txt"], cwd: a, agentId: nil)
        XCTAssertEqual(s.actingRoot, a)
    }

    func testShellCommandNamingAFolderMoves() throws {
        let a = try repo("a"), b = try repo("b")
        var s = SessionState(id: "t-3", cwd: a, now: 0)
        s.noteToolCall(tool: "Bash", input: ["command": "git -C \(b) status"], cwd: a, agentId: nil)
        XCTAssertEqual(s.actingRoot, b)
        s.noteToolCall(tool: "Bash", input: ["command": "ls"], cwd: a, agentId: nil)
        XCTAssertEqual(s.actingRoot, b, "a command naming no folder is no signal")
    }

    func testSubagentInCWhileParentInA() throws {
        let a = try repo("a"), c = try repo("c")
        var s = SessionState(id: "t-4", cwd: a, now: 0)
        s.noteToolCall(tool: "Edit", input: ["file_path": a + "/x"], cwd: a, agentId: nil)
        s.agents = [AgentNow(id: "ag1", type: "builder", startedAt: 0)]
        s.noteToolCall(tool: "Write", input: ["file_path": c + "/y"], cwd: a, agentId: "ag1")
        XCTAssertEqual(s.actingRoot, a, "a subagent's signal never moves its parent")
        XCTAssertEqual(s.agents[0].actingRoot, c)
        XCTAssertEqual(SessionState.lineRepo(agent: s.agents[0], session: s), "c")
        s.noteToolCall(tool: "Write", input: ["file_path": c + "/y"], cwd: a, agentId: "gone")
        XCTAssertEqual(s.actingRoot, a)
    }

    func testCursorMultiRootSaysMultiRepoUntilAnEditInTheSecondRoot() throws {
        let a = try repo("a"), b = try repo("b")
        var s = SessionState(id: "cursor-1", cwd: a, now: 0)
        s.roots = [a, b]
        XCTAssertEqual(s.project, "multi-repo"); XCTAssertNil(s.secondaryProject)
        s.noteToolCall(tool: "Read", input: ["path": b + "/x"], cwd: a, agentId: nil)
        XCTAssertEqual(s.project, "multi-repo")
        s.noteToolCall(tool: "Write", input: ["file_path": b + "/x"], cwd: a, agentId: nil)
        XCTAssertEqual(s.project, "b")
        XCTAssertEqual(s.secondaryProject, "a")
    }

    func testWorktreeStillShowsAsItsWorktreeAndReviewWorktreesByRepoName() throws {
        let main = try repo("shop-api")
        let packet = try linked("shop-api-pkt-3", of: main, name: "pkt-3")
        var s = SessionState(id: "t-5", cwd: main, now: 0)
        s.noteToolCall(tool: "Edit", input: ["file_path": packet + "/x"], cwd: main, agentId: nil)
        XCTAssertEqual(s.project, "shop-api-pkt-3")
        let review = try linked("wt", of: main, name: "wt")
        s.noteToolCall(tool: "Edit", input: ["file_path": review + "/x"], cwd: main, agentId: nil)
        XCTAssertEqual(s.project, "shop-api", "a generic worktree folder is named by its repository")
        XCTAssertEqual(ActingRepo.name(of: packet), "shop-api-pkt-3")
    }

    func testTempAndNonRepoPathsAreNotSignals() throws {
        let a = try repo("a")
        var s = SessionState(id: "t-6", cwd: a, now: 0)
        s.noteToolCall(tool: "Write", input: ["file_path": "/tmp/scratch/x"], cwd: a, agentId: nil)
        s.noteToolCall(tool: "Write", input: ["file_path": base + "/nowhere/x"], cwd: a, agentId: nil)
        XCTAssertNil(s.actingRoot)
    }

    func testEveryTemporaryFolderIsNoise() {
        for folder in ["/tmp", "/private/tmp", "/var/tmp", "/private/var/tmp", "/var/folders", "/private/var/folders"] {
            XCTAssertTrue(ActingRepo.isNoise(folder + "/try-one/src"), folder)
        }
        for folder in ["/var/tmpfiles/app", "/w/var/tmp/app", NSHomeDirectory() + "/Code/tmp-app"] { XCTAssertFalse(ActingRepo.isNoise(folder), folder) }
    }
}
