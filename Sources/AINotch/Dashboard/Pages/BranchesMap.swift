import DashCore
import NotchCore
import SwiftUI

/// The Branches map: the chat as the thick line, each agent as a branch from whoever started it, its steps as bars, the
/// names at the right. The clock stays at the top; more agents than fit scroll.
struct BranchMap: View {
    let model: BranchesModel
    let ask: (String) -> AgentsAsk?
    let actions: AgentsActions
    let canOpen: Bool
    /// How much of its left is out of the page while it stands aside: no words there.
    var cut = 0.0
    /// Told where the map stands: the words under it say what its lower edge hides.
    var sight = BranchSight()
    /// The room comes from above, never from the map itself: what it draws is as wide as it was told, so it could not shrink again.
    var body: some View { GeometryReader { g in BranchMapFace(model: model, size: g.size, ask: ask, actions: actions, canOpen: canOpen, cut: cut, sight: sight) } }
    static func words(_ a: BranchAgent) -> Double { Double(DKFit.width(a.name, .cardName) + 8 + DKFit.width(a.resultWords, .laneTime)) }
}

/// What VoiceOver says.
extension BranchMap {
    /// Its state and what it does, each once.
    static func spoken(_ state: BranchState) -> String {
        if state.kind == .stuck { return "Looks stuck, " + state.line.prefix(1).lowercased() + state.line.dropFirst() }
        return state.line.isEmpty ? state.word : state.line.hasPrefix(state.word) ? state.line : "\(state.word), \(state.line)"
    }
    /// A folded one, and those that went with it because their starter is folded itself: "Rules, Finished, 2 commits; its helper Reviewer, Finished, 1 fix".
    static func spoken(folded id: String, _ run: BranchRun, at t: Double) -> String {
        ([id] + helpers(id, run, at: t)).compactMap { h in run.agents[h].map { (h == id ? "" : "its helper ") + "\($0.name), \(spoken(run.state(of: h, at: t)))" } }.joined(separator: "; ")
    }
    static func helpers(_ id: String, _ run: BranchRun, at t: Double) -> [String] {
        run.on(at: t).filter { h in
            guard h != id, h != BranchRun.chat else { return false }
            var up = run.agents[h]?.parent
            while let p = up { if p == id { return true }; up = run.agents[p]?.parent }
            return false
        }
    }
}

/// The clock over the lines, and what a map of one chat and one of several share about its sides.
struct BranchClock: View {
    let scale: BranchLayout.Scale
    let end: String
    let width: Double
    var cut = 0.0, height = 36.0
    /// Its height over a map of this one: a low map needs the room itself.
    static func height(_ map: Double) -> Double { map < 340 ? 26 : 36 }
    static func left(_ small: Bool) -> Double { small ? 24 : 34 }
    static func names(_ width: Double, _ small: Bool) -> Double { small ? max(300, width * 0.31) : 392 }
    /// Right of the word at its end.
    static func beside(_ end: String, _ scale: BranchLayout.Scale) -> Double { scale.edge + max(22, Double(DKFit.width(end, .axisNow)) / 2 + 8) }
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(BranchDrawing.grid(scale), id: \.self) { t in
                let x = scale.x(t)
                if x > max(scale.left + 4, cut + 24), x < scale.edge - 56 { Text(BranchRun.clock(t)).font(.dk(.axis)).foregroundStyle(PageInk.quiet).fixedSize().position(x: x, y: height / 2 + 1) }
            }
            Text(end).font(.dk(.axisNow)).foregroundStyle(PageInk.strong).fixedSize().position(x: scale.edge, y: height / 2 + 1)
        }
        .frame(width: width, height: height, alignment: .topLeading).accessibilityHidden(true)
    }
}

private struct BranchMapFace: View {
    @ObservedObject var model: BranchesModel
    let size: CGSize
    /// Opens or answers what waits: nil when that agent asks nothing the page can act on.
    let ask: (String) -> AgentsAsk?
    let actions: AgentsActions
    let canOpen: Bool, cut: Double
    /// Where the map stands now. Not watched here: scrolling must not draw the map anew.
    let sight: BranchSight
    @StateObject private var ease = BranchEase()
    @State private var tip: BranchTip.Spot?
    @State private var answering: String?
    @State private var position = ScrollPosition()
    @FocusState private var focused: Bool
    @Environment(\.dkSmall) private var small
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var strip: Double { BranchClock.height(size.height) }
    private var room: Double { max(120, size.height - strip) }
    private var left: Double { BranchClock.left(small) }
    /// The names' room, right of "Now".
    private var names: Double { BranchClock.names(size.width, small) }

    var body: some View {
        let run = model.run ?? BranchRun([])
        let t = model.at, scale = BranchLayout.Scale(start: model.start, now: max(t, model.start + 60), left: left, edge: max(left + 200, size.width - names))
        let layout = BranchLayout(run, scale: scale, sides: model.sides, all: model.all, selected: model.selected, top: 34, bottom: 30, room: room, tightest: size.height < 340 && !model.all ? BranchLayout.tightestShort : BranchLayout.tightest, words: BranchMap.words)
        let rows = rows(layout, run, t), end = model.isLive && model.isGoing ? "Now" : BranchRun.clock(model.at)
        let draw = BranchDrawing(run: run, layout: layout, scale: scale, at: t, y: heights(layout, run), lit: lit(run, t), sides: model.sides, telling: Set(model.pills.filter { $0.said != nil }.map(\.agent)), cut: cut)
        VStack(spacing: 0) {
            BranchClock(scale: scale, end: end, width: size.width, cut: cut, height: strip)
                .overlay(alignment: .topLeading) { BranchBeyond(sight: sight, isAbove: true).padding(.leading, BranchClock.beside(end, scale)).padding(.top, strip / 2 - 9) }
            ScrollView {
                ZStack(alignment: .topLeading) {
                    BranchCanvas(draw: draw, part: .lines).equatable()
                        .contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { v in pick(draw.agent(at: v.location)) })
                        .onContinuousHover { phase in
                            let next = if case .active(let p) = phase { draw.tip(at: p) } else { BranchTip.Spot?.none }
                            if next != tip { tip = next }
                        }
                        .accessibilityHidden(true)
                    if !reduce { BranchHalos(heads: draw.halos).allowsHitTesting(false).accessibilityHidden(true) }
                    BranchCanvas(draw: draw, part: .marks).equatable().allowsHitTesting(false).accessibilityHidden(true)
                    ForEach(draw.shown, id: \.self) { id in if run.isLive(id, at: t) || id == BranchRun.chat { name(id, draw) } else { over(id, draw) } }
                    ForEach(layout.ticks) { tick($0, draw) }
                    ForEach(draw.answered) { answered($0, draw) }
                    ForEach(model.pills) { pill($0, draw) }
                    if let tip { BranchTip(words: tip.words, more: tip.more).modifier(BranchTipPlace(x: tip.x, y: tip.y, width: size.width)).allowsHitTesting(false).accessibilityHidden(true) }
                }
                .frame(width: size.width, height: layout.height, alignment: .topLeading)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: Double.self, of: { $0.contentOffset.y }) { sight.stand(at: $1) }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(layout.height > room + 1 ? .automatic : .hidden)
            // The names beside the lines go as a whole; here it is the lines alone.
            .modifier(BranchEdges(width: CGFloat(scale.edge + 24)))
        }
        .onChange(of: rows, initial: true) { sight.show(rows) }
        // It opens with whoever needs you and who looks stuck in view, and the chat where it fits with them. From then on it
        // moves only for something you did: a count, the words that say what is hidden, or an agent chosen elsewhere.
        .onAppear {
            sight.go = { y in withAnimation(reduce ? nil : .dashSmooth) { position.scrollTo(y: y) } }
            open(layout, rows)
        }
        .onChange(of: model.chat) { open(layout, rows) }
        // Chosen on the street or on the planks: the keys work here from then on, Escape too.
        .onChange(of: model.filter) { if model.filter != nil { focused = true }; if let kind = model.filter { bring(counted(kind, run, t), layout, run) } }
        .onChange(of: model.selected) { if let id = model.selected { focused = true; bring([id], layout, run) } }
        .onChange(of: layout.y, initial: true) { ease.go(layout.y, parent: { run.agents[$0]?.parent }, still: reduce) }
        .focusable().focused($focused).focusEffectDisabled()
        .modifier(KeyRing(isOn: focused, shape: RoundedRectangle(cornerRadius: 9, style: .continuous).inset(by: 1), width: 2))
        .onMoveCommand { move($0, draw) }
        .onExitCommand { model.selected = nil; model.filter = nil }
        .accessibilityElement(children: .contain).accessibilityLabel("Branches")
    }

    private func open(_ layout: BranchLayout, _ rows: BranchRows) {
        position.scrollTo(y: BranchLayout.opening(main: layout.y[BranchRun.chat] ?? 0, asking: rows.you, stuck: rows.stuck, lines: rows.all, height: layout.height, room: room))
    }
    private func rows(_ layout: BranchLayout, _ run: BranchRun, _ t: Double) -> BranchRows {
        var out = BranchRows(all: layout.y.values.sorted(), you: [], stuck: [], height: layout.height, room: room)
        for (id, y) in layout.y {
            switch run.state(of: id, at: t).kind { case .you: out.you.append(y); case .stuck: out.stuck.append(y); default: break }
        }
        out.you.sort(); out.stuck.sort()
        return out
    }

    private func heights(_ layout: BranchLayout, _ run: BranchRun) -> [String: Double] {
        guard !ease.y.isEmpty else { return layout.y }
        return Dictionary(uniqueKeysWithValues: layout.y.map { id, y in (id, ease.y[id] ?? run.agents[id]?.parent.flatMap { ease.y[$0] } ?? y) })
    }

    /// Who is drawn in full: the chosen agent with everyone above and below it, or those of the chosen count; nil: all.
    /// Whoever waits for you never fades.
    private func lit(_ run: BranchRun, _ t: Double) -> Set<String>? {
        let asking = Set(([BranchRun.chat] + run.on(at: t)).filter { run.state(of: $0, at: t).kind == .you })
        if let id = model.selected, run.isOn(id, at: t) { return run.family(of: id).union(asking) }
        guard let kind = model.filter else { return nil }
        return asking.union(counted(kind, run, t))
    }

    private func counted(_ kind: BranchState.Kind, _ run: BranchRun, _ t: Double) -> Set<String> {
        Set(run.on(at: t).filter { BranchRun.group(run.state(of: $0, at: t).kind) == kind })
    }

    /// A folded one is on the line of whoever started it.
    private func bring(_ ids: Set<String>, _ layout: BranchLayout, _ run: BranchRun) {
        let lines = ids.compactMap { id in layout.y[id] ?? layout.ticks.first { $0.agents.contains(id) }.flatMap { layout.y[$0.parent] } }
        guard let y = BranchLayout.bringing(lines, height: layout.height, room: room, from: sight.from) else { return }
        withAnimation(reduce ? nil : .dashSmooth) { position.scrollTo(y: y) }
    }

    private func pick(_ id: String?) {
        guard let id else { return }
        withAnimation(reduce ? nil : .dashSmooth) { model.selected = model.selected == id ? nil : id }
    }

    /// Up and down go along the lines, left and right through the agents in the order they began, the folded ones too.
    private func move(_ d: MoveCommandDirection, _ draw: BranchDrawing) {
        let ids = d == .up || d == .down ? draw.shown.sorted { (draw.y[$0] ?? 0) < (draw.y[$1] ?? 0) } : [BranchRun.chat] + draw.run.on(at: draw.at)
        guard !ids.isEmpty else { return }
        let step = d == .up || d == .left ? -1 : 1
        let next = ids.firstIndex { $0 == model.selected }.map { min(ids.count - 1, max(0, $0 + step)) } ?? ids.firstIndex(of: BranchRun.chat) ?? 0
        if ids[next] != model.selected { pick(ids[next]) }
    }

    // MARK: Parts

    /// An agent at work, or the chat: its name, how long, and what it does.
    @ViewBuilder private func name(_ id: String, _ draw: BranchDrawing) -> some View {
        if let a = draw.run.agents[id], let y = draw.y[id] {
            let state = draw.run.state(of: id, at: draw.at), time = id == BranchRun.chat ? nil : BranchRun.length(draw.at - a.from)
            let button = button(id, state), side = small ? 12.0 : 18, wide = button.map { Self.wide($0.words) } ?? 0
            // In the past there is nothing to press: when it was answered stands there.
            let later = model.isLive ? nil : a.asks.last { $0.isOpen(at: draw.at) }.map { $0.to.map { "Answered \(BranchRun.clock($0))" } ?? "Still waiting" }
            let width = names - 30 - side - (button != nil ? wide + (small ? 4 : 10) : later != nil ? 94 : 0)
            // Its cost, where there is room for all of it: it goes first, never the name.
            let money = draw.run.money(of: id, at: draw.at).words, cost = a.isPartial ? nil : money ?? (small ? nil : "no cost yet")
            let hasCost = cost.map { Double(DKFit.width($0, .rowSub)) + 8 <= width - Double(DKFit.width(a.name, .heading)) - (time.map { Double(DKFit.width($0, .rowSub)) + 8 } ?? 0) } ?? false
            Button { pick(id) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 8) {
                        AgentsText(a.name, width - (time.map { Double(DKFit.width($0, .rowSub)) + 8 } ?? 0), .heading, .semibold).foregroundStyle(PageInk.strong).fixedSize()
                        if let time { Text(time).font(.dk(.rowSub)).foregroundStyle(PageInk.quiet).fixedSize() }
                        if let cost, hasCost { Text(cost).font(.dk(.rowSub)).foregroundStyle(PageInk.quiet).fixedSize() }
                    }
                    // Where all of it has no room, its first part whole says more than two cut ones.
                    let isHot = state.kind == .you || state.kind == .stuck
                    AgentsText(state.kind == .stuck && DKFit.width(state.line, 12, .medium) > width ? String(state.line.prefix { $0 != "," }) : state.line, width, .rowSub, isHot ? .medium : .regular).fontWeight(isHot ? .medium : .regular)
                        .foregroundStyle(BranchInk.words(state.kind == .you || state.kind == .stuck ? state.kind : .waiting))
                }
                .frame(width: width, height: 40, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("\(a.name)\n\(state.line)")
            .accessibilityLabel([a.name, BranchMap.spoken(state), later, time.map { "started \($0) ago" }, a.isPartial ? nil : money.map { "cost \($0)" } ?? "no cost yet"].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(model.selected == id ? .isSelected : [])
            .opacity(draw.dim(id)).modifier(BranchRowFade()).position(x: draw.scale.edge + 30 + width / 2, y: y)
            if let button {
                // Its card opens under the row: who asks stays in view.
                Button(button.words, action: button.act).buttonStyle(.page(main: button.words == "Answer", 26))
                    .accessibilityLabel("\(button.words): \(a.name)")
                    .popover(isPresented: Binding(get: { answering == id }, set: { if !$0 { answering = nil } }), arrowEdge: .bottom) { BranchAnswer(ask: ask(id), now: model.now, actions: actions) }
                    .opacity(draw.dim(id)).modifier(BranchRowFade()).position(x: size.width - side - wide / 2, y: y)
            } else if let later {
                Text(later).font(.dk(.laneTime)).foregroundStyle(PageInk.quiet).fixedSize().accessibilityHidden(true)
                    .opacity(draw.dim(id)).modifier(BranchRowFade()).position(x: size.width - side - Double(DKFit.width(later, .laneTime)) / 2, y: y)
            }
        }
    }

    /// A row's button takes no more room than its words need.
    private static func wide(_ words: String) -> Double { Double(DKFit.width(words, 12.5, .semibold)) + 22 }

    /// Nothing to press while the past is shown.
    private func button(_ id: String, _ state: BranchState) -> (words: String, act: () -> Void)? {
        guard model.isLive else { return nil }
        switch state.kind {
        case .you:
            if ask(id)?.pending != nil { return ("Answer", { answering = id }) }
            return canOpen ? ("Open chat", { if let chat = model.chat { actions.open(chat) } }) : nil
        case .stuck: return ("See why", { if model.selected != id { pick(id) } })
        default: return nil
        }
    }

    /// One that is over, on a line of its own: its name and what it brought back, along the line.
    @ViewBuilder private func over(_ id: String, _ draw: BranchDrawing) -> some View {
        if let a = draw.run.agents[id], let y = draw.y[id], let place = draw.layout.labels[id], draw.scale.x(a.to ?? 0) + 40 > draw.scale.left {
            // A helper's line that goes through the words leaves only the name.
            let isCrossed = draw.run.kids(of: id, at: draw.at).contains { kid in draw.layout.y[kid].map { ($0 < draw.layout.y[id] ?? 0) == draw.isUp(id) } ?? false && draw.path(kid).from < place.x + place.width - 6 }
            let room = isCrossed ? 0 : place.width - Double(DKFit.width(a.name, .cardName)) - 8
            Button { pick(id) } label: {
                HStack(spacing: 8) {
                    Text(AgentsText.fit(a.name, place.width, DKType.cardName.size, .medium)).font(.dk(.cardName)).foregroundStyle(PageInk.strong).lineLimit(1).layoutPriority(1)
                    // All of it, or room for a word or two at least; else the name alone.
                    if room > 62 || !isCrossed && room >= Double(DKFit.width(a.resultWords, .laneTime)) { Text(a.resultWords).font(.dk(.laneTime)).foregroundStyle(a.outcome == .failed ? PageInk.bad : PageInk.quiet).lineLimit(1).truncationMode(.tail) }
                }
                // Lines that pass behind the words do not cross them out.
                .background(BranchInk.ground.opacity(0.78), in: .rect(cornerRadius: 5, style: .continuous).inset(by: -2))
                .frame(width: place.width, height: 18, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("\(a.name)\n\(a.resultWords)")
            .accessibilityLabel("\(a.name), \(BranchMap.spoken(draw.run.state(of: id, at: draw.at)))")
            .accessibilityAddTraits(model.selected == id ? .isSelected : [])
            .opacity(draw.dim(id)).modifier(BranchRowFade(half: 9)).position(x: place.x + place.width / 2, y: draw.isUp(id) ? y - 27 : y + 14)
        }
    }

    /// Finished ones, folded onto the line they came from: one is a button, several are a list to choose from.
    @ViewBuilder private func tick(_ tick: BranchLayout.Tick, _ draw: BranchDrawing) -> some View {
        if let y = draw.y[tick.parent] {
            let agents = tick.agents.compactMap { draw.run.agents[$0] }
            let words = agents.count == 1 ? "\(agents[0].name): \(agents[0].resultWords)" : "\(agents.count) finished: \(agents.map(\.name).joined(separator: ", "))"
            Group {
                if agents.count == 1 { Button { pick(agents[0].id) } label: { Color.clear.contentShape(Circle()) }.buttonStyle(.plain) }
                else {
                    Menu { ForEach(agents) { a in Button("\(a.name): \(a.resultWords)") { pick(a.id) } } } label: { Color.clear.contentShape(Circle()) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                }
            }
            .frame(width: 24, height: 24)
            .onHover { on in tip = on ? BranchTip.Spot(words: words, x: tick.x, y: y - 14) : nil }
            .accessibilityLabel((agents.count > 1 ? "\(agents.count) agents. " : "") + agents.map { BranchMap.spoken(folded: $0.id, draw.run, at: draw.at) }.joined(separator: ". "))
            .accessibilityActions { ForEach(agents.flatMap { BranchMap.helpers($0.id, draw.run, at: draw.at) }, id: \.self) { h in Button(draw.run.agents[h]?.name ?? "") { pick(h) } } }
            .position(x: tick.x, y: y)
        }
    }

    /// A question you answered: what it was, and what you said.
    @ViewBuilder private func answered(_ mark: BranchDrawing.Answered, _ draw: BranchDrawing) -> some View {
        if let a = draw.run.agents[mark.agent], let y = draw.y[mark.agent] {
            let spot = BranchTip.Spot(words: "\(BranchRun.clock(mark.ask.from))  \(a.name): \(mark.ask.text)", more: mark.ask.said, x: mark.x, y: y - 14)
            Button { pick(mark.agent) } label: { Color.clear.contentShape(Circle()) }.buttonStyle(.plain)
                .frame(width: 24, height: 24)
                .onHover { tip = $0 ? spot : nil }
                .onAppear { if BranchTip.pointed == mark.agent { tip = spot } }
                .accessibilityLabel("\(a.name) asked at \(BranchRun.clock(mark.ask.from)): \(mark.ask.text) \(mark.ask.said)")
                .position(x: mark.x, y: y)
        }
    }

    @ViewBuilder private func pill(_ p: BranchPill, _ draw: BranchDrawing) -> some View {
        if let time = p.said, let y = draw.y[p.agent] {
            BranchPillView(pill: p, from: y, to: y, right: min(draw.scale.edge - 34, draw.scale.x(time) - 12), still: true)
        } else if let a = draw.run.agents[p.agent], let parent = draw.y[a.parent ?? BranchRun.chat] {
            let own = draw.y[p.agent] ?? parent
            BranchPillView(pill: p, from: p.isBack ? own : parent, to: p.isBack ? parent : own, right: draw.scale.edge - 34, still: reduce)
        }
    }
}

/// The existing approval card over the map: the only way this page answers anything.
struct BranchAnswer: View {
    let ask: AgentsAsk?
    let now: Double
    let actions: AgentsActions
    var body: some View {
        Group {
            if let ask { AgentsAskCard(asks: [ask], now: now, actions: actions) }
            else { Text("This was answered.").font(.dk(.body)).foregroundStyle(PageInk.line) }
        }
        .environment(\.dkSmall, true).frame(width: 600).padding(12).background(DK.popover)
    }
}

/// "X starts" goes out along a branch, its result comes back, once.
private struct BranchPillView: View {
    let pill: BranchPill
    let from: Double, to: Double, right: Double
    let still: Bool
    var body: some View {
        let words = pill.words.count > 44 ? pill.words.prefix(43).trimmingCharacters(in: .whitespaces) + "\u{2026}" : pill.words
        let width = Double(DKFit.width(words, 12, .medium)) + 24
        BranchPillFace(words: words, isBack: pill.isBack, way: still ? 0 : from - to)
            .frame(width: width, height: 26).position(x: right - width / 2, y: to)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The pill, painted once. The window server moves it: words that SwiftUI moves are painted anew for every frame, and
/// each time the page waits for them.
struct BranchPillFace: NSViewRepresentable {
    let words: String, isBack: Bool
    /// How far from its place it starts, down is more; 0: it stays there.
    let way: Double

    func makeNSView(context: Context) -> Face { Face(words, isBack: isBack, way: way) }
    func updateNSView(_ view: Face, context: Context) { view.show(words, isBack: isBack) }

    final class Face: NSView {
        static let key = "way"
        private var words: String, isBack: Bool
        let way: Double
        private var hasGone = false
        /// The pill itself: SwiftUI places the view, the way is this layer's own.
        let pill = Pill()

        init(_ words: String, isBack: Bool, way: Double) {
            self.words = words; self.isBack = isBack; self.way = way
            super.init(frame: .zero)
            wantsLayer = true; layer?.masksToBounds = false
            addSubview(pill); pill.tell(words, isBack: isBack)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            if pill.frame != bounds { pill.frame = bounds }
            // Once, and only when it stands in its place.
            guard window != nil, bounds.height > 0, !hasGone else { return }
            hasGone = true
            if way != 0, let layer = pill.layer { layer.add(Self.going(way, isFlipped: layer.superlayer?.contentsAreFlipped() ?? true), forKey: Self.key) }
        }

        func show(_ words: String, isBack: Bool) {
            guard words != self.words || isBack != self.isBack else { return }
            self.words = words; self.isBack = isBack; pill.tell(words, isBack: isBack)
        }

        /// From where it starts to its place, which it holds by itself afterwards.
        static func going(_ way: Double, isFlipped: Bool) -> CABasicAnimation {
            let go = CABasicAnimation(keyPath: "transform.translation.y")
            go.fromValue = isFlipped ? way : -way; go.toValue = 0; go.duration = BranchesModel.pillTime - 0.1
            go.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // Its place moves with the time line's steps, so it takes as many.
            go.preferredFrameRateRange = DashPulse.rate
            return go
        }
    }

    final class Pill: NSView {
        private var words = "", isBack = false
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layerContentsRedrawPolicy = .onSetNeedsDisplay }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        func tell(_ words: String, isBack: Bool) { self.words = words; self.isBack = isBack; needsDisplay = true }
        override func setFrameSize(_ size: NSSize) { let old = frame.size; super.setFrameSize(size); if size != old { needsDisplay = true } }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
        override func draw(_ dirty: NSRect) {
            (isBack ? BranchInk.doneNS : BranchInk.workNS).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
            let text = NSAttributedString(string: words, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: BranchInk.onMarkNS]), size = text.size()
            text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
        }
    }
}

/// The drawing of the lines, made anew only when what it shows changed: not when the pointer finds a word, or the page
/// around it is laid out again.
struct BranchCanvas: View, Equatable {
    enum Part { case lines, marks, all }
    let draw: BranchDrawing
    let part: Part
    nonisolated static func == (a: Self, b: Self) -> Bool { a.part == b.part && a.draw == b.draw }
    var body: some View {
        Canvas { c, size in
            if part != .marks { draw.lines(&c, size) }
            if part != .lines { draw.marks(&c, size) }
        }
    }
}

/// Where the map goes on past its edge, what is there fades instead of being cut. On its own: scrolling draws only this.
struct BranchEdges: ViewModifier {
    /// Nil: all of it. What stands right of it fades by itself.
    var width: CGFloat?
    private struct More: Equatable { var above = false, below = false }
    @State private var more = More()
    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: More.self, of: { More(above: $0.contentOffset.y > 2, below: $0.contentOffset.y + $0.containerSize.height < $0.contentSize.height - 2) }) { more = $1 }
            .overlay(alignment: .topLeading) { if more.above { edge(.top, .bottom).frame(width: width, height: 22) } }
            .overlay(alignment: .bottomLeading) { if more.below { edge(.bottom, .top).frame(width: width, height: 22) } }
    }
    private func edge(_ from: UnitPoint, _ to: UnitPoint) -> some View {
        LinearGradient(stops: [.init(color: BranchInk.ground, location: 0.35), .init(color: BranchInk.ground.opacity(0), location: 1)], startPoint: from, endPoint: to).padding(.horizontal, 1).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A row an edge of the map would cut goes as a whole: its name, its state and its button together, whatever their heights.
struct BranchRowFade: ViewModifier {
    var half = BranchRows.half
    var isOn = true
    func body(content: Content) -> some View {
        content.visualEffect { [half, isOn] view, g in
            guard isOn else { return view.opacity(1) }
            let seen = g.bounds(of: .scrollView(axis: .vertical))
            return view.opacity(seen.map { BranchRows.shown(g.size.height / 2, half: half, from: $0.minY, room: $0.height) } ?? 1)
        }
    }
}

/// Where the map stands and what its edges hide. Only the words that say so watch it, so scrolling draws nothing else anew.
@MainActor final class BranchSight: ObservableObject {
    @Published private(set) var above: BranchRows.Beyond?
    @Published private(set) var below: BranchRows.Beyond?
    private(set) var from = 0.0
    /// Moves the map.
    var go: ((Double) -> Void)?
    private var rows = BranchRows(all: [], you: [], stuck: [], height: 0, room: 0)

    func show(_ rows: BranchRows) { self.rows = rows; tell() }
    func stand(at y: Double) { from = y; tell() }
    func follow(_ b: BranchRows.Beyond) { go?(rows.way(to: b, from: from)) }
    private func tell() {
        let up = rows.beyond(isAbove: true, from: from), down = rows.beyond(isAbove: false, from: from)
        if up != above { above = up }
        if down != below { below = down }
    }
}

/// "3 more below", "1 stuck above": what an edge of the map hides, and the way there. Only the number where that is too long.
struct BranchBeyond: View {
    @ObservedObject var sight: BranchSight
    let isAbove: Bool
    @State private var over = false
    var body: some View {
        if let b = isAbove ? sight.above : sight.below { ViewThatFits(in: .horizontal) { chip(b, b.words); chip(b, "\(b.count)") } }
    }
    private func chip(_ b: BranchRows.Beyond, _ words: String) -> some View {
        Button { sight.follow(b) } label: {
            HStack(spacing: 5) {
                Text(words).font(.dk(.laneTime)).fontWeight(.medium)
                Image(systemName: isAbove ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .semibold)).accessibilityHidden(true)
            }
            .foregroundStyle(over ? PageInk.strong : b.sort == .you ? PageInk.need : b.sort == .stuck ? PageInk.bad : PageInk.line).fixedSize()
            .padding(.horizontal, 9).frame(height: 20).background(PageInk.chip, in: .rect(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.help(b.words).accessibilityLabel(b.words).accessibilityHint("Goes there")
    }
}

struct BranchTip: View {
    struct Spot: Equatable { var words: String, more: String? = nil, x: Double, y: Double }
    /// `--tip <agent>` of a dev picture: the pointer rests on this agent's answered question.
    static var pointed: String?
    let words: String
    var more: String?
    var body: some View { DashTag(title: words, line: more ?? "", most: 2, widest: 360) }
}

/// Over the point, or under it near the top, and never past the map's sides.
struct BranchTipPlace: ViewModifier {
    let x: Double, y: Double, width: Double
    func body(content: Content) -> some View {
        content.fixedSize().visualEffect { [x, y, width] view, g in
            view.offset(x: min(max(8, x - g.size.width / 2), width - g.size.width - 8), y: y - g.size.height - 8 < 0 ? y + 24 : y - g.size.height - 8)
        }
    }
}

// MARK: - Drawing

/// Everything the two canvases draw, worked out once per change.
struct BranchDrawing: Equatable {
    let run: BranchRun
    let layout: BranchLayout
    let scale: BranchLayout.Scale
    let at: Double
    let y: [String: Double]
    /// Nil: everyone is.
    let lit: Set<String>?
    let sides: BranchLayout.Sides
    /// Those whose answer flies by now: it says what the words over the wait would.
    let telling: Set<String>
    let look: Look

    /// How big everything on the lines is: a chat that has the map for itself, or a lane among others.
    struct Look: Equatable {
        /// Line widths, bar heights and bar widths, as parts of the full size.
        var line = 1.0, bars = 1.0, barWidth = 1.0
        var barGap = 3.0, start = 10.0, head = 12.0, halo = 3.0, tick = 6.0, ring = 7.0, curve = 46.0, dash = 10.0
        /// The words over an answered wait.
        var hasWords = true
        /// The clock's lines and "Now".
        var hasGrid = true
        /// What the chat's own mark says when it stands for everyone on its lane.
        var worst: BranchState.Kind?

        static let folded = Look(line: 0.625, bars: 0.47, barWidth: 0.67, barGap: 2.5, start: 6, head: 8.5, halo: 2.5, tick: 4.5, ring: 5.5, curve: 30, dash: 8, hasWords: false, hasGrid: false)
        /// Many lines in a low lane: everything gives way together.
        static func lane(_ pitch: BranchLayout.Pitch) -> Look {
            let head = pitch.isWide ? 9.5 : min(7.5, max(2.2, pitch.step / 2 - 0.9))
            return Look(line: (pitch.isWide ? 0.8 : 0.62) * min(1, max(0.5, pitch.step / 11)), bars: max(0.1, min(pitch.isWide ? 0.72 : 0.55, (pitch.step - 6) / 19)), barWidth: pitch.isWide ? 0.85 : 0.7, barGap: pitch.step < 12 ? 1 : 2, start: 7, head: head,
                        halo: pitch.isWide ? 3 : min(3, max(0.8, pitch.step - 2 * head - 0.6)), tick: pitch.isWide ? 5.5 : min(4.5, max(2.2, pitch.step / 2)), ring: min(5.5, max(3, pitch.step / 2)), curve: pitch.isWide ? 40 : 30, dash: 8, hasWords: false, hasGrid: false)
        }
    }

    /// The lines from the back to the front: those over, those at work, the chat.
    let shown: [String]
    let cut: Double

    init(run: BranchRun, layout: BranchLayout, scale: BranchLayout.Scale, at: Double, y: [String: Double], lit: Set<String>?, sides: BranchLayout.Sides, telling: Set<String> = [], look: Look = Look(), cut: Double = 0) {
        self.look = look; self.cut = cut; self.telling = telling; self.run = run; self.layout = layout; self.scale = scale; self.at = at; self.y = y; self.lit = lit; self.sides = sides
        func rank(_ id: String) -> Int { id == BranchRun.chat ? 2 : run.isLive(id, at: at) ? 1 : 0 }
        shown = layout.y.keys.sorted { (rank($0), run.agents[$0]?.from ?? 0, $0) < (rank($1), run.agents[$1]?.from ?? 0, $1) }
    }

    func dim(_ id: String) -> Double { lit?.contains(id) ?? true ? 1 : 0.17 }

    func isUp(_ id: String) -> Bool {
        var top = id
        while let p = run.agents[top]?.parent, p != BranchRun.chat { top = p }
        return sides.up[top] ?? true
    }

    /// Whose line it leaves.
    func parent(_ id: String) -> String? { layout.hang[id] ?? run.agents[id]?.parent }

    static func grid(_ scale: BranchLayout.Scale) -> [Double] {
        let step = BranchLayout.gridStep(scale) * 60, zone = Double(TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: scale.now)))
        let first = ((scale.start + zone) / step).rounded(.up) * step - zone
        return Array(stride(from: first, through: scale.now, by: step))
    }

    /// A line's own part: where it leaves its parent, runs flat, and, once over, is back.
    struct Reach { var from: Double, flat: Double, end: Double, back: Double }
    func path(_ id: String) -> Reach {
        guard let a = run.agents[id] else { return .init(from: 0, flat: 0, end: 0, back: 0) }
        var from = scale.x(a.from)
        // One begun right after its starter leaves where that line is flat, not beside its curve.
        if let p = parent(id), p != BranchRun.chat { from = max(from, min(path(p).flat, scale.edge - 24)) }
        if run.isLive(id, at: at) { let flat = min(from + look.curve, scale.edge); return .init(from: from, flat: flat, end: scale.edge, back: scale.edge) }
        let back = min(max(scale.x(a.to ?? at), from + 30) + 36, scale.edge - 22), end = max(back - 36, from + (back - from) * 0.5)
        return .init(from: from, flat: min(from + 46, end), end: end, back: back)
    }

    static func color(_ kind: BranchState.Kind) -> Color {
        switch kind {
        case .you: BranchInk.you
        case .stuck: BranchInk.stuck
        case .working, .waiting: BranchInk.work
        case .done: BranchInk.over
        }
    }

    /// Where the solid part of a line at work ends; its rest is dotted, because it took no step.
    func solid(_ id: String, _ state: BranchState) -> Double {
        guard id != BranchRun.chat else { return scale.edge }
        // A wait that is long enough to see is dotted by itself.
        if state.kind == .you || state.kind == .working && run.running(id, at: at) != nil { return scale.edge }
        let last = run.lastSign(of: id, at: at)
        guard at - last > 90 else { return scale.edge }
        return min(scale.edge, scale.x(last) + 10)
    }

    // MARK: Waits for you

    /// The stretch of a line where it stood still for you; one of under 22 points is only its mark.
    struct Gap { var from: Double, to: Double, isOpen: Bool, ask: BranchAgent.Ask }
    func gaps(_ id: String) -> [Gap] {
        guard let a = run.agents[id], !a.asks.isEmpty else { return [] }
        let p = path(id), first = id == BranchRun.chat ? max(scale.left, scale.x(a.from)) : p.flat, end = id == BranchRun.chat || run.isLive(id, at: at) ? scale.edge : p.end
        var out: [Gap] = []
        for ask in a.asks where ask.from <= at {
            let isOpen = ask.isOpen(at: at), from = max(first, scale.x(ask.from) + 3, out.last?.to ?? 0), to = isOpen ? scale.edge : min(end, scale.x(ask.to ?? at))
            if to - from >= 22, to > scale.left { out.append(Gap(from: from, to: to, isOpen: isOpen, ask: ask)) }
        }
        return out
    }

    struct Answered: Identifiable { var agent: String, x: Double, ask: BranchAgent.Ask; var id: String { "\(agent)-\(ask.from)" } }
    /// Every answered question's mark that is on the map.
    var answered: [Answered] {
        shown.flatMap { id -> [Answered] in
            let isLive = run.isLive(id, at: at) || id == BranchRun.chat, end = isLive ? scale.edge : path(id).end
            return run.answered(id, at: at).compactMap { ask in let x = min(end, scale.x(ask.to ?? at)); return x > scale.left ? Answered(agent: id, x: x, ask: ask) : nil }
        }
    }

    /// Where the words over an answered wait stand: nil where they have no room. No step was taken there, but a helper's
    /// line may leave through it.
    func words(over gap: Gap, of id: String) -> (words: String, x: Double)? {
        guard !gap.isOpen, let y = y[id] else { return nil }
        let words = gap.ask.brief, w = Double(DKFit.width(words, 12, .medium)), middle = (scale.x(gap.ask.from) + gap.to) / 2, p = path(id)
        var low = max(scale.left, cut, id == BranchRun.chat ? 0 : p.flat), high = scale.edge - 20
        func clear(_ from: Double, _ to: Double) { if (from + to) / 2 <= middle { low = max(low, to) } else { high = min(high, from) } }
        for step in run.steps(of: id, at: at) where step.sort != .other {
            let x = scale.x(step.at)
            if step.at <= gap.ask.from + 2 { low = max(low, x) } else { high = min(high, x); break }
        }
        for kid in run.kids(of: id, at: at) {
            guard let there = self.y[kid], there < y else { continue }
            let k = path(kid)
            clear(k.from, k.from + (k.flat - k.from) * 0.6)
            if !run.isLive(kid, at: at) { clear(k.back - (k.back - k.end) * 0.6, k.back + 11) }
        }
        for other in run.agents[id]?.asks ?? [] where other.from > gap.ask.from { high = min(high, scale.x(other.from)) }
        guard high - low > w + 12 else { return nil }
        return (words, min(high - 6 - w / 2, max(low + 6 + w / 2, middle)))
    }

    /// A ring with what you said: a tick, a cross, or a dot when that is not known.
    static func ring(_ g: inout GraphicsContext, _ p: CGPoint, _ r: Double, _ mark: BranchAgent.Ask.Mark) {
        let k = r / 7
        g.fill(circle(p, r + 1.5), with: .color(BranchInk.ground))
        g.stroke(circle(p, r - 0.9), with: .color(BranchInk.you), lineWidth: 1.8)
        var path = Path()
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: p.x + x * k, y: p.y + y * k) }
        switch mark {
        case .tick: path.move(to: at(-2.6, 0.2)); path.addLine(to: at(-0.7, 2.1)); path.addLine(to: at(2.7, -1.9))
        case .cross: path.move(to: at(-2, -2)); path.addLine(to: at(2, 2)); path.move(to: at(2, -2)); path.addLine(to: at(-2, 2))
        case .dot: g.fill(circle(p, 1.7 * k), with: .color(BranchInk.you)); return
        }
        g.stroke(path, with: .color(BranchInk.you), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
    }

    // MARK: The lines and their bars

    static func grid(_ c: inout GraphicsContext, _ size: CGSize, _ scale: BranchLayout.Scale) {
        for t in grid(scale) where scale.x(t) < scale.edge - 4 {
            c.fill(Path(CGRect(x: scale.x(t) - 0.5, y: 0, width: 1, height: size.height - 4)), with: .color(PageInk.track))
        }
        c.fill(Path(CGRect(x: scale.edge - 0.75, y: 0, width: 1.5, height: size.height - 4)), with: .color(BranchInk.over))
    }

    func lines(_ c: inout GraphicsContext, _ size: CGSize) {
        if look.hasGrid { Self.grid(&c, size, scale) }
        var inside = c
        inside.clip(to: Path(CGRect(x: scale.left - 14, y: 0, width: scale.edge - scale.left + 40, height: size.height)))
        for id in shown {
            guard let a = run.agents[id], let y = y[id] else { continue }
            let isChat = id == BranchRun.chat, isLive = run.isLive(id, at: at) || isChat, state = run.state(of: id, at: at)
            var g = inside
            g.opacity = dim(id)
            let color = isChat ? BranchInk.chat : isLive ? Self.color(state.kind) : BranchInk.over, width = (isChat ? 8.0 : isLive ? 5 : 4) * look.line
            var line = Path(), barsFrom = scale.left, barsTo = scale.edge - look.head - look.halo - 2
            func dots(_ from: Double, _ to: Double, _ color: Color) {
                guard to > from else { return }
                var rest = Path()
                rest.move(to: CGPoint(x: from, y: y)); rest.addLine(to: CGPoint(x: to, y: y))
                g.stroke(rest, with: .color(color), style: StrokeStyle(lineWidth: 4 * look.line, lineCap: .round, dash: [0.1, look.dash]))
            }
            let gaps = gaps(id)
            /// The line goes to each wait and on from its end; says where it is then, nil when it still waits.
            func over(_ from: Double) -> Double? {
                var x = from
                for gap in gaps {
                    line.addLine(to: CGPoint(x: max(x, gap.from), y: y))
                    if gap.isOpen { return nil }
                    line.move(to: CGPoint(x: gap.to, y: y)); x = gap.to
                }
                return x
            }
            if isChat {
                let from = max(scale.left, scale.x(a.from))
                line.move(to: CGPoint(x: from, y: y))
                if over(from) != nil { line.addLine(to: CGPoint(x: scale.edge, y: y)) }
                if scale.x(a.from) >= scale.left - 1 { barsFrom = from + look.start + 3; g.fill(Self.circle(CGPoint(x: from, y: y), look.start), with: .color(color)) }
            } else {
                let p = path(id), up = self.y[parent(id) ?? BranchRun.chat] ?? y
                let mid = (p.from + p.flat) / 2
                line.move(to: CGPoint(x: p.from, y: up))
                line.addCurve(to: CGPoint(x: p.flat, y: y), control1: CGPoint(x: mid, y: up), control2: CGPoint(x: mid, y: y))
                if let x = over(p.flat) {
                    let end = isLive ? max(x, solid(id, state)) : p.end
                    line.addLine(to: CGPoint(x: end, y: y))
                    if isLive, end < scale.edge - 20 { dots(end + 10, scale.edge - 16, color) }
                }
                if !isLive { let m = (p.end + p.back) / 2; line.addCurve(to: CGPoint(x: p.back, y: up), control1: CGPoint(x: m, y: y), control2: CGPoint(x: m, y: up)) }
                barsFrom = max(scale.left - 2, p.flat + 2)
                // The line of one that ended just now turns back before the edge: its last bars stay on it.
                if !isLive { barsTo = p.end - 2 }
            }
            g.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            for gap in gaps { dots(gap.from + 9, gap.to - (gap.isOpen ? 15 : 9), BranchInk.you) }
            // One path for each kind of step: a line can have hundreds of bars.
            var bars: [AgentStepSort: Path] = [:]
            let tall = (isLive ? 1 : 0.75) * look.bars, wide = 3 * look.barWidth
            let reach = width / 2 + look.barGap + 19 * tall
            for bar in clear(BranchLayout.bars(run.steps(of: id, at: at), scale: scale, from: barsFrom), within: barsFrom, barsTo, past: taken(on: id, y, reach: reach), wide: wide) {
                let h = (bar.sort == .read ? 7 : bar.sort == .edit ? 13 : 19) * tall
                bars[bar.sort, default: Path()].addRoundedRect(in: CGRect(x: bar.x - wide / 2, y: y - width / 2 - look.barGap - h, width: wide, height: h), cornerSize: CGSize(width: min(wide, h) / 2, height: min(wide, h) / 2))
            }
            g.opacity = dim(id) * (isLive ? 1 : 0.5)
            for (sort, path) in bars { g.fill(path, with: .color(Self.color(sort))) }
        }
    }

    /// Where a line has no room for bars over it: the marks on it, and the curves that go up from it.
    private func taken(on id: String, _ y: Double, reach: Double) -> [ClosedRange<Double>] {
        func around(_ x: Double, _ r: Double) -> ClosedRange<Double> { (x - r)...(x + r) }
        var out = layout.ticks.filter { $0.parent == id }.map { around($0.x, $0.agents.count == 1 ? look.tick : look.tick + 2) }
        out += answered.filter { $0.agent == id }.map { around($0.x, look.ring + 1.5) }
        for other in shown where other != id && other != BranchRun.chat && parent(other) == id {
            guard let there = self.y[other], there < y - 1 else { continue }
            // The part of a curve that is still as low as the highest bar, and half the curve's own thickness beside it.
            let p = path(other), part = min(1, 0.36 + 0.3 * reach / (y - there))
            out.append((p.from - 3)...max(p.from, p.from + (p.flat - p.from) * part + 2))
            if !run.isLive(other, at: at) { out.append(min(p.back - (p.back - p.end) * part - 2, p.back)...(p.back + 13)) }
        }
        return out.sorted { $0.lowerBound < $1.lowerBound }
    }
    /// The bars beside what is in their way: each goes to the nearer free side, and two never come to stand in one place.
    private func clear(_ bars: [(x: Double, sort: AgentStepSort)], within start: Double, _ end: Double, past taken: [ClosedRange<Double>], wide: Double) -> [(x: Double, sort: AgentStepSort)] {
        var out: [(x: Double, sort: AgentStepSort)] = []
        for bar in bars {
            var x = min(bar.x, end)
            for t in taken where x > t.lowerBound - wide / 2 && x < t.upperBound + wide / 2 {
                x = x - t.lowerBound < t.upperBound - x && t.lowerBound - wide > (out.last?.x ?? -.infinity) + wide ? t.lowerBound - wide / 2 : t.upperBound + wide / 2
            }
            if x >= start, x <= end, x - (out.last?.x ?? -.infinity) >= wide + 1 { out.append((x, bar.sort)) }
        }
        return out
    }

    static func color(_ sort: AgentStepSort) -> Color { sort == .read ? BranchInk.read : sort == .edit ? BranchInk.edit : BranchInk.run }

    // MARK: The marks

    func marks(_ c: inout GraphicsContext, _ size: CGSize) {
        for tick in layout.ticks {
            guard let y = y[tick.parent] else { continue }
            let agents = tick.agents.compactMap { run.agents[$0] }
            var g = c; g.opacity = tick.agents.map(dim).max() ?? 1
            badge(&g, at: CGPoint(x: tick.x, y: y), r: agents.count == 1 ? look.tick : look.tick + 2, agents, count: agents.count == 1 ? nil : agents.count)
        }
        answers(&c)
        for id in shown {
            guard let a = run.agents[id], let y = y[id] else { continue }
            var g = c; g.opacity = dim(id)
            for gap in gaps(id) {
                guard look.hasWords, !(telling.contains(id) && gap.ask == run.answered(id, at: at).last), let words = words(over: gap, of: id) else { continue }
                // The clock's lines stop behind the words.
                let wide = Double(DKFit.width(words.words, 12, .medium)) + 8
                c.fill(Path(CGRect(x: words.x - wide / 2, y: y - 23, width: wide, height: 16)), with: .color(BranchInk.ground))
                g.draw(Text(words.words).font(.system(size: 12, weight: .medium)).foregroundStyle(PageInk.line), at: CGPoint(x: words.x, y: y - 11), anchor: UnitPoint(x: 0.5, y: 0.8))
            }
            if id != BranchRun.chat, !run.isLive(id, at: at) {
                let p = path(id)
                if let up = self.y[a.parent ?? BranchRun.chat], p.back > scale.left { badge(&g, at: CGPoint(x: p.back + 2, y: up), r: 9, [a], count: nil) }
                continue
            }
            let at = CGPoint(x: scale.edge, y: y), kind = id == BranchRun.chat ? look.worst ?? run.state(of: id, at: self.at).kind : run.state(of: id, at: self.at).kind, k = look.head / 12
            c.fill(Self.circle(at, look.head + look.halo), with: .color(BranchInk.ground))
            switch kind {
            case .working:
                g.stroke(Self.circle(at, 10.5 * k), with: .color(BranchInk.work), lineWidth: max(1.6, 3 * k)); g.fill(Self.circle(at, 4 * k), with: .color(BranchInk.work))
            case .waiting:
                g.fill(Self.circle(at, 12 * k), with: .color(BranchInk.quiet))
                for dx in [-3.2 * k, 3.2 * k] { g.fill(Path(roundedRect: CGRect(x: at.x + dx - 1.4 * k, y: at.y - 5 * k, width: 2.8 * k, height: 10 * k), cornerRadius: 1.4 * k), with: .color(BranchInk.onMark)) }
            case .you:
                g.fill(Self.circle(at, 12 * k), with: .color(BranchInk.you))
                g.fill(Path(roundedRect: CGRect(x: at.x - 1.3 * k, y: at.y - 6.5 * k, width: 2.6 * k, height: 8 * k), cornerRadius: 1.3 * k), with: .color(BranchInk.onMark)); g.fill(Self.circle(CGPoint(x: at.x, y: at.y + 5 * k), 1.6 * k), with: .color(BranchInk.onMark))
            case .stuck:
                g.fill(Self.circle(at, 12 * k), with: .color(BranchInk.stuck))
                var hands = Path(); hands.move(to: CGPoint(x: at.x, y: at.y - 6 * k)); hands.addLine(to: at); hands.addLine(to: CGPoint(x: at.x + 4 * k, y: at.y + 2.5 * k))
                g.stroke(hands, with: .color(BranchInk.onMark), style: StrokeStyle(lineWidth: 2.3 * k, lineCap: .round, lineJoin: .round))
            case .done: Self.tick(&g, at, 12 * k, BranchInk.done)
            }
        }
    }

    /// Over the badges: a mark can stand where a helper came back.
    private func answers(_ c: inout GraphicsContext) {
        for mark in answered { if let y = y[mark.agent] { var g = c; g.opacity = dim(mark.agent); Self.ring(&g, CGPoint(x: mark.x, y: y), look.ring, mark.ask.mark) } }
    }

    static func circle(_ p: CGPoint, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
    private static func tick(_ g: inout GraphicsContext, _ p: CGPoint, _ r: Double, _ color: Color) {
        g.fill(circle(p, r), with: .color(color))
        var check = Path(); check.move(to: CGPoint(x: p.x - r * 0.42, y: p.y + r * 0.04)); check.addLine(to: CGPoint(x: p.x - r * 0.1, y: p.y + r * 0.36)); check.addLine(to: CGPoint(x: p.x + r * 0.44, y: p.y - r * 0.3))
        g.stroke(check, with: .color(BranchInk.onMark), style: StrokeStyle(lineWidth: max(1.3, r * 0.19), lineCap: .round, lineJoin: .round))
    }
    /// A tick for work that is done, a cross for one that failed, a bar for one that was stopped, a number for several.
    private func badge(_ g: inout GraphicsContext, at p: CGPoint, r: Double, _ agents: [BranchAgent], count: Int?) {
        let failed = agents.contains { $0.outcome == .failed }, stopped = agents.allSatisfy { $0.outcome == .stopped }
        let color = failed ? BranchInk.stuck : stopped ? BranchInk.quiet : BranchInk.done
        g.fill(Self.circle(p, r + 1.5), with: .color(BranchInk.ground))
        if let count {
            g.fill(Self.circle(p, r), with: .color(color))
            g.draw(Text("\(count)").font(.system(size: min(count > 9 ? 9 : 10.5, r * 1.32), weight: .bold)).foregroundStyle(BranchInk.onMark), at: p)
        } else if failed || stopped {
            g.fill(Self.circle(p, r), with: .color(color))
            var mark = Path(); let d = r * 0.36
            if failed { mark.move(to: CGPoint(x: p.x - d, y: p.y - d)); mark.addLine(to: CGPoint(x: p.x + d, y: p.y + d)); mark.move(to: CGPoint(x: p.x + d, y: p.y - d)); mark.addLine(to: CGPoint(x: p.x - d, y: p.y + d)) }
            else { mark.move(to: CGPoint(x: p.x - d, y: p.y)); mark.addLine(to: CGPoint(x: p.x + d, y: p.y)) }
            g.stroke(mark, with: .color(BranchInk.onMark), style: StrokeStyle(lineWidth: max(1.4, r * 0.2), lineCap: .round))
        } else { Self.tick(&g, p, r, color) }
    }

    /// Each head with its newest step: a new one makes the head glow once.
    var halos: [BranchHalos.Head] {
        shown.compactMap { id in
            guard run.isLive(id, at: at), dim(id) == 1, let y = y[id], let step = run.steps(of: id, at: at).last(where: { $0.sort != .other }) else { return nil }
            return .init(id: id, step: step.id, x: scale.edge, y: y)
        }
    }

    // MARK: Under the pointer

    private func lane(at p: CGPoint) -> String? {
        shown.filter { id in
            guard let y = y[id], p.y - y > -30, p.y - y < 10 else { return false }
            let s = path(id)
            return id == BranchRun.chat || p.x > s.from - 6 && p.x < s.back + 6
        }.min { abs((y[$0] ?? 0) - 8 - p.y) < abs((y[$1] ?? 0) - 8 - p.y) }
    }
    func agent(at p: CGPoint) -> String? { p.x <= scale.edge + 16 ? lane(at: p) : nil }

    func tip(at p: CGPoint) -> BranchTip.Spot? {
        guard p.x <= scale.edge + 4, p.x >= scale.left - 12, let id = lane(at: p), let y = y[id], let a = run.agents[id] else { return nil }
        let near = run.steps(of: id, at: at).filter { $0.sort != .other && abs(scale.x($0.at) - p.x) <= 9 }
        guard let step = near.min(by: { abs(scale.x($0.at) - p.x) < abs(scale.x($1.at) - p.x) }) else { return nil }
        return .init(words: "\(BranchRun.clock(step.at))  \(a.name): \(step.isOpen(at: at) ? step.doing : step.did)", x: scale.x(step.at), y: y - 26)
    }
}

/// A soft ring that opens once at an agent's head when it takes a step. The render server draws it; between steps nothing runs.
struct BranchHalos: NSViewRepresentable {
    struct Head: Equatable { var id: String, step: String, x: Double, y: Double }
    let heads: [Head]

    func makeNSView(context: Context) -> Face { Face() }
    func updateNSView(_ view: Face, context: Context) { view.show(heads) }

    final class Face: NSView {
        private var steps: [String: String] = [:]
        override var isFlipped: Bool { true }
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.masksToBounds = false }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(_ heads: [Head]) {
            for head in heads {
                let before = steps[head.id]
                steps[head.id] = head.step
                // The first look at an agent is no news.
                if let before, before != head.step { glow(CGPoint(x: head.x, y: head.y)) }
            }
            let there = Set(heads.map(\.id))
            steps = steps.filter { there.contains($0.key) }
        }

        private func glow(_ p: CGPoint) {
            guard window != nil else { return }
            let ring = CALayer(), r = 22.0
            CATransaction.begin(); CATransaction.setDisableActions(true)
            ring.frame = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2); ring.cornerRadius = r; ring.opacity = 0
            effectiveAppearance.performAsCurrentDrawingAppearance { ring.backgroundColor = BranchInk.workNS.cgColor }
            layer?.addSublayer(ring)
            let size = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity"), both = CAAnimationGroup()
            size.fromValue = 14 / r; size.toValue = 1; fade.fromValue = 0.24; fade.toValue = 0
            both.animations = [size, fade]; both.duration = 0.6; both.timingFunction = CAMediaTimingFunction(name: .easeOut)
            both.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            ring.add(both, forKey: "glow")
            CATransaction.commit()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { ring.removeFromSuperlayer() }
        }
    }
}

/// The keyboard's ring, only for who came here with a key: a click, or the window's first look, puts none.
struct KeyRing<S: Shape>: ViewModifier {
    let isOn: Bool
    let shape: S
    let width: CGFloat
    @State private var byKey = false
    func body(content: Content) -> some View {
        content.overlay { if isOn, byKey { shape.stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: width) } }
            .onChange(of: isOn) { byKey = NSApp.currentEvent?.type == .keyDown }
    }
}
