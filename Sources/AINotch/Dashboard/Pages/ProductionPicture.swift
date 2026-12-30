import BoardCore
import DashCore
import NotchCore
import SwiftUI

// The picture of the Production page: the quay at night. The errors are bars that stand on it, the lighthouse has a window
// for every monitor, and its lamp says how production is. While an alert is open the host stands there with a red lantern.

/// Where the picture's parts stand, in the window's points.
struct ProductionPlace: Hashable {
    let room: PageRoom
    /// The line the bars stand on, and the one the lists begin at.
    let floor: CGFloat, ground: CGFloat
    /// The right end of the bars.
    let end: CGFloat
    /// The lighthouse: its middle, half its foot, the height of its lamp.
    let tower: CGFloat, half: CGFloat, lamp: CGFloat
    /// The size of the host.
    let host: CGFloat

    init(_ room: PageRoom) {
        self.room = room
        floor = room.pick(548, 342) + room.extra; ground = floor + room.pick(46, 38)
        end = room.w - room.pick(310, 244); tower = room.w - room.pick(178, 146)
        half = room.pick(47, 30); lamp = room.pick(126, 103); host = room.pick(4.6, 3.7)
    }
    /// The left end of the bars: they make room for the host.
    func start(_ isAlarm: Bool) -> CGFloat { isAlarm ? room.pick(190, 146) : room.pad }
    var quayEnd: CGFloat { end + room.pick(26, 18) }
    var water: CGFloat { floor - room.pick(30, 20) }
    /// On the quay: the marks of alerts that are over with their word, and under them the times.
    var word: CGFloat { floor + room.pick(0.5, -1) }
    var times: CGFloat { floor + room.pick(18, 14) }
    var hostX: CGFloat { room.pad + room.pick(52, 42) }
    var hostY: CGFloat { floor - 6.4 * host + 2 }
    /// Half the width of the lighthouse at a height.
    func shaft(_ y: CGFloat) -> CGFloat { StreetPicture.shaft(at: y, lampY: lamp, foot: floor + 4, half: half) }

    // The lighthouse's floors, from the top.
    var floorsTop: CGFloat { lamp + room.pick(42, 29) }
    func floorHeight(_ n: Int) -> CGFloat { (floor - room.pick(26, 17) - floorsTop) / CGFloat(max(n, 7)) }
    /// The names beside it.
    var namesX: CGFloat { tower + half + room.pick(14, 10) }
    var namesWidth: CGFloat { room.w - namesX - 8 }
}

/// Sky, sea, quay and lighthouse.
struct ProductionScene: PageScene {
    enum Lamp: Hashable { case well, look, bad, unknown }
    struct Look: Hashable {
        var lamp: Lamp
        /// The host stands on the quay; its lantern is down while alerts are snoozed.
        var hasHost = false, isSnoozed = false
        /// What could not be read.
        var quayFog = false, towerFog = false
    }
    var place: ProductionPlace
    var look: Look

    static func light(_ l: Lamp) -> StreetLamp { switch l { case .well: .white; case .look: .amber; case .bad: .red; case .unknown: .off } }

    func paint(_ p: inout StreetPicture, _ size: CGSize) {
        let at = place, up = DK.bar, lamp = Self.light(look.lamp), floor = at.floor - up, light = CGPoint(x: at.tower, y: at.lamp - up)
        p.pageAir(room: at.room, foot: size.height, water: at.water - up, edge: at.quayEnd, lamp: light, lamp)
        p.lighthouse(x: at.tower, lampY: light.y, foot: floor + 4, half: at.half, lamp: lamp)
        var pools: [(at: SIMD3<Double>, color: SIMD3<Double>)] = []
        if look.hasHost {
            // The lantern's own light is here, under him: in his picture nothing is behind it to fall on.
            let hand = ProductionHost.hand(at, isSnoozed: look.isSnoozed), z = at.host * 0.6
            if !look.isSnoozed { p.lights([StreetPicture.shine(x: hand.x, y: hand.y - up, size: z, color: StreetGlow.red)], ambient: p.ambient) }
            p.glow(x: at.hostX - 8.6 * at.host, y: at.hostY - up + 3 * at.host, reach: at.room.pick(120, 96), strength: p.isDay ? 0.02 : 0.10, color: StreetGlow.red)
            if !look.isSnoozed { pools = [(SIMD3(at.hostX - 20, 60, 0.55), StreetGlow.red)] }
        }
        p.quay(width: size.width, y: floor, foot: size.height, end: at.quayEnd, pools: pools)
        if look.hasHost, !look.isSnoozed {
            let hand = ProductionHost.hand(at, isSnoozed: false), z = at.host * 0.6
            p.glow(x: hand.x, y: hand.y - up + 8.3 * z, reach: z * 27.2, strength: 0.36, color: StreetGlow.red)
        }
        if look.quayFog { p.fog(at.quayEnd * 0.42, floor - at.room.pick(30, 20), at.quayEnd * 0.44, at.room.pick(66, 44), 0.75) }
        if look.towerFog { p.fog(at.tower, (light.y + floor) / 2 - 20, at.half * 2.1, (floor - light.y) * 0.42, 0.85) }
    }
}

/// The host with the red lantern. He comes up from behind the quay and is there only while an alert is open.
struct ProductionHost: View {
    let place: ProductionPlace
    let isSnoozed: Bool
    /// The paw that holds the lantern, in the window's points.
    @MainActor static func hand(_ at: ProductionPlace, isSnoozed: Bool) -> CGPoint {
        let who = StreetPose.still("host", isSnoozed ? .stands : .alarm)
        return CGPoint(x: at.hostX + who.sp.plx.x * at.host, y: at.hostY + who.sp.ply.x * at.host)
    }
    var body: some View {
        let u = place.host, w = 34 * u, h = 24 * u
        StreetStill(key: "\(u) \(isSnoozed)", isClear: true) { p, size in
            let who = StreetPose.still("host", .alarm), red = StreetGlow.red, x = size.width / 2 + 2 * u, y = size.height - place.room.pick(8, 6) - 6.4 * u + 2
            if isSnoozed { who.sp.go(StreetPose(.stands)); who.sp.settle() }
            who.u = u; who.px = x; who.py = y
            let hand = CGPoint(x: x + who.sp.plx.x * u, y: y + who.sp.ply.x * u), amb = p.isDay ? StreetGlow.crewDay : StreetGlow.counterNight
            p.lights(isSnoozed ? [(SIMD4(x - 40 * u, y - 10 * u, 60 * u, 0), red * 0.8)] : [(SIMD4(hand.x, hand.y + 5 * u, 150 * u / 4.6, 1), red * 1.75)], ambient: amb)
            let crew = StreetPicture.crew(who, ambient: amb)
            p.put(.body, x - 14 * u, y - 15 * u, 28 * u, 29 * u, crew: crew)
            p.put(.arms, x - 14 * u, y - 15 * u, 28 * u, 29 * u, crew: crew)
            // Only the lantern: its light on the air is in the picture behind.
            let z = u * 0.6, hang = 8.3 * z
            if !isSnoozed { p.put(.prop, hand.x - z * 12 - hang * 0.6, hand.y - z * 10, z * 24 + hang * 1.2, z * 18 + hang, SIMD4(3, 0, 0, 0), SIMD4(hand.x, hand.y, z, hang), SIMD4(1, 0, 0, 0), SIMD4(red, 0), .zero) }
        }
        .frame(width: w, height: h).placed(place.hostX - w / 2 - 2 * u, place.floor + place.room.pick(8, 6) - h)
    }
}

// MARK: The bars on the quay

/// The chart as heights over the quay.
struct ProductionSteps: Equatable {
    enum Tone: Equatable { case quiet, over, now }
    var heights: [Double] = [], tones: [Tone] = []
    /// The dashed line, or 0 where it is not drawn.
    var limit = 0.0
    /// The newest release: its place from 0 to 1 and how high its line goes. Below 0 there is none.
    var release = -1.0, releaseHeight = 0.0
    /// Alerts that are over: from, to.
    var past: [SIMD2<Double>] = []
    /// Points for one per cent, and the height the words over the chart stand on.
    var unit = 1.0, words = 0.0

    init() {}
    init(_ chart: ProductionState.Chart, past: [ProductionState.Past], place: ProductionPlace) {
        guard chart.source.hasData, !chart.values.isEmpty else { return }
        let room = place.room, scale = ProductionState.scale(chart.values, limit: chart.limit), more = room.extra * 0.6, line = room.pick(173, 77) + more * 0.6
        let limit = scale.line ? chart.limit : nil, most = max(chart.values.max() ?? 0, 1e-9), length = max(chart.to - chart.from, 1), n = chart.values.count
        unit = min(line / (limit ?? scale.top), (room.pick(196, 101) + more) / most)
        heights = chart.values.map { $0 * unit }
        tones = chart.values.enumerated().map { i, v in chart.limit.map { v > $0 } == true ? .over : i == n - 1 ? .now : .quiet }
        self.limit = (limit ?? 0) * unit
        // The words at the left stand over the bars there.
        let near = heights.prefix(max(1, Int((room.pick(280, 240) / max(place.end - place.start(true), 1) * Double(n)).rounded(.up)))).max() ?? 0
        words = near > self.limit - 4 && limit != nil ? max(near + 8, self.limit) : limit == nil ? max(near + 4, line * 0.55) : self.limit
        if !chart.gaps {
            if let m = chart.marks.last {
                release = min(max((m.at - chart.from) / length, 0), 1)
                let around = heights.suffix(from: max(0, Int(release * Double(n)) - Int((Double(n) * 0.16).rounded(.up)))).max() ?? 0
                releaseHeight = max(room.pick(91, 40), around + 16)
            }
            self.past = past.filter { $0.at >= chart.from && $0.at <= chart.to }.map { SIMD2(($0.at - chart.from) / length, min(($0.at + ($0.lasted ?? 0) - chart.from) / length, 1)) }
        }
    }
    var numbers: PageValues { PageValues([limit, release, releaseHeight] + heights) }
}

/// The bars, the dashed line, the release and the red marks of alerts that are over. One spring moves them all.
/// `turn` goes from 1 to 0: down to 0.5 the bars before sink into the quay, then these rise. `slide` is how many slots they still
/// have to go to the left. Every bar is drawn once, where it ends up; what moves are the finished bars.
struct ProductionBars: View, Animatable, Equatable {
    let steps: ProductionSteps
    let before: ProductionSteps?
    /// How often the bars were turned round: the row that sinks is the one that stood there.
    var turns = 0
    /// Their left end, on its way and where it goes to.
    var from: CGFloat
    let home: CGFloat
    let to: CGFloat, floor: CGFloat, height: CGFloat
    let isBig: Bool
    var turnGoal = 0.0, turnAt = 0.0, slideGoal = 0.0, slideAt = 0.0
    let ledger: ProductionTurn
    var numbers: PageValues
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    /// The pointer and the keys change nothing in here.
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.turnGoal == b.turnGoal && a.turnAt == b.turnAt && a.slideGoal == b.slideGoal && a.slideAt == b.slideAt && a.from == b.from && a.home == b.home && a.to == b.to
            && a.floor == b.floor && a.height == b.height && a.isBig == b.isBig && a.turns == b.turns && a.numbers == b.numbers && a.steps == b.steps && a.before == b.before
    }

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<CGFloat, PageValues>> {
        get { .init(.init(turnAt, slideAt), .init(from, numbers)) }
        set { turnAt = newValue.first.first; slideAt = newValue.first.second; from = newValue.second.first; numbers = newValue.second.second }
    }

    /// What stands there at one moment of a turn, how far it has come up, and how many slots it still has to go.
    struct Moment {
        let set: ProductionSteps
        let isOld: Bool
        let rise: Double, slide: Double
        /// The limit, the release, its height, and the bars, on their way to a new number. A row that turns has its last numbers.
        let all: [Double]
        func height(_ i: Int) -> Double { (i + 3 < all.count ? all[i + 3] : set.heights[i]) * rise }
        var heights: [Double] { all.count == set.heights.count + 3 ? Array(all.dropFirst(3)) : set.heights }
    }
    var left: Double { min(max(turnGoal - turnAt, 0), 1) }
    var moment: Moment {
        let old = left > 0.5 ? before : nil, set = old ?? steps
        return Moment(set: set, isOld: old != nil, rise: left > 0.5 ? (old != nil ? (left - 0.5) * 2 : 0) : 1 - left * 2, slide: old != nil ? 0 : slideGoal - slideAt, all: left > 0.0005 ? set.numbers.all : numbers.all)
    }
    var radius: CGFloat { isBig ? 2 : 1.5 }
    /// One bar at that moment, or nil when there is nothing of it to see.
    func bar(_ i: Int, _ m: Moment) -> CGRect? {
        let st = (to - from) / CGFloat(max(m.set.heights.count, 1)), h = CGFloat(max(2 * m.rise, m.height(i))), x = from + (CGFloat(i) + CGFloat(m.slide)) * st + st * 0.16
        guard h > 0.2, x < to else { return nil }
        return CGRect(x: x, y: floor - h, width: max(st * 0.68, 1.5), height: h)
    }

    private struct Row: Identifiable { let id: Int, set: ProductionSteps, now: [Double], rise: Double, slide: Double }
    /// Both rows are there for the whole turn, so none has to be drawn in the middle of it.
    private func rows(_ m: Moment) -> [Row] {
        guard left > 0.0005, let before else { return [Row(id: turns, set: steps, now: m.isOld ? steps.heights : m.heights, rise: m.isOld ? 0 : m.rise, slide: slideGoal - slideAt)] }
        return [Row(id: turns - 1, set: before, now: before.heights, rise: m.isOld ? m.rise : 0, slide: 0), Row(id: turns, set: steps, now: steps.heights, rise: m.isOld ? 0 : m.rise, slide: slideGoal - slideAt)]
    }

    var body: some View {
        let _ = ledger.left = turnGoal - turnAt
        let m = moment, day = scheme == .light, strong = contrast == .increased, w = to - from, stretch = w / max(to - home, 1), limit = m.all[0], release = m.all[1]
        let st = w / CGFloat(max(m.set.heights.count, 1)), far = CGFloat(m.slide) * st
        ZStack(alignment: .topLeading) {
            Color.clear
            // The line of the release is behind the bars.
            if m.set.release >= 0, release >= 0 {
                DashLight.color(day ? SIMD3(0.20, 0.22, 0.25) : SIMD3(0.42, 0.44, 0.46)).frame(width: 1, height: max(m.all[2], 0)).placed((from + w * release - 0.5 + far).rounded(), floor - m.all[2]).opacity(m.rise)
            }
            ForEach(rows(m)) { r in
                ProductionRow(set: r.set, now: r.now, shown: Int((Double(r.set.heights.count) - r.slide - 0.16).rounded(.up)), from: home, to: to, floor: floor, radius: radius).equatable()
                    .frame(width: to, height: floor, alignment: .topLeading)
                    .scaleEffect(x: stretch, y: max(r.rise, 0.001), anchor: .bottomTrailing).offset(x: CGFloat(r.slide) * w / CGFloat(max(r.set.heights.count, 1))).opacity(r.rise > 0 ? 1 : 0.01)
            }
            if limit > 1 {
                ProductionDash(width: to - home, color: DashLight.color((day ? SIMD3(0.30, 0.33, 0.36) : SIMD3(0.10, 0.115, 0.135)) * (strong ? (day ? 0.4 : 3) : 1), 0.8)).equatable()
                    .scaleEffect(x: stretch, anchor: .trailing).placed(home, floor - limit - 1).opacity(m.rise)
            }
            ForEach(m.set.past.indices, id: \.self) { i in
                let r = Self.past(m.set.past[i], from: from + far, width: w, floor: floor, isBig: isBig)
                RoundedRectangle(cornerRadius: min(radius, r.width / 2, r.height / 2)).fill(DashLight.color(PageLight.red * (day ? 0.50 : 0.42))).frame(width: r.width, height: r.height).placed(r.minX, r.minY).opacity(m.rise)
            }
        }
        // The numbers above are the movement: nothing in here has one of its own.
        .transaction { $0.animation = nil }
        .frame(height: height)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    /// The mark of an alert that is over: under the quay's edge, as wide as it was long.
    static func past(_ p: SIMD2<Double>, from: CGFloat, width: CGFloat, floor: CGFloat, isBig: Bool) -> CGRect {
        CGRect(x: from + width * p.x, y: floor + (isBig ? 5 : 4), width: max(5, width * (p.y - p.x)), height: isBig ? 5 : 4)
    }
    /// Where the word for the marks begins: at the start of their line, or after the marks that lie there. Nil: there is no room.
    static func word(_ marks: [CGRect], wide: CGFloat, from: CGFloat, to: CGFloat) -> CGFloat? {
        var x = from
        for m in marks.sorted(by: { $0.minX < $1.minX }) where m.minX < x + wide + 8 && m.maxX > x - 8 { x = m.maxX + 8 }
        return x + wide <= to ? x : nil
    }
}

/// A row of bars where it ends up. A bar on its way to a new number is stretched, not drawn again.
struct ProductionRow: View, Equatable {
    let set: ProductionSteps
    /// The heights as they are now, and how many bars have come in from the right.
    let now: [Double], shown: Int
    let from: CGFloat, to: CGFloat, floor: CGFloat, radius: CGFloat
    /// To the next half point, so that all of them stand on the same line.
    static func high(_ h: Double) -> CGFloat { (max(2, h) * 2).rounded(.up) / 2 }
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.now == b.now && a.shown == b.shown && a.from == b.from && a.to == b.to && a.floor == b.floor && a.radius == b.radius && a.set.heights == b.set.heights && a.set.tones == b.set.tones
    }

    var body: some View {
        let n = set.heights.count, st = (to - from) / CGFloat(max(n, 1)), wide = max(st * 0.68, 1.5)
        // Red ones last: their light falls on the others.
        let order = set.tones.indices.filter { set.tones[$0] != .over } + set.tones.indices.filter { set.tones[$0] == .over }
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(order, id: \.self) { i in
                let high = Self.high(set.heights[i])
                ProductionBar(tone: set.tones[i], width: wide, height: high, radius: radius).equatable()
                    .scaleEffect(y: max(2, now[i]) / max(2, set.heights[i]), anchor: .bottom)
                    .placed(from + (CGFloat(i) + 0.16) * st, floor - high).opacity(i < shown ? 1 : 0)
            }
        }
    }
}

/// One bar; over the limit it lights the air around it at night.
struct ProductionBar: View, Equatable {
    let tone: ProductionSteps.Tone
    let width: CGFloat, height: CGFloat, radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    nonisolated static func == (a: Self, b: Self) -> Bool { a.tone == b.tone && a.width == b.width && a.height == b.height && a.radius == b.radius }
    private static let air: CGFloat = 32

    var body: some View {
        let day = scheme == .light, color: SIMD3<Double> = switch tone {
        case .over: PageLight.red * (day ? 0.62 : 0.80)
        case .now: day ? SIMD3(0.10, 0.12, 0.14) : SIMD3(0.72, 0.74, 0.74)
        case .quiet: (day ? SIMD3(0.30, 0.36, 0.41) : SIMD3(0.072, 0.092, 0.118)) * (contrast == .increased ? (day ? 0.5 : 2.6) : 1)
        }
        RoundedRectangle(cornerRadius: min(radius, width / 2, height / 2)).fill(LinearGradient(gradient: PageLight.across(color, top: 0.28), startPoint: .top, endPoint: .bottom)).frame(width: width, height: height)
            .background {
                if tone == .over, !day {
                    Canvas { c, _ in PageLight.fill(&c, CGRect(x: Self.air, y: Self.air, width: width, height: height), color, radius: radius, alpha: 0, glow: 1.5, isDay: false) }
                        .frame(width: width + 2 * Self.air, height: height + 2 * Self.air)
                        // Without a group of its own it is drawn again in every frame of a movement.
                        .compositingGroup()
                }
            }
    }
}

/// The dashed line an alert begins at, in the middle of its 2 points.
struct ProductionDash: View, Equatable {
    let width: CGFloat, color: Color
    var body: some View {
        Path { p in p.move(to: CGPoint(x: 0, y: 1)); p.addLine(to: CGPoint(x: width, y: 1)) }.stroke(color, style: StrokeStyle(lineWidth: 1, dash: [4.5, 4.5])).frame(width: width, height: 2)
    }
}

/// The bar that is pointed at: lighter at night, darker by day. It lies over the bars and moves with them.
struct ProductionBarMark: View, Animatable {
    var bars: ProductionBars
    let over: Int?
    @Environment(\.colorScheme) private var scheme

    var animatableData: ProductionBars.AnimatableData { get { bars.animatableData } set { bars.animatableData = newValue } }

    var body: some View {
        let m = bars.moment
        ZStack(alignment: .topLeading) {
            Color.clear
            if let i = over, m.set.heights.indices.contains(i), let r = bars.bar(i, m) {
                let high = ProductionRow.high(r.height)
                RoundedRectangle(cornerRadius: min(bars.radius, r.width / 2, high / 2)).fill(veil(m.set.tones[i])).frame(width: r.width, height: high).placed(r.minX, r.maxY - high)
            }
        }
        .frame(height: bars.height)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private func veil(_ tone: ProductionSteps.Tone) -> Color {
        guard scheme != .light else { return Color.black.opacity(0.27) }
        switch tone { case .quiet: return Color.white.opacity(0.30); case .now: return Color.white.opacity(0.22); case .over: return Color.white.opacity(0.17) }
    }
}

/// How much of a turn is left on the screen, so that a new one begins where the last one is.
final class ProductionTurn { var left = 0.0 }

/// What the bars show and from what they came.
struct ProductionBarsState {
    var chart: ProductionState.Chart?, before: ProductionState.Chart?
    var turnGoal = 0.0, slideGoal = 0.0, turns = 0
    let ledger = ProductionTurn()

    /// Takes the next chart: another range turns the bars round, a new bar moves them on, and a new number grows in place.
    @MainActor mutating func take(_ next: ProductionState.Chart, isNewRange: Bool) {
        let old = chart
        guard let old else { chart = next; return }
        guard old != next else { return }
        let left = min(max(ledger.left, 0), 1)
        if isNewRange || old.values.count != next.values.count || old.source.hasData != next.source.hasData {
            if left <= 0.5 { before = old; turns += 1; turnGoal += old.values.isEmpty ? 0.5 - left : 1 - 2 * left }
        } else if !next.values.isEmpty, left < 0.01 {
            let step = (next.to - next.from) / Double(next.values.count), moved = ((next.to - old.to) / step).rounded()
            if moved > 0, moved < 6, old.values.dropFirst(Int(moved)).elementsEqual(next.values.dropLast(Int(moved)), by: { abs($0 - $1) < 0.05 }) { slideGoal += moved }
        }
        chart = next
    }
}

// MARK: The windows of the lighthouse

/// A floor of the lighthouse for every group of monitors. The largest is at the bottom, so the shaft carries it.
struct ProductionFloors {
    var groups: [ProductionState.Group]
    /// Everything that found no floor of its own.
    static let most = 9

    /// `all`: every group, whatever is searched for.
    init(_ all: [ProductionState.Group]) {
        func isOdd(_ g: ProductionState.Group) -> Bool { g.tone == .failed || g.tone == .waiting }
        var show = all
        if all.count > Self.most {
            show = Array((all.filter(isOdd) + all.filter { !isOdd($0) }).prefix(Self.most - 1))
            let names = Set(show.map(\.name)), rest = all.filter { !names.contains($0.name) }
            let odd = rest.filter(isOdd).count
            groups = show.sorted(by: Self.isAbove) + [ProductionState.Group(name: "\(rest.count) more", monitors: rest.flatMap(\.monitors), tone: rest.contains { $0.tone == .failed } ? .failed : odd > 0 ? .waiting : rest.contains { $0.tone == .idle } ? .idle : .done,
                                                                             word: odd > 0 ? "\(odd) of them not fine" : "all fine")]
        } else { groups = show.sorted(by: Self.isAbove) }
    }
    private static func isAbove(_ a: ProductionState.Group, _ b: ProductionState.Group) -> Bool {
        a.monitors.count != b.monitors.count ? a.monitors.count < b.monitors.count : a.name > b.name
    }
}

struct ProductionWindows: View, Equatable {
    let floors: [ProductionState.Group]
    let place: ProductionPlace
    /// An alert is open: the others' light is lower, so that its red is seen.
    let isAlarm: Bool
    /// The monitors were read lately.
    let isFresh: Bool
    /// The names that match what is searched for; nil shows all.
    let match: Set<String>?
    let over: String?
    @Environment(\.colorScheme) private var scheme

    nonisolated static func == (a: Self, b: Self) -> Bool { a.floors == b.floors && a.place == b.place && a.isAlarm == b.isAlarm && a.isFresh == b.isFresh && a.match == b.match && a.over == b.over }

    var body: some View {
        Canvas { c, _ in
            let day = scheme == .light, big = place.room.isBig, h = place.floorHeight(floors.count), high = min(place.room.pick(17, 10), h * 0.5)
            for red in [false, true] {
                for (k, g) in floors.enumerated() {
                    let y = place.floorsTop + h * CGFloat(k), n = g.monitors.count, room = place.shaft(y) * 2 - place.room.pick(10, 7)
                    let pitch = min(place.room.pick(8, 5), room / CGFloat(max(n, 1))), w = min(place.room.pick(4.4, 2.9), max(pitch * 0.62, 0.5)), x = place.tower - (CGFloat(n - 1) * pitch + w) / 2
                    let dim = match.map { m in g.monitors.contains { m.contains("\($0.id)") } ? 1 : 0.35 } ?? 1.0
                    // In the monitors' own order, so a window keeps its place when it changes.
                    for (i, m) in g.monitors.sorted(by: { $0.id < $1.id }).enumerated() where (m.status == "Alert") == red {
                        let r = CGRect(x: x + CGFloat(i) * pitch, y: y, width: w, height: high)
                        let color: SIMD3<Double>, glow: Double
                        switch m.status {
                        case "Alert": color = PageLight.red * (day ? 0.8 : 1.1); glow = 2.2
                        case "Warn": color = PageLight.amber * (day ? 0.85 : 1.0); glow = 1.1
                        case "OK": color = day ? SIMD3(0.80, 0.50, 0.20) : PageLight.warm * (isAlarm ? 0.36 : 0.52) * (g.name == over ? 1.45 : 1); glow = isAlarm ? (big ? 0.18 : 0.07) : big ? 0.28 : 0.14
                        default: color = day ? SIMD3(0.34, 0.36, 0.38) : SIMD3(0.030, 0.034, 0.042); glow = 0
                        }
                        PageLight.fill(&c, r, color, radius: big ? 1.4 : 1, alpha: dim * (isFresh ? 1 : 0.35), top: 0.25, glow: isFresh && dim == 1 ? glow : 0, isDay: day)
                    }
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension ProductionSpot {
    /// For pictures: the number of a bar, "release", or the name of a floor.
    init?(_ words: String) { self = Int(words).map { .bar($0) } ?? (words == "release" ? .release : .floor(words)) }
}
