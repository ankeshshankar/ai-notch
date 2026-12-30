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

final class ReleaseCheckTests: XCTestCase {
    func testDependencyChangesInADiff() {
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
    }

    func testNativeFilesAndAppConfig() {
        for path in ["ios/Podfile", "android/app/build.gradle", "app.json", "apps/mobile/app.config.ts", "modules/haptics/index.ts"] { XCTAssertTrue(ReleaseCheck.isNativeFile(path), path) }
        for path in ["src/x.tsx", "package.json", "apps/mobile/src/a.ts"] { XCTAssertFalse(ReleaseCheck.isNativeFile(path), path) }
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
        // Two pull requests name the same ticket: the first wins; a matching branch wins over both.
        let twice = [LinearPRInfo(key: "a", title: "ENG-5 one", branch: "x"), LinearPRInfo(key: "b", title: "", branch: "fix/eng-5"), LinearPRInfo(key: "c", title: "", branch: "Feature/Named")]
        XCTAssertEqual(LinearPRIndex(twice).pullRequest(for: LinearIssue(identifier: "eng-5", title: "", url: ""))?.key, "a")
        XCTAssertEqual(LinearPRIndex(twice).pullRequest(for: LinearIssue(identifier: "ENG-5", title: "", url: "", branchName: "feature/named"))?.key, "c")
        XCTAssertNil(LinearPRIndex([LinearPRInfo(key: "d", title: "", branch: "")]).pullRequest(for: LinearIssue(identifier: "ENG-6", title: "", url: "", branchName: "")))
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
        XCTAssertEqual(list.map(\.platform), ["android", "ios"])
        let insights: [String: Any] = ["app": ["byId": ["updateChannelByName": ["runtimeInsights": [
            "embeddedUpdateTotalUniqueUsers": 9000,
            "mostPopularUpdates": [["insights": ["totalUniqueUsers": 3000]], ["insights": ["totalUniqueUsers": 400]]],
            "cumulativeMetricsOverTime": ["metricsAtLastTimestamp": [["label": "Launches", "data": [20000, 11200]], ["label": "Crashes", "data": [60]], ["label": "Failed installs", "data": [1]]]],
        ]]]]]
        let s = EASBoard.parseChannelInsights(insights)!
        XCTAssertEqual(s, EASInsightsSummary(users: 12400, launches: 31200, crashes: 60))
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
        let json = #"{"results":[[1518,2517,3683,3013]]}"#
        let a = try XCTUnwrap(AppStats.active(Data(json.utf8)))
        XCTAssertEqual(a.daily, 1518); XCTAssertEqual(a.weekly, 2517); XCTAssertEqual(a.monthly, 3683)
        XCTAssertEqual(try XCTUnwrap(a.comeBack), 41.2, accuracy: 0.1)
        XCTAssertNil(AppStats.active(Data("{}".utf8)))
    }

    func testVersionOrderLatestAndLump() {
        XCTAssertTrue(AppStats.newer("1.0.52", than: "1.0.9"))
        XCTAssertFalse(AppStats.newer("1.0.9", than: "1.0.52"))
        XCTAssertTrue(AppStats.newer("2.0.0", than: "1.9.9"))
        let usage = [
            VersionUsage(platform: "Android", version: "1.0.46", users: 1022),
            VersionUsage(platform: "Android", version: "1.0.45", users: 824),
            VersionUsage(platform: "Android", version: "1.0.44", users: 6),
            VersionUsage(platform: "Android", version: "1.0.24", users: 5),
            VersionUsage(platform: "Android", version: "1.0.99", users: 1),  // one test device: not "latest"
            VersionUsage(platform: "iOS", version: "2.0.0", users: 2),
        ]
        XCTAssertEqual(AppStats.latest(usage, platform: "Android"), "1.0.46")
    }

    func testQueriesReadOnlyTheNewApp() {
        let all = [AppQueries.active, AppQueries.daily(days: 7), AppQueries.builds(days: 7)]
        for q in all {
            XCTAssertFalse(q.contains("posthog-flutter"), "an old-app query is left")
            XCTAssertTrue(q.contains("posthog-react-native"))
        }
    }

    func testProductionUpdatesOnly() throws {
        func update(_ id: String, _ group: String) -> [String: Any] { ["id": id, "group": group, "message": id, "runtimeVersion": "1", "platform": "IOS", "createdAt": "2026-12-01T10:00:00Z", "gitCommitHash": "abcdef1", "isRollBackToEmbedded": false] }
        let data: [String: Any] = ["app": ["byId": [
            "updateChannels": [["name": "production", "updateBranches": [["name": "prod-br"]]], ["name": "preview", "updateBranches": [["name": "pre-br"]]],
                               ["name": "development", "updateBranches": [["name": "dev-br"]]]],
            "updateBranches": [["name": "dev-br", "updates": [update("d1", "gd")]], ["name": "prod-br", "updates": [update("p1", "gp")]], ["name": "pre-br", "updates": [update("v1", "gv")]]],
        ]]]
        let out = try XCTUnwrap(EASBoard.productionUpdates(data))
        XCTAssertEqual(out.groups.map(\.group), ["gp"])
        XCTAssertEqual(out.channels, ["production": "prod-br"])
        XCTAssertNil(EASBoard.productionUpdates([:]))
    }

    func testCrashFreeShare() {
        let version = VersionUsage(platform: "iOS", version: "1", users: 200, crashUsers: 2)
        XCTAssertEqual(version.crashFree, 99, accuracy: 0.001)
    }

    func testEASObserveParsing() throws {
        let routes = #"{"routes":[{"routeName":"/a","platform":"IOS","metrics":{"expo.navigation.cold_ttr":{"median":1,"p90":1.9,"count":10}}},{"routeName":"/b","platform":"IOS","metrics":{"expo.navigation.cold_ttr":{"median":1,"p90":0.2,"count":10}}},{"routeName":"/c","platform":"IOS","metrics":{"expo.navigation.cold_ttr":{"p90":9,"count":1}}}]}"#
        XCTAssertEqual(try XCTUnwrap(AppStats.slowestRoutes(Data(routes.utf8))).map(\.route), ["/a", "/b"])
    }
}

final class LinearIssuesTests: XCTestCase {
    private func issue(_ id: String, _ kind: LinearStateKind, p: Int = 0, updated: Double = 0, done: Double? = nil) -> LinearIssue {
        LinearIssue(identifier: id, title: id, url: "", stateKind: kind, priority: p, completedAt: done, updatedAt: updated)
    }

    func testGroupsOrderByStatePriorityThenNewest() {
        let now = 10_000_000.0
        let g = LinearIssues.groups([
            issue("A-1", .started, p: 3, updated: 10), issue("A-2", .started, p: 1, updated: 5), issue("A-3", .started, p: 0, updated: 99),
            issue("A-4", .started, p: 3, updated: 20), issue("T-1", .unstarted, p: 2), issue("B-1", .backlog), issue("B-2", .triage),
            issue("D-1", .completed, done: now - 86_400), issue("D-2", .completed, done: now - 3 * 86_400), issue("D-old", .completed, done: now - 30 * 86_400),
            issue("X-1", .canceled),
        ], now: now)
        XCTAssertEqual(g.started.map(\.identifier), ["A-2", "A-4", "A-1", "A-3"])
        XCTAssertEqual(g.todo.map(\.identifier), ["T-1"])
        XCTAssertEqual(g.backlog.map(\.identifier), ["B-1", "B-2"])
        XCTAssertEqual(g.done.map(\.identifier), ["D-1", "D-2"])
        XCTAssertEqual(g.open, 7)
    }

    func testBothAnswerShapes() throws {
        let gql = #"{"identifier":"ENG-1","title":"t","url":"u","priority":2,"dueDate":"2026-12-10","completedAt":"2026-12-01T10:00:00.000Z","state":{"name":"Done","type":"completed"},"cycle":{"number":24,"name":null},"attachments":{"nodes":[{"url":"https://bitbucket.org/a/b/pull-requests/71"}]}}"#
        let a = try XCTUnwrap(LinearIssues.issue(from: try XCTUnwrap(JSONSerialization.jsonObject(with: Data(gql.utf8)) as? [String: Any])))
        XCTAssertEqual(a.stateKind, .completed); XCTAssertEqual(a.priority, 2); XCTAssertEqual(a.cycle, "Cycle 24")
        XCTAssertEqual(a.dueDate, "2026-12-10"); XCTAssertNotNil(a.completedAt); XCTAssertEqual(LinearIssues.prNumber(a.linkedPR), 71)
        let mcp = #"{"id":"ENG-2","title":"t","status":"In Review","priority":{"value":1,"name":"Urgent"},"cycle":"Cycle 7","gitBranchName":"feat/x"}"#
        let b = try XCTUnwrap(LinearIssues.issue(from: try XCTUnwrap(JSONSerialization.jsonObject(with: Data(mcp.utf8)) as? [String: Any])))
        XCTAssertEqual(b.stateKind, .started); XCTAssertEqual(b.priority, 1); XCTAssertEqual(b.cycle, "Cycle 7"); XCTAssertEqual(b.branchName, "feat/x")
    }

    func testStateGuessFromName() {
        XCTAssertEqual(LinearStateKind.of(type: nil, name: "In Progress"), .started)
        XCTAssertEqual(LinearStateKind.of(type: nil, name: "Done"), .completed)
        XCTAssertEqual(LinearStateKind.of(type: nil, name: "Backlog"), .backlog)
        XCTAssertEqual(LinearStateKind.of(type: "canceled", name: "Whatever"), .canceled)
    }

    func testDueText() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-12-07T12:00:00Z")!.timeIntervalSince1970
        XCTAssertEqual(LinearIssues.due("2026-12-06", now: now, calendar: cal)?.text, "Overdue")
        XCTAssertEqual(LinearIssues.due("2026-12-10", now: now, calendar: cal)?.text, "Due Thu")
        XCTAssertEqual(LinearIssues.due("2026-12-10", now: now, calendar: cal)?.soon, true)
        XCTAssertEqual(LinearIssues.due("2026-12-18", now: now, calendar: cal)?.text, "Due 18 Dec")
        XCTAssertNil(LinearIssues.due(nil, now: now, calendar: cal))
    }
}

final class BuildsBoardTests: XCTestCase {
    func testUpdateOrBuildPerChange() {
        typealias C = BuildsBoard.Change
        XCTAssertEqual(BuildsBoard.need(of: C(sha: "a", subject: "x", files: ["src/orders/List.tsx", "assets/a.png"])), .update)
        XCTAssertEqual(BuildsBoard.need(of: C(sha: "b", subject: "x", files: ["ios/Podfile"])), .build(why: "ios/Podfile changed"))
        XCTAssertEqual(BuildsBoard.need(of: C(sha: "c", subject: "x", files: ["package.json"], dependencyChanges: ["lodash", "expo-camera"])), .build(why: "expo-camera changed"))
        XCTAssertEqual(BuildsBoard.need(of: C(sha: "d", subject: "x", files: ["package.json"], dependencyChanges: ["lodash"])), .update)
        XCTAssertEqual(BuildsBoard.summary([.update, .update, .build(why: "x")]), "2 can go out as an update. 1 needs a new build because it changes native code.")
    }

    func testChannelsGroupUpdatesAndPutProductionFirst() {
        func g(_ id: String, _ branch: String, _ at: Double, _ rt: String) -> EASUpdateGroup { EASUpdateGroup(group: id, branch: branch, message: id, runtimeVersion: rt, platforms: ["ios"], createdAt: at, commit: nil, isRollback: false) }
        let out = BuildsBoard.channels(updates: [g("p1", "prod-br", 10, "1.0.0"), g("p2", "prod-br", 20, "1.0.0"), g("v1", "preview", 30, "1.1.0"), g("o", "orphan", 5, "0.9")],
                                       channelBranches: ["production": "prod-br", "preview": "preview"])
        XCTAssertEqual(out.map(\.channel), ["production", "orphan", "preview"])
        XCTAssertEqual(out[0].updates.map(\.group), ["p2", "p1"]); XCTAssertEqual(out[0].runtime, "1.0.0")
        XCTAssertTrue(BuildsBoard.runtimeWords("1.0.0").contains("same runtime"))
    }

    func testFailureReasonAndHeadline() {
        XCTAssertEqual(BuildsBoard.failureReason(code: "EAS_BUILD_UNKNOWN_GRADLE_ERROR", message: "Gradle build failed\nmore"), "Gradle build failed")
        XCTAssertEqual(BuildsBoard.failureReason(code: "EAS_BUILD_INSTALL_ERROR", message: nil), "Eas Build Install Error")
        XCTAssertNil(BuildsBoard.failureReason(code: nil, message: ""))
        let h = BuildsBoard.headline(builds: [.init(platform: "ios", version: "1.0.0", buildNumber: "12", at: 100), .init(platform: "android", version: "1.0.0", buildNumber: "9", at: 90), .init(platform: "ios", version: "0.9.0", buildNumber: "8", at: 10)],
                                     updateTimes: [50, 120, 150], now: 200, ago: { "\(Int(200 - $0)) s ago" })
        XCTAssertEqual(h.title, "Production is on 1.0.0")
        XCTAssertEqual(h.detail, "iOS build 12 \u{00B7} Android build 9 \u{00B7} 2 updates since, the latest 50 s ago")
    }
}
