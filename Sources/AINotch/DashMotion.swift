import AppKit
import SwiftUI

// Motion for the dashboard: every spring and curve it uses, and none is written anywhere else. All of it is off
// under Reduce Motion, or a short fade.
// A loop (spinner, pulse, glow) is a `LoopLayer` and nothing else: never `TimelineView(.animation)`, never `repeatForever`.

extension Animation {
    /// Content that moves or resizes: a pane, a block, a row.
    @MainActor static var dashSmooth: Animation { Motion.reduce ? .linear(duration: 0) : .spring(duration: 0.36, bounce: 0.08) }
    /// A control that answers a click.
    @MainActor static var dashSnappy: Animation { Motion.reduce ? .linear(duration: 0) : .spring(duration: 0.25, bounce: 0) }
    /// A button under the pointer that is pressed.
    @MainActor static var dashPress: Animation { Motion.reduce ? .linear(duration: 0) : .spring(duration: 0.18, bounce: 0) }
    /// A picture that takes its new state: a range, a state of the page. It can turn round at any moment.
    @MainActor static var pageTurn: Animation { Motion.reduce ? .linear(duration: 0.15) : .spring(duration: 0.62, bounce: 0) }
    /// The light of a picture that changes: an alarm.
    @MainActor static var pageLight: Animation { .easeInOut(duration: Motion.reduce ? 0.15 : 0.7) }
    /// Content that comes.
    @MainActor static var dashIn: Animation { .easeOut(duration: Motion.reduce ? 0.10 : 0.18) }
}

/// A page or a floating card that comes: 6 points down into its place while it fades in; under Reduce Motion a fade.
private struct DashArrive: ViewModifier {
    @State private var isHere = false
    func body(content: Content) -> some View {
        content.opacity(isHere ? 1 : 0).offset(y: isHere || Motion.reduce ? 0 : -6)
            .onAppear { withAnimation(.dashIn) { isHere = true } }
    }
}

private struct DashSymbolBounce<V: Equatable>: ViewModifier {
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        if reduce { content } else { content.symbolEffect(.bounce, value: value) }
    }
}

extension View {
    /// Comes into its place once, when it is first shown.
    func dashArrive() -> some View { modifier(DashArrive()) }

    /// A symbol that bounces once when `value` changes (a new alert, a finished run).
    func dashBounce<V: Equatable>(on value: V) -> some View { modifier(DashSymbolBounce(value: value)) }
}

/// A spinner: a rotating arc on a CAShapeLayer, run by the render server at no more than 30 fps.
struct DashSpinner: View {
    var size: CGFloat = 14
    var color: NSColor = .secondaryLabelColor
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        LoopLayer(kind: .spinner(lineWidth: 1.6), color: color, animated: !reduce).frame(width: size, height: size)
    }
}
