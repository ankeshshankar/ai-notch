import SwiftUI

/// The picture over the list: a piece of the street seen from near, a house for each agent in the list's order. Who works
/// is at its bench, who waits stands before its door with a lantern, one stopped by an error has a red one, finished
/// ones are dark with a parcel at the door. On the planks under each group stands its count, which is also its filter.
struct AgentsStreet {
    struct Head: Identifiable { var id: AgentsFilter, count: Int, x: CGFloat }
    var scene = BandScene.empty, size: BandSize, heads: [Head] = []

    /// Where the planks and the flat ground begin, in the window's points.
    static func quay(_ room: PageRoom, isEmpty: Bool) -> CGFloat { isEmpty ? (room.h * 0.76).rounded() : room.pick(418, 286) + room.extra }
    var quay: CGFloat { CGFloat(size.quay) + DK.bar }
    var ground: CGFloat { CGFloat(size.foot) + DK.bar }
    static func label(_ f: AgentsFilter) -> String { f.word.prefix(1).uppercased() + f.word.dropFirst() }

    @MainActor init(_ s: AgentsSnapshot, room: PageRoom, filter: AgentsFilter?, query: String) {
        // Without a list under it the picture has the whole window.
        let isEmpty = !s.source.hasData || s.isEmpty, quay = Self.quay(room, isEmpty: isEmpty)
        size = BandSize(width: Double(room.w), isBig: room.isBig, quay: Double(quay - DK.bar), foot: Double(quay + room.pick(40, 30) - DK.bar), window: Double(room.h))
        scene.isFog = !s.source.hasData && s.source.isSetUp
        guard s.source.hasData else { return }
        if s.rows.isEmpty { scene.host = Double(room.pad + room.pick(60, 42)); scene.isHostGlad = true; return }
        let groups = AgentsFilter.allCases.map { f in (f, s.rows.filter { $0.tone == f.tone }) }.filter { !$0.1.isEmpty || filter == $0.0 }
        let type: CGFloat = room.isBig ? 13 : 12, space: CGFloat = room.isBig ? 26 : 16
        let labels = groups.map { DKFit.width("\(Self.label($0.0)) \($0.1.count)", type, .semibold) + space }
        let pitch = Self.pitch(groups.map(\.1.count), labels: labels, room: room.w - 2 * room.pad, most: size.widest + size.gap)
        var x = Double(room.pad)
        for (i, (f, rows)) in groups.enumerated() {
            heads.append(Head(id: f, count: rows.count, x: CGFloat(x)))
            for (k, row) in rows.enumerated() {
                scene.houses.append(BandScene.House(id: row.id, mood: Self.mood(row), isFlat: Self.isFlat(row.place), work: row.work, kids: row.kids.filter { !$0.isBackground }.sorted { ($0.tone == .done ? 1 : 0) < ($1.tone == .done ? 1 : 0) }.prefix(3).map { Self.mood($0.tone) },
                                                    x: x + pitch * (Double(k) + 0.5) - size.gap / 2, width: max(18, pitch - size.gap),
                                                    isMatch: (filter == nil || filter == f) && (query.isEmpty || row.matches(query))))
            }
            x += max(pitch * Double(rows.count), Double(labels[i]))
        }
    }
    /// How far one house is from the next, so that all of them and each group's words fit beside each other.
    static func pitch(_ counts: [Int], labels: [CGFloat], room: CGFloat, most: Double) -> Double {
        func wide(_ p: Double) -> Double { zip(counts, labels).reduce(0) { $0 + max(p * Double($1.0), Double($1.1)) } }
        if wide(most) <= Double(room) { return most }
        var low = 20.0, high = most
        for _ in 0..<24 { let p = (low + high) / 2; if wide(p) <= Double(room) { low = p } else { high = p } }
        return low
    }
    static func mood(_ row: AgentsRow) -> BandScene.Mood { row.tone == .working && row.controls.isPaused ? .paused : mood(row.tone) }
    static func mood(_ tone: DKTone) -> BandScene.Mood { switch tone { case .waiting: .waiting; case .failed: .failed; case .working: .working; case .done: .done; case .idle: .idle } }
    /// Boards or brick, by the repository: the same every day.
    private static func isFlat(_ place: String) -> Bool { place.prefix { $0 != "," }.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) } % 2 != 0 }

    // MARK: Words

    static func count(_ n: Int) -> String { n < 10 ? ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine"][max(0, n)] : "\(n)" }
    /// The page in one line, while nothing asks for you.
    static func verdict(_ s: AgentsSnapshot) -> (title: String, line: String) {
        let failed = s.rows.filter { $0.tone == .failed }, waits = s.count(.waiting), works = s.count(.running)
        func agents(_ n: Int) -> String { count(n) + (n == 1 ? " agent" : " agents") }
        if !s.source.isSetUp { return ("Agents are not set up", s.source.reason ?? "") }
        guard s.source.hasData else { return (s.source == .reading ? "Reading your agents" : "Your agents are not known now", "") }
        if s.rows.isEmpty, !s.automatic.isEmpty { return ("None of your chats is open", "What programs started is in the list below.") }
        if s.rows.isEmpty { return ("No agents are open", "Chats from Claude Code, Cursor, Codex and others show here when they start.") }
        let others = works == 0 ? "" : " \(count(works)) \(works == 1 ? "works" : "work") on."
        if waits > 0 { return (agents(waits) + (waits == 1 ? " waits for you" : " wait for you"), "") }
        if !failed.isEmpty { return (agents(failed.count) + (failed.count == 1 ? " was" : " were") + " stopped by an error", failed.prefix(2).map(\.name).joined(separator: ", ") + (failed.count > 2 ? " and \(failed.count - 2) more" : "") + "." + others) }
        if works > 0 { return (agents(works) + (works == 1 ? " is" : " are") + " working", "Nobody needs you.") }
        return (s.rows.count == 1 ? "Your agent is at rest" : "All \(s.rows.count) agents are at rest", "Nobody needs you.")
    }
    /// For VoiceOver: the whole picture in one sentence.
    static func spoken(_ s: AgentsSnapshot) -> String {
        guard s.source.hasData else { return "A street in fog: your agents are not read now" }
        guard !s.rows.isEmpty else { return "An empty street: no agents are open" }
        return "A street with a house for each agent: " + AgentsFilter.allCases.filter { s.count($0) > 0 }.map { "\(s.count($0)) \($0.word)" }.joined(separator: ", ")
    }
}

/// A group's count on the planks. A click shows only these, a second one all.
struct AgentsHeadChip: View {
    let head: AgentsStreet.Head
    let on: Bool, isBig: Bool
    let action: () -> Void
    @State private var over = false
    var body: some View {
        // On dark wood, by day too.
        let hot = head.id == .waiting ? Color(red: 1, green: 0.796, blue: 0.51) : head.id == .failed ? Color(red: 1, green: 0.68, blue: 0.66) : .white
        Button(action: action) {
            HStack(spacing: 5) {
                Text(AgentsStreet.label(head.id)).font(.page(isBig ? 13 : 12, 600)).foregroundStyle(hot)
                Text("\(head.count)").font(.page(isBig ? 13 : 12, 500)).foregroundStyle(Color(red: 0.85, green: 0.82, blue: 0.79))
            }
            .fixedSize().padding(.horizontal, 8).frame(height: isBig ? 24 : 20)
            .background(.white.opacity(on ? 0.2 : over ? 0.12 : 0), in: .rect(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.padding(.leading, -8)
        .help(on ? "Show all agents" : "Show only these")
        .accessibilityLabel("\(head.count) \(head.id.word)").accessibilityAddTraits(on ? .isSelected : [])
    }
}
