import SwiftUI

// The picture of the Background tasks page: a house for every chat, in the colour it has everywhere, and in it a window for
// every task. Lit: it runs. Dark: it ended. Red: it failed. Beside a house where something runs lies a reel, as on Today.

/// Where the picture's parts stand, in the window's points.
struct TasksPlace: Hashable {
    let room: PageRoom
    /// With nothing to list the picture has the whole window.
    let isWhole: Bool
    let floor: CGFloat, ground: CGFloat
    init(_ room: PageRoom, isWhole: Bool) {
        self.room = room; self.isWhole = isWhole
        floor = isWhole ? (room.h * 0.76).rounded() : room.pick(302, 208) + (room.extra * 0.5).rounded()
        ground = floor + room.pick(40, 29)
    }
    var water: CGFloat { floor - room.pick(30, 20) }
    /// Up to here the houses may go: over it stands the headline with its line.
    var sky: CGFloat { room.pick(160, 134) }
}

/// The houses with their places. Each is as wide as its windows need, two or three beside each other; all windows are of one
/// size, the largest with which the highest house stays under the headline.
struct TasksHouses: Hashable {
    struct House: Hashable {
        var house: TasksPageState.House
        /// The middle of the house and its walls; `height` is with the roof.
        var x: CGFloat, left: CGFloat, width: CGFloat, height: CGFloat, roof: CGFloat
        var columns: Int
    }
    let place: TasksPlace
    private(set) var all: [House] = []
    /// Chats that found no room; those where something runs always come first.
    private(set) var more = 0
    let slot: CGFloat
    /// A window, and from one to the next.
    let pane: CGSize, pitch: CGSize
    /// Room for a reel beside each house, for its name under it, for a number over it.
    let hasReels: Bool, hasNames: Bool, hasCounts: Bool

    init(_ houses: [TasksPageState.House], place: TasksPlace) {
        self.place = place
        let room = place.room, wide = room.w - 2 * room.pad, fits = max(Int(wide / room.pick(28, 21)), 1)
        var shown = houses
        if houses.count > fits {
            var left = houses.count - (fits - 1)
            for i in shown.indices.reversed() where left > 0 && shown[i].running == 0 { shown.remove(at: i); left -= 1 }
            if left > 0 { shown.removeLast(left) }
            more = houses.count - shown.count
        }
        let n = max(shown.count + (more > 0 ? 1 : 0), 1), slot = min(wide / CGFloat(n), room.pick(200, 150))
        self.slot = slot
        hasReels = slot >= room.pick(86, 64); hasNames = slot >= room.pick(74, 62); hasCounts = slot >= room.pick(30, 34)
        let roof: CGFloat = hasNames ? room.pick(17, 12) : 0, most = place.floor - place.sky - (hasCounts ? room.pick(22, 17) : 4) - roof, widest = slot - (hasReels ? room.pick(38, 28) : slot > 44 ? 10 : slot > 30 ? 6 : 4)
        func pitch(_ s: CGSize) -> CGSize { CGSize(width: s.width * 1.32, height: s.height * 1.5) }
        func columns(_ count: Int, _ s: CGSize) -> Int { min(max(Int(Double(count).squareRoot().rounded(.up)), count > 1 ? 2 : 1), max(Int((widest - s.width * 0.55) / pitch(s).width), 1)) }
        func wall(_ count: Int, _ s: CGSize) -> CGSize {
            let c = columns(count, s), rows = (count + c - 1) / c
            return CGSize(width: CGFloat(c) * pitch(s).width + s.width * 0.55, height: CGFloat(rows) * pitch(s).height + room.pick(11, 8))
        }
        let sizes = [(23, 17), (19, 14), (16, 12), (13, 10), (10.5, 8), (8, 6.5), (6.5, 5), (5, 4), (4, 3)].map { CGSize(width: $0.0, height: $0.1) }, counts = Set(shown.map(\.windows.count))
        let size = sizes.first { s in counts.allSatisfy { wall($0, s).height <= most && wall($0, s).width <= widest && ($0 < 4 || columns($0, s) > 1) } } ?? sizes[sizes.count - 1]
        pane = size; self.pitch = pitch(size)
        for (i, h) in shown.enumerated() {
            let w = wall(h.windows.count, size), left = (room.pad + slot * CGFloat(i)).rounded(), width = (hasReels ? max(w.width, room.pick(44, 34)) : widest).rounded()
            all.append(House(house: h, x: left + width / 2, left: left, width: width, height: (max(min(w.height, most), room.pick(24, 18)) + roof).rounded(), roof: h.isTerminals ? 0 : roof, columns: columns(h.windows.count, size)))
        }
    }

    func top(_ h: House) -> CGFloat { place.floor - h.height + (h.roof > 0 ? 0 : hasNames ? place.room.pick(17, 12) : 0) }
    /// The house at a point of the street, its name and the air beside it included.
    func at(_ x: CGFloat) -> House? { all.first { x >= $0.left - 3 && x < $0.left + slot } }
}

/// Sky, sea, quay and the houses.
struct TasksScene: PageScene {
    struct Look: Hashable { var houses: TasksHouses, sleeper: Bool, isFog: Bool }
    var look: Look
    private var at: TasksPlace { look.houses.place }

    func paint(_ p: inout StreetPicture, _ size: CGSize) {
        let up = DK.bar, room = at.room, floor = at.floor - up, set = look.houses, big = room.isBig
        p.pageAir(room: room, foot: size.height, water: at.water - up, edge: room.w + 50, lamp: .zero, .off)
        let busy = set.all.filter { $0.house.running > 0 }.sorted { ($0.house.running, $1.x) > ($1.house.running, $0.x) }
        // A quay takes 24 pools of light: with more houses than that, neighbours share one.
        let along = busy.sorted { $0.x < $1.x }, share = (along.count + 23) / 24
        p.quay(width: size.width, y: floor, foot: size.height, end: room.w + 60, pools: stride(from: 0, to: along.count, by: max(share, 1)).map { i in
            let some = along[i..<min(i + share, along.count)], left = some.first!.left, right = some.last!.left + some.last!.width
            return (SIMD3((left + right) / 2, (right - left) * 0.5 + some.first!.width * 0.2, min(0.45 + Double(some.map(\.house.running).max()!) * 0.11, 1)), StreetGlow.warm)
        })
        for h in set.all { draw(h, &p, floor: floor, set) }
        if set.hasReels {
            p.lights([], ambient: SIMD3(repeating: p.isDay ? 0.4 : 0.13))
            for h in busy { p.reel(x: h.left + h.width + room.pick(15, 11), y: floor + 1, size: room.pick(1.75, 1.4), turn: Double(h.house.windows.count) * 0.7) }
            p.lights([], ambient: p.ambient)
        }
        if look.sleeper { p.person("host", .sleeps, x: room.w / 2, y: floor + room.pick(5, 4), size: big ? 4.6 : 3.6, light: 0.7) }
        if look.isFog { p.fog(room.w * 0.5, floor - 30, room.w * 0.36, 52, 0.8) }
    }

    private static let plain = SIMD3(0.24, 0.25, 0.265)
    static func body(_ h: TasksPageState.House) -> SIMD3<Double> { h.isTerminals ? plain : StudioKin.all[StudioCast.seat(h.id, not: [])].body }

    private func draw(_ h: TasksHouses.House, _ p: inout StreetPicture, floor: CGFloat, _ set: TasksHouses) {
        let isAwake = h.house.running > 0, body = Self.body(h.house), y = set.top(h) - DK.bar + h.roof, high = floor - y
        p.wall(StreetWall(x: h.x, width: h.width, eaves: y, foot: floor, roof: h.roof, isFlat: h.roof == 0, body: body, light: isAwake ? 0.5 : 0, dim: isAwake ? 1 : 0.6, plain: 0.3))
        let inner = CGFloat(h.columns) * set.pitch.width - (set.pitch.width - set.pane.width), x0 = h.left + (h.width - inner) / 2, foot = floor - at.room.pick(5, 3.5)
        let rows = max(Int((high - at.room.pick(10, 7)) / set.pitch.height), 1)
        for (k, light) in h.house.windows.prefix(rows * h.columns).enumerated() {
            var pane = StreetPane(x: x0 + CGFloat(k % h.columns) * set.pitch.width, y: foot - CGFloat(k / h.columns) * set.pitch.height - set.pane.height, width: set.pane.width, height: set.pane.height)
            pane.body = body; pane.frame = set.pane.width > 8 ? 1.2 : 0.8
            switch light {
            case .lit: pane.light = p.isDay ? 0.95 : 0.9
            case .failed: pane.light = p.isDay ? 0.9 : 0.8; pane.color = StreetGlow.red
            case .dark: pane.light = 0
            }
            p.window(pane)
        }
    }
}
