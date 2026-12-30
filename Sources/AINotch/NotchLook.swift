import DashCore
import NotchCore
import SwiftUI

// What the notch's pages and its words share: inks, measures, the outline, hover, the footer under a page.

/// The notch's inks and fills on its graphite, stronger under Increase Contrast. White says what is important or can be
/// pressed; a hue only ever says a state.
struct NotchInk: Equatable {
    var strong = false
    var ink1: Color { .white.opacity(strong ? 1 : 0.92) }
    var ink2: Color { .white.opacity(strong ? 0.90 : 0.66) }
    var ink3: Color { .white.opacity(strong ? 0.80 : 0.50) }
    var hair: Color { .white.opacity(strong ? 0.45 : 0.09) }
    /// One step up from the surface, the same under the pointer, and pressed.
    var raised: Color { .white.opacity(strong ? 0.10 : 0.05) }
    var hover: Color { .white.opacity(strong ? 0.16 : 0.09) }
    var pressed: Color { .white.opacity(strong ? 0.20 : 0.13) }
    static let amber = Palette.waitingHue, blue = Palette.runningHue, green = Palette.doneHue, red = Palette.failedHue
}

/// The pages' measures: a 4-point grid, one left edge.
enum NotchSize {
    static let side: CGFloat = 20, radius: CGFloat = 24, section: CGFloat = 16, group: CGFloat = 12, control: CGFloat = 8
    /// A page's row: its mark in a 20 pt column, its words 8 pt after it, so every list has one text edge.
    static let mark: CGFloat = 20, words: CGFloat = 28
}

/// The notch's outline: flush with the top edge, rounded below.
struct NotchShape: Shape {
    var radius: CGFloat
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path(UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous).path(in: rect).cgPath)
    }
}

/// A column that never grows past `cap`: the child marked with `.givesWay()` gets what the others leave, and scrolls.
struct CappedColumn: Layout {
    var cap: CGFloat
    private struct GivesWayKey: LayoutValueKey { static let defaultValue = false }
    /// The least the giving child keeps.
    static let least: CGFloat = 60

    static func mark(_ view: some View) -> some View { view.layoutValue(key: GivesWayKey.self, value: true) }

    private func heights(_ width: CGFloat?, _ subviews: Subviews) -> [CGFloat] {
        var out = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        let over = out.reduce(0, +) - cap
        if over > 0, let i = subviews.firstIndex(where: { $0[GivesWayKey.self] }) { out[i] = max(min(out[i], Self.least), out[i] - over) }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 560, height: heights(proposal.width, subviews).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (view, height) in zip(subviews, heights(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }
}

extension View {
    func givesWay() -> some View { CappedColumn.mark(self) }
}

/// Hover inside the notch's window (SwiftUI's own never fires there), or none where there is no hub.
struct NotchHover<Content: View>: View {
    var key: String
    @Environment(\.hoverHub) private var hub
    @ViewBuilder var content: (Bool) -> Content

    var body: some View {
        if let hub { HoverZone(hub: hub, key: key, content: content) } else { content(false) }
    }
}

// MARK: The footer

/// The one footer: the same facts, words and order under every page.
struct NotchFooterLine: View {
    var footer: NotchFooter
    var ink: NotchInk
    /// The page on show: its part is one step lighter, and a click on it goes back.
    var open: String?
    var go: (NotchGo) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                parts(short: false, tasks: BackgroundWords.full(footer.background))
                parts(short: false, tasks: BackgroundWords.short(footer.background))
                parts(short: true, tasks: BackgroundWords.short(footer.background))
                parts(short: true, tasks: "\(footer.background)")
            }
            Spacer(minLength: 0)
        }
        // The pills show under the pointer only; the words and the marks keep the page's edges.
        .padding(.leading, -8)
        .padding(.top, 8)
        .overlay(alignment: .top) { Rectangle().fill(ink.hair).frame(height: ink.strong ? 1 : 0.5) }
    }

    private func parts(short: Bool, tasks: String) -> some View {
        HStack(spacing: 0) {
            if let prod = footer.prod {
                part("prod", .panel(NotchController.prodPanel), "Production") { over in
                    HStack(spacing: 6) {
                        Circle().fill(color(prod)).frame(width: 7, height: 7)
                        text(short ? (prod == .healthy ? "Production" : NotchFooter.words(prod)) : NotchFooter.words(prod), over)
                    }
                }
                .accessibilityLabel(NotchFooter.words(prod))
            }
            if footer.background > 0 {
                part("tasks", .panel(NotchController.commandsPanel), "Commands and helpers that run in the background") { over in
                    HStack(spacing: 6) {
                        Image(systemName: "gearshape.2").font(.system(size: 11)).foregroundStyle(ink.ink3)
                        text(tasks, over)
                    }
                }
                .accessibilityLabel(BackgroundWords.full(footer.background))
            }
            if let limit = footer.limit {
                part("limit", .panel("Usage"), "Usage and limits") { over in
                    HStack(spacing: 6) {
                        ZStack {
                            Circle().stroke(ink.hover, lineWidth: 2)
                            Circle().trim(from: 0, to: min(1, limit.percent / 100)).stroke(limit.percent >= 90 ? NotchInk.amber : ink.ink2, style: .init(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                        }
                        .frame(width: 12, height: 12)
                        text(short ? "\(Int(limit.percent.rounded()))%" : limit.text, over)
                    }
                }
                .accessibilityLabel(limit.text)
            }
        }
        .fixedSize()
    }

    private func color(_ prod: NotchFooter.Prod) -> Color {
        switch prod { case .healthy: NotchInk.green; case .warning: NotchInk.amber; case .alert: NotchInk.red; case .unknown, .snoozed: ink.ink3 }
    }

    private func text(_ text: String, _ over: Bool) -> some View {
        Text(text).font(.system(size: 12)).monospacedDigit().foregroundStyle(over ? ink.ink1 : ink.ink2).lineLimit(1)
    }

    private func part<Label: View>(_ key: String, _ to: NotchGo, _ help: String, @ViewBuilder label: @escaping (Bool) -> Label) -> some View {
        let isOpen = open.map { to == .panel($0) } ?? false
        return NotchHover(key: "foot:\(key)") { over in
            Button { go(isOpen ? .page : to) } label: { label(over || isOpen).modifier(NotchPill(over: over, isOpen: isOpen, ink: ink)) }.buttonStyle(.plain).help(help)
        }
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

/// The footer's fields: 28 points high, with a quiet fill under the pointer.
struct NotchPill: ViewModifier {
    var over: Bool
    var isOpen = false
    var icon = false
    var ink: NotchInk

    func body(content: Content) -> some View {
        content.padding(.horizontal, icon ? 0 : 8).frame(width: icon ? 28 : nil, height: 28)
            .background(isOpen ? ink.pressed : over ? ink.hover : .clear, in: .rect(cornerRadius: NotchSize.control, style: .continuous))
            .contentShape(Rectangle())
    }
}
