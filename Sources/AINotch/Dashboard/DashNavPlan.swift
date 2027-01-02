import AppKit
import SwiftUI

/// Where everything in the bar stands, from the window's width alone: the pages with their pictures and names, and at the
/// right the page's own choice, search, pin and Setup. The pages keep their place while search opens and from page to page.
struct DashNavPlan: Equatable {
    /// Each page's left edge and width, in the order of `DashTab.allCases`.
    private(set) var left: [CGFloat] = []
    private(set) var wide: [CGFloat] = []

    /// At the right edge: Setup, then pin, then the glass.
    static let edge: CGFloat = 16, button: CGFloat = 32, near: CGFloat = 2, gap: CGFloat = 6
    /// Search ends this far from the window's right edge.
    static var searchRight: CGFloat { edge + 2 * button + near + gap }
    /// The page's choice ends left of the closed glass.
    static var choiceRight: CGFloat { searchRight + button + gap }
    /// What the right side takes with the field open, which is more than a page's choice beside the closed glass.
    static func right(isBig: Bool) -> CGFloat { searchRight + DashShellSize.search(isBig: isBig) }

    static func fontSize(isBig: Bool) -> CGFloat { isBig ? 12 : 11.5 }
    /// As wide as in the weight of the page that is open, so that no place moves when another page opens.
    static func name(_ tab: DashTab, isBig: Bool) -> CGFloat {
        ceil((tab.title as NSString).size(withAttributes: [.font: StudioFont.ns(fontSize(isBig: isBig), 600)]).width)
    }

    static func make(_ window: CGFloat) -> DashNavPlan {
        let isBig = DashShellSize.isBig(window), names = DashTab.allCases.map { name($0, isBig: isBig) }
        let from = DashShellSize.buttons, to = window - right(isBig: isBig) - gap
        let total = names.reduce(0, +), n = CGFloat(2 * names.count)
        // In the middle of the window when there is air enough for it; else between the window's buttons and the right side.
        let middle = 2 * min(window / 2 - from, to - window / 2)
        let pad = floor(2 * min(16, max((middle - total) / n >= 11 ? (middle - total) / n : (to - from - total) / n, 5))) / 2
        var plan = DashNavPlan()
        plan.wide = names.map { $0 + 2 * pad }
        let all = plan.wide.reduce(0, +)
        var x = max(from, min((window - all) / 2, to - all)).rounded()
        for w in plan.wide { plan.left.append(x); x += w }
        return plan
    }

    func frame(_ tab: DashTab) -> CGRect {
        guard let i = DashTab.allCases.firstIndex(of: tab), i < left.count else { return .zero }
        return CGRect(x: left[i], y: 0, width: wide[i], height: DashShellSize.bar)
    }
    var ends: ClosedRange<CGFloat> { (left.first ?? 0)...((left.last ?? 0) + (wide.last ?? 0)) }
}

/// A button at the bar's right: a picture with a ring for the keyboard, lit when it is on.
struct DashBarButton: View {
    let icon: DashIcon
    let name: String
    var isOn: Bool?
    var turn: Double = 0
    let action: () -> Void
    @State private var isOver = false
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous), on = isOn == true
        Button(action: action) {
            DashIconView(icon: icon, weight: 1.5, fills: on).foregroundStyle(on || isOver ? DK.navOn : DK.nav)
                .rotationEffect(.degrees(turn))
                .frame(width: DashNavPlan.button, height: DashNavPlan.button)
                .background { if on { shape.fill(DK.field).overlay(shape.strokeBorder(DK.hair, lineWidth: 1)) } }
                .contentShape(shape)
        }
        .buttonStyle(.plain).focused($focused).focusEffectDisabled()
        .overlay { if focused, !PageFocus.isByMouse { shape.strokeBorder(DK.ring, lineWidth: 2) } }
        .onHover { isOver = $0 }
        .animation(Motion.reduce ? nil : .spring(duration: 0.3, bounce: 0.2), value: turn)
        .animation(.easeOut(duration: 0.12), value: isOver)
        .help(name).accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
