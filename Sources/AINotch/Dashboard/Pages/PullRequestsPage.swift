import DashCore
import NotchCore
import ReviewCore
import SwiftUI

// The Pull requests tab: what needs me at the left (failed tests, then what to review), then what the agents are still
// working on, what waits on others, and what was merged today; over them the quay (PullRequestsStreet.swift).
// A click on a pull request opens the full review in the same tab; every entry point lands here through
// `PRReviewWindowController.openPullRequest(id:)`.

struct PullRequestsPage: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    /// Selects a chat on the Agents tab.
    var showChat: (String) -> Void = { _ in }
    @State private var review: PRReviewWindowModel?
    /// The page first; a card, a row or a notification opens the full review.
    @State private var reviewing = PRReviewWindowController.shared.isOpening
    /// This page, for the store that notes which new comments were on show.
    @State private var seat = UUID()

    var body: some View {
        Group {
            if !reviewing, !CommandLine.arguments.contains("--prs-embedded"), let reviews = model.reviews {
                // The controller decides where it opens: here, or on Bitbucket when its repository has no clone on this Mac.
                PullRequestsLive(model: model, reviews: reviews, auto: reviews.autoReview, links: reviews.sessionLinks) { PRReviewWindowController.shared.openPullRequest(id: $0) }
                    .onAppear { reviews.shows(.list, by: seat) }
            } else if !reviewing, model.fixture, model.reviews == nil, review == nil {
                PullRequestsBoard(state: PullRequestsFixture.state("normal", query: model.query), actions: .init())
            } else if let review {
                PullRequestDetailPage(model: review, canGoBack: model.reviews != nil, showChat: showChat, shows: { [weak reviews = model.reviews, seat] in reviews?.shows($0.map { .one($0) }, by: seat) }) { reviewing = false }.equatable()
            } else {
                ContentUnavailableView("No pull requests", systemImage: "arrow.triangle.pull", description: Text("Reviews start once the app has read your pull requests."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            FailureAgents.shared.attach(model.sessions)
            review = resolve(); review?.query = model.query
            wire()
            PRReviewWindowController.shared.didOpen()
        }
        .onDisappear { model.reviews?.shows(nil, by: seat) }
        .onReceive(NotificationCenter.default.publisher(for: .launchPROpened)) { _ in
            reviewing = true; if review == nil { review = resolve() }; wire()
            PRReviewWindowController.shared.didOpen()
        }
        // The dashboard's own search box filters the review's list too.
        .onChange(of: model.query) { review?.query = model.query }
    }

    /// What the review takes from the dashboard's stores.
    private func wire() {
        review?.countLike(model)
        // Runs the builds list already holds: their live steps, and the target branch's own last one.
        guard let builds = model.builds, let runs = review?.runs else { return }
        runs.snapshot = { [weak builds] ref in builds?.bitbucket.runs.first { $0.ref == ref } }
        runs.branchRun = { [weak builds] pr in
            builds?.bitbucket.runs.filter {
                $0.pullRequest == nil && $0.branch == pr.destination && $0.ref.workspace == pr.ref.workspace && $0.ref.repo == pr.ref.repo && $0.state.isFinished && $0.state != .canceled
            }.max { $0.createdAt < $1.createdAt }
        }
    }

    /// The live model once the app has its review store; a preview's fixtures under the dev flag.
    private func resolve() -> PRReviewWindowModel? {
        let controller = PRReviewWindowController.shared
        if let held = controller.model { return held }
        if let reviews = controller.reviews { return controller.ensureModel(reviews) }
        if let made = PRReviewDev.previewModel(CommandLine.arguments) { controller.adopt(made); return made }
        return nil
    }
}

/// Everything one drawing of the page needs, so a preview and the app show the same view.
struct PullRequestsState: Equatable {
    var data = PullRequestsData()
    var source = DKSource.reading
    var changes: [String: PullRequestsReader.Change] = [:]
    var merged: [PullRequestMerge] = []
    var mergedSource = DKSource.reading
    var query = ""
    var readAt: Double = 0
    var now: Double = 0
    /// Those whose news is muted, and those that open on Bitbucket: their repository has no clone on this Mac.
    var muted: Set<String> = [], onBitbucket: Set<String> = []
}

struct PullRequestsActions {
    var open: (String) -> Void = { _ in }
    /// Mutes one, or takes the mute back.
    var mute: (String) -> Void = { _ in }
    /// A row came on screen, or left it.
    var sees: (String, Bool) -> Void = { _, _ in }
    var log: (URL) -> Void = { _ in }
    var refresh: () -> Void = {}
    var reviewBranch: () -> Void = {}
    var switchTo: () -> Void = {}
    /// A card's place on the screen changed.
    var sight: (PullRequest, Bool) -> Void = { _, _ in }
    /// "Try again" on a card whose files could not be read.
    var readFiles: (PullRequest) -> Void = { _ in }
}

/// The app's own data, read again whenever a store it comes from changes.
private struct PullRequestsLive: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var reviews: ReviewStore
    @ObservedObject var auto: PRReviewStore
    @ObservedObject var links: SessionPRStore
    @ObservedObject private var reader = PullRequestsReader.shared
    let open: (String) -> Void

    var body: some View {
        PullRequestsBoard(state: state, actions: PullRequestsActions(
            open: open, mute: { id in if let pr = (reviews.mine + reviews.toReview).first(where: { $0.id == id }) { reviews.toggleMute(pr) } }, sees: { reviews.sees($0, $1) }, log: { SafeLink.open($0, for: .bitbucket) },
            refresh: { model.launch.refreshAll(); Task { await merged(again: true) } },
            reviewBranch: { startBranchReview() }, switchTo: { showCompactPicker() },
            sight: { reader.want($0, $1) }, readFiles: { reader.again($0) }))
            .task {
                while !Task.isCancelled {
                    await merged()
                    reader.retry()
                    try? await Task.sleep(for: .seconds(60))
                }
            }
    }

    private func merged(again: Bool = false) async {
        guard reviews.isOn else { return }
        var spaces = (reviews.mine + reviews.toReview).map(\.ref.workspace)
        if let own = BuildsConfig.current?.bitbucket?.workspace { spaces.append(own) }
        await reader.readMerged(workspaces: Array(Set(spaces)).sorted(), me: reviews.me?.uuid, again: again)
    }

    private var state: PullRequestsState {
        let now = max(model.now, reviews.updatedAt), prs = reviews.mine + reviews.toReview
        var runs: [String: PullRequestRun] = [:]
        for run in model.builds?.bitbucket.runs ?? [] { runs[run.id] = PullRequestRun(url: run.url, step: run.failedStep?.name) }
        var found: [String: (record: ReviewRecord, outdated: Bool)] = [:]
        for pr in prs { if let r = auto.record(for: pr) { found[pr.id] = r } }
        let input = PullRequestsData.Input(prs: prs, counts: .live(model, now: now), runs: runs, reviews: found,
                                           work: PullRequestsLive.work(model.sessions, links), query: model.query, now: now)
        // What was merged since the list was read comes from the app's own watch of my pull requests.
        let news = reviews.recentEvents.compactMap { e -> PullRequestMerge? in
            guard case .merged = e.kind else { return nil }
            return PullRequestMerge(id: e.pr.key, title: e.title, repo: e.pr.repo, at: e.at, url: e.url)
        }
        return PullRequestsState(data: .make(input), source: PullRequestsState.source(isOn: reviews.isOn, status: reviews.status, readAt: reviews.updatedAt, now: now), changes: reader.changes,
                                 merged: PullRequestsState.today(reader.merged, news, query: model.query, now: now), mergedSource: reader.mergedState(now: now),
                                 query: model.query, readAt: reviews.updatedAt, now: now,
                                 muted: reviews.muted, onBitbucket: Set(prs.lazy.filter { !PRReviewWindowController.hasPage($0) }.map(\.id)))
    }

    /// Each branch an agent is working on now: the session's own, and its subagents' in their own worktrees.
    static func work(_ sessions: SessionStore?, _ links: SessionPRStore) -> [PullRequestWork] {
        guard let sessions else { return [] }
        var out: [PullRequestWork] = []
        func add(_ title: String, _ g: SessionGit, _ at: Double, _ agent: String) {
            guard g.isRepo, !g.isDetached, let repo = g.repo, let branch = g.branch else { return }
            out.append(PullRequestWork(title: title.split(whereSeparator: \.isNewline).first.map(String.init) ?? title, repo: repo, branch: branch, changed: g.changed, ahead: g.ahead, startedAt: at, agent: agent))
        }
        for s in sessions.listed {
            let title = sessions.title(of: s)
            if s.phase == .working, let g = links.git(of: s) { add(title, g, s.turnStartedAt ?? s.updatedAt, s.id) }
            let branches = links.agentBranches(of: s)
            for a in s.runningAgents { if let w = branches[a.id] { add(a.description ?? title, w.git, a.startedAt, s.id) } }
        }
        return out
    }
}

extension PullRequestsState {
    /// Mine and the reviews are read every two minutes; a quarter of an hour without an answer is old.
    static func source(isOn: Bool, status: SourceStatus?, readAt: Double, now: Double) -> DKSource {
        guard isOn else { return .off(reason: "Add your Bitbucket workspace in Setup, under Builds.") }
        if let status {
            let why = status.help.isEmpty ? status.text : status.help
            return status.isSetup && readAt == 0 ? .off(reason: why) : .failed(reason: why, lastGood: readAt > 0 ? readAt : nil)
        }
        if readAt == 0 { return .reading }
        return now - readAt > 900 ? .old(at: readAt) : .fresh
    }

    /// Today's merges, each pull request once, newest first.
    static func today(_ list: [PullRequestMerge], _ news: [PullRequestMerge], query: String, now: Double) -> [PullRequestMerge] {
        let start = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var seen = Set<String>()
        return (list + news).filter { m in m.at >= start && seen.insert(m.id).inserted && words.allSatisfy("\(m.title) \(m.repo) \(m.id)".lowercased().contains) }
            .sorted { ($0.at, $0.id) > ($1.at, $1.id) }
    }
}
