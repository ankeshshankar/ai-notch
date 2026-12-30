import XCTest
@testable import BoardCore

/// Store submissions: read page by page, production builds only, and never "none" for what was not reached.
final class SubmissionTests: XCTestCase {
    private func sub(_ n: Int, _ platform: String, _ version: String, profile: String?, status: String = "FINISHED", at: Double) -> EASSubmissionInfo {
        EASSubmissionInfo(id: "s\(n)", platform: platform, status: status, version: version, profile: profile, createdAt: at)
    }
    private func pages(_ list: [EASSubmissionInfo], asked: @escaping (Int) -> Void = { _ in }) -> (Int, Int) -> EASSubmissionPage? {
        { offset, limit in asked(offset); let part = Array(list.dropFirst(offset).prefix(limit)); return EASSubmissionPage(items: part, count: part.count) }
    }
    private let wanted = [EASBuiltVersion(platform: "ios", version: "1.0.0", builtAt: 100), EASBuiltVersion(platform: "android", version: "1.0.0", builtAt: 100)]

    /// Many newer submissions of another profile used to push the production one out of the newest 6.
    func testOlderProductionSubmissionIsFound() {
        var list = (0..<70).map { sub($0, "ios", "2.0.0", profile: "beta", at: 1000 - Double($0)) }
        list += [sub(100, "ios", "1.0.0", profile: "production", at: 200), sub(101, "android", "1.0.0", profile: "production", at: 190)]
        let read = EASBoard.readSubmissions(wanted: wanted, page: pages(list))!
        XCTAssertEqual(read.items.map(\.id), ["s100", "s101"])
        XCTAssertTrue(read.complete)
    }

    func testOnlyProductionBuildsAreKept() {
        let list = [sub(1, "ios", "2.0.0", profile: "beta", at: 9), sub(2, "ios", "1.0.0", profile: "production", at: 8), sub(3, "ios", "1.0.0", profile: nil, at: 7)]
        XCTAssertEqual(EASBoard.readSubmissions(wanted: wanted, page: pages(list))?.items.map(\.id), ["s2"])
    }

    func testStopsOnceOlderThanTheBuild() {
        // The wanted build was never sent: the read ends at the first page older than it, not at the last page.
        var asked: [Int] = []
        let list = (0..<400).map { sub($0, "ios", "2.0.0", profile: "beta", at: 140 - Double($0)) }
        let read = EASBoard.readSubmissions(wanted: wanted, page: pages(list) { asked.append($0) })!
        XCTAssertEqual(asked, [0])
        XCTAssertTrue(read.complete)
        XCTAssertTrue(read.items.isEmpty)
    }

    func testFailedOrShortReadIsNotAnEmptyList() {
        XCTAssertNil(EASBoard.readSubmissions(wanted: wanted) { _, _ in nil })
        let list = (0..<900).map { sub($0, "ios", "2.0.0", profile: "beta", at: 5000 - Double($0)) }
        // The second page fails: nothing is taken from the first.
        XCTAssertNil(EASBoard.readSubmissions(wanted: wanted) { offset, limit in offset == 0 ? self.pages(list)(0, limit) : nil })
        // The pages ran out before the build's time: what is missing is unknown.
        XCTAssertEqual(EASBoard.readSubmissions(wanted: wanted, maxPages: 3, page: pages(list))?.complete, false)
        // No build is known yet: one page, and it vouches for nothing.
        XCTAssertEqual(EASBoard.readSubmissions(wanted: [], page: pages(list))?.complete, false)
    }

    func testPageCountsWhatCame() {
        let data: [String: Any] = ["app": ["byId": ["submissions": [
            ["id": "s1", "status": "FINISHED", "platform": "IOS", "createdAt": "2026-11-26T09:05:21.423Z", "submittedBuild": ["buildProfile": "production", "appVersion": "1.0.0", "appBuildVersion": "2"]],
            ["id": "s2"],
        ]]]]
        let page = EASBoard.parseSubmissionPage(data)!
        XCTAssertEqual(page.count, 2)
        XCTAssertEqual(page.items.map(\.isProduction), [true])
        XCTAssertNil(EASBoard.parseSubmissionPage([:]))
        XCTAssertTrue(EASBoard.submissionsQuery.contains("offset: $offset") && EASBoard.submissionsQuery.contains("buildProfile"))
    }
}
