import Foundation
import NotchCore

// What the Background tasks page shows, from plain values: `TasksBook` is everything the last scan found, by chat, and
// `TasksPageState` is that after the filter, the order and the search. While somebody points at the list, `held` keeps the
// rows where they are and only brings their numbers up to date.

enum TasksFilter: String, CaseIterable, Hashable {
    case all, running, ended, failed
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    func has(_ end: BackgroundEnd?) -> Bool { switch self { case .all: true; case .running: end == nil; case .ended: end != nil; case .failed: end == .failed } }
}

enum TasksSort: String, CaseIterable, Hashable {
    case active, longest, memory
    var title: String { switch self { case .active: "Most active"; case .longest: "Longest running"; case .memory: "Most memory" } }
}

/// What of the picture or the list the pointer or the keyboard is on.
enum TasksSpot: Hashable { case chat(String), row(String) }

struct TasksPageState: Equatable {
    enum Kind: Hashable { case shell, monitor, agent, long, terminal }

    /// One line of the list: only what is seen of it, so that a scan that changes nothing to see changes no row.
    struct Row: Identifiable, Equatable {
        var id: String, kind: Kind
        /// Claude's plain line, or the masked command when there is none.
        var title: String, isCode = false
        /// The masked command under a plain line.
        var command = ""
        var state: String, end: BackgroundEnd? = nil
        /// Empty: not known.
        var cpu = "", memory = ""
        var ports: [Int] = []
        var canStop = false, isStopping = false
        /// The folder of a command, or the app a terminal's own runs in.
        var place = ""
        /// Not in the last scan any more, and kept because the list is pointed at.
        var isGone = false
        var isRunning: Bool { end == nil && !isGone }
        var name: String { title }
        /// Why a command or a monitor that runs has no Stop; empty for every other row.
        var noStop: String { isRunning && !canStop && (kind == .shell || kind == .monitor) ? CommandsStore.TaskRow.noStop : "" }
    }

    struct Group: Identifiable, Equatable {
        var id: String
        var name: String, tool = "", folder = ""
        /// The chat that Show chat brings forward; nil: a terminal, or a chat that is gone.
        var chat: String?
        var running = 0, ended = 0, failed = 0
        var cpu = "", memory = ""
        /// Open until it is folded by hand: one where something runs.
        var startsOpen = true
        var rows: [Row] = []
        /// "6 running, 2 ended"
        var counts: String { [running > 0 ? "\(running) running" : nil, ended - failed > 0 ? "\(ended - failed) ended" : nil, failed > 0 ? "\(failed) failed" : nil].compactMap { $0 }.joined(separator: ", ") }
    }

    /// A house of the picture: a chat with a window for every task. They stand in the order the chats began.
    struct House: Identifiable, Hashable {
        enum Light: Hashable { case lit, dark, failed }
        var id: String, name: String
        var isTerminals = false
        /// What runs first, then what ended: in a house with many the lit ones are never left out.
        var windows: [Light] = []
        var running: Int { windows.count { $0 == .lit } }
    }

    var groups: [Group] = []
    var houses: [House] = []
    var count = CommandsCount()
    var ended = 0, failed = 0
    /// Of everything whose process is known, together.
    var cpu = "", memory = ""
    var isOff = false, hasScanned = true
    /// Chats whose log could not be read, and how many tasks they named when they last stopped: those run, as far as is known,
    /// and are in no list. Not known is never said to be none.
    var unread = 0, said = 0
    var filter = TasksFilter.all, sort = TasksSort.active, query = ""
    /// What the picture says of a chat, by its id. Not in the houses: it changes with every scan, and they are drawn then.
    var notes: [String: String] = [:]
    /// New rows that wait until nobody points at the list.
    var waiting = 0

    /// Nothing to list: nothing runs and nothing ended lately, as far as is known.
    var isEmpty: Bool { houses.isEmpty }
    /// The background tasks that run: the number beside the page's name, and the notch's.
    var running: Int { count.running + said }
    var shownRows: Int { groups.reduce(0) { $0 + $1.rows.count } }
}

/// What the scan found, by chat, before the filter and the order.
struct TasksBook {
    /// A chat as the session store knows it.
    struct Chat: Equatable { var name: String, tool = "", folder = "" }
    struct Input {
        var tasks: [CommandsStore.TaskRow] = []
        var commands: [CommandsStore.Command] = []
        var use: [String: TaskUseFeed.Use] = [:]
        var stopping: Set<String> = []
        /// By session.
        var chats: [String: Chat] = [:]
        /// The processor share of each row over the last scans: the order follows this, or it would change with every scan.
        var busy: [String: Double] = [:]
        var now = 0.0
        var isOff = false, hasScanned = true
        var unread = 0, said = 0
    }

    struct Item {
        var row: TasksPageState.Row
        var start: Double, endedAt: Double? = nil
        var cpu: Double?, busy = 0.0, memory: UInt64?
        /// What the search looks through, in small letters.
        var text: String
        var isRunning: Bool { row.end == nil }
    }
    struct Part {
        var head: TasksPageState.Group
        var items: [Item] = []
        var text = ""
        var first: Double { items.map(\.start).min() ?? 0 }
    }

    static let terminals = "terminals"
    /// In the order the chats began; your terminals last.
    private(set) var parts: [Part] = []
    private(set) var base = TasksPageState()
    /// Every row by its id, whatever the filter says.
    private(set) var rows: [String: TasksPageState.Row] = [:]

    init(_ i: Input) {
        base.isOff = i.isOff; base.hasScanned = i.hasScanned
        guard !i.isOff else { return }
        base.unread = i.unread; base.said = i.said
        var all: [String: Part] = [:]
        func add(_ item: Item, to id: String, _ head: @autoclosure () -> TasksPageState.Group) { all[id, default: Part(head: head())].items.append(item) }

        for t in i.tasks {
            let use = i.use[t.id], known = i.chats[t.sessionId], code = t.command ?? ""
            var row = TasksPageState.Row(id: t.id, kind: t.kind == .shell ? .shell : t.kind == .monitor ? .monitor : .agent, title: t.plain ?? t.command ?? "Background task", isCode: t.plain == nil && t.command != nil,
                                         command: t.plain == nil ? "" : code, state: CommandWords.status(t, now: i.now), end: t.end)
            row.ports = t.isRunning ? t.ports : []
            row.canStop = t.canStop; row.isStopping = t.isRunning && i.stopping.contains(t.id)
            if t.isRunning, let use { row.cpu = Self.cpu(use.cpu); row.memory = Self.memory(use.memory) }
            add(Item(row: row, start: t.start, endedAt: t.endedAt, cpu: t.isRunning ? use?.cpu : nil, busy: i.busy[t.id] ?? 0, memory: t.isRunning ? use?.memory : nil, text: Self.text(row)), to: t.sessionId,
                .init(id: t.sessionId, name: known?.name ?? t.owner, tool: known?.tool ?? "", folder: known?.folder ?? "", chat: known == nil ? nil : t.sessionId))
        }
        for c in i.commands {
            var row = TasksPageState.Row(id: c.id, kind: c.fromAgent ? .long : .terminal, title: c.plain ?? c.text, isCode: c.plain == nil, command: c.plain == nil ? "" : c.text, state: "Running " + CommandWords.age(i.now - c.start))
            row.cpu = Self.cpu(c.hasCPU ? c.cpu : nil); row.memory = Self.memory(c.memory)
            row.ports = c.ports; row.canStop = true; row.isStopping = i.stopping.contains(c.id)
            let folder = Self.home(c.cwd)
            row.place = c.fromAgent ? folder : [c.owner, folder].filter { !$0.isEmpty }.joined(separator: ", ")
            let item = Item(row: row, start: c.start, cpu: c.hasCPU ? c.cpu : nil, busy: i.busy[c.id] ?? 0, memory: c.memory > 0 ? c.memory : nil, text: Self.text(row))
            if !c.fromAgent { add(item, to: Self.terminals, .init(id: Self.terminals, name: "In your terminals")); continue }
            let known = c.sessionId.flatMap { i.chats[$0] }, id = c.sessionId ?? "left " + c.owner
            add(item, to: id, .init(id: id, name: known?.name ?? c.owner.replacingOccurrences(of: " (ended)", with: ""), tool: known?.tool ?? "", folder: known?.folder ?? "", chat: known == nil ? nil : c.sessionId))
        }

        parts = all.values.map { p in
            var p = p
            let live = p.items.filter(\.isRunning)
            p.head.running = live.count; p.head.ended = p.items.count - live.count
            p.head.failed = p.items.count { $0.row.end == .failed }
            (p.head.cpu, p.head.memory) = Self.sum(live)
            p.head.startsOpen = !live.isEmpty
            p.text = [p.head.name, p.head.tool, p.head.folder].joined(separator: " ").lowercased()
            return p
        }
        .sorted { ($0.head.id == Self.terminals ? 1 : 0, $0.first, $0.head.id) < ($1.head.id == Self.terminals ? 1 : 0, $1.first, $1.head.id) }
        for p in parts { for item in p.items { rows[item.row.id] = item.row } }

        base.count = CommandsCount(tasks: i.tasks, commands: i.commands)
        base.ended = parts.reduce(0) { $0 + $1.head.ended }; base.failed = parts.reduce(0) { $0 + $1.head.failed }
        (base.cpu, base.memory) = Self.sum(parts.flatMap(\.items).filter(\.isRunning))
        for p in parts { base.notes[p.head.id] = [p.head.counts, Self.use(p.head.cpu, p.head.memory)].filter { !$0.isEmpty }.joined(separator: ". ") }
        base.houses = parts.map { p in
            let order: [TasksPageState.House.Light] = p.items.map { $0.isRunning ? .lit : $0.row.end == .failed ? .failed : .dark }
            return .init(id: p.head.id, name: p.head.name, isTerminals: p.head.id == Self.terminals, windows: order.filter { $0 == .lit } + order.filter { $0 == .failed } + order.filter { $0 == .dark })
        }
    }

    // MARK: Words

    /// A whole percent of one core; nothing below one, as in the notch.
    static func cpu(_ share: Double?) -> String { share.map { $0 >= 0.01 ? "\(Int(($0 * 100).rounded()))%" : "" } ?? "" }
    /// Two figures are enough to compare by, and they stand still while a process breathes.
    static func memory(_ bytes: UInt64?) -> String {
        guard let bytes, bytes > 0 else { return "" }
        let mb = Double(bytes) / 1_048_576
        if mb < 1 { return "<1 MB" }
        if mb < 100 { return "\(Int(mb.rounded())) MB" }
        if mb < 1000 { return "\(Int((mb / 10).rounded()) * 10) MB" }
        return String(format: "%.1f GB", mb / 1024)
    }
    /// "44% CPU, 1.2 GB"; what is not known is left out.
    static func use(_ cpu: String, _ memory: String) -> String { [cpu.isEmpty ? "" : cpu + " CPU", memory].filter { !$0.isEmpty }.joined(separator: ", ") }
    private static func sum(_ items: [Item]) -> (cpu: String, memory: String) {
        let c = items.compactMap(\.cpu), m = items.compactMap(\.memory)
        return (c.isEmpty ? "" : cpu(c.reduce(0, +)), m.isEmpty ? "" : memory(m.reduce(0, +)))
    }
    private static let homeFolder = FileManager.default.homeDirectoryForCurrentUser.path
    static func home(_ path: String?) -> String { path.map { $0 == homeFolder ? "~" : $0.hasPrefix(homeFolder + "/") ? "~" + $0.dropFirst(homeFolder.count) : $0 } ?? "" }
    private static func text(_ r: TasksPageState.Row) -> String { ([r.title, r.command, r.place] + r.ports.map { ":\($0)" }).joined(separator: " ").lowercased() }

    // MARK: Filter, order and search

    /// How busy, in steps: a few percent more or less move nothing.
    static func step(_ share: Double) -> Int { share >= 1 ? 3 : share >= 0.25 ? 2 : share >= 0.05 ? 1 : 0 }
    /// As shown: what reads the same is the same.
    private static func size(_ bytes: UInt64?) -> Double { bytes.map { b in let mb = Double(b) / 1_048_576; return mb < 1000 ? (mb / 50).rounded() : (mb / 102.4).rounded() * 2.05 } ?? -1 }

    private static func before(_ a: [Double], _ b: [Double]) -> Bool? {
        for (x, y) in zip(a, b) where x != y { return x < y }
        return nil
    }
    private static func key(_ i: Item, _ sort: TasksSort) -> [Double] {
        guard i.isRunning else { return [1, -(i.endedAt ?? 0)] }
        switch sort {
        case .active: return [0, -Double(step(i.busy)), i.start]
        case .longest: return [0, i.start]
        case .memory: return [0, -size(i.memory), i.start]
        }
    }
    private static func key(_ p: Part, _ sort: TasksSort) -> [Double] {
        let live = p.items.filter(\.isRunning)
        guard !live.isEmpty else { return [1, -(p.items.compactMap(\.endedAt).max() ?? 0)] }
        switch sort {
        case .active: return [0, -Double(step(live.reduce(0) { $0 + $1.busy })), -Double(live.count), p.first]
        case .longest: return [0, live.map(\.start).min() ?? 0]
        case .memory:
            let known = live.compactMap(\.memory)
            return [0, -size(known.isEmpty ? nil : known.reduce(0, +)), p.first]
        }
    }

    func state(filter: TasksFilter, sort: TasksSort, query: String) -> TasksPageState {
        var out = base
        out.filter = filter; out.sort = sort; out.query = query
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        out.groups = parts.compactMap { p -> (key: [Double], group: TasksPageState.Group)? in
            // A chat that is meant by its name is there with all its rows; else each word is in the row or in the chat.
            let rest = words.filter { !p.text.contains($0) }
            let items = p.items.filter { i in filter.has(i.row.end) && rest.allSatisfy { i.text.contains($0) } }
            guard !items.isEmpty else { return nil }
            var g = p.head
            g.rows = items.map { (Self.key($0, sort), $0.row) }.sorted { Self.before($0.0, $1.0) ?? ($0.1.id < $1.1.id) }.map(\.1)
            return (Self.key(p, sort), g)
        }
        .sorted { Self.before($0.key, $1.key) ?? ($0.group.id < $1.group.id) }.map(\.group)
        return out
    }

    /// The list as it stands, with what is new about its rows. Nothing moves, nothing goes and nothing comes in: a row that is
    /// over says so where it is, and what is new waits (`waiting`).
    func held(_ shown: TasksPageState, _ next: TasksPageState) -> TasksPageState {
        var out = next
        let heads = Dictionary(parts.map { ($0.head.id, $0.head) }, uniquingKeysWith: { a, _ in a })
        var there = Set<String>()
        out.groups = shown.groups.map { old in
            var g = heads[old.id] ?? old
            if heads[old.id] == nil { g.running = 0; g.cpu = ""; g.memory = "" }
            g.startsOpen = old.startsOpen
            g.rows = old.rows.map { r in
                there.insert(r.id)
                if let fresh = rows[r.id] { return fresh }
                var gone = r
                gone.isGone = true; gone.canStop = false; gone.isStopping = false; gone.ports = []; gone.cpu = ""; gone.memory = ""
                if r.end == nil { gone.state = "Ended" }
                return gone
            }
            return g
        }
        out.waiting = next.groups.reduce(0) { $0 + $1.rows.count { !there.contains($0.id) } }
        return out
    }
}
