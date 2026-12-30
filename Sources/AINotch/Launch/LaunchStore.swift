import AppKit
import BoardCore
import Combine
import DashCore
import Foundation

/// The health checks' state: the alert rows, the pages' checks and what changed (`checks`), and each source's own read
/// (time, error, cooldown). It reads Datadog (API health), PostHog (old and new app), Expo Observe and, from the
/// stores that already poll them, the monitors, EAS and pull requests. Polls in the background from app start so
/// an alert reaches the notch (through Notifier, locked screen only) and What changed in the same tick.
/// Thresholds, the launch date, the target version and the known hashes are launch.json's.
@MainActor
final class LaunchStore: ObservableObject {
    static let configURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/notch/launch.json")
    static let stateURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/notch/launch-state.json")

    @Published private(set) var configState: Result<LaunchConfig, LaunchConfigError> = .failure(.init("launch.json not read yet"))
    @Published private(set) var reads: [LaunchSource: ReadState] = [:]
    /// The rows the lock-screen alerts follow, over launch.json's own minutes. No page shows them.
    private(set) var rows: [LaunchRow] = []
    /// What the pages show.
    let checks = LaunchChecksFeed()
    @Published private(set) var gate: [LaunchRules.GateItem] = []
    /// The version the release checks are about, and whether some version is already out.
    @Published private(set) var target = ""
    @Published private(set) var isLive = false
    @Published private(set) var now = Date().timeIntervalSince1970

    var config: LaunchConfig? { if case .success(let c) = configState { return c } else { return nil } }

    private weak var model: ReleaseBoardModel?
    private var cancellables = Set<AnyCancellable>()
    private var timer: Timer?

    // What each source last read.
    private var api: APIReading?
    /// The server's last 15 minutes, for the pages only; an answer older than two reads is not used.
    private var sudden: (reading: APIReading, at: Double)?
    private var suddenReading = false
    private var newPH: (events: Int, funnel: [Int])?
    /// The same PostHog read, for the Production page.
    let signIn = ProductionSignInFeed()
    private var observe: LaunchReads.ObserveReading?
    private var readAt: [LaunchSource: Double] = [:]
    private var lastGood: [LaunchSource: Double] = [:]
    private var failures: [LaunchSource: Int] = [:]
    private var failedSince: [LaunchSource: Double] = [:]
    private var failure: [LaunchSource: String] = [:]
    private var inFlight: Set<LaunchSource> = []
    private var nextAt: [LaunchSource: Double] = [:]
    private var holdUntil: [LaunchSource: Double] = [:]
    private var lastManual: [LaunchSource: Double] = [:]
    private var queued: Set<LaunchSource> = []
    private var manualStart: [LaunchSource: Double] = [:]
    private var baseline = LaunchSnapshot()
    /// Which checks were told, kept over a restart of the app.
    private var told = CheckAlerts()
    private static let toldKey = "launch.alertsTold"
    private var hasRows = false
    private var asked = false
    private var started = false

    init(model: ReleaseBoardModel) { self.model = model }

    // MARK: Start

    func start() {
        guard !started, model?.fixture != true else { return }
        started = true
        if let d = UserDefaults.standard.data(forKey: Self.toldKey), let kept = try? JSONDecoder().decode(CheckAlerts.self, from: d) { told = kept }
        loadConfig()
        loadBaseline()
        if let model {
            var feeds: [AnyPublisher<Void, Never>] = [model.board.objectWillChange.map { _ in () }.eraseToAnyPublisher()]
            if let p = model.prod { feeds.append(p.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
            if let r = model.reviews { feeds.append(r.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
            if let b = model.builds { feeds.append(b.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
            Publishers.MergeMany(feeds).debounce(for: .milliseconds(400), scheduler: RunLoop.main)
                .sink { [weak self] in MainActor.assumeIsolated { self?.recompute() } }.store(in: &cancellables)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer?.tolerance = 0.2
        tick()
    }

    func loadConfig() {
        if let data = try? Data(contentsOf: Self.configURL) { configState = LaunchConfig.decode(data) }
        else { configState = .failure(.init("launch.json is not in ~/.claude/notch")) }
        if let c = config { PRRefresh.cooldown = c.polling.refreshCooldownSeconds } else { recompute() }
    }

    // MARK: Schedule

    private func cadence(_ s: LaunchSource, _ c: LaunchConfig) -> Double? {
        switch s {
        case .datadog: c.polling.datadogSeconds
        case .posthogNew: c.polling.posthogSeconds
        case .observe: c.polling.observeSeconds
        default: nil
        }
    }
    private static let own: [LaunchSource] = [.datadog, .posthogNew, .observe]

    private func tick() {
        now = Date().timeIntervalSince1970
        guard let c = config else { return }
        for s in Self.own {
            if inFlight.contains(s) { continue }
            let hold = holdUntil[s] ?? 0
            if now < hold { reads[s] = .cooling(until: hold); continue }
            if queued.contains(s) { queued.remove(s); start(s, c); continue }
            if cadence(s, c) != nil, now >= (nextAt[s] ?? 0) { start(s, c) }
        }
        // A manual read of a store-fed source ends when its store answers.
        for (s, began) in manualStart {
            let done: Bool
            switch s {
            case .eas: done = (model?.board.updatedAt ?? 0) >= began
            case .monitors: done = (model?.prod?.snapshot.monitorsAt ?? 0) >= began
            default: done = true
            }
            if done || now - began > 45 { manualStart[s] = nil; recompute() }
        }
        deriveStates()
        if asked, !isReading { asked = false; publish(c) }
    }

    private func start(_ s: LaunchSource, _ c: LaunchConfig) {
        inFlight.insert(s)
        reads[s] = .reading
        let host = ReleaseBoardStore.config()
        Task { @MainActor in
            switch s {
            case .datadog:
                guard let prod = model?.prod else { finish(s, error: "Datadog is not set up", retry: nil); return }
                let r = await LaunchReads.api(c, prod: prod)
                if let v = r.value { api = v }
                finish(s, error: r.error, retry: r.retryAfter)
                if r.error == nil { readSudden(c, prod) }
            case .posthogNew:
                let r = await LaunchReads.newAppPostHog(c, config: host)
                if let v = r.value { newPH = v }
                signIn.take(events: c.newApp.funnel, people: r.value?.funnel, failure: r.error, now: Date().timeIntervalSince1970)
                finish(s, error: r.error, retry: r.retryAfter)
            case .observe:
                let builds = buildLites()
                let target = LaunchRules.target(builds: builds, c)
                let r = await LaunchReads.observe(c, candidates: [target] + LaunchRules.productionVersions(builds).filter { $0 != target })
                if let v = r.value { observe = v }
                finish(s, error: r.error, retry: r.retryAfter)
            default: inFlight.remove(s)
            }
        }
    }

    /// The 15-minute look, after the alerts' own read ended and never in its way: that one waits for nothing here, and
    /// what this one answers never reaches an alert. An answer that did not come is simply not used.
    private func readSudden(_ c: LaunchConfig, _ prod: ProdStore) {
        guard !suddenReading, c.api.windowMinutes > LaunchChecks.suddenMinutes else { return }
        suddenReading = true
        Task { @MainActor in
            let r = await LaunchReads.sudden(c, prod: prod)
            suddenReading = false
            guard let r else { return }
            sudden = (r, Date().timeIntervalSince1970)
            if let c = config { publish(c) }
        }
    }

    private func finish(_ s: LaunchSource, error: String?, retry: Double?) {
        inFlight.remove(s)
        let t = Date().timeIntervalSince1970
        if let error {
            failures[s, default: 0] += 1
            failure[s] = error
            if failedSince[s] == nil { failedSince[s] = t }
            reads[s] = .failed(since: failedSince[s] ?? t, text: error, lastGood: lastGood[s])
            if let retry { holdUntil[s] = t + retry; reads[s] = .cooling(until: t + retry) }
            // A failed read is tried again sooner than the usual pace (at most 15 s), never faster.
            nextAt[s] = t + min(15, config.flatMap { cadence(s, $0) } ?? 60)
        } else {
            failures[s] = 0; failure[s] = nil; failedSince[s] = nil; holdUntil[s] = nil
            readAt[s] = t; lastGood[s] = t
            reads[s] = .read(t)
            nextAt[s] = t + (config.flatMap { cadence(s, $0) } ?? 60)
        }
        recompute()
    }

    // MARK: Refresh

    /// The toolbar's Refresh: every source now. A source inside its cooldown shows the countdown and reads at zero.
    func refreshAll() {
        loadConfig()
        guard let c = config else { return }
        asked = true
        let cool = c.polling.refreshCooldownSeconds
        let t = Date().timeIntervalSince1970
        for s in LaunchSource.allCases { manual(s, cool: cool, t: t) }
        publish(c)
    }

    private func manual(_ s: LaunchSource, cool: Double, t: Double) {
        if let last = lastManual[s], t - last < cool {
            reads[s] = .cooling(until: last + cool)
            queuedManual.insert(s)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(last + cool - t + 0.05))
                guard let self, self.queuedManual.remove(s) != nil else { return }
                self.manual(s, cool: cool, t: Date().timeIntervalSince1970)
            }
            return
        }
        lastManual[s] = t
        guard let c = config else { return }
        switch s {
        case .monitors:
            guard let prod = model?.prod else { return }
            manualStart[s] = t; reads[s] = .reading; prod.recheck()
        case .datadog, .posthogNew, .observe:
            if inFlight.contains(s) { return }
            holdUntil[s] = nil
            start(s, c)
        case .eas:
            guard manualStart[s] == nil else { return }
            manualStart[s] = t; reads[s] = .reading
            // Linear's issues come with the same read.
            model?.board.refresh(force: true)
            model?.builds?.refreshEASNow()
        case .linear: break
        case .prs: model?.reviews?.refreshNow(repoKey: nil)
        case .usage: model?.sessions?.rescanUsage()
        }
        model?.app.refresh()
    }
    private var queuedManual: Set<LaunchSource> = []

    // MARK: Store-fed read states

    private func deriveStates() {
        guard let model else { return }
        let t = now
        func put(_ s: LaunchSource, _ state: ReadState) { if manualStart[s] == nil, reads[s] != state { reads[s] = state } }
        switch model.board.easUpdatesState {
        case .failed(let why): put(.eas, .failed(since: model.board.updatedAt > 0 ? model.board.updatedAt : t, text: why, lastGood: model.board.updatedAt > 0 ? model.board.updatedAt : nil))
        case .needsKey, .signInEnded, .outdated: put(.eas, .failed(since: t, text: "EAS needs a sign-in", lastGood: nil))
        default: if model.board.updatedAt > 0 { put(.eas, .read(model.board.updatedAt)) }
        }
        if let prod = model.prod {
            let at = prod.snapshot.monitorsAt
            if let why = prod.greyReason {
                if prod.snapshot.access == .ok, at == 0, prod.snapshot.problem == nil { put(.monitors, .reading) }
                else { put(.monitors, .failed(since: at > 0 ? at : t, text: why, lastGood: at > 0 ? at : nil)) }
            } else { put(.monitors, .read(at)) }
        }
    }

    // MARK: Rows

    /// The Prod chip's own monitors, so the checks, the alerts and the chip count one list; nil while they are not read.
    private var monitors: (list: [MonitorLite], total: Int)? {
        guard let prod = model?.prod, prod.greyReason == nil else { return nil }
        return (prod.snapshot.allMonitors.map { MonitorLite(name: $0.name, status: $0.status, tags: $0.tags) }, prod.snapshot.monitorTotal)
    }

    private func buildLites() -> [BuildLite] {
        (model?.board.easBuilds() ?? []).map { BuildLite(platform: $0.platform, profile: $0.profile, version: $0.appVersion, commit: $0.commit, finished: $0.state == .succeeded, createdAt: $0.createdAt) }
    }

    private var commitAnswers = CommitAnswers()
    /// Whether the gate's commit is in a build, from what git said before. Git itself runs in the background, and what it answers is worked in then.
    private func gateCommit(_ commit: String, in build: String, repo: String?, now t: Double) -> CommitAnswers.Answer {
        guard let repo, !commit.isEmpty, !build.isEmpty else { return .known(nil) }
        let pair = CommitAnswers.Pair(commit: commit, build: build, repo: repo)
        let look = commitAnswers.look(pair, now: t)
        if look.ask {
            Task.detached(priority: .utility) { [weak self] in
                let met = LaunchReads.commitInBuild(gate: commit, build: build, repoPath: repo)
                await self?.tookGateCommit(pair, met)
            }
        }
        return look.answer
    }
    private func tookGateCommit(_ pair: CommitAnswers.Pair, _ met: Bool?) {
        if commitAnswers.take(pair, met, now: Date().timeIntervalSince1970) { recompute() }
    }

    func recompute() {
        guard let model, let c = config else {
            rows = []
            var none = LaunchChecksFeed.Reading()
            if case .failure(let why) = configState { none.problem = why.text }
            checks.take(none)
            return
        }
        let t = Date().timeIntervalSince1970
        now = t
        deriveStates()
        let monitors = self.monitors
        let builds = buildLites()
        // The board keeps submissions of production builds only.
        let subsRead = model.board.submissionsRead
        let subs = model.board.submissions.map { SubmissionLite(platform: $0.platform, status: $0.status, version: $0.version) }
        let repo = ReleaseBoardStore.config().releaseRepos.first { $0.kind == .app }?.path
        // No builds yet means the build list has not answered: judging then would call every version missing.
        let easRead = model.board.updatedAt > 0 && !builds.isEmpty
        let version = LaunchRules.target(builds: builds, c)
        if version != target { target = version }
        let live = LaunchRules.isLive(builds: builds, submissions: subs, now: Date(), c)
        if live != isLive { isLive = live }
        var built: [LaunchRow] = []
        if easRead {
            var isAsking = false
            let inBuild = { (build: String) -> Bool? in
                switch self.gateCommit(c.buildCommit, in: build, repo: repo, now: t) { case .known(let met): return met; case .asking: isAsking = true; return nil }
            }
            let items = LaunchRules.gate(builds: builds, submissions: subs, submissionsRead: subsRead, c, commitInBuild: inBuild)
            let release = LaunchRules.release(builds: builds, submissions: subs, submissionsRead: subsRead, now: Date(), c, commitInBuild: inBuild)
            // Git has not answered for a new build yet: the last reading stays, never a check that reads as open for a moment.
            if !isAsking, items != gate { gate = items }
            if let r = isAsking ? rows.first(where: { $0.id == .release }) : release { built.append(r) }
        } else if !gate.isEmpty { gate = [] }
        built.append(LaunchRules.api(api, c))
        let obsRead = observe == nil ? nil : app, phRead = newPH == nil ? nil : app
        built.append(LaunchRules.newStability(obsRead, c))
        built.append(LaunchRules.newSpeed(obsRead, c))
        built.append(LaunchRules.funnel(phRead, c))
        built.append(LaunchRules.push(monitors?.list, c))
        built.append(LaunchRules.monitors(monitors?.list, total: monitors?.total, c))
        // A source that failed twice in a row: its rows go grey, "stale since".
        built = built.map { row in
            guard (failures[row.source] ?? 0) >= 2 || (row.source == .monitors && monitors == nil && (model.prod?.snapshot.monitorsAt ?? 0) > 0), case .failed(let since, _, _)? = reads[row.source] else { return row }
            var r = row; r.hue = .grey; r.value = "Stale since \(Self.clock(since))"; r.headline = "\(row.id.shortName) is not read"; return r
        }
        built = Self.merged(built)
        let ordered = LaunchRow.order(built)
        if ordered != rows { rows = ordered }
        publish(c)
        // The first pass is made before anything was read.
        if hasRows { alert(ordered, now: t) }
        hasRows = true
    }

    // MARK: The pages' checks

    private var app: NewAppReading? {
        observe == nil && newPH == nil ? nil : NewAppReading(
            observeUsers: observe?.users ?? 0, observeEvents: observe?.events ?? 0, errorUsers: observe?.errorUsers, coldP90: observe?.coldP90, ttiP90: observe?.ttiP90,
            posthogEvents: newPH?.events ?? 0, funnel: newPH?.funnel ?? [], version: observe?.version)
    }

    /// Why a source's values are not shown; nil when they are. One missed answer keeps the last values, as the rows do.
    private func gap(_ s: LaunchSource, _ prod: ProdStore?, _ board: ReleaseBoardStore) -> LaunchGap? {
        switch s {
        case .datadog, .monitors:
            guard let prod, prod.snapshot.access == .ok else { return .setup }
            if s == .monitors {
                guard let why = prod.greyReason else { return nil }
                return prod.snapshot.monitorsAt == 0 && prod.snapshot.problem == nil ? .reading : .failed(prod.snapshot.problem?.text ?? why)
            }
        case .eas:
            switch board.easUpdatesState {
            case .needsKey, .signInEnded, .outdated: return .setup
            case .failed(let why): return .failed(why)
            default: return board.updatedAt > 0 && !board.easBuilds().isEmpty ? nil : .reading
            }
        default: break
        }
        guard (failures[s] ?? 0) >= 2 || lastGood[s] == nil else { return nil }
        return failure[s].map(LaunchGap.of) ?? .reading
    }

    private var isReading: Bool {
        !inFlight.isEmpty || !manualStart.isEmpty || !queuedManual.isEmpty
    }

    /// Judges the checks once for every page, and says what changed.
    private func publish(_ c: LaunchConfig) {
        guard let model else { return }
        let t = Date().timeIntervalSince1970
        var i = LaunchCheckInput()
        for s in [LaunchSource.datadog, .monitors, .posthogNew, .observe, .eas] { i.gaps[s] = gap(s, model.prod, model.board) }
        if i.gaps[.datadog] == nil {
            i.server = api
            if let sudden, t - sudden.at < 2 * c.polling.datadogSeconds + 60 { i.sudden = sudden.reading }
        }
        if i.gaps[.observe] == nil, observe != nil { i.app = app }
        if i.gaps[.posthogNew] == nil, newPH != nil { i.people = app }
        if i.gaps[.monitors] == nil, let m = monitors { i.monitors = m.list; i.monitorTotal = m.total }
        i.hasRelease = c.launchStart() != nil
        if i.gaps[.eas] == nil, let row = rows.first(where: { $0.id == .release }) { i.release = (row, LaunchRules.releaseTitle(gate, target: target)) }
        let made = LaunchChecks.make(i, c)
        let snapshot = currentSnapshot(made, model: model, now: t)
        if baseline.at == 0, made.contains(where: { $0.hue != .grey }) { baseline = snapshot; saveBaseline() }
        let shown = [(LaunchSource.datadog, lastGood[.datadog]), (.posthogNew, lastGood[.posthogNew]), (.observe, lastGood[.observe]), (.monitors, model.prod?.snapshot.monitorsAt), (.eas, model.board.updatedAt)]
            .compactMap { i.gaps[$0.0] == nil ? $0.1 : nil }.filter { $0 > 0 }
        checks.take(.init(checks: made, changes: LaunchChanges.diff(old: baseline, new: snapshot, checks: made), since: baseline.at, readAt: shown.min() ?? 0, reading: asked && isReading))
    }

    /// Identical "waiting" rows of the new app fold into one (Fable b5).
    private static func merged(_ rows: [LaunchRow]) -> [LaunchRow] {
        let waiting = rows.filter { $0.value == "Waiting for first production events" }
        guard waiting.count > 1 else { return rows }
        var first = waiting[0]
        first.id = .newStability
        first.value = "Waiting for first production events"
        first.rule = "New app, production: " + waiting.map { $0.id.name.replacingOccurrences(of: ", new", with: "") }.joined(separator: ", ") + " · rules on hover"
        let keep = rows.filter { $0.value != "Waiting for first production events" }
        return keep + [first]
    }

    private func currentSnapshot(_ checks: [LaunchCheck], model: ReleaseBoardModel, now t: Double) -> LaunchSnapshot {
        var s = LaunchSnapshot(at: t)
        for r in checks { s.hues[r.id.rawValue] = r.hue.rawValue; s.values[r.id.rawValue] = r.value }
        for b in model.board.easBuilds() where b.profile == "production" && b.state == .succeeded {
            s.builds[b.id] = "\(b.platform == "ios" ? "iPhone" : "Android") build: \(b.appVersion ?? "?")\(b.buildVersion.map { " (\($0))" } ?? "")"
        }
        for f in model.board.flagsProd { s.flags[f.key] = f.active }
        for m in monitors?.list ?? [] { s.monitors[m.name] = m.status }
        return s
    }

    // MARK: Alerts

    private func alert(_ rows: [LaunchRow], now t: Double) {
        guard model?.fixture != true else { return }
        var next = told
        for r in rows where next.take(r.id.rawValue, r.hue, now: t, canPost: Notifier.mayPostAlerts) {
            Notifier.shared.postLaunch(id: "\(r.id.rawValue)-\(r.hue.rawValue)", title: (isLive ? "App" : "Launch") + (r.hue == .bad ? ": act now" : ": watch"), body: "\(r.id.name): \(r.value)")
        }
        guard next != told else { return }
        told = next
        if let d = try? JSONEncoder().encode(next) { UserDefaults.standard.set(d, forKey: Self.toldKey) }
    }

    // MARK: Looked-at baseline

    /// The dashboard closed: what changed counts from now.
    func markSeen() {
        guard let model else { return }
        let snap = currentSnapshot(checks.last.checks, model: model, now: Date().timeIntervalSince1970)
        guard !snap.hues.isEmpty else { return }
        baseline = snap
        saveBaseline()
        var next = checks.last
        next.since = baseline.at; next.changes = []
        checks.take(next)
    }

    private func loadBaseline() {
        if let d = try? Data(contentsOf: Self.stateURL), let s = try? JSONDecoder().decode(LaunchSnapshot.self, from: d) { baseline = s }
    }
    private func saveBaseline() {
        guard model?.fixture != true else { return }
        if let d = try? JSONEncoder().encode(baseline) { try? d.write(to: Self.stateURL, options: .atomic) }
    }

    static func clock(_ t: Double) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f.string(from: Date(timeIntervalSince1970: t))
    }
}
