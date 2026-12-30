import XCTest
@testable import DashCore

/// The checks every page shows, and that the alert row does not move with them.
final class LaunchChecksTests: XCTestCase {
    var c: LaunchConfig { LaunchTests().c }
    private func reading(_ hits: Double, errors: Double = 0, p95: Double? = 0.1, week: Double? = nil) -> APIReading { APIReading(hits: hits, hits5xx: hits * errors / 100, p95Seconds: p95, baselineHits: week ?? hits) }
    private func server(_ hour: APIReading?, _ sudden: APIReading?) -> [LaunchCheck.ID: LaunchCheck] {
        Dictionary(uniqueKeysWithValues: LaunchChecks.server(hour, sudden: sudden, gap: nil, c).map { ($0.id, $0) })
    }

    func testTheAlertRowSaysWhatItAlwaysSaid() {
        XCTAssertEqual(LaunchRules.api(APIReading(hits: 207_625, hits5xx: 1, p95Seconds: 0.057, baselineHits: 208_841), c).value, "0.0005% 5xx · p95 57 ms · 208 k requests · traffic 99% of the same time last week")
        let all = LaunchRules.api(APIReading(hits: 1000, hits5xx: 30, p95Seconds: 0.4, baselineHits: 10_000), c)
        XCTAssertEqual(all.headline, "the API shows 5xx 3.0%, traffic 10% of last week, p95 400 ms")
        XCTAssertEqual(LaunchRules.api(APIReading(hits: 10, hits5xx: 5, p95Seconds: 2, baselineHits: nil), c).value, "50% 5xx · p95 2.00 s · 10 requests · too few to judge")
    }

    func testBothLimitsAndTheHour() {
        let fine = server(reading(1000, errors: 0.1, p95: 0.18), nil)
        XCTAssertEqual(fine[.errors]?.value, "0.1% of requests failed")
        XCTAssertEqual(fine[.errors]?.limit, "Needs a look above 0.5%, a problem above 2%, last hour. Datadog")
        XCTAssertEqual(fine[.slowest]?.limit, "Needs a look above 300 ms, a problem above 1 s, last hour. Datadog")
        XCTAssertEqual(fine[.slowest]?.value, "180 ms or more")
        XCTAssertEqual(fine[.traffic]?.value, "100% of the same hour last week")
        XCTAssertEqual(LaunchCheck.worst(Array(fine.values)), .ok)
        let look = server(reading(1000, p95: 0.64), nil)[.slowest]
        XCTAssertEqual(look?.hue, .warn)
        XCTAssertEqual(LaunchChecks.sentence(look!, c), "The slowest 5% took 640 ms or more in the last hour, which needs a look above 300 ms.")
        XCTAssertNil(LaunchChecks.sentence(fine[.errors]!, c))
        // The numbers are launch.json's, not the view's.
        var other = c; other.api.error5xxAmberPct = 0.8; other.api.windowMinutes = 120
        XCTAssertEqual(LaunchChecks.server(reading(1000), sudden: nil, gap: nil, other)[0].limit, "Needs a look above 0.8%, a problem above 2%, last 2 hours. Datadog")
    }

    /// Above 2% over 15 minutes and below it over 60: the pages say so, the alert row does not move.
    func testASuddenOutageShowsBeforeTheHourDoes() {
        let hour = reading(20_000, errors: 0.4), now = reading(5000, errors: 3.1)
        let k = server(hour, now)[.errors]!
        XCTAssertEqual(k.hue, .bad)
        XCTAssertEqual(k.figure, "3.1%")
        XCTAssertEqual(k.minutes, 15)
        XCTAssertEqual(k.limit, "A problem above 2%, last 15 minutes. A look above 0.5%, last hour. Datadog")
        XCTAssertEqual(LaunchChecks.sentence(k, c), "3.1% of requests failed in the last 15 minutes, a problem above 2%.")
        XCTAssertEqual(LaunchRules.api(hour, c).hue, .ok)
        // Slow answers count the same way, even while the hour already needs a look.
        XCTAssertEqual(server(reading(20_000, p95: 0.5), reading(5000, p95: 1.3))[.slowest]?.value, "1.3 s or more")
        // The hour's own problem is the one shown.
        XCTAssertEqual(server(reading(20_000, errors: 2.5), now)[.errors]?.minutes, 60)
    }

    func testTheShortReadingCanOnlySayAProblem() {
        // Above "needs a look", not above "a problem".
        XCTAssertEqual(server(reading(20_000), reading(5000, errors: 1.9, p95: 0.9)).values.map(\.hue).min(), .ok)
        // Too few requests raise nothing, whatever they say.
        XCTAssertEqual(server(reading(20_000), reading(199, errors: 90, p95: 9)).values.map(\.hue).min(), .ok)
        XCTAssertEqual(server(reading(20_000), reading(200, errors: 90))[.errors]?.hue, .bad)
        // Fewer requests in 15 minutes than in last week's hour is not a drop.
        XCTAssertEqual(server(reading(20_000), APIReading(hits: 500, hits5xx: 0, p95Seconds: 0.1, baselineHits: 20_000))[.traffic]?.hue, .ok)
        // A calm quarter of an hour does not stand for an hour nobody read.
        let unread = server(nil, reading(5000))[.errors]
        XCTAssertEqual(unread?.hue, .grey)
        XCTAssertNil(unread?.figure)
        XCTAssertEqual(server(nil, reading(5000, errors: 9))[.errors]?.hue, .bad)
    }

    func testNotReadIsNeverFine() {
        var i = LaunchCheckInput()
        i.gaps = [.datadog: .of("the last request timed out"), .observe: .of("eas observe did not answer"), .posthogNew: .of("PostHog needs a sign-in"), .monitors: .reading, .eas: .of("no eas project in builds.json")]
        let all = LaunchChecks.make(i, c), by = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        XCTAssertEqual(all.count, 10)
        XCTAssertTrue(all.allSatisfy { $0.hue == .grey && $0.gap != nil })
        XCTAssertEqual(by[.signIn]?.value, "Not read. PostHog needs its key in Setup")
        XCTAssertEqual(by[.signIn]?.gap, .setup)
        XCTAssertEqual(by[.release]?.gap, .setup)
        XCTAssertEqual(by[.appStart]?.value, "Not read. Expo did not answer")
        XCTAssertEqual(by[.monitors]?.value, "Not read yet")
        XCTAssertEqual(LaunchCheckVerdict.make(all).title, "No check could be read.")
        // Read, with too little to judge: grey too, and not called fine.
        i.server = reading(50); i.app = NewAppReading(observeUsers: 3, observeEvents: 9, errorUsers: 0, coldP90: 1, ttiP90: 1, posthogEvents: 0, funnel: [])
        i.people = NewAppReading(observeUsers: 0, observeEvents: 0, errorUsers: nil, coldP90: nil, ttiP90: nil, posthogEvents: 9, funnel: [4, 3]); i.monitors = []
        XCTAssertTrue(LaunchChecks.make(i, c).filter { $0.id != .traffic }.allSatisfy { $0.hue == .grey })
    }

    func testMonitorsWithoutDataAreCountedApart() {
        func make(_ statuses: [String], total: Int? = nil) -> [LaunchCheck.ID: LaunchCheck] {
            var i = LaunchCheckInput(); i.monitors = statuses.enumerated().map { MonitorLite(name: $0.offset == 0 ? "FCM sends" : "Monitor \($0.offset)", status: $0.element, tags: []) }; i.monitorTotal = total
            return Dictionary(uniqueKeysWithValues: LaunchChecks.make(i, c).map { ($0.id, $0) })
        }
        XCTAssertEqual(make(["OK", "OK", "No Data"])[.monitors]?.value, "2 of 3 monitors are fine, 1 has no data")
        XCTAssertEqual(make(["OK", "OK"])[.monitors]?.value, "All 2 monitors are fine")
        XCTAssertEqual(make(["OK", "OK"], total: 9)[.monitors]?.value, "2 of 9 monitors are fine, 7 not read")
        XCTAssertEqual(make(["OK", "Alert", "No Data"])[.monitors]?.value, "1 alert in 3 monitors, 1 has no data: Monitor 1")
        XCTAssertEqual(make(["No Data", "No Data"])[.monitors]?.hue, .grey)
        XCTAssertEqual(make(["No Data", "OK"])[.push]?.hue, .grey)
        XCTAssertEqual(make(["OK", "OK"])[.push]?.value, "Sending works. Delivery is not measured")
    }

    /// The pages' colours are the alert rows' colours wherever the 15 minutes do not decide.
    func testTheChecksAndTheRowsJudgeAlike() {
        for (cold, tti) in [(1.0, 1.0), (1.6, 1), (3.1, 1), (1, 3.1), (1, 6.1), (1.5, 3), (3, 6)] {
            for (errors, last) in [(0, 40), (1, 25), (2, 10)] {
                let r = NewAppReading(observeUsers: 100, observeEvents: 900, errorUsers: errors, coldP90: cold, ttiP90: tti, posthogEvents: 50, funnel: [50, last])
                var i = LaunchCheckInput(); i.app = r; i.people = r
                let by = Dictionary(uniqueKeysWithValues: LaunchChecks.make(i, c).map { ($0.id, $0.hue) })
                XCTAssertEqual(min(by[.appStart]!, by[.appReady]!), LaunchRules.newSpeed(r, c).hue)
                XCTAssertEqual(by[.appErrors], LaunchRules.newStability(r, c).hue)
                XCTAssertEqual(by[.signIn], LaunchRules.funnel(r, c).hue)
            }
        }
        for r in [reading(1000), reading(1000, errors: 0.6), reading(1000, errors: 3), reading(1000, p95: 0.4), reading(1000, week: 4000), reading(1000, week: 10_000)] {
            XCTAssertEqual(LaunchCheck.worst(Array(server(r, nil).values)), LaunchRules.api(r, c).hue)
        }
    }

    func testReleaseSaysWhatProductionHas() {
        let row = LaunchRow(id: .release, hue: .warn, value: "", rule: "", headline: "", source: .eas)
        func value(_ hue: LHue, _ title: String) -> String? { var i = LaunchCheckInput(); var r = row; r.hue = hue; i.release = (r, title); return LaunchChecks.make(i, c).first { $0.id == .release }?.value }
        XCTAssertEqual(value(.ok, "1.2.0 is built and sent to both stores."), "1.2.0 is built and sent to both stores")
        XCTAssertEqual(value(.warn, "1.3.0 is built, not sent to Google Play yet."), "1.3.0 is built, not sent to Google Play yet")
        XCTAssertTrue(value(.warn, "1.2.0 is built and sent to both stores.")!.contains("is not found in it"))
        var none = LaunchCheckInput(); none.hasRelease = false
        XCTAssertEqual(LaunchChecks.make(none, c).count, 9)
    }

    // MARK: The verdict

    private func check(_ id: LaunchCheck.ID, _ hue: LHue, gap: LaunchGap? = nil) -> LaunchCheck { LaunchCheck(id: id, hue: hue, value: "", limit: "", gap: gap) }
    private func all(_ odd: [LaunchCheck.ID: LHue]) -> [LaunchCheck] { LaunchCheck.ID.allCases.map { check($0, odd[$0] ?? .ok, gap: odd[$0] == .grey ? .failed("x") : nil) } }

    func testVerdict() {
        XCTAssertEqual(LaunchCheckVerdict.make(all([:])).title, "All 10 checks are fine.")
        XCTAssertEqual(LaunchCheckVerdict.make(all([:])).detail, "Nothing to do.")
        XCTAssertNil(LaunchCheckVerdict.make(all([:])).first)
        let bad = LaunchCheckVerdict.make(all([.signIn: .bad]))
        XCTAssertEqual(bad.title + " " + bad.detail, "Sign-in has a problem. The other 9 checks are fine.")
        XCTAssertEqual(bad.first?.id, .signIn)
        XCTAssertEqual(LaunchCheckVerdict.make(all([.release: .warn, .slowest: .warn])).title, "Release and slowest 5% need a look.")
        XCTAssertEqual(LaunchCheckVerdict.make(all([.errors: .bad])).title, "Server errors have a problem.")
        let grey = LaunchCheckVerdict.make(all([.appErrors: .grey, .appStart: .grey, .appReady: .grey, .signIn: .grey]))
        XCTAssertEqual(grey.title, "No problem found, but 4 of 10 checks are not read.")
        XCTAssertEqual(grey.detail, "The other 6 checks are fine.")
        XCTAssertEqual(LaunchCheckVerdict.make([]).title, "Reading the checks.")
    }

    func testTheVerdictNeverContradictsItself() {
        // One check is wrong while two were not read: they are not among the fine ones.
        let v = LaunchCheckVerdict.make(all([.appStart: .bad, .appErrors: .grey, .signIn: .grey, .release: .warn]))
        XCTAssertEqual(v.title + " " + v.detail, "App start has a problem. 6 are fine, 1 needs a look, 2 are not read.")
        XCTAssertEqual(Set(LaunchCheck.ID.allCases.map(\.name)).count, LaunchCheck.ID.allCases.count)
        for hue in LHue.allCases { let v = LaunchCheckVerdict.make(all([.release: hue])); XCTAssertFalse((v.title + v.detail).lowercased().contains("launch")) }
    }

    func testAChangeIsAFactNotACause() {
        func detail(_ id: LaunchCheck.ID, _ changes: [LaunchChange], since: Double = 1) -> String { LaunchCheckVerdict.make(all([id: .bad]), changes: changes, since: since) { $0 > 0 ? "2:10 PM" : "" }.detail }
        let flag = LaunchChange(id: "flag-a", kind: .flag, hue: .warn, text: "The flag new-sign-in was turned on"), build = LaunchChange(id: "build-b", kind: .build, hue: .ok, text: "New iPhone build: 1.2.0 (48)")
        XCTAssertEqual(detail(.signIn, [flag, build]), "The flag new-sign-in was turned on after 2:10 PM. The other 9 checks are fine.")
        XCTAssertEqual(detail(.signIn, [flag, flag, flag]), "3 flags changed after 2:10 PM. The other 9 checks are fine.")
        XCTAssertEqual(detail(.appStart, [build]), "A new app build came after 2:10 PM. The other 9 checks are fine.")
        // What cannot bear on it is not named.
        XCTAssertEqual(detail(.errors, [build]), "The other 9 checks are fine.")
        XCTAssertEqual(detail(.release, [flag]), "The other 9 checks are fine.")
        XCTAssertEqual(detail(.signIn, [flag], since: 0), "The other 9 checks are fine.")
        XCTAssertFalse(LaunchCheckVerdict.make(all([:]), changes: [flag], since: 1) { _ in "2:10 PM" }.detail.contains("flag"))
    }
}
