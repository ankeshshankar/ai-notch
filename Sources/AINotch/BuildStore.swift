import AppKit
import DashCore
import Foundation

/// A link from one run to the other source's: by the ` bb:ws/repo#n` the EAS build's message
/// carries, or by the same commit at the right time.
struct BuildLink: Equatable, Hashable {
    var label: String
    var url: URL
}

/// One build or pipeline run, whichever source it came from.
struct BuildRow: Identifiable, Equatable {
    enum Source: String { case eas, bitbucket }

    var id: String
    var source: Source
    var state: BuildState
    var title: String
    var detail: String?
    /// Why it failed, in a line.
    var failure: String?
    /// "ios" or "android" for an EAS build.
    var platform: String?
    var chips: [String]
    var startedAt: Double
    var finishedAt: Double?
    var url: URL
    var links: [BuildLink]
    var steps: [PipelineStep]
    var isUnseen: Bool
    /// Started by me: a Bitbucket run whose creator is the token's owner; an EAS build linked to
    /// one of those, or started from the CLI's login (weak: that account may be shared).
    var isMine = false
    /// What a saved mute names: "ws/repo" for a Bitbucket run, "eas" for an EAS build; and its name for the user.
    var muteKey = ""
    var muteName = ""
    var branch: String?
    /// Paused or halted with nothing moving for two hours.
    var isStale = false
    /// A newer run on the same branch or pull request exists.
    var isSuperseded = false
}

/// Both sources, merged for the notch and the dashboard: which runs show, the links between them, what was seen,
/// the notifications, and Copy failure. Fetching happens in the sources, off the main thread;
/// this only takes their snapshots, and publishes when what shows changed.
@MainActor
final class BuildStore: ObservableObject {
    @Published private(set) var eas = EASSnapshot() { didSet { keptRuns = nil } }
    @Published private(set) var bitbucket = BitbucketSnapshot() { didSet { keptRuns = nil } }
    /// My runs that show, in order.
    @Published private(set) var rows: [BuildRow] = []
    /// Everyone's runs that show.
    private(set) var rowsAnyScope: [BuildRow] = []
    /// The runs whose failure is being read for the clipboard.
    private var copying: Set<String> = []
    @Published private(set) var prefs = PipelinePrefs.load() { didSet { keptRuns = nil } }
    @Published private(set) var health = ServiceHealth()
    /// Which sources builds.json sets up (or a preview's fixtures stand in for): only those run
    /// and show.
    @Published private(set) var easOn = false { didSet { keptRuns = nil } }
    @Published private(set) var bitbucketOn = false { didSet { keptRuns = nil } }

    /// A finished run shows this long; a failure stays until the notch has been opened.
    static let recentFor: Double = 180
    /// A stale waiting run (the newest on its branch) shows for a week.
    static let waitingFor: Double = 7 * 86_400

    private let isPreview = CommandLine.arguments.contains("--preview")
    private var easSource: EASSource?
    private var bitbucketSource: BitbucketSource?
    private var statusPoller: ServiceStatusPoller?
    private var fixtures: BuildFixtures?
    private var seen: Set<String> = []
    /// Failures shown while the notch is open stay until it closes, though now seen.
    private var held: Set<String> = []
    private var isOpen = false
    /// When each source's first snapshot came: what finished before it is history, not news.
    private var baseline: [BuildRow.Source: Double] = [:]
    private var known: [String: BuildState] = [:]
    private var notified: Set<String> = []
    /// Runs whose finish was actually posted as a notification (a subset of `notified`).
    private var posted: Set<String> = []
    /// Whether one of my Bitbucket pipelines runs or is queued, as last told.
    private var myPipelineRunning = false
    /// Told when that changes: the pull-request lane reads its review lists less often meanwhile.
    var onMyPipelineRunning: ((Bool) -> Void)?
    private var timer: Timer?
    /// When the last Bitbucket snapshot came (the source sends one at least every minute while it
    /// polls), and the EAS boost last sent: a stale snapshot never keeps EAS fast.
    private var bitbucketTakenAt: Double = 0
    private var boostSent: (reason: String?, at: Double) = (nil, 0)
    private var mainTime: Double = 0
    private var mainCount = 0
    private var reportedAt = Date().timeIntervalSince1970

    /// Runs that are really running or queued: what the live line and the spinner count.
    var activeCount: Int { rows.filter { $0.state.isRunning }.count }
    var hasUnseenFailure: Bool { rows.contains { $0.isUnseen } }
    var hasActive: Bool { rows.contains { $0.state.isRunning } }

    func start() {
        Notifier.shared.onBuild = { [weak self] id, action in self?.notificationAction(id, action) }
        if isPreview, let fixtures = BuildFixtures.load() {
            self.fixtures = fixtures
            fixtures.start { [weak self] eas, bitbucket, health in
                guard let self else { return }
                if let eas { self.take(eas: eas) }
                if let bitbucket { self.take(bitbucket: bitbucket) }
                if let health { self.health = health; self.recompute() }
            }
        }
        startConfigured()
        // Visibility moves with the clock (recent runs drop after three minutes).
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let started = Date()
                self?.startConfigured()
                self?.recompute()
                self?.measure(started)
            }
        }
        timer?.tolerance = 0.5
    }

    /// Starts each source once builds.json sets it up (checked every few seconds, so a file
    /// written while the app runs takes effect without a restart). A source whose part leaves
    /// the file stops reading by itself and empties; it is hidden here.
    private func startConfigured() {
        let config = BuildsConfig.current
        let eas = fixtures?.hasEAS == true || config?.eas != nil
        let bitbucket = fixtures?.hasBitbucket == true || config?.bitbucket != nil
        if eas != easOn { easOn = eas }
        if bitbucket != bitbucketOn { bitbucketOn = bitbucket }
        if eas, easSource == nil, fixtures?.hasEAS != true {
            let source = EASSource { [weak self] snapshot in
                Task { @MainActor in self?.take(eas: snapshot) }
            }
            easSource = source
            source.start()
        }
        if bitbucket, bitbucketSource == nil, fixtures?.hasBitbucket != true {
            let source = BitbucketSource { [weak self] snapshot in
                Task { @MainActor in self?.take(bitbucket: snapshot) }
            }
            bitbucketSource = source
            let muted = prefs.muted
            let open = isOpen
            Task {
                await source.setMuted(muted)
                if open { await source.setPanelOpen(true) }
                await source.start()
            }
        }
        if eas || bitbucket, statusPoller == nil, fixtures?.hasHealth != true {
            let poller = ServiceStatusPoller { [weak self] health in
                Task { @MainActor in
                    self?.health = health
                    self?.recompute()
                }
            }
            statusPoller = poller
            poller.start()
        }
    }

    /// The dashboard's Refresh: the EAS builds are read at the next poll, whatever their pace.
    func refreshEASNow() { easSource?.refreshSoon() }

    /// The notch opened: failures on show count as seen, and stale data is refreshed. Pinned open
    /// with the pointer away (`looking: false`), the sources read as for an open notch but
    /// nothing counts as seen.
    func panelOpened(looking: Bool = true) {
        isOpen = looking
        if looking {
            held = Set(rows.filter { $0.state == .failed }.map(\.id))
            seen.formUnion(held)
        }
        easSource?.refreshSoon()
        if let bitbucketSource { Task { await bitbucketSource.setPanelOpen(true) } }
        recompute()
    }

    /// Pinned open, the pointer left: what was held lets go as when the notch closes, and a
    /// failure that arrives now stays unseen (its ✕ in the wing) until the pointer comes back.
    /// The sources keep reading as for an open notch.
    func lookedAway() {
        isOpen = false
        held = []
        recompute()
    }

    func panelClosed() {
        isOpen = false
        held = []
        if let bitbucketSource { Task { await bitbucketSource.setPanelOpen(false) } }
        recompute()
    }

    /// Setup's Check Again.
    func recheckBitbucket() {
        BuildsConfig.reload()
        startConfigured()
        if let bitbucketSource { Task { await bitbucketSource.recheckToken() } }
    }

    func open(_ url: URL) {
        SafeLink.open(url, for: .anyKnown)
    }

    // MARK: Preferences

    func setScope(_ scope: PipelinePrefs.Scope) {
        prefs.scope = scope
        prefs.save()
        recompute()
    }

    // MARK: Snapshots

    /// For the checks: a store that holds these runs under these saved choices, and reads nothing.
    static func sample(_ snapshot: BitbucketSnapshot, prefs: PipelinePrefs) -> BuildStore {
        let store = BuildStore()
        store.prefs = prefs
        store.bitbucketOn = true
        store.take(bitbucket: snapshot)
        return store
    }

    private func take(eas snapshot: EASSnapshot) {
        let started = Date()
        if snapshot != eas { eas = snapshot }
        if snapshot.fetchedAt > 0 { noteTransitions(.eas, items: snapshot.builds.map { ("eas:\($0.id)", $0.state, $0.completedAt) }) }
        recompute()
        measure(started)
    }

    private func take(bitbucket snapshot: BitbucketSnapshot) {
        let started = Date()
        if snapshot != bitbucket { bitbucket = snapshot }
        bitbucketTakenAt = Date().timeIntervalSince1970
        if snapshot.fetchedAt > 0 { noteTransitions(.bitbucket, items: snapshot.runs.map { ("bb:\($0.id)", $0.state, $0.completedAt) }) }
        // A running pipeline may start an EAS build: EAS reads its list more often meanwhile.
        easSource?.setOthersActive(snapshot.runs.contains { $0.state.isRunning })
        let mineRunning = snapshot.runs.contains { $0.state.isRunning && snapshot.owner?.owns($0) == true }
        if mineRunning != myPipelineRunning {
            myPipelineRunning = mineRunning
            onMyPipelineRunning?(mineRunning)
        }
        recompute()
        measure(started)
    }

    /// Finishes since the last snapshot (by row id), once each: notified when it is mine (passed
    /// and failed, while the screen is locked), and failures marked unseen. The first snapshot
    /// is history: only failures from the last few minutes count as unseen, and nothing is
    /// notified.
    private func noteTransitions(_ source: BuildRow.Source, items: [(String, BuildState, Double?)]) {
        let now = Date().timeIntervalSince1970
        let first = baseline[source] == nil
        if first { baseline[source] = now }
        for (id, state, finishedAt) in items {
            let before = known[id]
            known[id] = state
            guard state == .succeeded || state == .failed, !notified.contains(id) else { continue }
            notified.insert(id)
            if first {
                if (finishedAt ?? 0) < now - Self.recentFor { seen.insert(id) }
                continue
            }
            let isNews = before?.isActive == true || (before == nil && (finishedAt ?? now) >= (baseline[source] ?? now) - 60)
            if isNews { notify(id) }
        }
    }

    private func notify(_ id: String) {
        let rows = allRows(now: Date().timeIntervalSince1970)
        // "All" is for looking: only my own runs notify (and sound).
        guard let row = rows.first(where: { $0.id == id }), row.isMine, !prefs.muted.contains(row.muteKey) else { return }
        let failed = row.state == .failed
        SoundPlayer.shared.play(failed ? .buildFailed : .buildPassed)
        guard Notifier.shared.isScreenLocked || (isPreview && CommandLine.arguments.contains("--notify-unlocked")) else { return }
        posted.insert(id)
        let source = row.source == .eas ? "EAS build" : "Bitbucket pipeline"
        Notifier.shared.postBuild(id: id, title: "\(source) \(failed ? "failed" : "passed")",
                                  subtitle: ([row.title] + row.chips.prefix(1)).joined(separator: " · "),
                                  body: failed ? (row.failure ?? row.detail ?? "") : (row.detail ?? "Took \(elapsed((row.finishedAt ?? row.startedAt) - row.startedAt))"),
                                  failed: failed)
    }

    /// Whether Pipelines posted this run's finish: the pull-request lane then does not announce
    /// the same failed build again.
    func hasNotified(_ ref: PipelineRef) -> Bool {
        posted.contains("bb:\(ref.key)")
    }

    /// The uuid of a Bitbucket run Pipelines holds, if it still does.
    func runUUID(_ ref: PipelineRef) -> String? {
        bitbucket.runs.first { $0.ref == ref }?.uuid
    }

    private func notificationAction(_ id: String, _ action: Notifier.BuildAction) {
        let row = allRows(now: Date().timeIntervalSince1970).first { $0.id == id }
        switch action {
        case .open: if let row { open(row.url) }
        case .copy: if let row { copyFailure(row) }
        }
    }

    // MARK: Rows

    private func recompute() {
        let now = Date().timeIntervalSince1970
        var all = allRows(now: now)
        // A failure that arrives while the notch is open is seen there and then.
        if isOpen {
            let shown = all.filter { $0.isUnseen }.map(\.id)
            if !shown.isEmpty {
                seen.formUnion(shown)
                held.formUnion(shown)
                all = allRows(now: now)
            }
        }
        let shown = all.filter { show($0, now: now) }
        let unmuted = shown.filter { !prefs.muted.contains($0.muteKey) }
        func order(_ a: BuildRow, _ b: BuildRow) -> Bool {
            func rank(_ r: BuildRow) -> Int {
                switch r.state {
                case .running: return 0
                case .queued: return 1
                case .failed: return r.isUnseen ? 2 : 4
                case .paused: return r.isStale ? 5 : 3
                default: return 4
                }
            }
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            return (a.finishedAt ?? a.startedAt) > (b.finishedAt ?? b.startedAt)
        }
        rowsAnyScope = unmuted.sorted(by: order)
        let ordered = prefs.scope == .all ? rowsAnyScope : rowsAnyScope.filter(\.isMine)
        if ordered != rows { rows = ordered }
        sendBoost(now: now)
    }

    // MARK: EAS while my pipeline runs

    /// Tells EAS when one of my pipelines is running or queued, so a build it queues shows within
    /// about 25 s: on a change, and every 30 s while it holds (EAS lets it lapse after two
    /// minutes without word). Never waits on either source.
    private func sendBoost(now: Double) {
        guard let easSource else { return }
        let reason = Self.boostReason(bitbucket, muted: prefs.muted, now: now,
                                      fresh: fixtures?.hasBitbucket == true || now - bitbucketTakenAt < 300,
                                      easRepos: Set(eas.builds.compactMap { $0.pipeline.map { "\($0.workspace)/\($0.repo)" } }))
        guard reason != boostSent.reason || (reason != nil && now - boostSent.at >= 30) else { return }
        boostSent = (reason, now)
        easSource.setPipelineBoost(reason)
    }

    /// My running or queued pipeline (not paused or stale), from a fresh snapshot of a healthy
    /// source, in an unmuted repository, unless EAS itself is muted: the one most likely to start
    /// an EAS build first (its step or selector says EAS, or its repository ("ws/repo") is in
    /// `easRepos`, those whose pipelines EAS builds name), as a few words for the log.
    nonisolated static func boostReason(_ snapshot: BitbucketSnapshot, muted: Set<String>, now: Double, fresh: Bool,
                                        easRepos: Set<String> = []) -> String? {
        guard fresh, snapshot.status == nil, !muted.contains("eas"), let owner = snapshot.owner else { return nil }
        let mine = snapshot.runs.filter {
            $0.state.isRunning && owner.owns($0) && !muted.contains("\($0.ref.workspace)/\($0.ref.repo)")
        }
        guard !mine.isEmpty else { return nil }
        func easLike(_ text: String?) -> Bool {
            guard let text else { return false }
            return text.range(of: #"(?i)(^|[^a-z])eas([^a-z]|$)"#, options: .regularExpression) != nil
        }
        if let run = mine.first(where: { easLike($0.runningStep?.name) || easLike($0.selector) }) {
            let what = easLike(run.runningStep?.name) ? "step \(run.runningStep?.name ?? "")" : run.selector ?? ""
            return "\(run.ref.repo) #\(run.ref.number), \(what)"
        }
        if let run = mine.first(where: { easRepos.contains("\($0.ref.workspace)/\($0.ref.repo)") }) {
            return "\(run.ref.repo) #\(run.ref.number)"
        }
        let run = mine[0]
        return "\(run.ref.repo) #\(run.ref.number), \(run.state.rawValue)"
    }

    /// Running and queued runs, waiting ones (a stale one only while it is the newest on its
    /// branch, for a week), anything that finished in the last three minutes, and a failure not yet
    /// seen.
    private func show(_ row: BuildRow, now: Double) -> Bool {
        switch row.state {
        case .running, .queued: return true
        case .paused: return !row.isSuperseded && (!row.isStale || now - row.startedAt < Self.waitingFor)
        case .failed: return now - (row.finishedAt ?? now) < Self.recentFor || row.isUnseen || held.contains(row.id)
        default: return now - (row.finishedAt ?? now) < Self.recentFor
        }
    }

    /// Every run both sources know, for the shared counts (`WorkCounts`). A muted repository is left out, as in the rows. Kept
    /// until something they are made from changes: the closed notch asks on every refresh.
    func workRuns(now: Double) -> [WorkRun] {
        if let keptRuns { return keptRuns }
        let made = makeWorkRuns(now: now)
        keptRuns = made
        return made
    }

    private var keptRuns: [WorkRun]?

    private func makeWorkRuns(now: Double) -> [WorkRun] {
        let rows = Dictionary(allRows(now: now).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func tests(_ s: BuildState) -> WorkTests {
            switch s { case .succeeded: .passed; case .failed: .failed; case .canceled: .stopped; case .queued, .running, .paused: .running }
        }
        var out: [WorkRun] = []
        for run in bitbucketOn ? bitbucket.runs : [] {
            guard let row = rows["bb:\(run.id)"], !prefs.muted.contains(row.muteKey) else { continue }
            let repo = "\(run.ref.workspace)/\(run.ref.repo)"
            out.append(WorkRun(id: run.id, repo: repo, title: row.title, mine: row.isMine, lane: "\(repo)|\(run.refKey)", branch: run.branch, pullRequest: run.pullRequest, state: tests(run.state),
                               kind: run.selectorKey.lowercased().contains("deploy") ? .deploy : .tests, startedAt: run.createdAt, finishedAt: run.completedAt))
        }
        let runs = out
        for build in easOn && !prefs.muted.contains("eas") ? eas.builds : [] {
            guard let row = rows["eas:\(build.id)"] else { continue }
            // The pipeline that started it: named in its message, else the run whose page the row links to.
            let from = build.pipeline.map { [$0.key] } ?? runs.filter { run in row.links.contains { $0.label == "#\(run.id.split(separator: "#").last ?? "")" } }.map(\.id)
            out.append(WorkRun(id: row.id, repo: "eas", title: row.title, mine: row.isMine, lane: "eas|\(build.historyKey)", state: tests(build.state), kind: .build,
                               startedAt: build.createdAt, finishedAt: build.completedAt, startedBy: from))
        }
        return out
    }

    /// Every run both sources know, as rows, with the links between them.
    private func allRows(now: Double) -> [BuildRow] {
        var easLinks: [String: [BuildLink]] = [:]
        var runLinks: [String: [BuildLink]] = [:]
        var linkedRuns: [String: [String]] = [:]
        let runs = bitbucketOn ? bitbucket.runs : []
        let builds = easOn ? eas.builds : []
        let owner = bitbucket.owner
        let mineRuns = Set(runs.filter { owner?.owns($0) == true }.map(\.id))
        for build in builds {
            let label = "EAS \(build.platformName)"
            if let ref = build.pipeline {
                easLinks[build.id] = [BuildLink(label: "#\(ref.number)", url: BitbucketConfig.runURL(ref))]
                linkedRuns[build.id] = [ref.key]
                if runs.contains(where: { $0.id == ref.key }) {
                    runLinks[ref.key, default: []].append(BuildLink(label: label, url: build.url))
                }
            } else if let commit = build.commit,
                      let run = runs.filter({ $0.commit == commit && build.createdAt >= $0.createdAt - 60 && build.createdAt <= ($0.completedAt ?? now) + 120 })
                          .min(by: { abs(build.createdAt - $0.createdAt) < abs(build.createdAt - $1.createdAt) }) {
                easLinks[build.id] = [BuildLink(label: "#\(run.ref.number)", url: run.url)]
                linkedRuns[build.id] = [run.id]
                runLinks[run.id, default: []].append(BuildLink(label: label, url: build.url))
            }
        }
        var rows: [BuildRow] = []
        for build in builds {
            let id = "eas:\(build.id)"
            let message = build.message.map(PipelineRef.strip)?.nonEmpty ?? build.commitMessage.map { String($0.split(separator: "\n").first ?? "") }
            let localMine = build.actorKind == "User" && build.actor != nil && build.actor == eas.cliUser
            let mine = (linkedRuns[build.id] ?? []).contains(where: mineRuns.contains) || localMine
            rows.append(BuildRow(
                id: id, source: .eas, state: build.state,
                title: [build.platformName, build.profile].compactMap { $0 }.joined(separator: " "),
                detail: message,
                failure: build.state == .failed ? failureLine(code: build.errorCode, message: build.errorMessage) : nil,
                platform: build.platform, chips: [build.version].compactMap { $0 },
                startedAt: build.createdAt, finishedAt: build.state.isActive ? nil : build.completedAt ?? build.createdAt,
                url: build.url, links: (easLinks[build.id] ?? []).sorted { $0.label < $1.label }, steps: [],
                isUnseen: build.state == .failed && mine && !seen.contains(id),
                isMine: mine, muteKey: "eas", muteName: "EAS builds", branch: nil))
        }
        // Waiting runs a newer run on the same branch or pull request has overtaken.
        var newest: [String: Double] = [:]
        for run in runs {
            let key = "\(run.ref.workspace)/\(run.ref.repo)|\(run.refKey)"
            newest[key] = max(newest[key] ?? 0, run.createdAt)
        }
        for run in runs {
            let id = "bb:\(run.id)"
            let mine = mineRuns.contains(run.id)
            let detail = [run.selector, run.creator].compactMap { $0 }.joined(separator: " · ")
            let stale = run.isStale(now: now)
            rows.append(BuildRow(
                id: id, source: .bitbucket, state: run.state,
                title: "\(run.ref.repo) #\(run.ref.number)",
                detail: detail.nonEmpty,
                failure: run.state == .failed ? (run.failedStep.map { "\($0.name) failed" } ?? "Pipeline failed") : nil,
                platform: nil,
                chips: [run.branch, run.pullRequest.map { "PR #\($0)" }].compactMap { $0 },
                startedAt: run.createdAt, finishedAt: run.state.isActive ? nil : run.completedAt ?? run.createdAt,
                url: run.url, links: (runLinks[run.id] ?? []).sorted { $0.label < $1.label }, steps: run.steps,
                isUnseen: run.state == .failed && mine && !seen.contains(id),
                isMine: mine, muteKey: "\(run.ref.workspace)/\(run.ref.repo)", muteName: run.ref.repo, branch: run.branch,
                isStale: stale,
                isSuperseded: (newest["\(run.ref.workspace)/\(run.ref.repo)|\(run.refKey)"] ?? 0) > run.createdAt))
        }
        return rows
    }

    private func failureLine(code: String?, message: String?) -> String {
        switch (code, message) {
        case let (code?, message?): return "\(code): \(message)"
        case let (nil, message?): return message
        case let (code?, nil): return code
        default: return "Build failed"
        }
    }

    // MARK: Copy failure

    func copyFailure(_ row: BuildRow) {
        guard copying.insert(row.id).inserted else { return }
        let id = row.id
        let pipelineURL = row.links.first?.url
        let easURLs = row.links.map(\.url)
        let build = eas.builds.first { "eas:\($0.id)" == id }
        let source = bitbucketSource
        let fixtures = self.fixtures
        Task { [weak self] in
            var text: String?
            if let fixture = fixtures?.report(for: id, easURLs: easURLs) {
                text = fixture
            } else if let build {
                text = await EASFailure.report(for: build, pipelineURL: pipelineURL)
            } else if let source, id.hasPrefix("bb:") {
                text = await source.failureReport(for: String(id.dropFirst(3)), easURLs: easURLs)
            }
            guard let self else { return }
            self.copying.remove(id)
            guard let text, !text.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            noteBuildLog("copied failure details for \(id.hasPrefix("eas:") ? "an EAS build" : "a Bitbucket run")")
        }
    }

    /// Dev: what the main thread spends on builds, every minute with CLAUDE_NOTCH_BUILD_TIMING.
    private func measure(_ started: Date) {
        mainTime += Date().timeIntervalSince(started)
        mainCount += 1
        let now = Date().timeIntervalSince1970
        guard ProcessInfo.processInfo.environment["CLAUDE_NOTCH_BUILD_TIMING"] != nil, now - reportedAt >= 60 else { return }
        FileHandle.standardError.write(Data("builds main-thread: \(mainCount) updates, \(String(format: "%.2f", mainTime * 1000)) ms total, \(String(format: "%.3f", mainTime * 1000 / Double(max(1, mainCount)))) ms each, over \(Int(now - reportedAt)) s\n".utf8))
        mainTime = 0
        mainCount = 0
        reportedAt = now
    }
}
