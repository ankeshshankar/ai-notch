import SwiftUI

// The picture of the Code page: a house for every month, and in it a window for every day. Seven floors, Monday on top; from
// left to right the weeks. The more lines of a day, the brighter its window; dark is a day without one.

/// Where the picture's parts stand, in the window's points.
struct CodePlace: Hashable {
    let room: PageRoom
    /// With nothing to list the picture has the whole window.
    let isWhole: Bool
    let floor: CGFloat, ground: CGFloat
    /// From one floor of a house to the next.
    let storey: CGFloat
    init(_ room: PageRoom, isWhole: Bool = false) {
        self.room = room; self.isWhole = isWhole
        storey = room.pick(30, 21) + (room.extra * 0.55 / 7).rounded(.down)
        floor = isWhole ? (room.h * 0.76).rounded() : room.pick(192, 151) + 7 * storey + room.pick(34, 23)
        ground = floor + room.pick(40, 29)
    }
    var water: CGFloat { floor - room.pick(30, 20) }
    /// The names of the weekdays stand before this.
    var x0: CGFloat { room.pad + room.pick(42, 34) }
    var x1: CGFloat { room.w - room.pad }
}

/// The houses and the place of each day's window.
struct CodeHouses: Hashable {
    struct House: Hashable { var id: Int, name: String, added: Int, left: CGFloat, width: CGFloat, from: Int, weeks: Int, glow: Double }
    let place: CodePlace
    private(set) var all: [House] = []
    /// How bright each day is, oldest first.
    let levels: [Double]
    /// From one week to the next, and a window.
    let week: CGFloat, pane: CGSize
    private let side: CGFloat, gap: CGFloat

    init(_ state: CodePageState, place: CodePlace) {
        self.place = place
        let room = place.room, n = CGFloat(max(state.months.count, 1)), weeks = CGFloat(max((state.days.count + 6) / 7, 1))
        side = room.pick(9, 6); gap = room.pick(15, 9)
        week = (place.x1 - place.x0 - (n - 1) * gap - 2 * n * side) / weeks
        pane = CGSize(width: min(week - room.pick(10, 7), place.storey * 1.35), height: place.storey - room.pick(10, 7))
        levels = state.days.map(\.level)
        var x = place.x0
        for m in state.months {
            let width = CGFloat(m.weeks) * week + 2 * side, days = levels[min(m.from * 7, levels.count)..<min((m.from + m.weeks) * 7, levels.count)]
            all.append(House(id: m.id, name: m.name, added: m.added, left: x, width: width, from: m.from, weeks: m.weeks, glow: days.isEmpty ? 0 : days.reduce(0, +) / Double(days.count)))
            x += width + gap
        }
    }
    var roof: CGFloat { place.room.pick(20, 13) }
    /// Under the roof.
    var eaves: CGFloat { place.floor - 7 * place.storey - place.room.pick(14, 10) }

    private func house(ofWeek w: Int) -> House? { all.first { w >= $0.from && w < $0.from + $0.weeks } }
    /// The window of a day, in the window's points.
    func frame(_ day: Int) -> CGRect? {
        guard levels.indices.contains(day), let h = house(ofWeek: day / 7) else { return nil }
        let x = h.left + side + (CGFloat(day / 7 - h.from) + 0.5) * week, y = eaves + place.room.pick(9, 6) + CGFloat(day % 7) * place.storey
        return CGRect(x: x - pane.width / 2, y: y, width: pane.width, height: pane.height)
    }
    /// The day at a point; between two windows it is the nearer one, so there are no gaps.
    func day(at p: CGPoint) -> Int? {
        let top = eaves + place.room.pick(4, 2), row = Int(((p.y - top) / place.storey).rounded(.down))
        guard (0..<7).contains(row), let h = all.first(where: { p.x >= $0.left && p.x < $0.left + $0.width }) else { return nil }
        let day = (h.from + min(max(Int((p.x - h.left - side) / week), 0), h.weeks - 1)) * 7 + row
        return levels.indices.contains(day) ? day : nil
    }
}

/// Sky, sea, quay and the houses, and the one who writes in front of the newest.
struct CodeScene: PageScene {
    struct Look: Hashable { var houses: CodeHouses, isWriting: Bool, sleeper: Bool, isFog: Bool }
    var look: Look
    private var at: CodePlace { look.houses.place }

    /// Walls of stone, brick and wood in turn: the colours stand for nothing.
    private static let bodies = [SIMD3(0.36, 0.37, 0.40), SIMD3(0.44, 0.33, 0.27), SIMD3(0.40, 0.38, 0.33), SIMD3(0.31, 0.37, 0.38)]

    func paint(_ p: inout StreetPicture, _ size: CGSize) {
        let up = DK.bar, room = at.room, floor = at.floor - up, set = look.houses
        p.pageAir(room: room, foot: size.height, water: at.water - up, edge: room.w + 50, lamp: .zero, .off)
        let lit = set.all.filter { $0.glow > 0.02 }
        p.quay(width: size.width, y: floor, foot: size.height, end: room.w + 60, pools: lit.prefix(24).map { (SIMD3($0.left + $0.width / 2, $0.width * 0.5 + 16, min(0.25 + $0.glow * 1.1, 1)), StreetGlow.warm) })
        for h in set.all {
            let body = Self.bodies[h.id % Self.bodies.count]
            p.wall(StreetWall(x: h.left + h.width / 2, width: h.width, eaves: set.eaves - up, foot: floor, roof: set.roof, isFlat: h.weeks == 1, body: body, light: 0.15 + h.glow * 0.5, dim: 0.65 + min(h.glow, 0.35), plain: 0.35))
        }
        for (i, level) in set.levels.enumerated() {
            guard let f = set.frame(i) else { continue }
            let body = Self.bodies[(set.all.first { i / 7 >= $0.from && i / 7 < $0.from + $0.weeks }?.id ?? 0) % Self.bodies.count]
            var pane = StreetPane(x: f.minX, y: f.minY - up, width: f.width, height: f.height)
            pane.body = body; pane.frame = room.pick(1.3, 1)
            // The level is on a log scale; its third power sets the steps apart for the eye.
            pane.light = level > 0 ? 0.09 + 0.89 * level * level * level : 0
            p.window(pane)
        }
        // Beside the last house, over no window.
        if look.isWriting { p.person("code", .works(2), x: at.x1 + room.pick(15, 1), y: floor + room.pick(15, 9), size: room.pick(3.2, 2.1), light: 0.9) }
        if look.sleeper { p.person("code", .sleeps, x: room.w / 2, y: floor + room.pick(5, 4), size: room.pick(4.6, 3.6), light: 0.7) }
        if look.isFog { p.fog(room.w * 0.5, floor - 40, room.w * 0.36, 60, 0.8) }
    }
}
