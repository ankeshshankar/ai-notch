import AppKit
import SwiftUI

// How the pages with a picture over their lists look: their measures, inks, light and small parts. The
// picture runs from the window's top to `gy`; under it the lists stand on a flat, quiet ground. Everything is placed in the
// window's own points, so such a page starts `DK.bar` higher than its room (`PageFrame`).

/// The numbers of one spring: each picture of a page goes from its old ones to its new ones together.
struct PageValues: VectorArithmetic {
    var all: [Double]
    init(_ all: [Double] = []) { self.all = all }
    static let zero = PageValues()
    var magnitudeSquared: Double { all.reduce(0) { $0 + $1 * $1 } }
    mutating func scale(by k: Double) { for i in all.indices { all[i] *= k } }
    private static func each(_ a: PageValues, _ b: PageValues, _ f: (Double, Double) -> Double) -> PageValues {
        PageValues((0..<max(a.all.count, b.all.count)).map { f($0 < a.all.count ? a.all[$0] : 0, $0 < b.all.count ? b.all[$0] : 0) })
    }
    static func + (a: PageValues, b: PageValues) -> PageValues { each(a, b, +) }
    static func - (a: PageValues, b: PageValues) -> PageValues { each(a, b, -) }
}

// MARK: Measures

/// The window a page stands in, and which of its two sizes it takes.
struct PageRoom: Hashable {
    /// The window's size.
    var w: CGFloat, h: CGFloat
    var isBig: Bool
    init(_ size: CGSize) {
        w = max(size.width, 600); h = max(size.height, 400)
        isBig = w >= DashShellSize.big && h >= 780
    }
    func pick(_ big: CGFloat, _ small: CGFloat) -> CGFloat { isBig ? big : small }
    var pad: CGFloat { pick(44, 22) }
    /// What the sky takes of a higher window; the rest goes to the lists.
    var extra: CGFloat { isBig ? min(max(h - 900, -80), 80) : min(max(h - 620, 0), 110) }
    /// The two first columns of lists, and the last with what is left.
    func columns(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat)) -> (a: CGFloat, b: CGFloat, gap: CGFloat, c: CGFloat) {
        let k = isBig ? min(max(w / 1440, 0.82), 1.25) : min(max(w / 980, 1), 1.25), gap = pick(64, 30)
        let x = (pick(a.0, a.1) * k).rounded(), y = (pick(b.0, b.1) * k).rounded()
        return (x, y, gap, max(w - 2 * pad - x - y - 2 * gap, 120))
    }
}

/// Gives a page the whole window: its content is placed in the window's points, under and beside the bar.
struct PageFrame<Content: View>: View {
    @ViewBuilder var content: (PageRoom) -> Content
    var body: some View {
        GeometryReader { g in
            let room = PageRoom(CGSize(width: g.size.width, height: g.size.height + DK.bar))
            ZStack(alignment: .topLeading) { content(room) }.frame(width: g.size.width, height: g.size.height + DK.bar, alignment: .topLeading).offset(y: -DK.bar)
                // Words change at once. Blended from one to the next they are drawn again in every frame, and the movement waits for them.
                .contentTransition(.identity)
        }
    }
}
extension View {
    /// Its top left corner at a point.
    func placed(_ x: CGFloat, _ y: CGFloat) -> some View { offset(x: x, y: y) }
    /// Its top right corner at a point.
    func placedRight(_ x: CGFloat, _ y: CGFloat) -> some View { frame(width: max(x, 1), alignment: .trailing).offset(y: y) }
    /// The middle of its top at a point.
    func placedMiddle(_ x: CGFloat, _ y: CGFloat) -> some View { fixedSize().frame(width: 2).offset(x: x - 1, y: y) }
}

// MARK: Inks and type

/// Words on the picture and on the ground, by night and by day.
enum PageInk {
    private static func ink(_ night: Int, _ day: Int) -> Color {
        func mixed(_ v: Int, _ to: Int) -> NSColor { DK.hex([16, 8, 0].reduce(0) { $0 | (((v >> $1 & 255) + to) / 2) << $1 }) }
        return Color(nsColor: DK.dynamic(light: DK.hex(day), dark: DK.hex(night), lightContrast: mixed(day, 0), darkContrast: mixed(night, 255)))
    }
    static let strong = ink(0xffffff, 0x14171a), row = ink(0xe6e3dd, 0x1f2327), line = ink(0xb3b9be, 0x454d54), label = ink(0xc3c8cc, 0x2f363c)
    static let axis = ink(0x9aa1a8, 0x3c444a), quiet = ink(0x979ea5, 0x565d64), bad = ink(0xff8a86, 0xa02218), need = ink(0xffcb82, 0x8a3f00)
    static let fill = Color(nsColor: DK.inkNS(light: 0.05, dark: 0.05, contrast: 0.06)), track = Color(nsColor: DK.inkNS(light: 0.08, dark: 0.07, contrast: 0.20)), chip = Color(nsColor: DK.inkNS(light: 0.07, dark: 0.09, contrast: 0.10))
    static let bar = ink(0x7c8792, 0x66717b), copy = ink(0x4f5963, 0x9aa3ab)
    /// Words in a band of light, what is long past, and what is part of the row over it.
    static let band = ink(0xaab0b5, 0x363d43), far = ink(0x7d848b, 0x394046), child = ink(0x9aa1a8, 0x4a5157)
}
extension Font {
    static func page(_ size: CGFloat, _ weight: CGFloat = 400) -> Font { StudioFont.system(size, weight).monospacedDigit() }
}

// MARK: Light

/// Flat shapes in the pictures' own light: colours are linear, as in the shaders beside them.
enum PageLight {
    static let warm = SIMD3(1, 0.68, 0.365), past = SIMD3(1, 0.60, 0.28), amber = SIMD3(1, 0.47, 0.075), lantern = SIMD3(1, 0.60, 0.13), red = SIMD3(1, 0.13, 0.075)
    static func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> { a + (b - a) * min(max(t, 0), 1) }

    /// A bar, a slit of light, a mark. `top`: how much lighter it is at its top. `glow`: light on the air around it, by night.
    static func fill(_ c: inout GraphicsContext, _ r: CGRect, _ color: SIMD3<Double>, radius: CGFloat = 1, alpha: Double = 1, top: Double = 0, glow: Double = 0, isDay: Bool) {
        guard r.width > 0, r.height > 0 else { return }
        if glow > 0, !isDay { halo(&c, r, color * glow, radius: radius) }
        let path = Path(roundedRect: r, cornerRadius: min(radius, r.width / 2, r.height / 2))
        if top == 0 { c.fill(path, with: .color(DashLight.color(color, alpha))) } else {
            c.fill(path, with: .linearGradient(across(color, top: top, alpha: alpha), startPoint: CGPoint(x: 0, y: r.minY), endPoint: CGPoint(x: 0, y: r.maxY)))
        }
    }

    /// A colour that is a little lighter at its top and darker at its foot.
    static func across(_ color: SIMD3<Double>, top: Double, alpha: Double = 1) -> Gradient { Gradient(colors: [DashLight.color(color * (1 + 0.5 * top), alpha), DashLight.color(color * (1 - 0.5 * top), alpha)]) }

    private static let steps: [CGFloat] = [0, 0.6, 1.3, 2.1, 3, 4, 5.2, 6.6, 8.2, 10, 12, 14.2, 16.6, 19.2, 22, 25, 28.5, 32]
    /// The light falls off as it does in the shaders; here it is laid down in thin shells, one over the other. They are the
    /// colour at its brightest and see-through: light that only adds would leave black where the picture under it is clear.
    private static func halo(_ c: inout GraphicsContext, _ r: CGRect, _ color: SIMD3<Double>, radius: CGFloat) {
        let most = max(color.x, color.y, color.z)
        guard most > 0 else { return }
        // It ends at nothing, so the outermost shell has no edge.
        let end = Double(steps.last!)
        func light(_ d: Double) -> Double { pow(most * (0.12 * exp(-d / 3.2) + 0.05 * exp(-d / 10)), 1 / 1.6) * (1 - d / end) }
        let hue = color / most, shown = Color(.sRGB, red: pow(hue.x, 1 / 1.6), green: pow(hue.y, 1 / 1.6), blue: pow(hue.z, 1 / 1.6))
        for i in steps.indices.reversed() {
            let d = steps[i], add = light(Double(d)) - (i + 1 < steps.count ? light(Double(steps[i + 1])) : 0)
            guard add > 0.0015 else { continue }
            c.fill(Path(roundedRect: r.insetBy(dx: -d, dy: -d), cornerRadius: radius + d), with: .color(shown.opacity(add)))
        }
    }
}

/// What the lists stand on: opaque, with a light lip where the picture ends.
struct PageGround: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    private static func light(_ isDay: Bool) -> SIMD3<Double> { isDay ? SIMD3(0.80, 0.785, 0.755) : SIMD3(0.0040, 0.0050, 0.0068) }
    static func color(isDay: Bool, isStrong: Bool) -> Color { isStrong ? DK.window : DashLight.color(light(isDay)) }
    var body: some View {
        let day = scheme == .light, ground = Self.light(day)
        let lip = day ? SIMD3(0.95, 0.92, 0.88) * SIMD3(0.55, 0.56, 0.58) * 2.2 * 0.9 : SIMD3(0.150, 0.130, 0.115) * SIMD3(0.034, 0.040, 0.056) * 2.2
        VStack(spacing: 0) {
            DashLight.color(lip).frame(height: 2)
            LinearGradient(colors: [DashLight.color(ground * (day ? 0.94 : 0.72)), DashLight.color(ground)], startPoint: .top, endPoint: .bottom).frame(height: 5)
            Self.color(isDay: day, isStrong: contrast == .increased)
        }
        .accessibilityHidden(true)
    }
}

/// By day the boards of the quay would run through the words on it: there it is one plain colour.
struct PageCalm: View {
    let room: PageRoom, top: CGFloat, width: CGFloat, height: CGFloat
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if scheme == .light { DashLight.color(SIMD3(0.475, 0.455, 0.43), 0.86).frame(width: max(width, 0), height: height).placed(0, top).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

// MARK: Parts

/// A list's name, a quiet note after it, and what it comes to at its right.
struct PageHeading: View {
    let title: String
    var note = ""
    var total: String?
    let isBig: Bool
    /// How wide a note is, and what a heading leaves for it. The next heavier weight is measured, so there is a little to spare.
    static func noteWidth(_ note: String, isBig: Bool) -> CGFloat { DKFit.width(note, isBig ? 12.5 : 11.5, .medium) }
    static func noteRoom(_ title: String, total: String, width: CGFloat, isBig: Bool) -> CGFloat {
        let size: CGFloat = isBig ? 13.5 : 12.5
        return width - DKFit.width(title, size, .bold) - DKFit.width(total, size, .semibold) - 3 * 7
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title).font(.page(isBig ? 13.5 : 12.5, 650)).foregroundStyle(PageInk.strong).fixedSize()
            if !note.isEmpty { Text(note).font(.page(isBig ? 12.5 : 11.5, 450)).foregroundStyle(PageInk.quiet).lineLimit(1).layoutPriority(1) }
            Spacer(minLength: 0)
            if let total { Text(total).font(.page(isBig ? 13.5 : 12.5, 600)).foregroundStyle(PageInk.strong).fixedSize() }
        }
        .frame(height: isBig ? 18 : 16).padding(.bottom, isBig ? 11 : 5)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// How long a row is among its neighbours: 3 points high, at the row's foot.
struct PageRowBar: View {
    let share: Double
    let isBig: Bool
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(PageInk.track)
                Capsule().fill(PageInk.bar).frame(width: share > 0 ? max(isBig ? 3 : 2.5, g.size.width * min(share, 1)) : 0)
            }
        }
        .frame(height: isBig ? 3 : 2.5).padding(.bottom, isBig ? 4 : 2).accessibilityHidden(true)
    }
}

/// The lists: they scroll when they must, under the picture, and say so by fading at the foot.
struct PageLists<Above: View, Content: View>: View {
    let room: PageRoom
    let top: CGFloat
    let spacing: CGFloat
    /// What stays free at the window's foot for a line there; nil is the height of one.
    var foot: CGFloat?
    /// What stands over the lists at their whole width, and scrolls with them.
    @ViewBuilder var above: Above
    @ViewBuilder var content: Content
    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 0) {
                above
                HStack(alignment: .top, spacing: spacing) { content }
            }
            .padding(.horizontal, room.pad).padding(.top, room.pick(19, 10)).padding(.bottom, 10).frame(width: room.w, alignment: .topLeading)
        }
        .frame(width: room.w, height: room.lists(top: top, foot: foot))
    }
}
extension PageRoom {
    /// How high the lists are that begin at `top`.
    func lists(top: CGFloat, foot: CGFloat? = nil) -> CGFloat { max(h - top - 7 - (foot ?? pick(38, 28)), 60) }
}

extension PageLists where Above == EmptyView {
    init(room: PageRoom, top: CGFloat, spacing: CGFloat, foot: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.init(room: room, top: top, spacing: spacing, foot: foot, above: { EmptyView() }, content: content)
    }
}

/// The line at the window's foot: where the page's numbers come from.
struct PageFoot: View {
    let text: String
    let isBig: Bool
    var body: some View { Text(text).font(.page(isBig ? 12 : 11.5)).foregroundStyle(PageInk.quiet).lineLimit(1) }
}

// MARK: Pointing

/// What the pointer or the keyboard is on, with its words beside it.
struct PageTag: Equatable {
    var title: String
    var line = ""
    var tone: DKTone?
    /// The middle of its foot (or of its top, where there is no room over it).
    var at: CGPoint
    var isUnder = false
    /// It ends here at the latest, so that it does not lie on names further right.
    var end: CGFloat?
}

/// Shows a tag over the page: after a moment the first time, at once from one thing to the next.
struct PageTagLayer: View {
    let tag: PageTag?
    let width: CGFloat
    @State private var shown: PageTag?
    @Environment(\.dkPicture) private var isPicture
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let t = shown ?? (isPicture ? tag : nil) {
                let card = DashTag(title: t.title, line: t.line, tone: t.tone, most: 14)
                // As wide as its words, and from 340 points on in more lines.
                ViewThatFits(in: .horizontal) { card.fixedSize(); card.frame(width: 340, alignment: .leading).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: 340).fixedSize(horizontal: false, vertical: true)
                    // One layer that fades: without it the words are drawn again in every frame.
                    .compositingGroup()
                    .alignmentGuide(.leading) { d in -max(min(t.at.x - d.width / 2, (t.end ?? width - 8) - d.width), 8) }
                    .alignmentGuide(.top) { d in t.isUnder ? -(t.at.y + 8) : d.height - t.at.y + 8 }
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .animation(.easeOut(duration: 0.12), value: shown == nil)
        .task(id: tag) {
            if tag != nil, shown == nil { try? await Task.sleep(for: .milliseconds(140)); if Task.isCancelled { return } }
            shown = tag
        }
    }
}

/// A press with the mouse gives the focus too, without a ring or a chosen part: those are for the keys.
@MainActor enum PageFocus {
    /// Not a key: by the time a view hears of it, the click itself may be over.
    static var isByMouse: Bool { switch NSApp.currentEvent?.type { case .keyDown, .keyUp: false; default: true } }
}

/// A key that stays down sends itself again and again. What asks before it acts must not take a repeat for the second press.
@MainActor enum HeldKey {
    static var isRepeat: Bool {
        guard let event = NSApp?.currentEvent, event.type == .keyDown else { return false }
        return event.isARepeat
    }
    /// For the button Return presses: a Return held since the step before does not press this one.
    static func once(_ act: @escaping () -> Void) -> () -> Void { { if !isRepeat { act() } } }
}

/// The ring around what the keyboard is on.
extension View {
    func pageRing(_ on: Bool, radius: CGFloat = 8, out: CGFloat = 4, top: CGFloat? = nil, bottom: CGFloat? = nil) -> some View {
        overlay {
            if on {
                RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(DK.ring, lineWidth: 2)
                    .padding(EdgeInsets(top: -(top ?? out), leading: -out, bottom: -(bottom ?? out), trailing: -out)).allowsHitTesting(false)
            }
        }
    }
}
