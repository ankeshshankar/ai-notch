import AppKit
import QuartzCore
import SwiftUI

// The pet: the same character as the pixel one it replaces (same five poses, same colours, same
// priority rule in `PetPose.resolve`), drawn as smooth vector shapes in a 22 x 18 box. Its motion
// is Core Animation on the shapes' own layers (transform and opacity only), played by the render
// server at no more than 30 fps: an arm wave, breathing, a blink, one bounce when the pose changes.
// Nothing runs per frame in the app, and nothing runs under Reduce Motion, a locked screen or a
// strip that is not visible (`GatedLayerView`): the pet then holds its still pose.

/// The pet's colours, as the pixel version had them.
enum PetColors {
    static let body = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
    static let shade = NSColor(srgbRed: 0.60, green: 0.31, blue: 0.22, alpha: 1)
    static let light = NSColor(srgbRed: 0.93, green: 0.57, blue: 0.44, alpha: 1)
    static let ink = NSColor(srgbRed: 0.10, green: 0.07, blue: 0.07, alpha: 1)
    static let amber = NSColor(srgbRed: 1.0, green: 0xB3 / 255, blue: 0x40 / 255, alpha: 1)
    static let green = NSColor(srgbRed: 0x3F / 255, green: 0xD0 / 255, blue: 0x7A / 255, alpha: 1)
    static let red = NSColor(srgbRed: 1.0, green: 0x5A / 255, blue: 0x5F / 255, alpha: 1)
    static let white = NSColor.white
    static let muted = NSColor.white.withAlphaComponent(0.55)
}

/// What a pose does, as plain numbers (the layers read these; the self-check pins them).
enum PetMotionSpec {
    /// Arm swing in degrees either side of the pose's own angle, and the full cycle in seconds.
    static func swing(_ pose: PetPose) -> (degrees: Double, cycle: Double)? {
        switch pose {
        case .waving: (22, 0.7)
        case .celebrate: (18, 0.5)
        case .focused: (12, 0.4)
        case .asleep, .alarmed: nil
        }
    }
    /// Breathing: the body's height grows this much and settles, once per `breathCycle`.
    static let breath = 0.035
    static let breathCycle = 2.4
    /// A blink lasts `blinkFor` of every `blinkCycle` seconds, for the poses with open eyes.
    static let blinkCycle = 3.4
    static let blinkFor = 0.14
    static func blinks(_ pose: PetPose) -> Bool { pose == .focused || pose == .waving }
    static func breathes(_ pose: PetPose) -> Bool { pose != .alarmed }
    /// Whose eyes look toward the callout side.
    static func looks(_ pose: PetPose) -> Bool { pose == .waving || pose == .alarmed }
    /// The cap on every animation's frame rate.
    static let maxFPS: Float = 30
}

/// The vector pet on layers. Coordinates are in the 22 x 18 box with y pointing down, as drawn;
/// `rr`, `oval` and `line` flip them into the layer's own space.
final class PetLayerView: GatedLayerView {
    static let boxW: CGFloat = 22, boxH: CGFloat = 18

    private let pop = CALayer()
    private let box = CALayer()
    private var pose: PetPose = .asleep
    /// Every animation of the current pose, to add on play and remove on stop.
    private var tracks: [(layer: CALayer, key: String, animation: CAAnimation)] = []
    private var built: PetPose?
    /// Blinks and the wave dashes are discrete flips, driven by slow timers: a discrete keyframe
    /// animation makes the render server recomposite every frame (+25 points of WindowServer).
    private var eyesOpen: [CALayer] = [], eyesShut: [CALayer] = [], dashes: [CALayer] = []
    private var blinkTimer: Timer?, dashTimer: Timer?
    private var dashPhase = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.addSublayer(pop)
        pop.addSublayer(box)
        box.anchorPoint = .zero
        box.bounds = CGRect(x: 0, y: 0, width: Self.boxW, height: Self.boxH)
        box.position = .zero
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: Self.boxW, height: Self.boxH) }

    func update(pose: PetPose, animated: Bool) {
        let changed = pose != self.pose || built == nil
        if changed {
            stop(); playing = false
            self.pose = pose
            build()
        }
        self.animated = animated
        refresh()
        if changed, animated, !MotionGate.suspended, window != nil { bounce() }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let u = min(bounds.width / Self.boxW, bounds.height / Self.boxH)
        pop.bounds = CGRect(x: 0, y: 0, width: Self.boxW * u, height: Self.boxH * u)
        pop.anchorPoint = CGPoint(x: 0.5, y: 0)
        pop.position = CGPoint(x: bounds.midX, y: (bounds.height - Self.boxH * u) / 2)
        box.setAffineTransform(CGAffineTransform(scaleX: u, y: u))
        let scale = window?.backingScaleFactor ?? 2
        for layer in allShapes(box) { layer.contentsScale = scale * max(u, 1) }
        CATransaction.commit()
    }

    private func allShapes(_ root: CALayer) -> [CALayer] { (root.sublayers ?? []).flatMap { [$0] + allShapes($0) } }

    // MARK: Drawing

    private func flip(_ path: CGPath) -> CGPath {
        var t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: Self.boxH)
        return path.copy(using: &t) ?? path
    }
    private func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
        flip(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
    }
    private func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGPath {
        flip(CGPath(ellipseIn: CGRect(x: x, y: y, width: w, height: h), transform: nil))
    }
    private func stroke(_ points: [CGPoint], control: CGPoint? = nil) -> CGPath {
        let p = CGMutablePath()
        p.move(to: points[0])
        if let control { p.addQuadCurve(to: points[1], control: control) } else { points.dropFirst().forEach { p.addLine(to: $0) } }
        return flip(p)
    }

    private func shape(_ path: CGPath, fill: NSColor?, in parent: CALayer, opacity: Float = 1) -> CAShapeLayer {
        let s = CAShapeLayer()
        s.bounds = CGRect(x: 0, y: 0, width: Self.boxW, height: Self.boxH)
        s.anchorPoint = .zero
        s.position = .zero
        s.path = path
        s.fillColor = fill?.cgColor
        s.opacity = opacity
        parent.addSublayer(s)
        return s
    }

    private func line(_ path: CGPath, color: NSColor, width: CGFloat, in parent: CALayer, opacity: Float = 1) -> CAShapeLayer {
        let s = shape(path, fill: nil, in: parent, opacity: opacity)
        s.strokeColor = color.cgColor
        s.lineWidth = width
        s.lineCap = .round
        s.lineJoin = .round
        return s
    }

    /// A layer that turns about `pivot` (given in the y-down box).
    private func pivoted(_ pivot: CGPoint, in parent: CALayer) -> CALayer {
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: Self.boxW, height: Self.boxH)
        l.anchorPoint = CGPoint(x: pivot.x / Self.boxW, y: (Self.boxH - pivot.y) / Self.boxH)
        l.position = CGPoint(x: pivot.x, y: Self.boxH - pivot.y)
        parent.addSublayer(l)
        return l
    }

    private func build() {
        box.sublayers?.forEach { $0.removeFromSuperlayer() }
        tracks = []
        eyesOpen = []; eyesShut = []; dashes = []
        let p = pose
        let body = PetColors.body, shade = PetColors.shade, ink = PetColors.ink

        // Feet stay put.
        _ = shape(rr(4.4, 15.2, 4.0, 2.8, 1.2), fill: shade, in: box)
        _ = shape(rr(13.6, 15.2, 4.0, 2.8, 1.2), fill: shade, in: box)

        // The body breathes about its feet.
        let torso = pivoted(CGPoint(x: 11, y: 16), in: box)
        _ = shape(rr(6.2, 0.3, 2.6, 4.2, 1.2), fill: body, in: torso)
        _ = shape(rr(13.2, 0.3, 2.6, 4.2, 1.2), fill: body, in: torso)
        _ = shape(rr(4, 2, 14, 14, 4.4), fill: body, in: torso)
        _ = shape(rr(5.6, 2.6, 5.5, 1.1, 0.55), fill: PetColors.light.withAlphaComponent(0.85), in: torso)
        _ = shape(rr(4, 13.2, 14, 2.8, 1.4), fill: shade.withAlphaComponent(0.35), in: torso)
        if PetMotionSpec.breathes(p) {
            let a = CABasicAnimation(keyPath: "transform.scale.y")
            a.fromValue = 1; a.toValue = 1 + PetMotionSpec.breath
            a.duration = PetMotionSpec.breathCycle / 2; a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            tracks.append((torso, "breath", a))
        }

        // Arms: each turns about its shoulder. SwiftUI-style degrees (clockwise positive, as drawn
        // on screen); the layers turn counter-clockwise for a positive angle, so the sign flips.
        let swing = PetMotionSpec.swing(p)
        func arm(_ shoulder: CGPoint, base: Double, sway: Double) {
            let a = pivoted(shoulder, in: torso)
            _ = shape(rr(shoulder.x - 1.4, shoulder.y - 0.4, 2.8, 4.2, 1.4), fill: shade, in: a)
            a.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(-base * .pi / 180)))
            if let swing, sway != 0 {
                let r = CABasicAnimation(keyPath: "transform.rotation.z")
                r.fromValue = -(base - swing.degrees * sway) * .pi / 180
                r.toValue = -(base + swing.degrees * sway) * .pi / 180
                r.duration = swing.cycle / 2; r.autoreverses = true; r.repeatCount = .infinity
                r.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                tracks.append((a, "arm", r))
            }
        }
        let left = CGPoint(x: 3.8, y: 12.4), right = CGPoint(x: 18.2, y: 12.4)
        switch p {
        case .waving: arm(left, base: 0, sway: 0); arm(right, base: -150, sway: 1)
        case .celebrate: arm(left, base: 150, sway: -1); arm(right, base: -150, sway: 1)
        case .alarmed: arm(left, base: 28, sway: 0); arm(right, base: -28, sway: 0)
        case .focused: arm(left, base: -10, sway: -1); arm(right, base: 10, sway: -1)
        case .asleep: arm(left, base: 0, sway: 0); arm(right, base: 0, sway: 0)
        }

        // Eyes.
        let look: CGFloat = PetMotionSpec.looks(p) ? 0.85 : 0
        var open: [CALayer] = [], shut: [CALayer] = []
        for cx: CGFloat in [8, 14] {
            switch p {
            case .asleep:
                _ = line(stroke([CGPoint(x: cx - 1.9, y: 7.6), CGPoint(x: cx + 1.9, y: 7.6)], control: CGPoint(x: cx, y: 9.4)), color: ink, width: 0.9, in: torso)
            case .celebrate:
                _ = line(stroke([CGPoint(x: cx - 1.9, y: 8.0), CGPoint(x: cx + 1.9, y: 8.0)], control: CGPoint(x: cx, y: 5.6)), color: ink, width: 0.95, in: torso)
            case .alarmed:
                _ = shape(oval(cx - 2.4, 4.9, 4.8, 5.4), fill: .white, in: torso)
                _ = shape(oval(cx - 0.9 + look, 6.8, 1.8, 1.8), fill: ink, in: torso)
            case .focused, .waving:
                let eyes = CALayer()
                eyes.bounds = CGRect(x: 0, y: 0, width: Self.boxW, height: Self.boxH); eyes.anchorPoint = .zero; eyes.position = .zero
                torso.addSublayer(eyes)
                _ = shape(oval(cx - 2.0, 5.7, 4.0, 3.6), fill: .white, in: eyes)
                _ = shape(oval(cx - 1.05 + look, 6.4, 2.1, 2.1), fill: ink, in: eyes)
                _ = shape(oval(cx - 0.5 + look, 6.6, 0.7, 0.7), fill: NSColor.white.withAlphaComponent(0.85), in: eyes)
                let lid = CALayer()
                lid.bounds = eyes.bounds; lid.anchorPoint = .zero; lid.position = .zero; lid.opacity = 0
                torso.addSublayer(lid)
                _ = shape(rr(cx - 1.9, 7.1, 3.8, 0.9, 0.45), fill: ink, in: lid)
                open.append(eyes); shut.append(lid)
            }
        }
        if PetMotionSpec.blinks(p) { eyesOpen = open; eyesShut = shut }
        if p == .focused {   // knitted brows
            for (cx, deg) in [(CGFloat(8), 9.0), (CGFloat(14), -9.0)] {
                let b = pivoted(CGPoint(x: cx, y: 4.7), in: torso)
                _ = shape(rr(cx - 2.1, 4.1, 4.2, 1.1, 0.55), fill: shade, in: b)
                b.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(-deg * .pi / 180)))
            }
        }
        // Mouth.
        switch p {
        case .waving: _ = shape(oval(10.1, 10.5, 1.8, 1.5), fill: ink, in: torso)
        case .celebrate:
            let m = CGMutablePath()
            m.move(to: CGPoint(x: 8.3, y: 10.4)); m.addLine(to: CGPoint(x: 13.7, y: 10.4))
            m.addQuadCurve(to: CGPoint(x: 8.3, y: 10.4), control: CGPoint(x: 11, y: 14.2)); m.closeSubpath()
            _ = shape(flip(m), fill: ink, in: torso)
        case .alarmed: _ = shape(oval(9.9, 11.4, 2.2, 3.0), fill: ink, in: torso)
        case .focused: _ = shape(rr(9.9, 11.0, 2.2, 0.9, 0.45), fill: shade, in: torso)
        case .asleep: break
        }

        // Accents sit outside the breathing body.
        switch p {
        case .waving:
            // Three dashes of motion; the middle one and the outer two trade brightness with each wave.
            for (i, y) in [CGFloat(0.9), 3.2, 5.5].enumerated() {
                let d = shape(rr(0.3, y, 1.3, 1.6, 0.65), fill: PetColors.amber, in: box, opacity: i == 1 ? 0.7 : 1)
                dashes.append(d)
            }
        case .alarmed:
            _ = shape(rr(19.9, 0.4, 1.6, 5.2, 0.8), fill: PetColors.red, in: box)
            _ = shape(oval(19.9, 6.9, 1.6, 1.6), fill: PetColors.red, in: box)
        case .celebrate:
            let bits: [(CGPath, NSColor, CGFloat)] = [
                (oval(0.3, 0.4, 1.6, 1.6), PetColors.green, 1), (rr(19.6, 0.2, 1.7, 1.7, 0.4), PetColors.amber, -1),
                (oval(20.0, 4.2, 1.4, 1.4), PetColors.green, 1), (rr(0.4, 8.0, 1.5, 1.5, 0.4), PetColors.amber, -1),
            ]
            for (path, color, dir) in bits {
                let c = shape(path, fill: color, in: box)
                let a = CABasicAnimation(keyPath: "transform.translation.y")
                a.fromValue = 0; a.toValue = -0.5 * dir   // y up in the layer: positive s moves a bit down on screen
                a.duration = 0.25; a.autoreverses = true; a.repeatCount = .infinity
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                tracks.append((c, "confetti", a))
            }
        case .asleep:
            for (x, y, sc) in [(17.6, 0.6, 1.0), (19.4, -0.1, 0.7)] {
                let s = CGFloat(sc) * 2.0
                let pts = [CGPoint(x: x, y: y + 0.4), CGPoint(x: x + s, y: y + 0.4), CGPoint(x: x, y: y + 0.4 + s), CGPoint(x: x + s, y: y + 0.4 + s)]
                _ = line(stroke(pts), color: PetColors.muted, width: 0.55, in: box)
            }
        case .focused: break
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        pop.opacity = p == .asleep ? 0.6 : 1
        CATransaction.commit()
        built = p
        needsLayout = true
    }

    private func bounce() {
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = 1.22; spring.toValue = 1
        spring.mass = 1; spring.stiffness = 220; spring.damping = 11
        spring.duration = spring.settlingDuration
        spring.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: PetMotionSpec.maxFPS, preferred: PetMotionSpec.maxFPS)
        pop.add(spring, forKey: "bounce")
    }

    override func play() {
        let range = CAFrameRateRange(minimum: 15, maximum: PetMotionSpec.maxFPS, preferred: PetMotionSpec.maxFPS)
        for t in tracks where t.layer.animation(forKey: t.key) == nil {
            let a = t.animation.copy() as! CAAnimation
            a.preferredFrameRateRange = range
            t.layer.add(a, forKey: t.key)
        }
        if !eyesOpen.isEmpty, blinkTimer == nil {
            let t = Timer(timeInterval: PetMotionSpec.blinkCycle, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.blink() } }
            t.tolerance = 0.2; RunLoop.main.add(t, forMode: .common); blinkTimer = t
        }
        if !dashes.isEmpty, dashTimer == nil {
            let t = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.flipDashes() } }
            t.tolerance = 0.05; RunLoop.main.add(t, forMode: .common); dashTimer = t
        }
    }

    private func setOpacity(_ layers: [CALayer], _ value: Float) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in layers { l.opacity = value }
        CATransaction.commit()
    }

    private func blink() {
        setOpacity(eyesOpen, 0); setOpacity(eyesShut, 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + PetMotionSpec.blinkFor) { [weak self] in
            guard let self else { return }
            self.setOpacity(self.eyesOpen, 1); self.setOpacity(self.eyesShut, 0)
        }
    }

    private func flipDashes() {
        dashPhase.toggle()
        for (i, d) in dashes.enumerated() { setOpacity([d], (i == 1) != dashPhase ? 0.7 : 1) }
    }

    override func stop() {
        for t in tracks { t.layer.removeAnimation(forKey: t.key) }
        blinkTimer?.invalidate(); blinkTimer = nil
        dashTimer?.invalidate(); dashTimer = nil
        dashPhase = false
        setOpacity(eyesOpen, 1); setOpacity(eyesShut, 0)
        for (i, d) in dashes.enumerated() { setOpacity([d], i == 1 ? 0.7 : 1) }
        pop.removeAnimation(forKey: "bounce")
    }
}

/// The pet, `size` points wide (22 is the closed strip's size; the box is 22 x 18). `animated` off,
/// or Reduce Motion on, is the still pose.
struct PetView: NSViewRepresentable {
    var pose: PetPose
    var size: CGFloat = 22
    var animated = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func height(for size: CGFloat) -> CGFloat { size * PetLayerView.boxH / PetLayerView.boxW }

    func makeNSView(context: Context) -> PetLayerView { PetLayerView(frame: .zero) }
    func updateNSView(_ view: PetLayerView, context: Context) { view.update(pose: pose, animated: animated && !reduceMotion) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PetLayerView, context: Context) -> CGSize? {
        CGSize(width: size, height: Self.height(for: size))
    }
}
