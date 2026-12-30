import XCTest
@testable import DashCore

final class LaunchTests: XCTestCase {
    static let json = """
    {"launchDate":"2026-12-14","targetVersion":"2.0.0","buildCommit":"56218c713b",
     "api":{"service":"store-api","env":"production","metric":"trace.express.request","windowMinutes":60,"minRequests":200,"minBaselineRequests":200,"error5xxAmberPct":0.5,"error5xxRedPct":2,"p95AmberMs":300,"p95RedMs":1000,"trafficAmberPct":50,"trafficRedPct":20},
     "oldApp":{"lib":"posthog-flutter","crashEvent":"app_crash","pushOpenEvent":"$push_notification_opened","knownHashes":["1"],"knownMessagePrefixes":["Missing"],"minUsers":25,"crashAmberPct":1,"crashRedPct":2,"spikeFactor":2,"eventsAmberPct":60,"eventsRedPct":30,"minBaselineEvents":500},
     "newApp":{"lib":"posthog-react-native","observeEnvironment":"production","observeDays":7,"minEvents":20,"minUsers":25,"errorUserAmberPct":1,"errorUserRedPct":2,"coldP90AmberSec":1.5,"coldP90RedSec":3,"ttiP90AmberSec":3,"ttiP90RedSec":6,"funnel":["a","b"],"funnelAmberPct":60,"funnelRedPct":30},
     "monitors":{"query":"env:prod","envTags":["prod","production"],"pushMatch":"FCM"},
     "polling":{"datadogSeconds":60,"posthogSeconds":120,"observeSeconds":300,"reviewSeconds":120,"refreshCooldownSeconds":15},
     "work":{"linearMatch":"launch","linearStaleDays":5}}
    """
    var c: LaunchConfig { try! LaunchConfig.decode(Data(Self.json.utf8)).get() }

    func testConfigMissingKey() {
        let r = LaunchConfig.decode(Data(#"{"launchDate":"x"}"#.utf8))
        if case .failure(let e) = r { XCTAssertTrue(e.text.contains("missing")) } else { XCTFail() }
    }

    func testAPI() {
        XCTAssertEqual(LaunchRules.api(APIReading(hits: 207_625, hits5xx: 1, p95Seconds: 0.057, baselineHits: 208_841), c).hue, .ok)
        XCTAssertEqual(LaunchRules.api(APIReading(hits: 1000, hits5xx: 30, p95Seconds: 0.05, baselineHits: 1000), c).hue, .bad)
        XCTAssertEqual(LaunchRules.api(APIReading(hits: 1000, hits5xx: 0, p95Seconds: 0.4, baselineHits: 1000), c).hue, .warn)
        XCTAssertEqual(LaunchRules.api(APIReading(hits: 1000, hits5xx: 0, p95Seconds: 0.05, baselineHits: 10000), c).hue, .bad)
        // too few requests: the 5xx rate is not judged
        XCTAssertEqual(LaunchRules.api(APIReading(hits: 10, hits5xx: 5, p95Seconds: 2, baselineHits: nil), c).hue, .ok)
        XCTAssertEqual(LaunchRules.api(nil, c).hue, .grey)
    }

    func testLeftoverOldAppKeyIsIgnored() {
        // A launch.json written before the old app was dropped still reads; its oldApp block is not used.
        XCTAssertNotNil(try? LaunchConfig.decode(Data(Self.json.utf8)).get())
        XCTAssertFalse(LaunchID.allCases.map(\.rawValue).contains("oldApp"))
        XCTAssertFalse(LaunchID.allCases.map(\.name).joined().lowercased().contains("old"))
        XCTAssertFalse(LaunchSource.allCases.map(\.label).joined().lowercased().contains("old"))
    }

    func testNewAppWaiting() {
        let none = NewAppReading(observeUsers: 0, observeEvents: 0, errorUsers: 0, coldP90: nil, ttiP90: nil, posthogEvents: 0, funnel: [0, 0])
        XCTAssertEqual(LaunchRules.newStability(none, c).value, "Waiting for first production events")
        XCTAssertEqual(LaunchRules.newSpeed(none, c).hue, .grey)
        XCTAssertEqual(LaunchRules.funnel(none, c).hue, .grey)
        let slow = NewAppReading(observeUsers: 50, observeEvents: 100, errorUsers: 0, coldP90: 3.5, ttiP90: 1, posthogEvents: 5, funnel: [50, 40])
        XCTAssertEqual(LaunchRules.newSpeed(slow, c).hue, .bad)
        XCTAssertEqual(LaunchRules.funnel(slow, c).hue, .ok)
    }

    func testMonitorsNoDataNeverAmber() {
        let l = [MonitorLite(name: "a", status: "OK", tags: []), MonitorLite(name: "b", status: "No Data", tags: [])]
        XCTAssertEqual(LaunchRules.monitors(l, c).hue, .ok)
        XCTAssertTrue(LaunchRules.monitors(l, c).value.contains("1 has no data"))
        XCTAssertEqual(LaunchRules.monitors(l + [MonitorLite(name: "c", status: "Alert", tags: [])], c).hue, .bad)
    }

    func testPushFromMonitor() {
        let l = [MonitorLite(name: "FCM Push Notification Failures", status: "OK", tags: [])]
        XCTAssertEqual(LaunchRules.push(l, c).hue, .ok)
        XCTAssertEqual(LaunchRules.push([], c).hue, .grey)
        XCTAssertEqual(LaunchRules.push(nil, c).hue, .grey)
    }

    func testReleaseGate() {
        let cal = Calendar(identifier: .gregorian)
        let now = ISO8601DateFormatter().date(from: "2026-12-13T09:00:00Z")!
        let prod1 = BuildLite(platform: "ios", profile: "production", version: "1.0.0", commit: "abc", finished: true)
        let row = LaunchRules.release(builds: [prod1], submissions: [], now: now, c, calendar: cal)
        XCTAssertEqual(row?.hue, .bad)
        XCTAssertTrue(row!.value.contains("No 2.0.0 production build"))
        // far from launch: amber
        let early = ISO8601DateFormatter().date(from: "2026-12-01T09:00:00Z")!
        XCTAssertEqual(LaunchRules.release(builds: [prod1], submissions: [], now: early, c, calendar: cal)?.hue, .warn)
        let all = [BuildLite(platform: "ios", profile: "production", version: "2.0.0", commit: "x", finished: true), BuildLite(platform: "android", profile: "production", version: "2.0.0", commit: "x", finished: true)]
        let subs = [SubmissionLite(platform: "ios", status: "FINISHED", version: "2.0.0"), SubmissionLite(platform: "android", status: "FINISHED", version: "2.0.0")]
        XCTAssertEqual(LaunchRules.release(builds: all, submissions: subs, now: now, c, calendar: cal, commitInBuild: { _ in true })?.hue, .ok)
        // commit not checked: amber, not green
        XCTAssertEqual(LaunchRules.release(builds: all, submissions: subs, now: now, c, calendar: cal)?.hue, .warn)
        // no launch date: hidden
        var noDate = c; noDate.launchDate = ""
        XCTAssertNil(LaunchRules.release(builds: all, submissions: subs, now: now, noDate, calendar: cal))
    }

    func testGateUsesNewestBuildAndSubmissionCase() {
        func b(_ p: String, _ commit: String, _ at: Double) -> BuildLite { BuildLite(platform: p, profile: "production", version: "2.0.0", commit: commit, finished: true, createdAt: at) }
        let builds = [b("ios", "old", 1), b("ios", "new", 9), b("ios", "mid", 5), b("android", "droid", 3)]
        var asked: [String] = []
        let items = LaunchRules.gate(builds: builds, submissions: [SubmissionLite(platform: "IOS", status: "FINISHED", version: "2.0.0"), SubmissionLite(platform: "android", status: "FINISHED", version: "2.0.0")], c, commitInBuild: { asked.append($0); return true })
        XCTAssertEqual(Set(asked), ["new", "droid"])
        XCTAssertTrue(items.allSatisfy { $0.met == true })
    }

    func testOrderWorstFirstThenFixed() {
        let rows = [LaunchRow(id: .push, hue: .ok, value: "", rule: "", headline: "", source: .monitors),
                    LaunchRow(id: .api, hue: .ok, value: "", rule: "", headline: "", source: .datadog),
                    LaunchRow(id: .monitors, hue: .bad, value: "", rule: "", headline: "", source: .monitors)]
        XCTAssertEqual(LaunchRow.order(rows).map(\.id), [.monitors, .api, .push])
    }

    func testChangesOnlyMoves() {
        let k = LaunchCheck(id: .slowest, hue: .warn, value: "640 ms or more", limit: "")
        let old = LaunchSnapshot(at: 1, hues: ["slowest": LHue.ok.rawValue, "push": LHue.ok.rawValue], builds: ["a": "x"], flags: ["new-sign-in": false, "same": true], monitors: ["m": "OK"])
        var new = LaunchSnapshot(at: 2, builds: ["a": "x", "b": "iPhone build: 2.0.0 (1)"], flags: ["new-sign-in": true, "same": true], monitors: ["m": "Alert"])
        new.hues = ["slowest": LHue.warn.rawValue, "push": LHue.ok.rawValue]
        let ch = LaunchChanges.diff(old: old, new: new, checks: [k])
        XCTAssertEqual(ch.map(\.id), ["mon-m", "flag-new-sign-in", "row-slowest", "build-b"])
        XCTAssertEqual(ch.map(\.text), ["Alert: m", "The flag new-sign-in was turned on", "Slowest 5% needs a look now", "New iPhone build: 2.0.0 (1)"])
        XCTAssertEqual(ch.first?.hue, .bad)
        XCTAssertTrue(LaunchChanges.diff(old: LaunchSnapshot(), new: new, checks: [k]).isEmpty)
        // A read that stopped, or began with all well, is not news; one that began with a problem is.
        var grey = old; grey.hues["slowest"] = LHue.grey.rawValue
        func rows(_ from: LaunchSnapshot, _ hue: LHue) -> [String] { var x = k; x.hue = hue; return LaunchChanges.diff(old: from, new: old, checks: [x]).map(\.text) }
        XCTAssertEqual(rows(old, .grey), [])
        XCTAssertEqual(rows(grey, .ok), [])
        XCTAssertEqual(rows(grey, .bad), ["Slowest 5% has a problem now"])
    }

    func testRetryAfter() {
        XCTAssertEqual(RetryAfter.seconds("42"), 42)
        XCTAssertNil(RetryAfter.seconds(nil))
        XCTAssertEqual(RetryAfter.seconds("999999"), 3600)
    }
}
