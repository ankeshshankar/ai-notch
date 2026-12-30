import Foundation
import BoardCore

/// What the Production page shows of the app itself, already parsed.
struct AppTabData: Equatable {
    var active: AppActive?
    var daily: [DailyActive] = []
    var versions: [VersionUsage] = []
    var routes: [RouteSpeed] = []
    /// The new app's crash rate from EAS update insights, in percent of launches; nil without that data.
    var newAppCrashPercent: Double?
    var posthog: BoardSource = .idle
    var observe: BoardSource = .idle
    var updatedAt: Double = 0
}

/// Sample figures for the dashboard's previews and self-checks.
enum AppTabFixture {
    static func data() -> AppTabData {
        var d = AppTabData()
        var a = AppActive()
        a.daily = 2140; a.weekly = 4108; a.monthly = 6920; a.previousMonthly = 6711
        d.active = a
        let base = [1209, 1414, 1474, 1428, 1358, 1492, 1473, 1500, 1520, 1480, 1540, 1510, 1560, 1530]
        d.daily = base.enumerated().map { DailyActive(day: String(format: "2026-11-%02d", $0.offset + 10), users: $0.element + 600) }
        d.versions = [
            VersionUsage(platform: "iOS", version: "2.0.1", users: 1211, crashUsers: 4, crashes: 4),
            VersionUsage(platform: "iOS", version: "2.0.0", users: 1036, crashUsers: 5, crashes: 5),
            VersionUsage(platform: "Android", version: "2.0.1", users: 1022, crashUsers: 7, crashes: 7),
            VersionUsage(platform: "Android", version: "2.0.0", users: 824, crashUsers: 11, crashes: 11),
            VersionUsage(platform: "Android", version: "1.9.0", users: 6),
        ]
        d.routes = [RouteSpeed(route: "/orders", p90: 1.9), RouteSpeed(route: "/search", p90: 1.4)]
        d.newAppCrashPercent = 0
        d.posthog = .ok; d.observe = .ok
        d.updatedAt = Date().timeIntervalSince1970 - 20
        return d
    }
}

/// The Production page's sources about the app itself: PostHog (the query API, with the user's read key) and
/// Expo Observe (`EASObserve`). It reads only while the page is open; the last answers are kept on disk, so the
/// page opens with them at once.
@MainActor
final class AppTabStore: ObservableObject {
    @Published private(set) var data = AppTabData()
    /// How far back the shares per version look; the daily chart always has a week.
    @Published var days = 1 { didSet { if days != oldValue { load(cached: true); refresh() } } }
    @Published private(set) var loading = false

    /// An open of the page within this many seconds of a read does not read again.
    nonisolated static let reuseFor: Double = 120
    nonisolated static let cacheFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/notch/app-tab-cache.json")
    private var raw: [String: Data] = [:]
    private var rawAt: Double = 0
    private var timer: Timer?
    private var inFlight = false
    /// The live update's crash rate, set by the dashboard's model when it has it.
    var liveUpdate: () -> (text: String?, crashPercent: Double?) = { (nil, nil) }
    let isFixture: Bool

    init(fixture: Bool = false) {
        isFixture = fixture
        if fixture { data = AppTabFixture.data() } else { load(cached: true) }
    }

    func open() {
        guard !isFixture else { return }
        // Opening the page again soon after a read shows what it has: each read is three PostHog
        // queries and one run of Expo's tool.
        let fresh = Date().timeIntervalSince1970 - rawAt < Self.reuseFor && raw["active.\(days)"] != nil
        if !fresh { read() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in Task { @MainActor in self?.read() } }
        timer?.tolerance = 30
    }
    func close() { timer?.invalidate(); timer = nil }

    /// Read again now, while the page is open. Closed, nothing shows the answer, and the page reads for itself when it opens.
    func refresh() { if timer != nil { read() } }

    private func read() {
        guard !isFixture, !inFlight else { return }
        inFlight = true; loading = true
        let days = days
        let held = raw
        Task { @MainActor in
            // The queries, the parsing and the cache file all run off the main thread; only the
            // finished value comes back.
            let (out, merged, at) = await Task.detached(priority: .utility) { () -> (AppTabData, [String: Data], Double) in
                let fetched = await Self.fetch(days: days)
                var raw = held
                for (k, v) in fetched.raw { raw["\(k).\(days)"] = v }
                let at = Date().timeIntervalSince1970
                var out = Self.assemble(raw: raw, days: days, posthog: fetched.posthog, observe: fetched.observe)
                out.updatedAt = at
                Self.save(raw: raw, at: at)
                return (out, raw, at)
            }.value
            raw = merged
            rawAt = at
            var shown = out
            shown.newAppCrashPercent = liveUpdate().crashPercent
            if shown != data { data = shown }
            inFlight = false; loading = false
        }
    }

    // MARK: Cache

    private func load(cached: Bool) {
        guard !isFixture else { return }
        if raw.isEmpty, let saved = Self.readCache() { raw = saved.raw; rawAt = saved.at }
        var out = Self.assemble(raw: raw, days: days, posthog: raw.isEmpty ? .idle : .ok, observe: raw.isEmpty ? .idle : .ok)
        out.updatedAt = rawAt
        out.newAppCrashPercent = liveUpdate().crashPercent
        data = out
    }

    /// 2: the queries read the new app only; an older cache holds old-app answers and is dropped.
    nonisolated static let cacheVersion = 2
    nonisolated private static let names: Set<String> = ["active", "daily", "builds", "routes"]

    nonisolated static func readCache() -> (raw: [String: Data], at: Double)? {
        guard let blob = try? Data(contentsOf: cacheFile), let object = try? JSONSerialization.jsonObject(with: blob) as? [String: Any],
              object["v"] as? Int == cacheVersion, let at = object["at"] as? Double, let items = object["raw"] as? [String: String] else { return nil }
        // Answers of queries that are no longer asked stay behind.
        let kept = items.filter { names.contains(String($0.key.prefix { $0 != "." })) }
        return (kept.compactMapValues { Data(base64Encoded: $0) }, at)
    }
    nonisolated static func save(raw: [String: Data], at: Double) {
        let object: [String: Any] = ["v": cacheVersion, "at": at, "raw": raw.mapValues { $0.base64EncodedString() }]
        guard let blob = try? JSONSerialization.data(withJSONObject: object) else { return }
        try? FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? blob.write(to: cacheFile, options: .atomic)
    }

    // MARK: Fetch

    struct Fetched { var raw: [String: Data] = [:]; var posthog: BoardSource = .idle; var observe: BoardSource = .idle }

    nonisolated static func fetch(days: Int) async -> Fetched {
        var out = Fetched()
        let config = ReleaseBoardStore.config()
        async let observe = readObserve(days: days)
        do {
            let queries: [(String, [String: Any])] = [
                ("active", AppQueries.hogQLBody(AppQueries.active)),
                ("daily", AppQueries.hogQLBody(AppQueries.daily(days: max(days, 7)))),
                ("builds", AppQueries.hogQLBody(AppQueries.builds(days: days))),
            ]
            var problem: String?
            var signInNeeded = false
            await withTaskGroup(of: (String, PostHogReply).self) { group in
                for (name, body) in queries {
                    group.addTask {
                        (name, await post(host: config.posthogHost, project: config.posthogProd, body: body))
                    }
                }
                for await (name, reply) in group {
                    if let data = reply.data { out.raw[name] = data } else if reply.needsSignIn { signInNeeded = true } else if problem == nil { problem = reply.problem }
                }
            }
            out.posthog = signInNeeded && out.raw.isEmpty ? .needsKey : out.raw.isEmpty ? .failed(problem ?? "no answer") : .ok
        }
        let (routes, state) = await observe
        if let routes { out.raw["routes"] = routes }
        out.observe = state
        return out
    }

    nonisolated static func post(host: String, project: String, body: [String: Any]) async -> PostHogReply {
        guard !project.isEmpty else { return PostHogReply(problem: "no PostHog project in builds.json") }
        guard let url = URL(string: "\(host)/api/projects/\(SafeLink.segment(project))/query/"), let payload = try? JSONSerialization.data(withJSONObject: body) else { return PostHogReply(problem: "bad address") }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = payload
        return await PostHogAuth.shared.send(request, host: host)
    }

    /// Expo Observe, by Expo's own tool.
    nonisolated static func readObserve(days: Int) async -> (Data?, BoardSource) {
        await Task.detached { () -> (Data?, BoardSource) in
            guard let eas = EASObserve.Reader() else { return (nil, .failed("no eas project")) }
            guard eas.canRun else { return (nil, .failed("npx not found")) }
            let routes = eas.read("observe:routes", days: days)
            return (routes, routes == nil ? .failed("eas observe failed") : .ok)
        }.value
    }

    // MARK: Assemble

    nonisolated static func assemble(raw: [String: Data], days: Int, posthog: BoardSource, observe: BoardSource) -> AppTabData {
        var out = AppTabData()
        func blob(_ name: String) -> Data? { raw["\(name).\(days)"] }
        out.posthog = posthog; out.observe = observe
        out.active = blob("active").flatMap(AppStats.active)
        out.daily = blob("daily").flatMap(AppStats.daily) ?? []
        out.versions = blob("builds").flatMap(AppStats.versions) ?? []
        out.routes = blob("routes").flatMap { AppStats.slowestRoutes($0) } ?? []
        return out
    }
}
