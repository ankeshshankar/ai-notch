import DashCore
import NotchCore
import ReviewCore
import SwiftUI

/// The Pull requests page itself, from plain values: the first thing that needs you in the sky, a parcel for each pull
/// request on the quay, and under each group its list. A click on a parcel or on its row opens the pull request.
struct PullRequestsBoard: View {
    let state: PullRequestsState
    let actions: PullRequestsActions
    @State private var showRequests = false
    @State private var showRest = false
    /// What the pointer is on, in the picture or in a list: both show it.
    @State var hovered: String?
    @State var isOnPicture = false
    /// What the arrow keys are on.
    @State private var cursor: String?
    @FocusState private var focused: Bool

    var body: some View { PageFrame { room in page(room) } }

    @ViewBuilder private func page(_ room: PageRoom) -> some View {
        let map = PullRequestsStreet(state, room: room), ground = map.ground, isEmpty = PullRequestsStreet.isEmpty(state), items = items
        BandPicture(scene: map.scene, size: map.size, hovered: hovered ?? (focused ? cursor : nil), picked: PullRequestsLead.of(state).id, words: PullRequestsStreet.spoken(state),
                    hands: BandHands(over: { id in isOnPicture = id != nil; if hovered != id { hovered = id } }, pick: { id in items.joined().first(where: { $0.id == id })?.act?() }))
            .placed(0, DK.bar)
        PageGround().frame(width: room.w, height: max(room.h - ground, 1)).placed(0, ground)
        ForEach(map.rests) { r in Text("+\(r.count)").font(.page(room.pick(13, 12), 600)).foregroundStyle(PageInk.label).fixedSize().accessibilityHidden(true).placed(r.x, map.quay - room.pick(19, 16)) }
        if !isEmpty {
            ForEach(PullRequestsStreet.Part.allCases) { p in
                PullRequestsHeading(title: p.title, count: count(p), isBig: room.isBig).frame(width: map.column(p).width, alignment: .leading).placed(map.column(p).x, map.quay + room.pick(14, 9.5))
            }
            lists(map, room, items)
        }
        PullRequestsHeadline(state: state, actions: actions, room: room).placed(room.pad, room.pick(76, 59))
        foot(room)
        PageTagLayer(tag: tag(map, room), width: room.w)
    }

    /// Nil: not known.
    private func count(_ p: PullRequestsStreet.Part) -> Int? {
        let d = state.data
        switch p {
        case .yours: return d.failed.count + d.review.count
        case .coming: return d.coming.count
        case .waiting: return d.waiting
        case .merged: return state.mergedSource.isFresh ? state.merged.count : nil
        }
    }

    // MARK: Lists

    private struct Item { var id: String, act: (() -> Void)? = nil }
    /// Every row of every column, for the picture and the keys.
    private var items: [[Item]] {
        let d = state.data
        func own(_ id: String) -> Item { Item(id: id, act: { actions.open(id) }) }
        return [d.failed.map { own($0.id) } + d.review.map { own($0.id) }, d.coming.map { Item(id: $0.id) },
                (d.inReview + d.fixing + (showRequests ? d.requests?.rows ?? [] : []) + (showRest ? d.rest?.rows ?? [] : [])).map { own($0.id) },
                state.merged.map { m in Item(id: m.id, act: m.url.map { url in { actions.log(url) } }) }]
    }

    private func lists(_ map: PullRequestsStreet, _ room: PageRoom, _ items: [[Item]]) -> some View {
        let height = max(room.h - map.ground - 7 - room.pick(34, 26), 60)
        return ScrollViewReader { scroll in
            HStack(alignment: .top, spacing: 0) {
                ForEach(PullRequestsStreet.Part.allCases) { p in
                    PullRequestsColumn(isBig: room.isBig) { list(p, map.column(p).width, room, height) }
                        .frame(width: map.column(p).width + 20, height: height)
                        .padding(.trailing, p == .merged ? 0 : max(room.pick(40, 22) - 20, 0))
                        .accessibilityElement(children: .contain).accessibilityLabel(p.title)
                }
            }
            .focusable().focused($focused).focusEffectDisabled()
            .onMoveCommand { move($0, items) { id in scroll.scrollTo(id) } }
            .onKeyPress(.return) { guard let act = items.joined().first(where: { $0.id == cursor })?.act else { return .ignored }; act(); return .handled }
        }
        .placed(room.pad - 10, map.ground + 7)
    }
    /// Up and down in a list, left and right to the next one that has rows.
    private func move(_ d: MoveCommandDirection, _ items: [[Item]], show: (String) -> Void) {
        let lists = items.map { $0.map(\.id) }
        guard let at = lists.firstIndex(where: { $0.contains(cursor ?? "") }), let i = lists[at].firstIndex(of: cursor ?? "") else { cursor = lists.first { !$0.isEmpty }?.first; if let cursor { show(cursor) }; return }
        switch d {
        case .up: cursor = lists[at][max(0, i - 1)]
        case .down: cursor = lists[at][min(lists[at].count - 1, i + 1)]
        case .left, .right:
            let next = d == .left ? lists[..<at].last { !$0.isEmpty } : lists[(at + 1)...].first { !$0.isEmpty }
            if let next { cursor = next[min(i, next.count - 1)] }
        @unknown default: break
        }
        if let cursor { show(cursor) }
    }

    @ViewBuilder private func list(_ p: PullRequestsStreet.Part, _ width: CGFloat, _ room: PageRoom, _ height: CGFloat) -> some View {
        let d = state.data, isBig = room.isBig
        switch p {
        case .yours:
            // The sky already says what failed on the first one: its row has the facts instead.
            let lead = PullRequestsLead.of(state).id, told = d.failed.first { $0.id == lead }?.facts == nil ? 0 : 1
            let isFull = CGFloat(d.failed.count - told) * PullRequestsLook.row(isBig) + CGFloat(d.review.count + told) * PullRequestsLook.review(isBig, full: true) <= height - 30
            if d.failed.isEmpty && d.review.isEmpty { none(d.searching ? nil : "No failed tests, and nothing to review.") }
            ForEach(d.failed) { f in
                if f.id == lead, let r = f.facts { facts(r, width, isBig, isFull: isFull, isFailed: true) } else {
                    PullRequestsFailedRow(f: f, width: width, isBig: isBig, look: look(f.id), over: point(f.id), actions: actions, menu: menu(f.id)).modifier(seen(f.id))
                }
            }
            ForEach(d.review) { facts($0, width, isBig, isFull: isFull) }
        case .coming:
            if d.coming.isEmpty { none(d.searching ? nil : "No agent is working on a new branch.") }
            ForEach(d.coming) { c in
                PullRequestsLine(title: c.title, lines: ["\(c.repo) \u{00B7} \(c.progress)", c.progress], width: width, isBig: isBig, look: look(c.id), over: point(c.id))
                    .help(c.help).accessibilityElement(children: .ignore).accessibilityLabel("\(c.title), \(c.repo), working, \(c.progress)").accessibilityAddTraits(.isStaticText)
            }
        case .waiting:
            if d.waiting == 0 { none(d.searching ? nil : "Nothing waits on others.") }
            group("Yours, in review", d.inReview, width, isBig, top: 0)
            group("The author is fixing", d.fixing, width, isBig, top: d.inReview.isEmpty ? 0 : 8)
            quiet(d.requests, width, isBig, open: $showRequests)
            quiet(d.rest, width, isBig, open: $showRest)
        case .merged:
            if !state.mergedSource.isFresh { DKSourceNote(state.mergedSource, what: "merges", place: .list, retry: state.source.isSetUp ? actions.refresh : nil).padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 8) }
            if state.merged.isEmpty, state.mergedSource.isFresh { none(d.searching ? nil : "None of yours yet today.") }
            ForEach(state.merged) { m in
                let at = DKSource.clock(m.at), repo = RepoName.shown(m.repo)
                Button { if let url = m.url { actions.log(url) } } label: { PullRequestsLine(title: m.title, lines: ["\(at) \u{00B7} \(repo)", at], width: width, isBig: isBig, isOver: true, look: look(m.id), over: point(m.id)) }
                    .buttonStyle(.plain).disabled(m.url == nil).help("\(m.title)\nMerged \(at)").accessibilityLabel("\(m.title), \(repo), merged at \(at)")
            }
        }
    }
    private func facts(_ r: PullRequestsData.Review, _ width: CGFloat, _ isBig: Bool, isFull: Bool, isFailed: Bool = false) -> some View {
        PullRequestsReviewRow(item: r, change: state.changes[PullRequestsReader.key(r.pr)], width: width, isBig: isBig, isFull: isFull, isFailed: isFailed, look: look(r.id), over: point(r.id), open: { actions.open(r.id) }, again: { actions.readFiles(r.pr) }, menu: menu(r.id))
            .onScrollVisibilityChange(threshold: 0.05) { actions.sight(r.pr, $0) }
            .onDisappear { actions.sight(r.pr, false) }
            .modifier(seen(r.id))
    }
    @ViewBuilder private func none(_ text: String?) -> some View { if let text { PullRequestsNone(text: text) } }

    @ViewBuilder private func group(_ title: String, _ rows: [PullRequestsData.Row], _ width: CGFloat, _ isBig: Bool, top: CGFloat) -> some View {
        if !rows.isEmpty {
            HStack(spacing: 6) { Text(title); Text("\(rows.count)") }.font(.page(isBig ? 12 : 11, 550)).foregroundStyle(PageInk.quiet).padding(.horizontal, 10).frame(height: isBig ? 24 : 19).padding(.top, top)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            ForEach(rows) { row($0, width, isBig) }
        }
    }
    private func row(_ r: PullRequestsData.Row, _ width: CGFloat, _ isBig: Bool) -> some View {
        PullRequestsWaitingRow(r: r, width: width, isBig: isBig, look: look(r.id), over: point(r.id), reminders: .shared, more: menu(r.id)) { actions.open(r.id) }.modifier(seen(r.id))
    }
    private func seen(_ id: String) -> PullRequestsSeen { PullRequestsSeen(id: id, tell: actions.sees) }
    private func menu(_ id: String) -> PullRequestsMenu { PullRequestsMenu(id: id, isMuted: state.muted.contains(id), isOnBitbucket: state.onBitbucket.contains(id), actions: actions) }
    /// Kept, not counted: what they are, and the rows behind it.
    @ViewBuilder private func quiet(_ q: PullRequestsData.Quiet?, _ width: CGFloat, _ isBig: Bool, open: Binding<Bool>) -> some View {
        if let q {
            PullRequestsQuiet(q: q, width: width, isBig: isBig, isOpen: open).padding(.top, 6)
            if open.wrappedValue { ForEach(q.rows) { row($0, width, isBig) } }
        }
    }

    private func look(_ id: String) -> PullRequestsLook { PullRequestsLook(isOver: hovered == id, isRing: focused && cursor == id, isLead: !state.data.searching && PullRequestsLead.of(state).id == id) }
    private func point(_ id: String) -> (Bool) -> Void { { on in if on { hovered = id; isOnPicture = false } else if hovered == id, !isOnPicture { hovered = nil } } }

    // MARK: Around it

    private func foot(_ room: PageRoom) -> some View {
        let n = PullRequestsStreet.open(state.data)
        return HStack(spacing: 8) {
            if state.source.hasData { PageFoot(text: n == 1 ? "1 open pull request" : "\(n) open pull requests", isBig: room.isBig) }
            Spacer(minLength: 0)
            if state.readAt > 0, state.source.hasData { PageFoot(text: "Bitbucket, read \(PageAge.ago(state.now - state.readAt))", isBig: room.isBig) }
            more
        }
        .frame(width: room.w - 2 * room.pad, height: 20).placed(room.pad, room.h - room.pick(31, 24))
    }

    /// Each one is also a menu command with a shortcut.
    private var more: some View {
        Menu {
            Button("Review a branch\u{2026}  \u{2318}\u{21E7}B", action: actions.reviewBranch)
            Button("Switch pull request\u{2026}  \u{2318}K", action: actions.switchTo)
            Button("Refresh  \u{2318}R", action: actions.refresh)
            Divider()
            ForEach(DashboardLinks.items.filter { $0.source == .bitbucket }) { item in Button("Open \(item.title)") { DashboardLinks.open(item) } }
            if state.readAt > 0 { Text("Read \(PageAge.ago(state.now - state.readAt))") }
        } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(PageInk.line) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 26, height: 20)
            .help("Review a branch, switch, refresh").accessibilityLabel("More")
    }

    /// What the parcel under the pointer is.
    private func tag(_ map: PullRequestsStreet, _ room: PageRoom) -> PageTag? {
        guard isOnPicture, let id = hovered, let (title, line, tone) = words(id) else { return nil }
        if let p = map.scene.parcels.first(where: { $0.id == id }) { return PageTag(title: title, line: line, tone: tone, at: CGPoint(x: p.x, y: p.y - 7 * p.size + Double(DK.bar))) }
        return map.scene.houses.first { $0.id == id }.map { PageTag(title: title, line: line, tone: tone, at: CGPoint(x: $0.x, y: BandEngine.top($0, map.size) + Double(DK.bar))) }
    }
    private func words(_ id: String) -> (String, String, DKTone?)? {
        let d = state.data
        if let f = d.failed.first(where: { $0.id == id }) { return (f.title, f.line, .failed) }
        if let r = d.review.first(where: { $0.id == id }) { return (r.pr.title, "Waits for your review, \(r.opened.prefix(1).lowercased() + r.opened.dropFirst())", .waiting) }
        if let c = d.coming.first(where: { $0.id == id }) { return (c.title, "An agent works on it, \(c.progress)", .working) }
        if let r = (d.inReview + d.fixing).first(where: { $0.id == id }) { return (r.title, [r.status, r.why].filter { !$0.isEmpty }.joined(separator: ", "), nil) }
        return state.merged.first { $0.id == id }.map { ($0.title, "Merged at \(DKSource.clock($0.at))", .done) }
    }
}

/// Tells when half of a row is on screen, and when it no longer is.
private struct PullRequestsSeen: ViewModifier {
    let id: String, tell: (String, Bool) -> Void
    func body(content: Content) -> some View {
        content.onScrollVisibilityChange(threshold: 0.5) { tell(id, $0) }.onDisappear { tell(id, false) }
    }
}

/// A list's name on the planks, with how many are in it. On dark wood, by day too.
struct PullRequestsHeading: View {
    let title: String
    let count: Int?
    let isBig: Bool
    var body: some View {
        HStack(spacing: isBig ? 8 : 6) {
            Text(title).font(.page(isBig ? 13.5 : 12.5, 650)).foregroundStyle(.white)
            if let count { Text("\(count)").font(.page(isBig ? 13.5 : 12.5, 500)).foregroundStyle(Color(red: 0.85, green: 0.82, blue: 0.79)) }
        }
        .lineLimit(1).fixedSize().frame(height: isBig ? 24 : 20)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// One list: it scrolls by itself, and fades at its foot while there is more. What is free under the last words is no more.
struct PullRequestsColumn<Content: View>: View {
    let isBig: Bool
    @ViewBuilder var content: Content
    var body: some View { PageScroll(end: PullRequestsLook.end(isBig)) { LazyVStack(alignment: .leading, spacing: 0) { content }.padding(.top, isBig ? 12 : 8).padding(.bottom, 8) } }
}

/// In the sky, over the parcels.
private struct PullRequestsHeadline: View {
    let state: PullRequestsState
    let actions: PullRequestsActions
    let room: PageRoom

    var body: some View {
        let wide = min(room.w - 2 * room.pad, room.pick(760, 600)), isBig = room.isBig
        VStack(alignment: .leading, spacing: 0) {
            if state.source != .fresh, state.source.isSetUp, state.source != .reading {
                DKSourceNote(state.source, what: "pull requests", place: .headline, retry: actions.refresh).frame(height: 24).padding(.bottom, room.pick(6, 3))
            }
            switch PullRequestsLead.of(state) {
            case .failed(let f):
                small(f.line.hasSuffix(".") ? String(f.line.dropLast()) : f.line, PageInk.bad)
                title(f.title, wide)
                line("\(f.repo), yours", wide)
                HStack(spacing: 8) {
                    if let log = f.log { button("Open the log", main: true, about: f.title) { actions.log(log) }; button("See details", main: false, about: f.title) { actions.open(f.id) } } else { button("See details", main: true, about: f.title) { actions.open(f.id) } }
                }.padding(.top, room.pick(15, 9))
            case .review(let r):
                let change: PullRequestChange? = if case .ready(let c) = state.changes[PullRequestsReader.key(r.pr)] { c } else { nil }
                small("Waits for your review, \(r.opened.prefix(1).lowercased() + r.opened.dropFirst())", PageInk.need)
                title(r.pr.title, wide)
                line(change?.summary ?? PullRequestsReviewRow.byline(r.pr), wide)
                button("Review", main: true, about: r.pr.title) { actions.open(r.id) }.padding(.top, room.pick(15, 9))
            case .calm(let title, let line): self.title(title, wide).padding(.top, room.pick(14, 10)); self.line(line, wide)
            case .searching(let text): title(text, wide).padding(.top, room.pick(14, 10))
            case .unknown(let text):
                title(text, wide).padding(.top, state.source == .reading || !state.source.isSetUp ? room.pick(14, 10) : 0)
                if let why = state.source.reason { DKWords(why).font(.page(isBig ? 15 : 13)).foregroundStyle(PageInk.line).padding(.top, room.pick(5, 3)) }
            }
        }
        .frame(width: wide, alignment: .leading)
    }
    private func small(_ text: String, _ ink: Color) -> some View { AgentsText(text, min(room.w - 2 * room.pad, room.pick(760, 600)), page: room.pick(14, 12.5), 600).foregroundStyle(ink).frame(height: room.pick(18, 16)).padding(.bottom, room.pick(3, 2)) }
    private func title(_ text: String, _ wide: CGFloat) -> some View { AgentsText(text, wide, page: room.pick(28, 21), 600, lines: 2).foregroundStyle(PageInk.strong).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader) }
    private func line(_ text: String, _ wide: CGFloat) -> some View { AgentsText(text, wide, page: room.pick(15, 13)).foregroundStyle(PageInk.line).padding(.top, room.pick(4, 2)) }
    private func button(_ text: String, main: Bool, about: String, act: @escaping () -> Void) -> some View { Button(text, action: act).buttonStyle(.page(main: main, room.pick(34, 32))).accessibilityLabel("\(text): \(about)") }
}
