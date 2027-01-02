import Combine
import NotchCore
import SwiftUI

// The Machine tab: the memory as a house with a window for every GB, beside it how high it stood since the app started
// (`MachinePicture.swift`); under it what development tools hold of it, with the buttons that close them, and
// the switch for a closed lid. What it shows is `MachinePageModel.swift`. The scan is the notch's (`MachineStore`), which is
// quicker while this page is seen.

struct MachinePage: View {
    @ObservedObject var model: ReleaseBoardModel
    @EnvironmentObject private var window: DashboardState
    @StateObject private var feed = MachinePageFeed()

    var body: some View {
        MachineBoard(state: model.fixture ? MachinePageFixture.state("normal", query: model.query) : feed.state, actions: feed.actions)
            .onAppear { feed.show(query: model.query); feed.set(window.visible ? model.machine : nil) }
            .onDisappear { feed.set(nil) }
            .onChange(of: window.visible) { _, seen in feed.set(seen ? model.machine : nil) }
            .onChange(of: model.query) { feed.show(query: model.query) }
    }
}

/// What the page asks for. Made once.
struct MachineActions {
    var press: (String) -> Void = { _ in }
    var bulk: () -> Void = {}
    var lid: (Bool) -> Void = { _ in }
    /// Somebody points at the list: nothing in it may move.
    var hold: (Bool) -> Void = { _ in }
    var setup: () -> Void = {}
}

/// Follows the scan while the page is in sight, and publishes only what changed on it.
@MainActor
final class MachinePageFeed: ObservableObject {
    @Published private(set) var state = MachinePageState()
    private(set) var actions = MachineActions()
    private weak var store: MachineStore?
    private var following: AnyCancellable?
    private var query = "", isHeld = false
    private var fresh = MachinePageState()

    init() {
        actions = MachineActions(press: { [weak self] in self?.press($0) }, bulk: { [weak self] in self?.store?.tapBulk() }, lid: { EffectsPrefs.shared.lidAwake = $0 },
                                 hold: { [weak self] in self?.hold($0) }, setup: { SetupWindowController.shared.show(page: .machine) })
    }

    /// The row with this id as the store has it now: what was clicked, whatever moved or changed since.
    private func press(_ id: String) { if let store, let row = store.snapshot.rows.first(where: { $0.id == id }) { store.tap(row) } }

    func set(_ next: MachineStore?) {
        guard let next else { following = nil; isHeld = false; return }
        guard following == nil else { return }
        store = next
        let lid = LidAwake.shared, scans = Publishers.Merge3(next.feed.$snapshot.map { _ in () }, next.trail.$history.map { _ in () }, next.$config.map { _ in () })
        // The store publishes before it changes, so the page is made a moment later.
        following = Publishers.Merge7(scans, next.$actions.map { _ in () }, next.$bulkArmed.map { _ in () }, next.$note.map { _ in () }, next.$isOn.map { _ in () }, lid.$status.map { _ in () }, EffectsPrefs.shared.$lidAwake.map { _ in () })
            .throttle(for: .milliseconds(60), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] in MainActor.assumeIsolated { self?.read() } }
        read()
    }
    func show(query: String) { self.query = query; if following != nil { read() } }

    private func read() {
        guard let store else { return }
        let lid = LidAwake.shared, status = lid.status
        var i = MachinePageState.Input(snapshot: store.snapshot, config: store.config, history: store.trail.history, actions: store.actions, isBulkArmed: store.bulkArmed, isOn: store.isOn, hasScanned: store.trail.hasScanned)
        i.note = store.note; i.now = Date().timeIntervalSince1970; i.query = query
        i.lid = .init(isOn: EffectsPrefs.shared.lidAwake, canSwitch: lid.helperState() == .ok, line: status.line, isActive: status == .active, isTrouble: { if case .off(let why) = status { why.isTrouble } else { false } }())
        take(MachinePageState.make(i))
    }
    func take(_ next: MachinePageState) { fresh = next; arrange() }
    func hold(_ on: Bool) {
        guard on != isHeld else { return }
        isHeld = on
        if !on { arrange() }
    }
    private func arrange() {
        let next = isHeld ? state.held(fresh) : fresh
        if next != state { state = next }
    }
}

/// What the pointer is on.
enum MachineSpot: Hashable { case time(Double), part(MachineHouse.Part), row(String) }

/// The page itself, from plain values.
struct MachineBoard: View {
    let state: MachinePageState
    var actions = MachineActions()
    /// For pictures: what the pointer is on.
    var pointed: MachineSpot?

    private enum Part: Hashable { case water, list }
    private typealias S = MachinePageState
    @State private var spot: MachineSpot?
    @State private var row: String?
    @State private var isOverList = false
    /// The point of the line, and the row, the keyboard is on.
    @State private var keyedTime: Int?
    @State private var keyedRow: String?
    @FocusState private var focus: Part?
    @State private var isQuiet = false

    private var isBare: Bool { state.source != .ready }
    private var words: MachinePageWords { MachinePageWords(state: state) }
    private var isWaiting: Bool { state.rows.contains(where: \.isUrgent) || state.bulk?.isArmed == true }
    private var overRow: String? { if case .row(let id) = pointed { return id }; return row ?? (focus == .list && !isQuiet ? keyedRow : nil) }

    var body: some View {
        PageFrame { room in
            let at = MachinePlace(room, isWhole: isBare), house = isBare ? nil : MachineHouse(state.memory, place: at)
            PageStill(scene: MachineScene(look: .init(place: at, house: house, level: state.level, isIdle: state.isIdle, isFog: state.source == .off || state.source == .failed)), water: at.water - DK.bar)
                .frame(width: room.w, height: at.ground - DK.bar).placed(0, DK.bar)
            PageCalm(room: room, top: at.floor + 1, width: room.w, height: at.ground - at.floor - 1)
            if let house {
                MachineWater(trail: state.trail, memory: state.memory, level: state.level, nearlyFull: state.nearlyFull, place: at, x1: house.shore).equatable().frame(width: room.w, height: at.ground)
                names(at, house)
                pointing(at, house)
            }
            title(at)
            PageGround().frame(width: room.w, height: max(room.h - at.ground, 0)).placed(0, at.ground)
            if !isBare { lists(room).placed(0, at.ground + room.pick(5, 6)) }
            if let house { PageTagLayer(tag: tag(at, house), width: room.w).frame(width: room.w, height: room.h) }
        }
        .onChange(of: focus) { _, now in
            isQuiet = now != nil && PageFocus.isByMouse
            keyedTime = now == .water && !isQuiet ? state.trail.points.indices.last : nil
            keyedRow = now == .list && !isQuiet ? state.rows.first?.id : nil
        }
        .onChange(of: isOverList) { hold() }
        .onChange(of: isWaiting) { hold() }
        .onChange(of: state.rows.map(\.id)) { if let id = row, !state.rows.contains(where: { $0.id == id }) { row = nil } }
    }
    private func hold() { actions.hold(isOverList || isWaiting) }

    // MARK: Words on the picture

    private func title(_ at: MachinePlace) -> some View {
        let room = at.room, big = room.isBig
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(MachinePageWords.title).font(.page(big ? 13.5 : 12.5, 650)).foregroundStyle(PageInk.strong)
                InfoMark(text: MachinePageWords.about)
                ForEach(state.warnings, id: \.text) { w in
                    Text(w.text).font(.page(big ? 13.5 : 12.5, 600)).foregroundStyle(w.isBad ? PageInk.bad : PageInk.need).fixedSize().padding(.leading, 8)
                }
            }
            HStack(spacing: 9) {
                if state.source == .reading { DashSpinner(size: 14) }
                ProductionName(words.headline).font(.page(big ? 28 : 21, 600)).foregroundStyle(PageInk.strong)
            }
            .padding(.top, big ? 3 : 1).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            ProductionName(words.line).font(.page(big ? 15 : 13)).foregroundStyle(PageInk.line).padding(.top, big ? 2 : 1)
            if state.source == .off { Button("Open Setup") { actions.setup() }.buttonStyle(.page(main: true, room.pick(34, 32))).padding(.top, 12) }
        }
        .frame(width: room.w - 2 * room.pad, alignment: .leading).placed(room.pad, DK.bar + room.pick(14, 6))
    }

    /// The hours under the water, and under the house what a window is.
    private func names(_ at: MachinePlace, _ house: MachineHouse) -> some View {
        let room = at.room, size: CGFloat = room.isBig ? 12 : 11, y = at.floor + room.pick(10, 7), width = house.shore - at.x0, t = state.trail, held = overRow.flatMap { id in state.rows.first { $0.id == id && $0.kind != .gone } }
        return ZStack(alignment: .topLeading) {
            ForEach(MachineTicks.make(from: t.start, to: t.now, width: width, least: room.pick(92, 78)), id: \.at) { tick in
                let x = at.x0 + width * CGFloat((tick.at - t.start) / max(t.now - t.start, 1))
                if x > at.x0 + 16, x < house.shore - 52 { Text(tick.name).font(.page(size, 450)).foregroundStyle(PageInk.axis).placedMiddle(x, y) }
            }
            Text("Now").font(.page(size, 600)).foregroundStyle(PageInk.label).fixedSize().placedRight(house.shore, y)
            if state.nearlyFull > 0 { Text("Nearly full").font(.page(size, 500)).foregroundStyle(PageInk.need).fixedSize().placed(at.x0, at.y(Double(state.nearlyFull), of: state.memory.total) - room.pick(17, 15)) }
            Text(held.map { "\($0.title) holds \($0.size)" } ?? "A window is \(house.unitName)").font(.page(size, held == nil ? 450 : 600)).foregroundStyle(held == nil ? PageInk.axis : PageInk.strong).lineLimit(1).placedMiddle(house.left + house.width / 2, y)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    // MARK: Pointing

    /// The time the pointer, or the keyboard, is on, as a part of the line.
    private var time: Double? {
        if case .time(let x) = pointed { return x }
        if case .time(let x) = spot { return x }
        if focus == .water, !isQuiet, let i = keyedTime, state.trail.points.indices.contains(i) { return i == state.trail.points.count - 1 ? 1 : state.trail.points[i].x }
        return nil
    }
    private var part: MachineHouse.Part? { if case .part(let p) = pointed ?? spot { return p }; return nil }

    private func pointing(_ at: MachinePlace, _ house: MachineHouse) -> some View {
        let room = at.room, width = house.shore - at.x0, top = house.eaves - house.roof
        func find(_ p: CGPoint) -> MachineSpot? {
            if p.x >= at.x0 - 4, p.x <= house.shore + 4, p.y >= at.all - 8 { return .time(min(max((p.x - at.x0) / width, 0), 1)) }
            return house.window(at: p).map { .part(house.part($0)) }
        }
        return ZStack(alignment: .topLeading) {
            if let id = overRow, let r = state.rows.first(where: { $0.id == id }), r.kind != .gone { ForEach(house.windows(mb: r.mb), id: \.self) { ring(house.frame($0), top) } }
            if let part { ForEach((0..<house.count).filter { house.part($0) == part }, id: \.self) { ring(house.frame($0), top) } }
            if let x = time, let p = reading(x) {
                let px = at.x0 + width * x
                Rectangle().fill(PageInk.strong.opacity(0.45)).frame(width: 1, height: at.none - at.all).placed(px - 0.5, at.all - top)
                if let p { Circle().fill(PageInk.strong).frame(width: 7, height: 7).placed(px - 3.5, at.y(Double(p.used), of: state.memory.total) - top - 3.5) }
            }
            if focus == .water, !isQuiet { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(DK.ring, lineWidth: 2).frame(width: width + 12, height: at.none - at.all + 12).placed(at.x0 - 6, at.all - top - 6) }
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { phase in
                    let next: MachineSpot? = if case .active(let p) = phase { find(CGPoint(x: p.x, y: p.y + top)) } else { nil }
                    if next != spot { spot = next }
                }
        }
        .frame(width: room.w, height: at.floor - top)
        .focusable(!state.trail.isEmpty).focused($focus, equals: .water).focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard let last = state.trail.points.indices.last else { return .ignored }
            isQuiet = false
            // A tenth of the line with Option, as in other charts of the page.
            let step = press.modifiers.contains(.option) ? max(last / 10, 1) : 1
            keyedTime = min(max((keyedTime ?? last) + (press.key == .leftArrow ? -step : step), 0), last)
            return .handled
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Memory in use since AI Notch started").accessibilityAddTraits(.isImage)
        // What the keys or the pointer are on, as the tag says it; else the whole in a sentence.
        .accessibilityValue(tag(at, house).map { "\($0.title), \($0.line)" } ?? MachineChartWords(state).spoken).accessibilityChartDescriptor(MachineChartWords(state))
        .placed(0, top)
    }
    private func ring(_ f: CGRect, _ top: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(PageInk.strong.opacity(0.85), lineWidth: 1).frame(width: f.width + 5, height: f.height + 5).placed(f.minX - 2.5, f.minY - top - 2.5).allowsHitTesting(false)
    }

    /// What the line says at a place: nil before it begins, and nil in it where nobody scanned.
    private func reading(_ x: Double) -> MachineTrailLine.Point?? {
        let t = state.trail
        if x >= 0.9995 { return .some(.init(x: 1, at: t.now, used: state.memory.used, compressed: state.memory.compressed, level: state.level)) }
        guard let i = t.point(at: x) else { return nil }
        if i + 1 < t.points.count, t.points[i + 1].isAfterGap, x > t.points[i].to { return .some(nil) }
        return .some(t.points[i])
    }
    private func tag(_ at: MachinePlace, _ house: MachineHouse) -> PageTag? {
        if let part {
            guard let f = (0..<house.count).last(where: { house.part($0) == part }).map(house.frame) else { return nil }
            let m = state.memory, middle = house.left + house.width / 2
            return switch part {
            case .compressed: PageTag(title: "Compressed", line: "\(MachinePageWords.size(m.compressed)), packed together to make room", at: CGPoint(x: middle, y: f.minY - 4))
            case .used: PageTag(title: "In use", line: "\(MachinePageWords.size(m.used)), \(MachinePageWords.size(m.compressed)) of it compressed", at: CGPoint(x: middle, y: f.minY - 4))
            case .free: PageTag(title: "Free", line: "\(MachinePageWords.size(m.free)), with what macOS can take back at once", at: CGPoint(x: middle, y: f.minY - 4))
            }
        }
        guard let x = time, let p = reading(x) else { return nil }
        let t = state.trail, px = at.x0 + (house.shore - at.x0) * x
        guard let p else { return PageTag(title: MachinePageWords.clock(t.start + (t.now - t.start) * x, now: t.now), line: "Nothing was read then", at: CGPoint(x: px, y: at.none - 30)) }
        return PageTag(title: x >= 0.9995 ? "Now" : MachinePageWords.clock(p.at, now: t.now), line: words.point(p), at: CGPoint(x: px, y: at.y(Double(p.used), of: state.memory.total) - 6))
    }

    // MARK: The lists

    private func lists(_ room: PageRoom) -> some View {
        let gap = room.pick(64, 30), all = room.w - 2 * room.pad - gap, long = (all * 0.66).rounded(.down)
        return PageLists(room: room, top: MachinePlace(room).ground, spacing: gap, foot: 8) {
            processes(room, width: long).frame(width: long, alignment: .topLeading)
            VStack(alignment: .leading, spacing: room.pick(22, 14)) { lid(room); facts(room) }.frame(width: all - long, alignment: .topLeading)
        }
    }

    private func processes(_ room: PageRoom, width: CGFloat) -> some View {
        let big = room.isBig, small: CGFloat = big ? 12.5 : 11.5
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("Development processes").font(.page(big ? 13.5 : 12.5, 650)).foregroundStyle(PageInk.strong).accessibilityAddTraits(.isHeader)
                    if state.found > 0 { Text("\(state.found), \(MachineStore.size(state.foundMB))").font(.page(small, 450)).foregroundStyle(PageInk.quiet) }
                    InfoMark(text: MachinePageWords.listAbout)
                }
                .fixedSize()
                Spacer(minLength: 0)
                if let note = state.note { Text(note).font(.page(small, 500)).foregroundStyle(PageInk.label).fixedSize().transition(.opacity) }
                if let bulk = state.bulk {
                    Button(bulk.text) { actions.bulk() }.buttonStyle(.page(main: bulk.isArmed, 24)).fixedSize()
                        .help("Closes idle Metro, Jest, Gradle and Kotlin, after a second click. Never the emulator or a simulator.")
                        .accessibilityLabel(bulk.isArmed ? "Confirm closing idle processes" : "Close idle processes").accessibilityValue("\(bulk.count)")
                }
            }
            .frame(height: 26).padding(.bottom, big ? 7 : 3)
            if state.rows.isEmpty { Text(words.nothing).font(.page(big ? 13.5 : 12.5)).foregroundStyle(PageInk.quiet).padding(.top, 2) }
            rows(room, width)
        }
        .animation(Motion.reduce ? nil : .pageWords, value: state.note)
    }

    private func rows(_ room: PageRoom, _ width: CGFloat) -> some View {
        let big = room.isBig, size: CGFloat = big ? 13.5 : 12.5, name = min((state.rows.map { DKFit.width($0.title, size, .medium) }.max() ?? 0) + 4, width * 0.3), most = Double(max(state.largestMB, 1))
        return LazyVStack(spacing: 0) {
            ForEach(state.rows) { r in
                MachineRowLine(row: r, name: max(name, big ? 130 : 105), share: Double(r.mb) / most, isBig: big, isOn: overRow == r.id, press: actions.press).equatable()
                    .onHover { over in if over { row = r.id } else if row == r.id { row = nil } }
            }
        }
        // The air between the lines counts too.
        .contentShape(Rectangle()).onHover { isOverList = $0 }
        .focusable(!state.rows.isEmpty).focused($focus, equals: .list).focusEffectDisabled().pageRing(focus == .list && !isQuiet, out: 6)
        // The Delete key of a Mac types U+007F, which is not SwiftUI's `.delete`.
        .onKeyPress(keys: [.upArrow, .downArrow, .delete, "\u{7F}"]) { press in
            guard !state.rows.isEmpty else { return .ignored }
            isQuiet = false
            let i = state.rows.firstIndex { $0.id == keyedRow }
            if press.key == .delete || press.key == "\u{7F}" {
                // Delete asks first, and a key held down is not the second press.
                if press.phase == .repeat { return .handled }
                guard let i, state.rows[i].button != nil, !state.rows[i].isClosing else { return .ignored }
                actions.press(state.rows[i].id)
            } else { keyedRow = state.rows[min(max(i.map { $0 + (press.key == .upArrow ? -1 : 1) } ?? 0, 0), state.rows.count - 1)].id }
            return .handled
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Development processes")
    }

    private func lid(_ room: PageRoom) -> some View {
        let big = room.isBig, lid = state.lid, small: CGFloat = big ? 12.5 : 11.5
        return VStack(alignment: .leading, spacing: big ? 4 : 2) {
            HStack(spacing: 7) {
                Text("Stay awake with the lid closed").font(.page(big ? 13.5 : 12.5, 650)).foregroundStyle(PageInk.strong).lineLimit(1)
                InfoMark(text: MachineWords.lidAbout)
                Spacer(minLength: 4)
                Toggle("Stay awake with the lid closed", isOn: Binding(get: { lid.isOn }, set: { actions.lid($0) })).toggleStyle(.switch).controlSize(.mini).labelsHidden().disabled(!lid.canSwitch)
                    .accessibilityLabel("Stay awake with the lid closed").accessibilityHint(lid.line)
            }
            .frame(height: 26)
            Text(lid.line).font(.page(small)).foregroundStyle(lid.isTrouble ? PageInk.need : lid.isActive ? PageInk.row : PageInk.quiet).fixedSize(horizontal: false, vertical: true)
            if !lid.canSwitch { PageLink("Open Setup", isBig: big) { actions.setup() }.padding(.top, 2) }
        }
    }

    private func facts(_ room: PageRoom) -> some View {
        let big = room.isBig, m = state.memory, t = state.trail
        func line(_ name: String, _ note: String = "", _ value: String, _ ink: Color = PageInk.strong) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(name).foregroundStyle(PageInk.row)
                if !note.isEmpty { Text(note).font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.quiet) }
                Spacer(minLength: 8)
                Text(value).font(.page(big ? 13.5 : 12.5, 550)).foregroundStyle(ink)
            }
            .font(.page(big ? 13.5 : 12.5)).lineLimit(1).frame(height: big ? 26 : 21)
            .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue([value, note].filter { !$0.isEmpty }.joined(separator: ", ")).accessibilityAddTraits(.isStaticText)
        }
        return VStack(alignment: .leading, spacing: 0) {
            PageHeading(title: "Memory", isBig: big).padding(.bottom, big ? -6 : -2)
            line("Free", "", MachinePageWords.size(m.free), state.level == .critical ? PageInk.bad : state.level == .warning ? PageInk.need : PageInk.strong)
            line("Compressed", "", MachinePageWords.size(m.compressed))
            line("Pressure", "", MachineWords.pressure(m.pressure), m.pressure == .critical ? PageInk.bad : m.pressure == .warning ? PageInk.need : PageInk.strong)
            if let p = t.peak { line("Highest", "at \(MachinePageWords.clock(p.at, now: t.now))", MachinePageWords.size(p.used)) }
        }
    }
}

/// One process. It is drawn again only when something in it changed.
struct MachineRowLine: View, Equatable {
    let row: MachinePageState.Row
    let name: CGFloat, share: Double
    let isBig: Bool, isOn: Bool
    let press: (String) -> Void
    nonisolated static func == (a: Self, b: Self) -> Bool { a.row == b.row && a.name == b.name && a.share == b.share && a.isBig == b.isBig && a.isOn == b.isOn }

    var body: some View {
        let r = row, size: CGFloat = isBig ? 13.5 : 12.5, small: CGFloat = isBig ? 12.5 : 11.5, isGone = r.kind == .gone
        HStack(spacing: 10) {
            Image(systemName: r.icon).font(.system(size: small)).foregroundStyle(isGone ? PageInk.far : PageInk.label).frame(width: 18).accessibilityHidden(true)
            Text(r.title).font(.page(size, 450)).foregroundStyle(isGone ? PageInk.quiet : PageInk.row).truncationMode(.middle).frame(width: name, alignment: .leading)
            ZStack { if !isGone { UsageShare(share: share, height: 6, color: PageInk.bar) } }.frame(minWidth: 30, maxWidth: .infinity).frame(height: 6)
            Text(isGone ? "" : r.size).font(.page(size, 550)).foregroundStyle(PageInk.strong).frame(width: isBig ? 62 : 56, alignment: .trailing)
            // In a small window the bar needs the room more.
            Text(isGone ? "" : isBig ? r.use : r.cpu).font(.page(small)).foregroundStyle(PageInk.quiet).frame(width: isBig ? 160 : 62, alignment: .leading).padding(.leading, isBig ? 8 : 2).help(r.use)
            Text(r.state).font(.page(small, r.kind == .idle ? 550 : 400)).foregroundStyle(r.kind == .idle ? PageInk.need : r.kind == .inUse ? PageInk.row : PageInk.quiet).frame(width: isBig ? 64 : 58, alignment: .leading)
            ZStack(alignment: .trailing) {
                Color.clear.frame(height: 1)
                if let button = r.button {
                    Button(button) { press(r.id) }.buttonStyle(.words(small, r.isUrgent ? 650 : 550, ink: r.isUrgent ? PageInk.bad : PageInk.row, height: isBig ? 24 : 21, pad: 8)).fixedSize()
                        .disabled(r.isClosing).help(r.help).accessibilityLabel("\(button) \(r.title)")
                } else if !r.help.isEmpty { Text("\u{2014}").font(.page(small)).foregroundStyle(PageInk.quiet).padding(.trailing, 8).help(r.help) }
            }
            .frame(width: isBig ? 138 : 126)
        }
        .lineLimit(1).frame(height: isBig ? 32 : 26).contentShape(Rectangle()).pageRow(PageRowField(isOver: isOn), out: 8)
        .accessibilityElement(children: .contain).accessibilityLabel(r.title).accessibilityValue([isGone ? "" : r.size, r.state, isGone ? "" : r.use].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// For VoiceOver: the line as a chart it can play.
struct MachineChartWords: AXChartDescriptorRepresentable {
    let state: MachinePageState
    init(_ s: MachinePageState) { state = s }
    var spoken: String {
        let m = state.memory, t = state.trail
        return "Now \(MachinePageWords.size(m.used)) of \(MachinePageWords.whole(m.total))." + (t.peak.map { " Highest \(MachinePageWords.size($0.used)) at \(MachinePageWords.clock($0.at, now: t.now))." } ?? "")
    }
    func makeChartDescriptor() -> AXChartDescriptor {
        let t = state.trail, total = Double(max(state.memory.total, 1)) / 10
        let x = AXNumericDataAxisDescriptor(title: "Time", range: t.start...max(t.now, t.start + 1), gridlinePositions: []) { MachinePageWords.clock($0, now: t.now) }
        let y = AXNumericDataAxisDescriptor(title: "Memory in use", range: 0...total, gridlinePositions: []) { MachinePageWords.size(Int(($0 * 10).rounded())) }
        return AXChartDescriptor(title: "Memory in use", summary: spoken, xAxis: x, yAxis: y, series: [
            AXDataSeriesDescriptor(name: "In use", isContinuous: true, dataPoints: t.points.map { AXDataPoint(x: $0.at, y: Double($0.used) / 10) })])
    }
}
