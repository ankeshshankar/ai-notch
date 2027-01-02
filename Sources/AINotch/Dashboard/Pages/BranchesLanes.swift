import Combine
import DashCore
import NotchCore
import SwiftUI

/// The Branches view's chats: the one it shows, or every chat at work together, a lane for each. Each lane has a model of
/// its own that reads only its chat's files; they share one clock, one filter and one replay.
@MainActor
final class BranchesLanes: ObservableObject {
    /// What the page says of all of them, worked out at most once a second and told only when it changed.
    struct Summary: Equatable {
        var order: [String] = []
        /// The last ones of the order, whose work is over.
        var finished = 0
        var agents = 0, counts: [BranchState.Kind: Int] = [:], money = BranchMoney(), hasAnswers = false
        var start = 0.0, end = 0.0, isGoing = false
        var marks: [Mark] = [], waits: [ClosedRange<Double>] = []
    }
    /// What happened, and in which chat.
    struct Mark: Equatable { var chat: String, moment: BranchRun.Moment }

    /// The one chat's model, while not all are shown.
    @Published private(set) var one: BranchesModel
    @Published private(set) var isMany = false
    /// The lane that was opened to its full size.
    @Published private(set) var opened: String?
    @Published private(set) var shown = Summary()
    @Published private(set) var now: Double
    @Published var near = false { didSet { if near != oldValue { startClock() } } }
    @Published var filter: BranchState.Kind?
    @Published private(set) var replay: Double?
    @Published private(set) var isPlaying = false
    private(set) var models: [String: BranchesModel] = [:]

    /// One old chat among others does not squeeze them all: the time line goes back this far.
    static let reach: Double = 7200
    /// A chat that finished keeps its lane as long as a finished agent keeps its line.
    static let stays = BranchRun.foldAfter
    static let key = "dashboard.agents.chats"

    private weak var sessions: SessionStore?
    private let isSample: Bool
    private var isOn = false
    private var cancellables = Set<AnyCancellable>(), runs: [String: AnyCancellable] = [:]
    private var clock: Timer?
    private var isQueued = false, lastSum = 0.0

    init(_ sessions: SessionStore) { self.sessions = sessions; isSample = false; one = BranchesModel(sessions); now = Date().timeIntervalSince1970 }
    /// Fixed data, for pictures and checks. `chats` stand together when there are several and `isMany`.
    init(sample one: BranchesModel, chats: [BranchesModel] = [], isMany: Bool = false) {
        isSample = true; self.one = one; now = one.now
        for m in chats { if let id = m.chat { models[id] = m; m.isLane = isMany } }
        self.isMany = isMany
        sum()
    }

    /// The chat shown at its full size: the opened lane, else the one that was chosen.
    var board: BranchesModel? { isMany ? opened.flatMap { models[$0] } : one }
    /// How many chats are at work, on the map or not.
    var atWork: Int {
        if isSample { return models.values.filter { $0.isGoing }.count }
        return sessions?.shown.filter(Self.isAtWork).count ?? 0
    }
    /// A chat's run, where it is read.
    func run(of id: String) -> BranchRun? { models[id]?.run ?? (one.chat == id ? one.run : nil) }
    static func isAtWork(_ s: SessionState) -> Bool { s.phase != .idle || !s.runningAgents.isEmpty }

    // MARK: Which

    func setOn(_ on: Bool, picked: String?) {
        guard !isSample, on != isOn else { return }
        isOn = on
        guard on else { stopPlaying(); one.setOn(false, picked: nil); lanesOff(); return }
        // Chosen once, it comes back by itself while there is more than one chat to show.
        isMany = UserDefaults.standard.string(forKey: Self.key) == "all" && atWork > 1
        if isMany { lanesOn() } else { opened = nil; one.setOn(true, picked: picked) }
    }

    func showAll() {
        guard !isMany || opened != nil else { return }
        if isMany { return back() }
        isMany = true; filter = nil; remember()
        one.setOn(false, picked: nil)
        if isSample { for m in models.values { m.isLane = true }; sum() } else if isOn { lanesOn() }
    }

    /// One chat, from the menu.
    func show(_ id: String) {
        if isMany { isMany = false; opened = nil; stopPlaying(); replay = nil; remember(); lanesOff() }
        if isSample { models[id].map { $0.isLane = false; one = $0 }; return }
        if isOn { one.setOn(true, picked: id) }
        one.choose(id)
    }

    /// A lane at its full size, with one of its agents chosen; the others are not read meanwhile.
    func open(_ id: String, agent: String? = nil) {
        guard isMany, let model = models[id] else { return }
        stopPlaying(); replay = nil
        for (other, m) in models where other != id { m.setOn(false, picked: nil) }
        clock?.invalidate(); clock = nil
        model.isLane = false; model.filter = nil; model.selected = agent
        opened = id
    }

    func back() {
        guard let id = opened else { return }
        models[id].map { $0.selected = nil; $0.filter = nil; $0.isLane = true }
        opened = nil
        if isOn { lanesOn() } else { sum() }
    }

    private func remember() { if !isSample { UserDefaults.standard.set(isMany ? "all" : "one", forKey: Self.key) } }

    // MARK: Reading

    private func lanesOn() {
        guard isOn, isMany, let sessions else { return }
        if let opened, let model = models[opened] { model.setOn(true, picked: nil) } else { opened = nil }
        now = Date().timeIntervalSince1970
        gather()
        cancellables.removeAll()
        sessions.$sessions.dropFirst().debounce(for: .milliseconds(250), scheduler: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.gather() } }.store(in: &cancellables)
        startClock()
    }
    private func lanesOff() {
        cancellables.removeAll(); clock?.invalidate(); clock = nil
        for m in models.values { m.setOn(false, picked: nil) }
        if !isMany, !isSample { models = [:]; runs = [:]; shown = Summary() }
    }

    /// A lane for each chat at work, and for one that finished just now.
    private func gather() {
        guard isOn, isMany, let sessions else { return }
        let time = Date().timeIntervalSince1970
        let ids = Set(sessions.shown.filter { Self.isAtWork($0) || ($0.finishedAt.map { time - $0 < Self.stays } ?? false) }.map(\.id)).union(opened.map { [$0] } ?? [])
        for id in models.keys where !ids.contains(id) { models[id]?.setOn(false, picked: nil); models[id] = nil; runs[id] = nil }
        for id in ids where models[id] == nil {
            let model = BranchesModel(sessions, only: id)
            model.isLane = true; models[id] = model
            runs[id] = model.$run.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.later() } } }
        }
        if opened == nil { for m in models.values { m.setOn(true, picked: nil) } }
        later()
    }

    private func startClock() {
        clock?.invalidate(); clock = nil
        guard isOn, isMany, opened == nil else { return }
        clock = Timer.scheduledTimer(withTimeInterval: near ? 5 : 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.replay == nil { self.gather(); if self.shown.isGoing { self.now = Date().timeIntervalSince1970 }; self.sum() } }
        }
        clock?.tolerance = near ? 1 : 3
    }

    /// Several chats write at once: their sum is worked out once for all.
    private func later() {
        guard !isQueued else { return }
        isQueued = true
        let wait = max(0.05, lastSum + 1 - Date().timeIntervalSince1970)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in MainActor.assumeIsolated { self?.isQueued = false; self?.sum() } }
    }

    private func sum(isStep: Bool = false) {
        lastSum = Date().timeIntervalSince1970
        let all = models.compactMap { id, m in m.run.map { (id: id, run: $0, now: m.now) } }
        guard isMany, !all.isEmpty else { if shown != Summary() { shown = Summary() }; return }
        var s = shown
        s.isGoing = all.contains { $0.run.agents.values.contains { $0.to == nil } }
        let last = all.flatMap { $0.run.agents.values.compactMap(\.to) }.max() ?? now
        s.end = s.isGoing ? now : min(now, last)
        s.start = min(max(all.map(\.run.start).min() ?? now, s.end - Self.reach), s.end - 1)
        // In the past every lane keeps its place.
        let at = replay.map { min($0, s.end) } ?? (s.isGoing ? max(now, all.map(\.now).max() ?? now) : s.end)
        if replay == nil {
            let ranks = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.run.laneRank(at: at)) })
            s.order = all.map(\.id).sorted { a, b in
                guard let x = ranks[a], let y = ranks[b] else { return a < b }
                return (x.kind, x.at, a) < (y.kind, y.at, b)
            }
            s.finished = ranks.values.filter { $0.kind == 3 }.count
        } else {
            let there = Set(all.map(\.id)), kept = s.order.filter(there.contains)
            s.order = kept + there.subtracting(kept).sorted()
        }
        let on = all.filter { ($0.run.agents[BranchRun.chat]?.from ?? 0) <= at }
        s.counts = on.reduce(into: [:]) { sum, c in for (k, n) in c.run.laneCounts(at: at) { sum[k, default: 0] += n } }
        s.agents = on.reduce(0) { $0 + $1.run.on(at: at).count }
        s.money = on.reduce(BranchMoney()) { $0 + $1.run.money(at: at) }
        s.hasAnswers = on.contains { c in c.run.agents.keys.contains { !c.run.answered($0, at: at).isEmpty } }
        // What happened does not change with the moment shown: a step of the replay keeps it.
        if isStep, replay != nil, s.start == shown.start, s.end == shown.end { if s != shown { shown = s }; return }
        s.marks = all.flatMap { c in c.run.moments(until: s.end).filter { $0.at >= s.start }.map { Mark(chat: c.id, moment: $0) } }
        s.waits = all.flatMap { $0.run.waits(until: s.end) }.filter { $0.upperBound > s.start }.map { max($0.lowerBound, s.start)...$0.upperBound }.sorted { $0.lowerBound < $1.lowerBound }
        if s != shown { shown = s }
    }

    // MARK: The moment shown

    var isLive: Bool { replay == nil }
    var at: Double { min(replay ?? shown.end, shown.end) }
    /// Where the map begins.
    var from: Double { near ? max(shown.start, at - BranchesModel.nearSpan) : shown.start }

    func seek(_ t: Double) { let isStep = replay != nil; replay = min(max(t, shown.start), shown.end); sum(isStep: isStep) }
    func goLive() { stopPlaying(); replay = nil; sum() }
    /// `byHand`: nothing moves it but `advance`, for pictures and checks.
    func play(byHand: Bool = false) {
        guard shown.end > shown.start else { return }
        if replay == nil || at >= shown.end - 1 { seek(shown.start) }
        isPlaying = true
        if !byHand { DashPulse.shared.add(self) { [weak self] in self?.advance($0) } }
    }
    func pause() { stopPlaying() }
    func advance(_ seconds: Double) {
        guard isPlaying else { return }
        seek(at + (shown.end - shown.start) / BranchesModel.playTime * seconds)
        if at >= shown.end { stopPlaying() }
    }
    private func stopPlaying() { DashPulse.shared.remove(self); isPlaying = false }
}

// MARK: - The page

/// The Branches look: one chat, or a lane for each.
struct BranchesView: View {
    let page: AgentsPageModel
    @ObservedObject var lanes: BranchesLanes
    let room: PageRoom
    var body: some View {
        if let model = lanes.board { BranchesBoard(page: page, model: model, lanes: lanes, room: room).id(ObjectIdentifier(model)) }
        else { BranchLanesBoard(page: page, lanes: lanes, room: room) }
    }
}

/// Every chat at work, a lane for each, with one time line and one "Now".
private struct BranchLanesBoard: View {
    @ObservedObject var page: AgentsPageModel
    @ObservedObject var lanes: BranchesLanes
    let room: PageRoom
    @State private var sight = BranchSight()

    private func name(_ id: String) -> String { page.snapshot.rows.first { $0.id == id }?.name ?? "Chat" }
    private var others: [AgentsAsk] { page.asks.filter { a in lanes.models[a.session].map { m in a.pending != nil && m.run?.agents[a.pending?.request.agent ?? BranchRun.chat] == nil } ?? true } }

    var body: some View {
        let s = lanes.shown, n = lanes.atWork, words = none(n, s), title = n == 0 ? "No chats at work" : n == 1 ? "1 chat at work" : "\(n) chats at work"
        BranchesFrame(room: room, street: street(s), words: words?.title ?? BranchesStreet.spoken("each chat", s.counts), asks: others, page: page, tag: tag, pick: { lanes.open($0, agent: nil) }, hasMap: words == nil) {
            BranchesHeader(page: page, lanes: lanes, room: room, current: nil, name: words?.title ?? title, small: s.order.isEmpty ? nil : line(s), asked: words?.line)
        } counts: {
            BranchCounts(counts: s.counts, filter: lanes.filter, isBig: room.isBig) { lanes.filter = $0 }
        } map: {
            BranchLanesMap(page: page, lanes: lanes, name: name, sight: sight)
        } foot: {
            VStack(spacing: room.isShort ? 3 : room.pick(10, 5)) {
                BranchesLegend(hasAnswers: s.hasAnswers, all: nil, near: lanes.near, sight: sight) { lanes.near.toggle() }.equatable()
                BranchesReplay(start: s.start, end: max(s.end, s.start + 1), at: lanes.at, isLive: lanes.isLive, isPlaying: lanes.isPlaying, moments: s.marks.map(mark), waits: s.waits,
                               play: { lanes.isPlaying ? lanes.pause() : lanes.play() }, seek: { lanes.pause(); lanes.seek($0) }, goLive: lanes.goLive, isLow: room.isShort)
            }
        }
    }

    private func street(_ s: BranchesLanes.Summary) -> BranchesStreet {
        var out = BranchesStreet(s, lanes: lanes, room: room)
        guard s.order.isEmpty else { return out }
        if lanes.atWork == 0, page.snapshot.source.hasData { out.scene.host = Double(room.pad + room.pick(60, 42)); out.scene.isHostGlad = true } else { out.scene.isFog = page.snapshot.source.isSetUp }
        return out
    }
    /// Nothing to draw: why.
    private func none(_ n: Int, _ s: BranchesLanes.Summary) -> (title: String, line: String)? {
        guard s.order.isEmpty else { return nil }
        if !page.snapshot.source.hasData { return AgentsStreet.verdict(page.snapshot) }
        return n == 0 ? ("No chats are at work", "Each chat gets a lane here when it starts.") : ("Reading these chats", "Their steps come from their own logs.")
    }
    private func tag(_ id: String) -> (title: String, line: String, tone: DKTone)? {
        guard let row = page.snapshot.rows.first(where: { $0.id == id }) else { return nil }
        let run = lanes.models[id]?.run, kind = run.flatMap { $0.urgent(at: lanes.at).first?.state.kind }
        return (row.name, BranchesHeader.words(row, run, at: lanes.at) ?? "", kind.map(BranchBadge.tone) ?? row.tone)
    }

    private func line(_ s: BranchesLanes.Summary) -> String {
        // The counts have a chat in them too when it asks, looks stuck or works by itself: here both are named.
        let n = s.order.count, whose = n == 1 ? "1 chat and its" : "\(n) chats and their"
        let agents = s.agents == 0 ? (n == 1 ? "1 chat, no agents" : "\(n) chats, no agents") : s.agents == 1 ? "\(whose) agent" : "\(whose) \(s.agents) agents"
        guard let money = s.money.words else { return agents + ", cost not known yet" }
        return "\(agents), \(money)" + (!lanes.isLive ? "" : s.isGoing ? " so far" : " in all")
    }
    /// Of several chats, each goes by its name.
    private func mark(_ m: BranchesLanes.Mark) -> BranchRun.Moment {
        var out = m.moment
        if out.agent == BranchRun.chat { out.words = "\(name(m.chat)) asks you" }
        out.agent = m.chat + out.agent
        return out
    }
}

private struct BranchLanesMap: View {
    @ObservedObject var page: AgentsPageModel
    @ObservedObject var lanes: BranchesLanes
    let name: (String) -> String
    /// What its edges hide. Not watched here: scrolling must not draw the lanes anew.
    let sight: BranchSight
    @State private var tip: BranchTip.Spot?
    @State private var keyed: String?
    @State private var position = ScrollPosition()
    @FocusState private var focused: Bool
    @Environment(\.dkSmall) private var small
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View { GeometryReader { g in map(g.size) } }

    private func map(_ size: CGSize) -> some View {
        let s = lanes.shown, strip = BranchClock.height(size.height), room = max(120, size.height - strip), fit = BranchLanes(s.order.count, finished: s.finished, room: room)
        let left = BranchClock.left(small), scale = BranchLayout.Scale(start: lanes.from, now: max(lanes.at, lanes.from + 60), left: left, edge: max(left + 200, size.width - BranchClock.names(size.width, small)))
        let end = lanes.isLive && s.isGoing ? "Now" : BranchRun.clock(lanes.at), rows = rows(s, fit, room)
        return VStack(spacing: 0) {
            BranchClock(scale: scale, end: end, width: size.width, height: strip)
                .overlay(alignment: .topLeading) { BranchBeyond(sight: sight, isAbove: true).padding(.leading, BranchClock.beside(end, scale)).padding(.top, strip / 2 - 9) }
            ScrollView {
                ZStack(alignment: .topLeading) {
                    BranchLanesGrid(scale: scale, tops: s.order.indices.dropFirst().map(fit.top), size: CGSize(width: size.width, height: max(room, fit.total))).equatable()
                    ForEach(s.order, id: \.self) { id in if let i = s.order.firstIndex(of: id), let model = lanes.models[id] { lane(id, i, model, fit, scale, size.width) } }
                    if let tip { BranchTip(words: tip.words, more: tip.more).modifier(BranchTipPlace(x: tip.x, y: tip.y, width: size.width)).allowsHitTesting(false).accessibilityHidden(true) }
                }
                .frame(width: size.width, height: max(room, fit.total), alignment: .topLeading)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: Double.self, of: { $0.contentOffset.y }) { sight.stand(at: $1) }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(fit.total > room + 1 ? .automatic : .hidden).modifier(BranchEdges())
        }
        .onChange(of: rows, initial: true) { sight.show(rows) }
        .onAppear { sight.go = { y in withAnimation(reduce ? nil : .dashSmooth) { position.scrollTo(y: y) } } }
        .focusable().focused($focused).focusEffectDisabled()
        .modifier(KeyRing(isOn: focused && keyed == nil, shape: RoundedRectangle(cornerRadius: 9, style: .continuous).inset(by: 1), width: 2))
        .onChange(of: focused) { if !focused { keyed = nil } }
        .onChange(of: lanes.filter) { if lanes.filter != nil { focused = true } }
        .onMoveCommand { d in
            guard d == .up || d == .down, !s.order.isEmpty else { return }
            let i = keyed.flatMap(s.order.firstIndex).map { min(s.order.count - 1, max(0, $0 + (d == .up ? -1 : 1))) } ?? 0
            keyed = s.order[i]
            if fit.total > room + 1 { position.scrollTo(y: min(fit.total - room, max(0, fit.top(i) - 20))) }
        }
        .onKeyPress(.return) { guard let keyed, s.order.contains(keyed) else { return .ignored }; lanes.open(keyed); return .handled }
        .onExitCommand { lanes.filter = nil; keyed = nil }
        .accessibilityElement(children: .contain).accessibilityLabel("Chats at work")
    }

    /// The middle of each lane, where its words are; none while all of them have room.
    private func rows(_ s: BranchesLanes.Summary, _ fit: BranchLanes, _ room: Double) -> BranchRows {
        var out = BranchRows(all: [], you: [], stuck: [], height: max(room, fit.total), room: room)
        guard fit.total > room + 1 else { return out }
        for (i, id) in s.order.enumerated() {
            let y = fit.top(i) + fit.height(i) / 2
            out.all.append(y)
            if i < fit.open { out.tall[y] = fit.height(i) / 2 }
            switch lanes.models[id]?.run?.urgent(at: lanes.at).first?.state.kind { case .you: out.you.append(y); case .stuck: out.stuck.append(y); default: break }
        }
        return out
    }

    private func lane(_ id: String, _ i: Int, _ model: BranchesModel, _ fit: BranchLanes, _ scale: BranchLayout.Scale, _ width: Double) -> some View {
        func ask(_ agent: String) -> AgentsAsk? { page.asks.first { $0.session == id && ($0.pending?.request.agent ?? BranchRun.chat) == agent } }
        let top = fit.top(i)
        let input = BranchLane.Input(model: ObjectIdentifier(model), name: name(id), width: width, height: fit.height(i), isOpen: i < fit.open, scale: scale, at: lanes.at, isLive: lanes.isLive, isGoing: lanes.shown.isGoing, filter: lanes.filter,
                                     canOpen: page.snapshot.rows.first { $0.id == id }?.canOpen ?? true, asked: page.asks.filter { $0.session == id && $0.pending != nil }.map { $0.pending?.request.agent ?? BranchRun.chat }, isSmall: small)
        return BranchLane(input: input, model: model, ask: ask, now: { page.now }, actions: page.actions, open: { lanes.open(id, agent: $0) }, tell: { spot in tip = spot.map { var s = $0; s.y += top; return s } })
            .equatable().frame(width: width, height: fit.height(i), alignment: .topLeading)
            // One line and its words go together; of an open lane the lines go on past the edge.
            .modifier(BranchRowFade(isOn: i >= fit.open))
            .modifier(KeyRing(isOn: focused && keyed == id, shape: RoundedRectangle(cornerRadius: 9, style: .continuous).inset(by: 3), width: 2))
            .offset(y: top).animation(reduce ? nil : .dashSmooth, value: top)
    }
}

/// The clock's lines, "Now" and the lines between the lanes: drawn once behind them all.
private struct BranchLanesGrid: View, Equatable {
    let scale: BranchLayout.Scale
    let tops: [Double]
    let size: CGSize
    nonisolated static func == (a: Self, b: Self) -> Bool { a.scale == b.scale && a.tops == b.tops && a.size == b.size }
    var body: some View {
        Canvas { c, size in
            BranchDrawing.grid(&c, size, scale)
            for y in tops { c.fill(Path(CGRect(x: scale.left - 10, y: y - 0.5, width: size.width - scale.left - 8, height: 1)), with: .color(PageInk.track)) }
        }
        .frame(width: size.width, height: size.height).allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: - A lane

/// One chat among others. It is drawn again only when its own run or what the page tells it changed.
private struct BranchLane: View, Equatable {
    struct Input: Equatable, Sendable {
        var model: ObjectIdentifier, name: String, width: Double, height: Double, isOpen: Bool
        var scale: BranchLayout.Scale, at: Double, isLive: Bool, isGoing: Bool, filter: BranchState.Kind?, canOpen: Bool
        /// Those whose question can be answered from here.
        var asked: [String]
        var isSmall: Bool
    }
    let input: Input
    @ObservedObject var model: BranchesModel
    let ask: (String) -> AgentsAsk?
    let now: () -> Double
    let actions: AgentsActions
    let open: (String?) -> Void
    let tell: (BranchTip.Spot?) -> Void
    @StateObject private var ease = BranchEase()
    @State private var answering: String?
    @Environment(\.accessibilityReduceMotion) private var reduce

    nonisolated static func == (a: Self, b: Self) -> Bool { a.input == b.input }

    /// What its button is for, and in which row it stands.
    private struct Press { var words: String, agent: String, isShown = true }
    private var x: Double { input.scale.edge + 30 }
    private var side: Double { input.isSmall ? 12 : 18 }
    private var room: Double { input.width - x - side }

    var body: some View {
        let run = model.run ?? BranchRun([]), at = input.isLive && input.isGoing ? max(input.at, model.now) : input.at
        ZStack(alignment: .topLeading) {
            // In the past, before it began, only its name is there.
            if run.agents[BranchRun.chat].map({ $0.from <= at }) ?? false { there(run, at) }
            else { head(run, at, y: input.isOpen ? input.height / 2 - 10 : 10, room: room, counts: [:], isThere: false) }
        }
        .frame(width: input.width, height: input.height, alignment: .topLeading)
        .accessibilityElement(children: .contain).accessibilityLabel(input.name)
    }

    @ViewBuilder private func there(_ run: BranchRun, _ at: Double) -> some View {
        let counts = run.laneCounts(at: at), isOff = input.filter.map { (counts[$0] ?? 0) == 0 } ?? false, urgent = run.urgent(at: at)
        let first = urgent.first { $0.state.kind == input.filter } ?? urgent.first
        if input.isOpen {
            let (layout, pitch) = BranchLayout.lane(run, scale: input.scale, sides: model.sides, at: at, top: 0, height: input.height)
            let draw = BranchDrawing(run: run, layout: layout, scale: input.scale, at: at, y: heights(layout), lit: lit(run, at), sides: model.sides, look: .lane(pitch))
            canvas(draw).onChange(of: layout.y, initial: true) { ease.go(layout.y, parent: { layout.hang[$0] ?? run.agents[$0]?.parent }, still: reduce) }
            marks(draw)
            if pitch.isWide {
                let y = draw.y[BranchRun.chat] ?? 0
                Group {
                    head(run, at, y: y - 19, room: room - (press(first, in: run, only: BranchRun.chat).map { Self.wide($0.words) + 10 } ?? 0), counts: counts)
                    badges(counts, y: y + 1)
                }.opacity(isOff ? 0.25 : 1)
                if first?.id == BranchRun.chat || urgent.contains(where: { $0.id == BranchRun.chat }) { button(urgent.first { $0.id == BranchRun.chat }, run, at, y: y, height: 24).opacity(draw.dim(BranchRun.chat)) }
                ForEach(draw.shown.filter { $0 != BranchRun.chat }, id: \.self) { id in agent(id, draw, urgent.first { $0.id == id }) }
            } else {
                heads(draw, pitch)
                let lines = urgent.isEmpty ? [(id: BranchRun.chat, state: run.state(of: BranchRun.chat, at: at), since: at)] : Array(urgent.prefix(2)), y = (input.height - 46 - Double(lines.count) * 18) / 2
                Group { head(run, at, y: y, room: room, counts: counts); badges(counts, y: y + 22) }.opacity(isOff ? 0.25 : 1)
                ForEach(lines.indices, id: \.self) { i in said(lines[i], run, at).opacity(input.filter == nil || input.filter == lines[i].state.kind ? 1 : 0.25).modifier(Spot(x: x, y: y + 46 + Double(i) * 18, width: room, height: 18)) }
                button(first, run, at, y: y + 32.5, height: 24).opacity(isOff ? 0.25 : 1)
            }
        } else {
            let y = input.height / 2, all = run.folded(at: at)
            var look = BranchDrawing.Look.folded
            let _ = look.worst = urgent.first?.state.kind ?? run.state(of: BranchRun.chat, at: at).kind
            let draw = BranchDrawing(run: all, layout: BranchLayout.folded(all, scale: input.scale, at: at, y: y), scale: input.scale, at: at, y: [BranchRun.chat: y], lit: nil, sides: model.sides, look: look)
            Group {
                canvas(draw)
                marks(draw)
                head(run, at, y: 2, room: room - (first.flatMap { press($0, in: run) }.map { Self.wide($0.words) + 10 } ?? 0), counts: counts)
                badges(counts, y: 20)
                button(first, run, at, y: y, height: 26)
            }.opacity(isOff ? 0.25 : 1)
        }
    }

    private func canvas(_ draw: BranchDrawing) -> some View {
        BranchCanvas(draw: draw, part: .all).equatable().frame(width: input.width, height: input.height).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func heights(_ layout: BranchLayout) -> [String: Double] {
        guard !ease.y.isEmpty else { return layout.y }
        return Dictionary(uniqueKeysWithValues: layout.y.map { id, y in (id, ease.y[id] ?? y) })
    }

    /// Who is drawn in full: those of the chosen count, and whoever waits for you. The chat counts where it does in the counts.
    private func lit(_ run: BranchRun, _ at: Double) -> Set<String>? {
        guard let kind = input.filter else { return nil }
        var out = Set(run.on(at: at).filter { BranchRun.group(run.state(of: $0, at: at).kind) == kind || run.state(of: $0, at: at).kind == .you })
        let own = run.state(of: BranchRun.chat, at: at).kind
        if own == .you { out.insert(BranchRun.chat) }
        if own == kind, kind != .working || !run.kids(of: BranchRun.chat, at: at).contains(where: { run.isLive($0, at: at) }) { out.insert(BranchRun.chat) }
        return out
    }

    // MARK: Words

    /// Its name opens it; how long and how much go first where there is no room for them.
    private func head(_ run: BranchRun, _ at: Double, y: Double, room: Double, counts: [BranchState.Kind: Int], isThere: Bool = true) -> some View {
        let time = isThere ? BranchRun.length(at - run.start) : run.agents.isEmpty ? nil : "Not started", chat = run.agents[BranchRun.chat]
        let money = isThere ? run.money(at: at).words ?? (input.isSmall || chat?.isPartial == true ? nil : "no cost yet") : nil
        func wide(_ s: String?) -> Double { s.map { Double(DKFit.width($0, .rowSub)) + 8 } ?? 0 }
        let left = room - Double(DKFit.width(input.name, .heading)) - 13.5, hasTime = wide(time) <= left, hasMoney = hasTime && wide(time) + wide(money) <= left
        let words = [BranchState.Kind.you, .stuck, .working, .done].compactMap { k in counts[k].map { BranchCounts.words(k, $0) } }
        return Button { open(nil) } label: {
            HStack(spacing: input.isSmall ? 7 : 8) {
                HStack(spacing: 6) {
                    Text(input.name).font(.dk(.heading)).foregroundStyle(PageInk.strong).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(PageInk.quiet)
                }
                if hasTime, let time { Text(time).font(.dk(.rowSub)).foregroundStyle(PageInk.quiet).fixedSize() }
                if hasMoney, let money { Text(money).font(.dk(.rowSub)).foregroundStyle(PageInk.quiet).fixedSize() }
            }.frame(height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Open this chat full size")
        .accessibilityLabel(([input.name] + words + [time, money.map { $0.hasPrefix("no") ? $0 : "cost \($0)" }].compactMap { $0 }).joined(separator: ", ")).accessibilityHint("Opens this chat full size")
        .modifier(Spot(x: x, y: y, width: room, height: 20))
    }

    private func badges(_ counts: [BranchState.Kind: Int], y: Double) -> some View {
        HStack(spacing: 13) {
            ForEach([BranchState.Kind.you, .stuck, .working, .done].filter { counts[$0] ?? 0 > 0 }, id: \.self) { k in
                HStack(spacing: 6) { BranchBadge(kind: k, size: 13); Text("\(counts[k] ?? 0)").font(.dk(.laneTime)).foregroundStyle(PageInk.strong) }
            }
        }.accessibilityHidden(true).allowsHitTesting(false).modifier(Spot(x: x, y: y, width: room, height: 18))
    }

    /// "Stage data: May I add 20 test bookings?", "Phone checker: quiet for 13 min"; the chat's own words need no name.
    private func said(_ who: (id: String, state: BranchState, since: Double), _ run: BranchRun, _ at: Double) -> some View {
        var line = who.state.kind == .stuck ? String(who.state.line.prefix { $0 != "," }) : who.state.line
        if who.id != BranchRun.chat { line = (run.agents[who.id]?.name ?? "") + ": " + (who.state.kind == .stuck ? line.prefix(1).lowercased() + line.dropFirst() : line) }
        return hot(line, who.state.kind, room)
    }
    private func hot(_ line: String, _ kind: BranchState.Kind, _ width: Double) -> some View {
        let isHot = kind == .you || kind == .stuck
        return AgentsText(line, width, .rowSub, isHot ? .medium : .regular).fontWeight(isHot ? .medium : .regular).foregroundStyle(BranchInk.words(isHot ? kind : .waiting))
    }

    /// An agent on a line of its own words, where the lane is high enough for them.
    @ViewBuilder private func agent(_ id: String, _ draw: BranchDrawing, _ urgent: (id: String, state: BranchState, since: Double)?) -> some View {
        if let a = draw.run.agents[id], let y = draw.y[id] {
            let state: BranchState = draw.run.state(of: id, at: draw.at), shown: Press? = urgent == nil ? nil : press(urgent, in: draw.run)
            let taken: Double = shown.map { Self.wide($0.words) + 8 } ?? 0, width: Double = room - taken
            let left: Double = width - Double(DKFit.width(a.name, .cardName)) - 8
            let isCut = state.kind == .stuck && Double(DKFit.width(state.line, 12, .medium)) > left
            let line: String = isCut ? String(state.line.prefix { $0 != "," }) : state.line
            HStack(spacing: 8) {
                Text(a.name).font(.dk(.cardName)).foregroundStyle(PageInk.strong).lineLimit(1).layoutPriority(1)
                if left > 60 { hot(line, state.kind, left) }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("\(a.name), \(BranchMap.spoken(state))").accessibilityAddTraits(.isStaticText)
            .opacity(draw.dim(id)).modifier(Spot(x: x, y: y - 9, width: width, height: 18))
            button(urgent, draw.run, draw.at, y: y, height: 24).opacity(draw.dim(id))
        }
    }

    // MARK: Buttons

    private static func wide(_ words: String) -> Double { Double(DKFit.width(words, 12.5, .semibold)) + 22 }

    /// Nothing can be pressed in the past.
    private func press(_ who: (id: String, state: BranchState, since: Double)?, in run: BranchRun, only: String? = nil) -> Press? {
        guard let who, only == nil || only == who.id else { return nil }
        guard input.isLive else {
            guard let ask = run.agents[who.id]?.asks.last(where: { $0.isOpen(at: input.at) }) else { return nil }
            return Press(words: ask.to.map { "Answered \(BranchRun.clock($0))" } ?? "Still waiting", agent: who.id, isShown: false)
        }
        if who.state.kind == .stuck { return Press(words: "See why", agent: who.id) }
        return input.asked.contains(who.id) ? Press(words: "Answer", agent: who.id) : input.canOpen ? Press(words: "Open chat", agent: who.id) : nil
    }

    @ViewBuilder private func button(_ who: (id: String, state: BranchState, since: Double)?, _ run: BranchRun, _ at: Double, y: Double, height: Double) -> some View {
        if let p = press(who, in: run) {
            let wide = Self.wide(p.words), whose = p.agent == BranchRun.chat ? input.name : run.agents[p.agent]?.name ?? ""
            if p.isShown {
                Button(p.words) {
                    switch p.words { case "Answer": answering = p.agent; case "See why": open(p.agent); default: if let chat = model.chat { actions.open(chat) } }
                }
                .buttonStyle(.page(main: p.words == "Answer", height)).accessibilityLabel("\(p.words): \(whose)")
                .popover(isPresented: Binding(get: { answering == p.agent }, set: { if !$0 { answering = nil } }), arrowEdge: .bottom) { BranchAnswer(ask: ask(p.agent), now: now(), actions: actions) }
                .position(x: input.width - side - wide / 2, y: y)
            } else {
                Text(p.words).font(.dk(.laneTime)).foregroundStyle(PageInk.quiet).fixedSize().position(x: input.width - side - (wide - 22) / 2, y: y)
            }
        }
    }

    // MARK: Marks

    /// Answered questions and finished agents: what they are, for the pointer and for VoiceOver.
    @ViewBuilder private func marks(_ draw: BranchDrawing) -> some View {
        ForEach(draw.layout.ticks) { tick in
            if let y = draw.y[tick.parent] {
                let agents = tick.agents.compactMap { draw.run.agents[$0] }
                spot(agents.count == 1 ? "\(agents[0].name): \(agents[0].resultWords)" : "\(agents.count) finished: \(agents.map(\.name).joined(separator: ", "))", nil, tick.x, y,
                     label: agents.map { BranchMap.spoken(folded: $0.id, draw.run, at: draw.at) }.joined(separator: ". "))
            }
        }
        ForEach(draw.answered) { m in
            if let a = draw.run.agents[m.agent], let y = draw.y[m.agent] {
                let who = m.agent == BranchRun.chat ? input.name : a.name
                spot("\(BranchRun.clock(m.ask.from))  \(who): \(m.ask.text)", m.ask.said, m.x, y, label: "\(who) asked at \(BranchRun.clock(m.ask.from)): \(m.ask.text) \(m.ask.said)")
            }
        }
    }
    /// Lines without words beside them: whose each is.
    private func heads(_ draw: BranchDrawing, _ pitch: BranchLayout.Pitch) -> some View {
        ForEach(draw.shown.filter { $0 != BranchRun.chat }, id: \.self) { id in
            if let a = draw.run.agents[id], let y = draw.y[id] {
                let state = draw.run.state(of: id, at: draw.at)
                spot("\(a.name): \(state.line)", nil, draw.scale.edge, y, height: min(20, pitch.step), label: "\(a.name), \(BranchMap.spoken(state))")
            }
        }
    }
    private func spot(_ words: String, _ more: String?, _ x: Double, _ y: Double, height: Double = 20, label: String) -> some View {
        Color.clear.contentShape(Rectangle()).frame(width: 20, height: height)
            .onHover { tell($0 ? .init(words: words, more: more, x: x, y: y - 12) : nil) }
            .accessibilityElement().accessibilityLabel(label).position(x: x, y: y)
    }
}

/// A part of a lane at its place, from its top left corner.
private struct Spot: ViewModifier {
    let x: Double, y: Double, width: Double, height: Double
    func body(content: Content) -> some View { content.frame(width: max(0, width), height: height, alignment: .leading).position(x: x + max(0, width) / 2, y: y + height / 2) }
}
