import AppKit
import Combine
import ReviewCore
import SwiftUI

// The pull-request review window: the PRs I review on the left, the selected one on the right
// with its header and actions, the review's chat, the suggested comment cards and the composer.
// It opens from a row of the notch's PRs panel. Nothing is posted, approved or requested from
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
        case override
        case branch
        case lessons
        case hard
    }

    let store: PRReviewStore
    let list: PRListSource
    @Published var selected: String?
    @Published var overlay: Overlay?
    /// "3 new commits since the review", by pull request, once counted.
    @Published private(set) var behind: [String: String] = [:]
    /// The changed files and commits of a pull request, once read.
    @Published private(set) var changes: [String: PRChanges] = [:]
    /// The comment card the keyboard is on.
    @Published var focusedCard: String?
    /// A pull request an entry point asked for that is no longer in the list (shown as one line).
    @Published var notListed: String?
    /// The shortcuts popover.
    @Published var showKeys = false
    /// The compact picker (⌘K) is open.
    @Published var showPicker = false
    /// The Review button's model menu is open.
    @Published var modelMenuOpen = false
    /// Bumped by ⌘L: the chat box takes the focus.
    @Published var focusChat = 0
    /// The manual Refresh (nil in a preview on fixtures): its state and the read.
    var refresh: PRRefreshState?
    var refreshAction: ((String?) -> Void)?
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
    /// Bumped by ⌘F: the search box takes the focus.
    @Published var focusSearch = 0
    /// The sidebar (search box or list) has the keyboard: the open pull request's card list must not take it back.
    var sidebarFocused = false
    /// Bumped to scroll the selected row into view (after a search is cleared).
    @Published var scrollToSelected = 0
    private let defaults: UserDefaults

    init(store: PRReviewStore, list: PRListSource, defaults: UserDefaults = .standard) {
        self.store = store
        self.list = list
        self.defaults = defaults
        self.memory = SidebarMemory.load(from: defaults)
    }

    var prs: [PullRequest] { list.all }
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

    private func sidebarItem(_ pr: PullRequest) -> SidebarItem {
        // The same stage the notch's list uses; a pull request without one goes to "Needs you".
        let stage = PRStage.of(key: pr.ref.key, head: pr.head, decision: pr.decision, isDraft: pr.isDraft, ledger: store.ledger)
        return SidebarItem(key: pr.id, group: .of(stage: stage, unseenReplies: store.unseenReplies[pr.ref.key] ?? 0),
                           fields: SidebarFields(number: pr.ref.id > 0 ? pr.ref.id : nil, title: pr.title, author: pr.author.name, source: pr.source ?? "", repo: pr.ref.repo))
    }

    func togglePin(_ id: String) {
        var next = memory
        next.togglePin(id)
        commit(next)
    }

    func toggleSection(_ id: String, folded: Bool) {
        var next = memory
        next.setCollapsed(id, !folded)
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

    /// Esc: the search is cleared and the keyboard goes to the list; the open pull request is scrolled back into view.
    func clearSearch() {
        query = ""
        scrollToSelected += 1
    }

    /// Enter in the search box: the first match opens.
    @discardableResult
    func openFirstMatch() -> Bool {
        guard let first = layout().navigable.first else { return false }
        select(first)
        return true
    }

    /// ↑ ↓ in the list: the next or previous row.
    func moveSelection(by delta: Int) {
        let keys = layout().navigable
        if let next = SidebarBuilder.move(from: current?.id, in: keys, by: delta) { select(next) }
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

    /// Reads what the pull request changes, once, for the page that has no review yet.
    func loadChanges(_ pr: PullRequest) {
        guard changes[pr.id] == nil else { return }
        if pr.ref.id < 0 {
            // A branch review: its own commits and files, read from the clone (read only).
            guard let branch = pr.source, let target = pr.destination else { return }
            let path = PRBranchGit.fixture != nil ? "" : (PRReviewStore.repoPath(pr.ref) ?? "")
            guard PRBranchGit.fixture != nil || !path.isEmpty else { return }
            Task { @MainActor in
                if let read = await PRBranchGit.changes(repoPath: path, branch: branch, target: target) { changes[pr.id] = read }
            }
            return
        }
        Task { @MainActor in
            if let read = await PRReviewAPI.changes(pr.ref) { changes[pr.id] = read }
        }
    }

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
/// here: it opens the dashboard on Work > Pull requests with that pull request selected. There is no
/// separate review window. (The name stays so the entry points need no change.)
@MainActor
final class PRReviewWindowController {
    static let shared = PRReviewWindowController()
    weak var reviews: ReviewStore?
    private(set) var model: PRReviewWindowModel?
    private var cancellable: AnyCancellable?

    /// Opens the dashboard on a pull request (or the first one I review).
    func show(_ id: String? = nil, confirm: ReviewAction? = nil) {
        guard let reviews else { return }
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

    /// `openPullRequest(id:)` for every entry point: the dashboard on Work > Pull requests, that one selected.
    func openPullRequest(id: String, confirm: ReviewAction? = nil) { show(id, confirm: confirm) }

    /// The model the pane shows: the live one once the app has its review store, else nil.
    func ensureModel(_ reviews: ReviewStore) -> PRReviewWindowModel { model ?? makeModel(reviews) }

    /// Sets the model a fixture preview built (the pane has no review store of its own then).
    func adopt(_ model: PRReviewWindowModel) { self.model = model }

    private func route() {
        let dashboard = DashboardController.shared
        dashboard.show(pane: .workPullRequests)
        // An open dashboard keeps its pane on show; move it here.
        dashboard.state.pane = .workPullRequests
    }

    private func makeModel(_ reviews: ReviewStore) -> PRReviewWindowModel {
        let list = PRListSource()
        list.prs = reviews.toReview.filter { PRReviewStore.supports($0) }
        list.mine = reviews.mine.filter { PRReviewStore.supportsOwn($0) }
        list.branches = reviews.autoReview.branchPRs
        cancellable = Publishers.CombineLatest3(reviews.$toReview, reviews.$mine, reviews.autoReview.$ledger).sink { [weak list] toReview, mine, ledger in
            guard let list else { return }
            list.prs = toReview.filter { PRReviewStore.supports($0) }
            list.mine = mine.filter { PRReviewStore.supportsOwn($0) }
            list.branches = PRReviewStore.branchPRs(in: ledger)
        }
        let model = PRReviewWindowModel(store: reviews.autoReview, list: list)
        model.refresh = reviews.refresh
        model.refreshAction = { [weak reviews] repoKey in reviews?.refreshNow(repoKey: repoKey) }
        self.model = model
        return model
    }
}

// MARK: The window

struct PRReviewWindowView: View {
    static func isConfirm(_ overlay: PRReviewWindowModel.Overlay?) -> Bool {
        guard let overlay else { return false }
        return overlay != .branch && overlay != .lessons
    }

    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    @ObservedObject var list: PRListSource

    /// Under a window of about 1300 pt the dashboard folds its sidebar and this pane is under 1030 pt: the list narrows (as in the 1200 x 800 picture).
    /// Under 560 pt (a very small window) the list becomes the picker (the compact list, also on the shortcut).
    static let slimWidth: CGFloat = 1030
    static let compactWidth: CGFloat = 560

    private enum SidebarFocus: Hashable { case search, list }
    @FocusState private var focus: SidebarFocus?

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < Self.compactWidth
            ZStack {
                Group {
                    if list.all.isEmpty {
                        emptyState
                    } else if compact {
                        VStack(spacing: 0) {
                            compactPicker
                            Divider()
                            pane
                        }
                    } else {
                        HStack(spacing: 0) {
                            PRListColumn(model: model, store: store, list: list, query: model.query).frame(width: geo.size.width < Self.slimWidth ? 270 : 340)
                            Divider()
                            pane
                        }
                    }
                }
            }
        }
        .sheet(isPresented: Binding(get: { Self.isConfirm(model.overlay) && model.current != nil }, set: { if !$0, Self.isConfirm(model.overlay) { model.overlay = nil } })) {
            if let overlay = model.overlay, let pr = model.current { PRReviewConfirm(model: model, store: store, pr: pr, overlay: overlay) }
        }
        .sheet(isPresented: $model.showPicker) { PRReviewPicker(model: model, store: store, list: list) }
        .sheet(isPresented: $model.showKeys) { PRReviewShortcuts(model: model) }
        .sheet(isPresented: Binding(get: { model.overlay == .lessons }, set: { if !$0, model.overlay == .lessons { model.overlay = nil } })) {
            PRReviewLessons(model: model)
        }
        .frame(minWidth: 480, minHeight: 420)
        .background(refreshShortcut)
        .background(searchShortcut)
        .background(extraShortcuts)
        .onKeyPress(characters: CharacterSet(charactersIn: "pP"), phases: .down) { press in
            guard press.modifiers.isEmpty, let id = model.current?.id, !list.branches.contains(where: { $0.id == id }) else { return .ignored }
            model.togglePin(id)
            return .handled
        }
        .onAppear { if model.selected == nil { model.selected = model.prs.first?.id }; model.refreshReplies(); model.pruneMemory() }
        .onChange(of: list.prs.map(\.id) + list.mine.map(\.id)) { model.pruneMemory() }
        .onChange(of: focus) { model.sidebarFocused = focus != nil }
    }

    /// ⌘F puts the cursor in the search box.
    private var searchShortcut: some View {
        Button("Search pull requests") { focus = .search; model.focusSearch += 1 }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
    }

    /// ⌘⇧R refreshes the lists (⌘R is Dashboard › Refresh).
    private var refreshShortcut: some View {
        Button("Refresh pull requests") { model.refreshAction?(model.current?.ref.repoKey); model.refreshReplies() }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
    }

    private var emptyState: some View {
        HStack(spacing: 0) {
            ContentUnavailableView {
                Label("No pull requests to review", systemImage: "arrow.triangle.branch")
            } description: {
                Text("Pull requests that ask for you show up here. You can also review a branch on this Mac.")
            } actions: {
                Button("Review a branch\u{2026}") { startBranchReview() }
            }
            .frame(width: 340)
            .frame(maxHeight: .infinity)
            Divider()
            paneBody
        }
    }

    private var pane: some View {
        VStack(spacing: 0) {
            if model.notListed != nil {
                Label("That pull request is no longer in your list (merged, declined or not yours to review now). Showing the first one.", systemImage: "info.circle")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                Divider()
            }
            paneBody
        }
    }

    private var paneBody: some View {
        Group {
            if model.overlay == .branch {
                PRReviewBranchDraft(model: model, store: store)
            } else if let pr = model.current {
                PRReviewDetail(model: model, store: store, pr: pr, session: model.session(for: pr))
                    .id(pr.id + "@" + (store.record(for: pr)?.record.head ?? "none") + ((store.record(for: pr)?.record.phase == .done) ? "done" : "wait"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

}

extension PRReviewWindowView {
    /// Narrow windows: the list becomes a menu above the pane.
    var compactPicker: some View {
        Button { model.showPicker = true } label: {
            HStack(spacing: 6) {
                if let pr = model.current {
                    Text(verbatim: "\(pr.ref.repo) #\(pr.ref.id)").fontWeight(.semibold).fixedSize()
                    Text(pr.title).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 0)
                Text("\(list.all.count) listed").foregroundStyle(.secondary).fixedSize()
                Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Switch pull request. \u{2318}K")
    }
}

extension PullRequest {
    /// Every reviewer with where they stand, for the header avatars and the sidebar count.
    var reviewerRows: [ReviewerRow] {
        reviewers.map { ReviewerRow(name: $0.person.name, state: $0.review == .approved ? .approved : $0.review == .changesRequested ? .changesRequested : .notYet) }
    }
}

/// The review's state in a few words, for the sidebar.
enum PRReviewBadge {
    static func short(_ record: ReviewRecord?, outdated: Bool, progress: ReviewProgress? = nil, queue: PRQueueView = .plain, own: Bool = false) -> (text: String, color: Color, symbol: String) {
        // The words and symbols are the one vocabulary (PRReviewState.swift); only the tail of a running review is live.
        let line = ReviewStateVocabulary.line(record: record, outdated: outdated, own: own)
        let color: Color
        switch line.kind {
        case .ready: color = Color.green
        case .needsLook: color = Color.yellow
        case .notReady: color = Color.red
        case .failed: color = Color.red
        case .reviewing: color = Color.accentColor
        default: color = Color.secondary
        }
        guard let record else { return (line.text, color, line.symbol) }
        if record.phase == .queued, let text = queue.previousCommitText { return (text, Color.accentColor, "ellipsis") }
        if record.phase == .reviewing {
            let suffix = progress.map { $0.suffix(elapsed: max(0, Date().timeIntervalSince1970 - (record.startedAt ?? record.queuedAt))) } ?? ""
            return (line.word + (suffix.isEmpty ? "" : " \u{00B7} " + suffix), color, line.symbol)
        }
        return (line.text, color, line.symbol)
    }

    static func gate(_ record: ReviewRecord?) -> MergeGate? { record?.phase == .done ? record?.mergeGate?.gate : nil }

    static func pipeline(_ pr: PullRequest) -> (text: String, color: Color) {
        guard let state = pr.build?.state else { return ("No pipeline", Color.secondary) }
        switch state {
        case .succeeded: return ("Pipeline passed", Color.green)
        case .failed: return ("Pipeline failed", Color.red)
        case .canceled: return ("Pipeline stopped", Color.secondary)
        case .queued, .running, .paused: return ("Pipeline running", Color.yellow)
        }
    }
}

// MARK: The selected pull request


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
            nativeHeader.zIndex(1)
            Divider()
            if let session {
                PRReviewTimeline(model: model, store: store, pr: pr, session: session)
            } else {
                nativeStatus
            }
        }
        .reviewProgress(record: watched, folder: watched.flatMap { store.folder(for: $0) }, replies: store.autoReading[pr.ref.key])
        .onAppear {
            store.refreshWriteToken()
            model.loadBehind(pr)
            model.loadChanges(pr)
        }
        .onChange(of: pr.head) { model.forgetBehind(pr.id); model.loadBehind(pr) }
    }


    /// The one line under the actions: a click's progress or result, else why the main action is off.
    func statusLine(found: (record: ReviewRecord, outdated: Bool)?) -> (text: String, color: Color)? {
        let id = pr.id
        if let acting = store.acting[id] { return (acting, Color.secondary) }
        if let notice = store.notices[id] { return (notice, store.noticeFailed(id) ? Color.yellow : Color.green) }
        guard let record = found?.record, record.phase == .done, let verdict = record.verdict, record.own != true, pr.role != .mine else { return nil }
        // Why the Approve button is off, always in view (the same words as its tooltip).
        if case .blocked(let why) = store.gate(.approve, for: pr) {
            let line = record.mergeGate.map { $0.gate != .ready ? $0.offLine : "Approve is off: \(why)" } ?? "Approve is off: \(why)"
            if store.overrideGate(for: pr, session: session).isAvailable { return (line + ". Approve anyway is yours to use.", Color.secondary) }
            if record.mergeGate?.gate != .ready, record.mergeGate != nil { return (line, Color.secondary) }
            if store.overrideGate(for: pr, session: session).isAvailable { return ("Approve is off: \(why). Approve anyway is yours to use.", Color.secondary) }
            return ("Approve is off: \(why)", Color.secondary)
        }
        if verdict == .requestChanges, case .blocked(let why) = store.gate(.requestChanges, for: pr) { return ("Request changes is off: " + why, Color.secondary) }
        return nil
    }

    static func reason(_ gate: ReviewGate) -> String {
        if case .blocked(let why) = gate { return why }
        return ""
    }
}

// MARK: Confirms

/// The second click: what is about to be sent, listed, over a dimmed window. Nothing leaves
/// without "Confirm".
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

/// "Lessons · 3": proposals waiting for the reviewer.
struct PRReviewLessonsButton: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject private var lessons = LessonsStore.shared

    var body: some View {
        if !lessons.pending.isEmpty {
            Button { model.overlay = .lessons } label: {
                Label("Lessons \u{00B7} \(lessons.pending.count)", systemImage: "lightbulb").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.tint)
            .padding(.horizontal, 6).padding(.vertical, 6)
            .help("What the reviews could learn from what you did. Nothing is saved until you add it.")
            .ax("Lessons waiting")
        }
    }
}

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
