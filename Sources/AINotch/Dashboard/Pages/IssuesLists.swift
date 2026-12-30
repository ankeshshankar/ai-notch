import DashCore
import SwiftUI

// Under the counter: its headings, the four lists on the ground, and the line at the foot.

/// The page's inks, by night and by day.
enum IssuesInk {
    private static func pair(_ dark: Int, _ light: Int, _ darkMore: Int? = nil, _ lightMore: Int? = nil) -> Color {
        Color(nsColor: DK.dynamic(light: DK.hex(light), dark: DK.hex(dark), lightContrast: lightMore.map(DK.hex), darkContrast: darkMore.map(DK.hex)))
    }
    static let head = pair(0xffffff, 0x14171a, 0xffffff, 0x000000), line = pair(0xb3b9be, 0x454d54, 0xe2e5e8, 0x1d2226), over = pair(0xaab0b5, 0x454d54, 0xdde1e4, 0x1d2226), agent = pair(0xd5d8db, 0x24292d, 0xffffff, 0x000000)
    static let title = pair(0xe6e3dd, 0x1f2327, 0xffffff, 0x000000), done = pair(0xb3b8bd, 0x4a5157, 0xdde1e4, 0x1d2226)
    static let age = pair(0x8b9299, 0x5a6067, 0xcdd2d6, 0x2f363b), second = pair(0x9097a0, 0x5a6067, 0xcdd2d6, 0x2f363b), dot = pair(0x666d74, 0x8a9097, 0xaab0b5, 0x5a6067), foot = pair(0x7d848b, 0x5a6067, 0xcdd2d6, 0x2f363b)
    /// On the dark wood of the counter, by day too.
    static let count = pair(0xb3aca2, 0xe6dccd, 0xffffff, 0xffffff), wood = pair(0xc9c0b4, 0xe6dccd, 0xffffff, 0xffffff)
}

/// The quiet ground the lists lie on, with a thin edge that takes the light of the night above it.
struct IssuesGround: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let isDay = scheme == .light
        ZStack(alignment: .top) {
            PageGround.color(isDay: isDay, isStrong: contrast == .increased)
            LinearGradient(colors: [.black.opacity(isDay ? 0.06 : 0.28), .clear], startPoint: .top, endPoint: .bottom).frame(height: 5)
            DashLight.color(isDay ? SIMD3(0.95, 0.92, 0.88) : SIMD3(0.0165, 0.0165, 0.0170)).frame(height: contrast == .increased ? 2 : 1.5)
        }
    }
}

/// Urgent to low, as Linear draws it: four small bars.
struct IssuesBars: View {
    let priority: Int
    private static let on = Color(nsColor: DK.dynamic(light: DK.hex(0x3a4046), dark: DK.hex(0xc9ced2), lightContrast: .black, darkContrast: .white)), off = Color(nsColor: DK.inkNS(light: 0.20, dark: 0.17))
    var body: some View {
        // 1 urgent, 2 high, 3 medium, 4 low, 0 none.
        let lit = priority == 0 ? 0 : 5 - min(max(priority, 1), 4)
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(0..<4, id: \.self) { i in RoundedRectangle(cornerRadius: 1).fill(i < lit ? Self.on : Self.off).frame(width: 2.5, height: [3, 5, 7.5, 10][i]) }
        }
        .frame(height: 10, alignment: .bottom).accessibilityHidden(true)
    }
}

/// One issue in its list. A click opens it in Linear.
private struct IssuesRow: View, Equatable {
    let row: IssuesData.Row, part: IssuesPart
    let isBig: Bool
    /// The lamp is on its letter; the pointer is on its letter or on it.
    let isLit: Bool, isOver: Bool
    let touch: IssuesTouch
    nonisolated static func == (a: IssuesRow, b: IssuesRow) -> Bool { a.row == b.row && a.part == b.part && a.isBig == b.isBig && a.isLit == b.isLit && a.isOver == b.isOver && a.touch === b.touch }
    @FocusState private var focused: Bool

    static func height(_ isBig: Bool) -> CGFloat { isBig ? 52 : 39 }

    var body: some View {
        Button { if let url = row.url { touch.open(url) } } label: { words }
            .buttonStyle(PageRowStyle(isLit: isLit, isOver: isOver && row.url != nil, watches: false, hasRing: focused))
            .focused($focused).focusEffectDisabled()
            .disabled(row.url == nil)
            .onHover { inside in if inside { if touch.over != row.id { touch.over = row.id } } else if touch.over == row.id { touch.over = nil } }
            .help(row.help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.spoken).accessibilityAddTraits(.isButton).accessibilityHint("Opens it in Linear")
            .accessibilityAction { if let url = row.url { touch.open(url) } }
            .id(row.id)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: isBig ? 1 : 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                DKWords(row.title).font(StudioFont.system(isBig ? 13.5 : 12.5, isLit ? 600 : 500)).foregroundStyle(isLit ? IssuesInk.head : part == .done ? IssuesInk.done : IssuesInk.title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                let when = row.when(part)
                if !when.isEmpty { Text(when).font(StudioFont.system(isBig ? 12 : 11, row.old ? 600 : 400).monospacedDigit()).foregroundStyle(row.old ? IssuesInk.second : IssuesInk.age).fixedSize() }
            }
            .frame(height: isBig ? 19 : 17)
            HStack(spacing: 6) {
                IssuesBars(priority: row.priority)
                ViewThatFits(in: .horizontal) {
                    if let second = row.second(part) { line(row.short(part)?.text, second) }
                    line(row.short(part)?.text, nil)
                    // Too narrow: what follows the comma goes first, then single words. Hover and VoiceOver have all of it.
                    DKFirstFit(lines: row.short(part).map { ($0.text.contains(", ") ? [$0.text.components(separatedBy: ", ")[0]] : []) + DKFit.shorter($0.text) } ?? []) { line($0, nil) } last: { line(nil, nil) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right").font(.system(size: isBig ? 10 : 9, weight: .semibold)).foregroundStyle(IssuesInk.second).opacity(isOver && row.url != nil ? 1 : 0)
            }
            .frame(height: isBig ? 17 : 15)
        }
        .padding(.horizontal, 10)
        .frame(height: Self.height(isBig))
        .contentShape(Rectangle())
    }
    private func line(_ note: String?, _ more: String?) -> some View {
        let dot = Text("  \u{00B7} ").foregroundStyle(IssuesInk.dot), isAmber = row.short(part)?.isAmber == true
        var text = Text(row.id).foregroundStyle(IssuesInk.second)
        if let note { text = Text("\(text)\(dot)\(Text(note).foregroundStyle(isAmber ? DK.amber : IssuesInk.second))") }
        if let more { text = Text("\(text)\(dot)\(Text(more).foregroundStyle(more == "Overdue" ? DK.amber : IssuesInk.second))") }
        return text.font(StudioFont.system(isBig ? 12 : 11, 400).monospacedDigit()).lineLimit(1).fixedSize()
    }
}

/// The issues of one part, right under their letters.
struct IssuesList: View {
    let part: IssuesPart
    let rows: [IssuesData.Row], earlier: [IssuesData.Row]
    /// Said where there is none.
    let none: String?
    let isBig: Bool
    let chosen: String?, over: String?
    let touch: IssuesTouch

    var body: some View {
        let all = rows + earlier
        ScrollViewReader { reader in
            PageScroll {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if rows.isEmpty, let none { Text(none).font(StudioFont.system(isBig ? 13 : 12, 400)).foregroundStyle(IssuesInk.second).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10).padding(.vertical, isBig ? 8 : 5) }
                    ForEach(all) { row in
                        IssuesRow(row: row, part: part, isBig: isBig, isLit: chosen == row.id, isOver: over == row.id, touch: touch).equatable()
                    }
                }
                .padding(.top, isBig ? 14 : 10).padding(.bottom, 26)
            }
            .onChange(of: chosen) { if let chosen, !touch.isOnList, rows.contains(where: { $0.id == chosen }) { withAnimation(.dashSnappy) { reader.scrollTo(chosen) } } }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(part.title)
    }
}

/// A part's name on the counter, how many are in it, and its one button.
struct IssuesHeading: View {
    let part: IssuesPart
    /// Nil: not known.
    let count: Int?
    let isBig: Bool
    var button: (text: String, isOpen: Bool, help: String, spoken: String, action: () -> Void)?

    var body: some View {
        HStack(spacing: isBig ? 8 : 6) {
            Text(part.title).font(StudioFont.system(isBig ? 13.5 : 12.5, 650)).foregroundStyle(.white).fixedSize()
            if let count { Text("\(count)").font(StudioFont.system(isBig ? 13.5 : 12.5, 500).monospacedDigit()).foregroundStyle(IssuesInk.count).fixedSize() }
            Spacer(minLength: 4)
            if let button { Button(action: button.action) { HStack(spacing: 5) { Text(button.text); PageChevron(isOpen: button.isOpen) } }.buttonStyle(.words(isBig ? 12 : 11.5, ink: IssuesInk.wood, isOnWood: true)).help(button.help).accessibilityLabel(button.spoken) }
        }
        .frame(height: isBig ? 20 : 17)
        .shadow(color: .black.opacity(0.45), radius: 1, y: 0.5)
        .accessibilityElement(children: .contain)
    }
}
