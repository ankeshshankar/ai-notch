import XCTest
@testable import ReviewCore

final class FailureAgentTests: XCTestCase {
    private let tests = ["Visitor list finds a guest by phone", "Visitor list clears the search"], lines = ["Expected 1 guest, received 0", "at VisitorList.test.tsx:64"]
    private func text(_ steps: [FailureBrief.Step], title: String = "Search in the visitor list", commit: String? = "3f9a1c2b7d10", mask: (String) -> String = { $0 }) -> String {
        FailureBrief(title: title, commit: commit, steps: steps).text(mask: mask)
    }

    func testTheTextOfThePicture() {
        XCTAssertEqual(text([.init(name: "Unit tests", tests: tests, lines: lines)]), """
        The pipeline for \u{201C}Search in the visitor list\u{201D} failed at Unit tests, on commit 3f9a1c2.

        Failing tests:
        1. Visitor list finds a guest by phone
        2. Visitor list clears the search
        Expected 1 guest, received 0
        at VisitorList.test.tsx:64

        Find the cause, fix it, and run these two tests again.
        Do not push or merge. Tell me what you changed.
        """)
    }

    func testOneTestManyTestsNoTestsAndTwoSteps() {
        XCTAssertTrue(text([.init(name: "Unit tests", tests: ["a"])]).contains("run this test again."))
        let many = text([.init(name: "Unit tests", tests: tests, more: 7)])
        XCTAssertTrue(many.contains("\nand 7 more") && many.contains("run the failing tests again."))
        let lint = text([.init(name: "Lint", lines: ["12:9 error"])])
        XCTAssertTrue(lint.contains("The error:\n12:9 error") && lint.contains("run Lint again."))
        let two = text([.init(name: "Lint", lines: ["12:9 error"]), .init(name: "Unit tests", tests: tests)])
        XCTAssertTrue(two.contains("failed at Lint and Unit tests,") && two.contains("Lint:\n12:9 error") && two.contains("Unit tests, failing tests:\n1. ") && two.contains("run Lint and Unit tests again."))
        XCTAssertTrue(text([], commit: nil).hasPrefix("The pipeline for \u{201C}Search in the visitor list\u{201D} failed.\n\nFind the cause, fix it, and run what failed again."))
        for t in [many, lint, two] { XCTAssertTrue(t.hasSuffix(FailureBrief.ending)) }
    }

    func testEveryPartIsMaskedAndPlain() {
        let mask: (String) -> String = { $0.replacingOccurrences(of: "SECRET", with: "***") }
        let t = text([.init(name: "Unit SECRET", tests: ["finds SECRET"], lines: ["got SECRET", "\u{1B}[31mred\u{7}"])], title: "Use SECRET\nnow", mask: mask)
        XCTAssertFalse(t.contains("SECRET") || t.contains("\u{1B}") || t.contains("\u{7}"))
        XCTAssertTrue(t.contains("\u{201C}Use *** now\u{201D}"))
        // A secret over two lines is seen by a mask that knows it.
        let over: (String) -> String = { $0.replacingOccurrences(of: "BEGIN\nabc", with: "[masked]") }
        XCTAssertFalse(text([.init(name: "Lint", lines: ["BEGIN", "abc"])], mask: over).contains("abc"))
        XCTAssertEqual(text([.init(name: "Lint", lines: (1...50).map { "line \($0)" })]).components(separatedBy: "\n").filter { $0.hasPrefix("line") }.count, FailureBrief.mostLines)
    }

    func testAFolderIsFit() {
        let branch = "feature/x"
        XCTAssertEqual(AgentFolder(path: "/a", branch: branch).fit(for: branch), .ready)
        XCTAssertEqual(AgentFolder(path: "/a", exists: false, branch: branch, unsaved: 3).fit(for: branch), .missing)
        XCTAssertEqual(AgentFolder(path: "/a", isRepository: false).fit(for: branch), .otherRepository)
        XCTAssertEqual(AgentFolder(path: "/a", branch: "main", unsaved: 4).fit(for: branch), .otherBranch)
        XCTAssertEqual(AgentFolder(path: "/a", branch: nil).fit(for: branch), .otherBranch)
        XCTAssertEqual(AgentFolder(path: "/a", branch: branch, unsaved: 4, hasCommit: false).fit(for: branch), .unsaved(4))
        XCTAssertEqual(AgentFolder(path: "/a", branch: branch, hasCommit: false).fit(for: branch), .older)
    }

    func testTheCopy() {
        func plan(_ state: AgentCopy.Branch, branch: String = "feature/Visitor_search", commit: String = "3f9a1c2", taken: Set<String> = [], branches: Set<String> = []) -> AgentCopy? {
            AgentCopy.plan(main: "/w/mobile-app", branch: branch, commit: commit, state: state, isTaken: taken.contains, hasBranch: branches.contains)
        }
        let path = "/w/mobile-app-feature-visitor-search"
        XCTAssertEqual(plan(.free(hasCommit: true))?.arguments.suffix(2), [path, "feature/Visitor_search"])
        XCTAssertEqual(plan(.none)?.arguments.suffix(4), ["-b", "feature/Visitor_search", path, "3f9a1c2"])
        for state in [AgentCopy.Branch.open, .free(hasCommit: false)] {
            XCTAssertEqual(plan(state)?.branch, "feature/Visitor_search-agent"); XCTAssertEqual(plan(state)?.isNewBranch, true)
        }
        XCTAssertEqual(plan(.open, taken: [path], branches: ["feature/Visitor_search-agent"])?.path, path + "-2")
        XCTAssertEqual(plan(.open, taken: [path], branches: ["feature/Visitor_search-agent"])?.branch, "feature/Visitor_search-agent-2")
        for bad in ["-f", "a b", "a..b", "a:b", "", "a\nb"] { XCTAssertNil(plan(.none, branch: bad)) }
        for bad in ["HEAD", "--detach", "3f9", "main..x"] { XCTAssertNil(plan(.none, commit: bad)) }
    }

    func testTheScriptAsksForPermissionLikeEveryChat() {
        let s = AgentScript(home: "/h/it's", folder: "/w/a b'; rm -rf x", claude: "/bin/claude", model: "m", session: "s").script
        for flag in ["dangerously", "permission", "allowed", "bypass", "--print", " -p "] { XCTAssertFalse(s.replacingOccurrences(of: "asking for permission", with: "").contains(flag), flag) }
        XCTAssertTrue(s.contains("cd '/w/a b'\\''; rm -rf x' ||"))
        XCTAssertTrue(s.contains("'/bin/claude' --model 'm' --session-id 's' \"$(cat \"$here/text.txt\")\""))
    }

    func testTheMessageIsNeverAnOptionOrACommand() {
        for t in ["--help", "/clear", "!ls", "# note"] { XCTAssertEqual(AgentScript.message("  " + t), "About a failed pipeline:\n" + t) }
        XCTAssertEqual(AgentScript.message(" fix it\n"), "fix it")
        XCTAssertNil(AgentScript.message(" \n ")); XCTAssertNil(AgentScript.message(String(repeating: "a", count: 60_001)))
    }
}
