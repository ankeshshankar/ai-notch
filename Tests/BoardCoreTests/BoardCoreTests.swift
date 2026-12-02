import XCTest
@testable import BoardCore

final class TapDetectorTests: XCTestCase {
    private func four(_ t: Double, dx: Double = 0, spread: Double = 0) -> TouchFrame {
        TouchFrame(time: t, points: [
            TouchPoint(id: 1, x: 0.30 + dx - spread, y: 0.5), TouchPoint(id: 2, x: 0.45 + dx - spread / 2, y: 0.5),
            TouchPoint(id: 3, x: 0.60 + dx + spread / 2, y: 0.5), TouchPoint(id: 4, x: 0.75 + dx + spread, y: 0.5),
        ])
    }
    private let up = { (t: Double) in TouchFrame(time: t, points: []) }

    func testQuickStationaryTapFires() {
        var d = TapDetector()
        XCTAssertFalse(d.feed(four(0.00)))
        XCTAssertFalse(d.feed(four(0.05, dx: 0.004)))
        XCTAssertFalse(d.feed(four(0.10, dx: 0.005)))
        XCTAssertTrue(d.feed(up(0.14)))
    }

    func testFingersLiftingOneByOneStillATap() {
        var d = TapDetector()
        _ = d.feed(four(0))
        _ = d.feed(four(0.05))
        let three = TouchFrame(time: 0.09, points: Array(four(0.09).points.prefix(3)))
        XCTAssertFalse(d.feed(three))
        XCTAssertFalse(d.feed(TouchFrame(time: 0.11, points: [three.points[0]])))
        XCTAssertTrue(d.feed(up(0.13)))
    }

    func testSlowTapIsNotATap() {
        var d = TapDetector()
        _ = d.feed(four(0)); _ = d.feed(four(0.2))
        XCTAssertFalse(d.feed(up(0.4)))
    }

    func testRestingFingersNeverFire() {
        var d = TapDetector()
        for i in 0..<40 { XCTAssertFalse(d.feed(four(Double(i) * 0.05))) }
        XCTAssertFalse(d.feed(up(2.2)))
    }

    func testFourFingerSwipeNeverFires() {
        var d = TapDetector()
        for i in 0..<8 { XCTAssertFalse(d.feed(four(Double(i) * 0.02, dx: Double(i) * 0.04))) }
        XCTAssertFalse(d.feed(up(0.18)))
        // A vertical swipe, too.
        var v = TapDetector()
        for i in 0..<8 {
            let pts = four(Double(i) * 0.02).points.map { TouchPoint(id: $0.id, x: $0.x, y: $0.y + Double(i) * 0.05) }
            XCTAssertFalse(v.feed(TouchFrame(time: Double(i) * 0.02, points: pts)))
        }
        XCTAssertFalse(v.feed(up(0.18)))
    }

    func testPinchNeverFires() {
        var d = TapDetector()
        for i in 0..<6 { XCTAssertFalse(d.feed(four(Double(i) * 0.03, spread: -Double(i) * 0.02))) }
        XCTAssertFalse(d.feed(up(0.2)))
    }

    func testThreeAndFiveFingersNeverFire() {
        var three = TapDetector()
        _ = three.feed(TouchFrame(time: 0, points: Array(four(0).points.prefix(3))))
        XCTAssertFalse(three.feed(up(0.1)))
        var five = TapDetector()
        _ = five.feed(four(0))
        _ = five.feed(TouchFrame(time: 0.03, points: four(0.03).points + [TouchPoint(id: 5, x: 0.9, y: 0.4)]))
        XCTAssertFalse(five.feed(up(0.1)))
    }

    func testDetectorRearmsAfterAFailedGesture() {
        var d = TapDetector()
        for i in 0..<8 { _ = d.feed(four(Double(i) * 0.02, dx: Double(i) * 0.04)) }
        _ = d.feed(up(0.2))
        _ = d.feed(four(1.0)); _ = d.feed(four(1.05))
        XCTAssertTrue(d.feed(up(1.1)))
    }
}

final class DevClusterTests: XCTestCase {
    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testOffAtNightOnByDayInIST() {
        let c = DevClusterConfig(json: ["offFrom": "21:30", "offTo": "08:30", "timeZone": "Asia/Kolkata"])
        // 22:00 IST = 16:30Z: off, back at 08:30 IST (10 h 30 m).
        let night = DevClusterSchedule.state(c, at: date("2026-11-30T16:30:00Z"))
        XCTAssertFalse(night.isOn); XCTAssertEqual(night.minutesLeft, 630)
        // 08:29 IST = 02:59Z: off, 1 m left. 08:30 IST = 03:00Z: on.
        XCTAssertFalse(DevClusterSchedule.state(c, at: date("2026-11-30T02:59:00Z")).isOn)
        XCTAssertTrue(DevClusterSchedule.state(c, at: date("2026-11-30T03:00:00Z")).isOn)
        // 11:42 IST: on, shuts down 21:30 (9 h 48 m).
        let day = DevClusterSchedule.state(c, at: date("2026-11-30T06:12:00Z"))
        XCTAssertTrue(day.isOn); XCTAssertEqual(day.minutesLeft, 588)
        XCTAssertEqual(DevClusterSchedule.left(588), "9 h 48 m left")
        // 21:30 IST sharp is off.
        XCTAssertFalse(DevClusterSchedule.state(c, at: date("2026-11-30T16:00:00Z")).isOn)
    }

    func testConfigOverridesAndBadValuesFallBack() {
        let c = DevClusterConfig(json: ["name": "acme-dev", "offFrom": "23:00", "offTo": "06:00", "timeZone": "UTC", "url": "https://x.example"])
        XCTAssertEqual(c.name, "acme-dev"); XCTAssertEqual(c.url, "https://x.example")
        XCTAssertFalse(DevClusterSchedule.state(c, at: date("2026-11-30T23:30:00Z")).isOn)
        XCTAssertTrue(DevClusterSchedule.state(c, at: date("2026-11-30T12:00:00Z")).isOn)
        let bad = DevClusterConfig(json: ["offFrom": "25:99", "timeZone": "Nowhere/Land"])
        XCTAssertEqual(bad.offFrom, "21:30"); XCTAssertEqual(bad.timeZone, "UTC")
        XCTAssertFalse(DevClusterConfig(json: ["enabled": false]).enabled)
    }
}

final class ReleaseCheckTests: XCTestCase {
    func testNativeDependencyNeedsStoreBuild() {
        let diff = """
        --- a/package.json
        +++ b/package.json
        @@ -10,6 +10,7 @@
           "dependencies": {
        +    "expo-contacts": "~15.0.0",
             "react": "19.1.0",
        -    "dayjs": "1.11.0",
        +    "dayjs": "1.11.1",
        """
        let names = ReleaseCheck.dependencyChanges(inDiff: diff)
        XCTAssertEqual(names, ["dayjs", "expo-contacts"])
        let v = ReleaseCheck.verdict(.init(repo: "web-app", kind: .app, tag: "prod-1", ahead: 14, files: ["apps/mobile/src/a.ts", "package.json"], dependencyChanges: names))
        guard case let .storeBuild(reasons, native, js) = v else { return XCTFail("\(v)") }
        XCTAssertEqual(reasons.first, "expo-contacts changed"); XCTAssertEqual(native, 0); XCTAssertEqual(js, 2)
    }

    func testJSOnlyChangesAreOTA() {
        let v = ReleaseCheck.verdict(.init(repo: "r", kind: .app, tag: "prod-1", ahead: 3, files: ["src/x.tsx", "package.json"], dependencyChanges: ["dayjs", "zod"]))
        XCTAssertEqual(v, .ota(jsFiles: 2))
    }

    func testNativeFilesAndAppConfig() {
        for path in ["ios/Podfile", "android/app/build.gradle", "app.json", "apps/mobile/app.config.ts", "modules/haptics/index.ts"] {
            let v = ReleaseCheck.verdict(.init(repo: "r", kind: .app, tag: "t", ahead: 1, files: [path]))
            guard case .storeBuild = v else { XCTFail(path); continue }
        }
    }

    func testBackendAndEdges() {
        XCTAssertEqual(ReleaseCheck.verdict(.init(repo: "api", kind: .api, tag: "prod-1", ahead: 3, files: ["src/a.js"])), .backend(migrations: []))
        XCTAssertEqual(ReleaseCheck.verdict(.init(repo: "api", kind: .api, tag: "prod-1", ahead: 3, files: ["db/migrations/001.js"])), .backend(migrations: ["db/migrations/001.js"]))
        XCTAssertEqual(ReleaseCheck.verdict(.init(repo: "r", kind: .app, tag: nil, ahead: 3, files: [])), .noTag)
        XCTAssertEqual(ReleaseCheck.verdict(.init(repo: "r", kind: .app, tag: "t", ahead: 0, files: [])), .upToDate)
    }

    func testNativeDependencyNames() {
        for n in ["expo", "expo-camera", "react-native-reanimated", "@react-native-async-storage/async-storage", "@expo/config-plugins"] { XCTAssertTrue(ReleaseCheck.isNativeDependency(n), n) }
        for n in ["react", "dayjs", "zod", "@tanstack/react-query", "@expo/vector-icons"] { XCTAssertFalse(ReleaseCheck.isNativeDependency(n), n) }
    }
}

final class LinearMatchTests: XCTestCase {
    private let prs = [
        LinearPRInfo(key: "ws/app#71", title: "search results paging", branch: "feature/search-list"),
        LinearPRInfo(key: "ws/app#3521", title: "ENG-936 calendar slot audit", branch: "feat/calendar-slots"),
        LinearPRInfo(key: "ws/app#80", title: "other", branch: "jane/eng-824-search"),
    ]

    func testMatchesByTicketInTitleBranchOrLinearBranch() {
        XCTAssertEqual(LinearMatch.pullRequest(for: LinearIssue(identifier: "ENG-936", title: "", url: ""), in: prs)?.key, "ws/app#3521")
        XCTAssertEqual(LinearMatch.pullRequest(for: LinearIssue(identifier: "ENG-824", title: "", url: ""), in: prs)?.key, "ws/app#80")
        XCTAssertEqual(LinearMatch.pullRequest(for: LinearIssue(identifier: "ENG-1", title: "", url: "", branchName: "feature/search-list"), in: prs)?.key, "ws/app#71")
        XCTAssertNil(LinearMatch.pullRequest(for: LinearIssue(identifier: "ENG-937", title: "", url: ""), in: prs))
        XCTAssertNil(LinearMatch.pullRequest(for: LinearIssue(identifier: "ENG-9", title: "", url: ""), in: [LinearPRInfo(key: "k", title: "ENG-93 x", branch: nil)]))
    }

    func testLinkAndParse() {
        XCTAssertEqual(LinearMatch.link(workspace: "acme", id: "ENG-936"), "https://linear.app/acme/issue/ENG-936")
        let json = #"{"data":{"viewer":{"assignedIssues":{"nodes":[{"identifier":"ENG-936","title":"Slot picker","url":"https://linear.app/acme/issue/ENG-936","branchName":"x"}]}}}}"#
        XCTAssertEqual(LinearMatch.parseIssues(Data(json.utf8))?.first?.identifier, "ENG-936")
        XCTAssertNil(LinearMatch.parseIssues(Data(#"{"errors":[{"message":"x"}]}"#.utf8)))
        XCTAssertEqual(LinearMatch.ids(in: "fix eng-12 and ENG-13"), ["ENG-12", "ENG-13"])
    }
}

final class PostHogFlagsTests: XCTestCase {
    func testRolloutPercents() {
        let json = """
        {"results":[
          {"key":"app-alerts","active":true,"filters":{"groups":[{"rollout_percentage":100}]}},
          {"key":"app-search","active":true,"filters":{"groups":[{"rollout_percentage":25,"properties":[]},{"rollout_percentage":10}]}},
          {"key":"app-orders","active":false,"filters":{"groups":[{"rollout_percentage":100}]}},
          {"key":"app-open","active":true,"filters":{"groups":[{"properties":[]}]}},
          {"key":"other-flag","active":true,"filters":{"groups":[{"rollout_percentage":5}]}},
          {"key":"app-gone","active":true,"deleted":true,"filters":{"groups":[]}}
        ]}
        """
        let flags = PostHogFlags.parse(Data(json.utf8))!
        XCTAssertEqual(flags.map(\.key), ["app-alerts", "app-open", "app-orders", "app-search"])
        XCTAssertEqual(flags.map(\.percent), [100, 100, 0, 25])
        XCTAssertNil(PostHogFlags.parse(Data("{}".utf8)))
    }
}

final class EASBoardTests: XCTestCase {
    func testUpdateGroupsMergePlatformsAndFindPrevious() {
        let data: [String: Any] = ["app": ["byId": ["updateBranches": [["name": "production", "updates": [
            ["group": "g3", "message": "fix ring", "runtimeVersion": "1.4.1", "platform": "ios", "createdAt": "2026-11-29T10:00:00.000Z", "gitCommitHash": "a1b2c3d4e5", "isRollBackToEmbedded": false],
            ["group": "g3", "message": "fix ring", "runtimeVersion": "1.4.1", "platform": "android", "createdAt": "2026-11-29T10:00:01.000Z"],
            ["group": "g2", "message": "labels", "runtimeVersion": "1.4.1", "platform": "ios", "createdAt": "2026-11-28T10:00:00.000Z"],
            ["group": "g1", "message": "old", "runtimeVersion": "1.3.0", "platform": "ios", "createdAt": "2026-11-20T10:00:00.000Z"],
        ]]]]]]
        let groups = EASBoard.parseUpdateGroups(data)!
        XCTAssertEqual(groups.map(\.group), ["g3", "g2", "g1"])
        XCTAssertEqual(groups[0].platforms.sorted(), ["android", "ios"]); XCTAssertEqual(groups[0].commit, "a1b2c3d")
        XCTAssertEqual(EASBoard.previousGroup(of: groups[0], in: groups)?.group, "g2")
        XCTAssertNil(EASBoard.previousGroup(of: groups[1], in: groups))
        XCTAssertNil(EASBoard.parseUpdateGroups([:]))
    }

    func testSubmissionsAndInsights() {
        let subs: [String: Any] = ["app": ["byId": ["submissions": [
            ["id": "s1", "status": "FINISHED", "platform": "IOS", "createdAt": "2026-11-26T09:05:21.423Z", "error": NSNull(), "submittedBuild": ["appVersion": "1.0.0", "appBuildVersion": "2"]],
            ["id": "s2", "status": "ERRORED", "platform": "ANDROID", "createdAt": "2026-11-27T09:05:21.423Z", "error": ["message": "bad"], "submittedBuild": NSNull()],
        ]]]]
        let list = EASBoard.parseSubmissions(subs)!
        XCTAssertEqual(list.map(\.id), ["s2", "s1"]); XCTAssertEqual(list[0].error, "bad"); XCTAssertEqual(list[1].version, "1.0.0")
        let insights: [String: Any] = ["app": ["byId": ["updateChannelByName": ["runtimeInsights": [
            "embeddedUpdateTotalUniqueUsers": 9000,
            "mostPopularUpdates": [["insights": ["totalUniqueUsers": 3000]], ["insights": ["totalUniqueUsers": 400]]],
            "cumulativeMetricsOverTime": ["metricsAtLastTimestamp": [["label": "Launches", "data": [20000, 11200]], ["label": "Crashes", "data": [60]], ["label": "Failed installs", "data": [1]]]],
        ]]]]]
        let s = EASBoard.parseChannelInsights(insights)!
        XCTAssertEqual(s, EASInsightsSummary(users: 12400, launches: 31200, crashes: 60))
        XCTAssertEqual(s.crashPercent, 60.0 / 31200 * 100, accuracy: 0.0001)
        XCTAssertNil(EASBoard.parseChannelInsights(["app": ["byId": ["updateChannelByName": NSNull()]]]))
    }
}

final class BoardActionsTests: XCTestCase {
    func testRerunRequest() {
        let plain = BoardActions.Rerun(workspace: "acme", repo: "app", branch: "feat/x", selector: "branches:main")
        XCTAssertEqual(plain.path, "/repositories/acme/app/pipelines")
        XCTAssertEqual(plain.bodyJSON, #"{"target":{"ref_name":"feat\/x","ref_type":"branch","type":"pipeline_ref_target"}}"#)
        XCTAssertTrue(plain.summary.contains("acme/app") && plain.summary.contains("feat/x"))
        let custom = BoardActions.Rerun(workspace: "acme", repo: "app", branch: "main", selector: "custom: eas-preview")
        XCTAssertEqual(custom.custom, "eas-preview")
        XCTAssertTrue(custom.bodyJSON.contains(#""pattern":"eas-preview""#))
    }

    func testRollbackNamesChannelAndGroups() {
        let r = BoardActions.Rollback(channel: "production", branch: "production", fromGroup: "aaaaaaaa-1111", toGroup: "bbbbbbbb-2222")
        XCTAssertEqual(r.arguments, ["update:republish", "--group", "bbbbbbbb-2222", "--destination-channel", "production", "--non-interactive", "--json"])
        XCTAssertFalse(r.arguments.contains { $0.lowercased().contains("token") })
        XCTAssertTrue(r.summary.contains("production") && r.summary.contains("bbbbbbbb"))
    }

    func testSearch() {
        XCTAssertTrue(BoardSearch.matches("calendar 3521", in: "#3521 · calendar slot audit"))
        XCTAssertFalse(BoardSearch.matches("calendar 9999", in: "#3521 · calendar slot audit"))
        XCTAssertTrue(BoardSearch.matches("  ", in: "x"))
    }

    func testAxisText() {
        XCTAssertEqual(["0", "0.5", "1", "1.5", "2"].count, 5)
        XCTAssertEqual([0.0, 0.5, 1.0, 1.5, 2.0].map(AxisText.thousands), ["0", "500", "1k", "1.5k", "2k"])
        XCTAssertEqual([0.0, 0.5, 3.0].map(AxisText.number), ["0", "0.5", "3"])
    }

    func testBitbucketProductionDeployTime() {
        let envs = #"{"values":[{"uuid":"{e2}","environment_type":{"name":"Production"}}]}"#
        let deps = #"{"values":[{"environment":{"uuid":"{e2}"},"state":{"name":"COMPLETED","completed_on":"2026-11-20T10:00:00.123456+00:00","status":{"name":"SUCCESSFUL"}},"release":{"commit":{"hash":"ccc333"}}}]}"#
        let found = BitbucketDeploys.productionDeploy(environments: Data(envs.utf8), deployments: Data(deps.utf8))
        XCTAssertEqual(found?.commit, "ccc333")
        XCTAssertNotNil(found?.at)
    }

    func testBitbucketProductionCommit() {
        let envs = #"{"values":[{"uuid":"{e1}","environment_type":{"name":"Test"}},{"uuid":"{e2}","environment_type":{"name":"Production"}}]}"#
        let deps = #"{"values":[{"environment":{"uuid":"{e1}"},"state":{"name":"COMPLETED","status":{"name":"SUCCESSFUL"}},"release":{"commit":{"hash":"aaa111"}}},{"environment":{"uuid":"{e2}"},"state":{"name":"COMPLETED","status":{"name":"FAILED"}},"release":{"commit":{"hash":"bbb222"}}},{"environment":{"uuid":"{e2}"},"state":{"name":"COMPLETED","status":{"name":"SUCCESSFUL"}},"release":{"commit":{"hash":"ccc333"}}}]}"#
        XCTAssertEqual(BitbucketDeploys.productionCommit(environments: Data(envs.utf8), deployments: Data(deps.utf8)), "ccc333")
        XCTAssertNil(BitbucketDeploys.productionCommit(environments: Data(#"{"values":[]}"#.utf8), deployments: Data(deps.utf8)))
    }

    func testUpdateTitle() {
        XCTAssertEqual(UpdateTitle.parts("PR #47: 230867bff9810635711be782a7337a6728026bfb").text, "PR #47")
        XCTAssertEqual(UpdateTitle.parts("PR #47: 230867bff9810635711be782a7337a6728026bfb").pr, 47)
        XCTAssertTrue(UpdateTitle.parts("dev main: 5e6152d184f14b8addf48efb284df151f7520a02").isHash)
        XCTAssertEqual(UpdateTitle.parts("dev main: 5e6152d184f14b8addf48efb284df151f7520a02").text, "dev main")
        XCTAssertFalse(UpdateTitle.parts("fix push sound on Android").isHash)
        XCTAssertEqual(UpdateTitle.parts("fix push sound on Android").text, "fix push sound on Android")
    }

    func testCollapseUpdates() {
        let a = EASUpdateGroup(group: "g1", branch: "production", message: "m", runtimeVersion: "1", platforms: ["ios"], createdAt: 1000, commit: "abc", isRollback: false)
        let b = EASUpdateGroup(group: "g2", branch: "production", message: "m", runtimeVersion: "1", platforms: ["android"], createdAt: 1100, commit: "abc", isRollback: false)
        let c = EASUpdateGroup(group: "g3", branch: "production", message: "m", runtimeVersion: "1", platforms: ["ios"], createdAt: 90_000, commit: "abc", isRollback: false)
        let out = EASBoard.collapse([a, b, c])
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[1].platforms.sorted(), ["android", "ios"])
        XCTAssertEqual(out[1].alsoGroups.count, 1)
    }

    // MARK: App tab

    func testAppActiveAndTrend() throws {
        let json = #"{"results":[[1518,0,2517,2,3681,2,3683,3013]]}"#
        let a = try XCTUnwrap(AppStats.active(Data(json.utf8)))
        XCTAssertEqual(a.daily, 1518); XCTAssertEqual(a.weeklyNew, 2); XCTAssertEqual(a.monthly, 3683)
        XCTAssertEqual(try XCTUnwrap(a.comeBack), 41.2, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(a.monthlyTrend), 22.2, accuracy: 0.1)
        XCTAssertNil(AppStats.active(Data("{}".utf8)))
    }

    func testVersionOrderLatestAndLump() {
        XCTAssertTrue(AppStats.newer("1.0.52", than: "1.0.9"))
        XCTAssertFalse(AppStats.newer("1.0.9", than: "1.0.52"))
        XCTAssertTrue(AppStats.newer("2.0.0", than: "1.9.9"))
        let usage = [
            VersionUsage(platform: "Android", version: "1.0.46", isNew: false, users: 1022),
            VersionUsage(platform: "Android", version: "1.0.45", isNew: false, users: 824),
            VersionUsage(platform: "Android", version: "1.0.44", isNew: false, users: 6),
            VersionUsage(platform: "Android", version: "1.0.24", isNew: false, users: 5),
            VersionUsage(platform: "Android", version: "1.0.99", isNew: false, users: 1),  // one test device: not "latest"
            VersionUsage(platform: "iOS", version: "2.0.0", isNew: true, users: 2),
        ]
        XCTAssertEqual(AppStats.latest(usage, platform: "Android", isNew: false), "1.0.46")
        let sections = AppStats.buildSections(usage)
        let android = sections.first { $0.title == "Android · old app" }
        XCTAssertEqual(android?.rows.map(\.label), ["1.0.99", "1.0.46", "1.0.24–1.0.45"])
        XCTAssertEqual(android?.rows.last?.tag, .old)
        XCTAssertEqual(sections.last?.title, "iOS · new app")
        XCTAssertEqual(try XCTUnwrap(AppStats.onLatest(usage, platform: "Android")), 1022.0 / 1858 * 100, accuracy: 0.01)
    }

    func testPickupCurve() {
        let per = [(day: "2026-11-01", platform: "iOS", version: "1.0.52", users: 10), (day: "2026-11-02", platform: "iOS", version: "1.0.52", users: 50),
                   (day: "2026-11-03", platform: "iOS", version: "1.0.52", users: 80)]
        let totals = [(day: "2026-10-31", platform: "iOS", users: 100), (day: "2026-11-01", platform: "iOS", users: 100),
                      (day: "2026-11-02", platform: "iOS", users: 100), (day: "2026-11-03", platform: "iOS", users: 100)]
        let lines = AppStats.pickup(perVersion: per, totals: totals, latest: ["iOS": "1.0.52"])
        XCTAssertEqual(lines.first?.points, [0.1, 0.5, 0.8])
    }

    func testHealthAndSpeedVerdicts() {
        XCTAssertEqual(AppStats.health(crashFree: 99.7, users: 1000), .ok)
        XCTAssertEqual(AppStats.health(crashFree: 98.9, users: 1000), .watch)
        XCTAssertEqual(AppStats.health(crashFree: 90, users: 1000), .bad)
        XCTAssertEqual(AppStats.health(crashFree: 100, users: 2), .fewUsers)
        XCTAssertEqual(AppStats.speed(p50: 0.29, p90: 0.31, limit: 2), .good)
        XCTAssertEqual(AppStats.speed(p50: 1.1, p90: 5.4, limit: 2), .slowTail)
        XCTAssertEqual(AppStats.speed(p50: 4.4, p90: 7, limit: 3), .slow)
        let version = VersionUsage(platform: "iOS", version: "1", isNew: false, users: 200, crashUsers: 2)
        XCTAssertEqual(version.crashFree, 99, accuracy: 0.001)
    }

    func testEASObserveParsing() throws {
        let summary = #"{"versions":[{"appVersion":"2.0.0","platform":"ANDROID","metrics":{"expo.app_startup.cold_launch_time":{"median":0.3,"p90":0.3,"eventCount":2},"expo.app_startup.tti":{"median":4,"p90":7,"eventCount":10}}},{"appVersion":"2.0.0","platform":"IOS","metrics":{"expo.app_startup.tti":{"median":5,"p90":8,"eventCount":10}}}]}"#
        let rows = try XCTUnwrap(AppStats.speedRows(Data(summary.utf8)))
        XCTAssertEqual(rows.map(\.metric), ["Cold launch", "Time to interactive"])
        XCTAssertEqual(rows[1].p50, 4.5, accuracy: 0.001); XCTAssertEqual(rows[1].count, 20); XCTAssertEqual(rows[1].verdict, .slow)
        let routes = #"{"routes":[{"routeName":"/a","platform":"IOS","metrics":{"expo.navigation.cold_ttr":{"median":1,"p90":1.9,"count":10}}},{"routeName":"/b","platform":"IOS","metrics":{"expo.navigation.cold_ttr":{"median":1,"p90":0.2,"count":10}}},{"routeName":"/c","platform":"IOS","metrics":{"expo.navigation.cold_ttr":{"p90":9,"count":1}}}]}"#
        XCTAssertEqual(try XCTUnwrap(AppStats.slowestRoutes(Data(routes.utf8))).map(\.route), ["/a", "/b"])
    }

    func testLifecycleAndFlows() throws {
        let life = #"{"results":[{"status":"new","data":[2,4]},{"status":"returning","data":[100,200]},{"status":"resurrecting","data":[10,10]},{"status":"dormant","data":[-30,-50]}]}"#
        let l = try XCTUnwrap(AppStats.lifecycle(Data(life.utf8)))
        XCTAssertEqual(l, Lifecycle(new: 3, returning: 150, resurrected: 10, goneQuiet: 40))
        let flows = #"{"results":[["booking_created",53,85],["invite_opened",123,225]]}"#
        let configured = AppBrand(json: ["flows": [["label": "Invites", "events": ["invite_opened"]], ["label": "Bookings", "events": ["booking_created"]], ["label": "None", "events": ["x"]]]]).flows
        XCTAssertEqual(configured.count, 3)
        XCTAssertNil(AppQueries.flowCounts(days: 7, flows: []))
        let counts = try XCTUnwrap(AppStats.flows(Data(flows.utf8), configured: configured))
        XCTAssertEqual(counts.map(\.count), [225, 85, 0])
    }
}
