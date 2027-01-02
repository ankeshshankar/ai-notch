import Foundation
import NotchCore

// What the Machine page shows, as plain values, made from the machine guard's last scan. The memory, the warnings, the states
// and the words on the buttons are `MachineStore`'s and `MachineWords`'; the page adds the
// memory since the app started and a search.

struct MachinePageState: Equatable {
    enum Source: Equatable { case off, reading, failed, ready }
    /// In tenths of a GB, as the scan has them.
    struct Memory: Equatable {
        var used = 0, compressed = 0, total = 0
        var pressure = MachineMemory.Pressure.normal
        var free: Int { max(total - used, 0) }
    }
    struct Warning: Equatable { var text: String, isBad: Bool }
    struct Row: Equatable, Identifiable {
        enum Kind: Equatable { case idle, inUse, running, gone }
        var id: String, title: String, icon: String
        var mb: Int, size: String
        /// "9 processes", and "8% CPU" from one percent on.
        var processes: String, cpu: String
        var kind: Kind, state: String
        /// What its button says; nil without one.
        var button: String?
        var isUrgent = false, isClosing = false
        /// Why it has no button, or what the button does.
        var help = ""
    }
    struct Bulk: Equatable { var text: String, count: Int, isArmed: Bool }
    struct Lid: Equatable { var isOn = false, canSwitch = true, line = "", isActive = false, isTrouble = false }

    var source = Source.reading
    var memory = Memory()
    var level = MachineStore.Level.normal
    var warnings: [Warning] = []
    /// From this much on the memory counts as nearly full.
    var nearlyFull = 0
    var trail = MachineTrailLine()
    var rows: [Row] = []
    /// All there are and what they hold, whatever is looked for.
    var found = 0, foundMB = 0, largestMB = 0
    /// Nothing of them works at the moment.
    var isIdle = true
    var bulk: Bulk?
    var note: String?
    var lid = Lid()
    var query = ""

    struct Input {
        var snapshot = MachineSnapshot()
        var config = MachineConfig()
        var history = MachineHistory()
        var actions: [String: MachineStore.RowAction] = [:]
        var isBulkArmed = false, isOn = true, hasScanned = true
        var note: String?
        var lid = Lid()
        var now = 0.0
        var query = ""
    }

    static func make(_ i: Input) -> MachinePageState {
        var s = MachinePageState()
        s.query = i.query.trimmingCharacters(in: .whitespaces); s.lid = i.lid
        guard i.isOn else { s.source = .off; return s }
        guard i.hasScanned else { return s }
        guard i.snapshot.ok, let m = i.snapshot.memory else { s.source = .failed; return s }
        s.source = .ready
        s.memory = Memory(used: m.usedTenths, compressed: min(m.compressedTenths, m.usedTenths), total: m.totalTenths, pressure: m.pressure)
        s.level = MachineStore.level(m, warnBelowMB: i.config.warnBelowMB)
        s.warnings = MachineStore.warnings(i.snapshot, i.config).map { Warning(text: $0, isBad: $0 == "Critical pressure") }
        s.nearlyFull = max(m.totalTenths - Int((Double(i.config.warnBelowMB) * 10 / 1024).rounded()), 0)
        s.trail = MachineTrailLine(i.history, now: i.now)
        let all = i.snapshot.rows
        s.found = all.count; s.foundMB = all.reduce(0) { $0 + $1.footprintMB }; s.largestMB = all.map(\.footprintMB).max() ?? 0
        s.isIdle = !all.contains { !$0.state.isIdle && $0.cpuLastMinute >= 0.01 }
        s.rows = all.filter { s.query.isEmpty || "\($0.title) \($0.kind.label)".localizedCaseInsensitiveContains(s.query) }.map { row($0, i.actions[$0.id]) }
        // "Close idle" closes all of them, so it is not offered beside a part of the list.
        let idle = s.query.isEmpty ? MachineStore.idleRows(all, i.actions) : []
        if !idle.isEmpty { s.bulk = Bulk(text: MachineWords.bulk(idle, isArmed: i.isBulkArmed), count: idle.count, isArmed: i.isBulkArmed) }
        s.note = i.note
        return s
    }

    private static func row(_ r: MachineRow, _ action: MachineStore.RowAction?) -> Row {
        var next = Row(id: r.id, title: r.title, icon: r.kind.icon, mb: r.footprintMB, size: MachineStore.size(r.footprintMB), processes: MachineWords.processes(r), cpu: r.cpuLastMinute >= 0.01 ? MachineWords.cpu(r) : "",
                       kind: r.state.isIdle ? .idle : r.state == .inUse ? .inUse : .running, state: MachineStore.stateText(r.state))
        if r.canClose {
            next.button = MachineWords.button(r, action); next.isUrgent = MachineWords.isUrgent(action); next.isClosing = action == .closing; next.help = help(r, action)
        } else if r.kind.action != .none { next.help = r.whyNot ?? "" }
        return next
    }
    private static func help(_ r: MachineRow, _ action: MachineStore.RowAction?) -> String {
        switch action {
        case .forceQuit?, .confirmForce?: return "It still runs 5 seconds after it was asked to close. Force quit ends it at once, after a second click."
        case .failed(let why)?: return why
        default:
            if r.kind == .simulator { return "Shuts this simulator down." }
            let after = " If it still runs 5 seconds later, Force quit is offered."
            return r.state.isIdle ? "Closes it." + after : "It is not idle: a second click closes it." + after
        }
    }

    /// While somebody points at the list nothing in it moves: what is there keeps its place, what ended stays as a line without
    /// a button, and what is new comes last.
    func held(_ next: MachinePageState) -> MachinePageState {
        guard source == .ready, next.source == .ready, query == next.query else { return next }
        var s = next, left = Dictionary(next.rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        s.rows = rows.map { old in
            if let now = left.removeValue(forKey: old.id) { return now }
            var gone = old
            gone.kind = .gone; gone.state = "ended"; gone.button = nil; gone.isUrgent = false; gone.isClosing = false; gone.help = ""
            return gone
        } + next.rows.filter { left[$0.id] != nil }
        return s
    }
}

extension MachinePageState.Row {
    var use: String { cpu.isEmpty ? processes : "\(processes), \(cpu)" }
}

/// The history as the picture needs it: where each point lies in the time shown, and how high.
struct MachineTrailLine: Equatable {
    struct Point: Equatable {
        /// 0 the start, 1 now; `to` is the last scan in it.
        var x: Double, to = 1.0
        var at: Double, used: Int, compressed: Int
        var level = MachineStore.Level.normal
        var isAfterGap = false
    }
    var points: [Point] = []
    var start = 0.0, now = 0.0
    var peak: MachineHistory.Peak?

    init() {}
    /// At least this much time is shown, so the first scans are not stretched over the whole width.
    static let least = 300.0
    init(_ h: MachineHistory, now: Double) {
        guard let first = h.start, let last = h.samples.last else { return }
        // To ten seconds: a scan that finds nothing new changes nothing here.
        let now = max((now / 10).rounded(.down) * 10, last.at)
        start = min(first, now - Self.least); self.now = now; peak = h.peak
        let span = now - start
        for (i, s) in h.samples.enumerated() {
            // The newest one grows with every scan; until the next it goes on to now.
            points.append(Point(x: (s.at - start) / span, to: i == h.samples.count - 1 ? 1 : (s.until - start) / span, at: s.at, used: s.used, compressed: s.compressed, level: s.level, isAfterGap: s.isAfterGap))
        }
    }
    var isEmpty: Bool { points.isEmpty }
    /// The point whose time holds at a place on the line; nil before the first, and where nobody scanned.
    func point(at x: Double) -> Int? { points.lastIndex { $0.x <= x } }
}

/// The words over the picture and in the lists.
struct MachinePageWords {
    let state: MachinePageState
    static let title = "Machine"
    static let about = "The memory of this Mac, and what development tools hold of it: Metro, Jest, Gradle, Kotlin, the emulator and simulators. What is free counts as macOS counts it, with what it can take back at once.\n\nCompressed is memory macOS packed together to make room. When much is compressed the Mac gets slow.\n\nThe line starts when AI Notch starts, and is not kept."
    static let listAbout = "How much each holds, with everything it started. Idle means nobody used it for a while; Close idle closes those, never the emulator or a simulator.\n\nEditors, terminals and your chats are never listed or closed."

    static func size(_ tenths: Int) -> String { MachineStore.gigabytes(tenths: tenths) }
    private static func number(_ tenths: Int) -> String { String(format: "%.1f", Double(tenths) / 10) }
    /// "48 GB", not "48.0 GB".
    static func whole(_ tenths: Int) -> String { tenths % 10 == 0 ? "\(tenths / 10) GB" : size(tenths) }

    var headline: String {
        switch state.source {
        case .off: "The machine guard is off"
        case .reading: "Looking at the memory"
        case .failed: "The memory could not be read"
        case .ready: "\(Self.number(state.memory.used)) of \(Self.whole(state.memory.total)) in use"
        }
    }
    var line: String {
        switch state.source {
        case .off: "Turn it on in Setup, under Machine."
        case .reading: ""
        case .failed: "It is tried again every few seconds."
        case .ready: "\(Self.size(state.memory.compressed)) of it is compressed. Memory pressure is \(MachineWords.pressure(state.memory.pressure))."
        }
    }
    var nothing: String { state.query.isEmpty ? "No development processes running." : "No process here matches \u{201C}\(state.query)\u{201D}." }
    /// "2:40 PM", with the day when it is not today's.
    static func clock(_ t: Double, now: Double) -> String { ClockTime.day(t, now: now) }
    func point(_ p: MachineTrailLine.Point) -> String { "\(Self.size(p.used)) in use, \(Self.size(p.compressed)) compressed" }
}
