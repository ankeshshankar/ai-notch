import XCTest
@testable import NotchCore

final class RepoHomeTests: XCTestCase {
    func testAWorktreeBelongsToItsMainCheckout() throws {
        let fm = FileManager.default
        let dir = WorkTree.real(NSTemporaryDirectory()) + "/home-" + UUID().uuidString
        defer { try? fm.removeItem(atPath: dir) }
        try fm.createDirectory(atPath: dir + "/shop/.git/worktrees/wt", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: dir + "/x/wt", withIntermediateDirectories: true)
        try "gitdir: \(dir)/shop/.git/worktrees/wt\n".write(toFile: dir + "/x/wt/.git", atomically: true, encoding: .utf8)
        XCTAssertEqual(RepoHome.main(of: dir + "/x/wt"), dir + "/shop")
        XCTAssertEqual(RepoHome.main(of: dir + "/shop"), dir + "/shop")
        XCTAssertNil(RepoHome.main(of: dir + "/gone"))
    }

    func testRemovedWorktreesFindTheirRepositoryByNameOrStayApart() {
        let known = ["/c/shop-app": "/c/shop-app", "/c/shop-app-pay": "/c/shop-app", "/c/shop-app-mock": "/c/shop-app-mock",
                     "/c/site-main": "/c/site-main", "/c/site-main-a": "/c/other", "/c/tools": "/c/tools", "/c/remembered": "/c/tools"]
        let gone = ["/c/shop-app-login", "/c/shop-api", "/d/shop-app-login", "/c/shop-app/.worktrees/fix", "/c/remembered",
                    "/s/reviews/shop-app-12-abc/wt", "/c/tools-x", ""]
        let h = RepoHome.homes(of: gone, known: known)
        XCTAssertEqual(h["/c/shop-app-login"], "/c/shop-app", "the main checkout's whole name decides over a clone's")
        XCTAssertEqual(h["/c/shop-api"], "/c/shop-api", "one shared word is not enough")
        XCTAssertEqual(h["/d/shop-app-login"], "/d/shop-app-login", "another folder's names say nothing")
        XCTAssertEqual(h["/c/shop-app/.worktrees/fix"], "/c/shop-app")
        XCTAssertEqual(h["/c/remembered"], "/c/tools", "noted while it existed")
        XCTAssertEqual(h["/s/reviews/shop-app-12-abc/wt"], "/c/shop-app")
        XCTAssertEqual(h["/c/tools-x"], "/c/tools-x")
        XCTAssertNil(h[""])
    }

    func testGroupingChangesNoTotal() {
        let days = ["d1": ["/a": 1, "/a-x": 2, "/b": 4, "": 8], "d2": ["/a-x": 16]]
        let f = RepoHome.fold(days, ["/a": "/a", "/a-x": "/a"]) { $0 += $1 }
        XCTAssertEqual(f, ["d1": ["/a": 3, "/b": 4, "": 8], "d2": ["/a": 16]])
    }

    func testACopyIsNamedByWhatItsFolderAdds() {
        let home = "/c/shop-app"
        for (root, name) in ["/c/shop-app": "Main copy", "/c/shop-app-dark-icons": "Dark icons", "/c/shop-tools": "Tools", "/c/other": "Other", "/d/shop-app": "Shop app",
                             "/c/shop-app/.worktrees/fix-login": "Fix login", "/c/shop-app/.claude/worktrees/agent-a1": "Agent a1",
                             "/s/reviews/shop-app-12-abc/wt": "Review of 12", "/s/reviews/shop-app--77-abc/wt": "Reviews of branches"] {
            XCTAssertEqual(RepoHome.copyName(of: root, in: home), name)
        }
    }

    func testARebuildKeepsARemovedCheckout() {
        XCTAssertEqual(RepoHome.checkout(of: "/c/gone/src/a.swift", found: nil, former: ["/c/gone"]), "/c/gone")
        XCTAssertEqual(RepoHome.checkout(of: "/c/app/.worktrees/x/a", found: "/c/app", former: ["/c/app/.worktrees/x"]), "/c/app/.worktrees/x")
        XCTAssertEqual(RepoHome.checkout(of: "/c/app/a", found: "/c/app", former: ["/c"]), "/c/app", "the nearer one wins")
        XCTAssertNil(RepoHome.checkout(of: "/c/other/a", found: nil, former: ["/c/gone"]))
    }
}
