import Combine
import DashCore
import NotchCore
import SwiftUI

// The Usage tab, in the order of its questions. What is left: every account's limits as bands of light, and over them whether they
// last. When it was used: every day is a house on the quay as high as its cost, and today's has a floor for every chat
// (`UsagePicture.swift` is the picture). Where it went: today by chat, by repository, and by tool with its models (`UsageLists.swift`).
// One tool can be shown alone, and a switch in the bar has the page count money or tokens. It only reads.

struct UsagePage: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @EnvironmentObject private var window: DashboardState
    @State private var span = UsageSpan.fortnight
    /// The one tool that is shown; nil is all of them. It is not kept: the page always opens with everything.
    @State private var only: String?
    @AppStorage(UsageMeasure.key) private var measure = UsageMeasure.cost
    @StateObject private var feed = UsagePageFeed()

    var body: some View {
        UsageBoard(state: model.fixture ? UsagePageFixture.state("normal", span: span, query: model.query, measure: measure, only: only) : feed.state, span: $span, only: $only)
            .onAppear { show(); feed.set(window.visible ? model.sessions : nil) }
            .onDisappear { feed.set(nil) }
            .onChange(of: window.visible) { _, seen in feed.set(seen ? model.sessions : nil) }
            .onChange(of: span) { show() }
            .onChange(of: only) { show() }
            .onChange(of: measure) { show() }
            .onChange(of: model.query) { show() }
    }
    private func show() { feed.show(span: span, query: model.query, measure: measure, only: only) }
}

/// Follows the session store while the page is in sight, and publishes only what changed on the page: the store ticks
/// every second, the page once a minute.
@MainActor
final class UsagePageFeed: ObservableObject {
    @Published private(set) var state = UsagePageState.make(.init())
    private weak var sessions: SessionStore?
    private var span = UsageSpan.fortnight, query = "", measure = UsageMeasure.cost, only: String?
    private var following: AnyCancellable?
    /// Names read from the transcripts of chats that neither the day nor the open chats know.
    private let titles = ChatTitles()
    private var read: [String: String] = [:]

    func set(_ next: SessionStore?) {
        guard let next else {
            if following != nil { AccountStore.shared.disappeared(.page) }
            following = nil
            return
        }
        guard following == nil else { return }
        sessions = next
        AccountStore.shared.appeared(.page)
        following = Publishers.Merge4(next.$usage.map { _ in () }, next.$titles.map { _ in () }, next.$now.map { Int($0 / 60) }.removeDuplicates().map { _ in () }, AccountStore.shared.objectWillChange)
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] in MainActor.assumeIsolated { self?.make() } }
        make()
    }

    func show(span: UsageSpan, query: String, measure: UsageMeasure, only: String?) { self.span = span; self.query = query; self.measure = measure; self.only = only; if following != nil { make() } }

    private func make() {
        guard let store = sessions else { return }
        let now = store.now, chats = store.usage.chats(on: UsageScanner.day(of: now))
        var (names, runs) = Self.today(chats, in: store.dayHistory, now: now)
        for s in store.sessions {
            names[s.id] = store.title(of: s)
            if s.isAutomatic { runs.insert(s.id) } else { runs.remove(s.id) }
        }
        let unnamed = chats.filter { names[$0.key] == nil }.compactMapValues(\.path)
        if !unnamed.isEmpty {
            titles.names(in: unnamed) { [weak self] found in MainActor.assumeIsolated { if let self, found != self.read { self.read = found; self.make() } } }
            names.merge(read) { known, _ in known }
        }
        let next = UsagePageState.make(.init(usage: store.usage, accounts: AccountRows.make(AccountStore.shared.groups, now: now), names: names, runs: runs, only: only, span: span, measure: measure, query: query, now: now))
        if next != state { state = next }
    }
    /// What the day's log knows of today's chats: the name each had, also when it is over, and which ones no person started.
    static func today(_ chats: [String: ChatUse], in history: DayHistoryStore, now: Double) -> (names: [String: String], runs: Set<String>) {
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970, lanes = history.lanes(from: day, to: now)
        return (Dictionary(lanes.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a }), Set(lanes.filter(\.isAutomatic).map(\.id)).union(chats.keys.filter(history.isHeadless)))
    }
}

/// The page itself, from plain values.
struct UsageBoard: View {
    let state: UsagePageState
    @Binding var span: UsageSpan
    @Binding var only: String?
    /// For pictures: what the pointer is on, and what is opened.
    var pointed: UsageSpot?
    var opened: Set<String> = []

    private enum Part: Hashable { case tools, range, street, chats, repositories, models }
    @State private var street = UsageStreetState()
    /// The light has run into the bars.
    @State private var isLit = false
    /// What the pointer is on in the picture, the chat it is on in the list, and what the keyboard is on.
    @State private var spot: UsageSpot?
    @State private var listed: String?
    @State private var keyed: UsageSpot?
    @State private var overRange = false
    /// What was opened or closed by hand in the lists.
    @State private var turned: Set<String> = []
    @State private var more = false
    @FocusState private var focus: Part?
    /// The focus came with a press of the mouse, and no key was used since.
    @State private var isQuiet = false
    @Environment(\.dkPicture) private var isPicture

    private var known: Bool { state.source.hasData && !state.isEmpty }
    private var measure: UsageMeasure { state.measure }

    var body: some View {
        let data = Self.streetData(state)
        PageFrame { room in
            let at = UsagePlace(room, state), set = UsageHouses(data, place: at), now = pointed ?? spot ?? keyed
            picture(at, data, now)
            bands(at)
            verdict(at)
            choices(at)
            streetWords(at, set)
            pointing(at, set)
            PageGround().frame(width: room.w, height: room.h - at.ground).placed(0, at.ground)
            lists(at, data).placed(0, at.ground + room.pick(5, 6))
            foot(room)
            PageTagLayer(tag: tag(at, set, now), width: room.w).frame(width: room.w, height: room.h)
        }
        .onAppear {
            if street.data == nil { street.data = data }
            isLit = true
        }
        .onChange(of: data) { _, next in PageStart.next { withAnimation(.pageTurn) { street.take(next) } } }
    }

    // MARK: What is shown

    /// Today's house has a floor for each of the largest chats, one for all automatic runs, and one for the rest: they add up to today.
    static let mostFloors = 8
    static func streetData(_ s: UsagePageState) -> UsageStreetData {
        guard s.source.hasData, !s.isEmpty else { return UsageStreetData() }
        var out = UsageStreetData(bars: s.chart.bars, isYear: s.span == .year, measure: s.measure)
        guard s.span != .year else { return out }
        // A chat has the colour it has in the notch and on Today.
        var taken: Set<Int> = [], floors: [UsageFloor] = []
        for r in s.chats.filter({ !$0.rest && ($0.amount ?? 0) > 0 }).prefix(mostFloors) {
            let k = StudioCast.seat(r.id, not: taken)
            taken.insert(k); floors.append(UsageFloor(id: r.id, name: r.name, amount: r.amount ?? 0, body: StudioKin.all[k].body))
        }
        let runs = s.runs.reduce(0) { $0 + ($1.amount ?? 0) }
        if runs > 0 { floors.append(UsageFloor(id: UsageLists.runs, name: AutomaticRuns.words(s.runs.count), amount: runs, body: UsageFloor.run)) }
        floors += s.chats.filter { $0.rest && ($0.amount ?? 0) > 0 }.map { UsageFloor(id: $0.id, name: $0.name, amount: $0.amount ?? 0) }
        let rest = s.today - floors.reduce(0) { $0 + $1.amount }
        if rest > max(0.01, s.today * 0.002) { floors.append(UsageFloor(id: "", name: "Other chats", amount: rest)) }
        out.floors = floors
        return out
    }
    /// The floor a row of the list is in: a small chat is in the one of the rest.
    private func floor(of id: String, _ floors: [UsageFloor]) -> String {
        floors.contains { $0.id == id } ? id : state.runs.contains { $0.id == id } ? UsageLists.runs : ""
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
        UsageStreetMarks(now: set, before: before, over: { if case .day(let i) = now { i } else { nil } }(), lit: { if case .chat(let id) = now { floor(of: id, set.floors) } else { listed.map { floor(of: $0, set.floors) } } }(),
                         turnGoal: street.turnGoal, turnAt: street.turnGoal, numbers: numbers)
    }

    /// The sums at the lines, the days, and what each half comes to.
    @ViewBuilder private func streetWords(_ at: UsagePlace, _ set: UsageHouses) -> some View {
        let room = at.room, big = room.isBig, size: CGFloat = big ? 12 : 11.5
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
                        Text(b.label).font(.page(size, b.weight == 2 ? 600 : 400)).foregroundStyle(b.weight == 2 ? PageInk.strong : b.weight == 1 ? PageInk.label : PageInk.axis).placedMiddle(set.houses[i].x, at.floor + room.pick(9, 6))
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
        let words = UsageWords(state: state), slot = set.slot, inset = slot * 0.15, total = words.total
        if let split = state.chart.split {
            let half = at.x0 + slot * CGFloat(split)
            sum(at, from: at.x0 + inset, to: half - inset, Text(words.before).foregroundStyle(PageInk.axis))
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

    /// A row for each account: its name and its bands. Under them is the quiet line, and over them what the stripes are.
    @ViewBuilder private func bands(_ at: UsagePlace) -> some View {
        let room = at.room, rows = UsagePlace.shown(state, room), lit = isLit || isPicture
        ForEach(Array((rows.isEmpty ? [nil] : rows.map(Optional.some)).enumerated()), id: \.element?.id) { i, line in
            UsageLimitRow(line: line, index: i, grid: at.grid, names: at.names, room: room, isLit: lit)
                .placed(room.pad, at.bands + at.grid.y(i)).accessibilitySortPriority(Double(100 - i))
        }
        if UsageStripesKey.isNeeded(rows) {
            UsageStripesKey(isBig: room.isBig).placedRight(room.w - room.pad, at.bands - room.pick(24, 20)).opacity(lit ? 1 : 0).animation(.pageWords, value: lit)
        }
        if let y = at.note {
            UsageLimitNote(without: state.without, more: Array(state.limits.dropFirst(rows.count)), isBig: room.isBig).frame(maxWidth: room.w - 2 * room.pad, alignment: .leading).placed(room.pad, y)
        }
        Color.clear.contentShape(Rectangle()).frame(width: room.w - 2 * room.pad, height: at.grid.foot + 2)
            .onContinuousHover { phase in
                var next: UsageSpot?
                if case .active(let p) = phase { next = bar(at, rows, p) }
                if next != spot { spot = next }
            }
            .accessibilityHidden(true).placed(room.pad, at.bands - 1)
    }
    /// The bar under a point of the bands; between two rows it is the upper one, and a name belongs to the longest.
    private func bar(_ at: UsagePlace, _ rows: [LimitLine], _ p: CGPoint) -> UsageSpot? {
        let i = Int(max(p.y - 1, 0) / (at.grid.height + at.grid.gap))
        guard rows.indices.contains(i) else { return nil }
        return .bar(i, columns(at, rows[i]).lastIndex { p.x - at.names >= $0.x } ?? 0)
    }
    private func columns(_ at: UsagePlace, _ line: LimitLine) -> [LimitGrid.Column] { at.grid.columns(beside: min(line.others.count, LimitGrid.mostOthers)) }

    /// Who runs out first, or that all last, and that account's pace.
    private func verdict(_ at: UsagePlace) -> some View {
        let room = at.room, big = room.isBig, h = state.headline
        return VStack(alignment: .leading, spacing: 0) {
            ProductionName(h.title).font(.page(big ? 28 : 21, 600)).tracking(big ? -0.5 : -0.3).foregroundStyle(PageInk.strong).frame(height: big ? 34 : 26, alignment: .leading).accessibilityAddTraits(.isHeader)
            Text(h.line).font(.page(big ? 15 : 13)).foregroundStyle(PageInk.line).lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.top, big ? 5 : 2.5).help(state.basis)
        }
        .frame(maxWidth: UsagePlace.verdictWidth(room), alignment: .leading).placed(room.pad, at.headline)
    }

    // MARK: The tool and the time shown

    /// Over the houses, as both change what they count: the tools at the left, and the time at the right.
    @ViewBuilder private func choices(_ at: UsagePlace) -> some View {
        let room = at.room, high = UsagePlace.chip(room)
        if known, !state.choices.isEmpty { toolBar(at).frame(height: high).placed(room.pad, at.chips) }
        rangeBar(at).frame(height: high).placedRight(at.x1, at.chips)
    }
    /// The tools that have room, and the others for a menu. The one that is shown always stands in the row.
    static func chips(_ s: UsagePageState, _ room: PageRoom) -> (shown: [String], more: [String]) {
        let size = chipSize(room), word = { (w: String, s: CGFloat) in DKFit.width(w, s, .semibold) }
        let time = word("Spending", room.pick(13, 12.5)) + UsageSpan.allCases.reduce(CGFloat(0)) { $0 + word($1.title, 12) + 18 } + 24
        var left = room.w - 2 * room.pad - time - room.pick(40, 20) - word(all, size) - chipAir
        let needs = s.choices.map { word($0, size) + chipAir + 4 }, menu = word("9 more", size) + chipAir + 18
        if needs.reduce(0, +) <= left { return (s.choices, []) }
        left -= menu
        var n = 0
        while n < needs.count, needs[n] <= left { left -= needs[n]; n += 1 }
        var shown = Array(s.choices.prefix(n))
        if let only = s.only, !shown.contains(only), !shown.isEmpty { shown[shown.count - 1] = only }
        return (shown, s.choices.filter { !shown.contains($0) })
    }
    private static let all = "All tools", chipAir: CGFloat = 22
    private static func chipSize(_ room: PageRoom) -> CGFloat { room.pick(13, 12.5) }

    private func toolBar(_ at: UsagePlace) -> some View {
        let room = at.room, (shown, rest) = Self.chips(state, room), size = Self.chipSize(room), high = UsagePlace.chip(room)
        func chip(_ name: String?) -> some View {
            Button { pick(name) } label: { Text(name ?? Self.all).font(.page(size, state.only == name ? 600 : 500)).fixedSize() }
                .buttonStyle(UsageChipStyle(isOn: state.only == name, height: high)).accessibilityAddTraits(state.only == name ? .isSelected : [])
                .help(name.map { "Show only what was used in \($0)" } ?? "Show what was used in every tool")
        }
        return HStack(spacing: 4) {
            chip(nil)
            ForEach(shown, id: \.self) { chip($0) }
            if !rest.isEmpty {
                Menu { ForEach(rest, id: \.self) { name in Button(name) { pick(name) } } } label: { Text("\(rest.count) more").font(.page(size, 500)).foregroundStyle(PageInk.label) }
                    .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 9).help("Other tools")
            }
        }
        .focusable().focused($focus, equals: .tools).focusEffectDisabled().pageRing(focus == .tools && !isQuiet, radius: 9, out: 1)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            isQuiet = false
            let all = [nil] + state.choices.map(Optional.some), i = (all.firstIndex(of: state.only) ?? 0) + (press.key == .leftArrow ? -1 : 1)
            pick(all[min(max(i, 0), all.count - 1)])
            return .handled
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Tool shown")
        // The first word stands at the page's edge, its chip a little outside. After the ring, which goes round the chips.
        .padding(.leading, -11)
    }
    private func pick(_ name: String?) { only = name; turned = UsageLists.stays(turned); listed = nil }

    private func rangeBar(_ at: UsagePlace) -> some View {
        let open = overRange || focus == .range && !isQuiet, others = open ? UsageSpan.allCases.filter { $0 != span } : []
        let about = UsageWords(state: state).about(window: nil)
        return HStack(spacing: 2) {
            Text(measure == .cost ? "Spending" : "Tokens").font(.page(at.room.pick(13, 12.5), 600)).foregroundStyle(PageInk.strong).fixedSize().frame(height: 22).contentShape(Rectangle())
                .onHover { spot = $0 ? .spending : spot == .spending ? nil : spot }.accessibilityAddTraits(.isHeader).accessibilityHint("\(about.title). \(about.line)")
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
        case .bar(let i, let k):
            let rows = UsagePlace.shown(state, at.room)
            guard rows.indices.contains(i) else { return nil }
            let columns = columns(at, rows[i]), c = columns[min(k, columns.count - 1)], point = CGPoint(x: at.left + c.x + c.width / 2, y: at.bands + at.grid.y(i) + at.grid.height)
            guard rows[i].bars.indices.contains(k) else { return PageTag(title: rows[i].account.fullName, line: "Its limits are being read.", at: point, isUnder: true) }
            let card = rows[i].card(rows[i].bars[k])
            return PageTag(title: card.title, line: card.line, at: point, isUnder: true)
        case .spending:
            let about = words.about(window: known ? set.unit : nil)
            return PageTag(title: about.title, line: about.line, at: CGPoint(x: at.x1 - 100, y: at.chips + UsagePlace.chip(at.room) + 1), isUnder: true)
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
    /// Three lists of one width.
    static func column(_ room: PageRoom) -> (width: CGFloat, gap: CGFloat) {
        let gap = room.pick(44, 26)
        return (((room.w - 2 * room.pad - 2 * gap) / 3).rounded(.down), gap)
    }
    /// The longest of its notes that stands between the heading and the sum.
    static func repositoryNote(_ s: UsagePageState, width: CGFloat, isBig: Bool) -> String {
        guard s.repositoryGap == nil else { return "" }
        let all = s.repositoryNotes, left = PageHeading.noteRoom("By repository", total: s.measure.words(s.repositoryTotal), width: width, isBig: isBig)
        return all.first { PageHeading.noteWidth($0, isBig: isBig) <= left } ?? all.last ?? ""
    }
    private func rows(_ part: Part, _ at: UsagePlace, _ turned: Set<String>) -> [UsageListRow] {
        guard known else { return [] }
        let room = UsageLists.Room(at.room, top: at.ground), turned = turned.union(opened)
        return switch part { case .chats: UsageLists.chats(state, room, turned: turned); case .repositories: UsageLists.repositories(state, room, turned: turned); default: UsageLists.tools(state, room, turned: turned) }
    }

    private func lists(_ at: UsagePlace, _ data: UsageStreetData) -> some View {
        let room = at.room, c = Self.column(room), big = room.isBig, gap = state.unknown, chats = rows(.chats, at, turned), repositories = rows(.repositories, at, turned), models = rows(.models, at, turned)
        let dots = data.isYear ? [:] : Dictionary(data.floors.map { ($0.id, $0.color) }, uniquingKeysWith: { a, _ in a }), isSearch = !state.query.isEmpty
        return PageLists(room: room, top: at.ground, spacing: c.gap) {
            VStack(alignment: .leading, spacing: room.pick(20, 12)) {
                list(.chats, at, UsageList(title: "Today by chat", about: "What each chat used today. All of them add up to today\u{2019}s house.", total: known && gap == nil ? measure.words(state.today) : nil, nothing: !known ? "" : gap.map { "\($0.tool): \($0.why)." } ?? (isSearch ? nothing : "Nothing was used today."),
                                           rows: chats, measure: measure, sum: state.today, width: c.width, isBig: big, dots: dots, lit: lit(.chats, data), turn: { turn($0) }, hover: { listed = $0 }))
                if known, !isSearch, UsageLists.hasKinds(state, UsageLists.Room(room, top: at.ground), chats: chats) {
                    UsageList(title: "What the tokens were", note: state.span.words, about: "Every token \(state.only ?? "it") used in this time, by what it was for.", rows: UsageLists.kinds(state), measure: .tokens, sum: state.kinds.reduce(0) { $0 + ($1.amount ?? 0) }, width: c.width, isBig: big, turn: { _ in })
                        .frame(width: c.width, alignment: .topLeading)
                }
            }
            if known, let why = state.repositoryGap, let only = state.only {
                let quay = UsageQuay(past: state.past, tool: only, why: why, measure: measure, width: c.width, isBig: big)
                quay.focusable().focused($focus, equals: .repositories).focusEffectDisabled().pageRing(focus == .repositories && !isQuiet, out: 6)
            } else {
                list(.repositories, at, UsageList(title: "By repository", note: known ? Self.repositoryNote(state, width: c.width, isBig: big) : "", about: known ? state.repositoryNote + ". " + state.repositoryHelp : "", total: known ? measure.words(state.repositoryTotal) : nil,
                                                  nothing: !known ? "" : isSearch ? nothing : "Claude Code was not used in this time.",
                                                  rows: repositories, measure: measure, sum: state.repositoryTotal, width: c.width, isBig: big, lit: lit(.repositories, data), turn: { turn($0) }))
            }
            list(.models, at, UsageList(title: "By tool and model", note: known ? state.span.words : "", about: "Every tool with the models used in it. The same model in two tools stands in both, each with its own sum. All of them add up to the houses.", total: known && gap == nil ? measure.words(state.chart.total) : nil,
                                        nothing: !known ? "" : isSearch ? nothing : "No tool was used in this time.",
                                        rows: models, measure: measure, sum: state.chart.total, width: c.width, isBig: big, lit: lit(.models, data), turn: { turn($0) }))
        }
        .onChange(of: focus) { _, now in
            isQuiet = now != nil && PageFocus.isByMouse
            switch now {
            case _ where isQuiet: keyed = nil
            case .street: keyed = data.bars.isEmpty ? nil : .day(data.bars.count - 1)
            case .chats: keyed = chats.first.map { .chat($0.id) }
            case .repositories: keyed = repositories.first.map { .row($0.id) }
            case .models: keyed = models.first.map { .row($0.id) }
            default: keyed = nil
            }
        }
    }
    /// The row that is pointed at in the picture, or reached with the keys.
    private func lit(_ part: Part, _ data: UsageStreetData) -> String? {
        switch pointed ?? spot ?? keyed {
        case .chat(let id) where part == .chats: id.isEmpty ? "more\n" + UsageLists.chats : id
        case .row(let id) where part != .chats: id
        default: nil
        }
    }
    private func turn(_ id: String) { withAnimation(.dashSnappy) { turned = UsageLists.press(id, turned) } }

    /// A list that the arrow keys walk through, and Return opens a row of.
    private func list(_ part: Part, _ at: UsagePlace, _ list: UsageList) -> some View {
        let spot: (String) -> UsageSpot = { part == .chats ? .chat($0) : .row($0) }, shown = list.rows
        return list.frame(width: list.width, alignment: .topLeading)
            .focusable(!shown.isEmpty).focused($focus, equals: part).focusEffectDisabled().pageRing(focus == part && !isQuiet, out: 6)
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard !shown.isEmpty else { return .ignored }
                isQuiet = false
                let i = shown.firstIndex { keyed == spot($0.id) }.map { $0 + (press.key == .upArrow ? -1 : 1) } ?? 0
                keyed = spot(shown[min(max(i, 0), shown.count - 1)].id)
                return .handled
            }
            .onKeyPress(.return) {
                guard let i = shown.firstIndex(where: { keyed == spot($0.id) }), let id = shown[i].turns else { return .ignored }
                // The row that said "N more" is gone then: the keys go on at the first of what it opened.
                let next = rows(part, at, UsageLists.press(id, turned))
                turn(id)
                if !next.contains(where: { $0.id == shown[i].id }), !next.isEmpty { keyed = spot(next[min(i, next.count - 1)].id) }
                return .handled
            }
    }

    /// The last line: all time, the lines AI wrote, and the card with the hours and the sums.
    @ViewBuilder private func foot(_ room: PageRoom) -> some View {
        if known {
            let size = room.pick(12, 11.5)
            HStack(spacing: 0) {
                if let ever = state.ever {
                    Text("\(Text(measure.sum(ever)).font(.page(size, 600)).foregroundStyle(PageInk.label)) all time\(state.only.map { " in " + $0 } ?? "")").help(state.more.since.map { "On record since \($0)." } ?? "")
                }
                if let lines = state.lines {
                    if state.ever != nil { Text("  \u{00B7}  ").accessibilityHidden(true) }
                    Group {
                        if let n = lines.added { Text("\(Text(n.formatted()).font(.page(size, 600)).foregroundStyle(PageInk.label)) lines written by AI, \(state.span.words)") }
                        else { Text("Lines written by AI are still being read") }
                    }
                    .help(UsageLines.left + "\n" + UsageLines.help).accessibilityHint(UsageLines.left)
                }
                Spacer(minLength: 12)
                PageLink("Hours and totals", isBig: room.isBig, isInline: true) { more = true }.popover(isPresented: $more, arrowEdge: .top) { UsageMoreCard(more: state.more, only: state.only) }
            }
            .font(.page(size)).foregroundStyle(PageInk.quiet).lineLimit(1).frame(width: room.w - 2 * room.pad, height: 20).placed(room.pad, room.h - room.pick(32, 25))
        }
    }
}
