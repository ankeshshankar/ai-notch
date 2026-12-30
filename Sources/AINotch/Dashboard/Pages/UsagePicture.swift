import DashCore
import NotchCore
import SwiftUI

// The picture of the Usage page: the week's line, here close up as two bands of light, and under it a street on the quay.
// Every day is a house as high as its cost, or as its tokens; a window is a round sum. Today's house is lit, with a floor for every chat.

/// What of the picture the pointer or the keyboard is on.
enum UsageSpot: Hashable { case week, five, spending, day(Int), chat(String), repository(String) }

extension UsageSpot {
    /// For pictures: "week", "five", "spending", the number of a house, or "chat:c1".
    init?(_ words: String) {
        self = words == "week" ? .week : words == "five" ? .five : words == "spending" ? .spending : words.hasPrefix("chat:") ? .chat(String(words.dropFirst(5))) : Int(words).map { .day($0) } ?? .week
    }
}

/// Where the picture's parts stand, in the window's points.
struct UsagePlace: Hashable {
    let room: PageRoom
    /// The line the houses stand on, and the one the lists begin at.
    let floor: CGFloat, ground: CGFloat
    /// The street from its first house to its last.
    let x0: CGFloat, x1: CGFloat

    init(_ room: PageRoom) {
        self.room = room
        floor = room.pick(502, 302) + room.extra; ground = floor + room.pick(58, 46)
        x0 = room.pad + room.pick(48, 40); x1 = room.w - room.pad
    }
    var water: CGFloat { floor - room.pick(30, 20) }
    /// The height of the upper of the two lines.
    var line: CGFloat { room.pick(198, 111) + room.extra * 0.5 }
    /// Where the bands begin at both sides, and how high they are.
    static let side: CGFloat = 20, top: CGFloat = 62
    var band: CGFloat { room.pick(20, 18) }
    var second: CGFloat { Self.top + band + room.pick(7, 6) }
}

/// A floor of today's house: what one chat used.
struct UsageFloor: Hashable, Identifiable {
    var id: String, name: String, amount: Double
    /// In the pictures' own light; nil is what no chat is known for.
    var body: SIMD3<Double>?
    static let plain = SIMD3(0.24, 0.25, 0.265)
    var color: Color { let c = body ?? Self.plain; return Color(.sRGB, red: pow(c.x, 1 / 2.2), green: pow(c.y, 1 / 2.2), blue: pow(c.z, 1 / 2.2)) }
}

/// What the street shows, before it has a size.
struct UsageStreetData: Equatable {
    var bars: [UsagePageState.Bar] = []
    var floors: [UsageFloor] = []
    var isYear = false
    var measure = UsageMeasure.cost

    /// The sum the lower line stands for, and what one window is: two of these lines and a half hold the highest house.
    var scale: (step: Double, unit: Double) {
        let need = max(bars.compactMap(\.amount).max() ?? 0, 1) / 2.5, ten = pow(10, floor(log10(need)))
        let all: [(Double, Double)] = [(1, 0.25), (1.5, 0.5), (2, 0.5), (3, 1), (5, 2.5), (7.5, 2.5), (10, 2.5)]
        let k = all.first { $0.0 * ten >= need * 0.9999 } ?? all[6]
        return (max(k.0 * ten, 1), max(k.1 * ten, 0.25))
    }
}

/// The houses with their sizes.
struct UsageHouses: Equatable {
    struct House: Hashable { var x: CGFloat; var height: CGFloat; var isWeek: Bool; var amount: Double? }
    let place: UsagePlace
    let step: Double, unit: Double
    let measure: UsageMeasure
    /// Points for one dollar, or for one token.
    let point: CGFloat
    let width: CGFloat
    var houses: [House] = []
    /// Today's, or this month's.
    var now: Int?
    var floors: [UsageFloor] = []
    var heights: [Double] = []

    init(_ data: UsageStreetData, place: UsagePlace) {
        self.place = place
        let k = data.scale, n = max(data.bars.count, 1), slot = (place.x1 - place.x0) / CGFloat(n)
        step = k.step; unit = k.unit; measure = data.measure; point = place.line / CGFloat(2 * step)
        width = (min(slot * 0.70, place.room.pick(96, 72)) * 2).rounded() / 2
        for (i, b) in data.bars.enumerated() {
            let x = place.x0 + slot * (CGFloat(i) + 0.5)
            houses.append(House(x: ((x - width / 2) * 2).rounded() / 2 + width / 2, height: CGFloat(b.amount ?? 0) * point, isWeek: b.weight > 0, amount: b.amount))
            if b.weight == 2 { now = i }
        }
        floors = data.floors
        if let now, floors.isEmpty, let sum = houses[now].amount, sum > 0 {
            // A month has no floor for a chat: its windows are the same sums as in the others.
            var left = sum, id = 0
            while left > unit * 0.06, id < 40 { floors.append(UsageFloor(id: "\(id)", name: "", amount: min(unit, left))); left -= unit; id += 1 }
        }
        heights = floors.map { $0.amount * point }
    }
    var slot: CGFloat { (place.x1 - place.x0) / CGFloat(max(houses.count, 1)) }
    var top: CGFloat { houses.map(\.height).max() ?? 0 }
    /// From the wall to a window.
    var margin: CGFloat { min(place.room.pick(7, 5), width * 0.16) }
    /// Where the number over today's house stands, from the roof to its middle.
    var sumLift: CGFloat { place.room.pick(22, 18) }
    /// Where line `k` (1 or 2) ends: before the number over today's house, when it would go through it.
    func lineEnd(_ k: Int) -> CGFloat {
        guard let now, houses[now].amount ?? 0 > 0, abs(place.line * CGFloat(k) / 2 - houses[now].height - sumLift) < 11 else { return place.x1 }
        return houses[now].x - 28
    }
}

/// Sky, sea and quay, with the light of today's house on it.
struct UsageScene: PageScene {
    struct Look: Hashable { var pool: CGFloat?, reach: CGFloat = 0, fog = false }
    let room: PageRoom, floor: CGFloat, water: CGFloat
    var look: Look
    func paint(_ p: inout StreetPicture, _ size: CGSize) {
        let up = DK.bar, y = floor - up
        p.pageAir(room: room, foot: size.height, water: water - up, edge: room.w + 50, lamp: .zero, .off)
        p.quay(width: size.width, y: y, foot: size.height, end: room.w + 60, pools: look.pool.map { [(SIMD3($0, look.reach, 1), StreetGlow.warm)] } ?? [])
        if look.fog { p.fog(room.w * 0.5, y - room.pick(40, 26), room.w * 0.40, room.pick(74, 48), 0.75) }
    }
}

// MARK: The houses

/// The days before today: one picture, drawn when they change.
struct UsagePastHouses: View, Equatable {
    let set: UsageHouses
    @Environment(\.colorSchemeContrast) private var contrast
    nonisolated static func == (a: Self, b: Self) -> Bool { a.set.houses == b.set.houses && a.set.place == b.set.place && a.set.unit == b.set.unit && a.set.now == b.set.now }

    private struct Key: Hashable { var houses: [UsageHouses.House], place: UsagePlace, unit: Double, strong: Bool }
    var body: some View {
        let at = set.place, up = DK.bar, strong = contrast == .increased, all = set.houses.enumerated().filter { $0.offset != set.now && $0.element.height > 0 }.map(\.element)
        StreetStill(key: Key(houses: all, place: at, unit: set.unit, strong: strong), water: at.water - up, isClear: true) { p, _ in
            let floor = at.floor - up, room = at.room, day = p.isDay, unit = CGFloat(set.unit) * set.point, gap = room.pick(8, 6), side = set.margin
            for h in all {
                let body = day ? (h.isWeek ? SIMD3(0.36, 0.39, 0.43) : SIMD3(0.50, 0.54, 0.58)) : h.isWeek ? SIMD3(1.15, 1.15, 1.2) : SIMD3(0.72, 0.95, 1.2)
                p.wall(StreetWall(x: h.x, width: set.width, eaves: floor - h.height, foot: floor, roof: 0, isFlat: true, body: strong ? body * (day ? 0.6 : 1.8) : body, plain: 0.4, quiet: strong ? 0 : day ? 0.35 : 1, quietFrom: floor + 50))
                guard set.width > 10 else { continue }
                var k = 0
                while CGFloat(k) * unit < h.height, k < 60 {
                    let rest = h.height - CGFloat(k) * unit, high = min(unit, rest) - (rest <= unit + room.pick(8, 5) ? max(0, gap - max(0, rest - unit)) : 0)
                    if high >= room.pick(6, 4) {
                        p.window(StreetPane(x: h.x - set.width / 2 + side, y: floor - CGFloat(k) * unit - high + 2, width: set.width - 2 * side, height: high - room.pick(4, 3), light: h.isWeek ? (day ? 0.42 : 0.17) : 0,
                                            color: StreetGlow.past, body: h.isWeek ? SIMD3(0.36, 0.33, 0.30) : SIMD3(0.16, 0.20, 0.26), frame: day ? 1 : 0.5, quiet: 1, back: day ? (h.isWeek ? 0 : 0.25) : h.isWeek ? 0.12 : 0.42))
                    }
                    k += 1
                }
            }
        }
        .frame(width: at.room.w, height: at.ground - up)
        // The windows' own light ends at the walls: over a clear ground it would leave edges.
        .clipShape(Fronts(houses: all, width: set.width, floor: at.floor - up)).offset(y: up)
    }
    private struct Fronts: Shape {
        let houses: [UsageHouses.House], width: CGFloat, floor: CGFloat
        func path(in r: CGRect) -> Path { Path { p in for h in houses { p.addRect(CGRect(x: h.x - width / 2 - 0.5, y: floor - h.height - 1, width: width + 1, height: h.height + 1)) } } }
    }
}

/// Today's house: a floor for every chat in that chat's colour, from the quay up.
struct UsageNowHouse: View, Equatable {
    let set: UsageHouses
    @Environment(\.colorScheme) private var scheme
    nonisolated static func == (a: Self, b: Self) -> Bool { a.set == b.set }

    var body: some View {
        let i = set.now ?? 0, h = set.houses[i], w = set.width, all = storeys, heights = all.map(\.height), total = heights.reduce(0, +), floor = set.place.floor, x = h.x - w / 2, day = scheme == .light, side = set.margin
        ZStack(alignment: .topLeading) {
            Color.clear
            if total > 0.5 {
                Canvas { c, size in
                    let foot = size.height, house = CGRect(x: 40, y: foot - total, width: w, height: total + 1), column = CGRect(x: 40 + side, y: foot - total + 2.5, width: w - 2 * side, height: max(total - 4, 0))
                    if !day { Self.shine(&c, column, 1.7) }
                    PageLight.fill(&c, house, PageLight.warm * (day ? 0.5 : 0.02), radius: 1, isDay: day)
                    var y = foot
                    for (body, k) in all {
                        PageLight.fill(&c, CGRect(x: 40, y: y - k + 0.75, width: w, height: max(1, k - 0.75)), body * (day ? 0.95 : 0.42), radius: 0.5, isDay: day)
                        if k <= 4 { PageLight.fill(&c, CGRect(x: 40 + side, y: y - k + 1.4, width: w - 2 * side, height: max(k - 1.6, 0)), PageLight.warm * 0.6, radius: 0.5, isDay: day) }
                        y -= k
                    }
                    guard !day else { return }
                    c.clip(to: Path(house)); c.blendMode = .plusLighter
                    Self.shine(&c, column, 1)
                }
                .frame(width: w + 80, height: total + 40).offset(x: x - 40, y: floor - total - 40)
                StreetStill(key: Key(heights: heights.map { ($0 * 4).rounded() / 4 }, width: w, bodies: all.map(\.body)), isClear: true) { p, size in
                    var y = size.height
                    for (body, k) in all {
                        if k > 4 { p.window(StreetPane(x: side, y: y - k + 2.5, width: w - 2 * side, height: k - 4, light: 0.92, body: body, frame: 0.6)) }
                        y -= k
                    }
                }
                .frame(width: w, height: max(total, 1)).clipShape(Panes(heights: heights, side: side)).offset(x: x, y: floor - total)
            }
        }
    }
    /// Chats summed up are one floor to point at, with as many windows as a house of that height has.
    private var storeys: [(body: SIMD3<Double>, height: Double)] {
        zip(set.floors, set.heights).flatMap { f, k in
            let n = f.body == nil ? max(1, Int((k / (set.unit * Double(set.point))).rounded())) : 1
            return Array(repeating: (f.body ?? UsageFloor.plain, k / Double(n)), count: n)
        }
    }
    /// The light the windows throw on the walls and into the air, as it falls off in the shaders: over a clear ground their own
    /// would leave edges.
    private static func shine(_ c: inout GraphicsContext, _ r: CGRect, _ strength: Double) {
        func light(_ d: Double) -> Double {
            let t = min(max((d - 5) / 9, 0), 1)
            return pow(0.92 * strength * (0.085 * exp(-d / 3.6) + 0.040 * exp(-d / 11)) * (1 - t * t * (3 - 2 * t)), 1 / 1.5)
        }
        let hue = PageLight.warm, shown = Color(.sRGB, red: pow(hue.x, 1 / 1.5), green: pow(hue.y, 1 / 1.5), blue: pow(hue.z, 1 / 1.5))
        for i in stride(from: 27, through: 0, by: -1) {
            let d = Double(i) / 2
            c.fill(Path(roundedRect: r.insetBy(dx: -d, dy: -d), cornerRadius: d), with: .color(shown.opacity(light(d) - light(d + 0.5))))
        }
    }
    private struct Panes: Shape {
        let heights: [Double], side: CGFloat
        func path(in r: CGRect) -> Path {
            Path { p in
                var y = r.maxY
                for k in heights {
                    if k > 4 { p.addRect(CGRect(x: side - 0.6, y: y - k + 1.9, width: r.width - 2 * side + 1.2, height: k - 2.8)); p.addRect(CGRect(x: side - 2, y: y - 1.5, width: r.width - 2 * side + 4, height: 1.5)) }
                    y -= k
                }
            }
        }
    }
    private struct Key: Hashable { var heights: [Double], width: CGFloat, bodies: [SIMD3<Double>] }
}

/// The street in one frame of a turn: which houses stand there, how far they are out of the quay, and how far today's has grown.
struct UsageTurn {
    let set: UsageHouses
    let rise: Double, grown: Double, sink: CGFloat, sum: Double
    init(now: UsageHouses, before: UsageHouses?, left: Double, numbers: PageValues) {
        let left = min(max(left, 0), 1), isOld = left > 0.5 && before != nil
        rise = left > 0.5 ? (isOld ? (left - 0.5) * 2 : 0) : 1 - left * 2
        set = isOld ? before! : now
        sum = set.heights.reduce(0, +)
        grown = left > 0.001 || sum <= 0 ? 1 : max(numbers.all.first ?? sum, 0) / sum
        sink = (1 - rise) * (set.top + 40)
    }
}

/// The whole street. One spring moves it: `turn` goes from 1 to 0; down to 0.5 the houses before sink into the quay, then these
/// rise. Today's house is drawn once for its new sum and grows to it as a whole.
struct UsageStreet: View, Animatable, Equatable {
    let now: UsageHouses
    let before: UsageHouses?
    var turnGoal = 0.0, turnAt = 0.0
    let ledger: ProductionTurn
    var numbers: PageValues
    nonisolated static func == (a: Self, b: Self) -> Bool { a.turnGoal == b.turnGoal && a.turnAt == b.turnAt && a.numbers == b.numbers && a.now == b.now && a.before == b.before }

    var animatableData: AnimatablePair<Double, PageValues> { get { .init(turnAt, numbers) } set { turnAt = newValue.first; numbers = newValue.second } }

    var body: some View {
        let _ = ledger.left = turnGoal - turnAt
        let turn = UsageTurn(now: now, before: before, left: turnGoal - turnAt, numbers: numbers), set = turn.set, sink = turn.sink, at = set.place
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Color.clear
                UsagePastHouses(set: set).equatable()
                if set.now != nil { UsageNowHouse(set: set).equatable().frame(width: at.room.w, height: at.floor).scaleEffect(y: turn.grown, anchor: .bottom) }
            }
            .frame(width: at.room.w, height: at.floor + sink, alignment: .topLeading).offset(y: sink)
            .frame(width: at.room.w, height: at.floor, alignment: .topLeading).clipped()
            if let i = set.now, let sum = set.houses[i].amount, sum > 0 {
                Text(set.measure.words(sum)).font(.page(13, 600)).foregroundStyle(PageInk.strong).placedMiddle(set.houses[i].x, ((at.floor - turn.sum * turn.grown) * 2).rounded() / 2 - set.sumLift)
                    .compositingGroup().opacity(turn.rise * turn.rise)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// What is pointed at in the street, over it: the pointer does not touch the houses themselves, so they are not drawn again for it.
struct UsageStreetMarks: View, Animatable {
    let now: UsageHouses
    let before: UsageHouses?
    /// The house or the floor under the pointer.
    var over: Int?, lit: String?
    var turnGoal = 0.0, turnAt = 0.0
    var numbers: PageValues
    @Environment(\.colorScheme) private var scheme

    var animatableData: AnimatablePair<Double, PageValues> { get { .init(turnAt, numbers) } set { turnAt = newValue.first; numbers = newValue.second } }

    var body: some View {
        let turn = UsageTurn(now: now, before: before, left: turnGoal - turnAt, numbers: numbers), at = turn.set.place
        ZStack(alignment: .topLeading) {
            Color.clear
            marks(turn.set, turn.set.heights.map { $0 * turn.grown })
        }
        .frame(width: at.room.w, height: at.floor + turn.sink, alignment: .topLeading).offset(y: turn.sink)
        .frame(width: at.room.w, height: at.floor, alignment: .topLeading).clipped()
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// The house or floor that is pointed at is lighter; the other floors step back.
    @ViewBuilder private func marks(_ set: UsageHouses, _ heights: [Double]) -> some View {
        let at = set.place, w = set.width, day = scheme == .light
        if let i = over, set.houses.indices.contains(i), i != set.now, set.houses[i].height > 0 {
            Color.white.opacity(day ? 0.30 : 0.10).frame(width: w, height: set.houses[i].height).placed(set.houses[i].x - w / 2, at.floor - set.houses[i].height).transition(.opacity.animation(.dashSnappy))
        }
        if let lit, let i = set.now, let k = set.floors.firstIndex(where: { $0.id == lit }), heights.indices.contains(k) {
            let under = heights.prefix(k).reduce(0, +), total = heights.reduce(0, +), x = set.houses[i].x - w / 2, veil = day ? Color.white.opacity(0.45) : Color(red: 0.05, green: 0.07, blue: 0.10).opacity(0.58)
            Group {
                veil.frame(width: w, height: under).placed(x, at.floor - under)
                veil.frame(width: w, height: max(total - under - heights[k], 0)).placed(x, at.floor - total)
            }
            .transition(.opacity.animation(.dashSnappy))
        }
    }
}

/// What the street shows and from what it came.
struct UsageStreetState {
    var data: UsageStreetData?, before: UsageStreetData?
    var turnGoal = 0.0
    let ledger = ProductionTurn()
    /// Another range, day, measure or scale turns the houses round; a new number grows in place.
    @MainActor mutating func take(_ next: UsageStreetData) {
        guard let old = data else { data = next; return }
        guard old != next else { return }
        let left = min(max(ledger.left, 0), 1)
        if old.measure != next.measure || old.bars.map(\.id) != next.bars.map(\.id) || old.scale.step != next.scale.step, left <= 0.5 { before = old; turnGoal += old.bars.isEmpty ? 0.5 - left : 1 - 2 * left }
        data = next
    }
}

// MARK: The limits

/// A limit as a band of light: the solid part is what will be left at the reset, the striped part what today's pace still
/// uses. It grows out of the week's line at the top of every page.
struct UsageBand: View, Animatable {
    let isWeek: Bool
    let width: CGFloat, height: CGFloat
    /// From 0 to 1: what is left, what stays, how far it has grown, how sure the number is.
    var left: Double, keep: Double, grow: Double, known: Double
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    static let air: CGFloat = 24

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { .init(.init(left, keep), .init(grow, known)) }
        set { left = newValue.first.first; keep = newValue.first.second; grow = newValue.second.first; known = newValue.second.second }
    }

    static func light(_ left: Double, isWeek: Bool, isDay: Bool) -> SIMD3<Double> {
        isWeek || left <= 0.001 ? DashWeekLight.color(1 - left, isDay: isDay) : isDay ? SIMD3(0.21, 0.24, 0.27) : SIMD3(0.118, 0.142, 0.170)
    }

    /// The light on the air is drawn once, this bright; the band's own brightness is how much of it is seen.
    private var most: Double { isWeek ? 0.7 : 0.03 }

    var body: some View {
        let day = scheme == .light, strong = contrast == .increased, g = isWeek ? grow : 1, h = 3 + (height - 3) * g, w = max(width - 2 * UsagePlace.side, 0)
        let trough = (day ? SIMD3(0.40, 0.43, 0.45) : SIMD3(0.0125, 0.0150, 0.0190)) * (strong ? (day ? 1.25 : 2) : 1), end = w * min(max(left, 0), 1), stay = min(w * max(keep, 0), end)
        let light = Self.light(left, isWeek: isWeek, isDay: day), top = day ? 1.0 : 1.06, foot = day ? 1.0 : 0.84, shape = RoundedRectangle(cornerRadius: 4)
        let glow = light * 0.5 * (isWeek ? 1.4 : 0.25) * known, bright = max(glow.x, glow.y, glow.z)
        let y = Self.air - 1.5 * (1 - g)
        ZStack(alignment: .topLeading) {
            Color.clear
            ZStack {
                shape.fill(across(trough, 1, day ? 1 : 0.65))
                if strong { shape.stroke(PageInk.quiet, lineWidth: 1) }
            }
            .frame(width: w, height: height).scaleEffect(y: h / height, anchor: .top).offset(x: UsagePlace.side, y: y)
            if left > 0.001, known > 0.01, !day {
                let hue = glow / max(bright, 1e-9), color = Color(.sRGB, red: pow(hue.x, 1 / 1.6), green: pow(hue.y, 1 / 1.6), blue: pow(hue.z, 1 / 1.6))
                color.frame(width: w + 2 * Self.air, height: height + 2 * Self.air).mask(UsageBandGlow(height: height, most: most, end: end))
                    .opacity(pow(bright / most, 1 / 1.6)).scaleEffect(y: (h + 2 * Self.air) / (height + 2 * Self.air), anchor: UnitPoint(x: 0.5, y: 0.5))
                    .offset(x: UsagePlace.side - Self.air, y: (h - height) / 2 - 1.5 * (1 - g))
            }
            ZStack(alignment: .topLeading) {
                Color.clear
                if left > 0.001, known > 0.01 {
                    across(light, top, foot).frame(width: stay).opacity(known)
                    if end - stay > 0.5 {
                        across(PageLight.mix(trough, light, day ? 0.58 : 0.34), top, foot).frame(width: end - stay).offset(x: stay).opacity(known)
                        across(PageLight.mix(trough, light, day ? 0.82 : 0.58), top, foot).frame(width: w).mask(UsageBandStripes(width: w, height: height).equatable())
                            .offset(x: -stay).frame(width: end - stay, alignment: .leading).clipped().offset(x: stay).opacity(known)
                    }
                } else if left <= 0.001, known > 0.01 {
                    // Used up: nothing is lit but a thin red edge.
                    shape.strokeBorder(DashLight.color(PageLight.red * (day ? 0.62 : 0.80)), lineWidth: 1.5)
                }
                // Not known: fog lies in it, and nothing says how much.
                if known < 0.99 { fog(day).opacity(1 - known) }
            }
            .frame(width: w, height: height).clipShape(shape).scaleEffect(y: h / height, anchor: .top).offset(x: UsagePlace.side, y: y)
        }
        // The numbers above are the movement: nothing in here has one of its own.
        .transaction { $0.animation = nil }
        .frame(width: width, height: height + 2 * Self.air, alignment: .topLeading).allowsHitTesting(false).accessibilityHidden(true)
    }
    private func across(_ color: SIMD3<Double>, _ a: Double, _ b: Double) -> LinearGradient { LinearGradient(colors: [DashLight.color(color * a), DashLight.color(color * b)], startPoint: .top, endPoint: .bottom) }
    private func fog(_ day: Bool) -> LinearGradient {
        let fog = day ? Color.white : Color(red: 0.62, green: 0.68, blue: 0.75), alpha = day ? 0.40 : 0.16
        return LinearGradient(stops: [.init(color: fog.opacity(alpha * 0.3), location: 0), .init(color: fog.opacity(alpha), location: 0.22), .init(color: fog.opacity(alpha * 0.55), location: 0.5), .init(color: fog.opacity(alpha), location: 0.74), .init(color: fog.opacity(alpha * 0.2), location: 1)], startPoint: .leading, endPoint: .trailing)
    }
}

/// The stripes of a whole band; the band shows its part of them and gives them their colour.
struct UsageBandStripes: View, Equatable {
    let width: CGFloat, height: CGFloat
    var body: some View {
        Canvas { c, size in
            // They keep their places on the page: 7 points apart, counted from the window's left side.
            var lines = Path(), x = -UsagePlace.side - 7 * (size.height / 7).rounded(.up)
            while x < size.width + size.height {
                lines.move(to: CGPoint(x: x, y: size.height)); lines.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 7
            }
            c.stroke(lines, with: .color(.white), lineWidth: 3.5 * 0.7071)
        }
        .frame(width: width, height: height)
    }
}

/// The light a band throws on the air, white, in three drawings that stay as they are: its left end, its right end, which goes
/// with the band, and what is between them, which is the same all the way and is only pulled out.
struct UsageBandGlow: View {
    let height: CGFloat, most: Double, end: CGFloat
    var body: some View {
        let air = UsageBand.air, cap = UsageBandAir.cap, last = (end * 2).rounded() / 2
        ZStack(alignment: .topLeading) {
            Color.clear
            UsageBandAir(part: .left, height: height, most: most).equatable()
            UsageBandAir(part: .middle, height: height, most: most).equatable().scaleEffect(x: max(last - 2 * cap, 0) / cap, anchor: .leading).offset(x: air + cap)
            UsageBandAir(part: .right, height: height, most: most).equatable().offset(x: max(last - cap, cap) + air)
        }
    }
}
struct UsageBandAir: View, Equatable {
    enum Part { case left, middle, right }
    let part: Part, height: CGFloat, most: Double
    /// How much of the band itself an end holds.
    static let cap: CGFloat = 8
    var body: some View {
        let air = UsageBand.air, wide = part == .middle ? Self.cap : Self.cap + air
        Canvas { c, size in
            c.clip(to: Path(CGRect(origin: .zero, size: size)))
            let x = part == .left ? air : -200, far = part == .right ? Self.cap : size.width + 200
            PageLight.fill(&c, CGRect(x: x, y: air, width: far - x, height: height), SIMD3(repeating: most), radius: 4, alpha: 0, glow: 1, isDay: false)
        }
        .frame(width: wide, height: height + 2 * air)
    }
}

/// The sky over the week's thin line, which is the frame's: here the bands take its place.
struct UsageBandSky: View {
    let room: PageRoom
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    static let top: CGFloat = 53
    var body: some View {
        let sky = scheme == .light ? DashLight.day : DashLight.night
        LinearGradient(stops: (0...5).map { i in
            let t = Double(i) / 5, y = Self.top + (DK.bar - Self.top) * t
            return .init(color: contrast == .increased ? DK.window : DashLight.color(sky.top + (sky.low - sky.top) * pow(y / room.h, 1.5)), location: t)
        }, startPoint: .top, endPoint: .bottom)
        .frame(width: room.w, height: DK.bar - Self.top).placed(0, Self.top).accessibilityHidden(true)
    }
}
