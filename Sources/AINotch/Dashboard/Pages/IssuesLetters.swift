import DashCore
import SwiftUI

// The letters on the counter. A letter is drawn twice, in the dark and in the lamp's light; the light that falls on it
// is how much of the second one shows, so a lamp that moves on redraws nothing.

/// What the pointer and the keys are at. The page keeps one; rows and letters get only what is about them.
@MainActor final class IssuesTouch: ObservableObject {
    /// Under the pointer, on the counter or in a list.
    @Published var over: String?
    /// The pointer is on the counter, so the card shows; else what is under it is a row.
    @Published var isOnCounter = false
    var isOnList: Bool { over != nil && !isOnCounter }
    /// Put in the light by a click or a key. Nil: the one to start next.
    @Published var picked: String?
    /// The space bar asked for the card.
    @Published var card = false
    var open: (URL) -> Void = { _ in }

    /// A click on a letter puts it in the light, a second one takes it out again.
    func toggle(_ id: String?) { card = false; picked = id == picked ? nil : id }
}

/// The light on the counter, the same sums the picture is made with.
enum IssuesLight {
    static let warm = SIMD3(1, 0.68, 0.365), amber = SIMD3(1, 0.47, 0.075)
    static let night = SIMD3(0.034, 0.040, 0.056), day = SIMD3(0.55, 0.56, 0.58)
    static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
    /// A lamp with a shade that hangs `up` above, seen `dx` to the side.
    static func lamp(_ dx: Double, _ up: Double, reach: Double) -> Double {
        let d = (dx * dx + up * up).squareRoot()
        return smooth(0.30, 0.86, up / max(d, 0.001)) / (1 + 4 * d * d / (reach * reach))
    }
    /// Of the lamp over the chosen letter: 1 on that letter itself.
    static func chosen(_ dx: Double, _ plan: IssuesPlan) -> Double {
        let up = plan.isBig ? 135.0 : 86, reach = plan.isBig ? 150.0 : 100
        return lamp(dx, up, reach: reach) / lamp(0, up, reach: reach)
    }
    /// Out of the lit windows, on a letter in front of them.
    static func windows(at x: Double, _ letters: [IssuesLetter], _ plan: IssuesPlan) -> SIMD3<Double> {
        let up = plan.isBig ? 30.0 : 28, reach = plan.isBig ? 80.0 : 56
        return letters.reduce(into: SIMD3<Double>.zero) { sum, l in
            guard let doing = l.doing, abs(l.x - x) < reach * 3 else { return }
            sum += (doing == .waiting ? amber * 0.35 : warm * 0.525) * lamp(l.x - x, up, reach: reach)
        }
    }
}

/// Everything about one letter that does not change with the pointer, as a small picture that is drawn once and kept.
/// A `Canvas` would be drawn anew in every frame in which its letter rises or gets lighter, and the page would wait for it.
private struct IssuesFace: View, Equatable {
    struct Key: Hashable {
        var shape: IssuesLetter.Shape, tilt: Double, size: Double, isDay: Bool
        /// The light of the windows on it, in steps, and whether the lamp is on it.
        var windows: SIMD3<Double>, isLit: Bool
        /// Pixels for a point.
        var fine: Double
    }
    var key: Key

    static func box(_ size: Double) -> CGSize { CGSize(width: (29 * size).rounded(.up), height: (27 * size).rounded(.up)) }

    var body: some View {
        let box = Self.box(key.size)
        if let picture = IssuesFaces.picture(key) { Image(decorative: picture, scale: 1).resizable().interpolation(.high).frame(width: box.width, height: box.height) }
    }
}

/// The letters drawn so far.
@MainActor private enum IssuesFaces {
    private static var kept: [IssuesFace.Key: CGImage] = [:]

    static func picture(_ key: IssuesFace.Key) -> CGImage? {
        if let k = kept[key] { return k }
        let box = IssuesFace.box(key.size)
        guard let g = CGContext(data: nil, width: Int(box.width * key.fine), height: Int(box.height * key.fine), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let isOld = key.shape == .old, isDay = key.isDay
        var light = key.windows * 0.96 + (isOld ? (isDay ? SIMD3(repeating: 0.95) : SIMD3(0.26, 0.265, 0.28)) : isDay ? SIMD3(repeating: 0.95) : SIMD3(0.396, 0.347, 0.296))
        if key.isLit { light += isDay ? IssuesLight.warm * 0.16 + 0.22 : IssuesLight.warm * 0.41 + 0.115 }
        if key.shape == .checked { light *= 0.88 }
        // From the top left, as everything on the page.
        g.translateBy(x: 0, y: box.height * key.fine); g.scaleBy(x: key.fine, y: -key.fine)
        g.translateBy(x: box.width / 2, y: box.height - key.size)
        g.rotate(by: key.tilt + (isOld ? 0.05 : 0))
        let z = isOld ? key.size * 1.18 : key.size
        if isOld { g.translateBy(x: 0, y: -2) }
        g.scaleBy(x: z, y: z)
        draw(g, key.shape, light, isDay: isDay)
        guard let picture = g.makeImage() else { return nil }
        // Every size of the window has its own: none of the old ones is needed again.
        if kept.count > 400 { kept = [:] }
        kept[key] = picture
        return picture
    }

    private static let paper = SIMD3(0.70, 0.64, 0.53), sheet = SIMD3(0.86, 0.83, 0.76), ink = SIMD3(0.34, 0.29, 0.22), green = SIMD3(0.10, 0.42, 0.24)

    /// Its foot at zero, 24 wide.
    private static func draw(_ g: CGContext, _ shape: IssuesLetter.Shape, _ light: SIMD3<Double>, isDay: Bool) {
        func raw(_ x: SIMD3<Double>, _ a: Double = 1) -> CGColor { let e = DashLight.enc(x); return CGColor(srgbRed: e.x, green: e.y, blue: e.z, alpha: a) }
        func c(_ x: SIMD3<Double>, _ a: Double = 1) -> CGColor { raw(x * light, a) }
        func fill(_ p: CGPath, _ c: CGColor) { g.setFillColor(c); g.addPath(p); g.fillPath() }
        /// Lit from above: a little lighter at its top edge.
        func body(_ p: CGPath, _ x: SIMD3<Double>, _ top: Double, _ foot: Double) {
            g.saveGState(); g.addPath(p); g.clip()
            if let fade = CGGradient(colorsSpace: g.colorSpace, colors: [raw(x * light * 1.05), raw(x * light * 0.93)] as CFArray, locations: nil) {
                g.drawLinearGradient(fade, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: foot), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            g.restoreGState()
        }
        func stroke(_ p: CGPath, _ c: CGColor, _ wide: Double, inside: CGPath? = nil, round: Bool = false) {
            g.saveGState()
            if let inside { g.addPath(inside); g.clip() }
            g.setStrokeColor(c); g.setLineWidth(wide); g.setLineCap(round ? .round : .butt); g.setLineJoin(round ? .round : .miter)
            g.addPath(p); g.strokePath(); g.restoreGState()
        }
        func line(_ points: (Double, Double)...) -> CGPath { let p = CGMutablePath(); p.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) }); return p }
        func rounded(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> CGPath { CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil) }
        func dot(_ x: Double, _ y: Double, _ r: Double) -> CGPath { CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil) }
        let enough = pointwiseMax(light, SIMD3(repeating: 0.35))

        if shape == .old {
            let paper = rounded(-9.6, -11.4, 19.2, 11.6, 0.7)
            body(paper, Self.paper * SIMD3(0.92, 0.92, 0.94), -11.4, 0.2)
            stroke(line((-9.6, -5.25), (0, -11.2), (9.6, -5.25)), c(SIMD3(0.36, 0.31, 0.24), 0.9), 0.5, inside: paper)
            fill(dot(0, -5.4, 1.55), raw(SIMD3(0.52, 0.16, 0.12) * enough))
            return
        }
        let front = rounded(-12, -14.8, 24, 14.8, 0.8)
        let isOpen = switch shape { case .open, .sealed: true; default: false }
        if isOpen {
            fill(line((-11.8, -14.4), (0, -22), (11.8, -14.4)), c(Self.paper * 0.60))
            let up = shape == .open ? 17.6 : 17.4, paper = rounded(-9.6, -up - 5, 19.2, 16, 0.6)
            body(paper, Self.sheet, -up - 5, -up + 11)
            if isDay { stroke(paper, c(Self.ink, 0.5), 0.3) }
            for i in 0..<2 {
                let half = 5.6 - 1.2 * Double(i), x = -1.2 - 1.2 * Double(i), y = -up - 2.4 + 2.5 * Double(i)
                fill(rounded(x - half, y - 0.36, 2 * half, 0.72, 0.36), c(Self.ink * 1.2, 0.6))
            }
        }
        body(front, Self.paper, -14.8, 0)
        if isOpen { stroke(line((-12, -14.8), (0, -7.6), (12, -14.8)), c(Self.ink, 0.75), 0.48, inside: front) }
        else { stroke(line((-12, -7.36), (0, -14.6), (12, -7.36)), c(Self.ink, 0.9), 0.52, inside: front) }
        if case .sealed(let set, let ask) = shape {
            let n = min(ask, 4)
            for i in 0..<n {
                let x = (Double(i) - Double(n - 1) / 2) * 5.4
                if i < set { fill(dot(x, -3.6, 2), raw(Self.green * enough)) } else { stroke(dot(x, -3.6, 1.72), c(Self.paper * 0.45), 0.55) }
            }
        }
        if shape == .checked { stroke(line((-2.4, -4.5), (-0.7, -2.7), (2.7, -6.6)), raw(Self.green * enough), 1.1, round: true) }
    }
}

/// One letter where it stands. It is under the pointer, chosen, or neither.
private struct IssuesLetterView: View, Equatable {
    let letter: IssuesLetter
    let plan: IssuesPlan
    let isDay: Bool
    let windows: SIMD3<Double>
    /// The lamp's light on it, 0 to 1.
    let light: Double
    let isOver: Bool, isChosen: Bool, isUp: Bool
    /// Another one is chosen.
    let isBack: Bool

    /// Pixels for a point on this screen.
    let pixels: Double

    /// The one that is up stands a little larger, so it is drawn finer.
    private func face(_ isLit: Bool) -> some View { IssuesFace(key: .init(shape: letter.shape, tilt: letter.tilt, size: plan.size, isDay: isDay, windows: windows, isLit: isLit, fine: isUp ? 2 * pixels : pixels)).equatable() }
    var body: some View {
        let box = IssuesFace.box(plan.size)
        ZStack {
            ZStack {
                face(false)
                face(true).opacity(min(1, light * 0.8 + (isChosen ? 0.2 : 0) + (isOver ? 0.42 : 0)))
            }
            .id(letter.shape).transition(.opacity.animation(.easeInOut(duration: 0.15)))
        }
        // The others step back while one is up.
        .opacity(isBack ? 0.9 : 1)
        .frame(width: box.width, height: box.height)
        .scaleEffect(isUp ? 1.12 : 1, anchor: UnitPoint(x: 0.5, y: 1 - plan.size / box.height))
        .offset(y: isUp ? -plan.lift : isOver ? -3 : 0)
        .animation(.dashSnappy, value: isOver)
        .animation(.dashSnappy, value: isChosen)
        .animation(.dashSnappy, value: isUp)
        .animation(.dashSnappy, value: isBack)
        .animation(.dashSnappy, value: light)
        .animation(.easeInOut(duration: 0.15), value: letter.shape)
        .position(x: letter.x, y: plan.counter - 1 + plan.size - box.height / 2)
        .animation(DashStageMotion.turn, value: letter.spot)
    }
}

/// All letters, the glow behind the chosen one and the numbers of those that find no room.
struct IssuesLetters: View {
    let letters: [IssuesLetter]
    let more: [(x: Double, count: Int)]
    let plan: IssuesPlan
    /// The one in the light, and whether somebody put it there.
    let chosen: String?, isPicked: Bool
    let over: String?
    /// Letters that the keys can reach show where they are.
    let isFocused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var pixels

    var body: some View {
        let isDay = scheme == .light, at = letters.first { $0.id == chosen }
        ZStack(alignment: .topLeading) {
            if let at, !isDay {
                Ellipse().fill(RadialGradient(colors: [Self.glow.opacity(0.27), Self.glow.opacity(0.10), Self.glow.opacity(0)], center: .center, startRadius: 0, endRadius: plan.isBig ? 40 : 28))
                    .frame(width: plan.isBig ? 80 : 56, height: plan.isBig ? 80 : 56).scaleEffect(y: 0.95)
                    .position(x: at.x, y: plan.counter - 9 * plan.size - (isPicked ? plan.lift : 0))
                    .animation(.dashSnappy, value: at.id).animation(.dashSnappy, value: isPicked)
            }
            ForEach(letters) { l in
                IssuesLetterView(letter: l, plan: plan, isDay: isDay, windows: Self.step(IssuesLight.windows(at: l.x, letters, plan)), light: at.map { IssuesLight.chosen(l.x - $0.x, plan) } ?? 0,
                                 isOver: over == l.id, isChosen: chosen == l.id, isUp: isPicked && chosen == l.id, isBack: isPicked && chosen != l.id, pixels: pixels)
                    .equatable()
                    .transition(.opacity)
            }
            ForEach(more, id: \.x) { m in
                Text("+\(m.count)").font(StudioFont.system(plan.isBig ? 12 : 11.5, 600).monospacedDigit()).foregroundStyle(isDay ? Color(white: 0.2) : Color(white: 0.80))
                    .fixedSize().position(x: m.x, y: plan.counter - 8 * plan.size)
            }
            if isFocused, let at {
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(DK.ring, lineWidth: 2)
                    .frame(width: 30 * plan.size, height: 27 * plan.size)
                    .position(x: at.x, y: plan.counter - 11 * plan.size - (isPicked ? plan.lift : 0))
            }
        }
        .animation(DashStageMotion.turn, value: letters.map(\.id))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
    private static let glow = Color(.sRGB, red: 1, green: 0.80, blue: 0.58)
    /// Light in steps of a hundredth: a drawing is not made anew for less.
    private static func step(_ c: SIMD3<Double>) -> SIMD3<Double> { (c * 100).rounded(.toNearestOrAwayFromZero) / 100 }
}

/// What the pointer, the keys and VoiceOver find on the counter: each letter has all its room.
struct IssuesReach: View {
    let letters: [IssuesLetter]
    let plan: IssuesPlan
    let chosen: String?
    let touch: IssuesTouch
    let open: (String) -> Void

    var body: some View {
        let top = plan.counter - 34 * plan.size
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    var hit: String?
                    if case .active(let at) = phase { hit = letter(at)?.id }
                    if touch.over != hit { touch.over = hit }
                    if touch.isOnCounter != (hit != nil) { touch.isOnCounter = hit != nil }
                }
                .gesture(SpatialTapGesture().onEnded { tap in touch.toggle(letter(tap.location)?.id) })
                .accessibilityHidden(true)
            // Words for VoiceOver, one for each letter. A pick changes two of them, so only those are made again.
            ForEach(letters) { l in IssuesSpoken(letter: l, plan: plan, isChosen: chosen == l.id, touch: touch, open: open).equatable() }
        }
        .frame(width: plan.width, height: 34 * plan.size)
        .offset(y: top)
    }
    private func letter(_ at: CGPoint) -> IssuesLetter? {
        // The nearest one whose room it is in: they stand closer together when there are many.
        letters.filter { abs($0.x - at.x) <= $0.slot / 2 }.min { abs($0.x - at.x) < abs($1.x - at.x) }
    }
}

/// One letter as VoiceOver reads it.
private struct IssuesSpoken: View, Equatable {
    let letter: IssuesLetter, plan: IssuesPlan
    let isChosen: Bool
    let touch: IssuesTouch
    let open: (String) -> Void
    nonisolated static func == (a: Self, b: Self) -> Bool { a.letter == b.letter && a.plan == b.plan && a.isChosen == b.isChosen && a.touch === b.touch }
    var body: some View {
        Color.clear.frame(width: letter.slot, height: 34 * plan.size).position(x: letter.x, y: 17 * plan.size)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("\(letter.card.title). \(letter.card.place). \(letter.card.note)")
            .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityHint("Shows it at the top left")
            .accessibilityAction { touch.toggle(letter.id) }
            .accessibilityAction(named: "Open in Linear") { open(letter.id) }
    }
}

/// The card over the letter under the pointer.
struct IssuesCard: View {
    let letter: IssuesLetter
    let plan: IssuesPlan
    let isUp: Bool
    @State private var size = CGSize.zero

    var body: some View {
        let c = letter.card, foot = plan.counter - top * plan.size - (isUp ? plan.lift + 2 * plan.size : 3) - 8
        let above = foot - size.height, y = above < 4 ? plan.counter + 6 : above
        DashTag(title: c.title, line: [c.place, c.note].filter { !$0.isEmpty }.joined(separator: "\n"), tone: c.tone)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .frame(width: 320, alignment: .topLeading)
            .offset(x: min(max(letter.x - size.width / 2, 14), plan.width - size.width - 14), y: y)
            .opacity(size == .zero ? 0 : 1)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
    /// What it stands above: the letter, or the face of who is at it.
    private var top: Double {
        if letter.doing != nil { return 44 }
        switch letter.shape { case .closed, .checked, .old: return 16; default: return 24 }
    }
}
