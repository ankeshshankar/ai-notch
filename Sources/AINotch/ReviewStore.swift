import Combine
import Foundation
import ReviewCore

/// Pull requests, on the main thread: mine and the ones waiting for my review. Fed by
/// PullRequestSource, which runs only while builds.json has a `bitbucket` part with
/// `pullRequests` not false; a failure there never touches Pipelines.
@MainActor
final class ReviewStore: ObservableObject {
    /// Whether pull requests are set up (builds.json); the section hides without it.
    @Published private(set) var isOn = false
    /// Every open pull request of mine, newest update first.
    @Published private(set) var mine: [PullRequest] = []
    /// Every open one I review, newest update first.
    @Published private(set) var toReview: [PullRequest] = []
    /// Why nothing new shows (nil while all is well). `isSetup` ones are quiet: "needs
    /// read:pullrequest", "not connected", "who am I?".
    @Published private(set) var status: SourceStatus?
    @Published private(set) var me: BitbucketOwner?
    /// When mine was last read (0: never).
    @Published private(set) var updatedAt: Double = 0
    /// The pull-request lane's requests in the last hour, for ⓘ ("41 in the last hour (mine 30, …)").
    @Published private(set) var requestSummary = ""
    /// The latest events, newest first (at most 20), for a look in ⓘ or a test.
    @Published private(set) var recentEvents: [PREvent] = []

    /// Called with each poll's events, after the ones Pipelines already told about are dropped.
    /// The notification step sets this (and posts only while the screen is locked).
    var onEvents: (([PREvent]) -> Void)?
    /// Whether Pipelines already notified a run (BuildStore's notified set): a failed build on
    /// a pull request of mine is then not announced twice.
    var pipelineNotified: ((PipelineRef) -> Bool)?
    /// The uuid of a pipeline run Pipelines already holds, for the steps and logs of a failed build.
    var pipelineUUID: ((PipelineRef) -> String?)?

    /// Pull requests muted from their page's menu (by key): no notification until they close.
    @Published private(set) var muted: Set<String>
    @Published private(set) var notify = NotifyPrefs.load()
    /// Which session belongs to which of my pull requests, for the line under its row.
    let sessionLinks = SessionPRStore()
    /// Automatic reviews of the ones I review (PRReview.swift).
    let autoReview = PRReviewStore()
    private var watchedKeys: Set<String> = []

    /// The manual Refresh's state (button spin, cooldown, the last note).
    let refresh = PRRefreshState()
    /// When the review lists were last all read (0: not yet), from the source.
    private var reviewOldestAt: Double = 0

    private var source: PullRequestSource?
    private var timer: Timer?
    /// The last snapshot's pull requests.
    private var all: [PullRequest] = []
    /// What the Pull requests page has on show.
    private(set) var look = ReviewLook()

    /// Which pull-request news notifies (only while the screen is locked); Setup's checkboxes.
    struct NotifyPrefs: Equatable {
        var approved = true
        var changes = true
        var comments = true
        var reviews = true
        var builds = true
        /// One of mine merged or declined.
        var closed = true
        /// One of mine went from blocked to every merge check passing.
        var ready = true
        /// A review or follow-up of mine finished.
        var reviewDone = true

        private static let key = "prs.notify"

        static func load() -> NotifyPrefs {
            var prefs = NotifyPrefs()
            guard let object = UserDefaults.standard.dictionary(forKey: key) else { return prefs }
            prefs.approved = object["approved"] as? Bool ?? true
            prefs.changes = object["changes"] as? Bool ?? true
            prefs.comments = object["comments"] as? Bool ?? true
            prefs.reviews = object["reviews"] as? Bool ?? true
            prefs.builds = object["builds"] as? Bool ?? true
            prefs.closed = object["closed"] as? Bool ?? true
            prefs.ready = object["ready"] as? Bool ?? true
            prefs.reviewDone = object["reviewDone"] as? Bool ?? true
            return prefs
        }

        func save() {
            UserDefaults.standard.set(["approved": approved, "changes": changes, "comments": comments, "reviews": reviews, "builds": builds,
                                          "closed": closed, "ready": ready, "reviewDone": reviewDone], forKey: Self.key)
        }

        func allows(_ kind: PREvent.Kind) -> Bool {
            switch kind {
            case .approved: return approved
            case .changesRequested: return changes
            case .newComments: return comments
            case .reviewRequested: return reviews
            case .buildFailed: return builds
            case .merged, .declined: return closed
            case .readyToMerge: return ready
            }
        }
    }

    /// Against a stub, the mute list lives under a key of its own, so a test never touches the real one.
    private static var suffix: String { BitbucketConfig.isStubbed ? ".stub" : "" }
    private static var mutedKey: String { "prs.muted" + suffix }

    init() {
        muted = Set(UserDefaults.standard.stringArray(forKey: Self.mutedKey) ?? [])
        sessionLinks.onWatched = { [weak self] keys in self?.setWatched(keys) }
        autoReview.meUUID = { [weak self] in self?.me?.uuid }
        autoReview.onFinished = { [weak self] in self?.reviewFinished($0, $1, isNews: $2) }
        sessionLinks.feedback = { [weak self] pr, build, comments in
            await self?.feedback(for: pr, build: build, comments: comments) ?? PRFeedbackData()
        }
    }

    func start() {
        // `--preview --board-fixtures`: sample pull requests, no source (dev only).
        if BoardFixtures.isOn, CommandLine.arguments.contains("--preview") { return loadFixtures() }
        startConfigured()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.startConfigured()
                self?.sessionLinks.tick()
            }
        }
        timer?.tolerance = 0.5
    }

    /// Sample pull requests, no source (dev only).
    func loadFixtures(adding more: [PullRequest] = []) {
        isOn = true
        mine = BoardFixtures.mine.enumerated().map { index, pr in var pr = pr; pr.updatedAt = Date().timeIntervalSince1970 - Double(index + 1) * 1500; return pr }
        toReview = BoardFixtures.toReview + more
        all = mine + toReview
        autoReview.injectLedgerForCheck(BoardFixtures.ledger)
        updatedAt = Date().timeIntervalSince1970 - 130
        refresh.updatedAt = updatedAt
    }

    /// Starts the source once builds.json turns pull requests on (checked every 5 s). The source
    /// stops reading by itself when they are turned off.
    private func startConfigured() {
        let config = BuildsConfig.current?.bitbucket
        let on = config?.pullRequests == true
        if on != isOn { isOn = on }
        sessionLinks.enabled = on
        guard on, source == nil else { return }
        let source = PullRequestSource(onChange: { [weak self] snapshot in
            Task { @MainActor in self?.take(snapshot) }
        }, onEvents: { [weak self] events in
            Task { @MainActor in self?.take(events) }
        })
        self.source = source
        let watched = watchedKeys
        Task {
            await source.setWatched(watched)
            await source.start()
        }
    }

    /// The pull requests linked to a live session: their merge checks are read first.
    private func setWatched(_ keys: Set<String>) {
        watchedKeys = keys
        if let source { Task { await source.setWatched(keys) } }
    }

    /// What a session's "Send to agent" needs, read now (see PullRequestSource.feedback).
    private func feedback(for pr: PullRequest, build: Bool, comments: Int) async -> PRFeedbackData {
        guard let source else { return PRFeedbackData() }
        // The run's uuid, when Pipelines already holds the run (else the source looks it up).
        let uuid = pr.build?.pipeline.flatMap { pipelineUUID?($0) }
        return await source.feedback(for: pr.id, wantBuild: build, comments: comments, runUUID: uuid)
    }

    /// The notch opened: mine is read if older than a minute (its board tells of a failed build on one of them).
    func panelOpened() {
        if let source { Task { await source.refreshSoon() } }
    }

    /// The Refresh button (and opening the page): reads Mine and To review now, bypassing the
    /// intervals; the lane budget decides whether that is every repository or Mine plus `repoKey`.
    func refreshNow(repoKey: String?) {
        guard let source, !refresh.refreshing, !refresh.coolingDown() else { return }
        let started = Date().timeIntervalSince1970
        refresh.begin(at: started)
        Task { @MainActor in
            let plan = await source.refreshNow(repoKey: repoKey)
            if case .cooldown = plan { refresh.cancel() }
        }
    }

    /// One of my pipelines is running (BuildStore knows): the review lists slow to every 20 min.
    func setMyPipelineRunning(_ running: Bool) {
        if let source { Task { await source.setMyPipelineRunning(running) } }
    }

    /// Setup's "Check Again".
    func recheckToken() {
        if let source { Task { await source.recheckToken() } }
    }

    /// Merge checks, read now (one request); nil when unknown or the read failed.
    func mergeability(for pr: PullRequest) async -> PRMergeability? {
        guard let source else { return nil }
        return await source.mergeability(for: pr.id)
    }

    /// Whether this pull request is merged or declined; nil when Bitbucket did not say.
    func isClosed(_ id: String) async -> Bool? {
        let parts = id.split(separator: "#")
        guard let source, parts.count == 2, let number = Int(parts[1]), let ref = PullRequestRef(fullName: String(parts[0]), id: number) else { return nil }
        return await source.isClosed(ref)
    }

    private func take(_ snapshot: PullRequestSnapshot) {
        let prs = snapshot.prs
        all = prs
        if snapshot.status == nil, snapshot.mineFetchedAt > 0 { Reminders.shared.saw(open: Set(prs.map(\.id))) }
        let mine = prs.filter { $0.role == .mine }
        let toReview = prs.filter { $0.role == .reviewing }
        if mine != self.mine { self.mine = mine }
        if toReview != self.toReview { self.toReview = toReview }
        sessionLinks.setMine(mine)
        autoReview.observe(toReview: toReview, healthy: snapshot.status == nil && snapshot.mineFetchedAt > 0)
        // A muted pull request that closed is forgotten (only from a healthy, read answer).
        if snapshot.status == nil, snapshot.mineFetchedAt > 0, !muted.isEmpty {
            let open = Set(prs.map(\.id))
            if !muted.isSubset(of: open) { setMuted(muted.intersection(open)) }
        }
        look.note(all)
        if snapshot.status != status { status = snapshot.status }
        if snapshot.me != me { me = snapshot.me }
        if snapshot.mineFetchedAt != updatedAt { updatedAt = snapshot.mineFetchedAt }
        reviewOldestAt = snapshot.reviewOldestAt
        if refresh.updatedAt != snapshot.mineFetchedAt { refresh.updatedAt = snapshot.mineFetchedAt }
        refresh.observe(doneAt: snapshot.manualDoneAt, note: snapshot.manualNote)
        if let source {
            Task {
                let (count, notModified) = await source.debugCounts()
                let summary = ReviewStore.summary(count, notModified: notModified)
                await MainActor.run { if summary != self.requestSummary { self.requestSummary = summary } }
            }
        }
    }

    private func take(_ events: [PREvent]) {
        for event in events { switch event.kind { case .merged, .declined: Reminders.shared.closed(event.pr.key); default: break } }
        let kept = ReviewStore.dropAlreadyNotified(events, pipelineNotified: pipelineNotified)
        if kept.count < events.count {
            noteBuildLog("bitbucket prs: \(events.count - kept.count) failed build(s) Pipelines already notified, not announced again")
        }
        guard !kept.isEmpty else { return }
        recentEvents = Array((kept.reversed() + recentEvents).prefix(20))
        onEvents?(kept)
    }

    // MARK: On screen

    /// The Pull requests page came on show (true) or went: the comments it showed then stop counting as new.
    func setLooking(_ looking: Bool) {
        let seen = look.turn(looking)
        look.note(all)
        if !seen.isEmpty, let source { Task { await source.markSeen(seen) } }
    }

    /// The page shows its list, one pull request, or nothing any more (`ReviewLook`).
    func shows(_ page: ReviewLook.Page?, by seat: UUID) {
        look.shows(page, by: seat)
        look.note(all)
    }

    /// A row of the page's list came on screen, or left it.
    func sees(_ id: String, _ on: Bool) {
        look.sees(id, on)
        if on { look.note(all) }
    }

    /// A page with the review lists came on show: lists last read more than 5 minutes ago are read now.
    func readIfOld() {
        if isOn, PRRefresh.readsOnOpen(now: Date().timeIntervalSince1970, oldestReview: reviewOldestAt, lastManual: refresh.lastRunAt) { refreshNow(repoKey: nil) }
    }

    func isMuted(_ pr: PullRequest) -> Bool { muted.contains(pr.id) }

    func toggleMute(_ pr: PullRequest) {
        var next = muted
        if next.contains(pr.id) { next.remove(pr.id) } else { next.insert(pr.id) }
        setMuted(next)
    }

    private func setMuted(_ next: Set<String>) {
        muted = next
        UserDefaults.standard.set(Array(next).sorted(), forKey: Self.mutedKey)
    }

    /// A review or follow-up finished: the alert comes, locked or not, when it says something new
    /// (muted pull requests and the Setup tick respected).
    private func reviewFinished(_ ref: PullRequestRef, _ record: ReviewRecord, isNews: Bool) {
        guard notify.reviewDone, !muted.contains(ref.key) else { return }
        guard isNews else { return Notifier.shared.note("review done \(ref.key): same result as before, not told") }
        let body = ReviewWaiting.notificationText(id: ref.id, repo: ref.repo, record: record, newReplies: autoReview.unseenReplies[ref.key] ?? 0)
        Notifier.shared.postReviewDone(prID: ref.key, title: record.baseHead != nil ? "Follow-up done" : "Review done", body: body)
        SoundPlayer.shared.play(.prNews)
    }

    func setNotify(_ prefs: NotifyPrefs) {
        notify = prefs
        prefs.save()
    }

    /// The notification step (`onEvents`): each event of a pull request that is not muted and
    /// whose kind is ticked in Setup, only while the screen is locked (Notifier decides that).
    func post(_ events: [PREvent]) {
        var told = false
        for event in events where !muted.contains(event.pr.key) && notify.allows(event.kind) {
            Notifier.shared.postPullRequest(event)
            told = true
        }
        if told { SoundPlayer.shared.play(.prNews) }
    }

    // MARK: Pure parts

    /// A failed build on my pull request whose Pipelines run was already notified is dropped.
    nonisolated static func dropAlreadyNotified(_ events: [PREvent], pipelineNotified: ((PipelineRef) -> Bool)?) -> [PREvent] {
        events.filter { event in
            if case .buildFailed(let pipeline?) = event.kind, pipelineNotified?(pipeline) == true { return false }
            return true
        }
    }

    nonisolated static func summary(_ count: RequestCount, notModified: Int) -> String {
        let order = ["mine", "review", "statuses", "comments", "merge", "closed", "feedback", "owner"]
        let parts = order.compactMap { kind in count.byKind[kind].flatMap { $0 > 0 ? "\(kind) \($0)" : nil } }
        return "\(count.total) in the last hour" + (parts.isEmpty ? "" : " (" + parts.joined(separator: ", ") + ")")
            + (notModified > 0 ? ", \(notModified) unchanged" : "")
    }
}


/// The manual Refresh's state, shared by its three buttons: spinning while the read runs, a
/// 60 s cooldown after it (PRRefresh.cooldown), a short note when it failed or was cut down.
@MainActor
final class PRRefreshState: ObservableObject {
    @Published private(set) var refreshing = false
    @Published private(set) var note: String?
    @Published private(set) var cooling = false
    /// When Mine was last read (for the "Updated 2m ago" label of the window's button).
    @Published var updatedAt: Double = 0
    private(set) var lastRunAt: Double = -.infinity
    private var timeout: Task<Void, Never>?
    private var coolTask: Task<Void, Never>?

    /// Dev: the spinner stays on (`--prs-refreshing`) so a preview can show it.
    static var pinnedSpin: Bool { CommandLine.arguments.contains("--prs-refreshing") }
    var spinning: Bool { refreshing || Self.pinnedSpin }

    func coolingDown(now: Double = Date().timeIntervalSince1970) -> Bool { now - lastRunAt < PRRefresh.cooldown }

    func begin(at now: Double) {
        lastRunAt = now
        refreshing = true
        note = nil
        cooling = true
        coolTask?.cancel()
        coolTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(PRRefresh.cooldown * 1_000_000_000))
            if !Task.isCancelled { self?.cooling = false }
        }
        // The read never answered (no source tick): stop spinning after a while.
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            if !Task.isCancelled { self?.refreshing = false }
        }
    }

    /// The source said "cooldown": nothing was read.
    func cancel() {
        refreshing = false
        timeout?.cancel()
    }

    /// A snapshot arrived: the manual read finished when its stamp is not older than the start.
    func observe(doneAt: Double, note newNote: String?) {
        guard refreshing, doneAt >= lastRunAt, doneAt > 0 else { return }
        refreshing = false
        timeout?.cancel()
        note = newNote
        guard newNote != nil else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            self?.note = nil
        }
    }

    func help(cooldown: Bool) -> String {
        if let note { return note }
        if refreshing { return "Reading pull requests…" }
        if cooldown { return "Refreshed just now" }
        return "Read Mine and To review now"
    }
}

/// Which new comments the Pull requests page has shown: on its list, those of the rows on screen; on one pull request's own
/// page, that one's. They stop counting as new once the page is left, not at once, so nothing changes under the pointer.
struct ReviewLook: Equatable {
    enum Page: Equatable { case list, one(String) }
    /// The Pull requests tab is in front, in a window that can be seen.
    private(set) var isLooking = false
    /// Nil until the page itself has said what it shows: a notification opens it on one pull request.
    private(set) var page: Page?
    /// Who said so: a page on its way out takes nothing from the one that came after it.
    private var seat: UUID?
    /// The list's rows on screen now: one in a folded list, or scrolled out of sight, is not.
    private var rows: Set<String> = []
    private(set) var shown: Set<String> = []

    mutating func sees(_ id: String, _ on: Bool) { if on { rows.insert(id) } else { rows.remove(id) } }

    mutating func shows(_ next: Page?, by who: UUID) {
        if let next { page = next; seat = who } else if seat == who { page = nil; seat = nil }
    }

    mutating func note(_ prs: [PullRequest]) {
        guard isLooking, let page else { return }
        for pr in prs where pr.newComments > 0 && (page == .one(pr.id) || page == .list && rows.contains(pr.id)) { shown.insert(pr.id) }
    }

    /// The ones to count as seen, when the page is left.
    mutating func turn(_ on: Bool) -> [String] {
        guard on != isLooking else { return [] }
        isLooking = on
        defer { shown = [] }
        return shown.sorted()
    }
}
