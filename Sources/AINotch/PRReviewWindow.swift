import AppKit
import Combine
import DashCore
import ReviewCore
import SwiftUI

extension Notification.Name { static let launchPROpened = Notification.Name("info.ankeshshiv.notch.pr-opened") }

// The pull-request review window: the PRs I review on the left, the selected one on the right
// with its header and actions, the review's chat, the suggested comment cards and the composer.
// It opens from a pull request on the dashboard. Nothing is posted, approved or requested from
// here without a click and a confirm that says what will be sent.

@MainActor
final class PRListSource: ObservableObject {
    /// The ones I am asked to review.
    @Published var prs: [PullRequest] = []
    /// My own open pull requests (reviewed by hand, for me only).
    @Published var mine: [PullRequest] = []
    /// Branch reviews (no pull request yet).
    @Published var branches: [PullRequest] = []

    var all: [PullRequest] { prs + mine + branches }

    /// The ledger is written many times during a review: only a list that really changed is published.
    func take(prs new: [PullRequest], mine newMine: [PullRequest], branches newBranches: [PullRequest]) {
        if new != prs { prs = new }
        if newMine != mine { mine = newMine }
        if newBranches != branches { branches = newBranches }
    }
}

@MainActor
final class PRReviewWindowModel: ObservableObject {
    enum Overlay: Equatable {
        case post
        case action(ReviewAction)
        case combined(CombinedAction)
        case resolve(String)
        case resolveAll
        case thread(ThreadAction, Int)
        case branch
        case lessons
        case hard
    }

    let store: PRReviewStore
    let list: PRListSource
    /// The steps and logs of the pull request that is open.
    let runs: PullRequestRunReader
    @Published var selected: String?
    @Published var overlay: Overlay?
    /// "3 new commits since the review", by pull request, once counted.
    @Published private(set) var behind: [String: String] = [:]
    /// The changed files and commits of a pull request, once read.
    @Published private(set) var changes: [String: PRChanges] = [:]
    /// Being read now, and the ones where the last read gave nothing at all.
    @Published private(set) var changesReading: Set<String> = []
    @Published private(set) var changesUnread: Set<String> = []
    /// The comment card the keyboard is on.
    @Published var focusedCard: String?
    /// A pull request an entry point asked for that is no longer in the list (shown as one line).
    @Published var notListed: String?
    /// The shortcuts popover.
    @Published var showKeys = false
    /// The compact picker (⌘K) is open.
    @Published var showPicker = false
    /// Bumped by ⌘L: the chat box takes the focus.
    @Published var focusChat = 0
    /// The manual Refresh (nil in a preview on fixtures): its state and the read.
    var refresh: PRRefreshState?
    var refreshAction: ((String?) -> Void)?
    /// Every pull request the app holds, for muting one and its merge checks (nil in a preview on fixtures).
    weak var reviews: ReviewStore?
    /// Every pull request the shared rule (`WorkCounts`) counts as needing me, with the ones this list cannot open. The app
    /// gives the stores' own; without them it is worked out from this list alone.
    var liveNeeds: ((Double) -> [PullRequest])?
    private var sessions: [String: PRChatSession] = [:]
    private var handoffs: [String: PRHandoff] = [:]

    /// The hand-off state of one of my pull requests (comments of others, the copy notice).
    func handoff(for pr: PullRequest) -> PRHandoff {
        if let held = handoffs[pr.ref.key] { return held }
        let made = PRHandoff(ref: pr.ref)
        made.me = { [weak store] in store?.meUUID() }
        handoffs[pr.ref.key] = made
        return made
    }

    // The sidebar: what is typed, what is pinned, recent and folded (kept in the app's settings), and where the focus is.
    /// The search box's text. Kept here, not in the view, so a list refresh or a window rebuild never clears it.
    @Published var query = ""
    @Published private(set) var memory: SidebarMemory
    /// The sidebar (search box or list) has the keyboard: the open pull request's card list must not take it back.
    var sidebarFocused = false
    private let defaults: UserDefaults

    init(store: PRReviewStore, list: PRListSource, runs: PullRequestRunReader? = nil, defaults: UserDefaults = .standard) {
        self.store = store
        self.runs = runs ?? .shared
        self.list = list
        self.defaults = defaults
        self.memory = SidebarMemory.load(from: defaults)
    }

    var prs: [PullRequest] { list.all }

    func needsYou(_ now: Double) -> [PullRequest] {
        liveNeeds?(now) ?? WorkCounts.make(sessions: [], pullRequests: (list.mine + list.prs).map(WorkPullRequest.init), runs: [], issues: [], now: now).needing(list.mine + list.prs)
    }
    var current: PullRequest? { prs.first { $0.id == selected } ?? prs.first }

    func select(_ id: String) {
        notListed = nil
        guard selected != id else { return }
        markCurrentSeen()
        selected = id
        overlay = nil
        // Opened in the window: Recent. A folded group it sits in opens, so the row is there to see.
        if list.prs.contains(where: { $0.id == id }) || list.mine.contains(where: { $0.id == id }) {
            var next = memory
            next.noteOpened(id)
            if !next.isPinned(id), query.isEmpty, let folded = layout(memory: next).foldedSection(containing: id) { next.setCollapsed(folded, false) }
            commit(next)
        }
    }

    // MARK: Sidebar

    private func commit(_ next: SidebarMemory) {
        guard next != memory else { return }
        memory = next
        next.save(to: defaults)
    }

    /// The rows by state group, as the sidebar draws them now.
    func layout(memory override: SidebarMemory? = nil) -> SidebarLayout {
        SidebarBuilder.build(toReview: list.prs.map(sidebarItem), mine: list.mine.map(sidebarItem), memory: override ?? memory, query: query)
    }

    /// Who has to move. The same stage the notch's list uses; a pull request without one goes to "Needs you".
    func group(_ pr: PullRequest) -> SidebarGroup {
        .of(stage: PRStage.of(key: pr.ref.key, head: pr.head, decision: pr.decision, isDraft: pr.isDraft, ledger: store.ledger), unseenReplies: store.unseenReplies[pr.ref.key] ?? 0)
    }

    private func sidebarItem(_ pr: PullRequest) -> SidebarItem {
        SidebarItem(key: pr.id, group: group(pr),
                           fields: SidebarFields(number: pr.ref.id > 0 ? pr.ref.id : nil, title: pr.title, author: pr.author.name, source: pr.source ?? "", repo: pr.ref.repo))
    }

    func togglePin(_ id: String) {
        var next = memory
        next.togglePin(id)
        commit(next)
    }

    /// A pull request merged or declined, or no longer asked of me, leaves the lists: its pin and its place in Recent go.
    /// Not while the lists are empty (a read that failed or has not come yet must not drop the pins).
    func pruneMemory() {
        let live = Set((list.prs + list.mine).map(\.id))
        guard !live.isEmpty else { return }
        var next = memory
        next.prune(keeping: live)
        commit(next)
    }

    /// The replies on the open pull request were on screen: they count as seen (when leaving it or closing the window).
    func markCurrentSeen() {
        guard let pr = current, let found = store.record(for: pr) else { return }
        sessions[pr.id + "@" + found.record.head]?.markRepliesSeen()
    }

    /// The chat of the review that counts for this pull request; none until a review finished.
    func session(for pr: PullRequest) -> PRChatSession? {
        guard let found = store.record(for: pr), found.record.phase == .done, let folder = store.folder(for: found.record) else { return nil }
        let key = pr.id + "@" + found.record.head
        // A run that finished after the session was read (a re-review of the same head) wrote new files: a session
        // still holding the earlier result would show it, and save it back over the new one. Replaced unless busy.
        let stamp = found.record.finishedAt ?? 0
        if let session = sessions[key], session.stamp == stamp || session.busy { return session }
        let session = PRChatSession(ref: pr.ref, head: found.record.head, folder: folder)
        session.stamp = stamp
        session.repoPath = { PRReviewStore.repoPath(pr.ref) }
        let (rkey, head) = (pr.ref.key, found.record.head)
        session.onPosted = { [weak store] count in store?.notePosted(key: rkey, head: head, count: count) }
        session.me = { [weak store] in store?.meUUID() }
        session.onRepliesChanged = { [weak store] count in store?.setUnseenReplies(rkey, count) }
        session.loadExisting()
        sessions[key] = session
        return session
    }

    /// Counts the commits since an outdated review, once.
    func loadBehind(_ pr: PullRequest) {
        guard let found = store.record(for: pr), found.outdated, let head = pr.head, behind[pr.id] == nil else { return }
        behind[pr.id] = "New commits since the review"
        let reviewed = found.record.head
        Task { @MainActor in
            guard let count = await PRReviewAPI.commitsSince(pr.ref, reviewed: reviewed, head: head) else { return }
            behind[pr.id] = count >= 100 ? "100+ new commits since the review" : "\(count) new commit\(count == 1 ? "" : "s") since the review"
        }
    }

    func forgetBehind(_ id: String) { behind[id] = nil }

    /// Reads what the pull request changes, once per commit; `again` after a read that failed (Try again).
    func loadChanges(_ pr: PullRequest, again: Bool = false) {
        let id = pr.id
        guard !changesReading.contains(id), again || (changes[id] == nil && !changesUnread.contains(id)) else { return }
        var clone: (path: String, branch: String, target: String)?
        if pr.ref.id < 0 {
            // A branch review: its own commits and files, read from the clone (read only).
            let path = PRBranchGit.fixture != nil ? "" : (PRReviewStore.repoPath(pr.ref) ?? "")
            guard let branch = pr.source, let target = pr.destination, PRBranchGit.fixture != nil || !path.isEmpty else { changesUnread.insert(id); return }
            clone = (path, branch, target)
        }
        changesReading.insert(id)
        Task { @MainActor in
            let read: PRChanges?
            if let clone { read = await PRBranchGit.changes(repoPath: clone.path, branch: clone.branch, target: clone.target) }
            else { read = await PRReviewAPI.changes(pr.ref) }
            changesReading.remove(id)
            if let read { changes[id] = read; changesUnread.remove(id) } else { changesUnread.insert(id) }
        }
    }

    /// The pull request has a new commit: what was read for the old one is read again.
    func forgetChanges(_ id: String) { changes[id] = nil; changesUnread.remove(id) }

    /// Reads the replies for the pull requests that have a review (the sidebar's "N replies"); the open one is read by its own session.
    func refreshReplies() {
        for pr in prs where pr.role != .mine {
            guard let found = store.record(for: pr), found.record.phase == .done else { continue }
            let (ref, head) = (pr.ref, found.record.head)
            Task { @MainActor in await store.refreshReplies(ref, head: head) }
        }
    }

    /// "Hard review", after its confirm: the chats held for this pull request are dropped (a stale one must never write its
    /// files back), everything kept locally for it is cleared and a full review starts.
    func hardReview(_ pr: PullRequest) {
        guard !sessions.contains(where: { $0.key.hasPrefix(pr.id + "@") && $0.value.busy }) else { return }
        guard store.hardReview(pr) else { return }
        for key in sessions.keys where key.hasPrefix(pr.id + "@") { sessions[key] = nil }
        behind[pr.id] = nil
    }

    /// The Re-review button (no keyboard shortcut): a follow-up when the pull request has new commits since a finished review.
    func reReview(_ pr: PullRequest, pick: ReviewPick? = nil) {
        guard store.record(for: pr)?.record.isActive != true else { return }
        store.reviewNow(pr, pick: pick)
    }
}

/// Every way into a review (the notch rows, the board, a notification, the hotkeys) goes through
/// here: it opens the dashboard on the Pull requests tab with that pull request selected. There is no
/// separate review window. (The name stays so the entry points need no change.)
@MainActor
final class PRReviewWindowController {
    static let shared = PRReviewWindowController()
    weak var reviews: ReviewStore?
    private(set) var model: PRReviewWindowModel?
    private var cancellable: AnyCancellable?

    /// The dashboard was asked for one pull request and its page has not come on show yet: a page that is only being made
    /// cannot hear `.launchPROpened`.
    private(set) var isOpening = false
    /// How a page on Bitbucket is opened, and the dashboard's own (a check puts others in their place).
    var browse: (URL) -> Void = { SafeLink.open($0, for: .bitbucket) }
    var showPane: () -> Void = {
        let dashboard = DashboardController.shared
        dashboard.show(pane: .pullRequests)
        // An open dashboard keeps its pane on show; move it here.
        dashboard.state.pane = .pullRequests
    }

    /// Where one pull request opens. Its page here needs a clone of the repository on this Mac; one without a clone opens on
    /// Bitbucket. One that is not in the lists any more has no page either way, and the dashboard says so.
    enum Place: Equatable { case page, bitbucket(URL) }
    static func place(of id: String?, in held: [PullRequest]) -> Place {
        guard let pr = held.first(where: { $0.id == id }), !hasPage(pr), let url = pr.url else { return .page }
        return .bitbucket(url)
    }
    static func hasPage(_ pr: PullRequest) -> Bool { PRReviewStore.supports(pr) || PRReviewStore.supportsOwn(pr) }

    /// Opens the dashboard on a pull request (or the first one I review).
    func show(_ id: String? = nil, confirm: ReviewAction? = nil) {
        guard let reviews else { return }
        if case .bitbucket(let url) = Self.place(of: id, in: reviews.mine + reviews.toReview) { return browse(url) }
        let model = ensureModel(reviews)
        if let id, model.list.all.contains(where: { $0.id == id }) {
            model.notListed = nil
            model.select(id)
        } else {
            // The pull request is no longer listed (a notification for a merged one): say so, show the first.
            model.notListed = id
            if model.selected == nil || id != nil { model.selected = model.prs.first?.id }
        }
        // A row's Approve opens the review on its confirm; the click that sends is made there.
        if let confirm, id != nil { model.overlay = .action(confirm) }
        route()
    }

    /// `openPullRequest(id:)` for every entry point: the dashboard on the Pull requests tab, that one selected.
    func openPullRequest(id: String, confirm: ReviewAction? = nil) { show(id, confirm: confirm) }

    /// The model the pane shows: the live one once the app has its review store, else nil.
    func ensureModel(_ reviews: ReviewStore) -> PRReviewWindowModel { model ?? makeModel(reviews) }

    /// Sets the model a fixture preview built (the pane has no review store of its own then).
    func adopt(_ model: PRReviewWindowModel) { self.model = model }

    private func route() {
        isOpening = true
        showPane()
        NotificationCenter.default.post(name: .launchPROpened, object: nil)
    }

    /// The page shows the pull request it was asked for.
    func didOpen() { isOpening = false }

    private func makeModel(_ reviews: ReviewStore) -> PRReviewWindowModel {
        let list = PRListSource()
        list.prs = reviews.toReview.filter { PRReviewStore.supports($0) }
        list.mine = reviews.mine.filter { PRReviewStore.supportsOwn($0) }
        list.branches = reviews.autoReview.branchPRs
        cancellable = Publishers.CombineLatest3(reviews.$toReview, reviews.$mine, reviews.autoReview.$ledger).sink { [weak list] toReview, mine, ledger in
            list?.take(prs: toReview.filter { PRReviewStore.supports($0) }, mine: mine.filter { PRReviewStore.supportsOwn($0) }, branches: PRReviewStore.branchPRs(in: ledger))
        }
        let model = PRReviewWindowModel(store: reviews.autoReview, list: list)
        model.refresh = reviews.refresh
        model.reviews = reviews
        model.refreshAction = { [weak reviews] repoKey in reviews?.refreshNow(repoKey: repoKey) }
        self.model = model
        return model
    }
}

extension PullRequest {
}

// MARK: The full report


struct PRReviewDetail: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    var pr: PullRequest
    var session: PRChatSession?
    @ObservedObject var progress = ReviewProgressCenter.shared

    /// The run whose live view the page shows: the newest commit's, or, while it waits, the older commit's that is running.
    private var watched: ReviewRecord? {
        if case .previousRunning(let running, _) = store.queueView(for: pr) { return running }
        return store.record(for: pr)?.record
    }

    var body: some View {
        VStack(spacing: 0) {
            reportFacts
            if let session {
                PRReviewTimeline(model: model, store: store, pr: pr, session: session)
            } else {
                nativeStatus
            }
        }
        .reviewProgress(record: watched, folder: watched.flatMap { store.folder(for: $0) }, replies: store.autoReading[pr.ref.key])
    }
}

// MARK: Review a branch

/// A known repository, one of its branches and the branch it would merge into; the review is for me only.
@MainActor
final class PRBranchPickerModel: ObservableObject {
    @Published var repos: [String] = []
    @Published var repo = ""
    @Published var branches: [PRReviewAPI.BranchInfo] = []
    @Published var branch: PRReviewAPI.BranchInfo?
    @Published var target = ""
    @Published var loading = false
    @Published var failed = false

    /// A preview's repositories and branches (dev only).
    nonisolated(unsafe) static var fixture: (repos: [String], branches: [PRReviewAPI.BranchInfo], main: String)?

    init() {
        if let fixture = Self.fixture {
            repos = fixture.repos
            repo = fixture.repos.first ?? ""
            branches = fixture.branches
            target = fixture.main
            branch = fixture.branches.first { $0.name != fixture.main }
            return
        }
        repos = BitbucketConfig.loadRepos(scan: false).filter { repo in
            guard let path = repo.path else { return false }
            return FileManager.default.fileExists(atPath: (path as NSString).expandingTildeInPath)
        }.map(\.key).sorted()
        if let first = repos.first { select(first) }
    }

    func select(_ key: String) {
        repo = key
        branches = []
        branch = nil
        failed = false
        loading = true
        Task { @MainActor in
            let list = await PRReviewAPI.branches(repoKey: key)
            guard repo == key else { return }
            loading = false
            guard let list else { failed = true; return }
            branches = list.branches
            target = list.main ?? list.branches.first { ["main", "master", "develop"].contains($0.name) }?.name ?? ""
            branch = list.branches.first { $0.name != target }
        }
    }

    var valid: Bool { branch != nil && !target.isEmpty && branch?.name != target }
}

// MARK: Lessons

/// The proposals: edit the wording, then add it to the skill's lessons or dismiss it.
struct PRReviewLessons: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject private var lessons = LessonsStore.shared
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Lessons").font(.title3.weight(.semibold))
                if !lessons.pending.isEmpty { Text("\(lessons.pending.count) waiting").foregroundStyle(.secondary) }
                InfoMark(text: "Proposed from a card you switched off, a reply you agreed with, or a comment someone else made that the review missed. An entry goes into the skill's lessons.md only when you press Add, as you have worded it.")
            }
            Text("Claude noticed these from your edits and replies. Added lessons are written to the review skill's lessons.md on this Mac and shape the next reviews.").foregroundStyle(.secondary)
            Divider()
            if lessons.pending.isEmpty {
                Text("Nothing waiting.").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(lessons.pending) { proposal in
                            PRReviewLessonRow(proposal: proposal) { message = $0 }
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 360)
            }
            if let message { Label(message, systemImage: "info.circle").foregroundStyle(.yellow).fixedSize(horizontal: false, vertical: true) }
            HStack { Spacer(minLength: 0); Button("Close") { model.overlay = nil }.keyboardShortcut(.cancelAction) }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { lessons.reload() }
    }
}

private struct PRReviewLessonRow: View {
    var proposal: LessonProposal
    var report: (String?) -> Void
    @State private var text: String

    init(proposal: LessonProposal, report: @escaping (String?) -> Void) {
        self.proposal = proposal
        self.report = report
        _text = State(initialValue: proposal.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(proposal.kind.rawValue.capitalized, systemImage: proposal.kind == .wrong ? "exclamationmark.triangle" : proposal.kind == .missed ? "eye.trianglebadge.exclamationmark" : "book.closed").fontWeight(.semibold)
                Text(proposal.repo)
                InfoMark(text: "\(proposal.kind.hint). From \(proposal.prKey).")
                Spacer(minLength: 8)
                Text(proposal.sourceLabel).foregroundStyle(.secondary).lineLimit(1)
            }
            TextField("The lesson", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...5)
                .onSubmit { LessonsStore.shared.edit(proposal.id, text: text) }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Dismiss") { LessonsStore.shared.dismiss(proposal.id) }
                Button("Add to lessons") {
                    LessonsStore.shared.edit(proposal.id, text: text)
                    report(LessonsStore.shared.approve(proposal.id))
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}
