import AppKit
import DashCore
import NotchCore
import ReviewCore
import SwiftUI

// The live page of one pull request: what the app holds becomes a `PullRequestDetailState`, and the board draws it. The
// state is worked out when something it is made of changes; the board is drawn again only when the state itself did.
// The dashboard's own one-second changes never reach it (`Equatable`). Opening it reads the pipeline's steps, failed
// tests and the end of a failed step's log for this one pull request, and nothing else.

struct PullRequestDetailPage: View, @MainActor Equatable {
    let model: PRReviewWindowModel
    let canGoBack: Bool
    var showChat: (String) -> Void = { _ in }
    /// Told which pull request is on show, each time another one is.
    var shows: (String?) -> Void = { _ in }
    let back: () -> Void

    static func == (a: Self, b: Self) -> Bool { a.model === b.model && a.canGoBack == b.canGoBack }

    var body: some View { PullRequestDetailLive(model: model, store: model.store, list: model.list, runs: model.runs, showChat: showChat, shows: shows, back: canGoBack ? back : nil) }
}

/// Redraws its content when the thing inside changes (a review's chat session, which comes and goes).
private struct Watching<Thing: ObservableObject, Content: View>: View {
    @ObservedObject var thing: Thing
    @ViewBuilder var content: () -> Content
    var body: some View { content() }
}

private struct PullRequestDetailLive: View {
    @ObservedObject var model: PRReviewWindowModel
    @ObservedObject var store: PRReviewStore
    @ObservedObject var list: PRListSource
    @ObservedObject var runs: PullRequestRunReader
    @ObservedObject private var progress = ReviewProgressCenter.shared
    @ObservedObject private var lessons = LessonsStore.shared
    @ObservedObject private var agents = FailureAgents.shared
    let showChat: (String) -> Void
    let shows: (String?) -> Void
    let back: (() -> Void)?

    @State private var ui = PullRequestDetailUI()
    @State private var now = Date().timeIntervalSince1970
    /// The question before a failure is sent to an agent.
    @State private var sending: FailureSheetModel?

    var body: some View {
        Group {
            if model.overlay == .branch { branchDraft }
            else if let pr = model.current {
                if let session = model.session(for: pr) { Watching(thing: session) { page(pr, session) } } else { page(pr, nil) }
            } else { empty }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: sheet) { if let overlay = model.overlay, let pr = model.current { PRReviewConfirm(model: model, store: store, pr: pr, overlay: overlay) } }
        .sheet(isPresented: $model.showPicker) { PRReviewPicker(model: model, store: store, list: list) }
        .sheet(isPresented: $model.showKeys) { PRReviewShortcuts(model: model) }
        .sheet(isPresented: Binding(get: { model.overlay == .lessons }, set: { if !$0, model.overlay == .lessons { model.overlay = nil } })) { PRReviewLessons(model: model) }
        .background { if sending == nil { windowShortcuts } }
        .onKeyPress(characters: CharacterSet(charactersIn: "pP"), phases: .down) { press in
            guard press.modifiers.isEmpty, model.overlay == nil, sending == nil, !ui.tall, let id = model.current?.id, !isBranch(id) else { return .ignored }
            model.togglePin(id)
            return .handled
        }
        .onAppear { if model.selected == nil { model.selected = model.prs.first?.id }; model.refreshReplies(); model.pruneMemory() }
        .onChange(of: list.prs.map(\.id) + list.mine.map(\.id)) { model.pruneMemory() }
        .onChange(of: model.overlay == .branch ? nil : model.current?.id, initial: true) { shows($1) }
    }

    private func isBranch(_ id: String) -> Bool { list.branches.contains { $0.id == id } }

    /// The confirms this page does not draw itself: posting, resolving, a hard review.
    private var sheet: Binding<Bool> {
        Binding(get: { Self.isSheet(model.overlay) && model.current != nil }, set: { if !$0, Self.isSheet(model.overlay) { model.overlay = nil } })
    }
    private static func isSheet(_ overlay: PRReviewWindowModel.Overlay?) -> Bool {
        switch overlay { case nil, .branch, .lessons, .action, .combined: false; case .post, .resolve, .resolveAll, .thread, .hard: true }
    }

    // MARK: One pull request

    private func page(_ pr: PullRequest, _ session: PRChatSession?) -> some View {
        let state = state(pr, session)
        return PullRequestDetailBoard(state: state, ui: $ui, actions: actions(back), slots: slots)
            .equatable()
            .accessibilityHidden(asking != nil || sending != nil)
            .allowsHitTesting(asking == nil && sending == nil)
            .overlay { if let asking { confirm(pr, asking) } else if let sending { PullRequestConfirmShade { FailureSheetLive(model: sending) } } }
            .background { if sending == nil, !ui.tall || session == nil { reviewShortcuts(pr, session) } }
            // The log's lines may come after the click: a text nobody changed takes them in.
            .onChange(of: state.failed?.brief) { _, brief in if let brief { sending?.take(brief) } }
            .reviewProgress(record: watched(pr), folder: watched(pr).flatMap { store.folder(for: $0) }, replies: store.autoReading[pr.ref.key])
            .onAppear { opened(pr) }
            .onChange(of: pr.id) { sending = nil; ui = PullRequestDetailUI(showOld: ui.showOld); model.focusedCard = nil; opened(pr) }
            .onChange(of: pr.head) { old, new in
                guard old != new, model.current?.id == pr.id else { return }
                model.forgetBehind(pr.id); model.loadBehind(pr); model.forgetChanges(pr.id); model.loadChanges(pr)
            }
            .onChange(of: ui.mode) { if !ui.tall { model.focusedCard = nil } }
            // A click was stopped because the pipeline got worse meanwhile: it is asked again on the new facts.
            .onChange(of: store.reopened[pr.ref.key]) { _, again in
                guard let again else { return }
                model.overlay = again.combined.map { .combined($0) } ?? .action(again.action)
            }
            .task(id: PullRequestRunReader.key(pr) + (pr.build?.state.rawValue ?? "")) {
                while !Task.isCancelled {
                    now = Date().timeIntervalSince1970
                    agents.follow()
                    await runs.open(pr)
                    try? await Task.sleep(for: .seconds(10))
                }
            }
    }

    private func opened(_ pr: PullRequest) {
        store.refreshWriteToken()
        model.loadBehind(pr)
        model.loadChanges(pr)
    }

    /// The run whose live view counts: the newest commit's, or, while it waits, the older commit's that is running.
    private func watched(_ pr: PullRequest) -> ReviewRecord? {
        if case .previousRunning(let running, _) = store.queueView(for: pr) { return running }
        return store.record(for: pr)?.record
    }

    private func state(_ pr: PullRequest, _ session: PRChatSession?) -> PullRequestDetailState {
        let found = store.record(for: pr), record = found?.record
        let facts = model.pipeline(pr), cards = session?.cards ?? [], pick = store.nextPick(for: pr)
        let own = pr.role == .mine || record?.own == true
        let again = found == nil ? (own ? "Review my PR" : "Start review") : found?.outdated == true && record?.verdict != nil ? "Follow-up review" : "Review again"
        let menu = PullRequestDetailState.Menu(
            review: again, canReview: record?.isActive != true, hard: store.canHardReview(pr), model: CursorMenuState.shared.label(pick),
            hasReport: record.flatMap { store.reportURL($0) } != nil, clone: PRReviewStore.repoPath(pr.ref) != nil,
            pinned: model.memory.isPinned(pr.id), canPin: !isBranch(pr.id), lessons: lessons.pending.count,
            updated: model.refresh.flatMap { $0.updatedAt > 0 ? PageAge.ago(max(0, now - $0.updatedAt)) : nil },
            muted: isBranch(pr.id) ? nil : model.reviews?.isMuted(pr))
        return .make(.init(
            pr: pr, record: record, outdated: found?.outdated ?? false, attempt: store.failedAttempt(for: pr), suggestion: model.suggestion(pr, pipeline: facts), facts: facts,
            run: runs.run(pr), held: pr.build?.pipeline.flatMap(runs.snapshot), targetRun: facts.state == .failed ? runs.branchRun(pr) : nil,
            cards: cards, changes: model.changes[pr.id], changesUnread: model.changesUnread.contains(pr.id), queue: store.queueView(for: pr), progress: progress.progress[pr.ref.key],
            approve: store.gate(.approve, for: pr), requestChanges: store.gate(.requestChanges, for: pr),
            acting: store.acting[pr.id], notice: store.notices[pr.id], noticeFailed: store.noticeFailed(pr.id), behind: model.behind[pr.id],
            agent: own ? agents.line(pr: pr.ref.key, commit: pr.head, now: now) : nil,
            posting: session?.posting == true, replies: store.unseenReplies[pr.ref.key] ?? 0, side: model.side(selected: pr.id, now: now), notListed: model.notListed != nil, menu: menu, now: now))
    }

    // MARK: Actions (always on the pull request that is open when they run)

    private func actions(_ back: (() -> Void)?) -> PullRequestDetailActions {
        func on(_ body: (PullRequest) -> Void) { if let pr = model.current { body(pr) } }
        return PullRequestDetailActions(
            back: back,
            pick: { id in
                if !model.prs.contains(where: { $0.id == id }), let pr = model.needsYou(now).first(where: { $0.id == id }) { SafeLink.open(pr.url, for: .bitbucket) } else { model.select(id) }
            }, togglePin: { id in if id.isEmpty { on { model.togglePin($0.id) } } else { model.togglePin(id) } }, switchTo: { model.showPicker = true },
            approve: { on { store.clearReopened($0.id) }; model.overlay = .action(.approve) },
            requestChanges: { on { store.clearReopened($0.id) }; model.overlay = .action(.requestChanges) },
            post: { on(post) },
            send: { on(send) }, agent: { act in on { agent(act, $0) } },
            startReview: { on { model.reReview($0) } }, hardReview: { model.overlay = .hard },
            cancelReview: { on { store.cancel($0) } }, stopRunning: { on { store.stopRunning($0) } },
            set: { id, value in
                guard model.overlay == nil else { return }
                on { pr in
                    let session = model.session(for: pr)
                    if isOwn(pr) { session?.setDone(id, value) } else { session?.setInclude(id, value) }
                }
            },
            edit: { model.focusedCard = $0; ui.mode = .report },
            chat: chat,
            open: { SafeLink.open($0, for: .bitbucket) },
            readPipeline: { on { pr in Task { await runs.open(pr, again: true) } } },
            readFiles: { on { model.loadChanges($0, again: true) } },
            clearNotice: { on { store.clearNotice($0.id) } },
            copyCommit: { on { pr in if let head = pr.head { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(head, forType: .string) } } },
            reveal: { on(PRBranchReveal.reveal) },
            openReport: { on { pr in if let url = store.record(for: pr).flatMap({ store.reportURL($0.record) }) { NSWorkspace.shared.open(url) } } },
            mute: { on { model.reviews?.toggleMute($0); now = Date().timeIntervalSince1970 } },
            reviewBranch: { startBranchReview() }, lessons: { model.overlay = .lessons },
            refresh: refresh, shortcuts: { model.showKeys = true })
    }

    private func isOwn(_ pr: PullRequest) -> Bool { pr.role == .mine || store.record(for: pr)?.record.own == true }

    private func post(_ pr: PullRequest) {
        guard model.overlay == nil, !isOwn(pr), let session = model.session(for: pr) else { return }
        if !PostPlan.pending(session.cards).isEmpty, PostPlan.blocked(session.cards).isEmpty, !session.posting { model.overlay = .post }
    }

    /// Asks first: the folder, the branch, the model and the text.
    private func send(_ pr: PullRequest) {
        guard sending == nil, model.overlay == nil, !agents.isBusy(pr.ref.key), let branch = pr.source, let brief = state(pr, model.session(for: pr)).failed?.brief else { return }
        ui.menu = false
        sending = FailureSheetModel(agents: agents, pr: pr.ref.key, repoKey: pr.ref.repoKey, branch: branch, commit: pr.head, brief: brief,
                                    clone: BitbucketConfig.loadRepos(scan: false).first { $0.key == pr.ref.repoKey }?.path, close: { sending = nil })
    }

    private func agent(_ act: FailureLine.Act, _ pr: PullRequest) {
        guard let run = agents.runs[pr.ref.key] else { return }
        switch act {
        case .agents: showChat(run.id)
        case .chat: if let chat = agents.session(run) { Jump.to(chat) }
        case .terminal: FailureLauncher.openTerminal()
        case .folder: NSWorkspace.shared.open(URL(fileURLWithPath: run.folder, isDirectory: true))
        }
    }

    private func chat() {
        ui.mode = .chat
        // The box takes the focus once it is on screen.
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(150)); model.focusChat += 1 }
    }

    private func refresh() {
        model.refreshAction?(model.current?.ref.repoKey)
        model.refreshReplies()
        if let pr = model.current { Task { await runs.open(pr, again: true) } }
    }

    private var slots: PullRequestDetailSlots {
        PullRequestDetailSlots(
            report: { [model, store] in
                guard let pr = model.current else { return AnyView(EmptyView()) }
                return AnyView(PRReviewDetail(model: model, store: store, pr: pr, session: model.session(for: pr))
                    .id(pr.id + "@" + (store.record(for: pr)?.record.head ?? "none") + (store.record(for: pr)?.record.phase == .done ? "done" : "wait")))
            },
            models: { [model, store] in
                guard let pr = model.current else { return AnyView(EmptyView()) }
                return AnyView(PRReviewModelItems(pick: store.nextPick(for: pr)) { model.reReview(pr, pick: $0) })
            },
            clone: { [model] in
                guard let pr = model.current else { return AnyView(EmptyView()) }
                return pr.ref.id < 0 ? AnyView(PRBranchCloneLine(pr: pr)) : model.reviews.map { AnyView(MergeChecksLine(pr: pr, reviews: $0)) } ?? AnyView(EmptyView())
            })
    }

    // MARK: The confirm in front of Approve and Request changes

    private var asking: (ReviewAction, CombinedAction?)? {
        switch model.overlay {
        case .action(let action)?: (action, nil)
        case .combined(let combined)?: (combined.final, combined)
        default: nil
        }
    }

    private func confirm(_ pr: PullRequest, _ asking: (ReviewAction, CombinedAction?)) -> some View {
        PullRequestConfirmShade {
            PRReviewActionConfirm(model: model, store: store, runs: runs, pr: pr, action: asking.0, combined: asking.1)
                .id("\(pr.id) \(asking.0) \(asking.1.map { "\($0)" } ?? "")")
        }
    }

    // MARK: Nothing open, and a branch

    private var branchDraft: some View {
        PullRequestDetailQuiet(title: "Review a branch", line: "For you only. Nothing is posted anywhere.", side: model.prs.isEmpty ? nil : model.side(selected: nil, now: now), showOld: $ui.showOld, actions: actions(back)) { _ in
            PRReviewBranchDraft(model: model, store: store)
        }
    }

    private var empty: some View {
        PullRequestDetailQuiet(title: "No pull requests to review", line: "Pull requests that ask for you show up here. You can also review a branch on this Mac.", showOld: $ui.showOld, actions: actions(back),
                               button: ("Review a branch\u{2026}", startBranchReview)) { _ in EmptyView() }
    }

    // MARK: Shortcuts

    /// These work wherever the focus is: ⌘⇧R, ⌘K, ⌘/ and ⌘⇧B.
    private var windowShortcuts: some View {
        ZStack {
            Button("Refresh pull requests", action: refresh).keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Switch pull request") { model.showPicker = true }.keyboardShortcut("k", modifiers: .command)
            Button("Review shortcuts") { model.showKeys = true }.keyboardShortcut("/", modifiers: .command)
            Button("Review a branch") { startBranchReview() }.keyboardShortcut("b", modifiers: [.command, .shift])
        }
        .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
    }

    /// ⌘↩, ⌘L and ⌘⇧C, while the full report (which has its own) is closed.
    private func reviewShortcuts(_ pr: PullRequest, _ session: PRChatSession?) -> some View {
        ZStack {
            Button("Post") { post(pr) }.keyboardShortcut(.return, modifiers: .command)
            Button("Chat", action: chat).keyboardShortcut("l", modifiers: .command)
            if let session, isOwn(pr) {
                Button("Copy") {
                    let handoff = model.handoff(for: pr)
                    if ReviewHandoff.canCopy(cards: session.cards, others: handoff.others) { handoff.copy(pr: pr, store: store, session: session) }
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            }
        }
        .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The question over a dimmed window, the bar included.
struct PullRequestConfirmShade<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ZStack {
            Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true)
            content
                .dkSheet()
        }
        .padding(.top, -DK.bar)
    }
}

// MARK: The list at the left

extension PRReviewWindowModel {
    /// The numbers and the rule come from the dashboard's own stores, so this list and the Pull requests page say the same.
    func countLike(_ board: ReleaseBoardModel) {
        liveNeeds = board.reviews == nil ? nil : { [weak board] now in
            guard let board, let reviews = board.reviews else { return [] }
            return WorkCounts.live(board, now: now).needing(reviews.mine + reviews.toReview)
        }
    }

    func side(selected: String?, now: Double) -> PullRequestDetailState.Side {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let layout = searching ? Set(layout().navigable) : []
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        let branches = Set(list.branches.map(\.id))
        let needs = needsYou(now), listed = Set(prs.map(\.id))
        var rows = prs.compactMap { pr -> PullRequestDetailState.SideRow? in
            let branch = branches.contains(pr.id)
            if searching, branch ? !words.allSatisfy({ (pr.title + " " + pr.ref.repo).lowercased().contains($0) }) : !layout.contains(pr.id) { return nil }
            let found = store.record(for: pr)
            return .init(pr: pr, group: branch ? nil : group(pr), record: found?.record, outdated: found?.outdated ?? false, replies: store.unseenReplies[pr.ref.key] ?? 0,
                         step: pr.build?.state == .failed ? pr.build?.pipeline.flatMap(runs.snapshot)?.failedStep?.name ?? runs.run(pr)?.steps.first { $0.state == .failed && !$0.notRun }?.name : nil,
                         pinned: memory.isPinned(pr.id), isBranch: branch)
        }
        for pr in needs where !listed.contains(pr.id) && (!searching || words.allSatisfy { (pr.title + " " + pr.ref.repo + " \(pr.ref.id)").lowercased().contains($0) }) { rows.append(.init(pr: pr, isElsewhere: true)) }
        return PullRequestDetailState.side(rows, needs: Set(needs.map(\.id)), pins: memory.pins, selected: selected, query: query, now: now)
    }
}
