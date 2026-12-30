import Foundation

// The health checks' logic without the UI: the config (launch.json), what each source read, the rules that turn a
// reading into an alert row (colour, value, rule line), and the "what changed" list. The pages' own checks, made of the
// same judgements, are in LaunchChecks.swift. Every threshold, the launch date and the target version come from launch.json: nothing is fixed here.

/// Four hues, worst first: the sort order of the rows.
public enum LHue: Int, Sendable, Comparable, Codable, CaseIterable {
    case bad = 0, warn, grey, ok
    public static func < (a: LHue, b: LHue) -> Bool { a.rawValue < b.rawValue }
}

/// The rows, in their fixed order within a colour.
public enum LaunchID: String, CaseIterable, Sendable, Codable {
    case release, api, newStability, newSpeed, funnel, push, monitors
    public var name: String {
        switch self {
        case .release: "Release"
        case .api: "API"
        case .newStability: "App stability, new"
        case .newSpeed: "App speed, new"
        case .funnel: "Login funnel, new"
        case .push: "Push"
        case .monitors: "Monitors"
        }
    }
    /// How the verdict names it in a sentence. Each row has its own, so one sentence cannot say a thing is slow
    /// and the next that it has no data.
    public var shortName: String {
        switch self {
        case .release: "The release"
        case .api: "The API"
        case .newStability: "App stability"
        case .newSpeed: "App speed"
        case .funnel: "Login"
        case .push: "Push"
        case .monitors: "The monitors"
        }
    }
}

/// Where a reading comes from: each has its own read time, spinner and error.
public enum LaunchSource: String, CaseIterable, Sendable, Codable {
    case datadog, monitors, posthogNew, observe, eas, prs, linear, usage
    public var label: String {
        switch self {
        case .datadog: "Datadog API"
        case .monitors: "Datadog monitors"
        case .posthogNew: "PostHog"
        case .observe: "Expo Observe"
        case .eas: "EAS"
        case .prs: "Bitbucket"
        case .linear: "Linear"
        case .usage: "Usage"
        }
    }
}

// MARK: - Config

public struct LaunchConfig: Codable, Sendable, Equatable {
    public struct API: Codable, Sendable, Equatable {
        public var service: String, env: String, metric: String
        public var windowMinutes: Int
        public var minRequests: Double, minBaselineRequests: Double
        public var error5xxAmberPct: Double, error5xxRedPct: Double
        public var p95AmberMs: Double, p95RedMs: Double
        public var trafficAmberPct: Double, trafficRedPct: Double
    }
    public struct NewApp: Codable, Sendable, Equatable {
        public var lib: String, observeEnvironment: String
        public var observeDays: Int, minEvents: Int, minUsers: Int
        public var errorUserAmberPct: Double, errorUserRedPct: Double
        public var coldP90AmberSec: Double, coldP90RedSec: Double, ttiP90AmberSec: Double, ttiP90RedSec: Double
        public var funnel: [String]
        public var funnelAmberPct: Double, funnelRedPct: Double
    }
    public struct Monitors: Codable, Sendable, Equatable {
        /// The monitors themselves are builds.json's one list. A launch.json written with its own search (`query`,
        /// `envTags`) still reads; the search is not used, since two searches gave two totals.
        public var pushMatch: String
    }
    public struct Polling: Codable, Sendable, Equatable {
        public var datadogSeconds: Double, posthogSeconds: Double, observeSeconds: Double, reviewSeconds: Double, refreshCooldownSeconds: Double
    }
    public struct Work: Codable, Sendable, Equatable {
        /// A Linear issue is a launch item when it has this label, or its title/project has it (case ignored).
        public var linearMatch: String
        public var linearStaleDays: Int
    }
    public var launchDate: String
    public var targetVersion: String
    public var buildCommit: String
    public var api: API
    public var newApp: NewApp
    public var monitors: Monitors
    public var polling: Polling
    public var work: Work

    public static func decode(_ data: Data) -> Result<LaunchConfig, LaunchConfigError> {
        do { return .success(try JSONDecoder().decode(LaunchConfig.self, from: data)) }
        catch let DecodingError.keyNotFound(key, _) { return .failure(.init("launch.json is missing \u{201C}\(key.stringValue)\u{201D}")) }
        catch let DecodingError.typeMismatch(_, ctx) { return .failure(.init("launch.json: wrong type at \(ctx.codingPath.map(\.stringValue).joined(separator: "."))")) }
        catch let DecodingError.valueNotFound(_, ctx) { return .failure(.init("launch.json: no value at \(ctx.codingPath.map(\.stringValue).joined(separator: "."))")) }
        catch { return .failure(.init("launch.json is not valid JSON")) }
    }

    /// Midnight at the start of the launch date, in `calendar`'s time zone; nil without a valid date.
    public func launchStart(calendar: Calendar = .current) -> Date? {
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.date(from: launchDate)
    }
}

public struct LaunchConfigError: Error, Sendable, Equatable { public var text: String; public init(_ t: String) { text = t } }

// MARK: - Readings

public struct APIReading: Sendable, Equatable {
    public var hits: Double, hits5xx: Double, p95Seconds: Double?, baselineHits: Double?
    public init(hits: Double, hits5xx: Double, p95Seconds: Double?, baselineHits: Double?) { self.hits = hits; self.hits5xx = hits5xx; self.p95Seconds = p95Seconds; self.baselineHits = baselineHits }
}

/// One figure of the server over its own minutes, judged.
public struct ServerFigure: Sendable, Equatable {
    public enum Kind: Sendable { case errors, slowest, traffic }
    public var kind: Kind
    /// Percent, milliseconds, percent of last week.
    public var value: Double
    public var hue: LHue
    /// False when too few requests came to say anything.
    public var judged: Bool
    public var minutes: Int
    /// "Needs a look" and "a problem", from launch.json.
    public static func limits(_ kind: Kind, _ c: LaunchConfig) -> (look: Double, problem: Double) {
        switch kind {
        case .errors: (c.api.error5xxAmberPct, c.api.error5xxRedPct)
        case .slowest: (c.api.p95AmberMs, c.api.p95RedMs)
        case .traffic: (c.api.trafficAmberPct, c.api.trafficRedPct)
        }
    }
}

public struct NewAppReading: Sendable, Equatable {
    public var observeUsers: Int, observeEvents: Int
    public var errorUsers: Int?
    public var coldP90: Double?, ttiP90: Double?
    /// New-app events in PostHog in the last 24 h, and users per funnel step.
    public var posthogEvents: Int, funnel: [Int]
    /// The app version the Observe numbers are of.
    public var version: String?
    public init(observeUsers: Int, observeEvents: Int, errorUsers: Int?, coldP90: Double?, ttiP90: Double?, posthogEvents: Int, funnel: [Int], version: String? = nil) {
        self.version = version
        self.observeUsers = observeUsers; self.observeEvents = observeEvents; self.errorUsers = errorUsers
        self.coldP90 = coldP90; self.ttiP90 = ttiP90; self.posthogEvents = posthogEvents; self.funnel = funnel
    }
}

public struct MonitorLite: Sendable, Equatable {
    public var name: String, status: String, tags: [String]
    public init(name: String, status: String, tags: [String]) { self.name = name; self.status = status; self.tags = tags }
}

public struct BuildLite: Sendable, Equatable {
    public var platform: String, profile: String?, version: String?, commit: String?, finished: Bool, createdAt: Double
    public init(platform: String, profile: String?, version: String?, commit: String?, finished: Bool, createdAt: Double = 0) { self.platform = platform; self.profile = profile; self.version = version; self.commit = commit; self.finished = finished; self.createdAt = createdAt }
}

public struct SubmissionLite: Sendable, Equatable {
    public var platform: String, status: String, version: String?
    public init(platform: String, status: String, version: String?) { self.platform = platform; self.status = status; self.version = version }
}

// MARK: - Rows

public struct LaunchRow: Identifiable, Sendable, Equatable {
    public var id: LaunchID
    public var hue: LHue
    public var value: String
    /// The thresholds and where the number comes from (shown small, and on hover for a healthy row).
    public var rule: String
    /// A phrase for the verdict sentence ("no 2.0.0 production build yet").
    public var headline: String
    public var source: LaunchSource
    public init(id: LaunchID, hue: LHue, value: String, rule: String, headline: String, source: LaunchSource) {
        self.id = id; self.hue = hue; self.value = value; self.rule = rule; self.headline = headline; self.source = source
    }
    /// Worst first, then the fixed order.
    public static func order(_ rows: [LaunchRow]) -> [LaunchRow] {
        let index = Dictionary(uniqueKeysWithValues: LaunchID.allCases.enumerated().map { ($1, $0) })
        return rows.sorted { ($0.hue, index[$0.id] ?? 0) < ($1.hue, index[$1.id] ?? 0) }
    }
}

public enum LaunchFormat {
    /// 207625 -> "208 k", 1.2M -> "1.2 M", 950 -> "950".
    public static func count(_ n: Double) -> String {
        if n >= 1_000_000 { return String(format: "%.1f M", n / 1_000_000) }
        if n >= 10_000 { return String(format: "%.0f k", n / 1000) }
        if n >= 1000 { return String(format: "%.1f k", n / 1000) }
        return String(Int(n.rounded()))
    }
    public static func int(_ n: Int) -> String { let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: "en_US"); return f.string(from: NSNumber(value: n)) ?? "\(n)" }
    /// 0.0005 -> "0.0005%", 1.234 -> "1.2%", 12 -> "12%".
    public static func pct(_ v: Double) -> String {
        if v == 0 { return "0%" }
        if v < 0.01 { return String(format: "%.4f%%", v) }
        if v < 1 { return String(format: "%.2f%%", v) }
        if v < 10 { return String(format: "%.1f%%", v) }
        return String(format: "%.0f%%", v)
    }
    public static func ms(_ seconds: Double) -> String { seconds >= 1 ? String(format: "%.2f s", seconds) : "\(Int((seconds * 1000).rounded())) ms" }
    public static func secs(_ s: Double) -> String { String(format: "%.2f s", s) }
    public static func num(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%g", v) }
}

// MARK: - The rules

public enum LaunchRules {
    /// The server's figures, each judged once against launch.json: errors, the slowest 5%, and the requests beside last
    /// week's. The alert row below and every page's checks (LaunchChecks.swift) are made of these.
    public static func server(_ r: APIReading, _ c: LaunchConfig, minutes: Int) -> [ServerFigure] {
        let a = c.api, enough = r.hits >= a.minRequests
        func judge(_ kind: ServerFigure.Kind, _ value: Double, _ judged: Bool) -> ServerFigure {
            let l = ServerFigure.limits(kind, c), low = kind == .traffic
            let over = { (limit: Double) in low ? value < limit : value > limit }
            return ServerFigure(kind: kind, value: value, hue: !judged ? .ok : over(l.problem) ? .bad : over(l.look) ? .warn : .ok, judged: judged, minutes: minutes)
        }
        var out = [judge(.errors, r.hits > 0 ? r.hits5xx / r.hits * 100 : 0, enough)]
        if let p = r.p95Seconds { out.append(judge(.slowest, p * 1000, enough)) }
        if let b = r.baselineHits, b >= a.minBaselineRequests { out.append(judge(.traffic, r.hits / b * 100, true)) }
        return out
    }

    // API (Datadog)
    public static func api(_ r: APIReading?, _ c: LaunchConfig) -> LaunchRow {
        let a = c.api
        let where_ = "\(a.service) env:\(a.env), last \(a.windowMinutes) min"
        let limits = "amber \(LaunchFormat.num(a.error5xxAmberPct))% · \(LaunchFormat.num(a.p95AmberMs)) ms · traffic below \(LaunchFormat.num(a.trafficAmberPct))% · red \(LaunchFormat.num(a.error5xxRedPct))% · \(LaunchFormat.num(a.p95RedMs)) ms · \(LaunchFormat.num(a.trafficRedPct))%"
        guard let r else {
            return LaunchRow(id: .api, hue: .grey, value: "Not read", rule: "\(where_) · \(limits)", headline: "the API is not read", source: .datadog)
        }
        let figures = server(r, c, minutes: a.windowMinutes)
        /// A figure as this row names it, for the headline.
        func short(_ f: ServerFigure) -> String {
            switch f.kind {
            case .errors: "5xx \(LaunchFormat.pct(f.value))"
            case .slowest: "p95 \(LaunchFormat.ms(r.p95Seconds ?? 0))"
            case .traffic: "traffic \(Int(f.value.rounded()))% of last week"
            }
        }
        let bad = figures.filter { $0.hue == .bad }.map(short), warn = figures.filter { $0.hue == .warn }.map(short)
        let hue: LHue = !bad.isEmpty ? .bad : !warn.isEmpty ? .warn : .ok
        var parts = ["\(LaunchFormat.pct(figures[0].value)) 5xx"]
        if let p = r.p95Seconds { parts.append("p95 \(LaunchFormat.ms(p))") }
        parts.append("\(LaunchFormat.count(r.hits)) requests")
        let traffic = figures.first { $0.kind == .traffic }.map { " · traffic \(Int($0.value.rounded()))% of the same time last week" } ?? ""
        if r.hits < a.minRequests { parts.append("too few to judge") }
        let head = hue == .ok ? "the API is healthy" : "the API shows " + (bad + warn).joined(separator: ", ")
        return LaunchRow(id: .api, hue: hue, value: parts.joined(separator: " · ") + traffic, rule: "\(where_) · \(limits)", headline: head, source: .datadog)
    }

    // New app (Observe + PostHog)
    public static func waiting(_ id: LaunchID, _ c: LaunchConfig, rule: String) -> LaunchRow {
        LaunchRow(id: id, hue: .grey, value: "Waiting for first production events", rule: rule, headline: "the new app has no production data to judge", source: id == .funnel ? .posthogNew : .observe)
    }

    private static func observed(_ r: NewAppReading?, _ c: LaunchConfig) -> String {
        "Expo Observe \(c.newApp.observeEnvironment)\(r?.version.map { " \($0)" } ?? ""), \(c.newApp.observeDays) d"
    }

    /// The version whose health is judged: the first of `candidates` (the newest first) with enough users to
    /// judge, else the one with the most. A version just built, with a few testers, does not hide the live one.
    public static func healthVersion(_ candidates: [String], users: [String: Int], minUsers: Int) -> String? {
        candidates.first { (users[$0] ?? 0) >= max(1, minUsers) }
            ?? candidates.enumerated().max { a, b in
                let x = users[a.element] ?? 0, y = users[b.element] ?? 0
                return x == y ? a.offset > b.offset : x < y
            }?.element
    }

    public static func newStability(_ r: NewAppReading?, _ c: LaunchConfig) -> LaunchRow {
        let n = c.newApp
        let rule = "\(observed(r, c)) · users with an error · amber above \(LaunchFormat.num(n.errorUserAmberPct))%, red above \(LaunchFormat.num(n.errorUserRedPct))%, from \(n.minUsers) users"
        guard let r else { return LaunchRow(id: .newStability, hue: .grey, value: "Not read", rule: rule, headline: "new-app stability is not read", source: .observe) }
        if r.observeEvents == 0 { return waiting(.newStability, c, rule: rule) }
        guard let e = r.errorUsers else { return LaunchRow(id: .newStability, hue: .grey, value: "\(r.observeUsers) users · errors not read", rule: rule, headline: "new-app errors are not read", source: .observe) }
        let pct = r.observeUsers > 0 ? Double(e) / Double(r.observeUsers) * 100 : 0
        var hue = LHue.ok
        if r.observeUsers >= n.minUsers { if pct > n.errorUserRedPct { hue = .bad } else if pct > n.errorUserAmberPct { hue = .warn } } else { hue = .grey }
        let low = r.observeUsers < n.minUsers ? " · below \(n.minUsers) users, not judged" : ""
        let value = e == 0 ? "No errors · \(LaunchFormat.int(r.observeUsers)) \(r.observeUsers == 1 ? "user" : "users"), \(LaunchFormat.int(r.observeEvents)) events\(low)" : "At least \(LaunchFormat.pct(pct)) of users hit an error (\(e) of \(r.observeUsers))\(low)"
        return LaunchRow(id: .newStability, hue: hue, value: value, rule: rule, headline: hue == .ok ? "the new app is steady" : hue == .grey ? "the new app has too few users to judge" : "\(LaunchFormat.pct(pct)) of new-app users hit an error", source: .observe)
    }

    /// The two halves of the speed row; nil without a value.
    static func coldStart(_ r: NewAppReading, _ c: LaunchConfig) -> LHue? { r.coldP90.map { $0 > c.newApp.coldP90RedSec ? .bad : $0 > c.newApp.coldP90AmberSec ? .warn : .ok } }
    static func ready(_ r: NewAppReading, _ c: LaunchConfig) -> LHue? { r.ttiP90.map { $0 > c.newApp.ttiP90RedSec ? .bad : $0 > c.newApp.ttiP90AmberSec ? .warn : .ok } }

    public static func newSpeed(_ r: NewAppReading?, _ c: LaunchConfig) -> LaunchRow {
        let n = c.newApp
        let rule = "\(observed(r, c)) · cold launch p90 above \(LaunchFormat.num(n.coldP90AmberSec)) s amber, \(LaunchFormat.num(n.coldP90RedSec)) s red · TTI p90 above \(LaunchFormat.num(n.ttiP90AmberSec)) s, \(LaunchFormat.num(n.ttiP90RedSec)) s"
        guard let r else { return LaunchRow(id: .newSpeed, hue: .grey, value: "Not read", rule: rule, headline: "new-app speed is not read", source: .observe) }
        if r.observeEvents == 0 || (r.coldP90 == nil && r.ttiP90 == nil) { return waiting(.newSpeed, c, rule: rule) }
        var hue = LHue.ok
        if r.observeEvents < n.minEvents { hue = .grey } else {
            hue = min(coldStart(r, c) ?? .ok, ready(r, c) ?? .ok)
        }
        var parts: [String] = []
        if let v = r.coldP90 { parts.append("Cold p90 \(LaunchFormat.secs(v))") }
        if let v = r.ttiP90 { parts.append("TTI p90 \(LaunchFormat.secs(v))") }
        if r.observeEvents < n.minEvents { parts.append("\(r.observeEvents) events, too few to judge") }
        return LaunchRow(id: .newSpeed, hue: hue, value: parts.joined(separator: " · "), rule: rule, headline: hue == .ok ? "the new app is fast" : hue == .grey ? "the new app has too few events to judge" : "the new app is slow", source: .observe)
    }

    public static func funnel(_ r: NewAppReading?, _ c: LaunchConfig) -> LaunchRow {
        let n = c.newApp
        let rule = "PostHog \(n.lib), last 24 h · people per step who also did the step before: \(n.funnel.joined(separator: " → ")) · amber below \(LaunchFormat.num(n.funnelAmberPct))%, red below \(LaunchFormat.num(n.funnelRedPct))%"
        guard let r else { return LaunchRow(id: .funnel, hue: .grey, value: "Not read", rule: rule, headline: "the login funnel is not read", source: .posthogNew) }
        if r.posthogEvents == 0 || (r.funnel.first ?? 0) == 0 { return waiting(.funnel, c, rule: rule) }
        let counts = LaunchFunnel.ordered(r.funnel)
        let first = counts.first ?? 0, last = counts.last ?? 0
        let pct = first > 0 ? Double(last) / Double(first) * 100 : 0
        var hue = LHue.ok
        if first >= n.minUsers { hue = pct < n.funnelRedPct ? .bad : pct < n.funnelAmberPct ? .warn : .ok } else { hue = .grey }
        let steps = counts.map { LaunchFormat.int($0) }.joined(separator: " → ")
        let low = first < n.minUsers ? " · below \(n.minUsers) users, not judged" : ""
        return LaunchRow(id: .funnel, hue: hue, value: "\(Int(pct.rounded()))% reach a session · \(steps) users\(low)", rule: rule, headline: hue == .ok ? "login works" : "\(Int(pct.rounded()))% finish login", source: .posthogNew)
    }

    // Monitors and push
    /// `total`: the search's own total, when the list is cut at a page.
    public static func monitors(_ list: [MonitorLite]?, total: Int? = nil, _ c: LaunchConfig) -> LaunchRow {
        let rule = "Datadog, the monitor search in builds.json, the same list as Alerts · alert is red, warn is amber · no data is shown in grey and never judged"
        guard let list else { return LaunchRow(id: .monitors, hue: .grey, value: "Not read", rule: rule, headline: "the monitors are not read", source: .monitors) }
        let alert = list.filter { $0.status == "Alert" }, warn = list.filter { $0.status == "Warn" }
        let tally = MonitorTally(statuses: list.map(\.status), total: total)
        let hue: LHue = !alert.isEmpty ? .bad : !warn.isEmpty ? .warn : .ok
        var value: String
        if hue == .ok { value = tally.line } else {
            let names = (alert + warn).prefix(2).map(\.name).joined(separator: "; ")
            value = "\(tally.open) of \(tally.total) not OK: \(names)"
            if tally.noData > 0 { value += " · \(tally.noData) \(tally.noData == 1 ? "has" : "have") no data" }
        }
        return LaunchRow(id: .monitors, hue: hue, value: value, rule: rule, headline: hue == .ok ? "the monitors are quiet" : (alert.count + warn.count == 1 ? "1 monitor is not OK" : "\(alert.count + warn.count) monitors are not OK"), source: .monitors)
    }

    public static func push(_ list: [MonitorLite]?, _ c: LaunchConfig) -> LaunchRow {
        let rule = "Datadog monitor matching \u{201C}\(c.monitors.pushMatch)\u{201D} · delivery to the phone is not measured, only sends"
        guard let list else { return LaunchRow(id: .push, hue: .grey, value: "Not read", rule: rule, headline: "push is not read", source: .monitors) }
        let hits = list.filter { $0.name.localizedCaseInsensitiveContains(c.monitors.pushMatch) }
        guard !hits.isEmpty else { return LaunchRow(id: .push, hue: .grey, value: "No monitor matches \u{201C}\(c.monitors.pushMatch)\u{201D}", rule: rule, headline: "push has no monitor", source: .monitors) }
        let worst: LHue = hits.contains { $0.status == "Alert" } ? .bad : hits.contains { $0.status == "Warn" } ? .warn : .ok
        let base = worst == .ok ? "Send-failure monitor OK" : "Send-failure monitor: \(hits.first { $0.status == "Alert" || $0.status == "Warn" }?.status ?? "not OK")"
        return LaunchRow(id: .push, hue: worst, value: base + " · delivery not measured", rule: rule, headline: worst == .ok ? "push is fine" : "push sending fails", source: .monitors)
    }

    // Release gate (EAS)
    public struct GateItem: Sendable, Equatable { public var text: String, met: Bool?, detail: String
        /// Not done yet, and nothing is wrong: a submission still being sent.
        public var isUnderWay: Bool { met == false && detail == "sending" }
        public init(text: String, met: Bool?, detail: String) { self.text = text; self.met = met; self.detail = detail } }

    /// The version the release checks are about. The newest finished production build says it; the version typed in
    /// launch.json counts only while it is ahead of that build (a planned release), so it cannot go stale.
    public static func target(builds: [BuildLite], _ c: LaunchConfig) -> String {
        guard let built = productionVersions(builds).first else { return c.targetVersion }
        return c.targetVersion.compare(built, options: .numeric) == .orderedDescending ? c.targetVersion : built
    }

    /// The versions with a finished production build, the newest build first.
    public static func productionVersions(_ builds: [BuildLite]) -> [String] {
        var out: [String] = []
        for b in builds.filter({ $0.profile == "production" && $0.finished }).sorted(by: { $0.createdAt > $1.createdAt }) {
            if let v = b.version, !out.contains(v) { out.append(v) }
        }
        return out
    }

    /// Whether some version is out: a production build was sent to a store, or the launch date has passed with one built.
    public static func isLive(builds: [BuildLite], submissions: [SubmissionLite], now: Date, _ c: LaunchConfig, calendar: Calendar = .current) -> Bool {
        if submissions.contains(where: { $0.status.uppercased() == "FINISHED" }) { return true }
        guard let start = c.launchStart(calendar: calendar) else { return false }
        // No build in the list at all: it has not been read, so a passed date is taken at its word.
        return start <= now && (builds.isEmpty || !productionVersions(builds).isEmpty)
    }

    /// `submissionsRead` false: the submissions could not be read (or not far enough back), so one that is not in
    /// the list is unknown, never "none".
    public static func gate(builds: [BuildLite], submissions: [SubmissionLite], submissionsRead: Bool = true, _ c: LaunchConfig, commitInBuild: ((String) -> Bool?)? = nil) -> [GateItem] {
        let v = target(builds: builds, c)
        // The newest finished production build of the target version: an older one may not hold the gate commit.
        func build(_ p: String) -> BuildLite? { builds.filter { $0.platform == p && $0.profile == "production" && $0.version == v && $0.finished }.max { $0.createdAt < $1.createdAt } }
        func sub(_ p: String) -> (met: Bool?, detail: String) {
            let own = submissions.filter { $0.platform.lowercased() == p && $0.version == v }.map { $0.status.uppercased() }
            if own.contains("FINISHED") { return (true, "submitted") }
            switch own.first {
            case "ERRORED": return (false, "failed")
            case "CANCELED", nil: return submissionsRead ? (false, "none") : (nil, "not read")
            default: return (false, "sending")
            }
        }
        var items: [GateItem] = []
        for (p, n) in [("ios", "iOS"), ("android", "Android")] {
            items.append(GateItem(text: "\(v) production build, \(n)", met: build(p) != nil, detail: build(p) != nil ? "built" : "none"))
        }
        for (p, n) in [("ios", "iOS"), ("android", "Android")] {
            items.append(GateItem(text: "\(v) store submission, \(n)", met: sub(p).met, detail: sub(p).detail))
        }
        // No commit to hold the build to: nothing to check.
        guard !c.buildCommit.isEmpty else { return items }
        let commits = ["ios", "android"].compactMap { build($0)?.commit }
        var commitMet: Bool?
        var detail = "no \(v) build to check"
        if !commits.isEmpty {
            let results = commits.map { commitInBuild?($0) }
            if results.allSatisfy({ $0 == true }) { commitMet = true; detail = "included" }
            else if results.contains(false) { commitMet = false; detail = "missing" }
            else { commitMet = nil; detail = "not checked" }
        }
        items.append(GateItem(text: "Build contains \(c.buildCommit)", met: commitMet, detail: detail))
        return items
    }

    /// What production has of the target version, in one sentence: built is not sent, and sent is said only when it is.
    public static func releaseTitle(_ gate: [GateItem], target v: String) -> String {
        guard gate.count >= 4 else { return "Production is not read yet." }
        let missing = zip(gate.prefix(2), ["iOS", "Android"]).filter { $0.0.met != true }.map(\.1)
        if missing.count == 2 { return "No \(v) production build." }
        if let one = missing.first { return "No \(v) \(one) build." }
        let sent = gate[2...3]
        if sent.allSatisfy({ $0.met == true }) { return "\(v) is built and sent to both stores." }
        if sent.contains(where: { $0.met == nil }) { return "\(v) is built. Its store submissions are not read." }
        let waiting = zip(sent, ["the App Store", "Google Play"]).filter { $0.0.met == false }
        let open = waiting.map(\.1)
        if waiting.allSatisfy({ $0.0.isUnderWay }) { return "\(v) is built and on its way to \(open.joined(separator: " and "))." }
        return "\(v) is built, not sent to \(open.joined(separator: " or ")) yet."
    }

    public static func release(builds: [BuildLite], submissions: [SubmissionLite], submissionsRead: Bool = true, now: Date, _ c: LaunchConfig, calendar: Calendar = .current, commitInBuild: ((String) -> Bool?)? = nil) -> LaunchRow? {
        guard let start = c.launchStart(calendar: calendar) else { return nil }
        let v = target(builds: builds, c)
        let live = isLive(builds: builds, submissions: submissions, now: now, c, calendar: calendar)
        let items = gate(builds: builds, submissions: submissions, submissionsRead: submissionsRead, c, commitInBuild: commitInBuild)
        let missing = items.filter { $0.met == false }
        let unknown = items.filter { $0.met == nil }
        let days = start.timeIntervalSince(now) / 86400
        let rule = "EAS production profile · \(v) built and submitted on iOS and Android" + (c.buildCommit.isEmpty ? "" : ", build holds \(c.buildCommit)") + (live ? "" : " · red when launch is within 1 day and a platform has no build")
        let unbuilt = zip(items.prefix(2), ["iOS", "Android"]).filter { $0.0.met == false }.map(\.1)
        let buildMissing = !unbuilt.isEmpty
        let noBuild = unbuilt.count == 1 ? "\(v) \(unbuilt[0]) build yet" : "\(v) production build yet"
        let hue: LHue
        // With a version out, the next one still on its way is something to watch, never a failed launch.
        if missing.isEmpty { hue = unknown.isEmpty ? .ok : .warn } else if days <= 1 && buildMissing && !live { hue = .bad } else { hue = .warn }
        let value: String
        if missing.isEmpty && unknown.isEmpty { value = "\(v) built and submitted on both platforms" }
        else if missing.isEmpty { value = "\(unknown.count) gate \(unknown.count == 1 ? "check" : "checks") not read: \(unknown.map(\.text).joined(separator: "; "))" }
        else if buildMissing { value = "No \(noBuild)" }
        else { value = "\(missing.count) of \(items.count) gate checks open: \(missing.map { "\($0.text) \($0.detail)" }.joined(separator: "; "))" }
        let headline = hue == .ok ? "the release is ready" : buildMissing ? "no \(noBuild)" : missing.isEmpty ? "the release checks are not all read" : "\(missing.count) release \(missing.count == 1 ? "check is" : "checks are") open"
        return LaunchRow(id: .release, hue: hue, value: value, rule: rule, headline: headline, source: .eas)
    }
}

extension String { var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() } }

// MARK: - What changed

public struct LaunchSnapshot: Codable, Sendable, Equatable {
    public var at: Double
    public var hues: [String: Int]
    public var values: [String: String]
    /// Production builds by id -> "iPhone build: 2.0.0 (12)".
    public var builds: [String: String]
    public var flags: [String: Bool]
    /// Monitor name -> status.
    public var monitors: [String: String]
    public init(at: Double = 0, hues: [String: Int] = [:], values: [String: String] = [:], builds: [String: String] = [:], flags: [String: Bool] = [:], monitors: [String: String] = [:]) {
        self.at = at; self.hues = hues; self.values = values; self.builds = builds; self.flags = flags; self.monitors = monitors
    }
}

public struct LaunchChange: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable { case check, build, flag, monitor }
    public var id: String
    public var kind: Kind
    public var hue: LHue
    public var text: String
    public init(id: String, kind: Kind, hue: LHue, text: String) { self.id = id; self.kind = kind; self.hue = hue; self.text = text }
}

public enum LaunchChanges {
    /// Only what moved since `old`: a check that got worse or better, a new production build, a flag that flipped, a
    /// monitor that fired or recovered. Worst first.
    public static func diff(old: LaunchSnapshot, new: LaunchSnapshot, checks: [LaunchCheck]) -> [LaunchChange] {
        guard old.at > 0 else { return [] }
        var out: [LaunchChange] = []
        for (name, status) in new.monitors {
            guard let was = old.monitors[name], was != status else { continue }
            if status == "Alert" || status == "Warn" { out.append(LaunchChange(id: "mon-\(name)", kind: .monitor, hue: status == "Alert" ? .bad : .warn, text: status == "Alert" ? "Alert: \(name)" : "Warning: \(name)")) }
            else if was == "Alert" || was == "Warn" { out.append(LaunchChange(id: "mon-\(name)", kind: .monitor, hue: status == "OK" ? .ok : .grey, text: status == "OK" ? "Fine again: \(name)" : "No data now: \(name)")) }
        }
        let monitors = !out.isEmpty
        for c in checks {
            guard let was = old.hues[c.id.rawValue].flatMap(LHue.init(rawValue:)), was != c.hue else { continue }
            // A read that failed, or answered with all well, is not news.
            if c.hue == .grey || (was == .grey && c.hue == .ok) { continue }
            // The monitors are named one by one above.
            if c.id == .monitors, monitors { continue }
            let many = c.id.isPlural
            let words = c.hue == .bad ? (many ? "have a problem now" : "has a problem now") : c.hue == .warn ? (many ? "need a look now" : "needs a look now") : (many ? "are fine again" : "is fine again")
            out.append(LaunchChange(id: "row-\(c.id.rawValue)", kind: .check, hue: c.hue, text: "\(c.name) \(words)"))
        }
        for (id, label) in new.builds where old.builds[id] == nil { out.append(LaunchChange(id: "build-\(id)", kind: .build, hue: .ok, text: "New \(label)")) }
        for (flag, on) in new.flags { if let was = old.flags[flag], was != on { out.append(LaunchChange(id: "flag-\(flag)", kind: .flag, hue: .warn, text: "The flag \(flag) was turned \(on ? "on" : "off")")) } }
        return out.sorted { ($0.hue, $0.id) < ($1.hue, $1.id) }
    }
}

/// A source's own read state: what the block's stamp shows.
public enum ReadState: Sendable, Equatable {
    case idle
    case reading
    case read(Double)
    /// The last read failed: when it started failing, the text, and the last good read.
    case failed(since: Double, text: String, lastGood: Double?)
    /// Held off until `until` (a cooldown or Retry-After).
    case cooling(until: Double)
}

public enum RetryAfter {
    /// A Retry-After header: seconds, or an HTTP date. Nil when absent or unreadable; capped at one hour.
    public static func seconds(_ header: String?, now: Date = Date()) -> Double? {
        guard let header = header?.trimmingCharacters(in: .whitespaces), !header.isEmpty else { return nil }
        if let n = Double(header) { return min(max(0, n), 3600) }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let d = f.date(from: header) { return min(max(0, d.timeIntervalSince(now)), 3600) }
        return nil
    }
}
