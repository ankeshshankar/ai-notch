import XCTest
@testable import DashCore

/// The release state after a launch: which version is meant, what is known about its submissions, one verdict.
final class ReleaseStateTests: XCTestCase {
    private var c: LaunchConfig { var c = try! LaunchConfig.decode(Data(LaunchTests.json.utf8)).get(); c.targetVersion = "1.0.0"; return c }
    private let cal = Calendar(identifier: .gregorian)
    private let after = ISO8601DateFormatter().date(from: "2026-12-22T09:00:00Z")!
    private let before = ISO8601DateFormatter().date(from: "2026-12-01T09:00:00Z")!

    private func build(_ p: String, _ v: String, _ at: Double, profile: String = "production", finished: Bool = true) -> BuildLite {
        BuildLite(platform: p, profile: profile, version: v, commit: "c", finished: finished, createdAt: at)
    }
    private func sent(_ p: String, _ v: String, _ status: String = "FINISHED") -> SubmissionLite { SubmissionLite(platform: p, status: status, version: v) }

    func testTargetFollowsTheNewestProductionBuild() {
        let builds = [build("ios", "1.0.0", 1), build("android", "1.0.0", 2), build("ios", "1.1.0", 5)]
        XCTAssertEqual(LaunchRules.target(builds: builds, c), "1.1.0", "a typed version behind the newest build is stale")
        XCTAssertTrue(LaunchRules.gate(builds: builds, submissions: [], c).allSatisfy { !$0.text.contains("1.0.0") })
        var planned = c; planned.targetVersion = "1.10.0"
        XCTAssertEqual(LaunchRules.target(builds: builds, planned), "1.10.0", "a typed version ahead of the newest build is a planned release")
        XCTAssertEqual(LaunchRules.target(builds: [], c), "1.0.0")
        // A failed build and a build of another profile do not set the target.
        XCTAssertEqual(LaunchRules.target(builds: builds + [build("ios", "1.2.0", 9, finished: false), build("ios", "2.0.0", 9, profile: "beta")], c), "1.1.0")
    }

    func testUnreadSubmissionIsNotNone() {
        let builds = [build("ios", "1.1.0", 1), build("android", "1.1.0", 1)]
        let unread = LaunchRules.gate(builds: builds, submissions: [sent("ios", "1.1.0")], submissionsRead: false, c)
        XCTAssertEqual(unread[2].met, true)
        XCTAssertNil(unread[3].met)
        XCTAssertEqual(unread[3].detail, "not read")
        let read = LaunchRules.gate(builds: builds, submissions: [sent("ios", "1.1.0", "ERRORED"), sent("android", "1.1.0", "IN_PROGRESS")], c)
        XCTAssertEqual(read[2...3].map(\.detail), ["failed", "sending"])
        XCTAssertEqual(read[2...3].map(\.met), [false, false])
    }

    func testASubmissionOnItsWayIsNotAFailure() {
        let builds = [build("ios", "1.1.0", 1), build("android", "1.1.0", 1)]
        let gate = LaunchRules.gate(builds: builds, submissions: [sent("ios", "1.1.0"), sent("android", "1.1.0", "IN_PROGRESS")], c)
        XCTAssertEqual(gate.map(\.isUnderWay), [false, false, false, true, false])
        XCTAssertEqual(LaunchRules.releaseTitle(gate, target: "1.1.0"), "1.1.0 is built and on its way to Google Play.")
        var none = c; none.buildCommit = ""
        XCTAssertEqual(LaunchRules.gate(builds: builds, submissions: [], none).count, 4, "no commit to check, so no check")
    }

    func testReleaseTitleSaysWhatIsKnown() {
        let both = [build("ios", "1.1.0", 1), build("android", "1.1.0", 1)]
        func title(_ b: [BuildLite], _ s: [SubmissionLite], read: Bool = true) -> String { LaunchRules.releaseTitle(LaunchRules.gate(builds: b, submissions: s, submissionsRead: read, c), target: "1.1.0") }
        XCTAssertEqual(title(both, [sent("ios", "1.1.0"), sent("android", "1.1.0")]), "1.1.0 is built and sent to both stores.")
        XCTAssertEqual(title(both, [sent("ios", "1.1.0")]), "1.1.0 is built, not sent to Google Play yet.")
        XCTAssertEqual(title(both, [], read: false), "1.1.0 is built. Its store submissions are not read.")
        XCTAssertEqual(title([both[0]], []), "No 1.1.0 Android build.")
    }

    func testNoLaunchWordingOnceLive() {
        let builds = [build("ios", "1.0.0", 1), build("android", "1.0.0", 1), build("ios", "1.1.0", 5)]
        XCTAssertTrue(LaunchRules.isLive(builds: builds, submissions: [], now: after, c, calendar: cal))
        XCTAssertFalse(LaunchRules.isLive(builds: builds, submissions: [], now: before, c, calendar: cal))
        XCTAssertTrue(LaunchRules.isLive(builds: builds, submissions: [sent("ios", "1.0.0")], now: before, c, calendar: cal))
        XCTAssertFalse(LaunchRules.isLive(builds: builds, submissions: [sent("ios", "1.0.0", "ERRORED")], now: before, c, calendar: cal))
        // The next version still missing a platform is worth watching; it does not turn a live app red.
        let row = LaunchRules.release(builds: builds, submissions: [], now: after, c, calendar: cal)!
        XCTAssertEqual(row.hue, .warn)
        XCTAssertEqual(row.value, "No 1.1.0 Android build yet")
    }

    func testHealthIsOfTheVersionPeopleRun() {
        XCTAssertEqual(LaunchRules.healthVersion(["1.1.0", "1.0.0"], users: ["1.1.0": 3, "1.0.0": 900], minUsers: 25), "1.0.0")
        XCTAssertEqual(LaunchRules.healthVersion(["1.1.0", "1.0.0"], users: ["1.1.0": 40, "1.0.0": 900], minUsers: 25), "1.1.0")
        XCTAssertEqual(LaunchRules.healthVersion(["1.1.0", "1.0.0"], users: ["1.1.0": 3, "1.0.0": 9], minUsers: 25), "1.0.0")
        XCTAssertEqual(LaunchRules.healthVersion(["1.1.0", "1.0.0"], users: [:], minUsers: 25), "1.1.0")
        XCTAssertNil(LaunchRules.healthVersion([], users: [:], minUsers: 25))
    }
}
