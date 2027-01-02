import AppKit
import NotchCore
import SwiftUI

/// The words' colours on the street, at night and by day. `isStrong` is Increase Contrast.
struct StreetInk: Equatable {
    var isDay = false, isStrong = false

    private func pick(_ night: UInt32, _ day: UInt32) -> Color {
        let c = isDay ? day : night
        return Color(.sRGB, red: Double(c >> 16 & 255) / 255, green: Double(c >> 8 & 255) / 255, blue: Double(c & 255) / 255)
    }
    /// Quiet words, one step stronger when more contrast is asked for.
    private func quiet(_ night: UInt32, _ day: UInt32) -> Color { isStrong ? pick(0xc3c8cc, 0x2b2f34) : pick(night, day) }

    var name: Color { pick(0xd9d6d0, 0x24211d) }
    var rest: Color { quiet(0x858b91, 0x45413c) }
    var need: Color { pick(0xffcb82, 0x8a3f00) }
    var bad: Color { pick(0xff9a92, 0xa02218) }
    var good: Color { pick(0x8fdcab, 0x146c3a) }
    var axis: Color { quiet(0x8f969d, 0x444c53) }
    var strong: Color { pick(0xffffff, 0x101214) }
    var at: Color { pick(0xffd9a0, 0x8a3f00) }
    var range: Color { quiet(0x9aa1a8, 0x444c53) }
    var label: Color { pick(0xe6e3dd, 0x2b2823) }
    var length: Color { quiet(0xa3a8ad, 0x5f584f) }
    var card: Color { pick(0xffffff, 0x1b1a18) }
    var what: Color { quiet(0xaab0b5, 0x4e4a45) }
    var command: Color { pick(0xd9dcdf, 0x2c2a27) }
    var plan: Color { pick(0xe6e8ea, 0x24221f) }
    var calm: Color { pick(0xd9d6d0, 0x24221f) }
    var parcel: Color { pick(0xcfc8be, 0xd8cfc3) }
    var note: Color { quiet(0xa9afb5, 0x4e4a45) }
    var noteStrong: Color { pick(0xeceae6, 0x1a1c1f) }
    var warn: Color { pick(0xffc36b, 0x8a3f00) }
    var ring: Color { pick(0xf3d7a8, 0xb86a1c) }
    /// Under a word that is pressed or pointed at.
    var wash: Color { isDay ? .black.opacity(0.07) : .white.opacity(0.09) }
}

/// Words measured before they are placed.
@MainActor enum StreetText {
    private static var widths: [String: Double] = [:]
    static func width(_ s: String, _ size: Double, _ weight: Double) -> Double {
        let key = "\(size) \(weight) \(s)"
        if let w = widths[key] { return w }
        if widths.count > 3000 { widths.removeAll() }
        let w = Double((s as NSString).size(withAttributes: [.font: StudioFont.ns(size, weight)]).width)
        widths[key] = w
        return w
    }
    /// How many lines the words take at this width.
    static func lines(_ s: String, _ size: Double, _ weight: Double, in width: Double) -> Int {
        let space = self.width(" ", size, weight)
        var n = 1, x = 0.0
        for word in s.split(separator: " ") {
            let w = self.width(String(word), size, weight)
            if x > 0, x + space + w > width { n += 1; x = w } else { x += x > 0 ? space + w : w }
            if w > width { n += Int(w / width) }
        }
        return n
    }
    /// The words with every one that is wider than a line cut at its end, so that none breaks in its middle.
    static func cut(_ s: String, _ size: Double, _ weight: Double, in width: Double) -> String {
        guard s.split(separator: " ").contains(where: { self.width(String($0), size, weight) > width }) else { return s }
        return s.split(separator: " ").map { word in
            var w = String(word)
            guard self.width(w, size, weight) > width else { return w }
            while w.count > 1, self.width(w + "\u{2026}", size, weight) > width { w.removeLast() }
            return w + "\u{2026}"
        }.joined(separator: " ")
    }
    /// The narrowest width with the same number of lines: a second line is then never one short word.
    static func balance(_ s: String, _ size: Double, _ weight: Double, in width: Double) -> (lines: Int, width: Double) {
        let n = lines(s, size, weight, in: width)
        guard n > 1 else { return (1, width) }
        var low = width / Double(n), high = width
        while high - low > 1 { let mid = (low + high) / 2; if lines(s, size, weight, in: mid) > n { low = mid } else { high = mid } }
        return (n, high.rounded(.up))
    }
}

/// A house's name, in the width it stands on.
struct StreetName: View {
    let text: String, tone: Color, isBig: Bool, isNeed: Bool, width: Double, most: Int
    var isFocused = false, ring = Color.clear
    @Environment(\.colorScheme) private var look
    var body: some View {
        let size = isBig ? 12.5 : 11.5, weight = isNeed || look == .light ? 600.0 : 500, fit = StreetText.balance(text, size, weight, in: width)
        Text(text).font(StudioFont.system(size, weight)).foregroundStyle(tone).multilineTextAlignment(.center).lineSpacing(isBig ? 0 : 0.2)
            .lineLimit(most).truncationMode(.tail).frame(width: min(width, fit.width + 1)).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .overlay { if isFocused { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(ring, lineWidth: 2) } }
    }
}

/// A clock mark at the left.
struct StreetMark: View {
    let text: String, tone: Color, isStrong: Bool, isBig: Bool
    var body: some View {
        Text(text).font(StudioFont.system(isBig ? 12 : 11.5, isStrong ? 600 : 500)).monospacedDigit().foregroundStyle(tone).lineLimit(1).fixedSize().frame(width: 66, height: 14, alignment: .trailing)
    }
}

/// A request or one step of it, beside the opened house.
struct StreetLabel: View {
    let text: String, length: String, tone: Color, quiet: Color, isHead: Bool, isBig: Bool, width: Double
    var body: some View {
        HStack(spacing: 8) {
            Text(text).font(StudioFont.system(isBig ? 13 : 12, isHead ? 650 : 500)).foregroundStyle(tone).lineLimit(1).truncationMode(.tail)
            Text(length).font(StudioFont.system(isBig ? 13 : 12, 500)).monospacedDigit().foregroundStyle(quiet).lineLimit(1).fixedSize()
        }
        .frame(maxWidth: width, alignment: .leading).fixedSize(horizontal: false, vertical: true).frame(height: isBig ? 17 : 15)
    }
}

/// Which time is shown. Only the chosen one is seen until the pointer or the keyboard is here.
struct StreetRange: View {
    let chosen: TodaySpan, ink: StreetInk
    let pick: (TodaySpan) -> Void
    @State private var isOver = false
    @FocusState private var focus: TodaySpan?

    var body: some View {
        let all = TodaySpan.allCases, isOpen = isOver || focus != nil
        HStack(spacing: 2) {
            // The chosen one stands first, so that nothing jumps when the others come.
            ForEach([chosen] + all.filter { $0 != chosen }, id: \.self) { s in
                Button { pick(s) } label: {
                    HStack(spacing: 5) { Text(s.rawValue).font(StudioFont.system(12, 550)).lineLimit(1).fixedSize(); if s == chosen { PageChevron(isOpen: isOpen) } }
                        .foregroundStyle(s == chosen ? ink.strong : ink.range)
                        .padding(.horizontal, 8).frame(height: 24)
                        .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(ink.wash).opacity(isOpen && s == chosen ? 1 : 0) }
                        .overlay { if focus == s { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(ink.ring, lineWidth: 2) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).focused($focus, equals: s).focusEffectDisabled()
                .opacity(isOpen || s == chosen ? 1 : 0)
                .accessibilityAddTraits(s == chosen ? .isSelected : [])
            }
        }
        .contentShape(Rectangle()).onHover { isOver = $0 }
        .animation(.easeOut(duration: 0.12), value: isOpen)
        .animation(Motion.reduce ? nil : .spring(duration: 0.24, bounce: 0), value: chosen)
        .accessibilityElement(children: .contain).accessibilityLabel("Time shown")
    }
}

/// "28 automatic runs": what programs started, as quiet as the time shown beside it.
struct StreetRuns: View {
    let count: Int, ink: StreetInk
    let open: () -> Void
    @State private var isOver = false
    @FocusState private var hasFocus: Bool
    var body: some View {
        Button(action: open) {
            HStack(spacing: 5) { Text(AutomaticRuns.words(count)).font(StudioFont.system(12, 550)).lineLimit(1).fixedSize(); PageChevron(isOpen: false).rotationEffect(.degrees(-90)) }
                .foregroundStyle(isOver || hasFocus ? ink.strong : ink.range)
                .padding(.horizontal, 8).frame(height: 24)
                .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(ink.wash).opacity(isOver ? 1 : 0) }
                .overlay { if hasFocus { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(ink.ring, lineWidth: 2) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focused($hasFocus).focusEffectDisabled().onHover { isOver = $0 }.animation(.easeOut(duration: 0.12), value: isOver)
        .help("Chats a program started, not you").accessibilityHint("Opens them in Agents")
    }
}

private struct StreetOptionKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Option is held: the buttons say their shortcuts.
    var streetOption: Bool { get { self[StreetOptionKey.self] } set { self[StreetOptionKey.self] = newValue } }
}
