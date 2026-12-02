import AppKit
import BoardCore
import Foundation

/// Where one of the board's own sources stands.
enum BoardSource: Equatable {
    case idle
    /// Needs a key (Keychain), or a setting, before it can read.
    case needsKey
    case loading
    case ok
    case failed(String)

    var note: String? {
        switch self {
        case .needsKey: return "Add key"
        case .failed(let why): return why
        default: return nil
        }
    }
}

struct ReleaseRow: Equatable, Identifiable {
    var id: String { repo }
    var repo: String
    var kind: ReleaseCheck.Kind
    var tag: String?
    var ahead: Int
    var verdict: ReleaseCheck.Verdict
    var nativeFiles: Int
    var jsFiles: Int
    /// Why there is no comparison ("commit not fetched"), when the marker is known.
    var note: String?
    /// When the backend's production deployment finished (Bitbucket), when known.
    var deployedAt: Double? = nil
}

/// An action waiting for its confirm sheet, and what happened after.
struct BoardPending: Equatable, Identifiable {
    enum Kind: Equatable {
        case rerun(BoardActions.Rerun)
        case rollback(BoardActions.Rollback)
    }
    var id = UUID()
    var kind: Kind
    var title: String {
        switch kind {
        case .rerun: return "Re-run pipeline"
        case .rollback: return "Roll back update"
        }
    }
    var summary: String {
        switch kind {
        case .rerun(let r): return r.summary
        case .rollback(let r): return r.summary
        }
    }
    var phase: Phase = .asking
    enum Phase: Equatable { case asking, sending, done(String), failed(String) }
}

/// The board's own sources (EAS updates and submissions, Linear, PostHog, the release check, the
/// dev cluster) and its two actions. Everything else on the board reads the notch's existing
/// stores. Its own sources poll only while the board is open, plus one slow sweep (every 15
/// minutes) so the first look is not empty; a source without its key or setting never runs.
@MainActor
final class ReleaseBoardStore: ObservableObject {
    static let linearService = "ai-notch.linear"
    static let posthogService = "ai-notch.posthog"

    @Published private(set) var updates: [EASUpdateGroup] = []
    @Published private(set) var channelBranches: [String: String] = [:]
    @Published private(set) var submissions: [EASSubmissionInfo] = []
    @Published private(set) var insights: EASInsightsSummary?
    @Published private(set) var insightsLabel = ""
    @Published private(set) var easUpdatesState: BoardSource = .idle

    @Published private(set) var linear: [LinearIssue] = []
    @Published private(set) var linearState: BoardSource = .idle
    @Published private(set) var linearWorkspace = ""

    @Published private(set) var flagsDev: [FlagRollout] = []
    @Published private(set) var flagsProd: [FlagRollout] = []
    @Published private(set) var posthogState: BoardSource = .idle

    @Published private(set) var release: [ReleaseRow] = []
    @Published private(set) var releaseState: BoardSource = .idle

    @Published private(set) var cluster = DevClusterConfig()
    @Published private(set) var reachable: Bool?
    @Published private(set) var updatedAt: Double = 0
    @Published var pending: BoardPending?

    private(set) var isOpen = false
    /// The notch's own EAS builds (BuildStore), for the app's production marker.
    var easBuilds: () -> [EASBuild] = { [] }
    /// The app's repositories (names), to look a PR title up for an update.
    private(set) var appRepos: Set<String> = []
    private var timer: Timer?
    private var sweep: Timer?
    private var inFlight = false
    private var lastFull: Double = 0
    let isFixture: Bool

    init(fixture: Bool = false) {
        isFixture = fixture
        if fixture { loadFixture() } else { cluster = Self.config().cluster }
    }

    // MARK: Fixture (the mockup's sample data, for previews and screenshots only)

    private func loadFixture() {
        let now = Date().timeIntervalSince1970
        cluster = DevClusterConfig(json: [:])
        reachable = true
        updatedAt = now - 12
        updates = [
            EASUpdateGroup(group: "g-481", branch: "production", message: "fix push sound on Android", runtimeVersion: "1.8.0", platforms: ["ios", "android"], createdAt: now - 2 * 3600, commit: "a1b2c3d", isRollback: false),
            EASUpdateGroup(group: "g-480", branch: "production", message: "invites: contact picker", runtimeVersion: "1.8.0", platforms: ["ios", "android"], createdAt: now - 26 * 3600, commit: "e4f5a6b", isRollback: false),
            EASUpdateGroup(group: "g-479", branch: "production", message: "home banner copy", runtimeVersion: "1.8.0", platforms: ["ios", "android"], createdAt: now - 3 * 86400, commit: "c7d8e9f", isRollback: false),
        ]
        channelBranches = ["production": "production"]
        submissions = [
            EASSubmissionInfo(id: "s1", platform: "ios", status: "FINISHED", version: "1.8.0", buildNumber: "214", createdAt: now - 4 * 86400),
            EASSubmissionInfo(id: "s2", platform: "android", status: "IN_PROGRESS", version: "1.8.0", buildNumber: "214", createdAt: now - 600),
        ]
        insights = EASInsightsSummary(users: 4812, launches: 61_390, crashes: 258)
        insightsLabel = "production · runtime 1.8.0"
        easUpdatesState = .ok
        linear = [
            LinearIssue(identifier: "ENG-935", title: "Orders: add order flow", url: "https://linear.app/acme/issue/ENG-935", branchName: "feat/orders-add"),
            LinearIssue(identifier: "ENG-821", title: "Search: home and results", url: "https://linear.app/acme/issue/ENG-821", branchName: "feat/search-v2"),
        ]
        linearState = .ok
        flagsDev = [FlagRollout(key: "app-alerts", percent: 100), FlagRollout(key: "app-calendar", percent: 100), FlagRollout(key: "app-orders", percent: 100)]
        flagsProd = [FlagRollout(key: "app-alerts", percent: 0), FlagRollout(key: "app-calendar", percent: 100), FlagRollout(key: "app-orders", percent: 25)]
        posthogState = .ok
        release = [
            ReleaseRow(repo: "web-app", kind: .app, tag: "prod-b81c40e", ahead: 14, verdict: .storeBuild(reasons: ["expo-camera 17.0.1"], nativeFiles: 3, jsFiles: 41), nativeFiles: 3, jsFiles: 41, note: nil),
            ReleaseRow(repo: "api-service", kind: .api, tag: "prod-5d3a8f1", ahead: 0, verdict: .upToDate, nativeFiles: 0, jsFiles: 0, note: nil),
        ]
        releaseState = .ok
    }

    // MARK: Lifecycle

    func start() {
        guard !isFixture else { return }
        sweep = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(force: true) }
        }
        // The first sweep a little after launch, off the launch path.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.refresh(force: false) }
    }

    func setOpen(_ open: Bool) {
        isOpen = open
        timer?.invalidate()
        timer = nil
        guard open, !isFixture else { return }
        refresh(force: false)
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(force: false) }
        }
    }

    func refresh(force: Bool) {
        guard !isFixture, !inFlight else { return }
        let now = Date().timeIntervalSince1970
        if !force, now - lastFull < (isOpen ? 25 : 800) { return }
        inFlight = true
        lastFull = now
        let config = Self.config()
        cluster = config.cluster
        linearWorkspace = config.linearWorkspace
        if linearState == .idle { linearState = .loading }
        let builds = easBuilds()
        appRepos = Set(config.releaseRepos.filter { $0.kind == .app }.map(\.name))
        Task.detached(priority: .utility) { [weak self] in
            let eas = Self.readEAS(config)
            let linear = await Self.readLinear()
            let flags = await Self.readFlags(config)
            let marker = Self.appMarker(builds, eas.groups ?? [])
            let apiMarkers = await Self.backendMarkers(config)
            let release = Self.readRelease(config, appMarker: marker, apiMarkers: apiMarkers)
            let reach = await Self.probe(config.cluster.url)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.apply(eas, linear, flags, release, reach)
                self.inFlight = false
            }
        }
    }

    // MARK: Config (builds.json parts the board adds)

    struct Config: Sendable {
        var cluster = DevClusterConfig()
        var linearWorkspace = ""
        var posthogHost = "https://eu.posthog.com"
        /// PostHog project ids (builds.json `posthog.dev` / `posthog.prod`); none until set.
        var posthogDev = ""
        var posthogProd = ""
        var app = AppBrand()
        var easChannel: String?
        var releaseRepos: [(name: String, path: String, kind: ReleaseCheck.Kind, tagPattern: String?, main: String?, workspace: String?)] = []
    }

    nonisolated static func config() -> Config {
        var config = Config()
        let object = (try? Data(contentsOf: BuildsConfig.file)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        config.cluster = DevClusterConfig(json: object["devCluster"] as? [String: Any])
        config.app = AppBrand(json: object["app"] as? [String: Any])
        if let linear = object["linear"] as? [String: Any], let ws = linear["workspace"] as? String, !ws.isEmpty { config.linearWorkspace = ws }
        if let ph = object["posthog"] as? [String: Any] {
            if let host = ph["host"] as? String, host.hasPrefix("https://") { config.posthogHost = host }
            if let v = ph["dev"] { config.posthogDev = "\(v)" }
            if let v = ph["prod"] { config.posthogProd = "\(v)" }
        }
        config.easChannel = (object["eas"] as? [String: Any])?["channel"] as? String
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        func expand(_ p: String) -> String { p.hasPrefix("~") ? home + p.dropFirst() : p }
        if let release = object["release"] as? [String: Any], let repos = release["repos"] as? [[String: Any]] {
            for item in repos {
                guard let path = (item["path"] as? String).map(expand), FileManager.default.fileExists(atPath: path) else { continue }
                let name = item["name"] as? String ?? URL(fileURLWithPath: path).lastPathComponent
                config.releaseRepos.append((name, path, ReleaseCheck.Kind(rawValue: item["kind"] as? String ?? "") ?? guessKind(path),
                                            item["tagPattern"] as? String, item["main"] as? String, item["workspace"] as? String))
            }
        } else if let bitbucket = BuildsConfig.current?.bitbucket {
            for repo in BuildsConfig.bitbucketRepos(bitbucket, scan: false) {
                guard let path = repo.path, FileManager.default.fileExists(atPath: path) else { continue }
                config.releaseRepos.append((repo.repo, path, guessKind(path), nil, nil, repo.workspace))
            }
        }
        return config
    }

    /// An Expo app has `expo` among its dependencies; anything else is a backend.
    nonisolated static func guessKind(_ path: String) -> ReleaseCheck.Kind {
        guard let data = FileManager.default.contents(atPath: path + "/package.json"), let text = String(data: data, encoding: .utf8) else { return .api }
        return text.contains("\"expo\"") ? .app : .api
    }

    // MARK: EAS: update groups, submissions, insights

    struct EASRead: Sendable {
        var groups: [EASUpdateGroup]?
        var channels: [String: String] = [:]
        var submissions: [EASSubmissionInfo]?
        var insights: EASInsightsSummary?
        var label = ""
        var problem: String?
    }

    nonisolated static func readEAS(_ config: Config) -> EASRead {
        var read = EASRead()
        guard let eas = EASConfig.settings else { read.problem = "no eas project"; return read }
        let auth: EASGraphQL.Auth? = EASConfig.readToken().map { .token($0) } ?? EASConfig.cliSession().map { .session($0.secret) }
        guard let auth else { read.problem = "not signed in"; return read }
        switch EASGraphQL.post(auth: auth, query: EASBoard.updatesQuery, variables: ["appId": eas.projectId, "branches": 8, "updates": 8]) {
        case .success(let data):
            read.groups = EASBoard.parseUpdateGroups(data).map { EASBoard.collapse($0) }
            read.channels = EASBoard.channelBranches(data)
        case .failure(let failure): read.problem = failure.reason
        }
        if case .success(let data) = EASGraphQL.post(auth: auth, query: EASBoard.submissionsQuery, variables: ["appId": eas.projectId, "limit": 6]) {
            read.submissions = EASBoard.parseSubmissions(data)
        }
        // Insights for the production channel (else, of the channels with updates, the one with most users),
        // on the runtime of its newest update, over 7 days. `eas.channel` in builds.json overrides.
        let groups = read.groups ?? []
        var candidates: [String] = []
        if let override = config.easChannel { candidates = [override] }
        else if read.channels["production"] != nil { candidates = ["production"] }
        else { candidates = read.channels.keys.sorted().filter { name in groups.contains { $0.branch == read.channels[name] } }.prefix(4).map { $0 } }
        let now = Date(), start = now.addingTimeInterval(-7 * 86_400)
        let f = ISO8601DateFormatter()
        var best: (EASInsightsSummary, String)?
        for channel in candidates {
            let branch = read.channels[channel] ?? channel
            guard let runtime = groups.first(where: { $0.branch == branch })?.runtimeVersion ?? groups.first?.runtimeVersion else { continue }
            let vars: [String: Any] = ["appId": eas.projectId, "channelName": channel, "runtimeVersion": runtime,
                                       "timespan": ["start": f.string(from: start), "end": f.string(from: now)]]
            if case .success(let data) = EASGraphQL.post(auth: auth, query: EASBoard.channelInsightsQuery, variables: vars),
               let summary = EASBoard.parseChannelInsights(data), best == nil || summary.users > best!.0.users {
                best = (summary, "\(channel) · runtime \(runtime.prefix(8))")
            }
        }
        if let best { read.insights = best.0; read.label = best.1 }
        return read
    }

    // MARK: Linear and PostHog

    nonisolated static func readLinear() async -> (issues: [LinearIssue]?, state: BoardSource) {
        // The sign-in (Linear's MCP server) first; the pasted key (GraphQL) when not signed in.
        if let signedIn = await LinearAuth.shared.readIssues() { return signedIn }
        guard let key = LinearStore.personalKey() else { return (nil, .needsKey) }
        var request = URLRequest(url: URL(string: "https://api.linear.app/graphql")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["query": LinearMatch.query])
        guard let (data, response) = try? await BuildHTTP.session.data(for: request), let http = response as? HTTPURLResponse else { return (nil, .failed("no answer")) }
        if http.statusCode == 401 || http.statusCode == 403 { return (nil, .failed("key rejected")) }
        guard let issues = LinearMatch.parseIssues(data) else { return (nil, .failed("HTTP \(http.statusCode)")) }
        return (issues, .ok)
    }

    nonisolated static func readFlags(_ config: Config) async -> (dev: [FlagRollout]?, prod: [FlagRollout]?, state: BoardSource) {
        func fetch(_ project: String) async -> (flags: [FlagRollout]?, problem: String?, needsSignIn: Bool) {
            guard !project.isEmpty else { return (nil, "no PostHog project in builds.json", false) }
            guard let url = URL(string: "\(config.posthogHost)/api/projects/\(SafeLink.segment(project))/feature_flags/?limit=200") else { return (nil, "bad address", false) }
            let reply = await PostHogAuth.shared.send(URLRequest(url: url, timeoutInterval: 20), host: config.posthogHost)
            if reply.needsSignIn { return (nil, reply.problem, true) }
            guard let data = reply.data else { return (nil, reply.problem ?? "no answer", false) }
            guard let flags = PostHogFlags.parse(data, prefix: config.app.flagPrefix) else { return (nil, "HTTP \(reply.status)", false) }
            return (flags, nil, false)
        }
        let dev = await fetch(config.posthogDev), prod = await fetch(config.posthogProd)
        if dev.needsSignIn || prod.needsSignIn { return (nil, nil, .needsKey) }
        let problem = dev.problem ?? prod.problem
        return (dev.flags, prod.flags, problem.map { .failed($0) } ?? .ok)
    }

    nonisolated static func probe(_ url: String?) async -> Bool? {
        guard let url, let target = URL(string: url), target.scheme == "https" else { return nil }
        var request = URLRequest(url: target, timeoutInterval: 6)
        request.httpMethod = "HEAD"
        // A plain request with no credentials: any HTTP answer means the cluster is up.
        guard let (_, response) = try? await BuildHTTP.session.data(for: request), response is HTTPURLResponse else { return false }
        return true
    }

    // MARK: Release check (git, read only, local refs as of the last fetch)

    /// The app's production marker: the newer of the latest production build's commit and the
    /// latest update on the production channel's commit.
    nonisolated static func appMarker(_ builds: [EASBuild], _ groups: [EASUpdateGroup]) -> AppMarker.Candidate? {
        var candidates: [AppMarker.Candidate] = []
        if let build = builds.filter({ $0.profile == "production" && $0.state == .succeeded && $0.commit != nil && !$0.isSimulator }).max(by: { $0.createdAt < $1.createdAt }),
           let commit = build.commit {
            candidates.append(.init(commit: commit, at: build.createdAt, label: "build \(build.appVersion ?? "") (\(build.buildVersion ?? ""))"))
        }
        if let update = groups.first(where: { $0.branch == "production" && $0.commit != nil && !$0.isRollback }), let commit = update.commit {
            candidates.append(.init(commit: commit, at: update.createdAt, label: "update \(update.group.prefix(6))"))
        }
        return AppMarker.newest(candidates)
    }

    nonisolated(unsafe) private static var markerCache: (at: Double, value: [String: (commit: String, at: Double?)])?

    /// The commit on production per backend repository, from Bitbucket's deployments (cached ten minutes;
    /// a repo with no Production environment has none).
    nonisolated static func backendMarkers(_ config: Config) async -> [String: (commit: String, at: Double?)] {
        let now = Date().timeIntervalSince1970
        if let cache = markerCache, now - cache.at < 600 { return cache.value }
        var out: [String: (commit: String, at: Double?)] = [:]
        let workspace = BuildsConfig.current?.bitbucket?.workspace
        for repo in config.releaseRepos where repo.kind == .api {
            guard let ws = repo.workspace ?? workspace,
                  let envs = URL(string: "https://api.bitbucket.org/2.0/repositories/\(ws)/\(repo.name)/environments/?pagelen=50"),
                  let deps = URL(string: "https://api.bitbucket.org/2.0/repositories/\(ws)/\(repo.name)/deployments/?pagelen=50&sort=-state.started_on") else { continue }
            guard case .response(let e, let er) = await BitbucketClient.shared.get(envs, lane: .pipelines, kind: "board environments"), er.statusCode == 200,
                  case .response(let d, let dr) = await BitbucketClient.shared.get(deps, lane: .pipelines, kind: "board deployments"), dr.statusCode == 200,
                  let deploy = BitbucketDeploys.productionDeploy(environments: e, deployments: d) else { continue }
            out[repo.name] = deploy
        }
        markerCache = (now, out)
        return out
    }

    /// One row per repository that has a real production marker; the rest are left out.
    nonisolated static func readRelease(_ config: Config, appMarker: AppMarker.Candidate?, apiMarkers: [String: (commit: String, at: Double?)]) -> [ReleaseRow] {
        config.releaseRepos.compactMap { repo in
            let env = ["HOME": FileManager.default.homeDirectoryForCurrentUser.path, "PATH": "/usr/bin:/bin:/opt/homebrew/bin", "GIT_OPTIONAL_LOCKS": "0"]
            func git(_ args: [String]) -> String? {
                guard let r = runProcess("/usr/bin/git", ["-C", repo.path] + args, environment: env, timeout: 15), r.status == 0 else { return nil }
                return String(decoding: r.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            // The marker: a tag override first, then the real one (the app's production build or update, the
            // backend's production deployment), then any prod-* or v* tag.
            var marker: (ref: String, label: String)?
            if let pattern = repo.tagPattern, let tag = git(["tag", "--list", pattern, "--sort=-creatordate"])?.split(separator: "\n").first.map(String.init) {
                marker = (tag, tag)
            } else if repo.kind == .app, let appMarker {
                marker = (appMarker.commit, "\(appMarker.label) \(appMarker.commit.prefix(7))")
            } else if repo.kind == .api, let found = apiMarkers[repo.name] {
                marker = (found.commit, "prod \(found.commit.prefix(7))")
            } else if repo.tagPattern == nil {
                for pattern in ["prod-*", "v[0-9]*"] {
                    if let tag = git(["tag", "--list", pattern, "--sort=-creatordate"])?.split(separator: "\n").first.map(String.init) { marker = (tag, tag); break }
                }
            }
            guard let marker else { return nil }
            let main = repo.main ?? ["origin/main", "origin/master"].first { git(["rev-parse", "--verify", "--quiet", $0]) != nil }
            guard let main, git(["rev-parse", "--verify", "--quiet", marker.ref + "^{commit}"]) != nil else {
                return ReleaseRow(repo: repo.name, kind: repo.kind, tag: marker.label, ahead: 0, verdict: .noTag, nativeFiles: 0, jsFiles: 0,
                                  note: main == nil ? "no main branch" : "commit not fetched", deployedAt: repo.kind == .api ? apiMarkers[repo.name]?.at : nil)
            }
            let ahead = Int(git(["rev-list", "--count", "\(marker.ref)..\(main)"]) ?? "") ?? 0
            let files = ahead > 0 ? (git(["diff", "--name-only", "\(marker.ref)..\(main)"])?.split(separator: "\n").map(String.init) ?? []) : []
            var deps: Set<String> = []
            for file in files where file == "package.json" || file.hasSuffix("/package.json") {
                if let diff = git(["diff", "-U0", "\(marker.ref)..\(main)", "--", file]) { deps.formUnion(ReleaseCheck.dependencyChanges(inDiff: diff)) }
            }
            let delta = ReleaseCheck.Delta(repo: repo.name, kind: repo.kind, tag: marker.label, ahead: ahead, files: files, dependencyChanges: deps.sorted())
            let verdict = ReleaseCheck.verdict(delta)
            var native = 0, js = 0
            if case let .storeBuild(_, n, j) = verdict { native = n; js = j } else if case let .ota(j) = verdict { js = j }
            return ReleaseRow(repo: repo.name, kind: repo.kind, tag: marker.label, ahead: ahead, verdict: verdict, nativeFiles: native, jsFiles: js, note: nil, deployedAt: repo.kind == .api ? apiMarkers[repo.name]?.at : nil)
        }
    }

    // MARK: Taking results

    private func apply(_ eas: EASRead, _ linear: (issues: [LinearIssue]?, state: BoardSource),
                       _ flags: (dev: [FlagRollout]?, prod: [FlagRollout]?, state: BoardSource), _ release: [ReleaseRow], _ reach: Bool?) {
        if let groups = eas.groups { updates = groups; channelBranches = eas.channels; easUpdatesState = .ok }
        else if let problem = eas.problem { easUpdatesState = .failed(problem) }
        if let subs = eas.submissions { submissions = subs }
        if let insights = eas.insights { self.insights = insights; insightsLabel = eas.label }
        if let issues = linear.issues { self.linear = issues }
        linearState = linear.state
        if let dev = flags.dev { flagsDev = dev }
        if let prod = flags.prod { flagsProd = prod }
        posthogState = flags.state
        self.release = release
        releaseState = release.isEmpty ? .idle : .ok
        reachable = reach
        updatedAt = Date().timeIntervalSince1970
    }

    // MARK: Actions (a confirm sheet first; dry run records instead of sending)

    nonisolated(unsafe) static var forceDryRun = false
    nonisolated(unsafe) static var sent: [String] = []
    nonisolated static var dryRun: Bool { forceDryRun || ProcessInfo.processInfo.environment["AI_NOTCH_BOARD_DRYRUN"] == "1" || isFixtureRun }
    nonisolated static var isFixtureRun: Bool { CommandLine.arguments.contains("--board-preview") }

    func ask(_ kind: BoardPending.Kind) { pending = BoardPending(kind: kind) }
    func cancelPending() { pending = nil }

    /// Rollback candidates: the latest group of a branch and the group before it.
    func rollback(for group: EASUpdateGroup) -> BoardActions.Rollback? {
        // Only the latest production update may be rolled back; a dev or preview branch never.
        guard ProductionUpdates.canRollBack(group, updates: updates, channels: channelBranches),
              let previous = EASBoard.previousGroup(of: group, in: updates) else { return nil }
        let channel = channelBranches.first(where: { $0.value == group.branch })?.key ?? group.branch
        return BoardActions.Rollback(channel: channel, branch: group.branch, fromGroup: group.group, toGroup: previous.group)
    }

    func confirm() {
        guard var p = pending, p.phase == .asking else { return }
        p.phase = .sending
        pending = p
        let kind = p.kind, id = p.id
        Task { [weak self] in
            let result: Result<String, BoardActionError>
            switch kind {
            case .rerun(let r): result = await Self.send(r)
            case .rollback(let r): result = await Self.send(r)
            }
            await MainActor.run {
                guard let self, var now = self.pending, now.id == id else { return }
                switch result {
                case .success(let text): now.phase = .done(text)
                case .failure(let error): now.phase = .failed(error.text)
                }
                self.pending = now
                self.lastFull = 0
                self.refresh(force: true)
            }
        }
    }

    struct BoardActionError: Error { var text: String }

    nonisolated static func send(_ r: BoardActions.Rerun) async -> Result<String, BoardActionError> {
        let url = "\(BitbucketConfig.apiBase)\(r.path)"
        if dryRun {
            sent.append("POST \(url) \(r.bodyJSON)")
            return .success("Dry run: nothing sent")
        }
        guard let write = KeychainItem.read(service: PRReviewAPI.writeService)?.secret else { return .failure(.init(text: "no write token: add it in Setup")) }
        var request = URLRequest(url: URL(string: url)!, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer \(write)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(r.bodyJSON.utf8)
        guard let (data, response) = try? await BuildHTTP.session.data(for: request), let http = response as? HTTPURLResponse else { return .failure(.init(text: "no answer from Bitbucket")) }
        switch http.statusCode {
        case 200, 201: return .success("Started")
        case 401: return .failure(.init(text: "the write token was rejected"))
        case 403: return .failure(.init(text: PRParse.isScopeError(data) ? "the write token lacks the pipeline:write scope" : "not allowed"))
        default: return .failure(.init(text: "Bitbucket answered \(http.statusCode)"))
        }
    }

    nonisolated static func send(_ r: BoardActions.Rollback) async -> Result<String, BoardActionError> {
        if dryRun {
            sent.append("eas " + r.arguments.joined(separator: " "))
            return .success("Dry run: nothing sent")
        }
        return await Task.detached { () -> Result<String, BoardActionError> in
            EASConfig.ensureFolder()
            let (cli, problem) = EASConfig.findCLI()
            guard let cli else { return .failure(.init(text: problem ?? "no eas-cli found")) }
            // The token, when stored, goes in the environment; otherwise the CLI's own login is used.
            let env = EASConfig.environment(token: EASConfig.readToken())
            guard let run = runProcess(cli, r.arguments, environment: env, directory: EASConfig.folder, timeout: 120) else { return .failure(.init(text: "could not run eas-cli")) }
            return run.status == 0 ? .success("Republished") : .failure(.init(text: "eas-cli failed (exit \(run.status))"))
        }.value
    }

    // MARK: Keys (Keychain, written through `security -i` on stdin, never argv)

    /// Stores `secret` under `service`. The secret goes to security's stdin, so it is in no process list.
    nonisolated static func saveKey(service: String, secret: String, account: String = "api-key") -> Bool {
        let value = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'\\"))) == nil,
              KeychainGuard.enter() else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["-i"]
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        input.fileHandleForWriting.write(Data("add-generic-password -U -s \(service) -a \(account) -w \(value)\n".utf8))
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    nonisolated static func hasKey(service: String, account: String? = nil) -> Bool { KeychainItem.read(service: service, account: account) != nil }

    nonisolated static func deleteKey(service: String, account: String? = nil) {
        guard KeychainGuard.enter() else { return }
        _ = runProcess("/usr/bin/security", ["delete-generic-password", "-s", service] + (account.map { ["-a", $0] } ?? []), timeout: 5)
    }
}
