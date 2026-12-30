import BoardCore
import DashCore
import Foundation

/// What one read of a source ended with.
struct LaunchReadResult<T: Sendable>: Sendable {
    var value: T?
    var error: String?
    /// Seconds the source asked to wait (Retry-After, a rate-limit reset).
    var retryAfter: Double?
    static func fail(_ text: String, retryAfter: Double? = nil) -> LaunchReadResult { LaunchReadResult(value: nil, error: text, retryAfter: retryAfter) }
    static func ok(_ v: T) -> LaunchReadResult { LaunchReadResult(value: v, error: nil, retryAfter: nil) }
}

/// The health checks' reads: each one a plain async function, off the main thread, returning a reading
/// or why not. The queries come from launch.json; nothing here names a service, hash or event.
enum LaunchReads {
    // MARK: Datadog

    static func api(_ c: LaunchConfig, prod: ProdStore) async -> LaunchReadResult<APIReading> {
        let a = c.api
        let sel = "service:\(a.service),env:\(a.env)"
        let seconds = Double(a.windowMinutes * 60)
        let to = Date().timeIntervalSince1970
        let r = await prod.launchScalar(queries: [
            (name: "hits", query: "sum:\(a.metric).hits{\(sel)}.as_count()", aggregator: "sum"),
            (name: "h5xx", query: "sum:\(a.metric).hits.by_http_status{\(sel),http.status_class:5xx}.as_count()", aggregator: "sum"),
            (name: "p95", query: "p95:\(a.metric){\(sel)}.rollup(\(Int(seconds)))", aggregator: "avg"),
            (name: "week", query: "week_before(sum:\(a.metric).hits{\(sel)}.as_count())", aggregator: "sum"),
        ], from: to - seconds, to: to)
        if let f = r.failure { return .fail(f, retryAfter: r.retryAfter) }
        // No series for a count means none was counted; a missing p95 stays unknown.
        return .ok(APIReading(hits: r.values["hits"] ?? 0, hits5xx: r.values["h5xx"] ?? 0, p95Seconds: r.values["p95"], baselineHits: r.values["week"]))
    }

    /// The same figures over the last 15 minutes, for the pages only (`LaunchChecks.suddenMinutes`); nil when there was no answer.
    static func sudden(_ c: LaunchConfig, prod: ProdStore) async -> APIReading? {
        let a = c.api, sel = "service:\(a.service),env:\(a.env)", seconds = LaunchChecks.suddenMinutes * 60
        let to = Date().timeIntervalSince1970
        let r = await prod.launchScalar(queries: [
            (name: "hits", query: "sum:\(a.metric).hits{\(sel)}.as_count()", aggregator: "sum"),
            (name: "h5xx", query: "sum:\(a.metric).hits.by_http_status{\(sel),http.status_class:5xx}.as_count()", aggregator: "sum"),
            (name: "p95", query: "p95:\(a.metric){\(sel)}.rollup(\(seconds))", aggregator: "avg"),
        ], from: to - Double(seconds), to: to, sudden: true)
        guard r.failure == nil else { return nil }
        return APIReading(hits: r.values["hits"] ?? 0, hits5xx: r.values["h5xx"] ?? 0, p95Seconds: r.values["p95"], baselineHits: nil)
    }

    // MARK: PostHog

    private static func query(_ text: String, config: ReleaseBoardStore.Config) async -> (rows: [[Any]]?, fail: String?, retry: Double?) {
        let reply = await AppTabStore.post(host: config.posthogHost, project: config.posthogProd, body: AppQueries.hogQLBody(text))
        if reply.needsSignIn { return (nil, "PostHog needs a sign-in", nil) }
        guard let data = reply.data else { return (nil, reply.problem ?? "no answer", reply.retryAfter) }
        guard let rows = AppStats.rows(data) else { return (nil, "unreadable answer", nil) }
        return (rows, nil, nil)
    }

    /// The new app in PostHog: events in 24 h and the people at each funnel step, in order.
    static func newAppPostHog(_ c: LaunchConfig, config: ReleaseBoardStore.Config) async -> LaunchReadResult<(events: Int, funnel: [Int])> {
        let n = c.newApp
        let r = await query(LaunchFunnel.query(steps: n.funnel, lib: n.lib), config: config)
        if let f = r.fail { return .fail(f, retryAfter: r.retry) }
        guard let row = r.rows?.first, !row.isEmpty else { return .fail("unreadable answer") }
        return .ok((AppStats.int(row[0]), LaunchFunnel.ordered(row.dropFirst().map { AppStats.int($0) })))
    }

    // MARK: Expo Observe

    struct ObserveReading: Sendable { var version = "", users = 0, events = 0, errorUsers: Int?, coldP90: Double?, ttiP90: Double? }

    /// Expo's own tool, the production environment: versions (users), the metrics summary (p90) and the error groups.
    /// `candidates`: the versions to judge, the newest first; the first with enough users is the one read.
    static func observe(_ c: LaunchConfig, candidates: [String]) async -> LaunchReadResult<ObserveReading> {
        await Task.detached { () -> LaunchReadResult<ObserveReading> in
            guard let eas = EASObserve.Reader() else { return .fail("no eas project in builds.json") }
            guard eas.canRun else { return .fail("npx not found") }
            let n = c.newApp
            func run(_ command: String, _ extra: [String] = []) -> Data? {
                eas.read(command, days: n.observeDays, ["--environment", n.observeEnvironment] + extra)
            }
            func json(_ d: Data?) -> Any? {
                guard let d, let start = d.firstIndex(where: { $0 == UInt8(ascii: "{") || $0 == UInt8(ascii: "[") }) else { return nil }
                return try? JSONSerialization.jsonObject(with: d[start...])
            }
            let versions = json(run("observe:versions")) as? [[String: Any]]
            let summary = json(run("observe:metrics-summary")) as? [String: Any]
            guard versions != nil || summary != nil else { return .fail("eas observe did not answer") }
            var users: [String: Int] = [:]
            for v in versions ?? [] { if let name = v["appVersion"] as? String { users[name, default: 0] += AppStats.int(v["uniqueUserCount"]) } }
            let version = LaunchRules.healthVersion(candidates, users: users, minUsers: n.minUsers) ?? c.targetVersion
            let errors = json(run("observe:errors", ["--app-version", version])) as? [String: Any]
            var out = ObserveReading()
            out.version = version
            for v in versions ?? [] where (v["appVersion"] as? String) == version {
                out.users += AppStats.int(v["uniqueUserCount"]); out.events += AppStats.int(v["eventCount"])
            }
            for v in (summary?["versions"] as? [[String: Any]]) ?? [] where (v["appVersion"] as? String) == version {
                let metrics = v["metrics"] as? [String: [String: Any]] ?? [:]
                func p90(_ suffix: String) -> Double? { metrics.first { $0.key.hasSuffix(suffix) }?.value["p90"] as? Double }
                if let x = p90("cold_launch_time") { out.coldP90 = max(out.coldP90 ?? 0, x) }
                if let x = p90("tti") { out.ttiP90 = max(out.ttiP90 ?? 0, x) }
            }
            if let groups = errors?["errors"] as? [[String: Any]] {
                if groups.isEmpty { out.errorUsers = 0 } else {
                    let counts = groups.compactMap { g in ["uniqueUserCount", "userCount", "users"].compactMap { g[$0] as? Int }.first }
                    out.errorUsers = counts.max() ?? groups.count
                }
            }
            return .ok(out)
        }.value
    }

    // MARK: Release gate: is the build's commit inside the target?

    /// Whether `commit` (the gate's commit) is an ancestor of the build's commit, by the app repository's git; nil when it cannot tell.
    static func commitInBuild(gate: String, build: String, repoPath: String?) -> Bool? {
        guard let repoPath, !gate.isEmpty else { return nil }
        guard let r = Git.run(repoPath, ["merge-base", "--is-ancestor", gate, build], timeout: 10) else { return nil }
        switch r.status { case 0: return true; case 1: return false; default: return nil }
    }
}
