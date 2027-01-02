import DashCore
import NotchCore
import SwiftUI

// Automatic runs on the Agents page: chats that another chat or a script started. They stand closed under the chat that
// started them, or together in one row at the end of the list, and open on a click. They are in no count of agents.

/// One line of the list.
enum AgentsLine: Identifiable, Equatable {
    case chat(AgentsRow)
    /// "2 automatic runs", under the chat that started them.
    case started(AgentsRow)
    case run(AgentsRow)
    /// "28 automatic runs", at the end.
    case others

    static let othersKey = "runs"
    static func key(_ chat: String) -> String { othersKey + ":" + chat }
    var id: String { switch self { case .chat(let r), .run(let r): r.id; case .started(let r): Self.key(r.id); case .others: Self.othersKey } }
    /// The chat or run that a click picks.
    var row: AgentsRow? { switch self { case .chat(let r), .run(let r): r; case .started, .others: nil } }

    func height(open: Bool, doing: CGFloat, big: Bool) -> CGFloat {
        switch self {
        case .chat(let r): r.height(open: open, doing: doing, big: big)
        case .started: AgentsRow.kidHeight(big) + AgentsRow.kidsEnd(big)
        case .run: Self.runHeight(big)
        case .others: big ? 46 : 36
        }
    }
    /// What of it must be above the list's edge to be drawn.
    func least(_ big: Bool) -> CGFloat {
        switch self { case .chat: AgentsRow.mainHeight(big); case .started: AgentsRow.kidHeight(big); case .run, .others: height(open: false, doing: 0, big: big) }
    }
    static func runHeight(_ big: Bool) -> CGFloat { big ? 30 : 25 }

    /// Chats with the runs they started, then the row of the others. A search opens what it finds; a count that was clicked
    /// shows agents only.
    static func list(_ s: AgentsSnapshot, filter: AgentsFilter?, query: String, opened: Set<String>) -> [AgentsLine] {
        func found(_ runs: [AgentsRow]) -> [AgentsRow] { query.isEmpty ? runs : runs.filter { $0.matches(query) } }
        var out: [AgentsLine] = []
        for row in s.rows where filter == nil || row.tone == filter?.tone {
            let runs = found(row.runs)
            guard query.isEmpty || row.matches(query) || !runs.isEmpty else { continue }
            out.append(.chat(row))
            if !runs.isEmpty { out.append(.started(row)); if opened.contains(key(row.id)) || !query.isEmpty { out += runs.map(AgentsLine.run) } }
        }
        let others = found(s.automatic)
        if filter == nil, !others.isEmpty { out.append(.others); if opened.contains(othersKey) || !query.isEmpty { out += others.map(AgentsLine.run) } }
        return out
    }

    /// What is below the list's edge: "3 more below, all finished", or the runs when no chat is.
    static func more(_ below: [AgentsLine], runs: Int) -> String {
        let chats = below.compactMap { if case .chat(let r) = $0 { r } else { nil } }
        if !chats.isEmpty { return more(chats) }
        if below.contains(.others) { return AutomaticRuns.words(runs) + " below" }
        let n = below.count { $0.row != nil }
        return n == 1 ? "1 more run below" : "\(n) more runs below"
    }
    static func more(_ rows: [AgentsRow]) -> String {
        let n = rows.count, finished = rows.allSatisfy { $0.tone == .done || $0.tone == .idle }
        return "\(n) more below" + (finished ? n == 1 ? ", finished" : n == 2 ? ", both finished" : ", all finished" : "")
    }
}

/// What a closed row says of its runs: a failed one and one that hangs are marked here, and nowhere that calls for you.
struct AgentsRunsMark: Equatable {
    var going = 0, failed = 0, stuck = 0
    init(_ runs: [AgentsRow]) {
        for r in runs { if r.isHanging { stuck += 1 } else if r.tone == .failed { failed += 1 } else if r.tone == .working { going += 1 } }
    }
    var words: [(text: String, isBad: Bool)] {
        [(going, "\(going) running", false), (failed, "\(failed) failed", true), (stuck, stuck == 1 ? "1 looks stuck" : "\(stuck) look stuck", true)].filter { $0.0 > 0 }.map { ($0.1, $0.2) }
    }
    var spoken: String { words.map(\.text).joined(separator: ", ") }
}

struct AgentsRunsLabel: View {
    let text: String, mark: AgentsRunsMark
    let isOpen: Bool, size: CGFloat
    var body: some View {
        HStack(spacing: 5) {
            Text(text).foregroundStyle(PageInk.line)
            PageChevron(isOpen: isOpen).foregroundStyle(PageInk.quiet)
            ForEach(mark.words, id: \.text) { w in
                HStack(spacing: 5) {
                    if w.isBad { DKMark(.failed, size: 11, symbol: w.text.hasSuffix("failed") ? nil : "clock.fill") }
                    Text(w.text).foregroundStyle(w.isBad ? PageInk.bad : PageInk.quiet)
                }.padding(.leading, 9)
            }
        }.font(.page(size)).lineLimit(1).fixedSize()
    }
}

/// "2 automatic runs" under a chat.
struct AgentsStartedRow: View {
    let row: AgentsRow
    let isOpen: Bool, isBig: Bool, lead: CGFloat
    let toggle: () -> Void
    var body: some View {
        let words = AutomaticRuns.words(row.runs.count), mark = AgentsRunsMark(row.runs)
        Button(action: toggle) {
            AgentsRunsLabel(text: words, mark: mark, isOpen: isOpen, size: 12).padding(.leading, lead)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: AgentsRow.kidHeight(isBig)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.bottom, AgentsRow.kidsEnd(isBig))
        .help("Chats it started, not you").accessibilityLabel(["\(row.name): \(words)", mark.spoken].filter { !$0.isEmpty }.joined(separator: ", ")).accessibilityValue(isOpen ? "Open" : "Closed")
    }
}

/// "28 automatic runs", the last row.
struct AgentsOthersRow: View {
    let runs: [AgentsRow]
    /// Those started by your chats that are not open now.
    let ofEnded: Int
    let isOpen: Bool, isBig: Bool, lead: CGFloat
    let toggle: () -> Void
    @State private var isOver = false
    var body: some View {
        let words = AutomaticRuns.words(runs.count), mark = AgentsRunsMark(runs)
        Button(action: toggle) {
            HStack(spacing: 0) {
                // No face: nobody of yours lives there.
                Image(systemName: "gearshape.2.fill").font(.system(size: isBig ? 13 : 12)).foregroundStyle(PageInk.quiet).frame(width: lead, alignment: .leading).accessibilityHidden(true)
                AgentsRunsLabel(text: words, mark: mark, isOpen: isOpen, size: isBig ? 13.5 : 12.5)
                Spacer(minLength: 0)
            }.frame(height: isBig ? 40 : 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { isOver = $0 }
        .background { PageRowField(isLit: false, isOver: isOver, hasRing: false).padding(.horizontal, -10) }
        .padding(.top, isBig ? 6 : 4)
        .help("Chats a program started today, not you" + (ofEnded == 0 ? "" : ofEnded == 1 ? ". A chat of yours that is not open now started one." : ". Chats of yours that are not open now started \(ofEnded)."))
        .accessibilityLabel([words, mark.spoken].filter { !$0.isEmpty }.joined(separator: ", ")).accessibilityValue(isOpen ? "Open" : "Closed")
    }
}

/// One run: a single line, smaller than a chat of yours.
struct AgentsRunRow: View {
    let row: AgentsRow
    let now: Double
    let columns: (name: CGFloat, doing: CGFloat, step: CGFloat, request: CGFloat, chat: CGFloat)
    let isBig: Bool, selected: Bool, focused: Bool, lead: CGFloat
    let pick: () -> Void, go: () -> Void
    @State private var isOver = false
    var body: some View {
        let t = AgentsTimeWords(row, now: now), isBad = row.tone == .failed || row.isHanging, inset = lead + 2
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                if row.isHanging { DKMark(.failed, size: 12, symbol: "clock.fill") } else { DKMark(row.tone, size: 12) }
                AgentsText(row.name, columns.name - inset - 30, page: 12, 500).foregroundStyle(PageInk.row)
            }.padding(.leading, inset).frame(width: columns.name, alignment: .leading)
            AgentsText(row.doing, columns.doing, page: 12).foregroundStyle(isBad ? PageInk.bad : PageInk.line).frame(width: columns.doing, alignment: .leading)
            Spacer(minLength: 0)
            time(t.step, columns.step); time(t.request, columns.request); time(t.chat, columns.chat)
        }
        .frame(height: AgentsLine.runHeight(isBig)).contentShape(Rectangle())
        .onTapGesture(count: 2) { go() }
        .simultaneousGesture(TapGesture().onEnded { pick() })
        .background { PageRowField(isLit: selected, isOver: isOver, hasRing: selected && focused).padding(.horizontal, -10) }
        .onHover { isOver = $0 }
        .help([row.name, row.place].joined(separator: "\n"))
        .accessibilityElement(children: .ignore).accessibilityLabel("Automatic run, " + t.spoken(row)).accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton).accessibilityAction { pick() }
    }
    private func time(_ text: String, _ width: CGFloat) -> some View { Text(text).font(.page(12)).foregroundStyle(PageInk.line).lineLimit(1).minimumScaleFactor(0.8).frame(width: width, alignment: .trailing) }
}

extension AgentsSnapshot {
    /// Every run since midnight, live or over, put under the chat that started it or at the end.
    @MainActor
    mutating func put(_ runs: AutomaticRuns, live: [String: AgentsRow], lanes: [String: DayLane], names: [String: String], now: Double) {
        func row(_ id: String) -> AgentsRow? {
            guard var row = live[id] ?? lanes[id].map({ AgentsRow(run: $0, now: now) }) else { return nil }
            row.isRun = true; row.canOpen = false
            let parent = row.parent.flatMap { names[$0] ?? lanes[$0]?.title }.flatMap { $0.isEmpty ? nil : $0 }
            row.place = [row.place, "started by \(parent ?? "a program")"].filter { !$0.isEmpty }.joined(separator: ", ")
            return row
        }
        let here = Dictionary(rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (chat, ids) in runs.under where here[chat] != nil { rows[here[chat]!].runs = ids.compactMap(row) }
        // A chat that is not open any more has no row to stand under.
        let left = runs.under.filter { here[$0.key] == nil }.flatMap(\.value)
        ofEnded = left.count
        automatic = (runs.others + left).compactMap(row).sorted(by: Self.runsBefore)
    }
    /// What goes on first, then the newest.
    static func runsBefore(_ a: AgentsRow, _ b: AgentsRow) -> Bool {
        if (a.tone == .working) != (b.tone == .working) { return a.tone == .working }
        return (-(a.times.ended ?? a.times.chat), a.id) < (-(b.times.ended ?? b.times.chat), b.id)
    }
}

extension AgentsRow {
    /// A run that is over, as the day's history has it.
    init(run lane: DayLane, now: Double) {
        let last = lane.requests.last, end = last?.end ?? last?.start, begun = lane.requests.first?.start ?? now
        var times = AgentTimes(SessionState(id: lane.id, cwd: "", now: begun))
        times.ended = end; times.step = end; times.request = nil; times.failed = last?.outcome == .failed
        let failed = last?.outcome == .failed, finished = last?.outcome == .finished
        self.init(id: lane.id, name: lane.title, place: lane.repository.map { RepoName.shown($0) } ?? "", tone: failed ? .failed : finished && now - (end ?? 0) < AgentGroups.readyFor ? .done : .idle,
                  doing: failed ? "Stopped by an error" : finished ? "Finished" : "Ended before it was done", times: times, lastRequest: last.flatMap { r in r.end.map { $0 - r.start } })
        parent = lane.parent
    }
}
