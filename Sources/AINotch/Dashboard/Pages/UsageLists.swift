import DashCore
import NotchCore
import SwiftUI

// The three lists of the Usage page: today by chat, by repository, and by tool with its models. Each shows as many whole rows as
// fit, and the others behind a row that says how many they are and opens. Nothing is left out without a word.

/// A row of a list.
struct UsageListRow: Equatable, Identifiable {
    /// A row, a part of the row over it, and the row that opens or closes the rest.
    enum Kind { case row, part, more }
    var id: String
    var name: String
    /// Nil: not known, and `missing` says why; a row that closes has none.
    var amount: Double?
    var kind = Kind.row
    var missing = ""
    /// Quiet words after the name: "4 copies".
    var note = ""
    var isQuiet = false
    /// A tool over its models: it is a heading as much as a row.
    var isHead = false
    /// What a press opens or closes, and whether it is open. Nil: nothing.
    var turns: String?
    var isOpen = false
    var help = ""
    /// What is read aloud instead of the name, where the name alone does not say whose it is: "3 more models in Codex".
    var spoken: String?
}

enum UsageLists {
    /// What a list has for its rows, and how high they are.
    struct Room: Equatable {
        var height: CGFloat, row: CGFloat, part: CGFloat
        var rows: Int { max(Int((height + 0.5) / row), 2) }
        /// Under the heading of a list that begins at `top`.
        init(_ room: PageRoom, top: CGFloat) {
            row = room.pick(26, 22); part = room.pick(22, 18)
            height = room.lists(top: top) - room.pick(19, 10) - 10 - room.pick(29, 21)
        }
        init(height: CGFloat, row: CGFloat, part: CGFloat) { self.height = height; self.row = row; self.part = part }
    }

    static let runs = "runs", chats = "chats", repositories = "repositories"
    static func copies(_ id: String) -> String { "copies\n" + id }
    /// A repository that was shut by hand, for as long as it would stand open by itself.
    static func shut(_ id: String) -> String { "shut\n" + id }
    static func allCopies(_ id: String) -> String { "all copies\n" + id }
    static func models(_ tool: String) -> String { "models\n" + tool }

    /// What is turned after a press on `id`. A repository that was pressed stays as the person left it, whatever the room or the
    /// rows are then: opening one forgets that it was shut, and the other way round.
    static func press(_ id: String, _ turned: Set<String>) -> Set<String> {
        var out = turned
        if out.remove(id) != nil { return out }
        out.insert(id)
        for (one, other) in [(copies(""), shut("")), (shut(""), copies(""))] where id.hasPrefix(one) { out.remove(other + id.dropFirst(one.count)) }
        return out
    }
    /// What stays turned when another tool is shown: the repositories are the same ones then.
    static func stays(_ turned: Set<String>) -> Set<String> { turned.filter { $0.hasPrefix(copies("")) || $0.hasPrefix(shut("")) || $0.hasPrefix(allCopies("")) } }

    /// The rows that fit, and the others as one; or all of them, and the row that closes them.
    private static func cut(_ all: [UsageListRow], to count: Int, _ id: String, _ turned: Set<String>, isSearch: Bool, help: String) -> [UsageListRow] {
        guard all.count > count, !isSearch else { return all }
        if turned.contains(id) { return all + [UsageListRow(id: "fewer\n" + id, name: "Show fewer", kind: .more, turns: id, isOpen: true)] }
        let rest = all.dropFirst(count - 1)
        return all.prefix(count - 1) + [UsageListRow(id: "more\n" + id, name: "\(rest.count) more", amount: rest.reduce(0) { $0 + ($1.amount ?? 0) }, kind: .more, turns: id, help: help)]
    }

    // MARK: Chats

    /// The user's own chats, largest first, and the automatic runs as one row in their midst; what no chat is known for comes last.
    static func chats(_ s: UsagePageState, _ room: Room, turned: Set<String>) -> [UsageListRow] {
        var all = s.chats.filter { !$0.rest }.map { UsageListRow(id: $0.id, name: $0.name, amount: $0.amount, help: $0.help) }
        let isSearch = !s.query.isEmpty, isOpen = isSearch || turned.contains(runs)
        if !s.runs.isEmpty {
            let sum = s.runs.reduce(0) { $0 + ($1.amount ?? 0) }
            all.insert(UsageListRow(id: runs, name: AutomaticRuns.words(s.runs.count), amount: sum, isQuiet: true, turns: isSearch ? nil : runs, isOpen: isOpen, help: "Chats that other chats and scripts started by themselves. They are in every total of this page."),
                       at: all.firstIndex { ($0.amount ?? 0) < sum } ?? all.count)
        }
        all += s.chats.filter(\.rest).map { UsageListRow(id: $0.id, name: $0.name, amount: $0.amount, isQuiet: true, help: $0.help) }
        var out = cut(all, to: room.rows, chats, turned, isSearch: isSearch, help: "Show every chat of today")
        if isOpen, let k = out.firstIndex(where: { $0.id == runs }) { out.insert(contentsOf: s.runs.map { UsageListRow(id: $0.id, name: $0.name, amount: $0.amount, kind: .part, help: $0.help) }, at: k + 1) }
        return out
    }

    // MARK: Tokens

    static func kinds(_ s: UsagePageState) -> [UsageListRow] { s.kinds.map { UsageListRow(id: "k\n" + $0.id, name: $0.name, amount: $0.amount, help: $0.help) } }
    /// They stand under the chats while the chats leave them all the room they need.
    static func hasKinds(_ s: UsagePageState, _ room: Room, chats: [UsageListRow]) -> Bool {
        let used = chats.reduce(CGFloat(0)) { $0 + ($1.kind == .row ? room.row : room.part) }
        return !s.kinds.isEmpty && used + 50 + CGFloat(s.kinds.count) * room.row <= room.height
    }

    // MARK: Repositories

    /// More copies than this are one row until they are asked for.
    static let mostCopies = 6
    /// One copy that is all of it says nothing new.
    static func hasParts(_ r: UsageRepositories.Repository) -> Bool { r.copies.count > 1 || r.copies.first.map { $0.name != "Main copy" } ?? false }

    /// Largest first, closed. Where there is room for all of them and more, the first ones stand open.
    static func repositories(_ s: UsagePageState, _ room: Room, turned: Set<String>) -> [UsageListRow] {
        let all = s.repositories.rows, isSearch = !s.query.isEmpty
        var free = room.height - CGFloat(all.count) * room.row, open: Set<String> = []
        for r in all where hasParts(r) {
            let more = CGFloat(min(r.copies.count, mostCopies + 1)) * room.part
            guard more <= free + 0.5 else { break }
            free -= more; open.insert(r.id)
        }
        let heads = all.map { r in
            let many = hasParts(r)
            let isOpen = many && (isSearch || turned.contains(copies(r.id)) || open.contains(r.id) && !turned.contains(shut(r.id)))
            return UsageListRow(id: "r\n" + r.id, name: r.name, amount: r.amount, note: many ? "\(r.copies.count) cop\(r.copies.count == 1 ? "y" : "ies")" : "", turns: many && !isSearch ? isOpen ? shut(r.id) : copies(r.id) : nil,
                                isOpen: isOpen, help: many ? "Its main folder and its worktrees" : r.copies.first?.help ?? "")
        }
        return cut(heads, to: room.rows, repositories, turned, isSearch: isSearch, help: "Show every repository").flatMap { head -> [UsageListRow] in
            guard head.isOpen, head.kind == .row, let r = all.first(where: { "r\n" + $0.id == head.id }) else { return [head] }
            // Two repositories may both have a copy of the same name.
            let parts = r.copies.map { UsageListRow(id: head.id + "\n" + $0.id, name: $0.name, amount: $0.amount, kind: .part, help: $0.help) }
            guard parts.count > mostCopies + 1, !isSearch else { return [head] + parts }
            return [head] + under(parts, mostCopies, allCopies(r.id), turned, of: "copies of \(r.name)", more: { "\($0) more copies" })
        }
    }
    /// The first parts of a row, and the others as one that opens.
    private static func under(_ parts: [UsageListRow], _ shown: Int, _ id: String, _ turned: Set<String>, of whose: String, more: (Int) -> String) -> [UsageListRow] {
        guard parts.count > shown else { return parts }
        if turned.contains(id) { return parts + [UsageListRow(id: "fewer\n" + id, name: "Show fewer", kind: .more, turns: id, isOpen: true, spoken: "Show fewer \(whose)")] }
        let rest = parts.dropFirst(shown)
        return parts.prefix(shown) + [UsageListRow(id: "more\n" + id, name: more(rest.count), amount: rest.reduce(0) { $0 + ($1.amount ?? 0) }, kind: .more, turns: id, help: "Show all \(whose)", spoken: "\(rest.count) more \(whose)")]
    }

    // MARK: Tools and their models

    /// How many models each tool shows when nothing is opened by hand. They take turns, the largest tool first, until the room is
    /// used: so a large tool does not push the others' models out of sight. With none shown, the tool's own row says how many.
    static func fit(_ counts: [Int], _ room: Room) -> [Int] {
        // One hidden model would take as much room as the row that says so.
        func whole(_ k: Int, _ n: Int) -> Int { n - k <= 1 ? n : k }
        func height(_ shown: [Int]) -> CGFloat { zip(shown, counts).reduce(0) { $0 + room.row + room.part * CGFloat($1.0 + ($1.0 > 0 && $1.0 < $1.1 ? 1 : 0)) } }
        var shown = counts.map { _ in 0 }, isMoving = true
        while isMoving {
            isMoving = false
            for k in counts.indices where shown[k] < counts[k] {
                var next = shown
                next[k] = whole(shown[k] + 1, counts[k])
                if height(next) <= room.height + 0.5 { shown = next; isMoving = true }
            }
        }
        return shown
    }

    static func tools(_ s: UsagePageState, _ room: Room, turned: Set<String>) -> [UsageListRow] {
        let isSearch = !s.query.isEmpty
        func matches(_ name: String) -> Bool { name.localizedCaseInsensitiveContains(s.query) }
        let all: [(tool: UsagePageState.Row, models: [UsagePageState.Row])] = s.tools.compactMap { t in
            guard isSearch, !matches(t.name) else { return (t, t.parts) }
            let found = t.parts.filter { matches($0.name) }
            return found.isEmpty ? nil : (t, found)
        }
        let shown = isSearch ? all.map(\.models.count) : fit(all.map(\.models.count), room)
        return zip(all, shown).flatMap { one, k -> [UsageListRow] in
            var head = UsageListRow(id: "t\n" + one.tool.id, name: one.tool.name, amount: one.tool.amount, missing: one.tool.missing, note: one.tool.note, isQuiet: one.models.isEmpty && one.tool.amount != nil, isHead: !one.models.isEmpty, help: one.tool.help)
            let parts = one.models.map { UsageListRow(id: "m\n" + $0.id, name: $0.name, amount: $0.amount, kind: .part, missing: $0.missing, note: $0.note, help: $0.help) }, id = models(one.tool.id)
            guard k == 0, !parts.isEmpty else { return [head] + under(parts, k, id, turned, of: "models in \(one.tool.name)", more: { "\($0) more" }) }
            head.note = "\(parts.count) model\(parts.count == 1 ? "" : "s")" + (head.note.isEmpty ? "" : ", " + head.note); head.turns = id; head.isOpen = turned.contains(id)
            return [head] + (head.isOpen ? parts : [])
        }
    }
}

/// A list: its heading, and rows with a bar between the name and the sum, each as long as the row is large.
struct UsageList: View {
    let title: String
    var note = ""
    /// What stands over it in the pointer's help.
    var about = ""
    var total: String?
    /// In words, when there are no rows.
    var nothing = ""
    let rows: [UsageListRow]
    let measure: UsageMeasure
    /// What all of it comes to, for a row's share in words.
    let sum: Double
    let width: CGFloat
    let isBig: Bool
    /// The colour a chat has in today's house.
    var dots: [String: Color]?
    /// The row that is pointed at in the picture or reached with the keys.
    var lit: String?
    let turn: (String) -> Void
    var hover: (String?) -> Void = { _ in }

    var body: some View {
        let big = isBig, size: CGFloat = big ? 13.5 : 12.5, small: CGFloat = big ? 12.5 : 11.5, indent: CGFloat = big ? 15 : 12, dot: CGFloat = dots == nil ? 0 : Columns.dot
        let most = max(rows.filter { $0.kind != .more }.compactMap(\.amount).max() ?? 0, 0.0001), c = Columns(rows, width: width, isBig: big, hasDots: dots != nil, measure: measure), names = c.names, values = c.values
        return VStack(alignment: .leading, spacing: 0) {
            PageHeading(title: title, note: note, total: total, isBig: big).help(about)
            if rows.isEmpty, !nothing.isEmpty { Text(nothing).font(.page(small)).foregroundStyle(PageInk.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }
            LazyVStack(spacing: 0) {
                ForEach(rows) { r in
                    row(r, size: r.kind == .row ? size : small, names: names, values: values, most: most, indent: r.kind == .row || dots != nil && r.kind == .more && !isInside(r) ? 0 : indent, dot: dot)
                        .compositingGroup().transition(.opacity)
                }
            }
        }
    }
    /// The names of all rows begin at one edge and the sums end at another; the bars take what is between them.
    struct Columns {
        static let dot: CGFloat = 18
        let names: CGFloat, values: CGFloat
        init(_ rows: [UsageListRow], width: CGFloat, isBig big: Bool, hasDots: Bool, measure: UsageMeasure) {
            names = min(max(big ? 132 : 104, (rows.map { UsageList.need($0, big) }.max() ?? 0) + (hasDots ? Self.dot : 0) + 6), width * 0.62)
            values = max(big ? 40 : 34, (rows.map { r in r.amount.map { DKFit.width(measure.words($0), r.kind == .row ? (big ? 13.5 : 12.5) : big ? 12.5 : 11.5, .semibold) } ?? 0 }.max() ?? 0) + 2)
        }
    }
    /// A row that opens the rest of a tool or of a repository stands under it, not in the list's own edge.
    private func isInside(_ r: UsageListRow) -> Bool { r.kind == .more && r.turns != UsageLists.chats && r.turns != UsageLists.repositories }
    /// How wide a row's name is, with what stands before and after it.
    static func need(_ r: UsageListRow, _ big: Bool, note: String? = nil) -> CGFloat {
        let size: CGFloat = r.kind == .row ? (big ? 13.5 : 12.5) : big ? 12.5 : 11.5, note = note ?? r.note
        return DKFit.width(r.name, size, r.isHead ? .semibold : .regular) + (note.isEmpty ? 0 : DKFit.width(note, big ? 11.5 : 11, .regular) + 8) + (r.turns == nil ? 0 : 16) + (r.kind == .row ? 0 : big ? 15 : 12)
    }
    /// What stands after a name: "22 copies", "22" or nothing, so that the name stays whole for as long as it can. The help has all of it.
    static func note(_ r: UsageListRow, _ big: Bool, within room: CGFloat) -> String {
        // Of two notes the second is the one that no other row says.
        let last = r.note.split(separator: ", ").last.map(String.init)
        let number = r.note.split(separator: " ").first.map(String.init).flatMap { Int($0) == nil ? nil : $0 }
        return [r.note, last, number].compactMap { $0 }.first { need(r, big, note: $0) <= room } ?? ""
    }

    @ViewBuilder private func row(_ r: UsageListRow, size: CGFloat, names: CGFloat, values: CGFloat, most: Double, indent edge: CGFloat, dot: CGFloat) -> some View {
        let big = isBig, indent = r.kind == .more && !isInside(r) ? 0 : edge, isOn = lit == r.id, note = Self.note(r, big, within: names - dot)
        let ink = r.kind == .more ? PageInk.label : r.isQuiet || r.kind == .part ? PageInk.child : r.isHead ? PageInk.strong : PageInk.row
        let line = HStack(spacing: 9) {
            HStack(spacing: 0) {
                if dot > 0 {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(dots?[r.id] ?? UsageFloor(id: "", name: "", amount: 0).color).frame(width: 9, height: 9).opacity(r.kind == .row ? 1 : 0).padding(.trailing, 9)
                }
                ProductionName(r.name).font(.page(size, r.isHead ? 600 : r.kind == .more ? 550 : 400)).foregroundStyle(ink)
                if !note.isEmpty { Text(note).font(.page(big ? 11.5 : 11)).foregroundStyle(PageInk.quiet).lineLimit(1).fixedSize().padding(.leading, 8) }
                if r.turns != nil { PageChevron(isOpen: r.isOpen, size: 8).foregroundStyle(r.kind == .more ? PageInk.label : PageInk.quiet).padding(.leading, 6) }
                Spacer(minLength: 0)
            }
            .padding(.leading, indent).frame(width: names, alignment: .leading)
            if let amount = r.amount {
                if r.kind == .more { Spacer(minLength: 0) }
                else { UsageShare(share: amount / most, height: r.kind == .row ? 6 : 4, color: r.kind == .row && !r.isQuiet ? PageInk.bar : PageInk.copy) }
                Text(measure.words(amount)).font(.page(size, r.kind == .row ? 550 : 400)).foregroundStyle(r.kind == .row && !r.isQuiet ? PageInk.strong : PageInk.child).fixedSize().frame(width: values, alignment: .trailing)
            } else {
                Spacer(minLength: 0)
                if r.kind != .more { Text(r.missing).font(.page(big ? 12.5 : 11.5)).foregroundStyle(PageInk.quiet).lineLimit(1).fixedSize() }
            }
        }
        .frame(height: r.kind == .row ? (big ? 26 : 22) : big ? 22 : 18).contentShape(Rectangle())
        Group {
            if let id = r.turns { Button { turn(id) } label: { line }.buttonStyle(PageRowStyle(isOver: isOn, out: 10)) } else { line.pageRow(PageRowField(isOver: isOn), out: 10) }
        }
        .onHover { hover($0 ? r.id : nil) }.help(note == r.note ? r.help : [r.name + ", " + r.note, r.help].filter { !$0.isEmpty }.joined(separator: "\n"))
        .accessibilityElement(children: .ignore).accessibilityLabel(Self.aloud(r)).accessibilityValue(spoken(r)).accessibilityHint(r.help)
        .accessibilityAddTraits(r.turns == nil ? [] : .isButton).accessibilityAction { if let id = r.turns { turn(id) } }
    }
    private static func aloud(_ r: UsageListRow) -> String { let name = r.spoken ?? r.name; return r.note.isEmpty ? name : name + ", " + r.note }
    private func spoken(_ r: UsageListRow) -> String {
        guard let amount = r.amount else { return r.missing }
        return measure.sum(amount) + (sum > 0 ? ", " + ProductionState.percent(amount / sum) : "") + (r.turns != nil && r.kind == .row ? r.isOpen ? ", open" : ", closed" : "")
    }
}
