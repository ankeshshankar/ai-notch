import AppKit
import ReviewCore
import SwiftUI

// One pull request's page: in the sky what it is and what to do about it, on the quay its pipeline as a row of doors
// with the parcel before the one it is at, and under them the list, the steps and the review. Everything else opens in
// their place from the line at the foot. Drawn from a plain state, so the app, the previews and the check show the same
// view. The suggestion only decides which button is drawn as the main one: nothing here presses anything.

/// What is open on the page. The reader's own clicks, kept by whoever shows the board.
struct PullRequestDetailUI: Equatable {
    enum Mode: Equatable { case overview, files, commits, reviewers, branch, report, chat }
    var mode = Mode.overview
    var menu = false
    /// The old requests at the end of the list.
    var showOld = false
    /// The passed steps a small window folds.
    var showSteps = false
    /// The finding the keyboard is on.
    var focused: String?

    var tall: Bool { mode == .report || mode == .chat }
}

struct PullRequestDetailActions {
    /// Nil: there is no list page to go back to.
    var back: (() -> Void)?
    var pick: (String) -> Void = { _ in }
    var togglePin: (String) -> Void = { _ in }
    var switchTo: () -> Void = {}
    /// Both open the confirm; nothing is sent by them.
    var approve: () -> Void = {}
    var requestChanges: () -> Void = {}
    var post: () -> Void = {}
    /// Opens the question about sending the failure; nothing starts by it.
    var send: () -> Void = {}
    var agent: (FailureLine.Act) -> Void = { _ in }
    /// The review the page offers now: a first one, again, or of the new commits.
    var startReview: () -> Void = {}
    var hardReview: () -> Void = {}
    var cancelReview: () -> Void = {}
    var stopRunning: () -> Void = {}
    /// A finding switched on or off (my own work: ticked off).
    var set: (String, Bool) -> Void = { _, _ in }
    /// Opens the finding in the full report, where its words can be changed.
    var edit: (String) -> Void = { _ in }
    var chat: () -> Void = {}
    var open: (URL) -> Void = { _ in }
    var readPipeline: () -> Void = {}
    var readFiles: () -> Void = {}
    var clearNotice: () -> Void = {}
    var copyCommit: () -> Void = {}
    var reveal: () -> Void = {}
    var openReport: () -> Void = {}
    var mute: () -> Void = {}
    var reviewBranch: () -> Void = {}
    var lessons: () -> Void = {}
    var refresh: () -> Void = {}
    var shortcuts: () -> Void = {}
}

/// The parts that are live views of their own.
struct PullRequestDetailSlots {
    var report: () -> AnyView = { AnyView(EmptyView()) }
    var models: () -> AnyView = { AnyView(EmptyView()) }
    var clone: () -> AnyView = { AnyView(EmptyView()) }
}

struct PullRequestDetailBoard: View, @MainActor Equatable {
    let state: PullRequestDetailState
    @Binding var ui: PullRequestDetailUI
    var actions = PullRequestDetailActions()
    var slots = PullRequestDetailSlots()
    /// What the pointer is on, in the picture or in a list: both show it.
    @State var hovered: String?
    @State var isOnPicture = false

    /// The actions work on the pull request that is open when they run, so only what is drawn counts.
    static func == (a: Self, b: Self) -> Bool { a.state == b.state && a.ui == b.ui }

    var body: some View { PageFrame { room in page(room) } }

    @ViewBuilder private func page(_ room: PageRoom) -> some View {
        let map = PullRequestDetailStreet(state, mode: ui.mode, room: room), isBig = room.isBig
        BandPicture(scene: map.scene, size: map.size, hovered: hovered, picked: PullRequestDetailStreet.parcel, words: PullRequestDetailStreet.spoken(state),
                    hands: BandHands(over: { id in isOnPicture = id != nil; if hovered != id { hovered = id } }, pick: press))
            .placed(0, DK.bar)
        PageGround().frame(width: room.w, height: max(room.h - map.ground, 1)).placed(0, map.ground)
        ForEach(map.rests) { r in Text("+\(r.count)").font(.page(room.pick(13, 12), 600)).foregroundStyle(PageInk.label).fixedSize().accessibilityHidden(true).placed(r.x, map.quay - room.pick(19, 16)) }
        PRDetailWords(state: state, listed: map.side != nil, width: map.words.width, isBig: isBig, actions: actions).placed(map.words.x, PullRequestDetailStreet.top(room))
        PRDetailAnswer(state: state, width: map.answer.width, isBig: isBig, tall: ui.tall, actions: actions).placed(map.answer.x, PullRequestDetailStreet.top(room))
        lists(map, room)
        PRDetailTabs(details: state.details, url: state.url, mode: $ui.mode, actions: actions, isBig: isBig).frame(width: room.w - 2 * room.pad + 20, height: room.pick(30, 26)).placed(room.pad - 10, room.h - room.pick(40, 31))
        more.placed(room.w - room.pad - 32, room.pick(71, 54))
        PageTagLayer(tag: tag(map), width: room.w)
        if ui.menu {
            Color.clear.contentShape(Rectangle()).onTapGesture { ui.menu = false }.accessibilityHidden(true)
            PRDetailMenu(menu: state.menu, commit: state.details.commit, close: { ui.menu = false }, actions: actions, models: slots.models)
                .placed(room.w - room.pad - 268, room.pick(106, 87))
        }
    }

    // MARK: Under the picture

    @ViewBuilder private func lists(_ map: PullRequestDetailStreet, _ room: PageRoom) -> some View {
        let isBig = room.isBig, plank = map.quay + room.pick(14, 9.5), top = map.ground + 7, high = max(room.h - top - room.pick(46, 35), 60)
        if let side = map.side {
            PRDetailPlank(width: side.width, isBig: isBig) {
                if let back = actions.back { PageLink("All pull requests", isBig: isBig, arrow: .before, isOnWood: true, action: back).keyboardShortcut("[", modifiers: .command).help("All pull requests (\u{2318}[)") }
                else { PRDetailPlankTitle("Pull requests", isBig: isBig) }
            }.placed(side.x, plank)
            PRDetailSide(side: state.side, showOld: $ui.showOld, hovered: point, isOver: over, width: side.width, isBig: isBig, actions: actions).frame(width: side.width + 20, height: high, alignment: .top).placed(side.x - 10, top)
        }
        switch ui.mode {
        case .overview:
            if let span = map.pipeline {
                PRDetailPlank(width: span.width, isBig: isBig) { pipelineHead(isBig) }.placed(span.x, plank)
                PRDetailPipeline(pipeline: state.pipeline, open: $ui.showSteps, actions: actions, width: span.width, isBig: isBig, hovered: point, isOver: over).frame(width: span.width + 20, height: high, alignment: .top).placed(span.x - 10, top)
            }
            PRDetailPlank(width: map.review.width, isBig: isBig) { reviewHead(isBig) }.placed(map.review.x, plank)
            PRDetailReview(review: state.review, ui: $ui, actions: actions, isFirst: !PRDetailAnswer.hasMain(state), width: map.review.width, isBig: isBig).frame(width: map.review.width + 20, height: high, alignment: .top).placed(map.review.x - 10, top)
        case .files: opened("Changed files", count: state.details.files == .ready && !state.details.fileRows.isEmpty ? state.details.fileRows.count : nil, map.main, plank, top, high, isBig) { PRDetailFiles(details: state.details, actions: actions, width: $0, isBig: isBig) }
        case .commits: opened("Commits", count: state.details.commits == .ready && !state.details.commitRows.isEmpty ? state.details.commitRows.count : nil, map.main, plank, top, high, isBig) { PRDetailCommits(details: state.details, actions: actions, width: $0, isBig: isBig) }
        case .reviewers: opened("Reviewers", count: state.details.reviewers.isEmpty ? nil : state.details.reviewers.count, map.main, plank, top, high, isBig) { PRDetailReviewers(details: state.details, width: $0, isBig: isBig) }
        case .branch: opened("Branch", map.main, plank, top, high, isBig) { PRDetailBranch(details: state.details, menu: state.menu, actions: actions, clone: slots.clone, width: $0, isBig: isBig) }
        case .report, .chat:
            PRDetailPlank(width: map.main.width, isBig: isBig) { openHead(ui.mode == .chat ? "Chat" : "Full report", nil, isBig) }.placed(map.main.x, plank)
            slots.report().frame(width: map.main.width, height: high - 4).placed(map.main.x, top + 4)
        }
    }

    /// A part that stands in the steps' and the review's place. Its rows end where the eye still follows them.
    @ViewBuilder private func opened(_ title: String, count: Int? = nil, _ span: PageSpan, _ plank: CGFloat, _ top: CGFloat, _ high: CGFloat, _ isBig: Bool, @ViewBuilder _ content: (CGFloat) -> some View) -> some View {
        let width = min(span.width, isBig ? 860 : 700)
        PRDetailPlank(width: width, isBig: isBig) { openHead(title, count, isBig) }.placed(span.x, plank)
        PullRequestsColumn(isBig: isBig) { content(width) }.frame(width: width + 20, height: high).placed(span.x - 10, top)
    }
    @ViewBuilder private func openHead(_ title: String, _ count: Int?, _ isBig: Bool) -> some View {
        PRDetailPlankTitle(title, note: count.map { "\($0)" } ?? "", isBig: isBig)
        if ui.mode == .files, count != nil { PRDetailPlankNote("+\(state.details.added) \u{2212}\(state.details.removed)", isBig: isBig).accessibilityLabel("\(state.details.added) lines added, \(state.details.removed) removed") }
        Spacer(minLength: 8)
        if ui.tall, state.menu.hasReport { PageLink("Open the report file", isBig: isBig, isOnWood: true, action: actions.openReport) }
        PageLink("Close", isBig: isBig, arrow: .none, isOnWood: true) { ui.mode = .overview }.keyboardShortcut(.cancelAction).accessibilityLabel("Close \(title)")
    }
    @ViewBuilder private func pipelineHead(_ isBig: Bool) -> some View {
        PRDetailPlankTitle("Pipeline", note: state.pipeline.note, isBig: isBig)
        Spacer(minLength: 8)
        if state.pipeline.kind != .passed, !state.pipeline.total.isEmpty { PRDetailPlankNote(state.pipeline.total, isBig: isBig).accessibilityLabel("Took \(state.pipeline.total)") }
        if state.pipeline.kind == .passed, let url = state.pipeline.url { PageLink("Open", isBig: isBig, isOnWood: true) { actions.open(url) }.accessibilityLabel("Open the pipeline on Bitbucket") }
    }
    @ViewBuilder private func reviewHead(_ isBig: Bool) -> some View {
        PRDetailPlankTitle("Review", note: state.review.counts, isBig: isBig)
        Spacer(minLength: 8)
        if let link = state.review.link { PageLink(link, isBig: isBig, isOnWood: true) { ui.mode = .report } }
    }

    private var more: some View {
        Button { ui.menu.toggle() } label: {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).foregroundStyle(PageInk.line).frame(width: 32, height: 28)
                .background { if ui.menu { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(PageInk.chip) } }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("More").help("Review again, hard review, model and more")
    }

    // MARK: Pointing

    /// The lists' rows: what is on both sides lights up on both.
    private func over(_ id: String) -> Bool { hovered == id }
    private func point(_ id: String, _ on: Bool) { if on { hovered = id; isOnPicture = false } else if hovered == id, !isOnPicture { hovered = nil } }
    /// A thing in the picture does what its row does.
    private func press(_ id: String) {
        if state.side.all.contains(where: { $0.id == id }) { actions.pick(id) }
        else if id == PullRequestDetailStreet.reviewer { if state.review.link != nil, !ui.tall { ui.mode = .report } }
        else if let log = state.pipeline.steps.first(where: { PullRequestDetailStreet.door($0.id) == id })?.failure?.log { actions.open(log) }
    }
    private func tag(_ map: PullRequestDetailStreet) -> PageTag? {
        guard isOnPicture, !ui.menu, let id = hovered, let (title, line, tone) = words(id) else { return nil }
        if let p = map.scene.parcels.first(where: { $0.id == id }) { return PageTag(title: title, line: line, tone: tone, at: CGPoint(x: p.x, y: p.y - 7 * p.size + Double(DK.bar))) }
        return map.scene.houses.first { $0.id == id }.map { PageTag(title: title, line: line, tone: tone, at: CGPoint(x: $0.x, y: BandEngine.top($0, map.size) + Double(DK.bar))) }
    }
    private func words(_ id: String) -> (String, String, DKTone?)? {
        if id == PullRequestDetailStreet.parcel { return (state.title, "This pull request", nil) }
        if id == PullRequestDetailStreet.reviewer { return ("Review", state.review.word, nil) }
        if let s = state.pipeline.steps.first(where: { PullRequestDetailStreet.door($0.id) == id }) { return (s.name, s.state == .passed ? "Passed, \(s.time)" : s.time, s.state == .failed ? .failed : s.state == .running ? .working : nil) }
        return state.side.all.first { $0.id == id }.map { ($0.title, $0.line, $0.tone) }
    }
}

extension PullRequestDetailState.Review {
    /// What the full report is called now. Nil: there is none.
    var link: String? { switch kind { case .ready: "Full report"; case .running: "Show progress"; case .failed: "Details"; default: nil } }
    var word: String {
        switch kind {
        case .notReviewed: "Not reviewed yet"
        case .queued: "Waiting to start"
        case .running: "Reading the changed files"
        case .ready: counts.isEmpty ? "Reviewed" : counts
        case .failed: "The review failed"
        case .cancelled: "The review was stopped"
        case .noFiles: "Reviewed"
        }
    }
}

// MARK: On the planks

/// A list's head on the dark wood, by day too.
struct PRDetailPlank<Content: View>: View {
    let width: CGFloat, isBig: Bool
    @ViewBuilder var content: Content
    var body: some View { HStack(alignment: .firstTextBaseline, spacing: isBig ? 10 : 8) { content }.frame(width: width, height: isBig ? 24 : 20, alignment: .leading) }
}
struct PRDetailPlankTitle: View {
    let title: String, note: String, isBig: Bool
    init(_ title: String, note: String = "", isBig: Bool) { self.title = title; self.note = note; self.isBig = isBig }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: isBig ? 8 : 6) {
            Text(title).font(.page(isBig ? 13.5 : 12.5, 650)).foregroundStyle(.white).fixedSize()
            if !note.isEmpty { PRDetailPlankNote(note, isBig: isBig) }
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}
struct PRDetailPlankNote: View {
    let text: String, isBig: Bool
    init(_ text: String, isBig: Bool) { self.text = text; self.isBig = isBig }
    /// Where the plank is short, only what comes before the comma.
    var body: some View {
        ViewThatFits(in: .horizontal) { words(text); if let comma = text.firstIndex(of: ",") { words(String(text[..<comma])) } }.help(text).accessibilityLabel(text)
    }
    private func words(_ t: String) -> some View { Text(t).font(.page(isBig ? 13 : 12, 450)).foregroundStyle(Color(red: 0.85, green: 0.82, blue: 0.79)).lineLimit(1) }
}
// MARK: The list at the left

struct PRDetailSide: View {
    let side: PullRequestDetailState.Side
    @Binding var showOld: Bool
    var hovered: (String, Bool) -> Void = { _, _ in }
    var isOver: (String) -> Bool = { _ in false }
    let width: CGFloat, isBig: Bool
    let actions: PullRequestDetailActions
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PullRequestsColumn(isBig: isBig) {
                if side.groups.isEmpty { PullRequestsNone(text: side.query.isEmpty ? "Nothing else is open." : "Nothing matches \u{201C}\(side.query)\u{201D}.") }
                ForEach(side.groups) { group in
                    head(group.title, group.items.count, top: group.id == side.groups.first?.id ? 0 : isBig ? 12 : 8)
                    ForEach(group.items) { row($0) }
                }
                if showOld, !side.old.isEmpty {
                    head("Old requests", side.old.count, top: isBig ? 12 : 8)
                    ForEach(side.old) { row($0) }
                }
            }
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(.upArrow) { step(-1) }
            .onKeyPress(.downArrow) { step(1) }
            if !side.old.isEmpty {
                HStack(spacing: 8) {
                    Text(PageAge.count(side.old.count, "old request")).font(.page(isBig ? 12.5 : 11.5)).foregroundStyle(PageInk.quiet).help("Opened more than a month ago")
                    Spacer(minLength: 0)
                    PageLink(showOld ? "Hide" : "Show", isBig: isBig, isInline: true) { showOld.toggle() }.accessibilityLabel((showOld ? "Hide " : "Show ") + PageAge.count(side.old.count, "old request"))
                }
                .padding(.horizontal, 10).frame(height: isBig ? 26 : 22)
            }
        }
    }

    private func head(_ title: String, _ count: Int, top: CGFloat) -> some View {
        HStack(spacing: 6) { Text(title); Text("\(count)") }.font(.page(isBig ? 12 : 11, 550)).foregroundStyle(PageInk.quiet).padding(.horizontal, 10).frame(height: isBig ? 24 : 19).padding(.top, top)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
    private func step(_ by: Int) -> KeyPress.Result {
        let ids = side.all.map(\.id) + (showOld ? side.old.map(\.id) : [])
        guard !ids.isEmpty else { return .ignored }
        let at = side.selected.flatMap(ids.firstIndex(of:)) ?? 0
        actions.pick(ids[min(max(at + by, 0), ids.count - 1)])
        return .handled
    }

    private func row(_ item: PullRequestDetailState.Item) -> some View {
        let on = item.id == side.selected
        return Button { focused = true; actions.pick(item.id) } label: {
            HStack(spacing: 10) {
                PRDetailDot(tone: item.tone)
                VStack(alignment: .leading, spacing: isBig ? 1 : 0) {
                    AgentsText(item.title, width - 18, page: isBig ? 13.5 : 12.5, on ? 600 : 550).foregroundStyle(on ? PageInk.strong : PageInk.row).frame(height: isBig ? 19 : 17)
                    AgentsText(item.line, width - 18, page: isBig ? 12 : 11).foregroundStyle(item.tone == .failed ? PageInk.bad : PageInk.quiet).frame(height: isBig ? 17 : 15)
                }
            }
            .padding(.horizontal, 10).frame(width: width + 20, height: PullRequestsLook.row(isBig), alignment: .leading)
            .pageRow(PageRowField(isLit: on, isOver: isOver(item.id)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered(item.id, $0) }
        .contextMenu {
            if item.canPin { Button(item.pinned ? "Unpin" : "Pin") { actions.togglePin(item.id) } }
            if let url = item.url { Button("Open on Bitbucket") { actions.open(url) } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), \(item.line)")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { actions.pick(item.id) }
    }
}

/// A state in the picture's own colours: orange waits for you, red failed, warm runs, a ring where nothing goes on.
struct PRDetailDot: View {
    let tone: DKTone
    /// By day the lamp's own yellow is too pale on the light ground.
    private static func light(_ night: Int, _ day: Int) -> Color { Color(nsColor: DK.dynamic(light: DK.hex(day), dark: DK.hex(night))) }
    private static let waiting = light(0xff9e3d, 0xe07400), failed = light(0xff6157, 0xd13227), working = light(0xffd694, 0xc9921e)
    var body: some View {
        Group {
            switch tone {
            case .waiting: Circle().fill(Self.waiting)
            case .failed: Circle().fill(Self.failed)
            case .working: Circle().fill(Self.working)
            case .done: Circle().fill(PageInk.bar)
            case .idle: Circle().strokeBorder(PageInk.bar, lineWidth: 1.2)
            }
        }
        .frame(width: 8, height: 8).accessibilityHidden(true)
    }
}

// MARK: The closed details

/// The line at the foot; each part opens in place of the steps and the review.
struct PRDetailTabs: View {
    let details: PullRequestDetailState.Details
    let url: URL?
    @Binding var mode: PullRequestDetailUI.Mode
    let actions: PullRequestDetailActions
    let isBig: Bool

    var body: some View {
        HStack(spacing: isBig ? 6 : 2) {
            tab("Changed files", details.filesWord, .files)
            tab("Commits", details.commitsWord, .commits)
            if details.hasRequest { tab("Reviewers", details.reviewers.isEmpty ? "none" : "\(details.approvals) of \(details.reviewers.count)", .reviewers, says: details.reviewers.isEmpty ? "none" : "\(details.approvals) of \(details.reviewers.count) approved") }
            tab("Branch", nil, .branch)
            tab("Chat", details.replies > 0 ? PageAge.count(details.replies, "new reply", "new replies") : nil, .chat)
            Spacer(minLength: 0)
            if details.hasRequest, let url { PageLink(isBig ? "Open on Bitbucket" : "Bitbucket", isBig: isBig) { actions.open(url) }.accessibilityLabel("Open on Bitbucket").padding(.trailing, 1) }
        }
    }

    private func tab(_ title: String, _ value: String?, _ to: PullRequestDetailUI.Mode, says: String? = nil) -> some View {
        PRDetailTab(title: title, value: value, isOn: mode == to, isBig: isBig) { if mode == to { mode = .overview } else if to == .chat { actions.chat() } else { mode = to } }
            .accessibilityLabel([title, says ?? value].compactMap { $0 }.joined(separator: ", "))
            .accessibilityValue(mode == to ? "Open" : "Closed")
    }
}
private struct PRDetailTab: View {
    let title: String, value: String?, isOn: Bool, isBig: Bool, action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(.page(isBig ? 13 : 12, 550)).foregroundStyle(isOn ? PageInk.strong : PageInk.row)
                if let value { Text(value).font(.page(isBig ? 13 : 12)).foregroundStyle(PageInk.quiet) }
            }
            .fixedSize().padding(.horizontal, 10).frame(height: isBig ? 28 : 24)
            .background(isOn ? PageInk.chip : over ? PageInk.fill : .clear, in: .rect(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
    }
}

// MARK: The menu

struct PRDetailMenu: View {
    let menu: PullRequestDetailState.Menu
    let commit: String
    let close: () -> Void
    let actions: PullRequestDetailActions
    let models: () -> AnyView

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            item(menu.review, "arrow.clockwise", on: menu.canReview, actions.startReview)
            item("Hard review", "scope", on: menu.hard, actions.hardReview).help("Clears the earlier review and reviews it again from scratch. Asks first.")
            Menu { models() } label: { face("Review with", "cpu", menu.model + " \u{203A}") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).disabled(!menu.canReview).opacity(menu.canReview ? 1 : 0.45)
                .accessibilityLabel("Review with, \(menu.model)")
            rule
            if menu.hasReport { item("Open the report file", "doc.text", on: true, actions.openReport) }
            if !commit.isEmpty { item("Copy commit", "number", commit, on: true, actions.copyCommit) }
            if menu.clone { item("Show in Finder", "folder", on: true, actions.reveal) }
            if menu.canPin { item(menu.pinned ? "Unpin" : "Pin", menu.pinned ? "pin.slash" : "pin", "P", on: true) { actions.togglePin("") } }
            if let muted = menu.muted { item(muted ? "Unmute notifications" : "Mute notifications", muted ? "bell" : "bell.slash", on: true, actions.mute).help("No notifications about this pull request until it closes.") }
            rule
            item("Switch pull request", "arrow.left.arrow.right", "\u{2318}K", on: true, actions.switchTo)
            item("Review a branch", "arrow.triangle.branch", "\u{21E7}\u{2318}B", on: true, actions.reviewBranch)
            if menu.lessons > 0 { item("Lessons", "lightbulb", "\(menu.lessons)", on: true, actions.lessons) }
            item("Refresh", "arrow.triangle.2.circlepath", menu.updated ?? "\u{21E7}\u{2318}R", on: true, actions.refresh)
            item("Shortcuts", "keyboard", "\u{2318}/", on: true, actions.shortcuts)
        }
        .padding(7).frame(width: 268)
        .background(shape.fill(DK.popover).shadow(color: DK.shadow, radius: 18, y: 8)).overlay(shape.strokeBorder(DK.hair, lineWidth: 1))
        .background { Button("Close menu", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
    }

    private var rule: some View { Rectangle().fill(DK.hair).frame(height: 1).padding(.vertical, 5) }

    private func item(_ title: String, _ symbol: String, _ value: String = "", on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { close(); action() } label: { face(title, symbol, value) }
            .buttonStyle(.plain).disabled(!on).opacity(on ? 1 : 0.45)
            .accessibilityLabel(value.isEmpty ? title : "\(title), \(value)")
    }
    private func face(_ title: String, _ symbol: String, _ value: String) -> some View { PRDetailMenuRow(title: title, symbol: symbol, value: value) }
}

private struct PRDetailMenuRow: View {
    let title: String, symbol: String, value: String
    @State private var over = false
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(PageInk.line).frame(width: 16)
            Text(title).font(.page(13, 500)).foregroundStyle(PageInk.row).fixedSize()
            Spacer(minLength: 8)
            DKWords(value).font(.page(12)).foregroundStyle(PageInk.quiet)
        }
        .padding(.horizontal, 9).frame(height: 30)
        .background { if over { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DK.hover) } }
        .contentShape(Rectangle()).onHover { over = $0 }
    }
}
