import Foundation

// The Production page's figures about the app itself, the pure parts: the PostHog queries, reading their
// answers, and which version is the latest.
// The app = events sent by the posthog-react-native SDK; nothing from the old posthog-flutter app is read.

public enum AppQueries {
    private static let apps = "properties.$lib = 'posthog-react-native'"
    private static let noise = "event NOT IN ('$feature_flag_called','$groupidentify','$set','$identify')"
    private static let os = "if(properties.$os = 'Android', 'Android', 'iOS')"

    /// Daily, weekly and monthly active users, plus last month's total for the trend.
    public static let active = """
    SELECT uniqIf(person_id, timestamp > now() - INTERVAL 1 DAY) d, uniqIf(person_id, timestamp > now() - INTERVAL 7 DAY) w, \
    uniqIf(person_id, timestamp > now() - INTERVAL 30 DAY) m, uniqIf(person_id, timestamp <= now() - INTERVAL 30 DAY) m_prev \
    FROM (SELECT person_id, timestamp FROM events WHERE timestamp > now() - INTERVAL 60 DAY AND \(apps) AND \(noise))
    """

    public static func daily(days: Int) -> String {
        """
        SELECT toString(toDate(timestamp)) d, uniq(person_id) users \
        FROM events WHERE timestamp > now() - INTERVAL \(days) DAY AND \(apps) AND \(noise) \
        GROUP BY d ORDER BY d
        """
    }

    /// Users per platform and version, with the users who reported a fatal crash (app_crash, severity critical)
    /// and the users who reported any non-fatal app error.
    public static func builds(days: Int) -> String {
        """
        SELECT \(os) AS os, properties.$app_version AS v, uniq(person_id) users, \
        uniqIf(person_id, event = 'app_crash' AND properties.severity = 'critical') crash_users, \
        countIf(event = 'app_crash' AND properties.severity = 'critical') crashes, \
        uniqIf(person_id, event = 'app_crash' AND properties.severity != 'critical') error_users \
        FROM events WHERE timestamp > now() - INTERVAL \(days) DAY AND \(apps) AND \(noise) \
        GROUP BY os, v HAVING v != '' ORDER BY users DESC LIMIT 200
        """
    }

    public static func hogQLBody(_ sql: String) -> [String: Any] {
        ["query": ["kind": "HogQLQuery", "query": sql]]
    }
}

public struct AppActive: Equatable, Sendable {
    public var daily = 0, weekly = 0, monthly = 0, previousMonthly = 0
    public init() {}
    /// DAU / MAU, in percent (stickiness: how often a monthly user comes back).
    public var comeBack: Double? { monthly > 0 ? Double(daily) / Double(monthly) * 100 : nil }
}

public struct DailyActive: Equatable, Sendable {
    public let day: String; public let users: Int
    public init(day: String, users: Int) { self.day = day; self.users = users }
}

public struct VersionUsage: Equatable, Sendable {
    public let platform: String, version: String
    public let users: Int, crashUsers: Int, crashes: Int, errorUsers: Int
    public init(platform: String, version: String, users: Int, crashUsers: Int = 0, crashes: Int = 0, errorUsers: Int = 0) {
        self.platform = platform; self.version = version; self.users = users
        self.crashUsers = crashUsers; self.crashes = crashes; self.errorUsers = errorUsers }
    /// Crash-free users in percent: the users with no fatal crash report.
    public var crashFree: Double { users > 0 ? (1 - Double(crashUsers) / Double(users)) * 100 : 100 }
}

public struct RouteSpeed: Equatable, Sendable {
    public let route: String, p90: Double
    public init(route: String, p90: Double) { self.route = route; self.p90 = p90 }
}

public enum AppStats {
    // MARK: reading answers

    /// The `results` rows of a HogQL answer, or nil when the body is not one.
    public static func rows(_ data: Data) -> [[Any]]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let rows = object["results"] as? [[Any]] else { return nil }
        return rows
    }
    public static func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? Int(value as? String ?? "") ?? 0 }

    public static func active(_ data: Data) -> AppActive? {
        guard let row = rows(data)?.first, row.count >= 4 else { return nil }
        var a = AppActive()
        a.daily = int(row[0]); a.weekly = int(row[1]); a.monthly = int(row[2]); a.previousMonthly = int(row[3])
        return a
    }

    public static func daily(_ data: Data) -> [DailyActive]? {
        guard let rows = rows(data) else { return nil }
        return rows.compactMap { row in
            guard row.count >= 2, let day = row[0] as? String else { return nil }
            return DailyActive(day: day, users: int(row[1]))
        }
    }

    public static func versions(_ data: Data) -> [VersionUsage]? {
        guard let rows = rows(data) else { return nil }
        return rows.compactMap { row in
            guard row.count >= 6, let os = row[0] as? String, let v = row[1] as? String else { return nil }
            return VersionUsage(platform: os, version: v, users: int(row[2]), crashUsers: int(row[3]), crashes: int(row[4]), errorUsers: int(row[5]))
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

    /// The newest version on a platform that real people use (at least `minUsers`, so one test device
    /// on a build does not make it "latest").
    public static func latest(_ usage: [VersionUsage], platform: String, minUsers: Int = 5) -> String? {
        let own = usage.filter { $0.platform == platform && $0.users >= minUsers }
        return own.map(\.version).reduce(nil as String?) { best, v in best.map { newer(v, than: $0) ? v : $0 } ?? v }
    }

    // MARK: EAS observe (eas-cli observe:routes --json)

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
