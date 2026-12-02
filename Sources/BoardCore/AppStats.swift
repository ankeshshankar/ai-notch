import Foundation

// The App tab's pure parts: the PostHog queries, reading their answers, and the rules that turn
// counts into rows (latest version, lumped tail, pickup curve, health and speed verdicts).
// Old app = events sent by the posthog-flutter SDK; new app = events sent by posthog-react-native.

public enum AppQueries {
    private static let apps = "properties.$lib IN ('posthog-flutter','posthog-react-native')"
    private static let noise = "event NOT IN ('$feature_flag_called','$groupidentify','$set','$identify')"
    private static let os = "if(properties.$os = 'Android', 'Android', 'iOS')"

    /// Daily, weekly and monthly active users per app, plus last month's total for the trend.
    public static let active = """
    SELECT uniqIf(person_id, timestamp > now() - INTERVAL 1 DAY AND NOT isnew) d_old, uniqIf(person_id, timestamp > now() - INTERVAL 1 DAY AND isnew) d_new, \
    uniqIf(person_id, timestamp > now() - INTERVAL 7 DAY AND NOT isnew) w_old, uniqIf(person_id, timestamp > now() - INTERVAL 7 DAY AND isnew) w_new, \
    uniqIf(person_id, timestamp > now() - INTERVAL 30 DAY AND NOT isnew) m_old, uniqIf(person_id, timestamp > now() - INTERVAL 30 DAY AND isnew) m_new, \
    uniqIf(person_id, timestamp > now() - INTERVAL 30 DAY) m_all, uniqIf(person_id, timestamp <= now() - INTERVAL 30 DAY) m_prev \
    FROM (SELECT person_id, timestamp, properties.$lib = 'posthog-react-native' AS isnew FROM events WHERE timestamp > now() - INTERVAL 60 DAY AND \(apps) AND \(noise))
    """

    public static func daily(days: Int) -> String {
        """
        SELECT toString(toDate(timestamp)) d, uniqIf(person_id, NOT isnew) old, uniqIf(person_id, isnew) new \
        FROM (SELECT person_id, timestamp, properties.$lib = 'posthog-react-native' AS isnew FROM events WHERE timestamp > now() - INTERVAL \(days) DAY AND \(apps) AND \(noise)) \
        GROUP BY d ORDER BY d
        """
    }

    /// Users per platform and version, with the users who reported a fatal crash (app_crash, severity critical)
    /// and the users who reported any non-fatal app error.
    public static func builds(days: Int) -> String {
        """
        SELECT \(os) AS os, properties.$app_version AS v, properties.$lib = 'posthog-react-native' AS isnew, uniq(person_id) users, \
        uniqIf(person_id, event = 'app_crash' AND properties.severity = 'critical') crash_users, \
        countIf(event = 'app_crash' AND properties.severity = 'critical') crashes, \
        uniqIf(person_id, event = 'app_crash' AND properties.severity != 'critical') error_users \
        FROM events WHERE timestamp > now() - INTERVAL \(days) DAY AND \(apps) AND \(noise) \
        GROUP BY os, v, isnew HAVING v != '' ORDER BY users DESC LIMIT 200
        """
    }

    /// Users per day, platform and version over the last 30 days; the share on one version is computed from it.
    public static let pickupByVersion = """
    SELECT toString(toDate(timestamp)) d, \(os) AS os, properties.$app_version AS v, uniq(person_id) users \
    FROM events WHERE timestamp > now() - INTERVAL 30 DAY AND properties.$lib = 'posthog-flutter' AND \(noise) GROUP BY d, os, v HAVING v != ''
    """
    public static let pickupTotals = """
    SELECT toString(toDate(timestamp)) d, \(os) os, uniq(person_id) users \
    FROM events WHERE timestamp > now() - INTERVAL 30 DAY AND properties.$lib = 'posthog-flutter' AND \(noise) GROUP BY d, os
    """

    /// A named action: the event(s) that mean one has happened, counted per day and per app.
    public struct Flow: Equatable, Sendable { public let label: String; public let events: [String]
        public init(label: String, events: [String]) { self.label = label; self.events = events } }

    /// The query for the actions in builds.json `app.flows`; nil when there are none (an empty list is not valid HogQL).
    public static func flowCounts(days: Int, flows: [Flow]) -> String? {
        guard !flows.isEmpty else { return nil }
        let names = flows.flatMap(\.events).map { "'\($0)'" }.joined(separator: ",")
        return """
        SELECT event, uniq(person_id) users, count() c FROM events WHERE timestamp > now() - INTERVAL \(days) DAY AND event IN (\(names)) GROUP BY event
        """
    }

    /// The lifecycle query (new / returning / resurrecting / dormant), as the query API takes it.
    public static func lifecycleBody(days: Int) -> [String: Any] {
        ["query": ["kind": "LifecycleQuery", "interval": "day", "dateRange": ["date_from": "-\(days)d"],
                   "series": [["kind": "EventsNode", "event": "Application Opened", "name": "Application Opened"]]]]
    }

    public static func hogQLBody(_ sql: String) -> [String: Any] {
        ["query": ["kind": "HogQLQuery", "query": sql]]
    }
}

public struct AppActive: Equatable, Sendable {
    public var dailyOld = 0, dailyNew = 0, weeklyOld = 0, weeklyNew = 0, monthlyOld = 0, monthlyNew = 0, monthly = 0, previousMonthly = 0
    public init() {}
    public var daily: Int { dailyOld + dailyNew }
    public var weekly: Int { weeklyOld + weeklyNew }
    /// DAU / MAU, in percent (stickiness: how often a monthly user comes back).
    public var comeBack: Double? { monthly > 0 ? Double(daily) / Double(monthly) * 100 : nil }
    /// This month against last month, in percent; nil when there is no last month to compare to.
    public var monthlyTrend: Double? { previousMonthly > 0 ? (Double(monthly) - Double(previousMonthly)) / Double(previousMonthly) * 100 : nil }
}

public struct DailyActive: Equatable, Sendable {
    public let day: String; public let old: Int; public let new: Int
    public init(day: String, old: Int, new: Int) { self.day = day; self.old = old; self.new = new }
}

public struct Lifecycle: Equatable, Sendable {
    public var new = 0.0, returning = 0.0, resurrected = 0.0, goneQuiet = 0.0
    public init(new: Double = 0, returning: Double = 0, resurrected: Double = 0, goneQuiet: Double = 0) {
        self.new = new; self.returning = returning; self.resurrected = resurrected; self.goneQuiet = goneQuiet }
}

public struct VersionUsage: Equatable, Sendable {
    public let platform: String, version: String
    public let isNew: Bool
    public let users: Int, crashUsers: Int, crashes: Int, errorUsers: Int
    public init(platform: String, version: String, isNew: Bool, users: Int, crashUsers: Int = 0, crashes: Int = 0, errorUsers: Int = 0) {
        self.platform = platform; self.version = version; self.isNew = isNew; self.users = users
        self.crashUsers = crashUsers; self.crashes = crashes; self.errorUsers = errorUsers }
    /// Crash-free users in percent: the users with no fatal crash report.
    public var crashFree: Double { users > 0 ? (1 - Double(crashUsers) / Double(users)) * 100 : 100 }
}

public struct AppBuildRow: Equatable, Sendable {
    public enum Tag: Equatable, Sendable { case latest, old, none }
    public let label: String, users: Int, share: Double, tag: Tag
    public init(label: String, users: Int, share: Double, tag: Tag) { self.label = label; self.users = users; self.share = share; self.tag = tag }
}
public struct AppBuildSection: Equatable, Sendable {
    public let title: String, rows: [AppBuildRow]
    public init(title: String, rows: [AppBuildRow]) { self.title = title; self.rows = rows }
}

public struct PickupLine: Equatable, Sendable {
    public let platform: String, version: String
    /// Share (0...1) of the platform's users on `version`, one point per day since it first appeared.
    public let points: [Double]
    public init(platform: String, version: String, points: [Double]) { self.platform = platform; self.version = version; self.points = points }
}

public struct SpeedRow: Equatable, Sendable {
    public enum Verdict: String, Sendable { case good = "Good", slowTail = "Slow tail", slow = "Slow", unknown = "" }
    public let metric: String, p50: Double, p90: Double, count: Int, verdict: Verdict
    public init(metric: String, p50: Double, p90: Double, count: Int, verdict: Verdict) {
        self.metric = metric; self.p50 = p50; self.p90 = p90; self.count = count; self.verdict = verdict }
}
public struct RouteSpeed: Equatable, Sendable {
    public let route: String, p90: Double
    public init(route: String, p90: Double) { self.route = route; self.p90 = p90 }
}

public struct FlowCount: Equatable, Sendable {
    public let label: String, users: Int, count: Int
    public init(label: String, users: Int, count: Int) { self.label = label; self.users = users; self.count = count }
}

public enum AppStats {
    // MARK: reading answers

    /// The `results` rows of a HogQL answer, or nil when the body is not one.
    public static func rows(_ data: Data) -> [[Any]]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let rows = object["results"] as? [[Any]] else { return nil }
        return rows
    }
    public static func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? Int(value as? String ?? "") ?? 0 }
    public static func dbl(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? Double(value as? String ?? "") ?? 0 }

    public static func active(_ data: Data) -> AppActive? {
        guard let row = rows(data)?.first, row.count >= 8 else { return nil }
        var a = AppActive()
        a.dailyOld = int(row[0]); a.dailyNew = int(row[1]); a.weeklyOld = int(row[2]); a.weeklyNew = int(row[3])
        a.monthlyOld = int(row[4]); a.monthlyNew = int(row[5]); a.monthly = int(row[6]); a.previousMonthly = int(row[7])
        return a
    }

    public static func daily(_ data: Data) -> [DailyActive]? {
        guard let rows = rows(data) else { return nil }
        return rows.compactMap { row in
            guard row.count >= 3, let day = row[0] as? String else { return nil }
            return DailyActive(day: day, old: int(row[1]), new: int(row[2]))
        }
    }

    public static func versions(_ data: Data) -> [VersionUsage]? {
        guard let rows = rows(data) else { return nil }
        return rows.compactMap { row in
            guard row.count >= 7, let os = row[0] as? String, let v = row[1] as? String else { return nil }
            let isNew = (row[2] as? NSNumber)?.boolValue ?? (int(row[2]) == 1)
            return VersionUsage(platform: os, version: v, isNew: isNew, users: int(row[3]), crashUsers: int(row[4]), crashes: int(row[5]), errorUsers: int(row[6]))
        }
    }

    /// New / returning / resurrecting / dormant, as the average per day over the range.
    public static func lifecycle(_ data: Data) -> Lifecycle? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let results = object["results"] as? [[String: Any]] else { return nil }
        var l = Lifecycle()
        for series in results {
            guard let status = series["status"] as? String, let values = series["data"] as? [Any], !values.isEmpty else { continue }
            let avg = abs(values.map { dbl($0) }.reduce(0, +)) / Double(values.count)
            switch status {
            case "new": l.new = avg
            case "returning": l.returning = avg
            case "resurrecting": l.resurrected = avg
            case "dormant": l.goneQuiet = avg
            default: break
            }
        }
        return l
    }

    public static func flows(_ data: Data, configured flows: [AppQueries.Flow]) -> [FlowCount]? {
        guard let rows = rows(data) else { return nil }
        var byEvent: [String: (Int, Int)] = [:]
        for row in rows where row.count >= 3 { if let e = row[0] as? String { byEvent[e] = (int(row[1]), int(row[2])) } }
        return flows.map { flow in
            let hits = flow.events.compactMap { byEvent[$0] }
            return FlowCount(label: flow.label, users: hits.map(\.0).reduce(0, +), count: hits.map(\.1).reduce(0, +))
        }
    }

    // MARK: versions

    /// "1.0.52" -> [1, 0, 52]; a part that is not a number counts as 0.
    public static func parts(_ version: String) -> [Int] {
        version.split(whereSeparator: { $0 == "." || $0 == "+" || $0 == "-" }).map { Int($0) ?? 0 }
    }
    public static func newer(_ a: String, than b: String) -> Bool {
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// The newest version of an app on a platform that real people use (at least `minUsers`, so one test device
    /// on a build does not make it "latest").
    public static func latest(_ usage: [VersionUsage], platform: String, isNew: Bool, minUsers: Int = 5) -> String? {
        let own = usage.filter { $0.platform == platform && $0.isNew == isNew && $0.users >= minUsers }
        return own.map(\.version).reduce(nil as String?) { best, v in best.map { newer(v, than: $0) ? v : $0 } ?? v }
    }

    /// Users on the latest version in percent of the platform's users in that app.
    public static func onLatest(_ usage: [VersionUsage], platform: String, isNew: Bool = false) -> Double? {
        guard let latest = latest(usage, platform: platform, isNew: isNew) else { return nil }
        let own = usage.filter { $0.platform == platform && $0.isNew == isNew }
        let total = own.map(\.users).reduce(0, +)
        guard total > 0 else { return nil }
        return Double(own.filter { $0.version == latest }.map(\.users).reduce(0, +)) / Double(total) * 100
    }

    /// Rows per platform and app: the newest `keep` versions each, the rest lumped into one "old" row.
    public static func buildSections(_ usage: [VersionUsage], keep: Int = 2) -> [AppBuildSection] {
        var sections: [AppBuildSection] = []
        for (title, platform, isNew) in [("iOS · old app", "iOS", false), ("Android · old app", "Android", false),
                                         ("iOS · new app", "iOS", true), ("Android · new app", "Android", true)] {
            let own = usage.filter { $0.platform == platform && $0.isNew == isNew && $0.users > 0 }
                .sorted { newer($0.version, than: $1.version) }
            guard !own.isEmpty else { continue }
            let total = Double(own.map(\.users).reduce(0, +))
            let latest = latest(usage, platform: platform, isNew: isNew)
            let shown = Array(own.prefix(keep)), rest = Array(own.dropFirst(keep))
            var rows = shown.map { AppBuildRow(label: $0.version, users: $0.users, share: Double($0.users) / total, tag: $0.version == latest ? .latest : .none) }
            if !rest.isEmpty {
                let users = rest.map(\.users).reduce(0, +)
                let label = rest.count == 1 ? rest[0].version : "\(rest.last!.version)–\(rest.first!.version)"
                rows.append(AppBuildRow(label: label, users: users, share: Double(users) / total, tag: .old))
            }
            sections.append(AppBuildSection(title: title, rows: rows))
        }
        return sections
    }

    // MARK: pickup

    /// The share of a platform's users on its newest version, by day since that version first appeared.
    public static func pickup(perVersion: [(day: String, platform: String, version: String, users: Int)],
                              totals: [(day: String, platform: String, users: Int)], latest: [String: String]) -> [PickupLine] {
        var lines: [PickupLine] = []
        for platform in latest.keys.sorted() {
            guard let version = latest[platform] else { continue }
            let days = perVersion.filter { $0.platform == platform && $0.version == version }.sorted { $0.day < $1.day }
            guard let first = days.first?.day else { continue }
            let total = Dictionary(uniqueKeysWithValues: totals.filter { $0.platform == platform }.map { ($0.day, $0.users) })
            let points = totals.filter { $0.platform == platform && $0.day >= first }.map(\.day).sorted().map { day -> Double in
                let on = days.first { $0.day == day }?.users ?? 0
                let all = total[day] ?? 0
                return all > 0 ? Double(on) / Double(all) : 0
            }
            lines.append(PickupLine(platform: platform, version: version, points: points))
        }
        return lines
    }

    // MARK: verdicts

    public enum Health: String, Sendable { case ok = "OK", watch = "Watch", bad = "Bad", fewUsers = "" }
    /// OK from 99 % crash-free, Watch from 98 %, otherwise Bad; a version with under 20 users gets no verdict.
    public static func health(crashFree: Double, users: Int) -> Health {
        if users < 20 { return .fewUsers }
        return crashFree >= 99 ? .ok : crashFree >= 98 ? .watch : .bad
    }

    /// Good when p90 is within the limit; a slow tail when only p90 is over; Slow when the median is over.
    public static func speed(p50: Double, p90: Double, limit: Double) -> SpeedRow.Verdict {
        p50 > limit ? .slow : p90 > limit ? .slowTail : .good
    }

    // MARK: EAS observe (eas-cli observe:metrics-summary / observe:routes --json)

    static let speedMetrics: [(key: String, label: String, limit: Double)] = [
        ("expo.app_startup.cold_launch_time", "Cold launch", 2), ("expo.app_startup.warm_launch_time", "Warm launch", 2),
        ("expo.app_startup.tti", "Time to interactive", 3), ("expo.app_startup.ttr", "Time to render", 2),
        ("expo.app_startup.bundle_load_time", "Bundle load", 2),
    ]

    /// One row per metric, combining the platforms by event count.
    public static func speedRows(_ data: Data) -> [SpeedRow]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let versions = object["versions"] as? [[String: Any]] else { return nil }
        var out: [SpeedRow] = []
        for metric in speedMetrics {
            var count = 0, p50 = 0.0, p90 = 0.0
            for version in versions {
                guard let m = (version["metrics"] as? [String: Any])?[metric.key] as? [String: Any] else { continue }
                let n = int(m["eventCount"]); guard n > 0 else { continue }
                count += n; p50 += dbl(m["median"]) * Double(n); p90 += dbl(m["p90"]) * Double(n)
            }
            guard count > 0 else { continue }
            let a = p50 / Double(count), b = p90 / Double(count)
            out.append(SpeedRow(metric: metric.label, p50: a, p90: b, count: count, verdict: speed(p50: a, p90: b, limit: metric.limit)))
        }
        return out
    }

    /// The slowest routes by cold render time (p90), the worst platform's value for each.
    public static func slowestRoutes(_ data: Data, limit: Int = 3) -> [RouteSpeed]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let routes = object["routes"] as? [[String: Any]] else { return nil }
        var worst: [String: Double] = [:]
        for route in routes {
            guard let name = route["routeName"] as? String, let m = (route["metrics"] as? [String: Any]) else { continue }
            for key in ["expo.navigation.cold_ttr", "expo.navigation.tti"] {
                guard let entry = m[key] as? [String: Any], int(entry["count"]) >= 3, let p90 = entry["p90"] as? NSNumber else { continue }
                worst[name] = max(worst[name] ?? 0, p90.doubleValue)
            }
        }
        return worst.sorted { $0.value > $1.value }.prefix(limit).map { RouteSpeed(route: $0.key, p90: $0.value) }
    }
}
