import XCTest
@testable import ReviewCore

final class ReviewClearTests: XCTestCase {
    private let a = "aaaaaaaaaaaa1111", b = "bbbbbbbbbbbb2222"

    private func done(_ key: String, _ head: String) -> ReviewRecord {
        var r = ReviewRecord(key: key, head: head, phase: .done, auto: true, queuedAt: 1)
        r.verdict = .approve; r.finishedAt = 5
        return r
    }

    private func ledger() -> ReviewLedger {
        var l = ReviewLedger()
        l.set(done("acme/web-app#21", a))
        l.set(done("acme/web-app#214", a))
        l.set(done("acme/web-app#214", b))
        l.set(done("acme/api#214", a))
        l.set(done("acme/web-app#2", a))
        return l
    }

    private let folders = ["web-app-21-aaaaaaaaaaaa", "web-app-214-aaaaaaaaaaaa", "web-app-214-bbbbbbbbbbbb", "api-214-aaaaaaaaaaaa", "web-app-2-aaaaaaaaaaaa", "web-app-21-cccccccccccc"]

    func testTheFolderNameIsReadFromTheEnd() {
        let p = ReviewClear.parse(folderName: "web-app-214-a1b2c3d4e5f6")
        XCTAssertEqual(p?.repo, "web-app"); XCTAssertEqual(p?.id, 214); XCTAssertEqual(p?.head, "a1b2c3d4e5f6")
        XCTAssertEqual(ReviewClear.parse(folderName: "my-repo-2-9-aaaaaaaaaaaa")?.repo, "my-repo-2")
        XCTAssertEqual(ReviewClear.parse(folderName: "app--7-aaaaaaaaaaaa")?.id, -7)
        XCTAssertNil(ReviewClear.parse(folderName: "report"))
        XCTAssertEqual(ReviewClear.repoAndID(key: "acme/web-app#214")?.id, 214)
    }

    func testClearingTwentyOneLeavesTwoHundredFourteen() {
        var l = ledger()
        let plan = ReviewClear.plan(key: "acme/web-app#21", ledger: l, existingFolders: folders)
        // the ledger's record plus the one old folder for the exact repository and number; never 214, 2 or the other repository
        XCTAssertEqual(plan.folders, ["web-app-21-aaaaaaaaaaaa", "web-app-21-cccccccccccc"])
        ReviewClear.apply(plan, to: &l)
        XCTAssertNil(l.record("acme/web-app#21", head: a))
        XCTAssertNotNil(l.record("acme/web-app#214", head: a)); XCTAssertNotNil(l.record("acme/web-app#214", head: b))
        XCTAssertNotNil(l.record("acme/web-app#2", head: a))
    }

    func testTheSameNumberInAnotherRepositorySurvives() {
        var l = ledger()
        let plan = ReviewClear.plan(key: "acme/web-app#214", ledger: l, existingFolders: folders)
        XCTAssertEqual(plan.folders, ["web-app-214-aaaaaaaaaaaa", "web-app-214-bbbbbbbbbbbb"])
        XCTAssertFalse(plan.folders.contains("api-214-aaaaaaaaaaaa"))
        ReviewClear.apply(plan, to: &l)
        XCTAssertNotNil(l.record("acme/api#214", head: a))
        XCTAssertEqual(l.records.count, 3)
    }

    func testEveryReviewedCommitOfThePullRequestGoes() {
        var l = ledger()
        var failed = ReviewRecord(key: "acme/web-app#214", head: b, phase: .failed, auto: true, queuedAt: 9)
        failed.error = "x"
        l.set(failed)                              // a failed attempt over a finished result: lastDone holds the good one
        XCTAssertNotNil(l.lastDone)
        let plan = ReviewClear.plan(key: "acme/web-app#214", ledger: l, existingFolders: [])
        XCTAssertEqual(plan.folders.count, 2)      // both commits, from the ledger alone
        ReviewClear.apply(plan, to: &l)
        XCTAssertNil(l.latest("acme/web-app#214"))
        XCTAssertNil(l.lastDone)
        XCTAssertNotNil(l.latest("acme/api#214"))
    }

    func testAFolderOfAnotherWorkspaceWithTheSameRepositoryNameIsNotTaken() {
        var l = ReviewLedger()
        l.set(done("acme/web-app#5", a))
        l.set(done("other/web-app#5", b))
        let plan = ReviewClear.plan(key: "acme/web-app#5", ledger: l, existingFolders: ["web-app-5-aaaaaaaaaaaa", "web-app-5-bbbbbbbbbbbb"])
        XCTAssertEqual(plan.folders, ["web-app-5-aaaaaaaaaaaa"])
    }

    func testThePlanAfterAClearIsFull() {
        var l = ledger()
        if case .followUp = ReviewPolicy.plan(key: "acme/web-app#214", head: "cccccccccccc3333", ledger: l) {} else { XCTFail("before the clear a new commit is a follow-up") }
        ReviewClear.apply(ReviewClear.plan(key: "acme/web-app#214", ledger: l, existingFolders: []), to: &l)
        XCTAssertEqual(ReviewPolicy.plan(key: "acme/web-app#214", head: "cccccccccccc3333", ledger: l), .full)
        XCTAssertEqual(ReviewPolicy.plan(key: "acme/web-app#214", head: a, ledger: l), .full)
    }

    func testOnlyDirectChildrenOfTheReviewsFolderAreDeleted() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("clear-test-\(UUID().uuidString)", isDirectory: true)
        let base = root.appendingPathComponent("reviews", isDirectory: true)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        for dir in [base.appendingPathComponent("web-app-21-aaaaaaaaaaaa"), base.appendingPathComponent("web-app-214-aaaaaaaaaaaa"), outside] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: dir.appendingPathComponent("chat.json"))
        }
        try fm.createSymbolicLink(at: base.appendingPathComponent("web-app-9-aaaaaaaaaaaa"), withDestinationURL: outside)
        let result = ReviewClear.delete(["web-app-21-aaaaaaaaaaaa", "../outside", "web-app-9-aaaaaaaaaaaa", "a/b", "..", "gone-1-aaaaaaaaaaaa"], in: base)
        XCTAssertEqual(result.removed, ["web-app-21-aaaaaaaaaaaa"])
        XCTAssertEqual(Set(result.refused), ["../outside", "web-app-9-aaaaaaaaaaaa", "a/b", ".."])
        XCTAssertFalse(fm.fileExists(atPath: base.appendingPathComponent("web-app-21-aaaaaaaaaaaa").path))
        XCTAssertTrue(fm.fileExists(atPath: base.appendingPathComponent("web-app-214-aaaaaaaaaaaa/chat.json").path))
        XCTAssertTrue(fm.fileExists(atPath: outside.appendingPathComponent("chat.json").path), "a link out of the folder is never followed")
    }
}
