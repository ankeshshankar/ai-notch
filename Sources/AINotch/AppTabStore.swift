import Foundation
import BoardCore

/// Everything the App tab shows, already parsed.
struct AppTabData: Equatable {
    var active: AppActive?
    var daily: [DailyActive] = []
    var lifecycle: Lifecycle?
    var versions: [VersionUsage] = []
    var pickup: [PickupLine] = []
    var flows: [FlowCount] = []
    var speed: [SpeedRow] = []
    var routes: [RouteSpeed] = []
    /// The new app's crash rate from EAS update insights, in percent of launches; nil without that data.
    var newAppCrashPercent: Double?
    /// "a1b2c3 · 12 users · 340 launches": the live update of the new app.
    var liveUpdate: String?
    var posthog: BoardSource = .idle
    var observe: BoardSource = .idle
    var updatedAt: Double = 0
}

/// The App tab's own sources: PostHog (the query API, with the user's read key) and EAS observe (eas-cli 27
/// through npx, never the installed global one). It polls only while the tab is open, plus one slow refresh
/// every 30 minutes; the last answers are cached on disk so the tab opens at once.
@MainActor
final class AppTabStore: ObservableObject {
    @Published private(set) var data = AppTabData()
    @Published var days = 7 { didSet { if days != oldValue { load(cached: true); refresh() } } }
    @Published private(set) var loading = false

    /// An open of the tab within this many seconds of a read does not read again.
    nonisolated static let reuseFor: Double = 120
    nonisolated static let easCLI = "eas-cli@27.11.0"
    nonisolated static let cacheFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/notch/app-tab-cache.json")
    private var raw: [String: Data] = [:]
    private var rawAt: Double = 0
    private var timer: Timer?
    private var sweep: Timer?
    private var inFlight = false
    /// Insights for the new app's live update, set by the board store when it has them.
    var liveUpdate: () -> (text: String?, crashPercent: Double?) = { (nil, nil) }
    let isFixture: Bool

    init(fixture: Bool = false) {
        isFixture = fixture
        if fixture { data = AppTabFixture.data() } else { load(cached: true) }
    }

    func open() {
        guard !isFixture else { return }
        // Opening the tab again soon after a read (a quick tab switch, the board opened twice) shows
        // what it has: each read is seven PostHog queries and two `npx eas-cli` runs.
        let fresh = Date().timeIntervalSince1970 - rawAt < Self.reuseFor && raw["active.\(days)"] != nil
        if !fresh { refresh() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
    }
    func close() { timer?.invalidate(); timer = nil }

    /// One slow refresh every 30 minutes, whether or not the tab is open.
    func startSweep() {
        guard !isFixture, sweep == nil else { return }
        sweep = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
    }

    func refresh() {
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
            let latest = liveUpdate()
            shown.liveUpdate = latest.text; shown.newAppCrashPercent = latest.crashPercent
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
        let live = liveUpdate()
        out.liveUpdate = live.text; out.newAppCrashPercent = live.crashPercent
        data = out
    }

    nonisolated static func readCache() -> (raw: [String: Data], at: Double)? {
        guard let blob = try? Data(contentsOf: cacheFile), let object = try? JSONSerialization.jsonObject(with: blob) as? [String: Any],
              let at = object["at"] as? Double, let items = object["raw"] as? [String: String] else { return nil }
        return (items.compactMapValues { Data(base64Encoded: $0) }, at)
    }
    nonisolated static func save(raw: [String: Data], at: Double) {
        let object: [String: Any] = ["at": at, "raw": raw.mapValues { $0.base64EncodedString() }]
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
                ("pickupV", AppQueries.hogQLBody(AppQueries.pickupByVersion)),
                ("pickupT", AppQueries.hogQLBody(AppQueries.pickupTotals)),
                ("lifecycle", AppQueries.lifecycleBody(days: days)),
            ] + (AppQueries.flowCounts(days: days, flows: config.app.flows).map { [("flows", AppQueries.hogQLBody($0))] } ?? [])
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
        let (speed, routes, state) = await observe
        if let speed { out.raw["speed"] = speed }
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

    /// eas-cli 27 through npx: the global eas-cli is older than the observe commands.
    nonisolated static func readObserve(days: Int) async -> (Data?, Data?, BoardSource) {
        await Task.detached { () -> (Data?, Data?, BoardSource) in
            guard let eas = EASConfig.settings else { return (nil, nil, .failed("no eas project")) }
            guard let npx = EASConfig.path.split(separator: ":").map({ "\($0)/npx" }).first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                return (nil, nil, .failed("npx not found"))
            }
            EASConfig.ensureFolder()
            let env = EASConfig.environment(token: EASConfig.readToken())
            func run(_ command: String) -> Data? {
                guard let result = runProcess(npx, ["-y", easCLI, command, "--project-id", eas.projectId, "--days", "\(days)", "--json", "--non-interactive"],
                                              environment: env, directory: EASConfig.folder, timeout: 120), result.status == 0 else { return nil }
                return result.output
            }
            let summary = run("observe:metrics-summary"), routes = run("observe:routes")
            return (summary, routes, summary == nil && routes == nil ? .failed("eas observe failed") : .ok)
        }.value
    }

    // MARK: Assemble

    nonisolated static func assemble(raw: [String: Data], days: Int, posthog: BoardSource, observe: BoardSource) -> AppTabData {
        var out = AppTabData()
        func blob(_ name: String) -> Data? { raw["\(name).\(days)"] }
        out.posthog = posthog; out.observe = observe
        out.active = blob("active").flatMap(AppStats.active)
        out.daily = blob("daily").flatMap(AppStats.daily) ?? []
        out.lifecycle = blob("lifecycle").flatMap(AppStats.lifecycle)
        out.versions = blob("builds").flatMap(AppStats.versions) ?? []
        out.flows = blob("flows").flatMap { AppStats.flows($0, configured: ReleaseBoardStore.config().app.flows) } ?? []
        out.speed = blob("speed").flatMap(AppStats.speedRows) ?? []
        out.routes = blob("routes").flatMap { AppStats.slowestRoutes($0) } ?? []
        if let v = blob("pickupV").flatMap(AppStats.rows), let t = blob("pickupT").flatMap(AppStats.rows) {
            let perVersion = v.compactMap { r -> (day: String, platform: String, version: String, users: Int)? in
                guard r.count >= 4, let d = r[0] as? String, let p = r[1] as? String, let ver = r[2] as? String else { return nil }
                return (d, p, ver, AppStats.int(r[3]))
            }
            let totals = t.compactMap { r -> (day: String, platform: String, users: Int)? in
                guard r.count >= 3, let d = r[0] as? String, let p = r[1] as? String else { return nil }
                return (d, p, AppStats.int(r[2]))
            }
            var latest: [String: String] = [:]
            for platform in ["Android", "iOS"] { if let l = AppStats.latest(out.versions, platform: platform, isNew: false) { latest[platform] = l } }
            out.pickup = AppStats.pickup(perVersion: perVersion, totals: totals, latest: latest)
        }
        return out
    }
}
