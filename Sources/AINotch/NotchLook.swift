import DashCore
import NotchCore
import SwiftUI

// What the notch's room, its page and its words share: inks, measures, the outline, hover.

/// The fills on the notch's graphite, stronger under Increase Contrast.
struct NotchInk: Equatable {
    var strong = false
    var hair: Color { .white.opacity(strong ? 0.45 : 0.09) }
    /// One step up from the surface, the same under the pointer, and pressed.
    var raised: Color { .white.opacity(strong ? 0.10 : 0.05) }
    var hover: Color { .white.opacity(strong ? 0.16 : 0.09) }
    var pressed: Color { .white.opacity(strong ? 0.20 : 0.13) }
}

/// The page's measures: a 4-point grid, one left edge.
enum NotchSize {
    static let side: CGFloat = 20, control: CGFloat = 8
    /// A row's mark stands in a 20 pt column, so every list has one text edge.
    static let mark: CGFloat = 20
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
