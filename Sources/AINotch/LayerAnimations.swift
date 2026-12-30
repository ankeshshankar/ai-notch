import AppKit
import QuartzCore
import SwiftUI

/// The app's looping animations — the spinner, the waiting dot and ring — as
/// Core Animation layers. The render server runs the loop by itself at no more than 30 fps, so
/// the app does no work per frame and WindowServer redraws only the few points that move. The
/// animation is on the layer's own transform or opacity, never on its place: SwiftUI lays the
/// view out like any other, and nothing drifts while the shape around it resizes.
final class LoopLayerView: NSView {
    enum Kind: Equatable {
        /// A rotating arc, one turn every `period` seconds.
        case spinner(lineWidth: CGFloat)
        /// A dot that grows and shrinks.
        case dot
        /// A circle outline, breathing in opacity.
        case ring(lineWidth: CGFloat)
        /// A circle outline breathing in opacity once every 1.6 s (the needs-you ring).
        case breath(lineWidth: CGFloat)
        /// A ring holding three dots that light one after the other, 1.5 s a round (waiting on agents).
        case dots(lineWidth: CGFloat)
        /// Three linked nodes that light one after the other, 1.5 s a round (an orchestrator).
        case nodes
    }

    /// The small marks of `.dots` and `.nodes`; each one's opacity runs on its own beat.
    private var parts: [CAShapeLayer] = []

    private let shape = CAShapeLayer()
    private var kind: Kind
    private var color: NSColor
    /// False under Reduce Motion: the layer holds its still, high-contrast state instead of looping.
    private var animated: Bool

    init(kind: Kind, color: NSColor, animated: Bool = true) {
        self.kind = kind
        self.color = color
        self.animated = animated
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(shape)
        shape.fillColor = nil
        shape.lineCap = .round
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Clicks and hover pass through to the SwiftUI view underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(kind: Kind, color: NSColor, animated: Bool = true) {
        let changed = kind != self.kind
        let motionChanged = animated != self.animated
        self.kind = kind
        self.color = color
        self.animated = animated
        applyColor()
        if changed { needsLayout = true }
        if motionChanged, shape.superlayer != nil, window != nil { startLoop() }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.bounds = bounds
        shape.position = CGPoint(x: bounds.midX, y: bounds.midY)
        shape.path = path(in: bounds)
        layoutParts()
        CATransaction.commit()
        applyColor()
        if animated, shape.animation(forKey: "loop") == nil, parts.first?.animation(forKey: "loop") == nil { startLoop() }
    }

    private var occlusionObserver: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let token = occlusionObserver { NotificationCenter.default.removeObserver(token); occlusionObserver = nil }
        guard let window else { return }
        shape.contentsScale = window.backingScaleFactor
        // A view taken out of a window and put back loses its layer's animations.
        startLoop()
        // Nothing loops while the window cannot be seen (covered, minimised, another Space).
        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            self?.startLoop()
        }
    }

    deinit { if let token = occlusionObserver { NotificationCenter.default.removeObserver(token) } }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        shape.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        var resolved = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { resolved = self.color.cgColor }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch kind {
        case .spinner(let lineWidth):
            shape.strokeColor = resolved
            shape.fillColor = nil
            shape.lineWidth = lineWidth
            shape.strokeStart = 0.08
            shape.strokeEnd = 0.72
        case .dot:
            shape.fillColor = resolved
            shape.strokeColor = nil
        case .nodes:
            shape.strokeColor = resolved.copy(alpha: 0.55)
            shape.fillColor = nil
            shape.lineWidth = 1
            shape.lineDashPattern = [1.5, 2.5]
            for part in parts { part.strokeColor = resolved; part.fillColor = nil; part.lineWidth = 1.2 }
        case .dots(let lineWidth):
            shape.strokeColor = resolved
            shape.fillColor = nil
            shape.lineWidth = lineWidth
            for part in parts { part.fillColor = resolved; part.strokeColor = nil }
        case .ring(let lineWidth), .breath(let lineWidth):
            shape.strokeColor = resolved
            shape.fillColor = nil
            shape.lineWidth = lineWidth
        }
        CATransaction.commit()
    }

    private func path(in rect: CGRect) -> CGPath {
        switch kind {
        case .spinner(let lineWidth):
            // From three o'clock, clockwise, like SwiftUI's trimmed circle.
            let inset = rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
            let path = CGMutablePath()
            path.addArc(center: CGPoint(x: inset.midX, y: inset.midY), radius: min(inset.width, inset.height) / 2,
                        startAngle: 0, endAngle: -2 * .pi, clockwise: true)
            return path
        case .dot:
            return CGPath(ellipseIn: rect, transform: nil)
        case .nodes:
            let p = nodePoints(in: rect)
            let path = CGMutablePath()
            path.move(to: p[0]); path.addLine(to: p[1]); path.addLine(to: p[2]); path.closeSubpath()
            return path
        case .dots(let lineWidth):
            return CGPath(ellipseIn: rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2), transform: nil)
        case .ring(let lineWidth), .breath(let lineWidth):
            return CGPath(ellipseIn: rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2), transform: nil)
        }
    }

    private func nodePoints(in rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX + rect.width * 0.24, y: rect.minY + rect.height * 0.7),
         CGPoint(x: rect.minX + rect.width * 0.76, y: rect.minY + rect.height * 0.7),
         CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.2)]
    }

    /// The three small marks of `.dots` and `.nodes`; none for the other kinds.
    private func layoutParts() {
        let wanted: Int
        switch kind { case .dots, .nodes: wanted = 3; default: wanted = 0 }
        if parts.count != wanted {
            parts.forEach { $0.removeFromSuperlayer() }
            parts = (0..<wanted).map { _ in let l = CAShapeLayer(); shape.addSublayer(l); return l }
            applyColor()
        }
        let r = bounds
        for (i, part) in parts.enumerated() {
            let center: CGPoint, radius: CGFloat
            switch kind {
            case .dots:
                center = CGPoint(x: r.midX + (CGFloat(i) - 1) * r.width * 0.2, y: r.midY); radius = max(1, r.width * 0.065)
            default:
                center = nodePoints(in: r)[i]; radius = max(1.6, r.width * 0.085)
            }
            part.frame = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            part.path = CGPath(ellipseIn: part.bounds.insetBy(dx: 0.6, dy: 0.6), transform: nil)
        }
    }

    private func startLoop() {
        shape.removeAnimation(forKey: "loop")
        for part in parts { part.removeAnimation(forKey: "loop") }
        // Still: every kind rests at full strength, readable without motion.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.opacity = 1
        CATransaction.commit()
        guard animated, window.map({ $0.occlusionState.contains(.visible) }) ?? true else { return }
        switch kind {
        case .dots, .nodes:
            // One part lit at a time, each a third of the round behind the one before.
            for (i, part) in parts.enumerated() {
                let a = CABasicAnimation(keyPath: "opacity")
                a.fromValue = 0.25; a.toValue = 1
                a.duration = 0.75; a.autoreverses = true
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                a.repeatCount = .infinity; a.isRemovedOnCompletion = false
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
                a.timeOffset = (CACurrentMediaTime() + Double(i) * 0.5).truncatingRemainder(dividingBy: 1.5)
                part.add(a, forKey: "loop")
            }
            return
        default: break
        }
        let animation: CABasicAnimation
        switch kind {
        case .dots, .nodes: return
        case .spinner:
            animation = CABasicAnimation(keyPath: "transform.rotation.z")
            animation.fromValue = 0
            animation.toValue = -2 * Double.pi
            animation.duration = 0.9
        case .dot:
            animation = CABasicAnimation(keyPath: "transform.scale")
            animation.fromValue = 0.8
            animation.toValue = 1.25
            animation.duration = 0.7
            animation.autoreverses = true
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        case .breath:
            animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 0.3
            animation.toValue = 0.95
            animation.duration = 0.8
            animation.autoreverses = true
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        case .ring:
            animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 0.3
            animation.toValue = 0.95
            animation.duration = 0.9
            animation.autoreverses = true
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        }
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        // WindowServer's cost follows the frame rate, not the size or the number of loops:
        // 36% of a core at the display's 120 Hz, 13% at 30.
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        // Every copy on the same beat, whenever it started.
        let cycle = animation.duration * (animation.autoreverses ? 2 : 1)
        animation.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: cycle)
        shape.add(animation, forKey: "loop")
    }
}

/// SwiftUI's handle on a `LoopLayerView`.
struct LoopLayer: NSViewRepresentable {
    var kind: LoopLayerView.Kind
    var color: NSColor
    /// False for a still layer (Reduce Motion).
    var animated = true

    func makeNSView(context: Context) -> LoopLayerView { LoopLayerView(kind: kind, color: color, animated: animated) }

    func updateNSView(_ view: LoopLayerView, context: Context) { view.update(kind: kind, color: color, animated: animated) }
}
