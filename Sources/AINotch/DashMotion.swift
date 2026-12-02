import AppKit
import SwiftUI

// Motion for the dashboard. Springs are `.smooth` and `.snappy`; numbers roll with
// `contentTransition(.numericText)`; symbols use `symbolEffect`. All of it is off under Reduce
// Motion. A loop (spinner, pulse, glow) is a `LoopLayer` and nothing else: never
// `TimelineView(.animation)`, never `repeatForever`.

extension Animation {
    /// Content that moves or resizes: a pane, a block, a row.
    @MainActor static var dashSmooth: Animation { Motion.reduce ? .linear(duration: 0) : .smooth(duration: 0.35) }
    /// A control that answers a click.
    @MainActor static var dashSnappy: Animation { Motion.reduce ? .linear(duration: 0) : .snappy(duration: 0.25) }
}

private struct DashNumeric<V: Equatable>: ViewModifier {
    let value: V
    var countsDown = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content
            .contentTransition(reduce ? .identity : .numericText(countsDown: countsDown))
            .animation(reduce ? nil : .smooth(duration: 0.4), value: value)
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
    /// A number that rolls to its new value.
    func dashNumeric<V: Equatable>(_ value: V, countsDown: Bool = false) -> some View {
        modifier(DashNumeric(value: value, countsDown: countsDown)).monospacedDigit()
    }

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

/// A breathing ring (opacity only), for a live or waiting mark.
struct DashPulse: View {
    var size: CGFloat = 12
    var color: NSColor = .systemYellow
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        LoopLayer(kind: .ring(lineWidth: 1.6), color: color, animated: !reduce).frame(width: size, height: size)
    }
}
