import NotchCore
import BoardCore
import DashCore
import SwiftUI

// The Production tab: the quay at night. Healthy or not, and what to do about it, stands in the sky; the errors are bars on
// the quay; the lighthouse has a window for every monitor; sign-in, alerts that are over and the app's versions are the lists
// under it (`ProductionPicture.swift` is the picture). Everything here only reads; quieting alerts is AI Notch's own.

struct ProductionPage: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @EnvironmentObject private var window: DashboardState

    var body: some View {
        if let prod = model.prod {
            ProductionLive(model: model, board: board, prod: prod, page: prod.page, app: model.app, launch: model.launch, signIn: model.launch.signIn, checks: model.launch.checks, window: window)
        } else {
            ProductionBoard(state: model.fixture ? ProductionFixture.state("healthy", range: ProductionLive.ranges.contains(window.range) ? window.range : .day, query: model.query) : .make(.init(grey: "Datadog is not set up", now: model.now)),
                            range: $window.range, actions: .init())
        }
    }
}

/// Reads the stores, and keeps their page reads going only while the window can be seen.
private struct ProductionLive: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @ObservedObject var prod: ProdStore
    @ObservedObject var page: ProdPageModel
    @ObservedObject var app: AppTabStore
    let launch: LaunchStore
    @ObservedObject var signIn: ProductionSignInFeed
    @ObservedObject var checks: LaunchChecksFeed
    @ObservedObject var window: DashboardState
    @ObservedObject private var aim = ProductionAim.shared
    @State private var aimed: String?
    static let ranges: [DashRange] = [.day, .week, .month]

    var body: some View {
        ProductionBoard(state: state, range: $window.range, actions: ProductionActions(
            open: { SafeLink.open($0, for: .datadog) }, snooze: { prod.snooze() }, unsnooze: { prod.unsnooze() },
            setup: { prod.open() }, retry: { window.refresh() }, numbers: { AnyView(ProductionNumbers(prod: prod)) }), aimed: aimed)
            .onAppear {
                if !Self.ranges.contains(window.range) { window.range = .day }
                reads(window.visible); follow()
            }
            .onDisappear { reads(false) }
            .onChange(of: window.visible) { _, seen in reads(seen); follow() }
            .onChange(of: aim.wish) { follow() }
            .onChange(of: window.range) { _, next in page.setRange(next.prodRange) }
    }

    /// "Open the alert" in the notch.
    private func follow() { if window.visible, aim.wish != nil { aimed = aim.take() } }

    private func reads(_ on: Bool) {
        guard on else { page.setOpen(false); app.close(); return }
        page.setRange(window.range.prodRange); page.setOpen(true)
        app.days = 1            // the versions' shares are of the last 24 hours, whatever the chart shows
        app.open()
    }

    private var state: ProductionState {
        let snap = prod.snapshot, now = max(prod.now, snap.monitorsAt)
        let health = BuildsConfig.current?.datadog?.health ?? []
        return .make(.init(
            snapshot: snap, grey: prod.greyReason, snoozedUntil: prod.snoozedUntil,
            timeline: page.timeline(now: now, current: ProdTimelineEntry.triggers(snap.monitors)), page: page.data, pageRange: page.range, server: checks.last.checks.filter(\.id.isServer), limits: launch.config,
            queries: Dictionary(health.map { ($0.label, $0.queries.map(\.query)) }, uniquingKeysWith: { a, _ in a }),
            updates: ProductionUpdates.list(board.updates, channels: board.channelBranches), app: app.data, appDays: app.days,
            signIn: signIn.steps(launch.configState, now: now), range: window.range, query: model.query, now: now))
    }
}

struct ProductionActions {
    var open: (URL) -> Void = { _ in }
    var snooze: () -> Void = {}
    var unsnooze: () -> Void = {}
    var setup: () -> Void = {}
    var retry: () -> Void = {}
    /// The card with every health number, the releases and Watchdog (ProductionNumbers.swift); nil in pictures.
    var numbers: (() -> AnyView)?
}

/// What of the picture the pointer or the keyboard is on.
enum ProductionSpot: Hashable { case bar(Int), release, past(String), floor(String) }

/// The page itself, from plain values.
struct ProductionBoard: View {
    let state: ProductionState
    @Binding var range: DashRange
    let actions: ProductionActions
    /// The alert the page was opened for: it is the one in the headline.
    var aimed: String?
    /// For pictures: what the pointer is on.
    var pointed: ProductionSpot?

    @Environment(\.colorSchemeContrast) private var contrast
    private enum Part: Hashable { case chart, range, tower }
    @State private var bars = ProductionBarsState()
    @State private var spot: ProductionSpot?
    @State private var keyed: ProductionSpot?
    @State private var overRange = false
    @State private var group: String?
    @State private var allCards = false
    @State private var appCard = false
    @State private var showsNumbers = false
    @FocusState private var focus: Part?
    /// The focus came with a press of the mouse, and no key was used since.
    @State private var isQuiet = false

    private var isBad: Bool { state.cards.contains { $0.tone == .bad } }
    /// The bars have made room for the one with the lantern. It follows `isBad` one turn of the loop later: by then the new words are laid out.
    @State private var isAside: Bool?
    private var isAlarm: Bool { isAside ?? isBad }
    private var isSnoozed: Bool { state.snoozedUntil != nil }
    private var words: ProductionChartWords { ProductionChartWords(chart: state.chart) }

    private var look: ProductionScene.Look {
        let lamp: ProductionScene.Lamp = switch state.health { case .fine: .well; case .look: .look; case .bad: .bad; case .unknown: .unknown }
        return .init(lamp: lamp, hasHost: isBad, isSnoozed: isBad && isSnoozed,
                     quayFog: !state.chart.source.hasData && state.chart.source != .reading, towerFog: !state.monitors.hasData && state.monitors != .reading)
    }
    /// While something is searched for, every floor stays and those without a match are dim.
    private var floors: [ProductionState.Group] {
        guard state.monitors.hasData else { return [] }
        return ProductionFloors(state.query.isEmpty ? state.groups : ProductionState.makeGroups(state.count.list)).groups
    }
    private var matches: Set<String>? { state.query.isEmpty ? nil : Set(state.groups.flatMap { $0.monitors.map { "\($0.id)" } }) }

    var body: some View {
        PageFrame { room in
            let at = ProductionPlace(room), all = floors, steps = ProductionSteps(state.chart, past: state.past, place: at)
            picture(at, bars.chart.map { ProductionSteps($0, past: state.past, place: at) } ?? steps, all)
            pointing(at, steps)
            quayWords(at, steps)
            tower(at, all)
            figures(at)
            verdict(at)
            PageGround().frame(width: room.w, height: room.h - at.ground).placed(0, at.ground)
            lists(room).placed(0, at.ground + 7)
            PageFoot(text: footer, isBig: room.isBig).placed(room.pad, room.h - room.pick(30, 22))
            PageTagLayer(tag: tag(at, steps, all), width: room.w).frame(width: room.w, height: room.h)
        }
        .onAppear { if bars.chart == nil { bars.chart = state.chart }; isAside = isBad }
        .onChange(of: isBad) { _, now in PageStart.next { isAside = now } }
        .onChange(of: state.chart) { old, next in
            PageStart.next { withAnimation(.pageTurn) { bars.take(next, isNewRange: abs((old.to - old.from) - (next.to - next.from)) > 60) } }
        }
        .onChange(of: focus) { _, now in
            isQuiet = now != nil && PageFocus.isByMouse
            switch now {
            case _ where isQuiet: keyed = nil
            case .chart: keyed = state.chart.values.isEmpty ? nil : .bar(state.chart.values.count - 1)
            case .tower: keyed = floors.first.map { .floor($0.name) }
            default: keyed = nil
            }
        }
    }

    // MARK: The picture

    @ViewBuilder private func picture(_ at: ProductionPlace, _ steps: ProductionSteps, _ all: [ProductionState.Group]) -> some View {
        let room = at.room, now = pointed ?? spot ?? keyed
        PageLampSky(room: room, at: CGPoint(x: at.tower, y: at.lamp), lamp: ProductionScene.light(look.lamp))
        PageMast(top: at.lamp - 27 * at.half / 26, x: at.tower)
        PageStill(scene: ProductionScene(place: at, look: look), water: at.water - DK.bar).frame(width: room.w, height: at.ground - DK.bar).placed(0, DK.bar)
        // He comes up from behind the quay.
        ZStack(alignment: .topLeading) {
            Color.clear
            if isAlarm { ProductionHost(place: at, isSnoozed: isSnoozed).transition(Motion.reduce ? .opacity : .offset(y: 24 * at.host)) }
        }
        .frame(width: room.w, height: at.floor + room.pick(8, 6)).clipped().allowsHitTesting(false).accessibilityHidden(true).animation(.pageTurn, value: isAlarm)
        PageCalm(room: room, top: at.floor + 5, width: at.quayEnd - 8, height: at.ground - at.floor - 4)
        ProductionWindows(floors: all, place: at, isAlarm: isBad, isFresh: state.monitors.isFresh, match: matches, over: { if case .floor(let n) = now { n } else { nil } }()).equatable()
            .frame(width: room.w, height: at.ground).id(windowsLook).transition(.opacity).animation(.pageLight, value: windowsLook)
        let row = ProductionBars(steps: steps, before: bars.before.map { ProductionSteps($0, past: [], place: at) }, turns: bars.turns, from: at.start(isAlarm), home: at.start(isAlarm), to: at.end, floor: at.floor, height: at.ground, isBig: room.isBig,
                                 turnGoal: bars.turnGoal, turnAt: bars.turnGoal, slideGoal: bars.slideGoal, slideAt: bars.slideGoal, ledger: bars.ledger, numbers: steps.numbers)
        ZStack(alignment: .topLeading) {
            row.equatable()
            ProductionBarMark(bars: row, over: { if case .bar(let i) = now { i } else { nil } }())
        }
        .frame(width: room.w).opacity(state.chart.source.isFresh ? 1 : 0.55).animation(.pageTurn, value: isAlarm)
    }
    /// The windows fade when a monitor changes, and not when the window's size does.
    private var windowsLook: String { state.count.list.filter { $0.status != "OK" }.map { "\($0.id)\($0.status)" }.joined() + "\(isBad)" }

    /// Takes the pointer and the keys for the bars, the release and the marks of past alerts.
    private func pointing(_ at: ProductionPlace, _ steps: ProductionSteps) -> some View {
        let x0 = at.start(isAlarm), w = at.end - x0, top = at.floor - max(steps.limit, steps.heights.max() ?? 0, steps.releaseHeight, 40) - 4, n = steps.heights.count
        func find(_ p: CGPoint) -> ProductionSpot? {
            guard n > 0 else { return nil }
            let x = p.x, y = p.y + top
            if y > at.floor {
                let near = zip(steps.past, pastShown).map { mark, id in (id, ProductionBars.past(mark, from: 0, width: w, floor: at.floor, isBig: at.room.isBig)) }.filter { x > $0.1.minX - 10 && x < $0.1.maxX + 10 }
                return near.min { abs($0.1.midX - x) < abs($1.1.midX - x) }.map { .past($0.0) }
            }
            let i = Int(x / w * CGFloat(n))
            guard x >= 0, (0..<n).contains(i) else { return nil }
            if steps.release >= 0, abs(x - w * steps.release) < 5, y > at.floor - steps.releaseHeight, y < at.floor - steps.heights[i] - 6 { return .release }
            return y > at.floor - max(40, steps.heights[i]) - 4 ? .bar(i) : nil
        }
        return Color.clear.contentShape(Rectangle())
            .onContinuousHover { phase in
                var next: ProductionSpot?
                if case .active(let p) = phase { next = find(p) }
                if next != spot { spot = next }
            }
            .onTapGesture { p in act(find(p)) }
            .frame(width: w, height: at.floor + 20 - top)
            .focusable(n > 0).focused($focus, equals: .chart).focusEffectDisabled()
            // Around the words of the limit and of the days too: no line goes through them.
            .pageRing(focus == .chart && !isQuiet, out: 8, top: steps.limit > 0 ? 24 : 8, bottom: at.ground - at.floor - 25)
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                guard n > 0 else { return .ignored }
                isQuiet = false
                let i = if case .bar(let i) = keyed { i + (press.key == .leftArrow ? -1 : 1) } else { n - 1 }
                keyed = .bar(min(max(i, 0), n - 1))
                return .handled
            }
            .onKeyPress(.return) { act(keyed); return .handled }
            .accessibilityElement(children: .ignore).accessibilityLabel(state.chart.title).accessibilityValue(words.spoken).accessibilityChartDescriptor(words)
            .accessibilityChildren {
                ForEach(state.chart.values.indices, id: \.self) { i in let b = words.bar(i); Rectangle().accessibilityLabel("\(b.title), \(b.line)") }
                ForEach(state.past) { p in Rectangle().accessibilityLabel(pastSpoken(p)).accessibilityAddTraits(.isButton).accessibilityAction { if let url = p.url { actions.open(url) } } }
            }
            .placed(x0, top)
    }
    /// The alerts that have a mark under the quay, in the marks' order.
    private var pastShown: [String] { state.past.filter { $0.at >= state.chart.from && $0.at <= state.chart.to }.map(\.id) }

    private func act(_ s: ProductionSpot?) {
        switch s {
        case .release: if let url = state.chart.marks.last?.url { actions.open(url) }
        case .past(let id): if let url = state.past.first(where: { $0.id == id })?.url { actions.open(url) }
        case .floor(let name): group = name
        default: break
        }
    }

    private func tag(_ at: ProductionPlace, _ steps: ProductionSteps, _ all: [ProductionState.Group]) -> PageTag? {
        let x0 = at.start(isAlarm), w = at.end - x0
        switch pointed ?? spot ?? (focus == nil ? nil : keyed) {
        case .bar(let i) where state.chart.values.indices.contains(i) && steps.heights.indices.contains(i):
            let b = words.bar(i)
            return PageTag(title: b.title, line: b.line, tone: words.isOver(i) ? .failed : nil, at: CGPoint(x: x0 + w * (CGFloat(i) + 0.5) / CGFloat(steps.heights.count), y: at.floor - max(steps.heights[i], 6)))
        case .release:
            let all = Array(state.chart.marks.suffix(12).reversed())
            guard let m = all.first else { return nil }
            return PageTag(title: words.release(m), line: all.dropFirst().map(words.release).joined(separator: "\n"), at: CGPoint(x: x0 + w * steps.release, y: at.floor - steps.releaseHeight))
        case .past(let id):
            guard let p = state.past.first(where: { $0.id == id }), let i = pastShown.firstIndex(of: id), steps.past.indices.contains(i) else { return nil }
            return PageTag(title: p.title, line: "Past alert, \(when(p.at)), " + (p.lasted.map { "lasted \(AlertHistory.duration($0))" } ?? "length not seen"), at: CGPoint(x: x0 + w * steps.past[i].x, y: at.floor))
        case .floor(let name) where group == nil:
            guard let i = all.firstIndex(where: { $0.name == name }) else { return nil }
            let g = all[i], n = g.monitors.count, high = g.monitors.filter { $0.status == "Alert" }.count
            let state = g.tone == .done ? (n == 1 ? "Its monitor is fine" : "All \(n) monitors are fine") : high > 0 ? "\(high) of \(n) monitors \(high == 1 ? "is" : "are") over \(high == 1 ? "its" : "their") limit" : ProductionState.sentence(g.word)
            return PageTag(title: Self.shown(g.name), line: state + "\n" + (lastGood.map { "As of \(DKSource.clock($0))" } ?? "Press to see each one"), tone: high > 0 ? .failed : nil, at: CGPoint(x: at.tower, y: at.floorsTop + at.floorHeight(all.count) * CGFloat(i)), end: at.namesX - 4)
        default: return nil
        }
    }

    // MARK: Words on the quay

    private var chartNote: String { words.name.lowercased() + (Self.isOne(state.chart.source, state.pastSource) ? " and past alerts" : "") }

    @ViewBuilder private func quayWords(_ at: ProductionPlace, _ steps: ProductionSteps) -> some View {
        let room = at.room, big = room.isBig, x0 = at.start(isAlarm), chart = state.chart, drawn = chart.source.hasData && !steps.heights.isEmpty
        let high = drawn ? steps.words : room.pick(120, 60), isApart = drawn && steps.words > steps.limit + 1 && steps.limit > 0
        HStack(spacing: 0) {
            Text(words.name).font(.page(big ? 13 : 12.5, 600)).foregroundStyle(PageInk.strong).fixedSize().accessibilityAddTraits(.isHeader)
            ranges.padding(.leading, 2)
            if isApart || drawn && !chart.source.isFresh {
                HStack(spacing: 12) {
                    if isApart, let l = chart.limit { limitWords("Alert above \(words.number(l))", big) }
                    if drawn, !isSaid(chart.source, byDatadog: true) { DKSourceNote(chart.source, what: chartNote, retry: again(chart.source)) }
                }.padding(.leading, 8)
            }
        }
        .frame(height: 22).contentShape(Rectangle()).onHover { overRange = $0 }
        .placed(x0, at.floor - high - room.pick(50, 37)).animation(.pageTurn, value: isAlarm)
        if !drawn {
            VStack(alignment: .leading, spacing: 0) { note(chart.source, chartNote, byDatadog: true, isBig: big) }
            .frame(maxWidth: 460, alignment: .leading).placed(x0, at.floor - high - room.pick(22, 12))
        } else {
            if steps.limit > 0, !isApart, let l = chart.limit { limitWords("Alert above \(words.number(l))", big).placed(x0, at.floor - steps.limit - room.pick(19, 17)).allowsHitTesting(false).animation(.pageTurn, value: isAlarm) }
            else if steps.limit == 0, let l = chart.limit { limitWords("Alert above \(words.number(l)), higher than this chart", big).placed(x0, at.floor - high - room.pick(24, 17)).allowsHitTesting(false) }
            if chart.gaps {
                axis("Some of this time had no numbers, so a bar\u{2019}s time is not exact", big).placed(x0, at.times).allowsHitTesting(false)
            } else {
                releaseWords(at, steps, x0)
                Group {
                    if let x = Self.pastWord(steps, at, from: x0) { Text(Self.pastName).font(.page(Self.pastSize(at))).foregroundStyle(PageInk.axis).fixedSize().frame(height: 14).placed(x, at.word - at.times) }
                    axis(words.time(chart.from), big).placed(x0, 0)
                    ForEach(1..<4, id: \.self) { i in axis(words.time(chart.from + (chart.to - chart.from) * Double(i) / 4), big).placedMiddle(x0 + (at.end - x0) * CGFloat(i) / 4, 0) }
                }
                .offset(y: at.times).id(range).transition(.opacity).animation(.pageTurn, value: isAlarm).animation(.pageWords, value: range).allowsHitTesting(false).accessibilityHidden(true)
            }
            Text("Now").font(.page(big ? 12 : 11.5, 600)).foregroundStyle(PageInk.strong).fixedSize().placedRight(at.end, at.times).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
    /// Says what the red marks are, on their own line; without marks there is no word.
    static let pastName = "Past alerts"
    private static func pastSize(_ at: ProductionPlace) -> CGFloat { at.room.pick(11, 10.5) }
    static func pastWide(_ at: ProductionPlace) -> CGFloat { DKFit.width(pastName, pastSize(at), .medium) + 1 }
    static func pastWord(_ steps: ProductionSteps, _ at: ProductionPlace, from: CGFloat) -> CGFloat? {
        guard !steps.past.isEmpty else { return nil }
        return ProductionBars.word(steps.past.map { ProductionBars.past($0, from: from, width: at.end - from, floor: at.floor, isBig: at.room.isBig) }, wide: pastWide(at), from: from, to: at.end)
    }
    private func limitWords(_ text: String, _ big: Bool) -> some View { axis(text, big) }
    private func axis(_ text: String, _ big: Bool) -> some View { Text(text).font(.page(big ? 12 : 11.5)).foregroundStyle(PageInk.axis).fixedSize().frame(height: 14) }

    /// The newest release at the head of its line: it ends at the line, or at the last bar when the line is close to that.
    @ViewBuilder private func releaseWords(_ at: ProductionPlace, _ steps: ProductionSteps, _ x0: CGFloat) -> some View {
        if let m = state.chart.marks.last, steps.release >= 0 {
            let text = words.release(m), big = at.room.isBig, wide = DKFit.width(text, big ? 12 : 11.5, .regular) + 2, x = x0 + (at.end - x0) * steps.release
            let left = isAlarm ? max(x + 4 - wide, x0) : min(max(x - wide / 2, x0), at.end - wide)
            Button { act(.release) } label: { Text(text).font(.page(big ? 12 : 11.5)).foregroundStyle(isWorse ? PageInk.need : PageInk.label).fixedSize().frame(height: 14).padding(4).contentShape(Rectangle()) }
                .buttonStyle(.plain).onHover { spot = $0 ? .release : nil }.disabled(m.url == nil)
                .accessibilityLabel("Last release: \(text)")
                .placed(left - 4, at.floor - steps.releaseHeight - 24).animation(.pageTurn, value: isAlarm)
        }
    }
    /// Something got worse since a release.
    private var isWorse: Bool { state.cards.contains { $0.id.hasPrefix("d") } }

    /// The time the bars show. The other two appear beside it under the pointer or with the keyboard on it.
    private static let spans: [(range: DashRange, name: String)] = [(.day, "24 hours"), (.week, "7 days"), (.month, "30 days")]
    private var ranges: some View {
        let open = overRange || focus == .range && !isQuiet
        // The chosen one comes first, so it never moves when the others appear.
        let shown = Self.spans.filter { $0.range == range } + (open ? Self.spans.filter { $0.range != range } : [])
        return HStack(spacing: 2) {
            ForEach(shown, id: \.range) { s in rangeChip(s.range, s.name, open).compositingGroup().transition(.opacity) }
        }
        .animation(.dashSnappy, value: open)
        .focusable().focused($focus, equals: .range).focusEffectDisabled().pageRing(focus == .range && !isQuiet, radius: 8, out: 0)
        .onKeyPress(characters: .decimalDigits) { press in
            guard let k = Int(press.characters), (1...3).contains(k) else { return .ignored }
            isQuiet = false; range = Self.spans[k - 1].range
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            isQuiet = false
            let i = (Self.spans.firstIndex { $0.range == range } ?? 0) + (press.key == .leftArrow ? -1 : 1)
            range = Self.spans[min(max(i, 0), Self.spans.count - 1)].range
            return .handled
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Time shown")
    }

    private func rangeChip(_ r: DashRange, _ name: String, _ open: Bool) -> some View {
        let isOn = r == range
        return Button { withAnimation(.dashSnappy) { range = r } } label: {
            HStack(spacing: 5) { Text(name).font(.page(12, isOn ? 600 : 500)).fixedSize(); if isOn { PageChevron(isOpen: open) } }
                .foregroundStyle(isOn ? PageInk.label : PageInk.axis)
                .padding(.horizontal, 8).frame(height: 22)
                .background(isOn && open ? PageInk.chip : Color.clear, in: .rect(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: The lighthouse

    @ViewBuilder private func tower(_ at: ProductionPlace, _ all: [ProductionState.Group]) -> some View {
        let big = at.room.isBig, h = at.floorHeight(all.count), left = at.tower - at.half
        VStack(spacing: 0) {
            ForEach(all) { g in
                let n = g.monitors.count, high = g.monitors.filter { $0.status == "Alert" }.count, warn = g.tone == .waiting, dim = matches.map { m in !g.monitors.contains { m.contains("\($0.id)") } } ?? false
                Button { group = g.name } label: {
                    HStack(spacing: 0) {
                        Color.clear.frame(width: at.namesX - left)
                        HStack(spacing: 4) {
                            ProductionName(Self.shown(g.name)).font(.page(big ? 12.5 : 11.5, high > 0 || warn ? 600 : 400)).foregroundStyle(high > 0 ? PageInk.bad : warn ? PageInk.need : PageInk.label).layoutPriority(-1)
                            Text(high > 0 ? "\(high) of \(n)" : "\(n)").font(.page(big ? 12.5 : 11.5, high > 0 ? 600 : 400)).foregroundStyle(high > 0 ? PageInk.bad : PageInk.quiet).fixedSize()
                        }
                        .frame(width: at.namesWidth, alignment: .leading)
                    }
                    .frame(height: at.room.pick(17, 10) + 8).pageRing(focus == .tower && keyed == .floor(g.name), radius: 6, out: 2).frame(height: h, alignment: .top).contentShape(Rectangle()).opacity(dim ? 0.35 : 1)
                }
                .buttonStyle(.plain)
                .onHover { spot = $0 ? .floor(g.name) : spot == .floor(g.name) ? nil : spot }
                .accessibilityLabel("\(Self.shown(g.name)), \(n) \(n == 1 ? "monitor" : "monitors"), \(g.word)")
                .popover(isPresented: Binding(get: { group == g.name }, set: { if !$0 && group == g.name { group = nil } }), arrowEdge: .leading) {
                    ProductionMonitorCard(group: g, now: state.now) { m in if let url = DatadogConfig.monitorURL(site: BuildsConfig.current?.datadog?.site ?? "", id: m.id) { actions.open(url) } }
                }
            }
        }
        .focusable(!all.isEmpty).focused($focus, equals: .tower).focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            isQuiet = false
            let i = all.firstIndex { keyed == .floor($0.name) }.map { $0 + (press.key == .upArrow ? -1 : 1) } ?? 0
            keyed = .floor(all[min(max(i, 0), all.count - 1)].name)
            return .handled
        }
        .onKeyPress(.return) { act(keyed); return .handled }
        .accessibilityElement(children: .contain).accessibilityLabel("Monitors, \(state.count.words)")
        .placed(left, at.floorsTop - 4)
        // What could not be read says so on the tower itself; the headline has the reason.
        if !state.monitors.hasData, state.monitors != .reading {
            Text("Not known").font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.quiet).fixedSize().placed(at.namesX, (at.lamp + at.floor) / 2 - 8).help(state.monitors.reason ?? "")
        } else if state.monitors.hasData, all.isEmpty {
            Text("No monitor").font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.quiet).fixedSize().placed(at.namesX, (at.lamp + at.floor) / 2 - 8)
        }
    }

    // MARK: Healthy or not

    private func verdict(_ at: ProductionPlace) -> some View {
        let room = at.room, big = room.isBig, cards = ProductionAim.ordered(state.cards, aimed: aimed), c = cards.first, wide = room.pick(620, 376)
        return VStack(alignment: .leading, spacing: 0) {
            if let c {
                let over = Self.over(c.over)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(over.what).font(.page(big ? 14.5 : 13, 650)).foregroundStyle(PageInk.strong)
                    if !over.rest.isEmpty { Text(over.rest).font(.page(big ? 13 : 12)).foregroundStyle(PageInk.line) }
                    if let snoozed { Text(snoozed).font(.page(big ? 13 : 12)).foregroundStyle(PageInk.line).padding(.leading, 6) }
                    if cards.count > 1 {
                        PageLink("and \(cards.count - 1) more", isBig: big, isInline: true) { allCards = true }.padding(.leading, 6)
                            .accessibilityLabel("\(cards.count - 1) more to look at, show all")
                            .popover(isPresented: $allCards, arrowEdge: .bottom) { allCardsList }
                    }
                }
                .fixedSize().frame(height: big ? 18 : 16, alignment: .leading).padding(.bottom, big ? 3 : 2)
            } else if state.health == .unknown, !state.monitors.isFresh, state.monitors != .reading, case .failed = state.monitors {
                DKSourceNote(state.monitors, what: "production", place: .headline, retry: actions.retry).frame(height: 24).padding(.bottom, 4)
            } else if case .old = state.monitors {
                DKSourceNote(state.monitors, what: "production", place: .headline, retry: actions.retry).frame(height: 24).padding(.bottom, 4)
            }
            ProductionName(c?.title ?? title).font(.page(big ? 28 : 21, 600)).tracking(big ? -0.5 : -0.3)
                .foregroundStyle(c?.tone == .look || c == nil && state.health == .look ? PageInk.need : PageInk.strong)
                .frame(height: big ? 34 : 26).frame(maxWidth: at.tower - at.half - room.pad - 40, alignment: .leading)
                .help(c == nil ? "" : "\(c!.title)\n\(state.title). \(state.detail)").accessibilityAddTraits(.isHeader)
            Text(line(c)).font(.page(big ? 15 : 13)).foregroundStyle(PageInk.line).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, big ? 1 : 0.5).padding(.top, big ? 4 : 2).frame(maxWidth: wide, alignment: .leading).help(c?.detail ?? state.detail)
            ViewThatFits(in: .horizontal) { buttons(c, room, "Open the "); buttons(c, room, "Open ") }.frame(maxWidth: wide, alignment: .leading).padding(.top, big ? 16 : 10)
        }
        .animation(.easeInOut(duration: 0.15), value: c?.id)
        .placed(room.pad, room.pick(76, 62))
    }
    private var title: String { state.monitors == .reading && state.health == .unknown ? "Reading production" : state.isOff ? "Production is not connected" : state.title }
    /// "Production for 9 min": what it is, and since when.
    static func over(_ s: String) -> (what: String, rest: String) {
        for part in [" for ", ", "] { if let r = s.range(of: part) { return (String(s[..<r.lowerBound]), String(s[r.upperBound...])) } }
        return (s, "")
    }
    private func line(_ c: ProductionState.Card?) -> String {
        var out = c?.detail ?? (state.health == .fine ? state.count.words : state.detail)
        // The alert of the bars themselves: how high they are now, against its limit.
        if let c, c.tone == .bad, state.chart.unit == "%", let limit = state.chart.limit, let last = state.chart.values.last, last > limit, c.detail.contains("Limit \(limit.formatted())%.") {
            out = "\(words.number(last)) of requests fail. Limit \(limit.formatted())%."
        }
        return [out, c == nil ? snoozed.map { $0 + "." } ?? "" : ""].filter { !$0.isEmpty }.joined(separator: " ")
    }
    private var snoozed: String? { state.snoozedUntil.map { "Alerts are snoozed until \(DKSource.clock($0))" } }

    private func buttons(_ c: ProductionState.Card?, _ room: PageRoom, _ open: String) -> some View {
        let h = room.pick(34, 32)
        return HStack(spacing: 8) {
            if let c, let url = c.url { Button(c.open.replacing("Open the ", with: open)) { actions.open(url) }.buttonStyle(.page(main: true, h)).accessibilityLabel("\(c.open): \(c.title)") }
            if let c, let url = c.release { Button(open + "release") { actions.open(url) }.buttonStyle(.page(h)).accessibilityLabel("Open the release") }
            if state.needsSetup { Button("Open setup", action: actions.setup).buttonStyle(.page(main: true, h)) }
            if isSnoozed { Button("End snooze", action: actions.unsnooze).buttonStyle(.page(h)) }
            else if state.canSnooze { Button("Snooze 1 h", action: actions.snooze).buttonStyle(.page(h)).help("AI Notch stops showing alerts for an hour. Datadog is not changed.") }
            if let numbers = actions.numbers, !state.isOff {
                Button("All numbers") { showsNumbers = true }.buttonStyle(.page(h)).help("Every health number over the range, each release's effect on them, and Watchdog")
                    .popover(isPresented: $showsNumbers, arrowEdge: .bottom) { numbers() }
            }
        }
        .fixedSize()
    }

    private var allCardsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(state.cards) { c in
                    HStack(spacing: 10) {
                        if c.tone == .bad { DKMark(.failed, size: 14) } else { DashIconView(icon: .trouble, size: 15, weight: 1.6).foregroundStyle(PageInk.need).accessibilityLabel("Needs a look") }
                        VStack(alignment: .leading, spacing: 2) { ProductionName(c.title).font(.dk(.row)).foregroundStyle(DK.ink1); DKWords(c.over).font(.dk(.rowSub)).foregroundStyle(DK.ink3) }.layoutPriority(1)
                        Spacer(minLength: 0)
                        if let url = c.url { DKRowButton("Open", of: c.title, width: 64) { actions.open(url) } }
                    }.frame(height: 46).dkRule(c.id != state.cards.first?.id)
                }
            }.padding(16)
        }.frame(width: 460, height: min(420, CGFloat(state.cards.count) * 46 + 32))
    }

    // MARK: Three figures

    private func figures(_ at: ProductionPlace) -> some View {
        let big = at.room.isBig, isHigh = state.chart.limit.flatMap { l in state.errors.value.flatMap { Double($0.filter { $0.isNumber || $0 == "." }) }.map { $0 > l } } ?? false
        return HStack(alignment: .top, spacing: big ? 36 : 22) {
            figure(state.errors.value, "server errors, \(Self.span(state.errors.minutes))", help: state.errors.help, isBad: isHigh && state.chart.unit == "%", big)
            figure(state.reply.value, "slowest 5%, \(Self.span(state.reply.minutes))", help: state.reply.help, big)
            figure(state.people.map { $0.formatted() }, "people, 24 h", help: "People who used the app in the last 24 hours" + (state.people == nil ? ". Not read yet" : ""), big)
        }
        .placedRight(at.end, at.room.pick(182, 122))
    }
    private static func span(_ minutes: Int) -> String { minutes % 60 == 0 && minutes > 0 ? "\(minutes / 60) h" : "\(minutes) min" }
    private func figure(_ value: String?, _ name: String, help: String, isBad: Bool = false, _ big: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value ?? "\u{2013}").font(.page(big ? 20 : 16, 600)).tracking(-0.2).foregroundStyle(value == nil ? PageInk.quiet : isBad ? PageInk.bad : PageInk.strong).frame(height: big ? 25 : 21)
            Text(name).font(.page(big ? 12 : 11.5)).foregroundStyle(PageInk.axis).frame(height: 15)
        }
        .fixedSize().contentShape(Rectangle()).help(help)
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(value ?? "Not known").accessibilityHint(help)
    }

    // MARK: The lists

    private func lists(_ room: PageRoom) -> some View {
        let c = room.columns((440, 304), (420, 300))
        return PageLists(room: room, top: ProductionPlace(room).ground, spacing: c.gap) {
            signInList(room).frame(width: c.a, alignment: .topLeading)
            pastList(room).frame(width: c.b, alignment: .topLeading)
            versionList(room).frame(width: c.c, alignment: .topLeading)
        }
    }
    /// Reading again helps only where something was read before or can be.
    private func again(_ s: DKSource) -> (() -> Void)? { if case .off = s { return nil }; return actions.retry }
    /// The page's first line says that production could not be read, or how old it is.
    private var isNoted: Bool {
        switch state.monitors {
        case .old: state.cards.isEmpty
        case .failed: state.cards.isEmpty && state.health == .unknown
        default: false
        }
    }
    /// That line speaks for this source too: its cause is the same, or it is the same service. A section speaks only for itself.
    private func isSaid(_ s: DKSource, byDatadog: Bool) -> Bool {
        if state.isOff, case .off(let top) = state.monitors, case .off(let own) = s { return own == top }
        guard isNoted else { return false }
        switch (state.monitors, s) {
        case (.failed(let top, _), .failed(let own, _)): return byDatadog || own == top || ["network", "offline", "internet"].contains(where: top.lowercased().contains)
        case (_, .old): return true
        default: return false
        }
    }
    /// Two sections that failed for one reason say it in the first of them.
    private static func isOne(_ a: DKSource, _ b: DKSource) -> Bool { if case .failed(let x, _) = a, case .failed(let y, _) = b { x == y } else { false } }
    /// What a section says of its source: nothing when it was said already.
    @ViewBuilder private func note(_ s: DKSource, _ what: String, byDatadog: Bool, isBig: Bool, saidBefore: Bool = false) -> some View {
        let isQuiet = saidBefore || isSaid(s, byDatadog: byDatadog)
        if !isQuiet {
            DKSourceNote(s, what: what, retry: again(s))
            if !s.hasData, let why = s.reason, why != state.detail || !isNoted { quiet(why, isBig).padding(.top, 4) }
        } else if !s.hasData { quiet("Not known", isBig).help(s.reason ?? "") }
    }
    /// Numbers of an earlier read stand back.
    private func age(_ s: DKSource) -> Double { s.isFresh || contrast == .increased ? 1 : 0.62 }
    /// "sign in" of a monitor's tag is a noun here, as in the list below.
    static func shown(_ name: String) -> String { name.hasPrefix("Sign in") ? "Sign-in" + name.dropFirst(7) : name }
    private var lastGood: Double? { switch state.monitors { case .old(let at): at; case .failed(_, let at): at; default: nil } }
    private var nothing: String { "Nothing here matches \u{201C}\(state.query)\u{201D}." }
    private func quiet(_ text: String, _ big: Bool) -> some View { Text(text).font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.quiet).fixedSize(horizontal: false, vertical: true) }

    private func signInList(_ room: PageRoom) -> some View {
        let big = room.isBig, s = state.signIn
        return VStack(alignment: .leading, spacing: 0) {
            PageHeading(title: "Sign-in", note: "last 24 hours", total: s.getIn.map { "\(ProductionState.percent($0)) get in" }, isBig: big)
                .help([s.steps.first.map { "Follows the same \($0.people.formatted()) people from step to step" }, s.source.text("sign-in")].compactMap { $0 }.joined(separator: "\n"))
            if let problem = s.problem { quiet(problem, big).padding(.bottom, 6) }
            if !s.source.isFresh, !(isSaid(s.source, byDatadog: false) && s.source.hasData) {
                VStack(alignment: .leading, spacing: 0) { note(s.source, "sign-in" + (Self.isOne(s.source, state.usage.people) ? " and app versions" : ""), byDatadog: false, isBig: big) }.padding(.bottom, 4)
            }
            ForEach(s.steps) { s in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ProductionName(s.name).font(.page(big ? 13.5 : 12.5)).foregroundStyle(PageInk.row)
                    Spacer(minLength: 8)
                    if s.lost > 0 { Text("\(s.lost.formatted()) gave up").font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.quiet).fixedSize().padding(.trailing, 10) }
                    Text(s.people.formatted()).font(.page(big ? 13.5 : 12.5, 550)).foregroundStyle(PageInk.row).fixedSize().frame(minWidth: big ? 52 : 44, alignment: .trailing)
                    Text(ProductionState.percent(s.share)).font(.page(big ? 13.5 : 12.5, 600)).foregroundStyle(PageInk.strong).fixedSize().frame(minWidth: big ? 54 : 46, alignment: .trailing)
                }
                .frame(height: big ? 40 : 33).overlay(alignment: .bottom) { PageRowBar(share: s.share, isBig: big) }
                .accessibilityElement(children: .ignore).accessibilityLabel(s.name)
                .accessibilityValue("\(s.people) people, \(ProductionState.percent(s.share))" + (s.lost > 0 ? ", \(s.lost) gave up" : ""))
            }
            .opacity(age(s.source))
        }
    }

    private func pastList(_ room: PageRoom) -> some View {
        let big = room.isBig, known = state.pastSource.hasData
        return VStack(alignment: .leading, spacing: 0) {
            PageHeading(title: "Past alerts", note: ProductionState.rangeWords(state.range), total: known && state.past.count > 6 ? "\(state.past.count)" : nil, isBig: big).help(state.pastSource.text("past alerts") ?? "")
            if known {
                if state.past.isEmpty {
                    quiet(!state.query.isEmpty ? nothing : "No alerts in the \(ProductionState.rangeWords(state.range)).", big).padding(.top, 4)
                    if state.query.isEmpty, state.range == .day { PageLink("Show 7 days", isBig: big) { range = .week }.padding(.top, big ? 6 : 2) }
                } else {
                    LazyVStack(spacing: 0) { ForEach(state.past) { pastRow($0, big) } }.opacity(age(state.pastSource))
                    quiet(summary, big).padding(.top, big ? 6 : 3).help(state.longest.map { "The longest took \(AlertHistory.duration($0))" } ?? "")
                }
            }
            note(state.pastSource, "past alerts", byDatadog: true, isBig: big, saidBefore: Self.isOne(state.chart.source, state.pastSource)).padding(.top, known ? 6 : 0)
        }
    }
    private func pastRow(_ p: ProductionState.Past, _ big: Bool) -> some View {
        Button { if let url = p.url { actions.open(url) } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                ProductionName(p.title).font(.page(big ? 13.5 : 12.5)).foregroundStyle(PageInk.row)
                Spacer(minLength: 10)
                Text(when(p.at)).font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.quiet).fixedSize()
                Text(p.lasted.map { AlertHistory.duration($0) } ?? "not seen").font(.page(big ? 13.5 : 12.5, p.lasted == nil ? 400 : 500)).foregroundStyle(p.lasted == nil ? PageInk.quiet : PageInk.label).fixedSize()
                    .frame(minWidth: big ? 72 : 70, alignment: .trailing).help(p.lasted == nil ? "Its end was not seen" : "")
            }
            .frame(height: big ? 40 : 33)
        }
        .buttonStyle(PageRowStyle(isOver: spot == .past(p.id), out: 10)).disabled(p.url == nil)
        .accessibilityLabel(pastSpoken(p)).accessibilityHint("Opens it in Datadog")
    }
    private func pastSpoken(_ p: ProductionState.Past) -> String { "\(p.title), \(when(p.at)), \(p.lasted.map { "lasted \(AlertHistory.duration($0))" } ?? "length not seen")" }

    private var summary: String {
        let n = state.past.count, count = n < 10 ? ["", "", "Both", "All three", "All four", "All five", "All six", "All seven", "All eight", "All nine"][n] : "All \(n)"
        return (n == 1 ? "It is over" : "\(count) are over") + (state.pastCut ? ". Only the newest \(ProdTimeline.showMost) events are read." : "")
    }
    /// A clock for today, with the day before it for the days before.
    private func when(_ at: Double) -> String {
        let d = Date(timeIntervalSince1970: at), clock = ClockTime.at(at)
        if Calendar.current.isDate(d, inSameDayAs: Date(timeIntervalSince1970: state.now)) { return clock }
        return (state.now - at < 6 * 86_400 ? d.formatted(.dateTime.weekday(.abbreviated)) : d.formatted(.dateTime.day().month(.abbreviated))) + ", " + clock
    }

    private func versionList(_ room: PageRoom) -> some View {
        let big = room.isBig, u = state.usage
        return VStack(alignment: .leading, spacing: 0) {
            PageHeading(title: "App versions", note: u.people.hasData && !u.versions.isEmpty ? "share of people" : "", isBig: big).help(["Share of people, \(u.span)", u.people.text("app versions")].compactMap { $0 }.joined(separator: "\n"))
            if u.people.hasData {
                if u.versions.isEmpty { quiet("Nobody used the app in the \(u.span).", big).padding(.vertical, 4) }
                ForEach(u.versions) { versionRow($0, big) }.opacity(age(u.people))
            }
            note(u.people, "app versions", byDatadog: false, isBig: big, saidBefore: Self.isOne(state.signIn.source, u.people)).padding(.top, u.people.isFresh || !u.people.hasData ? 0 : 6)
            // The quay names the newest release at its line; without one there, it stands here.
            if state.chart.marks.isEmpty || state.chart.gaps || !state.chart.source.hasData {
                HStack(spacing: 10) {
                    Text("Last release").foregroundStyle(PageInk.quiet).fixedSize()
                    Spacer(minLength: 0)
                    // The name gives way, its time does not.
                    HStack(spacing: 0) {
                        ProductionName(state.last?.label ?? noRelease)
                        if let m = state.last { Text(", " + when(m.at)).fixedSize() }
                    }
                    .foregroundStyle(PageInk.row).layoutPriority(1)
                }
                .font(.page(big ? 12.5 : 11.5)).padding(.top, 8)
            }
            PageLink("Crashes and slow screens", isBig: big) { appCard = true }
                .popover(isPresented: $appCard, arrowEdge: .top) { ProductionAppCard(usage: u) }.padding(.top, big ? 9 : 4)
        }
    }
    private var noRelease: String { state.releasesKnown ? "None in the \(ProductionState.rangeWords(state.range))" : "Not known" }
    private func versionRow(_ v: ProductionState.Version, _ big: Bool) -> some View {
        let calm = v.crashFree.map { String(format: "%.1f%% without a crash", $0) }
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(v.name).font(.page(big ? 13.5 : 12.5)).foregroundStyle(PageInk.row).fixedSize()
            Text(v.note).font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.quiet).lineLimit(1)
            Spacer(minLength: 4)
            Text(ProductionState.percent(v.share)).font(.page(big ? 13.5 : 12.5, 600)).foregroundStyle(PageInk.strong).fixedSize()
        }
        .frame(height: big ? 40 : 33).overlay(alignment: .bottom) { PageRowBar(share: v.share, isBig: big) }.contentShape(Rectangle())
        .help("\(v.people.formatted()) people" + (calm.map { ", \($0)" } ?? ""))
        .accessibilityElement(children: .ignore).accessibilityLabel("\(v.name) \(v.note)").accessibilityValue("\(ProductionState.percent(v.share)) of people" + (calm.map { ", \($0)" } ?? ""))
    }

    private var footer: String {
        let at = state.chart.source.hasData ? state.chart.to : lastGood ?? 0, c = state.count
        return [at > 0 ? "Read from Datadog \(dashAgo(at, now: state.now))" : "", state.monitors.hasData && c.unread > 0 ? "Shows \(c.list.count) of \(c.total) monitors" : ""].filter { !$0.isEmpty }.joined(separator: ".  ")
    }
}
