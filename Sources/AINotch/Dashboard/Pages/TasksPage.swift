import Combine
import NotchCore
import SwiftUI

// The Background tasks page: every chat is a house with a window for each task (`TasksPicture.swift`), and under it the tasks
// by chat, with Stop and Show chat. What it shows and in which order is `TasksPageModel.swift`. It asks for nothing of its
// own: the scan is the notch's (`CommandsStore`), which is quicker while this page is seen.

struct TasksPage: View {
    @ObservedObject var model: ReleaseBoardModel
    @EnvironmentObject private var window: DashboardState
    @StateObject private var feed = TasksPageFeed()
    @State private var filter = TasksFilter.all
    @AppStorage("dashboard.tasks.sort") private var sort = TasksSort.active

    var body: some View {
        TasksBoard(state: model.fixture ? TasksPageFixture.state("normal", filter: filter, sort: sort, query: model.query) : feed.state, filter: $filter, sort: $sort, actions: feed.actions)
            .onAppear { show(); feed.set(window.visible ? model.sessions : nil) }
            .onDisappear { feed.set(nil) }
            .onChange(of: window.visible) { _, seen in feed.set(seen ? model.sessions : nil) }
            .onChange(of: filter) { show() }
            .onChange(of: sort) { show() }
            .onChange(of: model.query) { show() }
    }
    private func show() { feed.show(filter: filter, sort: sort, query: model.query) }
}

/// What the page asks for. Made once: the rows keep the ones they were drawn with.
struct TasksActions {
    var stop: (String) -> Void = { _ in }
    var chat: (String) -> Void = { _ in }
    var port: (Int) -> Void = { _ in }
    /// Somebody points at the list, or is about to stop something: nothing may move.
    var hold: (Bool) -> Void = { _ in }
    /// Puts the list in order again although it is pointed at.
    var order: () -> Void = {}
    var setup: () -> Void = {}
}

/// Follows the scan while the page is in sight, and publishes only what changed on it.
@MainActor
final class TasksPageFeed: ObservableObject {
    @Published private(set) var state: TasksPageState
    private weak var sessions: SessionStore?
    private var following: AnyCancellable?
    private var filter = TasksFilter.all, sort = TasksSort.active, query = ""
    private var book: TasksBook?
    private var isHeld = false
    private var busy: [String: Double] = [:], busyAt = 0.0
    private(set) var actions = TasksActions()

    init() {
        var first = TasksPageState()
        first.hasScanned = false
        state = first
        actions = TasksActions(stop: { Self.stop($0) }, chat: { [weak self] id in self?.sessions?.sessions.first { $0.id == id }.map { Jump.to($0) } }, port: { CommandsStore.shared.open(port: $0) },
                               hold: { [weak self] in self?.hold($0) }, order: { [weak self] in self?.arrange(anew: true) }, setup: { SetupWindowController.shared.show(page: .machine) })
    }

    /// The row with this id as the store has it now: what was clicked, whatever moved since.
    private static func stop(_ id: String) {
        let store = CommandsStore.shared
        if let task = store.tasks.first(where: { $0.id == id }) { if task.canStop { store.stop(task) } } else if let command = store.commands.first(where: { $0.id == id }) { store.stop(command) }
    }

    func set(_ next: SessionStore?) {
        let store = CommandsStore.shared
        guard let next else {
            if following != nil { store.look(false) }
            following = nil; isHeld = false
            return
        }
        guard following == nil else { return }
        sessions = next
        store.look(true)
        // The store publishes before it changes, so the page is made a moment later.
        following = Publishers.Merge6(store.$tasks.map { _ in () }, store.$commands.map { _ in () }, store.$stopping.map { _ in () }, store.use.$tasks.map { _ in () }, next.$titles.map { _ in () },
                                      next.$now.map { Int($0 / 3) }.removeDuplicates().map { _ in () })
            .throttle(for: .milliseconds(150), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] in MainActor.assumeIsolated { self?.read() } }
        read()
    }

    private func read() {
        guard let sessions else { return }
        let store = CommandsStore.shared
        var i = TasksBook.Input(tasks: store.tasks, commands: store.commands, use: store.use.tasks, stopping: store.stopping, now: Date().timeIntervalSince1970, isOff: !CommandsStore.isEnabled, hasScanned: store.hasScanned)
        for s in sessions.sessions { i.chats[s.id] = .init(name: sessions.title(of: s), tool: s.kind.name, folder: (s.cwd as NSString).lastPathComponent) }
        if store.hasScanned { (i.unread, i.said) = store.unread(sessions: sessions.sessions.filter { !sessions.isReviewSession($0) }) }
        i.busy = smooth(i)
        take(i)
    }

    /// The share over the last seconds, not of one scan: the order follows it.
    private func smooth(_ i: TasksBook.Input) -> [String: Double] {
        let part = 1 - exp(-max(i.now - busyAt, 0) / 8)
        var next: [String: Double] = [:]
        func add(_ id: String, _ share: Double?) { if let share { next[id] = busy[id].map { $0 + (share - $0) * part } ?? share } }
        for (id, use) in i.use { add(id, use.cpu) }
        for c in i.commands { add(c.id, c.hasCPU ? c.cpu : nil) }
        busy = next; busyAt = i.now
        return next
    }

    /// What a scan found.
    func take(_ input: TasksBook.Input) { book = TasksBook(input); arrange() }
    /// Another order or search was asked for: it is there at once, pointed at or not.
    func show(filter: TasksFilter, sort: TasksSort, query: String) {
        guard (filter, sort, query) != (self.filter, self.sort, self.query) else { return }
        (self.filter, self.sort, self.query) = (filter, sort, query)
        arrange(anew: true)
    }
    func hold(_ on: Bool) {
        guard on != isHeld else { return }
        isHeld = on
        if !on { arrange() }
    }

    private func arrange(anew: Bool = false) {
        guard let book else { return }
        let fresh = book.state(filter: filter, sort: sort, query: query), next = isHeld && !anew ? book.held(state, fresh) : fresh
        if next != state { state = next }
    }
}

/// The words over the picture.
struct TasksWords {
    let state: TasksPageState
    static let title = "Background tasks"
    static let about = "What each chat runs in the background: commands, monitors and helpers. Also commands a chat waits for that take long, and what has run a minute in your terminals. A task that ended stays 3 minutes.\n\nCPU and memory are of everything whose process is known; helpers have none. 100% is one processor core.\n\nWhere a chat's log could not be read, what it said last is counted.\n\nStop ends a command and what it runs. An agent or an editor under a command of your terminals is left running."

    var headline: String {
        if state.isOff { return "The list is off" }
        if !state.hasScanned { return "Looking at what runs" }
        let n = state.running
        if n == 0, state.unread > 0 { return Self.unknown }
        if state.isEmpty, n == 0 { return "Nothing running in the background" }
        return n == 0 ? "No task is running" : n == 1 ? "1 task is running" : "\(n) tasks are running"
    }
    var line: String {
        if state.isOff { return "Turn it on in Setup, under Machine." }
        if !state.hasScanned { return "" }
        if state.isEmpty { return blind.isEmpty ? "What a chat starts in the background shows here." : blind }
        let also = state.count.words.dropFirst(state.count.running > 0 ? 1 : 0).joined(separator: " and "), use = [state.cpu.isEmpty ? "" : state.cpu + " CPU", state.memory].filter { !$0.isEmpty }.joined(separator: " and ")
        let over = state.ended == 0 ? "" : state.failed == state.ended ? "\(state.failed) failed" : "\(state.ended) ended lately" + (state.failed > 0 ? ", \(state.failed) of them failed" : "")
        let all = [also.isEmpty || state.running == 0 ? also : "Also " + also, use.isEmpty ? "" : (state.count.all > 1 ? "Together they use " : blind.isEmpty ? "It uses " : "The known one uses ") + use, over].filter { !$0.isEmpty }
        // First what the number may leave out, in few words: in a narrow window the end of the line is cut.
        return [blind, all.isEmpty ? "" : all.joined(separator: ". ") + "."].filter { !$0.isEmpty }.joined(separator: " ")
    }
    /// Said instead of "none" while a chat's log could not be read.
    static let unknown = "No task is known to run"
    /// Which chats could not be read, and what that means for the number.
    private var blind: String {
        guard state.unread > 0 else { return "" }
        let logs = state.unread == 1 ? "1 log not read" : "\(state.unread) logs not read"
        return logs + (state.said > 0 ? ", \(state.said) said to run." : ", so there may be \(state.running > 0 ? "more" : "some").")
    }
}

/// The page itself, from plain values.
struct TasksBoard: View {
    let state: TasksPageState
    @Binding var filter: TasksFilter
    @Binding var sort: TasksSort
    var actions = TasksActions()
    /// For pictures: what the pointer is on.
    var pointed: TasksSpot?
    /// For pictures: the row whose Stop was clicked once.
    var asked: String?

    private enum Part: Hashable { case street, list }
    private typealias S = TasksPageState
    @State private var spot: String?
    @State private var keyed: TasksSpot?
    /// Folded or opened by hand. While something is looked for, everything found is open, and folds for itself.
    @State private var byHand: [String: Bool] = [:]
    @State private var byHandHere: [String: Bool] = [:]
    /// The row whose Stop was clicked once, and how often that was: an older click does not end a newer one's time.
    @State private var armed: String?
    @State private var armedCount = 0
    @State private var isOverList = false
    /// The chat to scroll to.
    @State private var wanted: String?
    @FocusState private var focus: Part?
    @State private var isQuiet = false

    private var isBare: Bool { state.isOff || state.isEmpty }

    var body: some View {
        PageFrame { room in
            let at = TasksPlace(room, isWhole: isBare), set = TasksHouses(state.houses, place: at)
            PageStill(scene: TasksScene(look: .init(houses: set, sleeper: isBare && state.hasScanned && !state.isOff && state.unread == 0, isFog: state.isOff || isBare && state.unread > 0)), water: at.water - DK.bar)
                .frame(width: room.w, height: at.ground - DK.bar).placed(0, DK.bar)
            PageCalm(room: room, top: at.floor + 1, width: room.w, height: at.ground - at.floor - 1)
            names(at, set)
            words(at)
            pointing(at, set)
            PageGround().frame(width: room.w, height: max(room.h - at.ground, 0)).placed(0, at.ground)
            if !isBare {
                controls(room).placed(0, at.ground + room.pick(18, 12))
                list(room).frame(width: room.w, height: max(room.h - at.ground - room.pick(60, 46), 60)).placed(0, at.ground + room.pick(60, 46))
            }
            PageTagLayer(tag: tag(at, set), width: room.w).frame(width: room.w, height: room.h)
        }
        .onChange(of: armed) { hold() }
        .onChange(of: isOverList) { hold() }
        .onChange(of: state.query) { byHandHere = [:] }
        .onChange(of: filter) { byHandHere = [:] }
        .onChange(of: focus) { _, now in
            isQuiet = now != nil && PageFocus.isByMouse
            switch now {
            case _ where isQuiet: keyed = nil
            case .street: keyed = state.houses.first.map { .chat($0.id) }
            case .list: keyed = state.groups.first.map { .chat($0.id) }
            default: keyed = nil
            }
        }
    }
    private func hold() { actions.hold(isOverList || armed != nil) }

    // MARK: The picture

    private func words(_ at: TasksPlace) -> some View {
        let room = at.room, big = room.isBig, words = TasksWords(state: state)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(TasksWords.title).font(.page(big ? 13.5 : 12.5, 650)).foregroundStyle(PageInk.strong)
                InfoMark(text: TasksWords.about)
            }
            HStack(spacing: 9) {
                if !state.hasScanned, !state.isOff { DashSpinner(size: 14) }
                ProductionName(words.headline).font(.page(big ? 28 : 21, 600)).foregroundStyle(PageInk.strong)
            }
            .padding(.top, big ? 3 : 1).accessibilityAddTraits(.isHeader)
            ProductionName(words.line).font(.page(big ? 15 : 13)).foregroundStyle(PageInk.line).padding(.top, big ? 2 : 1)
            if state.isOff { Button("Open Setup") { actions.setup() }.buttonStyle(.page(main: true, room.pick(34, 32))).padding(.top, 12) }
        }
        .frame(width: room.w - 2 * room.pad, alignment: .leading).placed(room.pad, DK.bar + room.pick(14, 6))
    }

    /// How many run over each roof, and under each house the name of its chat.
    private func names(_ at: TasksPlace, _ set: TasksHouses) -> some View {
        let room = at.room, size: CGFloat = room.isBig ? 12 : 11
        return DashKept.view(set) {
            ZStack(alignment: .topLeading) {
                ForEach(set.all, id: \.house.id) { h in
                    if h.house.running > 0, set.hasCounts { Text("\(h.house.running)").font(.page(size, 650)).foregroundStyle(PageInk.strong).placedMiddle(h.x, set.top(h) - room.pick(19, 16)) }
                    if set.hasNames {
                        Text(DKFit.name(h.house.name, width: set.slot - 8, size: size, weight: .medium, lines: 1).first ?? "").font(.page(size, 450)).foregroundStyle(h.house.running > 0 ? PageInk.label : PageInk.far).fixedSize()
                            .placed(h.left, at.floor + room.pick(11, 7))
                    }
                }
                if set.more > 0 { Text("\(set.more) more").font(.page(size, 450)).foregroundStyle(PageInk.label).placedRight(room.w - room.pad, at.floor - room.pick(22, 18)) }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func pointing(_ at: TasksPlace, _ set: TasksHouses) -> some View {
        let room = at.room, high = at.floor - at.sky, ids = set.all.map(\.house.id)
        func find(_ p: CGPoint) -> String? { set.at(p.x).flatMap { p.y > set.top($0) - at.sky - 20 ? $0.house.id : nil } }
        return ZStack(alignment: .topLeading) {
            if let id = shown, let h = set.all.first(where: { $0.house.id == id }) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(focus == .street && !isQuiet ? DK.ring : PageInk.strong.opacity(0.75), lineWidth: focus == .street && !isQuiet ? 2 : 1)
                    .frame(width: h.width + 6, height: at.floor - set.top(h) + 4).placed(h.left - 3, high - (at.floor - set.top(h)) - 3)
            }
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { phase in
                    let next: String? = if case .active(let p) = phase { find(p) } else { nil }
                    if next != spot { spot = next }
                }
                .onTapGesture { p in if let id = find(p) { go(to: id) } }
        }
        .frame(width: room.w, height: at.ground - at.floor + high)
        .focusable(!ids.isEmpty).focused($focus, equals: .street).focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard !ids.isEmpty else { return .ignored }
            isQuiet = false
            let i = ids.firstIndex { keyed == .chat($0) }.map { $0 + (press.key == .leftArrow ? -1 : 1) } ?? 0
            keyed = .chat(ids[min(max(i, 0), ids.count - 1)])
            return .handled
        }
        .onKeyPress(.return) { if case .chat(let id) = keyed { go(to: id); return .handled } else { return .ignored } }
        .accessibilityElement(children: .ignore).accessibilityLabel("A house for each chat with a lit window for each task that runs")
        .accessibilityChildren { ForEach(set.all, id: \.house.id) { h in Button(h.house.name) { go(to: h.house.id) }.accessibilityValue(state.notes[h.house.id] ?? "") } }
        .accessibilityHidden(ids.isEmpty)
        .placed(0, at.floor - high)
    }
    /// The chat the pointer, or the keyboard in the picture, is on.
    private var shown: String? {
        if case .chat(let id) = pointed { return id }
        if let spot { return spot }
        if focus == .street, !isQuiet, case .chat(let id) = keyed { return id }
        return nil
    }
    private func tag(_ at: TasksPlace, _ set: TasksHouses) -> PageTag? {
        guard let id = shown, let h = set.all.first(where: { $0.house.id == id }) else { return nil }
        return PageTag(title: h.house.name, line: state.notes[id] ?? "", at: CGPoint(x: h.x, y: set.top(h) - (h.house.running > 0 ? at.room.pick(18, 14) : 2)))
    }
    private func go(to id: String) {
        if !state.groups.contains(where: { $0.id == id }) { filter = .all }
        if isLooking { byHandHere[id] = true } else { byHand[id] = true }
        wanted = id
    }

    // MARK: The list

    private var isLooking: Bool { !state.query.isEmpty || filter == .ended || filter == .failed }
    private func isOpen(_ g: S.Group) -> Bool { isLooking ? byHandHere[g.id] ?? true : byHand[g.id] ?? g.startsOpen }
    private func turn(_ g: S.Group) { if isLooking { byHandHere[g.id] = !isOpen(g) } else { byHand[g.id] = !isOpen(g) } }

    private func controls(_ room: PageRoom) -> some View {
        let isAnyOpen = state.groups.contains(where: isOpen), big = room.isBig
        func counted(_ f: TasksFilter) -> String { let n = f == .ended ? state.ended : f == .failed ? state.failed : 0; return n > 0 ? "\(f.title) \(n)" : f.title }
        return HStack(spacing: room.pick(14, 10)) {
            DKSegments(label: "Show", items: TasksFilter.allCases.map { ($0, counted($0)) }, selection: $filter, height: big ? 24 : 22, pad: big ? 12 : 10)
            DKSegments(label: "Order", items: TasksSort.allCases.map { ($0, $0.title) }, selection: $sort, height: big ? 24 : 22, pad: big ? 12 : 10)
            Spacer(minLength: 0)
            if state.waiting > 0 {
                Button("\(state.waiting) new") { actions.order() }.buttonStyle(.page(main: true, 26)).help("The list stands still while you point at it. Click to bring it up to date.")
            }
            if !state.groups.isEmpty {
                Button(isAnyOpen ? "Fold all" : "Open all") { for g in state.groups { if isLooking { byHandHere[g.id] = !isAnyOpen } else { byHand[g.id] = !isAnyOpen } } }.buttonStyle(.words(12.5, height: 26, pad: 9))
            }
        }
        .padding(.horizontal, room.pad).frame(width: room.w, height: 28, alignment: .leading)
    }

    private func list(_ room: PageRoom) -> some View {
        let big = room.isBig, columns = TasksColumns(isBig: big), lit: TasksSpot? = focus == .list && !isQuiet ? keyed : nil
        return ScrollViewReader { proxy in
            PageScroll {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    ForEach(state.groups) { g in
                        let open = isOpen(g)
                        Section {
                            if open {
                                ForEach(g.rows) { r in
                                    TasksRowLine(row: r, chat: g.chat, columns: columns, isArmed: armed == r.id || asked == r.id, isOn: lit == .row(r.id) || pointed == .row(r.id), press: press, open: actions.chat, port: actions.port)
                                        .equatable().padding(.horizontal, room.pad)
                                }
                            }
                            Color.clear.frame(height: open ? room.pick(10, 7) : 2)
                        } header: {
                            TasksGroupHead(group: g, isOpen: open, columns: columns, pad: room.pad, isOn: lit == .chat(g.id), turn: { turn(g) }, open: actions.chat).equatable()
                        }
                    }
                }
                .padding(.bottom, 12)
                if state.groups.isEmpty { Text(nothing).font(.page(big ? 13.5 : 12.5)).foregroundStyle(PageInk.quiet).padding(.horizontal, room.pad).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .onHover { isOverList = $0 }
            .onChange(of: wanted) {
                guard let id = wanted else { return }
                // After the filter was changed for it, and its rows are there.
                PageStart.next { withAnimation(Motion.reduce ? nil : .dashSnappy) { proxy.scrollTo(id, anchor: .top) }; wanted = nil }
            }
            .focusable(!state.groups.isEmpty).focused($focus, equals: .list).focusEffectDisabled().pageRing(focus == .list && !isQuiet, out: -3)
            // The Delete key of a Mac types U+007F, which is not SwiftUI's `.delete`.
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return, .delete, "\u{7F}"]) { press in
                // Arrows may repeat. Delete asks first, and a key held down is not the second press.
                if press.phase == .repeat, [.return, .delete, "\u{7F}"].contains(press.key) { return .handled }
                return key(press.key, proxy)
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Tasks by chat")
        }
    }
    private var nothing: String {
        if !state.query.isEmpty { return "Nothing here matches \u{201C}\(state.query)\u{201D}." }
        switch filter { case .failed: return "No task failed in the last 3 minutes."; case .ended: return "No task ended in the last 3 minutes."; default: return state.unread > 0 ? TasksWords.unknown + "." : "No task is running." }
    }

    /// The first click on Stop asks, the second within 5 seconds stops. It goes by the row's own id, never by its place.
    private func press(_ id: String) {
        if HeldKey.isRepeat { return }
        armedCount += 1
        if armed == id { armed = nil; actions.stop(id); return }
        armed = id
        let count = armedCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { MainActor.assumeIsolated { if armedCount == count, armed == id { armed = nil } } }
    }

    private func key(_ key: KeyEquivalent, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let all: [TasksSpot] = state.groups.flatMap { g in [.chat(g.id)] + (isOpen(g) ? g.rows.map { .row($0.id) } : []) }
        guard !all.isEmpty else { return .ignored }
        isQuiet = false
        let i = all.firstIndex { $0 == keyed }
        func group() -> S.Group? { switch keyed { case .chat(let id): state.groups.first { $0.id == id }; case .row(let id): state.groups.first { $0.rows.contains { $0.id == id } }; case nil: nil } }
        func to(_ spot: TasksSpot) {
            keyed = spot
            switch spot { case .chat(let id): proxy.scrollTo(id, anchor: nil); case .row(let id): proxy.scrollTo(id, anchor: .center) }
        }
        switch key {
        case .upArrow, .downArrow: to(all[min(max(i.map { $0 + (key == .upArrow ? -1 : 1) } ?? 0, 0), all.count - 1)])
        case .leftArrow: guard let g = group() else { return .ignored }; if isOpen(g) { turn(g) }; to(.chat(g.id))
        case .rightArrow: guard let g = group() else { return .ignored }; if !isOpen(g) { turn(g) }
        case .return:
            guard let g = group() else { return .ignored }
            if case .chat = keyed { turn(g) } else if let chat = g.chat { actions.chat(chat) }
        default:
            guard case .row(let id) = keyed, let row = group()?.rows.first(where: { $0.id == id }), row.canStop, !row.isStopping else { return .ignored }
            press(id)
        }
        return .handled
    }
}

/// How wide the figures at the right of a line are: the same in every line.
struct TasksColumns: Equatable {
    let isBig: Bool
    var size: CGFloat { isBig ? 13.5 : 12.5 }
    var small: CGFloat { isBig ? 12.5 : 11.5 }
    var row: CGFloat { isBig ? 30 : 25 }
    var head: CGFloat { isBig ? 38 : 32 }
    var state: CGFloat { isBig ? 128 : 116 }
    var cpu: CGFloat { isBig ? 74 : 66 }
    var memory: CGFloat { isBig ? 68 : 60 }
    var chat: CGFloat { isBig ? 88 : 82 }
    var stop: CGFloat { isBig ? 102 : 94 }
    /// Under the name of its chat.
    var inset: CGFloat { isBig ? 50 : 44 }
}

/// A place in a line that keeps its width when there is nothing in it.
private struct TasksSlot<Content: View>: View {
    let width: CGFloat
    @ViewBuilder var content: Content
    var body: some View { ZStack(alignment: .trailing) { Color.clear.frame(width: width, height: 1); content }.frame(width: width, alignment: .trailing) }
}

/// The line of a chat: it stays at the top while its tasks scroll under it.
struct TasksGroupHead: View, Equatable {
    let group: TasksPageState.Group
    let isOpen: Bool
    let columns: TasksColumns
    let pad: CGFloat
    let isOn: Bool
    let turn: () -> Void
    let open: (String) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    nonisolated static func == (a: Self, b: Self) -> Bool { a.same == b.same && a.group.head == b.group.head }
    private nonisolated var same: [Double] { [isOpen ? 1 : 0, isOn ? 1 : 0, columns.isBig ? 1 : 0, pad] }

    var body: some View {
        let c = columns, g = group, isLive = g.running > 0
        HStack(spacing: 0) {
            Button(action: turn) {
                HStack(spacing: 0) {
                    PageChevron(isOpen: isOpen).foregroundStyle(PageInk.quiet).frame(width: 18, alignment: .leading)
                    Group {
                        if g.id == TasksBook.terminals { Image(systemName: "terminal").font(.system(size: c.size)).foregroundStyle(PageInk.label) } else { StreetFace(id: g.id, act: isLive ? .stands : .sleeps, size: c.isBig ? 20 : 17) }
                    }
                    .frame(width: c.inset - 18, alignment: .leading)
                    Text(g.name).font(.page(c.size, 650)).foregroundStyle(isLive ? PageInk.strong : PageInk.quiet).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                    Text([g.tool, g.folder].filter { !$0.isEmpty }.joined(separator: ", ")).font(.page(c.small)).foregroundStyle(PageInk.quiet).lineLimit(1).padding(.leading, 9)
                    Spacer(minLength: 10)
                    ZStack(alignment: .trailing) { Color.clear.frame(width: c.state, height: 1); counts.font(.page(c.small, 500)).fixedSize() }
                    TasksSlot(width: c.cpu + 10) { Text(g.cpu.isEmpty ? "" : g.cpu + " CPU").font(.page(c.small, 600)).foregroundStyle(PageInk.strong) }
                    TasksSlot(width: c.memory) { Text(g.memory).font(.page(c.small, 600)).foregroundStyle(PageInk.strong) }
                }
                .lineLimit(1).frame(height: c.head - 4)
            }
            .buttonStyle(PageRowStyle(isOver: isOn, hasRing: false, out: 8))
            .accessibilityLabel(g.name).accessibilityValue([g.tool, g.folder, g.counts, TasksBook.use(g.cpu, g.memory), isOpen ? "open" : "folded"].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityHint(isOpen ? "Folds its tasks" : "Shows its tasks")
            TasksSlot(width: c.chat + c.stop) {
                if let chat = g.chat { Button("Show chat") { open(chat) }.buttonStyle(.words(c.small, height: 24, pad: 8)).accessibilityLabel("Show chat \(g.name)") }
            }
            .padding(.leading, 8)
        }
        .frame(height: c.head).padding(.horizontal, pad)
        .background(PageGround.color(isDay: scheme == .light, isStrong: contrast == .increased))
        .accessibilityElement(children: .contain)
    }
    private var counts: Text {
        let g = group, over = g.ended - g.failed
        var all: [Text] = []
        if g.running > 0 { all.append(Text("\(g.running) running").foregroundStyle(PageInk.label)) }
        if over > 0 { all.append(Text("\(over) ended").foregroundStyle(PageInk.quiet)) }
        if g.failed > 0 { all.append(Text("\(g.failed) failed").foregroundStyle(PageInk.bad)) }
        return all.enumerated().reduce(Text("")) { $1.offset == 0 ? $1.element : Text("\($0), \($1.element)") }
    }
}
extension TasksPageState.Group {
    /// Without its rows: what its own line shows.
    nonisolated var head: TasksPageState.Group { var g = self; g.rows = []; return g }
}

/// One task. It is drawn again only when something in it changed: a scan of four hundred touches the few that did.
struct TasksRowLine: View, Equatable {
    let row: TasksPageState.Row
    let chat: String?
    let columns: TasksColumns
    let isArmed: Bool, isOn: Bool
    let press: (String) -> Void
    let open: (String) -> Void
    let port: (Int) -> Void
    @State private var isOver = false
    /// How often any row was drawn, for the check.
    @MainActor static var drawn = 0
    nonisolated static func == (a: Self, b: Self) -> Bool { a.row == b.row && a.chat == b.chat && a.columns == b.columns && a.isArmed == b.isArmed && a.isOn == b.isOn }

    var body: some View {
        let _ = (Self.drawn += 1)
        let c = columns, r = row
        HStack(spacing: 0) {
            mark.frame(width: 13).frame(width: 18, alignment: .leading).padding(.leading, c.inset - 18)
            Text(line).lineLimit(1).truncationMode(.tail).help([r.command.isEmpty && r.isCode ? r.title : r.command, r.place].filter { !$0.isEmpty }.joined(separator: "\n"))
            Spacer(minLength: 10)
            ForEach(r.ports.prefix(3), id: \.self) { p in
                Button(":" + String(p)) { port(p) }.buttonStyle(.words(c.small, 550, height: 20, pad: 5)).help("Open http://localhost:\(String(p))").accessibilityLabel("Open localhost port \(String(p))")
            }
            Text(r.isStopping ? "Stopping\u{2026}" : r.state).foregroundStyle(r.end == .failed ? PageInk.bad : PageInk.quiet).frame(width: c.state, alignment: .trailing).help(r.noStop)
            TasksSlot(width: c.cpu + 10) { Text(r.cpu.isEmpty ? "" : r.cpu + " CPU").foregroundStyle(PageInk.label) }
            TasksSlot(width: c.memory) { Text(r.memory).foregroundStyle(PageInk.label) }
            TasksSlot(width: c.chat + c.stop) {
                HStack(spacing: 0) {
                    if let chat, isOver || isOn || r.kind == .agent && r.isRunning { Button("Show chat") { open(chat) }.buttonStyle(.words(c.small, height: 22, pad: 8)).accessibilityLabel("Show chat of \(r.name)") }
                    if r.canStop, !r.isStopping {
                        Button(isArmed ? "Confirm stop" : "Stop") { press(r.id) }.buttonStyle(.words(c.small, isArmed ? 650 : 550, ink: isArmed ? PageInk.bad : PageInk.row, height: 22, pad: 8))
                            .accessibilityLabel((isArmed ? "Confirm stop " : "Stop ") + r.name)
                    }
                    if !r.noStop.isEmpty { Text("No Stop").font(.page(c.small)).foregroundStyle(PageInk.quiet).padding(.horizontal, 8).frame(height: 22).contentShape(Rectangle()).help(r.noStop).accessibilityHidden(true) }
                }
            }
            .padding(.leading, 8)
        }
        .font(.page(c.small)).lineLimit(1).frame(height: c.row)
        .pageRow(PageRowField(isOver: isOver || isOn), out: 8)
        .onHover { isOver = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel(r.name)
        .accessibilityValue([kind, r.command, r.isStopping ? "Stopping" : r.state, TasksBook.use(r.cpu, r.memory), r.noStop].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAction(named: "Show chat") { if let chat { open(chat) } }
    }
    private var kind: String { switch row.kind { case .shell: "Command"; case .monitor: "Monitor"; case .agent: "Helper"; case .long: "Long command"; case .terminal: "In your terminal" } }
    private var line: AttributedString {
        let c = columns, r = row
        var title = AttributedString(r.title)
        title.font = r.isCode ? .system(size: c.small, design: .monospaced) : .page(c.size)
        title.foregroundColor = r.isRunning ? PageInk.row : PageInk.quiet
        guard !r.command.isEmpty else { return title }
        var command = AttributedString("   " + r.command)
        command.font = .system(size: c.small - 1, design: .monospaced); command.foregroundColor = PageInk.far
        return title + command
    }
    private var mark: some View {
        let isOut = !row.isRunning
        return Group {
            switch row.end {
            case nil where row.isGone: Image(systemName: "checkmark").foregroundStyle(PageInk.quiet)
            case nil:
                switch row.kind {
                case .shell, .long, .terminal: RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Color(nsColor: DK.dynamic(light: DK.hex(0xb06a10), dark: DK.hex(0xffc98a)))).frame(width: 9, height: 7)
                case .monitor: Image(systemName: "eye").foregroundStyle(PageInk.label).scaleEffect(0.86)
                case .agent: Image(systemName: "person").foregroundStyle(PageInk.label)
                }
            case .completed: Image(systemName: "checkmark").foregroundStyle(PageInk.quiet)
            case .failed: Image(systemName: "xmark").foregroundStyle(PageInk.bad)
            case .killed, .stopped: Image(systemName: "stop").foregroundStyle(PageInk.quiet)
            }
        }
        .font(.system(size: columns.small - 2, weight: isOut ? .semibold : .regular)).accessibilityHidden(true)
    }
}
