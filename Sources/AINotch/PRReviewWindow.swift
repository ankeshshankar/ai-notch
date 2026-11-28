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
    }

    let store: PRReviewStore
    let list: PRListSource
    @Published var selected: String?
    @Published var overlay: Overlay?
    /// "3 new commits since the review", by pull request, once counted.
    @Published private(set) var behind: [String: String] = [:]
    /// The comment card the keyboard is on.
    @Published var focusedCard: String?
    /// The shortcuts popover.
    @Published var showKeys = false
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

    /// Reads the replies for the pull requests that have a review (the sidebar's "N replies"); the open one is read by its own session.
    func refreshReplies() {
        for pr in prs where pr.role != .mine {
            guard let found = store.record(for: pr), found.record.phase == .done else { continue }
            let (ref, head) = (pr.ref, found.record.head)
            Task { @MainActor in await store.refreshReplies(ref, head: head) }
        }
    }

    /// ⌘R and the Re-review button: a follow-up when the pull request has new commits since a finished review.
    func reReview(_ pr: PullRequest, pick: ReviewPick? = nil) {
        guard store.record(for: pr)?.record.isActive != true else { return }
        store.reviewNow(pr, pick: pick)
    }
}

@MainActor
final class PRReviewWindowController: NSObject, NSWindowDelegate {
    static let shared = PRReviewWindowController()
    weak var reviews: ReviewStore?
    /// A preview's window quits the app when it closes.
    var quitsOnClose = false
    private var window: NSWindow?
    private(set) var model: PRReviewWindowModel?
    private var cancellable: AnyCancellable?

    /// Opens the window on a pull request (or the first one I review).
    func show(_ id: String? = nil, confirm: ReviewAction? = nil) {
        guard let reviews else { return }
        let model = self.model ?? makeModel(reviews)
        if let id { model.select(id) } else if model.selected == nil { model.selected = model.prs.first?.id }
        // A row's Approve opens the window on its confirm; the click that sends is made there.
        if let confirm, id != nil { model.overlay = .action(confirm) }
        present(model)
    }

    /// A preview's window on its own fixtures.
    func show(model: PRReviewWindowModel) {
        self.model = model
        present(model)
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

    private func present(_ model: PRReviewWindowModel) {
        let window = self.window ?? makeWindow(model)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // No text field takes the focus (and selects its text) on open; the user clicks where to type.
        DispatchQueue.main.async { window.makeFirstResponder(nil) }
    }

    private func makeWindow(_ model: PRReviewWindowModel) -> NSWindow {
        let host = NSHostingController(rootView: PRReviewWindowView(model: model, store: model.store, list: model.list))
        host.sizingOptions = []
        let window = SetupNSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.collectionBehavior = [.fullScreenPrimary]
        window.title = "Pull request review"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 480, height: 420)
        window.delegate = self
        let screen = (NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let size = NSSize(width: min(1040, screen.width - 80), height: min(760, screen.height - 80))
        window.setContentSize(size)
        window.setFrameOrigin(NSPoint(x: (screen.midX - size.width / 2).rounded(), y: (screen.midY - size.height / 2).rounded()))
        window.setFrameAutosaveName("AINotchPRReview")
        self.window = window
        return window
    }

    /// The window's number and frame, for a preview's screenshots.
    var windowInfo: (number: Int, frame: NSRect)? { window.map { ($0.windowNumber, $0.frame) } }

    func resize(to size: NSSize) {
        guard let window else { return }
        window.setContentSize(size)
    }

    func windowWillClose(_ notification: Notification) {
        model?.markCurrentSeen()
        if quitsOnClose { NSApp.terminate(nil) }
        // The window's tree goes; the model (and any chat turn running) stays for the next opening.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, !window.isVisible, !window.isMiniaturized else { return }
            window.delegate = nil
            window.contentViewController = nil
            self.window = nil
        }
    }
}

// MARK: The window

struct PRReviewWindowView: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    @ObservedObject var list: PRListSource

    /// Below this width the list of pull requests becomes a menu above the pane.
    static let compactWidth: CGFloat = 700

    private enum SidebarFocus: Hashable { case search, list }
    @FocusState private var focus: SidebarFocus?

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < Self.compactWidth
            ZStack {
                Palette.surface.ignoresSafeArea()
                Group {
                    if list.all.isEmpty {
                        emptyState
                    } else if compact {
                        VStack(spacing: 0) {
                            picker
                            Divider()
                            pane
                        }
                    } else {
                        HStack(spacing: 0) {
                            sidebar.frame(width: 250)
                            Divider()
                            pane
                        }
                    }
                }
                if model.overlay == .branch {
                    PRReviewBranchPicker(model: model, store: store)
                } else if model.overlay == .lessons {
                    PRReviewLessons(model: model)
                } else if let overlay = model.overlay, let pr = model.current {
                    PRReviewConfirm(model: model, store: store, pr: pr, overlay: overlay)
                }
            }
        }
        .frame(minWidth: 480, minHeight: 420)
        .background(refreshShortcut)
        .background(searchShortcut)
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

    /// ⌘⇧R refreshes the lists (⌘R stays Re-review).
    private var refreshShortcut: some View {
        Button("Refresh pull requests") { model.refreshAction?(model.current?.ref.repoKey); model.refreshReplies() }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "checklist").font(Typo.figure()).foregroundStyle(Palette.ink3).decorative()
            Text("No pull requests to review").font(Typo.title(.medium)).foregroundStyle(Palette.ink2)
            Text("The ones you are asked to review show here, in repositories with a clone in builds.json.")
                .font(Typo.label()).foregroundStyle(Palette.ink3).multilineTextAlignment(.center)
            PRReviewPill(title: "Review a branch…", symbol: "arrow.triangle.branch") { model.overlay = .branch }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pane: some View {
        Group {
            if let pr = model.current {
                PRReviewDetail(model: model, store: store, pr: pr, session: model.session(for: pr))
                    .id(pr.id + "@" + (store.record(for: pr)?.record.head ?? "none") + ((store.record(for: pr)?.record.phase == .done) ? "done" : "wait"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        let layout = model.layout()
        let byID = Dictionary(list.all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return VStack(alignment: .leading, spacing: 0) {
            searchBar(layout)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if layout.searching {
                            if layout.sections.isEmpty {
                                Text("No pull request matches \u{201C}\(model.query.trimmingCharacters(in: .whitespaces))\u{201D}. Press Esc to see all \(layout.searched).")
                                    .font(Typo.label()).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 6).padding(.top, 10)
                            }
                            ForEach(layout.sections) { section in sectionBody(section, byID: byID) }
                        } else {
                            // "To review" heads the state groups (or sits where they would, when none shows).
                            let titleAt = layout.sections.first { if case .group = $0.kind { return true } else { return false } }?.id ?? layout.sections.first { $0.kind == .mine }?.id
                            if titleAt == nil { sectionTitle("To review · \(list.prs.count)") }
                            ForEach(layout.sections) { section in
                                if section.id == titleAt { sectionTitle("To review · \(list.prs.count)") }
                                sectionBody(section, byID: byID)
                            }
                            if !list.branches.isEmpty { sectionTitle("Branches · \(list.branches.count)"); rows(list.branches.map(\.id), byID: byID, pinnable: false) }
                            Button { model.overlay = .branch } label: {
                                Label("Review a branch…", systemImage: "arrow.triangle.branch").font(Typo.label(.medium)).foregroundStyle(Palette.bitbucket)
                                    .padding(.horizontal, 6).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .ax("Review a branch")
                            PRReviewLessonsButton(model: model)
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 8).padding(.top, 4)
                }
                .focusable()
                .focused($focus, equals: .list)
                .focusEffectDisabled()
                .onKeyPress(phases: .down) { press in listKey(press) }
                .onChange(of: model.selected) {
                    if let id = model.selected { withAnimation(Motion.ease(0.15)) { proxy.scrollTo("row-" + id) } }
                }
                .onChange(of: model.scrollToSelected) {
                    // After the search is cleared the rows are back one beat later.
                    DispatchQueue.main.async { if let id = model.selected { proxy.scrollTo("row-" + id, anchor: .center) } }
                }
            }
        }
        .background(Palette.panel)
    }

    /// The search box, its count and the refresh button.
    private func searchBar(_ layout: SidebarLayout) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(Typo.micro(.bold)).foregroundStyle(Palette.ink3).decorative()
                    TextField("Search pull requests", text: $model.query)
                        .textFieldStyle(.plain).font(Typo.label())
                        .focused($focus, equals: .search)
                        .onSubmit { if model.openFirstMatch() { focus = .list } }
                        .onExitCommand { model.clearSearch(); focus = .list }
                        .onKeyPress(.downArrow) { focus = .list; return .handled }
                        .ax("Search pull requests", hint: "Number, title, author, branch, repository or ticket")
                    if !model.query.isEmpty {
                        Button { model.clearSearch(); focus = .list } label: {
                            Image(systemName: "xmark.circle.fill").font(Typo.label()).foregroundStyle(Palette.ink3)
                        }
                        .buttonStyle(.plain).help("Clear the search (Esc)").ax("Clear the search")
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.inset))
                if let state = model.refresh {
                    PRRefreshButton(state: state, updatedAt: state.updatedAt, now: Date().timeIntervalSince1970) { model.refreshAction?(model.current?.ref.repoKey); model.refreshReplies() }
                }
            }
            if layout.searching {
                Text("\(layout.matches) of \(layout.searched)").font(Typo.caption(.medium)).foregroundStyle(Palette.ink3).padding(.horizontal, 4)
                    .accessibilityLabel("\(layout.matches) of \(layout.searched) pull requests match")
            }
        }
        .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 4)
    }

    @ViewBuilder private func sectionBody(_ section: SidebarSection, byID: [String: PullRequest]) -> some View {
        switch section.kind {
        case .pinned:
            sectionTitle("Pinned · \(section.total)", info: "Kept at the top until it is merged or declined. Hover a row, or right-click it, to pin or unpin.")
            rows(section.keys, byID: byID)
        case .recent:
            sectionTitle("Recent")
            ForEach(section.keys, id: \.self) { key in
                if let pr = byID[key] { PRReviewRecentRow(pr: pr, selected: pr.id == model.current?.id) { model.select(pr.id) } }
            }
        case .group, .mine:
            collapsibleHeader(section)
            if !section.collapsed {
                if section.pinnedAbove > 0 {
                    Text("\(section.pinnedAbove) pinned above").font(Typo.caption()).foregroundStyle(Palette.ink3).padding(.horizontal, 6).padding(.bottom, 2)
                }
                rows(section.keys, byID: byID)
            }
        case .results:
            rows(section.keys, byID: byID)
        }
    }

    private func collapsibleHeader(_ section: SidebarSection) -> some View {
        let info: String? = {
            switch section.kind {
            case .group(let group): return group.info
            case .mine: return "Your own open pull requests. Review one by hand: the result is for you only, nothing is posted, approved or requested."
            default: return nil
            }
        }()
        return HStack(spacing: 4) {
            Button { model.toggleSection(section.id, folded: section.collapsed) } label: {
                HStack(spacing: 4) {
                    Image(systemName: section.collapsed ? "chevron.right" : "chevron.down").font(Typo.micro(.bold)).foregroundStyle(Palette.ink3).frame(width: 10).decorative()
                    Text("\(section.title) · \(section.total)").font(Typo.label(.semibold)).foregroundStyle(Palette.ink2).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .ax("\(section.title), \(section.total)", value: section.collapsed ? "Folded" : "Open", hint: section.collapsed ? "Opens the group" : "Folds the group")
            if let info { InfoMark(text: info) }
        }
        .padding(.horizontal, 4).padding(.top, 8)
    }

    private func sectionTitle(_ text: String, info: String? = nil) -> some View {
        HStack(spacing: 4) {
            Text(text).font(Typo.caption(.semibold)).foregroundStyle(Palette.ink3)
            if let info { InfoMark(text: info) }
        }
        .padding(.horizontal, 4).padding(.top, 6)
    }

    private func rows(_ keys: [String], byID: [String: PullRequest], pinnable: Bool = true) -> some View {
        ForEach(keys, id: \.self) { key in
            if let pr = byID[key] {
                PRReviewSidebarRowHost(pr: pr, store: store, selected: pr.id == model.current?.id, pinned: model.memory.isPinned(pr.id), pinnable: pinnable,
                                       select: { model.select(pr.id) }, togglePin: { model.togglePin(pr.id) })
                    .id("row-" + pr.id)
            }
        }
    }

    /// ↑ ↓ walk the rows, P pins or unpins the open one, Esc clears the search; only while the list has the keyboard.
    private func listKey(_ press: KeyPress) -> KeyPress.Result {
        guard !press.modifiers.contains(.command) else { return .ignored }
        switch press.key {
        case .upArrow: model.moveSelection(by: -1); return .handled
        case .downArrow: model.moveSelection(by: 1); return .handled
        case .escape: if !model.query.isEmpty { model.clearSearch(); return .handled }; return .ignored
        default:
            if press.characters.lowercased() == "p", let id = model.current?.id, list.prs.contains(where: { $0.id == id }) || list.mine.contains(where: { $0.id == id }) {
                model.togglePin(id); return .handled
            }
            return .ignored
        }
    }

    private var picker: some View {
        Menu {
            ForEach(list.all) { pr in
                Button("\(pr.ref.repo) #\(pr.ref.id) · \(pr.title)") { model.select(pr.id) }
            }
        } label: {
            HStack(spacing: 6) {
                if let pr = model.current {
                    Text(verbatim: "\(pr.ref.repo) #\(pr.ref.id)").font(Typo.label(.semibold)).foregroundStyle(Palette.ink2).fixedSize()
                    Text(pr.title).font(Typo.body(.medium)).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 0)
                Text("\(list.all.count) listed").font(Typo.label()).foregroundStyle(Palette.ink3).fixedSize()
                Image(systemName: "chevron.up.chevron.down").font(Typo.micro(.bold)).foregroundStyle(Palette.ink3).decorative()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .background(Palette.panel)
    }
}

extension PullRequest {
    /// Every reviewer with where they stand, for the header avatars and the sidebar count.
    var reviewerRows: [ReviewerRow] {
        reviewers.map { ReviewerRow(name: $0.person.name, state: $0.review == .approved ? .approved : $0.review == .changesRequested ? .changesRequested : .notYet) }
    }
}

/// A round initial with the reviewer's name and state, in the header.
struct PRReviewReviewerChip: View {
    var row: ReviewerRow

    private var color: Color {
        switch row.state {
        case .approved: return Palette.done
        case .changesRequested: return Palette.waiting
        case .notYet: return Palette.ink3
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(row.initial).font(Typo.micro(.bold)).foregroundStyle(Palette.onDone)
                .frame(width: 16, height: 16).background(Circle().fill(color)).decorative()
            Text(row.name).font(Typo.label()).foregroundStyle(Palette.ink2).lineLimit(1)
            Text(row.state.label).font(Typo.label(.medium)).foregroundStyle(color).lineLimit(1)
        }
        .fixedSize()
        .ax("Reviewer \(row.name)", value: row.state.label)
    }
}

/// The review's state in a few words, for the sidebar.
enum PRReviewBadge {
    static func short(_ record: ReviewRecord?, outdated: Bool, progress: ReviewProgress? = nil, queue: PRQueueView = .plain) -> (text: String, color: Color, symbol: String) {
        guard let record else { return ("Not reviewed", Palette.ink3, "circle.dashed") }
        let older = outdated ? " · older" : ""
        switch record.phase {
        case .queued:
            if let text = queue.previousCommitText { return (text, Palette.claude, "ellipsis") }
            return ("Queued", Palette.ink3, "clock")
        case .reviewing:
            let suffix = progress.map { $0.suffix(elapsed: max(0, Date().timeIntervalSince1970 - (record.startedAt ?? record.queuedAt))) } ?? ""
            return ("Reviewing" + (suffix.isEmpty ? "" : " · " + suffix), Palette.claude, "ellipsis")
        case .cancelled: return ("Cancelled", Palette.ink3, "slash.circle")
        case .failed: return ("Failed", Palette.failed, "exclamationmark.triangle")
        case .done:
            if let gate = record.mergeGate?.gate {
                let look = PRReviewGate.style(gate)
                return (gate.shortTitle + older, look.color, look.symbol)
            }
            let approve = record.verdict == .approve
            return ((approve ? "Approve" : "Changes") + older, approve ? Palette.done : Palette.waiting, approve ? "checkmark.seal" : "xmark.seal")
        }
    }

    static func gate(_ record: ReviewRecord?) -> MergeGate? { record?.phase == .done ? record?.mergeGate?.gate : nil }

    static func pipeline(_ pr: PullRequest) -> (text: String, color: Color) {
        guard let state = pr.build?.state else { return ("No pipeline", Palette.ink3) }
        switch state {
        case .succeeded: return ("Pipeline passed", Palette.done)
        case .failed: return ("Pipeline failed", Palette.failed)
        case .canceled: return ("Pipeline stopped", Palette.ink3)
        case .queued, .running, .paused: return ("Pipeline running", Palette.waiting)
        }
    }
}

/// A sidebar row with its pin: a hover button, a small pin when pinned, and the same in the right-click menu.
private struct PRReviewSidebarRowHost: View {
    var pr: PullRequest
    @ObservedObject var store: PRReviewStore
    var selected: Bool
    var pinned: Bool
    var pinnable: Bool
    var select: () -> Void
    var togglePin: () -> Void
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: select) { PRReviewSidebarRow(pr: pr, store: store, selected: selected) }
                .buttonStyle(.plain)
                .ax("\(pr.ref.repo) #\(pr.ref.id)", value: pr.title + (pinned ? ", pinned" : ""), selected: selected)
            if pinnable {
                if hovering {
                    Button(action: togglePin) {
                        Image(systemName: pinned ? "pin.slash.fill" : "pin.fill").font(Typo.micro(.bold)).foregroundStyle(Palette.ink2)
                            .frame(width: 20, height: 20).background(Circle().fill(Palette.chip)).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(pinned ? "Unpin" : "Pin to the top")
                    .ax(pinned ? "Unpin" : "Pin to the top")
                    .padding(6)
                } else if pinned {
                    Image(systemName: "pin.fill").font(Typo.micro(.bold)).foregroundStyle(Palette.ink3).padding(10).decorative()
                }
            }
        }
        .onHover { hovering = $0 }
        .onAppear { if PRReviewDev.hoverNumber == pr.ref.id { hovering = true } }
        .contextMenu {
            if pinnable { Button(pinned ? "Unpin" : "Pin to the top", action: togglePin) }
            if let url = pr.url { Button("Copy link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.absoluteString, forType: .string) } }
        }
    }
}

/// One line for a pull request opened lately: a shortcut, not a second card.
private struct PRReviewRecentRow: View {
    var pr: PullRequest
    var selected: Bool
    var select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 5) {
                Text(verbatim: "#\(pr.ref.id)").font(Typo.label(.semibold)).foregroundStyle(Palette.ink2).fixedSize()
                Text(pr.title).font(Typo.label()).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Palette.card : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(selected ? Palette.bitbucket.opacity(0.6) : Color.clear, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("\(pr.ref.repo) #\(pr.ref.id) · \(pr.title)")
        .ax("Recent: \(pr.ref.repo) #\(pr.ref.id)", value: pr.title, selected: selected)
    }
}

private struct PRReviewSidebarRow: View {
    var pr: PullRequest
    @ObservedObject var store: PRReviewStore
    var selected: Bool
    @ObservedObject private var progress = ReviewProgressCenter.shared

    var body: some View {
        let found = store.record(for: pr)
        let queue = found?.record.phase == .queued ? store.queueView(for: pr) : .plain
        let live = found?.record.phase == .reviewing || queue.previousCommitText != nil ? progress.progress[pr.ref.key] : nil
        let badge = PRReviewBadge.short(found?.record, outdated: found?.outdated ?? false, progress: live, queue: queue)
        let pipeline = PRReviewBadge.pipeline(pr)
        let reviewers = ReviewerSummary(pr.reviewerRows)
        VStack(alignment: .leading, spacing: 3) {
            Text(pr.ref.id < 0 ? pr.ref.repo : "\(pr.ref.repo) #\(pr.ref.id)").font(Typo.label(.semibold)).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.tail)
            Text(pr.title).font(Typo.body(.medium)).foregroundStyle(Palette.ink).lineLimit(2).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    Image(systemName: badge.symbol).font(Typo.micro(.bold)).decorative()
                    Text(badge.text).font(Typo.label(.medium)).lineLimit(1)
                }
                .foregroundStyle(badge.color)
                Text(pipeline.text).font(Typo.label()).foregroundStyle(pipeline.color).lineLimit(1)
            }
            if let replies = store.unseenReplies[pr.ref.key], replies > 0 {
                Label(ReplySeen.label(replies), systemImage: "arrowshape.turn.up.left.fill").font(Typo.label(.medium)).foregroundStyle(Palette.claude)
                    .labelStyle(.titleAndIcon).lineLimit(1)
            }
            if !reviewers.text.isEmpty {
                HStack(spacing: 4) {
                    Text(reviewers.text).font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(1)
                    if reviewers.hasChanges {
                        Image(systemName: "xmark.circle.fill").font(Typo.micro(.bold)).foregroundStyle(Palette.waiting)
                            .help("A reviewer asked for changes").decorative()
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Palette.card : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(selected ? Palette.bitbucket.opacity(0.6) : Color.clear, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .reviewProgress(record: found?.record, folder: found.flatMap { store.folder(for: $0.record) })
    }
}

// MARK: The selected pull request

struct PRReviewPill: View {
    var title: String
    var symbol: String? = nil
    var prominent = false
    var destructive = false
    var enabled = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(Typo.micro(.bold)).decorative() }
                Text(title).font(Typo.label(.medium)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(prominent ? Palette.onDone : destructive ? Palette.waiting : Palette.ink2)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(prominent ? Palette.done : Palette.chip))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .ax(title)
    }
}

/// A re-review of this commit ended without a result; the earlier result stays below. The reason, and Re-review.
struct PRReviewAttemptBanner: View {
    var attempt: ReviewRecord
    var onReReview: () -> Void

    var body: some View {
        let failed = attempt.phase == .failed
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: failed ? "exclamationmark.octagon.fill" : "stop.circle.fill").font(Typo.label(.bold))
                .foregroundStyle(failed ? Palette.failed : Palette.ink2).decorative()
            VStack(alignment: .leading, spacing: 2) {
                Text(failed ? "Re-review failed" : "Re-review cancelled").font(Typo.label(.semibold)).foregroundStyle(failed ? Palette.failed : Palette.ink2)
                if failed {
                    Text(attempt.error ?? "It did not finish.").font(Typo.label()).foregroundStyle(Palette.ink2)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            Spacer(minLength: 6)
            PRReviewPill(title: "Re-review", symbol: "arrow.clockwise", action: onReReview)
                .help("Starts the review of this commit again. The earlier result below stays until a new one is in. ⌘R")
            InfoMark(text: "The earlier review of this commit is still shown, with its cards, gate and report. Nothing from the run that ended is used.")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill((failed ? Palette.failed : Palette.ink3).opacity(0.10)))
        .ax(failed ? "Re-review failed: \(attempt.error ?? "")" : "Re-review cancelled")
    }
}

struct PRReviewDetail: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    var pr: PullRequest
    var session: PRChatSession?
    @ObservedObject private var progress = ReviewProgressCenter.shared

    /// The run whose live view the page shows: the newest commit's, or, while it waits, the older commit's that is running.
    private var watched: ReviewRecord? {
        if case .previousRunning(let running, _) = store.queueView(for: pr) { return running }
        return store.record(for: pr)?.record
    }

    var body: some View {
        VStack(spacing: 0) {
            header.zIndex(1)
            Divider()
            if let session {
                PRReviewTimeline(model: model, store: store, pr: pr, session: session)
            } else {
                status
            }
        }
        .reviewProgress(record: watched, folder: watched.flatMap { store.folder(for: $0) }, replies: store.autoReading[pr.ref.key])
        .onAppear {
            store.refreshWriteToken()
            model.loadBehind(pr)
        }
        .onChange(of: pr.head) { model.forgetBehind(pr.id); model.loadBehind(pr) }
    }

    /// No finished review yet: what is going on, in the chat's place.
    private var status: some View {
        let found = store.record(for: pr)
        let record = found?.record
        if case .previousRunning(let running, let restarts) = store.queueView(for: pr) {
            // The newest commit waits: the run that is going on stays on screen, with one line about the new commit.
            return AnyView(ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: restarts ? "arrow.counterclockwise" : "arrow.turn.down.right").font(Typo.micro(.bold)).decorative()
                        Text(ReviewQueueRules.newCommitLine(newHead: pr.head ?? running.head, restarts: restarts)).font(Typo.label(.medium)).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Palette.waiting)
                    .ax(ReviewQueueRules.newCommitLine(newHead: pr.head ?? running.head, restarts: restarts))
                    if let live = progress.progress[pr.ref.key] {
                        ReviewProgressPanel(progress: live, since: running.startedAt ?? running.queuedAt)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .padding(14)
            })
        }
        if record?.phase == .reviewing, let live = progress.progress[pr.ref.key] {
            return AnyView(ScrollView {
                ReviewProgressPanel(progress: live, since: record?.startedAt ?? record?.queuedAt)
                    .padding(14)
            })
        }
        return AnyView(VStack(spacing: 8) {
            Spacer(minLength: 0)
            switch record?.phase {
            case nil:
                Text("Not reviewed yet").font(Typo.title(.medium)).foregroundStyle(Palette.ink2)
                Text(pr.role == .mine ? "Review my PR starts a read-only review for you only: the findings come back as a checklist, nothing is posted."
                                      : "Review now starts a read-only review of the latest commit. The result, its suggested comments and a chat about it show here.")
                    .font(Typo.label()).foregroundStyle(Palette.ink3).multilineTextAlignment(.center)
            case .queued?, .reviewing?:
                ProgressView().controlSize(.small)
                Text(record?.phase == .queued ? "Review queued" : "Reviewing…").font(Typo.title(.medium)).foregroundStyle(Palette.ink2)
                Text(record?.phase == .queued ? (store.queueView(for: pr).behindText ?? "It runs on its own and can take several minutes.")
                                              : "It runs on its own and can take several minutes.").font(Typo.label()).foregroundStyle(Palette.ink3)
                    .multilineTextAlignment(.center)
            case .failed?:
                Text("The review failed").font(Typo.title(.medium)).foregroundStyle(Palette.failed)
                Text(record?.error ?? "It did not finish.").font(Typo.label()).foregroundStyle(Palette.ink3).multilineTextAlignment(.center)
                if let reached = progress.progress[pr.ref.key], reached.current != nil, record?.startedAt != nil {
                    ReviewProgressPanel(progress: reached, since: nil, stopped: true).padding(.top, 6)
                }
            default:
                Text("The review was cancelled").font(Typo.title(.medium)).foregroundStyle(Palette.ink2)
            }
            Spacer(minLength: 0)
            if pr.role == .mine || record?.own == true, pr.ref.id > 0 {
                PROwnOthersPanel(handoff: model.handoff(for: pr), store: store, pr: pr)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity))
    }

    private var header: some View {
        let id = pr.id
        let found = store.record(for: pr)
        let record = found?.record
        let active = record?.isActive == true
        let pipeline = PRReviewBadge.pipeline(pr)
        let own = pr.role == .mine || record?.own == true
        return VStack(alignment: .leading, spacing: 6) {
            Text(pr.title).font(Typo.title(.semibold)).foregroundStyle(Palette.ink)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            PRReviewFlow(spacing: 10, rowSpacing: 3) {
                Text(pr.ref.id < 0 ? pr.ref.repo : "\(pr.ref.repo) #\(pr.ref.id)").font(Typo.label(.semibold)).foregroundStyle(Palette.ink2)
                if pr.ref.id > 0 { Text(pr.author.name).font(Typo.label()).foregroundStyle(Palette.ink2) }
                if own {
                    Text("For you only").font(Typo.label(.medium)).foregroundStyle(Palette.claude)
                        .help("Your own work: nothing is posted, approved or requested from here. The findings are a checklist.")
                }
                Text("\(pr.source ?? "—") → \(pr.destination ?? "—")").font(Typo.label(mono: true)).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                if pr.ref.id > 0 { Text(pipeline.text).font(Typo.label(.medium)).foregroundStyle(pipeline.color) }
                if let head = pr.head { Text(String(head.prefix(7))).font(Typo.label(mono: true)).foregroundStyle(Palette.ink3).help("Head commit") }
                if let found { PRReviewChip(pr: pr, store: store).fixedSize(horizontal: false, vertical: true).id(found.record.phase) }
                if let record, record.phase == .done {
                    Text("Reviewed with \(record.reviewEngine == .cursor ? CursorMenuState.shared.label(record.pick) : record.reviewModel.label)").font(Typo.label(.medium)).foregroundStyle(Palette.ink3)
                        .help(record.reviewEngine == .cursor ? "Run by the Cursor agent on \(record.pick.model), read only." : record.reviewModel.detail)
                }
            }
            let reviewerRows = pr.reviewerRows
            if !reviewerRows.isEmpty {
                PRReviewFlow(spacing: 10, rowSpacing: 3) {
                    ForEach(Array(reviewerRows.enumerated()), id: \.offset) { _, row in PRReviewReviewerChip(row: row) }
                }
            }
            if let text = model.behind[id], found?.outdated == true {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.2.circlepath").font(Typo.micro(.bold)).decorative()
                    Text(text + (record?.verdict != nil ? ". A follow-up covers just them." : ". Re-review to cover them.")).font(Typo.label(.medium)).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Palette.waiting)
            }
            if let gate = record?.mergeGate, record?.phase == .done, record?.own != true {
                PRReviewGatePanel(gate: gate, older: found?.outdated == true)
            }
            if let attempt = store.failedAttempt(for: pr), !active {
                PRReviewAttemptBanner(attempt: attempt) { model.reReview(pr) }
            }
            if let record, let refused = record.refusalText {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(refused + (record.refusalBlocksApprove ? " Approve is off." : ""))
                        .font(Typo.label()).foregroundStyle(Palette.waiting).fixedSize(horizontal: false, vertical: true)
                    InfoMark(text: "Claude Code refused a tool call the review asked for (not in its allowed list). The verdict stands. "
                             + "Approve stays off only while the run cannot show it read every file; Approve anyway stays open and its confirm names the refusal.")
                }
            }
            actions(id: id, found: found, active: active, own: own).zIndex(1)
            if session != nil, let live = progress.progress[pr.ref.key], record?.phase == .reviewing || (store.autoReading[pr.ref.key] != nil && !active) {
                ReviewProgressPanel(progress: live, since: record?.phase == .reviewing ? (record?.startedAt ?? record?.queuedAt) : store.autoReading[pr.ref.key])
            }
            if let line = statusLine(found: found) {
                Text(line.text).font(Typo.label(.medium)).foregroundStyle(line.color).fixedSize(horizontal: false, vertical: true)
                    .onTapGesture { store.clearNotice(id) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel)
    }

    private func actions(id: String, found: (record: ReviewRecord, outdated: Bool)?, active: Bool, own: Bool) -> some View {
        let report = found.flatMap { store.reportURL($0.record) }
        let approve = store.gate(.approve, for: pr)
        let changes = store.gate(.requestChanges, for: pr)
        let followUp = found?.outdated == true && found?.record.verdict != nil
        let reviewTitle = found == nil ? (own ? "Review my PR" : "Review now") : followUp ? "Follow-up review" : "Re-review"
        return PRReviewFlow(spacing: 6, rowSpacing: 6) {
            if case .previousRunning(let running, _) = store.queueView(for: pr) {
                // Two things are going on, so two buttons that say which: the run on screen, and the commit that waits.
                PRReviewPill(title: "Stop review of \(running.head.prefix(7))", symbol: "xmark") { store.stopRunning(pr) }
                    .help("Stops the review that is running now. The newest commit is then reviewed in full.")
                PRReviewPill(title: "Skip \(pr.head.map { String($0.prefix(7)) } ?? "new commit")", symbol: "forward.end") { store.cancel(pr) }
                    .help("The running review goes on; the newest commit is not reviewed.")
            } else if active {
                PRReviewPill(title: "Cancel review", symbol: "xmark") { store.cancel(pr) }
            } else if store.failedAttempt(for: pr) == nil {
                // After a re-review that ended without a result, Re-review sits in its banner instead.
                PRReviewSplitPill(title: reviewTitle, symbol: "arrow.clockwise", pick: store.nextPick(for: pr), menuOpen: $model.modelMenuOpen,
                                  help: (followUp ? "Reviews only the new commits against the earlier findings: much faster than a full review. ⌘R" : "Starts a read-only review of the latest commit. ⌘R")
                                      + " Runs on the model shown; the arrow picks another for this review.",
                                  action: { model.reReview(pr) }, onPick: { model.reReview(pr, pick: $0) })
                    .zIndex(1)
                if followUp {
                    PRReviewPill(title: "Full re-review", symbol: "arrow.triangle.2.circlepath") { store.reviewNow(pr, full: true) }
                        .help("Reviews the whole pull request again, as the first review did.")
                }
            }
            if let report { PRReviewPill(title: "View report", symbol: "doc.text") { NSWorkspace.shared.open(report) } }
            if pr.ref.id > 0 { PRReviewPill(title: "Open on Bitbucket", symbol: "arrow.up.right.square") { SafeLink.open(pr.url, for: .bitbucket) } }
            if !own {
                PRReviewPill(title: "Request changes", destructive: true, enabled: changes.isAllowed && store.acting[id] == nil) { model.overlay = .action(.requestChanges) }
                    .help(changes.isAllowed ? "Asks the author for changes, after a confirm." : "Off: \(Self.reason(changes))")
                PRReviewPill(title: "Approve", symbol: "checkmark", prominent: true, enabled: approve.isAllowed && store.acting[id] == nil) { model.overlay = .action(.approve) }
                    .help(approve.isAllowed ? "Approves the pull request, after a confirm." : "Off: \(Self.reason(approve))")
                if !approve.isAllowed, let info = store.overrideGate(for: pr, session: session).info {
                    PRReviewPill(title: "Approve anyway", symbol: "checkmark.seal", enabled: store.acting[id] == nil) { model.overlay = .override }
                        .help("Your call over the review: every thread of yours is resolved and every card is on Skip. The confirm lists what is overridden (\(info.lines.first ?? "")).")
                }
            }
        }
    }

    /// The one line under the actions: a click's progress or result, else why the main action is off.
    private func statusLine(found: (record: ReviewRecord, outdated: Bool)?) -> (text: String, color: Color)? {
        let id = pr.id
        if let acting = store.acting[id] { return (acting, Palette.ink2) }
        if let notice = store.notices[id] { return (notice, notice.hasPrefix("Not") || notice.hasPrefix("Needs") ? Palette.waiting : Palette.done) }
        guard let record = found?.record, record.phase == .done, let verdict = record.verdict, record.own != true, pr.role != .mine else { return nil }
        // Why the Approve button is off, always in view (the same words as its tooltip).
        if case .blocked(let why) = store.gate(.approve, for: pr) {
            let line = record.mergeGate.map { $0.gate != .ready ? $0.offLine : "Approve is off: \(why)" } ?? "Approve is off: \(why)"
            if store.overrideGate(for: pr, session: session).isAvailable { return (line + ". Approve anyway is yours to use.", Palette.ink3) }
            if record.mergeGate?.gate != .ready, record.mergeGate != nil { return (line, Palette.ink3) }
            if store.overrideGate(for: pr, session: session).isAvailable { return ("Approve is off: \(why). Approve anyway is yours to use.", Palette.ink3) }
            return ("Approve is off: \(why)", Palette.ink3)
        }
        if verdict == .requestChanges, case .blocked(let why) = store.gate(.requestChanges, for: pr) { return ("Request changes is off: " + why, Palette.ink3) }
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
struct PRReviewConfirm: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    var pr: PullRequest
    var overlay: PRReviewWindowModel.Overlay

    var body: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { model.overlay = nil }
            VStack(alignment: .leading, spacing: 10) {
                switch overlay {
                case .post: postBody
                case .action(let action): actionBody(action)
                case .combined(let action): combinedBody(action)
                case .resolve(let id): resolveBody(id)
                case .resolveAll: resolveAllBody
                case .thread(let action, let id): threadBody(action, id)
                case .override: overrideBody
                case .branch, .lessons: EmptyView()
                }
            }
            .padding(16)
            .frame(maxWidth: 480)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.ink3.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
            .padding(20)
        }
        .transition(.opacity)
    }

    private var found: (record: ReviewRecord, outdated: Bool)? { store.record(for: pr) }

    @ViewBuilder private var postBody: some View {
        if let session = model.session(for: pr) {
            let pending = PostPlan.pending(session.cards)
            Text(verbatim: "Post \(pending.count) comment\(pending.count == 1 ? "" : "s") on #\(pr.ref.id)?").font(Typo.title(.semibold)).foregroundStyle(Palette.ink)
            Text("They are posted under your own Bitbucket account, inline where there is a file and line.").font(Typo.label()).foregroundStyle(Palette.ink3)
                .fixedSize(horizontal: false, vertical: true)
            if found?.outdated == true {
                Label("The pull request has new commits since the review: line numbers may be off.", systemImage: "exclamationmark.triangle")
                    .font(Typo.label(.medium)).foregroundStyle(Palette.waiting).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) { ForEach(pending) { cardRow($0) } }
            }
            .frame(maxHeight: 260)
            buttons(confirm: "Post \(pending.count) comment\(pending.count == 1 ? "" : "s")", enabled: !pending.isEmpty && !session.posting) {
                model.overlay = nil
                Task { await session.postPending() }
            }
        }
    }

    @ViewBuilder private func actionBody(_ action: ReviewAction) -> some View {
        let approve = action == .approve
        let record = found?.record
        Text(verbatim: approve ? "Approve #\(pr.ref.id)?" : "Request changes on #\(pr.ref.id)?").font(Typo.title(.semibold)).foregroundStyle(Palette.ink)
        VStack(alignment: .leading, spacing: 3) {
            Text(pr.title).font(Typo.body(.medium)).foregroundStyle(Palette.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text("Verdict \(record?.verdict?.rawValue ?? "none") · \(record?.findings?.text ?? "") · \(PRReviewBadge.pipeline(pr).text.lowercased()) · commit \(String(pr.head?.prefix(7) ?? "—"))")
                .font(Typo.label()).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
        }
        Text(approve ? "This approves the pull request on Bitbucket as you." : "This marks the pull request as needing changes on Bitbucket, as you. Post the comments you want the author to see first.")
            .font(Typo.label()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
        buttons(confirm: approve ? "Approve" : "Request changes", enabled: store.acting[pr.id] == nil) {
            model.overlay = nil
            store.perform(action, on: pr)
        }
    }

    /// "Approve anyway": what is overridden, listed (a blocking finding in plain words), then the same approve.
    @ViewBuilder private var overrideBody: some View {
        let session = model.session(for: pr)
        let info = store.overrideGate(for: pr, session: session).info
        Text(verbatim: "Approve #\(pr.ref.id) anyway?").font(Typo.title(.semibold)).foregroundStyle(Palette.ink)
        Text("The review does not allow an approval. This approves on Bitbucket, as you, over what is listed here.")
            .font(Typo.label()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
        if let info {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(info.lines.enumerated()), id: \.offset) { index, line in
                    Text(line).font(Typo.label(index == 0 || line.hasSuffix("skipped.") || line.hasPrefix("Merge gate") ? .semibold : .regular))
                        .foregroundStyle(line.contains("blocking finding") || line.hasPrefix("Blocking") || line.hasPrefix("Merge gate") || line.hasPrefix("Gate:") ? Palette.waiting : Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.subcard))
            Text("All your threads are resolved and nothing is switched on. \(PRReviewBadge.pipeline(pr).text) · commit \(String(pr.head?.prefix(7) ?? "—")).")
                .font(Typo.label()).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Not available now: " + (session.map { PRReviewDetail.reason(.blocked(reasonText(store.overrideGate(for: pr, session: $0)))) } ?? "no review")).font(Typo.label(.medium)).foregroundStyle(Palette.waiting)
        }
        buttons(confirm: "Approve anyway", enabled: info != nil && store.acting[pr.id] == nil) {
            model.overlay = nil
            if let session { store.performOverride(on: pr, session: session) }
        }
    }

    private func reasonText(_ gate: OverrideGate) -> String { if case .unavailable(let why) = gate { return why } else { return "" } }

    /// What a card will put on the pull request: the comment, a suggested change, a task.
    private func cardRow(_ card: SuggestedComment) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                PRReviewSeverityChip(severity: card.severity)
                Text(card.location ?? "General comment").font(Typo.label(mono: true)).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
                if card.postsAsSuggestion { Text("suggested change").font(Typo.label(.medium)).foregroundStyle(Palette.bitbucket) }
                if card.wantsTask { Text("+ task").font(Typo.label(.medium)).foregroundStyle(Palette.ink3) }
            }
            Text(card.body).font(Typo.label()).foregroundStyle(Palette.ink).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.subcard))
    }

    @ViewBuilder private func combinedBody(_ action: CombinedAction) -> some View {
        if let session = model.session(for: pr) {
            let pending = PostPlan.pending(session.cards)
            let tasks = pending.filter(\.wantsTask).count
            let record = found?.record
            let approve = action.final == .approve
            Text(verbatim: action.title(count: pending.count) + " on #\(pr.ref.id)?").font(Typo.title(.semibold)).foregroundStyle(Palette.ink)
            Text("In this order, all as you on Bitbucket:").font(Typo.label()).foregroundStyle(Palette.ink3)
            VStack(alignment: .leading, spacing: 3) {
                Text("1. Post \(pending.count) comment\(pending.count == 1 ? "" : "s")" + (tasks > 0 ? " and \(tasks) task\(tasks == 1 ? "" : "s")" : ""))
                    .font(Typo.label(.semibold)).foregroundStyle(Palette.ink)
                Text("2. " + (approve ? "Approve the pull request" : "Mark the pull request as needing changes"))
                    .font(Typo.label(.semibold)).foregroundStyle(Palette.ink)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) { ForEach(pending) { cardRow($0) } }
            }
            .frame(maxHeight: 220)
            Text("Verdict \(record?.verdict?.rawValue ?? "none") · \(record?.findings?.text ?? "") · \(PRReviewBadge.pipeline(pr).text.lowercased()) · commit \(String(pr.head?.prefix(7) ?? "—"))")
                .font(Typo.label()).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
            Text("If a comment fails to post, nothing after it is sent.").font(Typo.caption()).foregroundStyle(Palette.ink3)
            buttons(confirm: action.title(count: pending.count), enabled: !pending.isEmpty && !session.posting && store.acting[pr.id] == nil) {
                model.overlay = nil
                store.performCombined(action, on: pr, session: session)
            }
        }
    }

    @ViewBuilder private func resolveBody(_ id: String) -> some View {
        if let session = model.session(for: pr), let card = session.card(id) {
            Text("Resolve this thread?").font(Typo.title(.semibold)).foregroundStyle(Palette.ink)
            Text("The follow-up found it fixed. This marks the comment thread resolved on Bitbucket, as you.").font(Typo.label()).foregroundStyle(Palette.ink3)
                .fixedSize(horizontal: false, vertical: true)
            cardRow(card)
            if let reason = card.statusReason { Text(reason).font(Typo.label()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true) }
            buttons(confirm: "Resolve", enabled: !session.posting) {
                model.overlay = nil
                Task { await session.resolve(id) }
            }
        }
    }

    @ViewBuilder private var resolveAllBody: some View {
        if let session = model.session(for: pr) {
            let items = session.resolvableThreads(currentHead: pr.head)
            Text(verbatim: "Resolve \(items.count) fixed thread\(items.count == 1 ? "" : "s") on #\(pr.ref.id)?").font(Typo.title(.semibold)).foregroundStyle(Palette.ink)
            Text("Each thread is marked resolved on Bitbucket, as you, one after the other. They are checked again right before.").font(Typo.label()).foregroundStyle(Palette.ink3)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) { ForEach(items) { resolveRow($0) } }
            }
            .frame(maxHeight: 300)
            .ax("Threads to resolve", value: "\(items.count)")
            buttons(confirm: "Resolve \(items.count)", enabled: !items.isEmpty && !session.posting && store.acting[pr.id] == nil) {
                model.overlay = nil
                store.resolveAllFixed(items, on: pr, session: session)
            }
        }
    }

    private func resolveRow(_ item: ResolveItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let severity = item.severity { PRReviewSeverityChip(severity: severity) }
                Text(item.location ?? "General comment").font(Typo.label(mono: true)).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
            }
            Text(item.title).font(Typo.label(.medium)).foregroundStyle(Palette.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text(item.why).font(Typo.label()).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.subcard))
        .ax("Thread to resolve: \(item.label)", value: item.why)
    }

    @ViewBuilder private func threadBody(_ action: ThreadAction, _ id: Int) -> some View {
        if let session = model.session(for: pr), let thread = session.replies.thread(id) {
            let text = session.replyDraft(id).trimmingCharacters(in: .whitespacesAndNewlines)
            Text(action.title + " on #\(pr.ref.id)?").font(Typo.title(.semibold)).foregroundStyle(Palette.ink)
            Text(action == .resolve ? "This marks the comment thread resolved on Bitbucket, as you."
                 : action == .reply ? "This posts the reply under your comment, as you."
                 : "This posts the reply under your comment, then marks the thread resolved, as you.")
                .font(Typo.label()).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(thread.location ?? "General comment").font(Typo.label(mono: true)).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
                Text(thread.text).font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if action.sendsReply {
                    Text(text).font(Typo.body()).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                }
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.subcard))
            buttons(confirm: action.title, enabled: !session.posting && (!action.sendsReply || ReplyPayload.problems(text).isEmpty)) {
                model.overlay = nil
                Task { await session.perform(action, root: id) }
            }
        }
    }

    private func buttons(confirm: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            PRReviewPill(title: "Cancel") { model.overlay = nil }
            PRReviewPill(title: confirm, prominent: true, enabled: enabled, action: action)
        }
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

    init() {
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

struct PRReviewBranchPicker: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    @StateObject private var picker = PRBranchPickerModel()

    var body: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { model.overlay = nil }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 4) {
                    Text("Review a branch").font(Typo.title(.semibold)).foregroundStyle(Palette.ink)
                    InfoMark(text: "For repositories with a local clone. The branch is reviewed against the one it would merge into. The result is for you only: nothing is posted, approved or requested.")
                }
                if picker.repos.isEmpty {
                    Text("No repository with a local clone is known yet (Setup, Pull requests).").font(Typo.label()).foregroundStyle(Palette.ink3)
                } else {
                    row("Repository") {
                        Picker("Repository", selection: Binding(get: { picker.repo }, set: { picker.select($0) })) {
                            ForEach(picker.repos, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden()
                    }
                    if picker.loading {
                        ProgressView().controlSize(.small)
                    } else if picker.failed || picker.branches.isEmpty {
                        Text("Could not read the branches.").font(Typo.label()).foregroundStyle(Palette.waiting)
                    } else {
                        row("Branch") {
                            Picker("Branch", selection: $picker.branch) {
                                ForEach(picker.branches, id: \.self) { Text($0.name).tag(Optional($0)) }
                            }.labelsHidden()
                        }
                        row("Against") {
                            Picker("Against", selection: $picker.target) {
                                ForEach(picker.branches.map(\.name), id: \.self) { Text($0).tag($0) }
                            }.labelsHidden()
                        }
                    }
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    PRReviewPill(title: "Cancel") { model.overlay = nil }
                    PRReviewPill(title: "Review branch", prominent: true, enabled: picker.valid) {
                        guard let branch = picker.branch, let ref = store.reviewBranch(repoKey: picker.repo, branch: branch.name, target: picker.target, head: branch.head) else { return }
                        model.overlay = nil
                        model.selected = ref.key
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 420)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.ink3.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
            .padding(20)
        }
        .transition(.opacity)
    }

    private func row<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        HStack(spacing: 8) {
            Text(title).font(Typo.label(.medium)).foregroundStyle(Palette.ink2).frame(width: 80, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}


// MARK: The merge gate

enum PRReviewGate {
    static func style(_ gate: MergeGate) -> (color: Color, symbol: String) {
        switch gate {
        case .ready: return (Palette.done, "checkmark.seal")
        case .notReady: return (Palette.failed, "xmark.seal")
        case .needsLook: return (Palette.waiting, "eye")
        }
    }
}

/// Ready to merge / Not ready / Needs your look, with the reasons and the facts behind them. Detail sits in tooltips.
struct PRReviewGatePanel: View {
    var gate: GateFile
    var older: Bool

    var body: some View {
        let outcome = gate.gate
        let look = PRReviewGate.style(outcome)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: look.symbol).font(Typo.label(.bold)).decorative()
                Text(outcome.title + (older ? " · older commit" : "")).font(Typo.body(.semibold))
                InfoMark(text: "The review's merge gate. Approve is on only when this says Ready to merge. Problems that were there before the PR get a card but cap this at Needs your look. \(gate.deepCheck ? "A second, deeper check ran on this pull request. " : "")Details sit on each line.")
            }
            .foregroundStyle(look.color)
            ForEach(Array(gate.shownReasons.enumerated()), id: \.offset) { _, reason in
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("•").font(Typo.label()).foregroundStyle(Palette.ink3)
                    Text(reason.text + (reason.refs.isEmpty ? "" : " (\(reason.refs.joined(separator: ", ")))"))
                        .font(Typo.label()).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
            PRReviewFlow(spacing: 10, rowSpacing: 3) {
                if let line = gate.filesLine {
                    HStack(spacing: 3) {
                        Text(line).font(Typo.label(.medium)).foregroundStyle(gate.unreadCount > 0 ? Palette.waiting : Palette.ink2)
                        if !(gate.coverage?.unread.isEmpty ?? true) { InfoMark(text: "Not read:\n" + (gate.coverage?.unread.joined(separator: "\n") ?? "")) }
                    }
                }
                if let line = gate.pipelineLine {
                    Text(line).font(Typo.label(.medium)).foregroundStyle(gate.ci?.state == "red" ? Palette.failed : Palette.ink2)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                if let line = gate.othersLine {
                    HStack(spacing: 3) {
                        Text(line).font(Typo.label(.medium)).foregroundStyle(gate.othersOpen.contains(where: \.isHard) ? Palette.failed : Palette.waiting)
                        InfoMark(text: gate.othersOpen.map { "#\($0.id) \($0.author), \($0.severity)" }.joined(separator: "\n"))
                    }
                }
                if !gate.cannotVerify.isEmpty {
                    HStack(spacing: 3) {
                        Text("\(gate.cannotVerify.count) not verified").font(Typo.label(.medium)).foregroundStyle(gate.cannotVerify.contains(where: \.risky) ? Palette.waiting : Palette.ink2)
                        InfoMark(text: gate.cannotVerify.map { "\($0.risky ? "Risky: " : "")\($0.path): \($0.what)" }.joined(separator: "\n"))
                    }
                }
                if let line = gate.nitsLine { Text(line).font(Typo.label()).foregroundStyle(Palette.ink3) }
            }
            PRReviewFollowUps(items: gate.followUps)
            if gate.packChecks.contains(where: { $0.state != "na" }) {
                InfoMark(text: gate.packChecks.map { "\($0.state.uppercased()): \($0.text)" }.joined(separator: "\n"))
            }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.subcard))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(look.color.opacity(0.35), lineWidth: 1))
    }
}

/// "Follow-ups (n)": real defects on lines the PR did not change. Information only, collapsed; nothing when empty.
struct PRReviewFollowUps: View {
    var items: [GateFollowUp]
    @State private var open = false

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Button { open.toggle() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: open ? "chevron.down" : "chevron.right").font(Typo.label(.bold)).decorative()
                            Text("Follow-ups (\(items.count))").font(Typo.label(.medium))
                        }
                        .foregroundStyle(Palette.ink2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Follow-ups, \(items.count)")
                    InfoMark(text: "Real problems on lines this PR did not change. For later; they do not change the gate.")
                }
                if open {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text("•").font(Typo.label()).foregroundStyle(Palette.ink3)
                            Text("\(item.title)  \(item.location)").font(Typo.label()).foregroundStyle(Palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
}

// MARK: Lessons

/// "Lessons · 3": proposals waiting for the reviewer.
struct PRReviewLessonsButton: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject private var lessons = LessonsStore.shared

    var body: some View {
        if !lessons.pending.isEmpty {
            Button { model.overlay = .lessons } label: {
                Label("Lessons · \(lessons.pending.count)", systemImage: "lightbulb").font(Typo.label(.medium)).foregroundStyle(Palette.claude)
                    .padding(.horizontal, 6).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { model.overlay = nil }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 4) {
                    Text("Lessons").font(Typo.title(.semibold)).foregroundStyle(Palette.ink)
                    InfoMark(text: "Proposed from a card you switched off, a reply you agreed with, or a comment someone else made that the review missed. An entry goes into the skill's lessons.md only when you press Add, as you have worded it.")
                }
                if lessons.pending.isEmpty {
                    Text("Nothing waiting.").font(Typo.label()).foregroundStyle(Palette.ink3)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(lessons.pending) { proposal in
                                PRReviewLessonRow(proposal: proposal) { message = $0 }
                            }
                        }
                    }
                    .frame(maxHeight: 340)
                }
                if let message { Text(message).font(Typo.label(.medium)).foregroundStyle(Palette.waiting).fixedSize(horizontal: false, vertical: true) }
                HStack { Spacer(minLength: 0); PRReviewPill(title: "Close") { model.overlay = nil } }
            }
            .padding(16)
            .frame(maxWidth: 520)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.ink3.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
            .padding(20)
        }
        .transition(.opacity)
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
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(proposal.kind.rawValue).font(Typo.label(.semibold)).foregroundStyle(proposal.kind == .wrong ? Palette.waiting : proposal.kind == .missed ? Palette.failed : Palette.ink2)
                Text(proposal.repo).font(Typo.label(mono: true)).foregroundStyle(Palette.ink3)
                Text("· " + proposal.sourceLabel).font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(1)
                InfoMark(text: "\(proposal.kind.hint). From \(proposal.prKey).")
            }
            TextField("The lesson", text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(Typo.label()).foregroundStyle(Palette.ink).lineLimit(1...5)
                .padding(6).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.surface))
                .onSubmit { LessonsStore.shared.edit(proposal.id, text: text) }
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                PRReviewPill(title: "Dismiss") { LessonsStore.shared.dismiss(proposal.id) }
                PRReviewPill(title: "Add to lessons", symbol: "plus", prominent: true) {
                    LessonsStore.shared.edit(proposal.id, text: text)
                    report(LessonsStore.shared.approve(proposal.id))
                }
            }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.subcard))
    }
}
