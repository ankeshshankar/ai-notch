import AppKit
import QuartzCore

// The closed notch: a line of light under its edge, or a lantern beside it with a short name. Plain layers that move only
// while something changes; Metal has no part in it. The pictures on them are made once, by the same shaders that draw the
// lantern in the room, so one becomes the other without a seam.

/// The pictures the closed notch is made of.
struct StudioClosedArt {
    enum Ink: Int, CaseIterable { case warm, amber, red, green }
    var lines: [Ink: CGImage] = [:]
    var lanterns: [Ink: CGImage] = [:]
    var glows: [Ink: CGImage] = [:]

    /// How far the pictures reach: the line's half length in them and their size, points.
    static let lineHalf = 40.0, line = CGRect(x: -80, y: -9, width: 160, height: 30)
    static let lantern = CGRect(x: -31, y: -15, width: 62, height: 52), glow = CGRect(x: -20, y: -20, width: 40, height: 40)
    static let size = 1.42, hang = 20.4

    static func color(_ ink: Ink, onLight: Bool) -> SIMD3<Double> {
        switch ink {
        case .warm: onLight ? SIMD3(1, 0.40, 0.09) : SIMD3(1, 0.70, 0.40)
        case .amber: StudioLight.amber
        case .red: StudioLight.red
        case .green: SIMD3(0.22, 1, 0.46)
        }
    }

    init?(_ renderer: StudioRenderer, scale: Double, onLight: Bool) {
        func draw(_ box: CGRect, _ fill: (inout StudioFrame, SIMD4<Float>) -> Void) -> CGImage? {
            var frame = StudioFrame()
            frame.begin()
            let size = SIMD2(Float(box.width * scale), Float(box.height * scale))
            frame.alone(org: SIMD4(Float(-box.minX), Float(-box.minY), Float(scale), 0), view: SIMD4(size.x, size.y, 0, 0))
            fill(&frame, SIMD4(Float(box.minX), Float(box.minY), Float(box.width), Float(box.height)))
            return renderer.image(&frame, width: Int(size.x), height: Int(size.y))?.image
        }
        let thick = onLight ? 1.02 : 0.72, free = StudioFrame.free
        for ink in Ink.allCases {
            let color = Self.color(ink, onLight: onLight)
            lines[ink] = draw(Self.line) { $0.prop(.line, $1, free, false, SIMD4(0, 0, Self.lineHalf, thick), SIMD4(1, 0.16, 0, 0), StudioLight.shown(color), .zero) }
            guard ink == .amber || ink == .red else { continue }
            lanterns[ink] = draw(Self.lantern) { $0.prop(.lantern, $1, free, false, SIMD4(0, 0, Self.size, Self.hang), SIMD4(1, 0, 1, 0), color, SIMD3(0, 0, 8)) }
            glows[ink] = draw(Self.glow) { $0.prop(.glow, $1, free, false, SIMD4(0, 0, 14.5, 19), SIMD4(0.34, 0, 0, 0), StudioLight.shown(color), .zero) }
        }
        guard lines.count == 4, lanterns.count == 2, glows.count == 2 else { return nil }
    }

    /// The same signs drawn plainly, for a Mac whose graphics processor cannot be asked.
    init(plain scale: Double, onLight: Bool) {
        func draw(_ box: CGRect, _ fill: (CGContext) -> Void) -> CGImage? {
            guard let c = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.translateBy(x: 0, y: box.height * scale)
            c.scaleBy(x: scale, y: -scale)
            c.translateBy(x: -box.minX, y: -box.minY)
            fill(c)
            return c.makeImage()
        }
        for ink in Ink.allCases {
            let rgb = StudioLight.shown(Self.color(ink, onLight: onLight)), color = CGColor(srgbRed: min(1, rgb.x), green: min(1, rgb.y), blue: min(1, rgb.z), alpha: 1)
            lines[ink] = draw(Self.line) { c in
                c.setFillColor(color)
                c.fill([CGRect(x: -Self.lineHalf, y: -1, width: 2 * Self.lineHalf, height: 2)])
            }
            guard ink == .amber || ink == .red else { continue }
            lanterns[ink] = draw(Self.lantern) { c in
                let y = Self.hang
                c.setStrokeColor(CGColor(gray: 0.45, alpha: 1))
                c.setLineWidth(1)
                c.strokeLineSegments(between: [CGPoint(x: 0, y: -8), CGPoint(x: 0, y: y - 9)])
                c.setFillColor(CGColor(gray: 0.35, alpha: 1))
                c.fill([CGRect(x: -5, y: y - 9, width: 10, height: 2.5), CGRect(x: -6, y: y + 6.5, width: 12, height: 2.5)])
                c.setFillColor(color)
                c.fill([CGRect(x: -4.5, y: y - 6, width: 9, height: 12)])
            }
            glows[ink] = draw(Self.glow) { c in
                guard let fade = CGGradient(colorsSpace: nil, colors: [color.copy(alpha: 0.3)!, color.copy(alpha: 0)!] as CFArray, locations: nil) else { return }
                c.drawRadialGradient(fade, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 19, options: [])
            }
        }
    }
}

@MainActor
final class StudioClosedLayers {
    /// Its zero is the middle of the screen's top edge.
    let root = CALayer()
    var art: StudioClosedArt? { didSet { fill() } }
    private let body = CAShapeLayer(), inside = CALayer(), shape = CAShapeLayer()
    private let line = CALayer(), swing = CALayer()
    private var lines: [StudioClosedArt.Ink: CALayer] = [:], lanterns: [StudioClosedArt.Ink: CALayer] = [:], glows: [StudioClosedArt.Ink: CALayer] = [:]
    private let sign = CATextLayer(), number = CATextLayer()
    private var signText = "", signInk = NSColor.clear, count = 0
    private var shown: StudioEngine.Closed?

    init() {
        body.fillColor = .black
        shape.fillColor = .black
        root.addSublayer(body)
        root.addSublayer(inside)
        inside.mask = shape
        typealias A = StudioClosedArt
        for ink in [A.Ink.warm, .amber, .red, .green] {
            let l = CALayer()
            l.frame = A.line
            lines[ink] = l
            line.addSublayer(l)
        }
        for ink in [A.Ink.amber, .red] {
            let g = CALayer(), l = CALayer()
            g.frame = A.glow.offsetBy(dx: 0, dy: A.hang)
            l.frame = A.lantern
            glows[ink] = g
            lanterns[ink] = l
            swing.addSublayer(g)
            swing.addSublayer(l)
        }
        inside.addSublayer(swing)
        for text in [sign, number] { text.alignmentMode = .left; text.isWrapped = false; inside.addSublayer(text) }
        root.addSublayer(line)
    }

    var scale = 2.0 { didSet { if scale != oldValue { for l in [sign, number] { l.contentsScale = scale } } } }

    private func fill() {
        guard let art else { return }
        for (ink, l) in lines { l.contents = art.lines[ink]; l.contentsGravity = .resize }
        for (ink, l) in lanterns { l.contents = art.lanterns[ink] }
        for (ink, l) in glows { l.contents = art.glows[ink] }
    }

    static func signWidth(_ text: String) -> Double { NSAttributedString(string: text, attributes: [.font: signFont, .kern: -0.05]).size().width.rounded(.up) + 15 }
    private static let signFont = StudioFont.ns(13, 550)
    private static let numberFont: NSFont = {
        let base = StudioFont.ns(13.5, 650)
        return NSFont(descriptor: base.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType, NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector]]]), size: 13.5) ?? base
    }()

    /// Inside a transaction without actions, called only while something changes.
    /// `hardware` is the camera's housing; nil on a screen without one, where the strip is always there.
    func show(_ c: StudioEngine.Closed, sign text: String, ink: NSColor, number n: Int, hardware: (width: Double, height: Double)?, bar: Double) {
        if text != signText || ink != signInk {
            signText = text
            signInk = ink
            sign.string = NSAttributedString(string: text, attributes: [.font: Self.signFont, .kern: -0.05, .foregroundColor: ink])
        }
        if n != count {
            count = n
            number.string = NSAttributedString(string: "\(n)", attributes: [.font: Self.numberFont, .foregroundColor: NSColor(srgbRed: 1, green: 0xd0 / 255, blue: 0x8a / 255, alpha: 1)])
        }
        guard c != shown else { return }
        shown = c
        // Quiet, it is the hardware and nothing else.
        body.isHidden = hardware.map { c.width < $0.width + 0.05 && c.height < $0.height + 0.05 } ?? false
        let path = StudioShape.path(x: c.x, width: c.width, height: c.height, radius: c.radius, flare: c.flare)
        body.path = path
        shape.path = path
        line.isHidden = c.line < 0.004
        line.opacity = Float(c.line)
        line.setAffineTransform(CGAffineTransform(scaleX: c.lineHalf / StudioClosedArt.lineHalf, y: 1).concatenating(CGAffineTransform(translationX: c.lineX, y: c.lineY)))
        // Each colour lies over the one before; what is covered goes away under it.
        let gold = c.gold * (1 - c.green), red = gold * c.red
        func under(_ over: Double) -> Double { min(1, 2 * (1 - over)) }
        lines[.warm]?.opacity = Float(under(max(c.gold, c.green)))
        lines[.amber]?.opacity = Float(c.gold * under(max(c.red, c.green)))
        lines[.red]?.opacity = Float(red)
        lines[.green]?.opacity = Float(c.green)
        swing.isHidden = c.lantern < 0.004
        swing.opacity = Float(c.lantern)
        swing.setAffineTransform(CGAffineTransform(scaleX: c.fit, y: c.fit).rotated(by: c.sway).concatenating(CGAffineTransform(translationX: c.lanternX, y: c.lanternY)))
        for set in [lanterns, glows] {
            set[.amber]?.opacity = Float(under(c.red))
            set[.red]?.opacity = Float(c.red)
        }
        place(sign, Self.signFont, 200, x: c.signX, bar, alpha: c.sign)
        place(number, Self.numberFont, 24, x: c.numberX, bar, alpha: c.number)
    }

    private func place(_ l: CATextLayer, _ font: NSFont, _ width: Double, x: Double, _ bar: Double, alpha: Double) {
        l.isHidden = alpha < 0.01
        l.opacity = Float(alpha)
        let line = font.ascender - font.descender
        l.frame = CGRect(x: x, y: ((bar - 0.5 - line) / 2 * scale).rounded() / scale, width: width, height: (line + 2).rounded(.up))
    }
}

enum StudioShape {
    /// The notch's outline as the shaders draw it (`panelD`): round at the foot, a small curve into the screen's edge at the
    /// top. Its zero is the middle of the screen's top edge, y down.
    static func path(x: Double, width: Double, height: Double, radius r: Double, flare: Double) -> CGPath {
        let p = CGMutablePath(), left = x - width / 2, right = x + width / 2, steps = 10
        // A quarter of |x|^2.5 + |y|^2.5 = r^2.5, from the side to the foot.
        func corner(_ cx: Double, _ side: Double, _ i: Int) -> CGPoint {
            let a = Double(i) / Double(steps) * .pi / 2
            return CGPoint(x: cx + side * r * pow(cos(a), 0.8), y: height - r + r * pow(sin(a), 0.8))
        }
        p.move(to: CGPoint(x: left - flare, y: -1))
        p.addLine(to: CGPoint(x: left - flare, y: 0))
        if flare > 0.1 { p.addArc(center: CGPoint(x: left - flare, y: flare), radius: flare, startAngle: -.pi / 2, endAngle: 0, clockwise: false) }
        for i in 0...steps { p.addLine(to: corner(left + r, -1, i)) }
        for i in (0...steps).reversed() { p.addLine(to: corner(right - r, 1, i)) }
        if flare > 0.1 { p.addArc(center: CGPoint(x: right + flare, y: flare), radius: flare, startAngle: .pi, endAngle: .pi * 1.5, clockwise: false) }
        p.addLine(to: CGPoint(x: right + flare, y: 0))
        p.addLine(to: CGPoint(x: right + flare, y: -1))
        p.closeSubpath()
        return p
    }
}
