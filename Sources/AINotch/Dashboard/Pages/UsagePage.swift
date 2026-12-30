import Combine
import NotchCore
import SwiftUI

// The Usage tab. The two limits are bands of light at the top; will the week last stands in the sky; every day is a house on the
// quay as high as its cost, and today's has a floor for every chat; under it the use by chat, by repository, by model and by tool
// (`UsagePicture.swift` is the picture). A switch in the bar has it count money or tokens. It only reads.

struct UsagePage: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @EnvironmentObject private var window: DashboardState
    @State private var span = UsageSpan.fortnight
    @AppStorage(UsageMeasure.key) private var measure = UsageMeasure.cost
    @StateObject private var feed = UsagePageFeed()

    var body: some View {
        UsageBoard(state: model.fixture ? UsagePageFixture.state("normal", span: span, query: model.query, measure: measure) : feed.state, span: $span)
            .onAppear { show(); feed.set(window.visible ? model.sessions : nil) }
            .onDisappear { feed.set(nil) }
            .onChange(of: window.visible) { _, seen in feed.set(seen ? model.sessions : nil) }
            .onChange(of: span) { show() }
            .onChange(of: measure) { show() }
            .onChange(of: model.query) { show() }
    }
    private func show() { feed.show(span: span, query: model.query, measure: measure) }
}

/// Follows the session store while the page is in sight, and publishes only what changed on the page: the store ticks
/// every second, the page once a minute.
@MainActor
final class UsagePageFeed: ObservableObject {
    @Published private(set) var state = UsagePageState.make(.init())
    private weak var sessions: SessionStore?
    private var span = UsageSpan.fortnight, query = "", measure = UsageMeasure.cost
    private var following: AnyCancellable?
    /// Names read from the transcripts of chats that neither the day nor the open chats know.
    private let titles = ChatTitles()
    private var read: [String: String] = [:]

    func set(_ next: SessionStore?) {
        guard let next else { following = nil; return }
        guard following == nil else { return }
        sessions = next
        following = Publishers.Merge4(next.$usage.map { _ in () }, next.$claudeLimits.map { _ in () }, next.$titles.map { _ in () }, next.$now.map { Int($0 / 60) }.removeDuplicates().map { _ in () })
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] in MainActor.assumeIsolated { self?.make() } }
        make()
    }

    func show(span: UsageSpan, query: String, measure: UsageMeasure) { self.span = span; self.query = query; self.measure = measure; if following != nil { make() } }

    private func make() {
        guard let store = sessions else { return }
        let now = store.now, day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        // A chat that is over keeps the name its day was logged under.
        var names = Dictionary(store.dayHistory.lanes(from: day, to: now).map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        for s in store.sessions { names[s.id] = store.title(of: s) }
        let unnamed = store.usage.chats(on: UsageScanner.day(of: now)).filter { names[$0.key] == nil }.compactMapValues(\.path)
        if !unnamed.isEmpty {
            titles.names(in: unnamed) { [weak self] found in MainActor.assumeIsolated { if let self, found != self.read { self.read = found; self.make() } } }
            names.merge(read) { known, _ in known }
        }
        let next = UsagePageState.make(.init(usage: store.usage, limits: store.claudeLimits, names: names, span: span, measure: measure, query: query, now: now))
        if next != state { state = next }
    }
}

/// The page itself, from plain values.
struct UsageBoard: View {
    let state: UsagePageState
    @Binding var span: UsageSpan
    /// For pictures: what the pointer is on.
    var pointed: UsageSpot?

    private enum Part: Hashable { case street, range, chats, repositories }
    private typealias S = UsagePageState
    @State private var street = UsageStreetState()
    @State private var grown = false
    /// What the pointer is on in the picture, the chat it is on in the list, and what the keyboard is on.
    @State private var spot: UsageSpot?
    @State private var listed: String?
    @State private var keyed: UsageSpot?
    @State private var overRange = false
    @State private var allChats = false
    /// Repositories opened or closed by hand; the first two with copies are open.
    @State private var turned: Set<String> = []
    @State private var more = false
    @FocusState private var focus: Part?
    /// The focus came with a press of the mouse, and no key was used since.
    @State private var isQuiet = false
    @Environment(\.dkPicture) private var isPicture
    @Environment(\.colorScheme) private var scheme

    private var known: Bool { state.source.hasData && !state.isEmpty }
    private var measure: UsageMeasure { state.measure }

    var body: some View {
        let rows = chatRows, data = streetData(rows)
        PageFrame { room in
            let at = UsagePlace(room), set = UsageHouses(data, place: at), now = pointed ?? spot ?? keyed
            picture(at, data, now)
            bands(at)
            verdict(at)
            streetWords(at, set)
            pointing(at, set)
            PageGround().frame(width: room.w, height: room.h - at.ground).placed(0, at.ground)
            lists(room, rows).placed(0, at.ground + room.pick(5, 6))
            PageTagLayer(tag: tag(at, set, now), width: room.w).frame(width: room.w, height: room.h)
        }
        .onAppear {
            if street.data == nil { street.data = data }
            withAnimation(.pageTurn) { grown = true }
        }
        .onChange(of: data) { _, next in PageStart.next { withAnimation(.pageTurn) { street.take(next) } } }
        .onChange(of: focus) { _, now in
            isQuiet = now != nil && PageFocus.isByMouse
            switch now {
            case _ where isQuiet: keyed = nil
            case .street: keyed = data.bars.isEmpty ? nil : .day(data.bars.count - 1)
            case .chats: keyed = rows.first.map { .chat($0.id) }
            case .repositories: keyed = state.repositories.rows.first.map { .repository($0.id) }
            default: keyed = nil
            }
        }
    }

    // MARK: What is shown

    /// The largest chats; the others are one row until they are asked for. A search shows all it finds.
    private static let mostChats = 8
    private static let moreID = "more"
    private var chatRows: [S.Row] {
        guard state.chats.count > Self.mostChats, state.query.isEmpty, !allChats else { return state.chats }
        let rest = state.chats.dropFirst(Self.mostChats - 1)
        return state.chats.prefix(Self.mostChats - 1) + [S.Row(id: Self.moreID, name: "\(rest.count) more", amount: rest.reduce(0) { $0 + ($1.amount ?? 0) }, rest: true, help: "Show every chat of today")]
    }
    /// A chat has the colour it has in the notch and on Today.
    private static func colours(_ rows: [S.Row]) -> [String: SIMD3<Double>] {
        var taken: Set<Int> = [], out: [String: SIMD3<Double>] = [:]
        for r in rows where !r.rest {
            let k = StudioCast.seat(r.id, not: taken)
            taken.insert(k); out[r.id] = StudioKin.all[k].body
            if taken.count == StudioKin.all.count { taken = [] }
        }
        return out
    }
    private func streetData(_ rows: [S.Row]) -> UsageStreetData {
        guard known else { return UsageStreetData() }
        var out = UsageStreetData(bars: state.chart.bars, isYear: state.span == .year, measure: measure)
        guard state.span != .year else { return out }
        let colours = Self.colours(rows)
        // Every chat has its floor, also when the list shows only some: they add up to today.
        let shown = allChats && state.query.isEmpty ? Array(rows.prefix(12)) : rows
        out.floors = shown.compactMap { r in (r.amount ?? 0) > 0 ? UsageFloor(id: r.id, name: r.name, amount: r.amount ?? 0, body: colours[r.id]) : nil }
        let rest = state.today - out.floors.reduce(0) { $0 + $1.amount }
        if rest > max(0.01, state.today * 0.002) { out.floors.append(UsageFloor(id: "", name: "Other chats", amount: rest)) }
        return out
    }

    // MARK: The picture

    @ViewBuilder private func picture(_ at: UsagePlace, _ data: UsageStreetData, _ now: UsageSpot?) -> some View {
        let room = at.room, set = UsageHouses(street.data ?? data, place: at), lit = set.now.flatMap { (set.houses[$0].amount ?? 0) > 0 ? $0 : nil }
        PageStill(scene: UsageScene(room: room, floor: at.floor, water: at.water, look: .init(pool: lit.map { set.houses[$0].x }, reach: set.width * 0.46, fog: state.source == .reading)), water: at.water - DK.bar)
            .frame(width: room.w, height: at.ground - DK.bar).placed(0, DK.bar)
        PageCalm(room: room, top: at.floor + 1, width: room.w, height: at.ground - at.floor - 1)
        if known {
            ForEach(1..<3, id: \.self) { k in
                Color(nsColor: DK.dynamic(light: NSColor(DashLight.color(SIMD3(0.42, 0.48, 0.52))), dark: NSColor(DashLight.color(SIMD3(0.030, 0.042, 0.058)))))
                    .frame(width: set.lineEnd(k) - at.x0, height: 1).placed(at.x0, (at.floor - at.line * CGFloat(k) / 2).rounded())
            }
            .accessibilityHidden(true)
        }
        let before = street.before.map { UsageHouses($0, place: at) }, numbers = PageValues([set.heights.reduce(0, +)])
        UsageStreet(now: set, before: before, turnGoal: street.turnGoal, turnAt: street.turnGoal, ledger: street.ledger, numbers: numbers).equatable()
        UsageStreetMarks(now: set, before: before, over: { if case .day(let i) = now { i } else { nil } }(), lit: { if case .chat(let id) = now { id } else { listed } }(),
                         turnGoal: street.turnGoal, turnAt: street.turnGoal, numbers: numbers)
    }

    /// The sums at the lines, the days, and what each half comes to.
    @ViewBuilder private func streetWords(_ at: UsagePlace, _ set: UsageHouses) -> some View {
        let room = at.room, big = room.isBig, size: CGFloat = big ? 12 : 11.5
        rangeBar(at)
        if known {
            Group {
                ForEach(1..<3, id: \.self) { k in Text(measure.words(set.step * Double(k))).fixedSize().placedRight(at.x0 - room.pick(12, 8), at.floor - at.line * CGFloat(k) / 2 - 7) }
                Text(measure.words(0)).fixedSize().placedRight(at.x0 - room.pick(12, 8), at.floor - 18)
            }
            .font(.page(size)).foregroundStyle(PageInk.axis).id(set.step).transition(.opacity).animation(.pageWords, value: set.step)
            .allowsHitTesting(false).accessibilityHidden(true)
            Group {
                ForEach(Array(state.chart.bars.enumerated()), id: \.element.id) { i, b in
                    if !b.label.isEmpty, set.houses.indices.contains(i) {
                        Text(b.label).font(.page(size, b.weight == 2 ? 600 : 400)).foregroundStyle(b.weight == 2 ? PageInk.strong : b.weight == 1 ? PageInk.label : PageInk.far).placedMiddle(set.houses[i].x, at.floor + room.pick(9, 6))
                    }
                }
                sums(at, set)
            }
            .id(state.span).transition(.opacity).animation(.pageWords, value: state.span).allowsHitTesting(false)
            .accessibilityHidden(true)
        } else {
            HStack(spacing: 8) {
                if state.source == .reading { DashSpinner(size: 12) }
                Text(state.isEmpty ? "No AI tool has been used on this Mac yet." : "Reading your chats").font(.page(big ? 13.5 : 12.5)).foregroundStyle(PageInk.label)
            }
            .placedMiddle(room.w / 2, at.floor + room.pick(20, 15)).accessibilityElement(children: .combine)
        }
    }
    @ViewBuilder private func sums(_ at: UsagePlace, _ set: UsageHouses) -> some View {
        let words = UsageWords(state: state), slot = set.slot, inset = slot * 0.15, total = measure.sum(state.chart.total)
        if let split = state.chart.split {
            let half = at.x0 + slot * CGFloat(split)
            sum(at, from: at.x0 + inset, to: half - inset, Text(words.before).foregroundStyle(PageInk.far))
            sum(at, from: half + inset, to: at.x1 - inset, Text("\(Text(total).font(.page(at.room.pick(12.5, 12), 650)).foregroundStyle(PageInk.strong)) \(words.after)").foregroundStyle(PageInk.label))
        } else {
            sum(at, from: at.x0 + inset, to: at.x1 - inset, Text("\(Text(total).font(.page(at.room.pick(12.5, 12), 650)).foregroundStyle(PageInk.strong)) \(words.after)").foregroundStyle(PageInk.label))
        }
    }
    @ViewBuilder private func sum(_ at: UsagePlace, from a: CGFloat, to b: CGFloat, _ text: Text) -> some View {
        let y = at.floor + at.room.pick(30, 24)
        Color(nsColor: DK.dynamic(light: NSColor(DashLight.color(SIMD3(0.36, 0.37, 0.37))), dark: NSColor(DashLight.color(SIMD3(0.055, 0.060, 0.066))))).frame(width: max(b - a, 0), height: 1).placed(a, y)
        text.font(.page(at.room.pick(12.5, 12), 450)).placedMiddle((a + b) / 2, y + at.room.pick(6, 4))
    }

    // MARK: The limits

    @ViewBuilder private func bands(_ at: UsagePlace) -> some View {
        let room = at.room, w = state.weekly, f = state.fiveHour, left = w.used.map { min(max(1 - $0 / 100, 0), 1) }, five = f.used.map { min(max(1 - $0 / 100, 0), 1) }, grow = grown || isPicture ? 1.0 : 0, words = UsageWords(state: state)
        let keep = left.map { l in w.expected.map { min(max(1 - $0 / 100, 0), l) } ?? l } ?? 0
        UsageBandSky(room: room).contentShape(Rectangle())
        UsageBand(isWeek: false, width: room.w, height: at.band, left: five ?? 0, keep: five ?? 0, grow: 1, known: five == nil ? 0 : f.source.isFresh ? 1 : 0.45)
            .placed(0, at.second - UsageBand.air).opacity(grow).animation(.pageTurn, value: f)
        UsageBand(isWeek: true, width: room.w, height: at.band, left: left ?? 0, keep: keep, grow: grow, known: left == nil ? 0 : w.source.isFresh ? 1 : 0.45)
            .placed(0, UsagePlace.top - UsageBand.air).animation(.pageTurn, value: w)
        Group {
            UsageBandWords(bold: words.week.bold, rest: words.week.rest, end: w.reset ?? "", left: left ?? 0, keep: keep, isWeek: true, width: room.w, height: at.band, isBig: room.isBig).placed(0, UsagePlace.top)
                .accessibilityElement(children: .ignore).accessibilityLabel("Weekly Claude limit").accessibilityValue([words.week.bold + words.week.rest, w.reset ?? "", w.expectedWords].filter { !$0.isEmpty }.joined(separator: ", "))
            UsageBandWords(bold: words.five.bold, rest: words.five.rest, end: f.reset ?? "", left: five ?? 0, keep: five ?? 0, isWeek: false, width: room.w, height: at.band, isBig: room.isBig).placed(0, at.second)
                .accessibilityElement(children: .ignore).accessibilityLabel("5-hour Claude limit").accessibilityValue([words.five.bold + words.five.rest, f.reset ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
        }
        .opacity(grow)
        Color.clear.contentShape(Rectangle()).frame(width: room.w - 2 * UsagePlace.side, height: at.second + at.band - UsagePlace.top + 2)
            .onContinuousHover { phase in
                var next: UsageSpot?
                if case .active(let p) = phase { next = p.y < at.band + 3 ? .week : .five }
                if next != spot { spot = next }
            }
            .accessibilityHidden(true).placed(UsagePlace.side, UsagePlace.top - 1)
    }

    /// Will it last, and what the pace leaves of it.
    private func verdict(_ at: UsagePlace) -> some View {
        let room = at.room, big = room.isBig, w = state.weekly
        return VStack(alignment: .leading, spacing: 0) {
            ProductionName(w.title).font(.page(big ? 28 : 21, 600)).tracking(big ? -0.5 : -0.3).foregroundStyle(PageInk.strong).frame(height: big ? 34 : 26, alignment: .leading).accessibilityAddTraits(.isHeader)
            Text(UsageWords(state: state).line).font(.page(big ? 15 : 13)).foregroundStyle(PageInk.line).lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.top, big ? 5 : 2.5).help(w.basis)
        }
        .frame(maxWidth: room.w - 2 * room.pad - room.pick(320, 270), alignment: .leading).placed(room.pad, room.pick(134, 116))
    }

    // MARK: The time shown

    private func rangeBar(_ at: UsagePlace) -> some View {
        let open = overRange || focus == .range && !isQuiet, others = open ? UsageSpan.allCases.filter { $0 != span } : [], words = UsageWords(state: state)
        return HStack(spacing: 2) {
            Text(measure == .cost ? "Spending" : "Tokens").font(.page(at.room.isBig ? 13 : 12.5, 600)).foregroundStyle(PageInk.strong).fixedSize().frame(height: 22).contentShape(Rectangle())
                .onHover { spot = $0 ? .spending : spot == .spending ? nil : spot }.accessibilityAddTraits(.isHeader).accessibilityHint("\(words.about.title). \(words.about.line)")
            HStack(spacing: 2) {
                // The chosen one stays at the end, so it never moves when the others appear.
                ForEach(others + [span], id: \.self) { chip($0, open).compositingGroup().transition(.opacity) }
            }
            .focusable().focused($focus, equals: .range).focusEffectDisabled().pageRing(focus == .range && !isQuiet, radius: 8, out: 0)
            .onKeyPress(characters: .decimalDigits) { press in
                guard let k = Int(press.characters), (1...3).contains(k) else { return .ignored }
                isQuiet = false; span = UsageSpan.allCases[k - 1]
                return .handled
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                isQuiet = false
                let all = UsageSpan.allCases, i = (all.firstIndex(of: span) ?? 0) + (press.key == .leftArrow ? -1 : 1)
                span = all[min(max(i, 0), all.count - 1)]
                return .handled
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Time shown")
        }
        .contentShape(Rectangle()).onHover { overRange = $0 }.animation(.dashSnappy, value: open)
        .placedRight(at.x1, at.room.pick(142, 120))
    }
    private func chip(_ s: UsageSpan, _ open: Bool) -> some View {
        let isOn = s == span
        return Button { span = s } label: {
            HStack(spacing: 5) { Text(s.title).font(.page(12, isOn ? 550 : 500)).fixedSize(); if isOn { PageChevron(isOpen: open) } }
                .foregroundStyle(isOn ? PageInk.label : PageInk.axis)
                .padding(.horizontal, 8).frame(height: 22).background(isOn && open ? PageInk.chip : Color.clear, in: .rect(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Pointing

    /// Takes the pointer and the keys for the houses and for today's floors.
    private func pointing(_ at: UsagePlace, _ set: UsageHouses) -> some View {
        let top = at.floor - max(set.top, 40) - 6, n = set.houses.count, names = UsageWords(state: state)
        func find(_ p: CGPoint) -> UsageSpot? {
            guard known, n > 0 else { return nil }
            let i = Int(p.x / set.slot), up = at.floor - top - p.y
            guard p.x >= 0, (0..<n).contains(i), up > -26, up < max(set.houses[i].height, 30) + 4 else { return nil }
            guard i == set.now, up >= 0, state.span != .year else { return .day(i) }
            var y = 0.0
            for (f, h) in zip(set.floors, set.heights) { y += h; if up <= y { return .chat(f.id) } }
            return .day(i)
        }
        return Color.clear.contentShape(Rectangle())
            .onContinuousHover { phase in
                var next: UsageSpot?
                if case .active(let p) = phase { next = find(p) }
                if next != spot { spot = next }
            }
            .frame(width: at.x1 - at.x0, height: at.floor + 26 - top)
            .focusable(n > 0).focused($focus, equals: .street).focusEffectDisabled().pageRing(focus == .street && !isQuiet)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                guard n > 0 else { return .ignored }
                let floors = state.span == .year ? [] : set.floors, k: Int? = if case .chat(let id) = keyed { floors.firstIndex { $0.id == id } } else { nil }
                let i = if case .day(let i) = keyed { i } else { set.now ?? n - 1 }
                isQuiet = false
                if keyed == nil { keyed = .day(i); return .handled }
                switch press.key {
                case .leftArrow: keyed = .day(max(i - 1, 0))
                case .rightArrow: keyed = .day(min(i + 1, n - 1))
                case .upArrow: if i == set.now, !floors.isEmpty { keyed = .chat(floors[min((k ?? -1) + 1, floors.count - 1)].id) }
                default: if let k { keyed = k == 0 ? .day(i) : .chat(floors[k - 1].id) }
                }
                return .handled
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(UsageChartWords(state).title).accessibilityValue(UsageChartWords(state).spoken).accessibilityChartDescriptor(UsageChartWords(state))
            .accessibilityChildren { ForEach(state.chart.bars) { b in let t = names.day(b); Rectangle().accessibilityLabel("\(t.line), \(t.title)") } }
            .accessibilityHidden(!known)
            .placed(at.x0, top)
    }

    private func tag(_ at: UsagePlace, _ set: UsageHouses, _ now: UsageSpot?) -> PageTag? {
        let words = UsageWords(state: state)
        switch now {
        case .week:
            let t = words.weekCard
            return t.title.isEmpty ? nil : PageTag(title: t.title, line: t.line, at: CGPoint(x: at.room.w / 2, y: UsagePlace.top + at.band), isUnder: true)
        case .five:
            guard let used = state.fiveHour.used else { return PageTag(title: "5-hour limit", line: state.fiveHour.why, at: CGPoint(x: at.room.w / 2, y: at.second + at.band), isUnder: true) }
            return PageTag(title: "5-hour limit", line: "\(Int(used.rounded()))% used" + (state.fiveHour.reset.map { ", r" + $0.dropFirst() } ?? ""), at: CGPoint(x: at.room.w / 2, y: at.second + at.band), isUnder: true)
        case .spending: return PageTag(title: words.about.title, line: words.about.line, at: CGPoint(x: at.x1 - 90, y: at.room.pick(164, 142)), isUnder: true)
        case .day(let i) where state.chart.bars.indices.contains(i) && set.houses.indices.contains(i):
            let t = words.day(state.chart.bars[i])
            return PageTag(title: t.title, line: t.line, at: CGPoint(x: set.houses[i].x, y: at.floor - max(set.houses[i].height, 4) - (i == set.now ? 22 : 0)))
        case .chat(let id) where focus != .chats || spot != nil:
            guard let i = set.now, let k = set.floors.firstIndex(where: { $0.id == id }) else { return nil }
            let f = set.floors[k], y = at.floor - set.heights.prefix(k).reduce(0, +) - set.heights[k] / 2
            // Beside the house, so that no floor is covered.
            return PageTag(title: f.name, line: "\(measure.sum(f.amount)) today", at: CGPoint(x: set.houses[i].x, y: y + 24), end: set.houses[i].x - set.width / 2 - 10)
        default: return nil
        }
    }

    // MARK: The lists

    private var nothing: String { "Nothing here matches \u{201C}\(state.query)\u{201D}." }
    private func quiet(_ text: String, _ big: Bool) -> some View { Text(text).font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.quiet).fixedSize(horizontal: false, vertical: true) }

    private func lists(_ room: PageRoom, _ rows: [S.Row]) -> some View {
        let c = Self.columns(room)
        return PageLists(room: room, top: UsagePlace(room).ground, spacing: c.gap, foot: 0) {
            chatList(room, rows, width: c.long).frame(width: c.long, alignment: .topLeading)
            repositoryList(room, width: c.long).frame(width: c.long, alignment: .topLeading)
            modelList(room).frame(width: c.short, alignment: .topLeading)
            toolList(room).frame(width: c.short, alignment: .topLeading)
        }
    }
    /// Two lists with bars beside their names, and two whose bars are under them.
    static func columns(_ room: PageRoom) -> (long: CGFloat, short: CGFloat, gap: CGFloat) {
        let gap = room.pick(44, 26), all = room.w - 2 * room.pad - 3 * gap, short = (all * 0.212).rounded(.down)
        return ((all / 2 - short).rounded(.down), short, gap)
    }

    /// How wide the names and the sums of a list are; its bars take the rest.
    private struct Widths {
        var name: CGFloat, value: CGFloat
        init(names: [String], values: [String], width: CGFloat, least: (CGFloat, CGFloat), size: CGFloat) {
            name = min(max(least.0, (names.map { DKFit.width($0, size, .regular) }.max() ?? 0) + 4), width * 0.52)
            value = max(least.1, (values.map { DKFit.width($0, size, .semibold) }.max() ?? 0) + 2)
        }
    }

    private func chatList(_ room: PageRoom, _ rows: [S.Row], width: CGFloat) -> some View {
        let big = room.isBig, size: CGFloat = big ? 13.5 : 12.5, most = max(rows.filter { $0.id != Self.moreID }.compactMap(\.amount).max() ?? 0, 0.01), colours = Self.colours(rows)
        let w = Widths(names: rows.map(\.name), values: rows.map { measure.words($0.amount ?? 0) }, width: width, least: big ? (158, 40) : (140, 34), size: size)
        return VStack(alignment: .leading, spacing: 0) {
            PageHeading(title: "Today by chat", total: known ? measure.words(state.today) : nil, isBig: big)
            if known, rows.isEmpty { quiet(state.query.isEmpty ? "Nothing was used today." : nothing, big).padding(.top, 4) }
            LazyVStack(spacing: 0) {
                ForEach(known ? rows : []) { r in
                    let isOn = pointed == .chat(r.id) || spot == .chat(r.id) || keyed == .chat(r.id), share = (r.amount ?? 0) / most
                    let line = HStack(spacing: 9) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(colours[r.id].map { UsageFloor(id: "", name: "", amount: 0, body: $0).color } ?? UsageFloor(id: "", name: "", amount: 0).color).frame(width: 9, height: 9)
                        ProductionName(r.name).font(.page(size)).foregroundStyle(r.rest ? PageInk.quiet : PageInk.row).frame(width: w.name, alignment: .leading)
                        if r.id == Self.moreID { Spacer(minLength: 0) } else { UsageShare(share: share, height: 6, color: r.rest ? PageInk.copy : PageInk.bar) }
                        Text(measure.words(r.amount ?? 0)).font(.page(size, 550)).foregroundStyle(r.rest ? PageInk.quiet : PageInk.strong).fixedSize().frame(width: w.value, alignment: .trailing)
                    }
                    .frame(height: big ? 26 : 22).contentShape(Rectangle())
                    Group {
                        if r.id == Self.moreID { Button { withAnimation(.dashSnappy) { allChats = true } } label: { line }.buttonStyle(PageRowStyle(isOver: isOn, out: 10)) }
                        else { line.pageRow(PageRowField(isOver: isOn || listed == r.id), out: 10) }
                    }
                    .onHover { listed = $0 ? r.id : listed == r.id ? nil : listed }.help(r.help)
                    .accessibilityElement(children: .ignore).accessibilityLabel(r.name).accessibilityValue(measure.sum(r.amount ?? 0)).accessibilityHint(r.help).accessibilityAddTraits(r.id == Self.moreID ? .isButton : [])
                    .accessibilityAction { if r.id == Self.moreID { allChats = true } }
                }
            }
            if allChats, state.query.isEmpty, state.chats.count > Self.mostChats { PageLink("Show fewer", isBig: big) { withAnimation(.dashSnappy) { allChats = false } } }
        }
        .focusable(known && !rows.isEmpty).focused($focus, equals: .chats).focusEffectDisabled().pageRing(focus == .chats && !isQuiet, out: 6)
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard !rows.isEmpty else { return .ignored }
            isQuiet = false
            let i = rows.firstIndex { keyed == .chat($0.id) }.map { $0 + (press.key == .upArrow ? -1 : 1) } ?? 0
            keyed = .chat(rows[min(max(i, 0), rows.count - 1)].id)
            return .handled
        }
        .onKeyPress(.return) {
            guard keyed == .chat(Self.moreID) else { return .ignored }
            allChats = true
            return .handled
        }
    }

    private func isOpen(_ r: UsageRepositories.Repository) -> Bool {
        guard !r.copies.isEmpty else { return false }
        return Self.withCopies(state.repositories.rows).prefix(2).contains { $0.id == r.id } != turned.contains(r.id)
    }
    private func turn(_ r: UsageRepositories.Repository) {
        guard !r.copies.isEmpty else { return }
        withAnimation(.dashSnappy) { if !turned.insert(r.id).inserted { turned.remove(r.id) } }
    }
    /// One copy that is all of it says nothing new, so it is not opened by itself.
    private static func withCopies(_ all: [UsageRepositories.Repository]) -> [UsageRepositories.Repository] { all.filter { !$0.copies.isEmpty } }

    /// The longest of its notes that stands between the heading and the sum.
    static func repositoryNote(_ s: UsagePageState, width: CGFloat, isBig: Bool) -> String {
        let all = s.repositoryNotes, left = PageHeading.noteRoom("By repository", total: s.measure.words(s.repositoryTotal), width: width, isBig: isBig)
        return all.first { PageHeading.noteWidth($0, isBig: isBig) <= left } ?? all.last ?? ""
    }
    private func repositoryList(_ room: PageRoom, width: CGFloat) -> some View {
        let big = room.isBig, rows = known ? state.repositories.rows : [], size: CGFloat = big ? 13.5 : 12.5, most = max(rows.map(\.amount).max() ?? 0, 0.01), copies = rows.filter(isOpen).flatMap(\.copies)
        let w = Widths(names: rows.map(\.name) + copies.map(\.name), values: rows.map { measure.words($0.amount) }, width: width, least: big ? (120, 40) : (88, 34), size: size)
        return VStack(alignment: .leading, spacing: 0) {
            PageHeading(title: "By repository", note: known ? Self.repositoryNote(state, width: width, isBig: big) : "", total: known ? measure.words(state.repositoryTotal) : nil, isBig: big)
                .help(known ? state.repositoryNote + ". " + state.repositoryHelp : "")
            if known, rows.isEmpty { quiet(state.query.isEmpty ? "Claude Code was not used in this time." : nothing, big).padding(.top, 4) }
            LazyVStack(spacing: 0) {
                ForEach(rows) { r in
                    let open = isOpen(r)
                    let line = HStack(spacing: 9) {
                        ProductionName(r.name).font(.page(size)).foregroundStyle(PageInk.row).frame(width: w.name, alignment: .leading)
                        UsageShare(share: r.amount / most, height: 6, color: PageInk.bar)
                        Text(measure.words(r.amount)).font(.page(size, 550)).foregroundStyle(PageInk.strong).fixedSize().frame(width: w.value, alignment: .trailing)
                    }
                    .frame(height: big ? 26 : 22).contentShape(Rectangle())
                    Group {
                        if r.copies.isEmpty { line.pageRow(PageRowField(isOver: keyed == .repository(r.id)), out: 10) } else {
                            Button { turn(r) } label: { line }.buttonStyle(PageRowStyle(isOver: keyed == .repository(r.id), out: 10))
                                .help(open ? "Hide its working copies" : "Show its working copies").accessibilityHint(open ? "Hides its working copies" : "Shows its working copies")
                        }
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel(r.name).accessibilityValue("\(measure.sum(r.amount)), \(ProductionState.percent(state.repositoryTotal > 0 ? r.amount / state.repositoryTotal : 0))")
                    .accessibilityAddTraits(r.copies.isEmpty ? [] : .isButton).accessibilityAction { turn(r) }
                    if open {
                        // Two repositories may both have a copy of the same name.
                        ForEach(r.copies.map { (id: r.id + "\n" + $0.id, copy: $0) }, id: \.id) { copy($0.copy, of: most, w, big, indent: room.pick(14, 12)).compositingGroup().transition(.opacity) }
                    }
                }
            }
        }
        .focusable(!rows.isEmpty).focused($focus, equals: .repositories).focusEffectDisabled().pageRing(focus == .repositories && !isQuiet, out: 6)
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard !rows.isEmpty else { return .ignored }
            isQuiet = false
            let i = rows.firstIndex { keyed == .repository($0.id) }.map { $0 + (press.key == .upArrow ? -1 : 1) } ?? 0
            keyed = .repository(rows[min(max(i, 0), rows.count - 1)].id)
            return .handled
        }
        .onKeyPress(.return) {
            guard let r = rows.first(where: { keyed == .repository($0.id) }) else { return .ignored }
            turn(r)
            return .handled
        }
    }
    private func copy(_ c: UsageRepositories.Copy, of most: Double, _ w: Widths, _ big: Bool, indent: CGFloat) -> some View {
        HStack(spacing: 9) {
            ProductionName(c.name).font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.child).frame(width: w.name - indent, alignment: .leading).padding(.leading, indent)
            UsageShare(share: c.amount / most, height: 4, color: PageInk.copy)
            Text(measure.words(c.amount)).font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.child).fixedSize().frame(width: w.value, alignment: .trailing)
        }
        .frame(height: big ? 21 : 17).contentShape(Rectangle()).help(c.help)
        .accessibilityElement(children: .ignore).accessibilityLabel(c.name).accessibilityValue(measure.sum(c.amount)).accessibilityHint(c.help)
    }

    private func toolList(_ room: PageRoom) -> some View {
        let big = room.isBig
        return VStack(alignment: .leading, spacing: 0) {
            shares("By tool", known ? state.tools : [], none: "No tool was used in this time.", big)
            if known {
                if let ever = state.ever {
                    Text("\(Text(measure.words(ever)).font(.page(big ? 16 : 14, 650)).foregroundStyle(PageInk.strong)) \(measure == .cost ? "" : "tokens ")all time")
                        .font(.page(big ? 13 : 12)).foregroundStyle(PageInk.child).fixedSize().padding(.top, big ? 6 : 0.5).help(state.more.since.map { "On record since \($0)." } ?? "")
                }
                Group {
                    if let n = state.lines.added { Text("\(Text(n.formatted()).font(.page(big ? 16 : 14, 650)).foregroundStyle(PageInk.strong)) lines written by AI") }
                    else { Text("Lines written by AI are still being read") }
                }
                .font(.page(big ? 13 : 12)).foregroundStyle(PageInk.child).padding(.top, big ? 4 : 1).help(UsageLines.left + "\n" + UsageLines.help).accessibilityElement(children: .combine).accessibilityHint(UsageLines.left)
                PageLink("Hours and totals", isBig: big) { more = true }.padding(.top, big ? 10 : 5)
                    .popover(isPresented: $more, arrowEdge: .top) { UsageMoreCard(more: state.more) }
            }
        }
    }
    private func modelList(_ room: PageRoom) -> some View {
        VStack(alignment: .leading, spacing: 0) { shares("By model", known ? state.models : [], none: "No model was used in this time.", room.isBig) }
    }
    /// A list of what adds up to the chart's total.
    @ViewBuilder private func shares(_ title: String, _ rows: [S.Row], none: String, _ big: Bool) -> some View {
        let percents = max(big ? 48 : 40, (rows.map { DKFit.width(Self.percent(part($0)), big ? 13.5 : 12.5, .semibold) }.max() ?? 0) + 10)
        PageHeading(title: title, note: known ? state.span.words : "", isBig: big)
        if known, rows.isEmpty { quiet(none, big).padding(.top, 4) }
        VStack(spacing: 0) { ForEach(rows) { shareRow($0, big, percents) } }.padding(.top, rows.isEmpty ? 0 : big ? 3 : 1.5)
    }
    private func part(_ r: S.Row) -> Double { state.chart.total > 0 ? (r.amount ?? 0) / state.chart.total : 0 }
    /// Short, so the name beside it keeps its room. VoiceOver says it in words.
    static func percent(_ share: Double) -> String { share > 0 && share < 0.005 ? "<1%" : ProductionState.percent(share) }
    private func shareRow(_ r: S.Row, _ big: Bool, _ percents: CGFloat) -> some View {
        let share = part(r), size: CGFloat = big ? 13.5 : 12.5
        return VStack(spacing: big ? 2.5 : 3.5) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                ProductionName(r.name).font(.page(size)).foregroundStyle(PageInk.row)
                Spacer(minLength: 8)
                if let amount = r.amount {
                    Text(measure.words(amount)).font(.page(size, 450)).foregroundStyle(PageInk.quiet).fixedSize()
                    Text(Self.percent(share)).font(.page(size, 600)).foregroundStyle(PageInk.strong).fixedSize().frame(width: percents, alignment: .trailing)
                } else { Text("Could not be read").font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.quiet).fixedSize() }
            }
            .frame(height: 18)
            PageRowBar(share: share, isBig: big)
        }
        .frame(height: big ? 38 : 32, alignment: .top).contentShape(Rectangle()).help(r.help)
        .accessibilityElement(children: .ignore).accessibilityLabel(r.name).accessibilityValue(r.amount.map { "\(measure.sum($0)), \(ProductionState.percent(share))" } ?? "Could not be read").accessibilityHint(r.help)
    }
}
