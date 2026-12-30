import BoardCore
import DashCore
import Foundation

/// Made-up answers for the Production page's pictures and checks. They go through the page's own `make`.
@MainActor
enum ProductionFixture {
    static let names = ["healthy", "alert", "look", "missing", "reading", "failed", "empty", "many", "quiet", "live", "sudden"]
    /// What launch.json names today; the picture's four steps are `events`.
    static let liveEvents = ["onboarding_phone_submitted", "onboarding_code_submitted", "session_validation_completed"]
    static let events = ["onboarding_opened", "onboarding_phone_submitted", "onboarding_code_submitted", "session_validation_completed"]
    static let errorQueries = ["sum:trace.http.request.hits.by_http_status{service:api,env:production,http.status_class:5xx}.as_count()",
                               "sum:trace.http.request.hits.by_http_status{service:api,env:production}.as_count()"]
    static let errorMonitor = "sum(last_15m):100 * sum:trace.http.request.hits.by_http_status{env:production,service:api,http.status_class:5xx}.as_count() / sum:trace.http.request.hits.by_http_status{service:api,env:production}.as_count() > 0.8"
    /// 3:40 PM today, so a picture is the same at any hour.
    static var clock: Double { Calendar.current.date(bySettingHour: 15, minute: 40, second: 0, of: Date())!.timeIntervalSince1970 }

    /// The server's checks from made-up readings, by the shared rules.
    static func server(_ r: APIReading?, sudden: APIReading? = nil, gap: LaunchGap? = nil) -> [LaunchCheck] {
        LaunchConfig.sampleForReleases.map { LaunchChecks.server(r, sudden: sudden, gap: gap, $0) } ?? []
    }
    static func hour(errors: Double, ms: Double) -> APIReading { APIReading(hits: 20_000, hits5xx: 200 * errors, p95Seconds: ms / 1000, baselineHits: 20_400) }

    static func state(_ name: String, range: DashRange = .day, query: String = "") -> ProductionState { .make(input(name, range: range, query: query)) }

    static func input(_ name: String, range: DashRange = .day, query: String = "") -> ProductionState.Input {
        let now = clock, prod = range.prodRange
        var i = ProductionState.Input()
        i.range = range; i.pageRange = prod; i.query = query; i.now = now
        i.limits = LaunchConfig.sampleForReleases
        i.server = server(nil, gap: name == "missing" ? .setup : name == "failed" ? .failed("The network is off") : .reading)
        if name == "missing" { i.snapshot.access = .noKeys; i.grey = "Datadog is not connected. Its keys are added in Setup."; i.app.posthog = .needsKey; i.signIn = ProductionSignIn(events: events, people: nil, source: .failed(reason: "PostHog needs a sign-in", lastGood: nil)); return i }
        i.snapshot.access = .ok; i.snapshot.site = "us3"
        if name == "reading" { i.signIn = ProductionSignIn(events: events, people: nil, source: .reading); return i }

        // Monitors: a service each, 52 in all.
        let services: [(String, Int)] = name == "many"
            ? (1...26).map { ($0 % 2 == 0 ? "a-service-with-a-rather-long-name-number-\($0)-and-no-spaces" : "Service with a rather long name number \($0)", 3 + $0 % 5) }
            : name == "empty" ? [] : [("servers", 8), ("sign-in", 8), ("payments", 9), ("visitors", 7), ("parcels", 6), ("bookings", 8), ("notifications", 6)]
        var id: Int64 = 100
        for (service, n) in services {
            for k in 0..<n { i.snapshot.allMonitors.append(ProdMonitor(id: id, name: "\(ProductionState.sentence(service)) check \(k + 1)", status: "OK", tags: ["service:\(service)", "env:production"], query: "avg(last_5m):avg:some.metric{service:\(service)} > \(k + 2)")); id += 1 }
        }
        if !i.snapshot.allMonitors.isEmpty { i.snapshot.allMonitors[0].name = "Too many server errors"; i.snapshot.allMonitors[0].query = errorMonitor }
        i.snapshot.monitorTotal = i.snapshot.allMonitors.count
        i.snapshot.monitorsAt = now - 20
        if name != "failed" { i.server = server(hour(errors: 0.1, ms: 180)) }

        // The bars.
        i.queries = ["5xx": errorQueries]
        let count = Int(prod.seconds * 1000 / Double(prod.intervalMs))
        var bars = (0..<count).map { k in [0.1, 0.1, 0.2, 0.1, 0.1, 0, 0, 0.1, 0, 0.1, 0.1, 0.2, 0.1, 0.3, 0.2, 0.1, 0.1, 0.2, 0.1, 0.1, 0.2, 0.1, 0.1, 0.1][k * 24 / count] + (k % 2 == 0 ? 0 : 0.02) }
        i.page.range = prod; i.page.seriesAt = now - 20; i.page.remoteAt = now - 40

        // What happened.
        func entry(_ kind: ProdTimelineEntry.Kind, _ ago: Double, _ title: String, _ key: String) { i.timeline.append(ProdTimelineEntry(kind: kind, at: now - ago, title: title, detail: nil, key: key)) }
        if name != "empty" {
            entry(.deploy, 2160, "backend 1.2.0", "d:api:1.2.0")
            entry(.alert, 3 * 3600, "Slow parcel list", "m:130"); entry(.recovered, 3 * 3600 - 360, "Slow parcel list", "m:130")
            entry(.warn, 6 * 3600, "Sign-in codes late", "m:101"); entry(.recovered, 6 * 3600 - 840, "Sign-in codes late", "m:101")
            entry(.incidentOpened, 11 * 3600, "Payment service down", "i:77"); entry(.incidentResolved, 11 * 3600 - 180, "Payment service down", "i:77")
            if range != .day {
                entry(.alert, 4 * 86_400, "Door opening slow", "m:120"); entry(.recovered, 4 * 86_400 - 4000, "Door opening slow", "m:120")
                entry(.deploy, 3 * 86_400, "backend 1.1.9", "d:api:1.1.9")
            }
        }
        // The app.
        var active = AppActive(); active.daily = 3860; active.weekly = 6120; active.monthly = 8450; active.previousMonthly = 7900
        i.app.active = active; i.app.updatedAt = now - 100; i.app.posthog = .ok; i.app.observe = .ok; i.app.newAppCrashPercent = 0.2
        i.app.versions = [VersionUsage(platform: "iOS", version: "1.2.0", users: 1510, crashUsers: 3), VersionUsage(platform: "Android", version: "1.2.0", users: 1230, crashUsers: 4),
                          VersionUsage(platform: "iOS", version: "1.1.0", users: 400, crashUsers: 2), VersionUsage(platform: "Android", version: "1.1.0", users: 527),
                          VersionUsage(platform: "Android", version: "1.0.2", users: 193, crashUsers: 5)]
        i.app.routes = [RouteSpeed(route: "/community/post", p90: 2.4), RouteSpeed(route: "/visitors", p90: 1.6), RouteSpeed(route: "/", p90: 1.1)]
        i.app.daily = (0..<7).map { d in DailyActive(day: UsageScanner.day(of: now - Double(6 - d) * 86_400), users: 3400 + d * 77) }
        i.signIn = ProductionSignIn(events: events, people: [1240, 1178, 1104, 1091], source: .fresh)

        switch name {
        case "alert":
            i.snapshot.allMonitors[0].status = "Alert"; i.snapshot.allMonitors[0].triggeredAt = now - 540
            i.server = server(hour(errors: 1.1, ms: 240))
            bars[count - 1] = 1.4; bars[count - 2] = 0.9
            entry(.alert, 540, "Too many server errors", "m:100")
        case "sudden":          // the hour still hides it
            i.server = server(hour(errors: 0.8, ms: 210), sudden: APIReading(hits: 5000, hits5xx: 155, p95Seconds: 0.22, baselineHits: nil))
            bars[count - 1] = 3.1
        case "look", "quiet":
            i.snapshot.allMonitors[9].status = "Warn"; i.snapshot.allMonitors[9].triggeredAt = now - 1500
            i.snapshot.allMonitors[20].status = "No Data"
            i.snapshot.watchdog = [WatchdogStory(id: "w1", title: "Parcel list is slower than usual on two servers", service: "parcels", at: now - 900)]
            let before = VersionStats(hits: 5000, errors: 5, p95: 0.2, minutes: 30), after = VersionStats(hits: 5000, errors: 90, p95: 0.3, minutes: 30)
            i.snapshot.deploys = [DeployReport(service: "payments", at: now - 60, version: "1.2.0", previous: "1.1.9", changedAt: now - 1800, verdict: .make(version: "1.2.0", previous: "1.1.9", new: after, old: before))]
            if name == "quiet" { i.snoozedUntil = now + 2700 }
        case "failed":
            i.snapshot.monitorsAt = now - 2400; i.snapshot.problem = SourceStatus(text: "The network is off", help: "")
            i.page.notes = ["series": "Datadog did not answer in time.", "alerts": "Datadog did not answer in time."]; i.page.seriesAt = now - 2400; i.page.remoteAt = now - 2400
            i.app.posthog = .failed("PostHog did not answer in time."); i.app.updatedAt = now - 9000
            i.signIn = ProductionSignIn(events: events, people: [1240, 1178, 1104, 1091], source: .failed(reason: "PostHog did not answer in time.", lastGood: now - 2400))
            bars.removeSubrange(4..<9)
        case "empty":
            i.app.versions = []; i.app.routes = []; i.app.active = AppActive(); i.app.daily = []
            i.signIn = ProductionSignIn(events: events, people: [0, 0, 0, 0], source: .fresh); i.queries = [:]
            bars = bars.map { _ in 0 }
        case "many":
            for k in stride(from: 0, to: i.snapshot.allMonitors.count, by: 9) { i.snapshot.allMonitors[k].status = k % 2 == 0 ? "Alert" : "Warn"; i.snapshot.allMonitors[k].triggeredAt = now - Double(k + 1) * 60 }
            i.snapshot.monitorTotal = i.snapshot.allMonitors.count + 40
            for k in 0..<45 { entry(.alert, Double(k + 1) * 1700, "Door controller number \(k) is not answering its health check", "m:\(900 + k)"); entry(.recovered, Double(k + 1) * 1700 - 300, "Door controller", "m:\(900 + k)") }
            i.app.versions += (0..<20).map { VersionUsage(platform: "Android", version: "0.9.\($0)", users: 3) }
        case "live": i.signIn = ProductionSignIn(events: liveEvents, people: [1178, 1104, 1091], source: .fresh)
        default: break
        }
        i.page.series = [ProdSeries(label: "5xx", unit: "%", amber: 2, values: bars)]
        i.timeline.sort { $0.at > $1.at }
        return i
    }
}
