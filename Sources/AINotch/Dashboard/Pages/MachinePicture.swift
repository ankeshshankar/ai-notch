import NotchCore
import SwiftUI

// The picture of the Machine page. At the right the memory as a house: every window is the same piece of it, lit from the
// ground up by what is in use; the first ones, with closed shutters, are the compressed part. At the left the water, as high
// as the lights: where the use stood since the app started. Both have one scale, so the water ends at the lights of now.

/// Where the picture's parts stand, in the window's points.
struct MachinePlace: Hashable {
    let room: PageRoom
    /// With nothing to show the picture has the whole window.
    let isWhole: Bool
    let floor: CGFloat, ground: CGFloat
    init(_ room: PageRoom, isWhole: Bool = false) {
        self.room = room; self.isWhole = isWhole
        floor = isWhole ? (room.h * 0.76).rounded() : room.pick(422, 312) + (room.extra * 0.55).rounded()
        ground = floor + room.pick(40, 29)
    }
    var water: CGFloat { floor - room.pick(30, 20) }
    /// None and all of the memory: the scale of the house and of the water.
    var none: CGFloat { floor - room.pick(13, 9) }
    var all: CGFloat { room.pick(176, 144) }
    func y(_ tenths: Double, of total: Int) -> CGFloat { none - (none - all) * CGFloat(min(max(tenths / Double(max(total, 1)), 0), 1)) }
    var x0: CGFloat { room.pad }
}

/// The house: how much a window stands for, and where each is. They count from the ground up, left to right.
struct MachineHouse: Hashable {
    let place: MachinePlace
    /// Tenths of a GB in a window.
    let unit: Double
    let rows: Int, columns: Int
    let left: CGFloat, width: CGFloat
    private let pitch: CGSize
    /// How much of each is in use, in quarters, and how many of them are the compressed part.
    private(set) var lit: [Double] = []
    let compressed: Int

    /// From 32 to 64 windows, whatever the Mac has.
    static func unit(total: Int) -> Double {
        var unit = 10.0
        while Double(total) / unit > 64.5 { unit *= 2 }
        while Double(total) / unit < 31.5, unit > 1.25 { unit /= 2 }
        return unit
    }
    init(_ m: MachinePageState.Memory, place: MachinePlace) {
        self.place = place
        let room = place.room, unit = Self.unit(total: m.total), n = max(Int((Double(m.total) / unit).rounded()), 1), high = place.none - place.all, most = room.w * 0.45
        func wide(_ rows: Int) -> CGFloat { let c = CGFloat((n + rows - 1) / rows); return min(high / CGFloat(rows) * 1.36, most / c) * c }
        // The number of floors without an empty place, and of those the one that gives a house of a good shape.
        let fits = (3...9).filter { n % $0 == 0 }, all = fits.isEmpty ? Array(3...9) : fits
        let rows = all.min { abs(log(wide($0) / high / 1.75)) < abs(log(wide($1) / high / 1.75)) } ?? 6
        self.unit = unit; self.rows = rows; columns = (n + rows - 1) / rows
        pitch = CGSize(width: wide(rows) / CGFloat(columns), height: high / CGFloat(rows))
        width = (wide(rows) + room.pick(18, 12)).rounded()
        left = (room.w - room.pad - room.pick(54, 36) - width).rounded()
        lit = (0..<n).map { i in (min(max(Double(m.used) / unit - Double(i), 0), 1) * 4).rounded() / 4 }
        compressed = min(Int((Double(m.compressed) / unit).rounded()), n)
    }
    var count: Int { lit.count }
    var inUse: Int { lit.count { $0 > 0 } }
    var right: CGFloat { left + width }
    var eaves: CGFloat { place.all - place.room.pick(8, 6) }
    var roof: CGFloat { place.room.pick(24, 15) }
    /// The water ends here.
    var shore: CGFloat { left - place.room.pick(26, 16) }

    func frame(_ i: Int) -> CGRect {
        let inset = CGSize(width: min(pitch.width * 0.24, 13), height: min(pitch.height * 0.26, 12)), x = left + (width - CGFloat(columns) * pitch.width) / 2 + CGFloat(i % columns) * pitch.width, y = place.none - CGFloat(i / columns + 1) * pitch.height
        return CGRect(x: x + inset.width / 2, y: y + inset.height / 2, width: pitch.width - inset.width, height: pitch.height - inset.height)
    }
    enum Part: Hashable { case compressed, used, free }
    func part(_ i: Int) -> Part { i < min(compressed, inUse) ? .compressed : i < inUse ? .used : .free }
    /// The window at a point; between two of them it is the nearer one.
    func window(at p: CGPoint) -> Int? {
        let x = (p.x - left - (width - CGFloat(columns) * pitch.width) / 2) / pitch.width, y = (place.none - p.y) / pitch.height
        guard x >= 0, x < CGFloat(columns), y >= 0, y < CGFloat(rows) else { return nil }
        let i = Int(y) * columns + Int(x)
        return i < count ? i : nil
    }
    /// As many windows as something this large fills, over the compressed ones if there is room; never more than are in use.
    func windows(mb: Int) -> Range<Int> {
        let n = min(max(Int((Double(mb) * 10 / 1024 / unit).rounded()), 1), inUse), from = min(compressed, inUse - n)
        return from..<(from + n)
    }
    /// "1 GB", "512 MB".
    var unitName: String { unit >= 10 ? "\(Int(unit / 10)) GB" : "\(Int((unit * 102.4).rounded())) MB" }
}

/// Sky, sea, quay, the house and the one beside it.
struct MachineScene: PageScene {
    struct Look: Hashable {
        var place: MachinePlace, house: MachineHouse?
        var level = MachineStore.Level.normal, isIdle = true
        var isFog = false, sleeper = false
    }
    var look: Look

    static func light(_ level: MachineStore.Level) -> SIMD3<Double> { switch level { case .normal: StreetGlow.warm; case .warning: StreetGlow.amber; case .critical: StreetGlow.red } }

    func paint(_ p: inout StreetPicture, _ size: CGSize) {
        let up = DK.bar, at = look.place, room = at.room, floor = at.floor - up
        p.pageAir(room: room, foot: size.height, water: at.water - up, edge: room.w + 50, lamp: .zero, .off)
        if let h = look.house {
            let light = Self.light(look.level), full = Double(h.inUse) / Double(max(h.count, 1)), body = SIMD3(0.35, 0.37, 0.40), middle = h.left + h.width / 2
            p.quay(width: size.width, y: floor, foot: size.height, end: room.w + 60, pools: [(SIMD3(middle, h.width * 0.5 + 24, 0.3 + full * 0.5), light)])
            p.wall(StreetWall(x: middle, width: h.width, eaves: h.eaves - up, foot: floor, roof: h.roof, isFlat: false, body: body, light: 0.15 + full * 0.35, dim: 0.9, plain: 0.35))
            for (i, level) in h.lit.enumerated() {
                let f = h.frame(i)
                var pane = StreetPane(x: f.minX, y: f.minY - up, width: f.width, height: f.height)
                pane.body = body; pane.frame = room.pick(1.4, 1); pane.color = light; pane.light = level * 0.72
                if h.part(i) == .compressed { pane.light = level * 0.50; pane.bars = (y: f.height * 0.10, step: f.height * 0.2, strength: 0.9) }
                p.window(pane)
            }
            p.person("machine", look.level == .critical ? .alarm : look.isIdle ? .sleeps : .works(4), x: h.right + room.pick(30, 20), y: floor + room.pick(3, 2), size: room.pick(3.6, 2.5), light: 0.8)
        } else {
            p.quay(width: size.width, y: floor, foot: size.height, end: room.w + 60)
            if look.sleeper { p.person("machine", .sleeps, x: room.w / 2, y: floor + room.pick(5, 4), size: room.pick(4.6, 3.6), light: 0.7) }
            if look.isFog { p.fog(room.w * 0.5, floor - 40, room.w * 0.36, 60, 0.8) }
        }
    }
}

/// The use since the start as water: its surface, and under it the compressed part.
struct MachineWater: View, Equatable {
    let trail: MachineTrailLine
    let memory: MachinePageState.Memory
    let level: MachineStore.Level
    let nearlyFull: Int
    let place: MachinePlace
    let x1: CGFloat
    @Environment(\.colorScheme) private var scheme
    nonisolated static func == (a: Self, b: Self) -> Bool { a.trail == b.trail && a.memory == b.memory && a.level == b.level && a.nearlyFull == b.nearlyFull && a.place == b.place && a.x1 == b.x1 }

    func x(_ share: Double) -> CGFloat { place.x0 + (x1 - place.x0) * CGFloat(share) }
    private struct Spot { var x: CGFloat, used: CGFloat, compressed: CGFloat, level: MachineStore.Level }
    /// From one gap to the next.
    private var runs: [[Spot]] {
        func y(_ t: Int) -> CGFloat { place.y(Double(t), of: memory.total) }
        var all: [[Spot]] = []
        for p in trail.points {
            let spot = Spot(x: x(p.x), used: y(p.used), compressed: y(p.compressed), level: p.level)
            if p.isAfterGap || all.isEmpty { all.append([spot]) } else { all[all.count - 1].append(spot) }
        }
        if !all.isEmpty { all[all.count - 1].append(Spot(x: x1, used: y(memory.used), compressed: y(memory.compressed), level: level)) }
        return all
    }

    var body: some View {
        let isDay = scheme == .light
        Canvas { c, _ in
            let deep = isDay ? SIMD3(0.055, 0.17, 0.22) : SIMD3(0.030, 0.13, 0.19), top = isDay ? SIMD3(0.06, 0.24, 0.31) : SIMD3(0.06, 0.30, 0.42), foot = place.floor
            for run in runs {
                guard let a = run.first, let z = run.last else { continue }
                // A single scan between two gaps is as wide as a line.
                let end = max(z.x, a.x + 2)
                func under(_ y: (Spot) -> CGFloat) -> Path {
                    Path { p in
                        p.move(to: CGPoint(x: a.x, y: foot)); for s in run { p.addLine(to: CGPoint(x: s.x, y: y(s))) }
                        p.addLine(to: CGPoint(x: end, y: y(z))); p.addLine(to: CGPoint(x: end, y: foot)); p.closeSubpath()
                    }
                }
                let high = run.map(\.used).min() ?? foot
                c.fill(under(\.used), with: .linearGradient(Gradient(colors: [DashLight.color(top, isDay ? 0.62 : 0.66), DashLight.color(deep, isDay ? 0.34 : 0.50)]), startPoint: CGPoint(x: 0, y: high), endPoint: CGPoint(x: 0, y: foot)))
                c.fill(under(\.compressed), with: .color(DashLight.color(deep * (isDay ? 0.55 : 0.6), 0.62)))
                func line(_ y: (Spot) -> CGFloat, _ from: Int, _ to: Int) -> Path { Path { p in p.move(to: CGPoint(x: run[from].x, y: y(run[from]))); for s in run[from...to].dropFirst() { p.addLine(to: CGPoint(x: s.x, y: y(s))) } } }
                if run.count > 1 {
                    c.stroke(line(\.compressed, 0, run.count - 1), with: .color(DashLight.color(isDay ? SIMD3(0.02, 0.07, 0.09) : SIMD3(0.20, 0.52, 0.62), isDay ? 0.55 : 0.5)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
                    // The surface, in the colour of what the memory was then.
                    var from = 0
                    while from < run.count - 1 {
                        let now = max(run[from].level, run[from + 1].level)
                        var to = from + 1
                        while to < run.count - 1, max(run[to].level, run[to + 1].level) == now { to += 1 }
                        let path = line(\.used, from, to), color = surface(now, isDay)
                        if !isDay { c.stroke(path, with: .color(DashLight.color(color, 0.16)), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round)) }
                        c.stroke(path, with: .color(DashLight.color(color)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        from = to
                    }
                }
            }
            if nearlyFull > 0 {
                let y = place.y(Double(nearlyFull), of: memory.total)
                c.stroke(Path { p in p.move(to: CGPoint(x: place.x0, y: y)); p.addLine(to: CGPoint(x: x1, y: y)) }, with: .color(DashLight.color(isDay ? SIMD3(0.25, 0.09, 0.01) : PageLight.amber, isDay ? 0.75 : 0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private func surface(_ level: MachineStore.Level, _ isDay: Bool) -> SIMD3<Double> {
        switch level {
        case .normal: isDay ? SIMD3(0.012, 0.11, 0.15) : SIMD3(0.42, 0.80, 0.90)
        case .warning: isDay ? SIMD3(0.36, 0.12, 0.01) : PageLight.amber
        case .critical: isDay ? SIMD3(0.40, 0.02, 0.012) : PageLight.red
        }
    }
}

/// The hours under the water.
enum MachineTicks {
    static let steps: [Double] = [60, 300, 600, 900, 1800, 3600, 7200, 10800, 21600, 43200, 86400, 172_800, 604_800]
    static func make(from start: Double, to now: Double, width: CGFloat, least: CGFloat, calendar: Calendar = .current) -> [(at: Double, name: String)] {
        guard now > start, width > 0 else { return [] }
        let step = steps.first { CGFloat($0 / (now - start)) * width >= least } ?? 604_800
        let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: start)).timeIntervalSince1970
        var all: [(Double, String)] = [], t = midnight + ((start - midnight) / step).rounded(.up) * step
        while t <= now {
            let d = calendar.dateComponents([.hour, .minute, .weekday], from: Date(timeIntervalSince1970: t)), isMidnight = d.hour == 0 && d.minute == 0
            all.append((t, isMidnight && step >= 10800 ? calendar.shortWeekdaySymbols[(d.weekday ?? 1) - 1] : d.minute == 0 ? ClockTime.hour(d.hour ?? 0) : ClockTime.at(t, calendar: calendar)))
            t += step
        }
        return all.map { (at: $0.0, name: $0.1) }
    }
}
