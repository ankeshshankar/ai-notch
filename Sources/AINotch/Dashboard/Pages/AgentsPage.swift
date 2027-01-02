import DashCore
import NotchCore
import SwiftUI

/// The Agents page: what each agent is doing, and whether one is stuck. What waits for you is on top with its buttons,
/// then every agent with three times (this step, this request, the whole chat) and what runs under it; at the right, the
/// picked chat's day. Its other look, Branches, draws one chat's run, or a lane for each chat (BranchesPage.swift, BranchesLanes.swift); the last look chosen is kept.
struct AgentsPage: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var state: DashboardState
    @StateObject private var page: AgentsPageModel
    @StateObject private var branches: BranchesLanes
    @ObservedObject private var aim = AgentsAim.shared
    @AppStorage(AgentsLook.key) private var look = AgentsLook.list
    /// The list goes to its automatic runs, once.
    @State private var goesToRuns = false

    init(model: ReleaseBoardModel, state: DashboardState) {
        self.model = model; self.state = state
        _branches = StateObject(wrappedValue: model.sessions.map { BranchesLanes($0) } ?? BranchesSample.lanes(model.fixture ? BranchesSample.clicks ?? 17 : 0))
        _page = StateObject(wrappedValue: model.sessions.map { AgentsPageModel($0, details: ChatDetails.card(model)) } ?? (model.fixture ? BranchesSample.clicks.map(BranchesSample.toClick) : nil) ?? AgentsPageModel(model.fixture ? AgentsSample.make(8) : nil))
    }

    var body: some View {
        AgentsContent(page: page, branches: branches, look: look, query: model.query, opened: state.expandedSessions, toggle: state.toggleExpanded, goesToRuns: $goesToRuns)
            .onAppear { take(); see(state.visible); follow() }
            .onChange(of: state.chatToShow) { take() }
            .onChange(of: state.visible) { see(state.visible); follow() }
            .onChange(of: aim.wish) { follow() }
            .onChange(of: aim.wantsRuns) { follow() }
            .onChange(of: look) { see(state.visible) }
            .onDisappear { see(false) }
    }
    /// "Show in Agents" on another page.
    private func take() { if let id = state.chatToShow { page.picked = id; state.chatToShow = nil } }
    /// Each look reads only while it can be seen.
    private func see(_ on: Bool) { page.setVisible(on); branches.setOn(on && look == .branches, picked: page.picked) }
    /// "See why" from the notch, Today or a notification.
    private func follow() {
        if state.visible, aim.takeRuns() {
            look = .list
            if !state.expandedSessions.contains(AgentsLine.othersKey) { state.toggleExpanded(AgentsLine.othersKey) }
            goesToRuns = true
        }
        guard state.visible, aim.wish != nil, let wish = aim.take() else { return }
        page.picked = wish.session
        look = .branches
        see(true)
        // One chat at its full size, whatever was shown.
        branches.show(wish.session)
        guard branches.one.chat == wish.session else { return }
        branches.one.selected = wish.agent
        branches.one.filter = wish.agent == nil ? .stuck : nil
    }
}

struct AgentsContent: View {
    @ObservedObject var page: AgentsPageModel
    var branches: BranchesLanes?
    var look = AgentsLook.list
    var query = ""
    var opened: Set<String> = []
    var toggle: (String) -> Void = { _ in }
    var goesToRuns: Binding<Bool> = .constant(false)
    @State var filter: AgentsFilter?
    /// What the pointer is on, in the picture or in the list: both show it.
    @State var hovered: String?
    @State var isOnPicture = false
    /// The keys work in the list, also after a click on a house.
    @FocusState private var onList: Bool

    var body: some View {
        if look == .branches, let branches {
            PageFrame { room in BranchesView(page: page, lanes: branches, room: room) }
        } else {
            PageFrame { room in street(room) }
        }
    }

    @ViewBuilder private func street(_ room: PageRoom) -> some View {
        let s = page.snapshot, map = AgentsStreet(s, room: room, filter: filter, query: query), ground = map.ground, side: CGFloat = page.selected == nil || !s.source.hasData ? 0 : room.pick(404, 300), gap: CGFloat = side == 0 ? 0 : room.pick(48, 28)
        let left = room.w - 2 * room.pad - side - gap, top = ground + room.pick(18, 11), foot = room.pick(38, 28)
        BandPicture(scene: map.scene, size: map.size, hovered: hovered, picked: page.selected?.id, words: AgentsStreet.spoken(s),
                    hands: BandHands(over: { id in isOnPicture = id != nil; if hovered != id { hovered = id } }, pick: { page.picked = $0; onList = true }, open: { page.picked = $0; page.actions.open($0) }))
            .placed(0, DK.bar)
        PageGround().frame(width: room.w, height: max(room.h - ground, 1)).placed(0, ground)
        if let row = page.selected, let house = map.scene.houses.first(where: { $0.id == row.id }) { AgentsUnderline(width: CGFloat(house.width)).placed(CGFloat(house.x - house.width / 2), map.quay + room.pick(9.5, 7.5)) }
        ForEach(map.heads) { h in AgentsHeadChip(head: h, on: filter == h.id, isBig: room.isBig) { filter = filter == h.id ? nil : h.id }.placed(h.x, map.quay + room.pick(14, 9.5)) }
        AgentsHeadline(page: page, room: room).placed(room.pad, room.pick(76, 59))
        AgentsTable(page: page, query: query, opened: opened, toggle: toggle, filter: $filter, hovered: Binding { hovered } set: { hovered = $0; isOnPicture = false }, goesToRuns: goesToRuns, focused: $onList, width: left, foot: foot, isBig: room.isBig)
            .frame(width: left, height: max(room.h - top, 60 + foot), alignment: .topLeading).placed(room.pad, top)
        if side > 0, let row = page.selected {
            AgentsSide(row: row, detail: page.detail?.id == row.id ? page.detail : nil, files: page.files, now: page.now, actions: page.actions, isMain: page.asks.isEmpty, isBig: room.isBig, width: side)
                .id(row.id).transition(.opacity).accessibilityElement(children: .contain).accessibilityLabel(row.name).accessibilitySortPriority(-1)
                .frame(width: side, height: max(room.h - top - room.pick(22, 14), 60), alignment: .topLeading).placed(room.w - room.pad - side, top + room.pick(4, 2))
        }
        if let line = Self.foot(s) { PageFoot(text: line, isBig: room.isBig).placed(room.pad, room.h - room.pick(29, 22)) }
        PageTagLayer(tag: tag(map, room), width: room.w)
    }
    static func foot(_ s: AgentsSnapshot) -> String? {
        guard s.source.hasData, !s.rows.isEmpty else { return nil }
        return [s.rows.count == 1 ? "1 agent" : "\(s.rows.count) agents", s.helpersLine].compactMap { $0 }.joined(separator: ", ")
    }
    /// Who lives in the house under the pointer.
    private func tag(_ map: AgentsStreet, _ room: PageRoom) -> PageTag? {
        guard isOnPicture, let row = page.snapshot.rows.first(where: { $0.id == hovered }), let house = map.scene.houses.first(where: { $0.id == row.id }) else { return nil }
        let t = AgentsTimeWords(row, now: page.now)
        return PageTag(title: row.name, line: "\(row.doing), \(t.step)", tone: row.tone, at: CGPoint(x: house.x, y: BandEngine.top(house, map.size) + Double(DK.bar)))
    }
}

/// The light under the picked house.
struct AgentsUnderline: View {
    let width: CGFloat
    var body: some View { Capsule().fill(DK.main).frame(width: width, height: 2.5).allowsHitTesting(false).accessibilityHidden(true) }
}

/// Over the houses, on the sky: what asks for you, or how it goes.
private struct AgentsHeadline: View {
    @ObservedObject var page: AgentsPageModel
    let room: PageRoom
    var body: some View {
        let s = page.snapshot
        if !page.asks.isEmpty { AgentsAskCard(asks: page.asks, now: page.now, actions: page.actions, headline: room) } else {
            let v = AgentsStreet.verdict(s)
            VStack(alignment: .leading, spacing: room.pick(6, 4)) {
                Text(v.title).font(.page(room.pick(28, 21), 600)).foregroundStyle(PageInk.strong).accessibilityAddTraits(.isHeader)
                if !s.source.hasData, s.source.isSetUp { DKSourceNote(s.source, what: "agents") }
                else if !v.line.isEmpty { DKWords(v.line).font(.page(room.pick(15, 13))).foregroundStyle(PageInk.line) }
            }
            .frame(width: min(room.w - 2 * room.pad, room.pick(760, 620)), alignment: .leading).padding(.top, room.pick(14, 10))
        }
    }
}

/// Text in a column of known width: whole words only; hover and VoiceOver have all of it.
struct AgentsText: View {
    let text: String
    let width: CGFloat
    var size = DKType.body.size
    var weight: NSFont.Weight = .regular
    var font = Font.dk(.body)
    var lines = 1
    init(_ text: String, _ width: CGFloat, _ type: DKType = .body, _ weight: NSFont.Weight = .regular, lines: Int = 1) { self.text = text; self.width = width; size = type.size; self.weight = weight; font = .dk(type); self.lines = lines }
    /// On the pages with a picture.
    init(_ text: String, _ width: CGFloat, page size: CGFloat, _ css: CGFloat = 400, lines: Int = 1) { self.text = text; self.width = width; self.size = size; weight = css >= 600 ? .semibold : css >= 500 ? .medium : .regular; font = .page(size, css); self.lines = lines }

    static func fit(_ text: String, _ width: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight) -> String {
        let one = DKFit.name(text, width: width, size: size, weight: weight, lines: 1).first ?? ""
        return DKFit.width(one, size, weight) <= width ? one : inner(text.split(separator: " ").first?.trimmingCharacters(in: .punctuationCharacters) ?? text, width, size, weight)
    }
    /// One long word: its beginning and its end.
    private static func inner(_ word: String, _ width: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight) -> String {
        let end = String(word.suffix(max(3, word.count / 4)))
        var start = String(word.dropLast(end.count))
        while start.count > 2, DKFit.width("\(start)\u{2026}\(end)", size, weight) > width { start.removeLast() }
        return start.count + end.count >= word.count ? word : "\(start)\u{2026}\(end)"
    }
    var body: some View {
        let many = lines > 1 ? DKFit.name(text, width: width, size: size, weight: weight, lines: lines) : []
        // A second line only for words that fit on it whole.
        let shown = many.count > 1 && many.allSatisfy { DKFit.width($0, size, weight) <= width } ? many.joined(separator: "\n") : Self.fit(text, width, size, weight)
        Text(shown).font(font).lineLimit(lines).minimumScaleFactor(0.5).frame(maxWidth: width, alignment: .leading)
            .help(shown.replacingOccurrences(of: "\n", with: " ") == text ? "" : text).accessibilityLabel(text)
    }
}

// MARK: The table

private struct AgentsColumns {
    var name: CGFloat, step: CGFloat, request: CGFloat, chat: CGFloat
    /// By the table's own width: what an agent is doing has its 170 points first, then a name grows to 292.
    init(_ width: CGFloat, big: Bool) {
        (step, request, chat) = big ? (84, 94, 90) : (68, 80, 72)
        name = min(big ? 292 : 262, max(200, width - step - request - chat - 180))
    }
    func doing(_ width: CGFloat) -> CGFloat { max(60, width - name - step - request - chat - 10) }
}

private struct AgentsTable: View {
    @ObservedObject var page: AgentsPageModel
    let query: String
    let opened: Set<String>
    let toggle: (String) -> Void
    @Binding var filter: AgentsFilter?
    @Binding var hovered: String?
    @Binding var goesToRuns: Bool
    @FocusState.Binding var focused: Bool
    /// The keyboard is here, and not because of a click.
    @State private var hasRing = false
    /// `foot`: the page's last line, which it shares with what is below.
    let width: CGFloat, foot: CGFloat, isBig: Bool
    @State private var bottom: CGFloat = .infinity
    @State private var tall: CGFloat = .infinity

    var body: some View {
        let s = page.snapshot, lines = AgentsLine.list(s, filter: filter, query: query, opened: opened), c = AgentsColumns(width, big: isBig)
        VStack(alignment: .leading, spacing: 0) {
            if s.source.hasData, !s.isEmpty {
                // Over the closed row of the runs alone they would name nothing.
                if lines.isEmpty || lines.contains(where: { $0.row != nil }) { HStack(spacing: 0) {
                    head("Agent").frame(width: c.name, alignment: .leading)
                    head("Doing now"); Spacer(minLength: 0)
                    head("This step").frame(width: c.step, alignment: .trailing)
                    head("This request").frame(width: c.request, alignment: .trailing)
                    head("Whole chat").frame(width: c.chat, alignment: .trailing)
                }.frame(height: isBig ? 26 : 20).accessibilityHidden(true) }
                if lines.isEmpty { empty("No agent matches", filter == nil ? "Nothing here matches \u{201C}\(query)\u{201D}." : "Choose the count again to see all agents.") } else { list(lines, c) }
            }
        }
    }

    private func list(_ rows: [AgentsLine], _ c: AgentsColumns) -> some View {
        let doing = c.doing(width), tops = tops(rows, doing), overflows = (tops.last ?? 0) > tall + 0.5, lead: CGFloat = isBig ? 60 : 50
        let picked = page.selected?.id, columns = (name: c.name, doing: doing, step: c.step, request: c.request, chat: c.chat)
        let below = overflows ? rows.indices.filter { tops[$0] + rows[$0].least(isBig) > bottom + 0.5 }.map { rows[$0] } : []
        return ScrollViewReader { scroll in
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, line in
                            let room = overflows ? bottom - tops[i] + 0.5 : .infinity
                            switch line {
                            case .chat(let row):
                                AgentsRowView(row: row, now: page.now, columns: columns, isBig: isBig, selected: row.id == picked, over: hovered == row.id, open: opened.contains(row.id), focused: focused && hasRing, room: room,
                                              toggle: { toggle(row.id) }, point: { on in if on { hovered = row.id } else if hovered == row.id { hovered = nil } }, pick: { page.picked = row.id }, go: { page.picked = row.id; page.actions.open(row.id) })
                            case .started(let row):
                                AgentsStartedRow(row: row, isOpen: opened.contains(line.id) || !query.isEmpty, isBig: isBig, lead: lead) { toggle(line.id) }.opacity(room < line.least(isBig) ? 0 : 1)
                            case .run(let row):
                                AgentsRunRow(row: row, now: page.now, columns: columns, isBig: isBig, selected: row.id == picked, focused: focused && hasRing, lead: lead, pick: { page.picked = row.id }, go: { page.picked = row.id })
                                    .opacity(room < line.least(isBig) ? 0 : 1)
                            case .others:
                                AgentsOthersRow(runs: page.snapshot.automatic, ofEnded: page.snapshot.ofEnded, isOpen: opened.contains(line.id) || !query.isEmpty, isBig: isBig, lead: lead) { toggle(line.id) }.opacity(room < line.least(isBig) ? 0 : 1)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .scrollIndicators(.automatic).scrollBounceBehavior(.basedOnSize)
                .padding(.horizontal, -10)
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y + $0.containerSize.height }) { bottom = $1 }
                // What is below is said in the page's last line, so it never covers a row.
                ZStack(alignment: .trailing) {
                    Color.clear
                    if !below.isEmpty { DKMorePill(text: AgentsLine.more(below, runs: page.snapshot.automatic.count)) { withAnimation(.dashSmooth) { scroll.scrollTo(below[min(below.count, 4) - 1].id, anchor: .bottom) } } }
                }.frame(height: foot)
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { tall = $0 - foot }
            .focusable().focused($focused).focusEffectDisabled()
            .onChange(of: focused) { hasRing = focused && !PageFocus.isByMouse }
            .onMoveCommand { d in
                hasRing = true
                // Chats and open runs; the lines that open something take a click.
                let ids = rows.compactMap(\.row?.id)
                guard !ids.isEmpty, d == .up || d == .down else { return }
                let next = ids.firstIndex { $0 == page.selected?.id }.map { ids[min(ids.count - 1, max(0, $0 + (d == .up ? -1 : 1)))] } ?? ids[0]
                page.picked = next; scroll.scrollTo(next)
            }
            .onKeyPress(.return) { if let row = page.selected, !row.isRun { page.actions.open(row.id) }; return .handled }
            .onChange(of: goesToRuns, initial: true) {
                guard goesToRuns else { return }
                goesToRuns = false
                // Once the opened rows are laid out.
                Task { @MainActor in scroll.scrollTo(AgentsLine.othersKey, anchor: .top) }
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Agents")
        }
    }

    /// Where each row begins, and at the end the height of all.
    private func tops(_ rows: [AgentsLine], _ doing: CGFloat) -> [CGFloat] { rows.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.height(open: opened.contains($1.id), doing: doing, big: isBig)) } }

    private func head(_ t: String) -> some View { Text(t).font(.page(11.5)).foregroundStyle(PageInk.quiet).lineLimit(1).fixedSize() }

    private func empty(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.page(isBig ? 15 : 13.5, 600)).foregroundStyle(PageInk.strong)
            Text(detail).font(.page(isBig ? 13.5 : 12.5)).foregroundStyle(PageInk.line)
        }.padding(.top, 14).accessibilityElement(children: .combine)
    }
}

private struct AgentsRowView: View {
    let row: AgentsRow
    let now: Double
    let columns: (name: CGFloat, doing: CGFloat, step: CGFloat, request: CGFloat, chat: CGFloat)
    let isBig: Bool, selected: Bool
    /// The pointer is on the row, or on its house.
    let over: Bool
    let open: Bool, focused: Bool
    /// How much of the row is above the table's edge: a line that would be cut there is not drawn yet.
    let room: CGFloat
    let toggle: () -> Void, point: (Bool) -> Void, pick: () -> Void, go: () -> Void
    @ObservedObject private var reminders = Reminders.shared
    @State private var here = false
    @State private var menu = false

    private var thing: Reminder { Reminder(kind: .agent, key: row.id, name: row.name) }
    private var size: CGFloat { isBig ? 13.5 : 12.5 }
    /// The mark and the character before a name.
    private var lead: CGFloat { isBig ? 60 : 50 }

    var body: some View {
        let t = AgentsTimeWords(row, now: now), set = reminders.list[thing.id], main = AgentsRow.mainHeight(isBig)
        let pill = here || menu || set != nil || reminders.pinned == thing.id
        let narrow = columns.doing < 260, left = columns.doing - (pill ? RemindFace.width(set, now: reminders.clock(), small: narrow) + 8 : 0)
        // What it is doing keeps its size: with no room for its first word it makes way.
        let doing = !pill || DKFit.width(row.doing.prefix { $0 != " " } + "\u{2026}", size, .regular) <= left ? max(0, left) : 0, isOver = row.tone == .done || row.tone == .idle
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    DKMark(row.tone, size: 16).frame(width: isBig ? 28 : 24, alignment: .leading)
                    StreetFace(id: row.id, act: row.tone == .failed ? .sad : isOver ? .sleeps : .stands, size: isBig ? 24 : 20).frame(width: lead - (isBig ? 28 : 24), alignment: .leading).opacity(isOver ? 0.6 : 1)
                    VStack(alignment: .leading, spacing: isBig ? 1 : 0) {
                        AgentsText(row.name, columns.name - lead - 10, page: size, 600).foregroundStyle(PageInk.strong)
                        AgentsText(row.place, columns.name - lead - 10, page: isBig ? 12 : 11.5).foregroundStyle(PageInk.quiet)
                    }
                }.frame(width: columns.name, alignment: .leading)
                AgentsText(doing > 0 ? row.doing : "", doing, page: size, lines: 2).foregroundStyle(row.tone == .failed ? PageInk.bad : row.tone == .waiting ? PageInk.need : isOver ? PageInk.line : PageInk.row).frame(width: columns.doing, alignment: .leading)
                Spacer(minLength: 0)
                time(t.step, columns.step, strong: row.tone == .waiting || row.tone == .working, amber: row.tone == .waiting)
                time(t.request, columns.request); time(t.chat, columns.chat)
            }
            .frame(height: main).opacity(room < main ? 0 : 1)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { go() }
            .simultaneousGesture(TapGesture().onEnded { pick() })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(t.spoken(row))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { pick() }
            .accessibilityAction(named: "Open chat") { go() }
            .modifier(RemindRotor(thing: thing, store: reminders))
            // At the end of what it is doing, on top of the row: it takes its own click.
            .overlay(alignment: .trailing) {
                if pill, room >= main { RemindPill(thing: thing, store: reminders, menu: $menu, small: narrow).padding(.trailing, columns.step + columns.request + columns.chat + 12) }
            }
            let kids = row.shownKids(open: open), lines = row.lines(open: open, doing: columns.doing, big: isBig)
            ForEach(Array(kids.enumerated()), id: \.element.id) { i, k in kid(k, lines[i]).opacity(shows(lines[...i]) ? 1 : 0) }
            if let more = row.moreKids(open: open) {
                Button(action: toggle) {
                    HStack(spacing: 5) { Text(more); PageChevron(isOpen: open) }
                        .font(.page(12)).foregroundStyle(PageInk.quiet).padding(.leading, lead).frame(maxWidth: .infinity, alignment: .leading).frame(height: AgentsRow.kidHeight(isBig)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(row.name): \(more)").opacity(shows(lines[...]) ? 1 : 0)
            }
            if !row.kids.isEmpty { Color.clear.frame(height: AgentsRow.kidsEnd(isBig)) }
        }
        .background {
            if room >= main { PageRowField(isLit: selected, isOver: over, hasRing: selected && focused).padding(.horizontal, -10) }
        }
        .onHover { here = $0; point($0) }
    }

    private func shows(_ lines: ArraySlice<CGFloat>) -> Bool { room >= AgentsRow.mainHeight(isBig) + lines.reduce(0, +) }

    private func time(_ text: String, _ width: CGFloat, strong: Bool = false, amber: Bool = false) -> some View {
        Text(text).font(.page(size, strong ? 600 : 400)).foregroundStyle(amber ? PageInk.need : strong ? PageInk.strong : PageInk.line).lineLimit(1).minimumScaleFactor(0.8).frame(width: width, alignment: .trailing)
    }

    private func kid(_ k: AgentsKid, _ height: CGFloat) -> some View {
        let chip = k.isBackground ? "Background" : "Helper", inset = lead + (k.under == nil ? 0 : 18), full = columns.name - inset - 20 - 12
        // A narrow column has room for the name or for the chip: the name is worth more, hover and VoiceOver say both.
        let withChip = full - DKFit.width(chip, 11.5, .medium) - 18, chipFits = withChip >= 120 || DKFit.width(k.name, 12, .medium) <= withChip
        let time = k.start.map { k.end.map { e in AgentsWords.ago(now - e) } ?? AgentsWords.length(now - $0) }
        return HStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.turn.down.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(PageInk.quiet).frame(width: 13)
                AgentsText(k.name, chipFits ? withChip : full, page: 12, 500).foregroundStyle(PageInk.row).fixedSize(horizontal: true, vertical: false)
                if chipFits { DKChip(chip) }
            }.padding(.leading, inset).frame(width: columns.name, alignment: .leading)
            AgentsText(k.doing, columns.doing, page: 12, lines: 2).foregroundStyle(k.tone == .failed ? PageInk.bad : PageInk.line)
            Spacer(minLength: 0)
            Text(time ?? "").font(.page(12)).foregroundStyle(PageInk.line).lineLimit(1).frame(width: columns.step, alignment: .trailing)
            Color.clear.frame(width: columns.request + columns.chat, height: 1)
        }
        .frame(height: height)
        .help([k.name, k.under.map { "\(chip) of \($0)" } ?? chip, k.note].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([k.under.map { "\(chip) of \($0)" } ?? chip, k.name, k.doing, time].compactMap { $0 }.joined(separator: ", ")).accessibilityAddTraits(.isStaticText)
    }
}

/// The three times in words. One that is not known is a dash on the page and is said in words.
struct AgentsTimeWords {
    var step: String, request: String, chat: String
    private let spokenRequest: String, spokenStep: String
    init(_ row: AgentsRow, now: Double) {
        let t = row.times, unknown = "\u{2013}"
        let going = row.tone == .waiting || row.tone == .working
        step = going ? t.step.map { AgentsWords.length(now - $0) } ?? unknown : t.ended.map { AgentsWords.ago(now - $0) } ?? unknown
        request = (going ? t.request.map { now - $0 } : row.lastRequest).map(AgentsWords.length) ?? unknown
        chat = AgentsWords.length(now - t.chat)
        spokenStep = step == unknown ? "this step's time is not known" : going ? "this step \(step)" : "ended \(step)"
        spokenRequest = request == unknown ? "this request's time is not known" : going ? "this request \(request)" : "the last request took \(request)"
    }
    func spoken(_ row: AgentsRow) -> String { [row.name, row.place, row.doing, spokenStep, spokenRequest, "whole chat \(chat)"].joined(separator: ", ") }
}
