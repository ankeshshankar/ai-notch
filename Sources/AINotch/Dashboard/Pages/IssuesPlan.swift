import DashCore
import Foundation

// Where everything on the Issues page is, and which letter each issue has. All plain values: no drawing and no reading.
// Places are points from the page's upper left corner, which is `DK.bar` under the window's.

struct IssuesPlan: Equatable {
    let width: Double, height: Double
    let isBig: Bool
    /// The counter's top: the letters stand on it. Under it the headings, then the ground with the lists.
    let counter: Double

    init(width: Double, height: Double) {
        self.width = max(width, 1)
        self.height = max(height, 1)
        isBig = width >= DashShellSize.big
        // More height goes to the sky first, then to the lists; a low window takes some of it back.
        let window = height + DK.bar, usual = isBig ? 900.0 : 620
        let extra = window > usual ? min(80, window - usual) : isBig ? -min(60, (usual - window) * 0.4) : 0
        counter = (isBig ? 432 : 300) + extra - DK.bar
    }
    private func pick(_ big: Double, _ small: Double) -> Double { isBig ? big : small }

    var pad: Double { pick(44, 22) }
    var gap: Double { pick(36, 18) }
    var strip: Double { pick(40, 30) }
    var ground: Double { counter + strip }
    var lists: Double { ground + pick(14, 10) }
    var footer: Double { height - pick(30, 22) }
    /// A letter's own room, its size and how far the chosen one stands above the others.
    var slot: Double { pick(52, 34.5) }
    var size: Double { pick(1.85, 1.18) }
    var lift: Double { pick(10, 7) }

    /// The four parts of the counter, each over its list. Very wide windows give the rest to the last one.
    private var part: Double { min((width - 2 * pad - 3 * gap) / 4, 1.25 * pick(311, 311)) }
    func left(_ column: Int) -> Double { pad + Double(column) * (part + gap) }
    func wide(_ column: Int) -> Double { column == 3 ? width - pad - left(3) : part }

    // The house over "In progress", with a window for each issue.
    var windows: Double { pick(106, 70) }
    var eaves: Double { counter - windows - pick(20, 13) }
    var roof: Double { pick(18, 12) }
    var houseLeft: Double { left(1) }
    var houseWide: Double { min(6 * slot, part + 1) }

    // The issue in the light.
    var verdictTop: Double { pick(12, 0) }
    var verdictWide: Double { pick(min(width * 0.56, 820), width * 0.62) }
    /// How many lines its title may take: the words end above the house.
    func titleLines(hasAgentLine: Bool) -> Int {
        let line = pick(34, 26), rest = pick(19 + 24 + 16 + 34, 17 + 19 + 10 + 32) + (hasAgentLine ? pick(20, 17) : 0)
        return eaves - roof - 8 - verdictTop - rest >= 2 * line ? 2 : 1
    }

    /// Where the letters of a part stand: closer together when there are many, and at last a number for the rest.
    struct Row: Equatable { var slot: Double, shown: Int, more: Int }
    func row(_ count: Int, _ column: Int) -> Row {
        let full = max(1, Int((wide(column) + 1) / slot)), room = Double(column == 1 ? min(6, full) : full) * slot
        if Double(count) * slot <= room + 0.5 { return Row(slot: slot, shown: count, more: 0) }
        let least = slot / 2, most = Int((room + 0.5) / least)
        if count <= most { return Row(slot: room / Double(count), shown: count, more: 0) }
        // The number takes the room of the last two.
        return Row(slot: least, shown: most - 2, more: count - most + 2)
    }
}

/// The chat whose agent is on an issue.
struct IssueChat: Equatable {
    var id: String
    var name: String?
    var doing: IssueAgent.Doing
    var since: Double
    /// Which of the crew it is; only made-up chats say so.
    var seat: Int?
}

/// The four parts, in the order of an issue's way.
enum IssuesPart: Int, CaseIterable, Identifiable {
    case next, progress, review, done
    var id: Int { rawValue }
    var title: String { switch self { case .next: "Up next"; case .progress: "In progress"; case .review: "In review"; case .done: "Done today" } }
}

/// One issue as a letter on the counter.
struct IssuesLetter: Equatable, Identifiable {
    enum Shape: Hashable { case closed, open, sealed(set: Int, ask: Int), checked, old }
    var id: String
    var part: IssuesPart
    var shape: Shape
    /// Its middle, and the room it has.
    var x: Double, slot: Double
    /// Its place in the row and how many stand there: when this changes it slides, when the window does it does not.
    var spot: [Int]
    /// A letter is never put down quite straight.
    var tilt: Double
    /// The agent on it: its window is lit.
    var doing: IssueAgent.Doing?
    var card: Card

    /// What the pointer reads, and VoiceOver.
    struct Card: Equatable { var title: String, place: String, note: String, tone: DKTone? }
}

extension IssuesData.Row {
    /// "2 of 3 approved" as numbers.
    var approvals: (set: Int, ask: Int)? {
        let words = note.split(separator: " ")
        guard let i = words.firstIndex(where: { $0.hasPrefix("approved") }), i >= 3, words[i - 2] == "of", let set = Int(words[i - 3]), let ask = Int(words[i - 1]) else { return nil }
        return (set, ask)
    }
    var doing: IssueAgent.Doing? { tone == .waiting ? .waiting : tone == .working ? .working : nil }
    /// "due 8 Jan" or "overdue", when the place ends with it.
    var due: String? {
        guard let last = place.components(separatedBy: ", ").last, last == "overdue" || last.hasPrefix("due ") else { return nil }
        return last
    }
    private static func upper(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// The one note of a row in its list: what matters most about it.
    func short(_ part: IssuesPart) -> (text: String, isAmber: Bool)? {
        switch part {
        case .done: return nil
        case .next:
            if tone == .waiting { return ("Waits for you", true) }
            return note == "No due date" ? nil : (agentWords ?? note, false)
        case .progress, .review:
            if tone == .waiting { return ("Waits for you", true) }
            return (agentWords ?? (old ? "No change" : note), false)
        }
    }
    /// What can stand after it where there is room.
    func second(_ part: IssuesPart) -> String? {
        guard part == .progress || part == .review, let due, short(part)?.text != Self.upper(due) else { return nil }
        return Self.upper(due)
    }
    /// "Agent on it, 24 min"; "2 agents on it, 24 min".
    private var agentWords: String? {
        guard tone == .working else { return nil }
        if note.hasPrefix("Agent running") { return "Agent on it" + note.dropFirst("Agent running".count) }
        return note.replacingOccurrences(of: " agents running", with: " agents on it")
    }
    /// Its right edge: how old it is, nothing while someone is at it, the hour once it is done.
    func when(_ part: IssuesPart) -> String {
        if part == .done, note.hasPrefix("Done at ") { return String(note.dropFirst("Done at ".count)) }
        return age == "Now" ? "" : age
    }
    /// "SRV-18, Backend, Urgent, due Fri", and "done 12:20 PM".
    func facts(_ part: IssuesPart) -> String {
        var words = place.components(separatedBy: ", ")
        let due = self.due
        if due != nil { words.removeLast() }
        if priority != 0 { words.append(["", "Urgent", "High", "Medium", "Low"][min(max(priority, 0), 4)]) }
        if let limit = due ?? (part == .next && (note.hasPrefix("Due ") || note == "Overdue") ? note.prefix(1).lowercased() + note.dropFirst() : nil) { words.append(limit) }
        if part == .done { words.append(note.hasPrefix("Done at ") ? "done " + note.dropFirst("Done at ".count) : note) }
        return words.joined(separator: ", ")
    }
    func shape(_ part: IssuesPart) -> IssuesLetter.Shape {
        switch part {
        case .next: .closed
        case .progress: old && doing == nil ? .old : .open
        case .review: approvals.map { .sealed(set: $0.set, ask: $0.ask) } ?? .sealed(set: 0, ask: 0)
        case .done: .checked
        }
    }
    var tilt: Double {
        let bytes = Array(id.utf8), n = bytes.isEmpty ? 0 : Int(bytes[min(5, bytes.count - 1)])
        return Double((n * 7) % 5 - 2) * 0.012
    }
}

extension IssuesData {
    func rows(_ part: IssuesPart) -> [Row] { switch part { case .next: upNext; case .progress: inProgress; case .review: inReview; case .done: doneToday } }
    func find(_ id: String?) -> (row: Row, part: IssuesPart)? {
        guard let id else { return nil }
        for part in IssuesPart.allCases { if let row = rows(part).first(where: { $0.id == id }) { return (row, part) } }
        return nil
    }
    /// The letters that stand on the counter, from left to right.
    func letters(_ plan: IssuesPlan) -> [IssuesLetter] {
        IssuesPart.allCases.flatMap { part -> [IssuesLetter] in
            let rows = rows(part), place = plan.row(rows.count, part.rawValue), left = plan.left(part.rawValue)
            return rows.prefix(place.shown).enumerated().map { i, row in
                IssuesLetter(id: row.id, part: part, shape: row.shape(part), x: left + place.slot * (Double(i) + 0.5), slot: place.slot, spot: [part.rawValue, i, rows.count], tilt: row.tilt, doing: part == .progress ? row.doing : nil,
                             card: .init(title: row.title, place: row.place, note: row.note, tone: row.tone))
            }
        }
    }
}
