import Foundation

/// A house on its way from one state to the next, with who lives there.
@MainActor final class BandHouse {
    var data: BandScene.House
    let who: StudioWho
    var x: Spring, w: Spring, up = Spring(0, 0.62, 1), dim = Spring(1, 0.62, 1), lamp = Spring(0, 0.62, 1), amb = Spring(0, 0.62, 1), red = Spring(0, 0.62, 1), old = Spring(0, 0.62, 1), par = Spring(0, 0.62, 1)
    var full = Spring(0, 0.25, 1), hover = Spring(0, 0.25, 1), kids = [Spring](repeating: Spring(0, 0.62, 1), count: 3)
    var isOut = false, isFresh = true
    var burst = 0.0, nextBurst: Double?, k = 0.0, isAsking = false, born = 0.0, wasUp = 0.0

    init(_ d: BandScene.House, at t: Double) {
        data = d
        x = Spring(d.x, 0.62, 1); w = Spring(d.width, 0.62, 1)
        let one = d.like.isEmpty ? d.id : d.like, seat = StudioCast.seat(one, not: [])
        who = StudioWho(id: one, kin: .all[seat], kinIndex: seat)
        who.sp.duck.jump(0)
        who.sp.f.tune(0.62, 1); who.sp.there.tune(0.42, 0.9); who.sp.tool.tune(0.26, 0.9)
        born = t
    }
    func random(_ t: Double, _ salt: Double = 0) -> Double { let v = sin(who.seed * 12.9898 + (t + salt) * 78.233) * 43758.5453; return v - v.rounded(.down) }
}

@MainActor final class BandParcel {
    var data: BandScene.Parcel
    let kin: StudioKin
    /// How much room one takes beside and on another, in its own size.
    nonisolated static let wide = 7.1, high = 5.9
    var x: Spring, y: Spring, z: Spring, al = Spring(0, 0.4, 1), dim = Spring(1, 0.62, 1), hover = Spring(0, 0.25, 1), isOut = false
    init(_ d: BandScene.Parcel) {
        data = d; kin = .all[StudioCast.seat(d.like, not: [])]
        x = Spring(d.x, 0.62, 1); y = Spring(d.y, 0.62, 1); z = Spring(d.size, 0.62, 1)
    }
}

/// Everything that moves in the band. No drawing and no views in here. It takes a scene and a size, is stepped by the
/// clock, and says when it has come to rest; then nothing is stepped or drawn until something changes.
@MainActor final class BandEngine {
    private(set) var scene = BandScene.empty, size = BandSize(quay: 354, foot: 394)
    /// Reduce Motion: the same places and signs, without the way between them.
    var isStill = false
    var isDay = false
    private(set) var houses: [BandHouse] = [], parcels: [BandParcel] = []
    let host = StudioWho(id: "host", kin: .host, kinIndex: 0)
    var hostX = Spring(0, 0.62, 1), fog = Spring(0, 0.62, 1)
    /// What the pointer or a row under the picture is on, and what is opened.
    var hovered: String?, picked: String?
    var pointer: SIMD2<Double>?
    private(set) var t = 0.0
    private var isNew = true

    init() { host.sp.duck.jump(0); host.sp.there.tune(0.5, 0.9) }

    func set(_ next: BandScene, size new: BandSize) {
        guard next != scene || new != size || isNew else { return }
        let jumps = new != size || isNew
        scene = next; size = new
        houses = Self.merge(houses, next.houses, id: \.data.id, make: { BandHouse($0, at: self.t) }, take: { h, d in h.data = d; h.isOut = false }, leave: { $0.isOut = true })
        parcels = Self.merge(parcels, next.parcels, id: \.data.id, make: { BandParcel($0) }, take: { p, d in p.data = d; p.isOut = false }, leave: { $0.isOut = true })
        if let x = next.host { if host.sp.there.t == 0 { hostX.jump(x) } else { hostX.go(x) } }
        aim(0)
        for h in houses { if jumps { h.x.jump(h.data.x); h.w.jump(h.data.width) } else { h.x.go(h.data.x); h.w.go(h.data.width) } }
        for p in parcels where jumps { p.x.jump(p.data.x); p.y.jump(p.data.y); p.z.jump(p.data.size) }
        if isNew { isNew = false; settle() }
    }
    /// Those that stay keep where they are; the new ones stand in the new order; those that left are kept until they are gone.
    private static func merge<T, D: Identifiable>(_ old: [T], _ new: [D], id: (T) -> D.ID, make: (D) -> T, take: (T, D) -> Void, leave: (T) -> Void) -> [T] {
        var known: [D.ID: T] = [:]
        for o in old { known[id(o)] = o }
        var out = new.map { d -> T in
            guard let o = known.removeValue(forKey: d.id) else { return make(d) }
            take(o, d)
            return o
        }
        for o in old where known[id(o)] != nil { leave(o); out.append(o) }
        return out
    }

    // MARK: Where everything goes

    private func aim(_ dt: Double) {
        fog.go(scene.isFog ? 1 : 0)
        for h in houses {
            let m = h.data.mood, on = hovered == h.data.id
            h.up.go(h.isOut ? 0 : 1)
            h.dim.go(h.data.isMatch ? 1 : 0.35)
            h.lamp.go(m == .working ? 1 : m == .paused ? 0.32 : 0); h.amb.go(m == .waiting ? 1 : 0); h.red.go(m == .failed ? 1 : 0)
            h.old.go(m == .done || m == .idle ? 1 : 0); h.par.go(m == .done ? 1 : 0)
            h.hover.go(on ? 1 : 0); h.full.go(on || picked == h.data.id ? 1 : 0)
            for i in h.kids.indices { h.kids[i].go(i < h.data.kids.count ? h.data.kids[i] == .done || h.data.kids[i] == .idle ? 0.12 : 1 : 0) }
            pose(h, dt)
        }
        for p in parcels {
            p.x.go(p.data.x); p.y.go(p.data.y); p.z.go(p.data.size)
            p.al.go(p.isOut ? 0 : 1); p.dim.go(!p.data.isMatch ? 0.35 : p.data.mood == .done ? 0.62 : p.data.mood == .idle ? 0.8 : 1); p.hover.go(hovered == p.data.id ? 1 : picked == p.data.id ? 0.6 : 0)
        }
        let asks = scene.host != nil && !scene.isHostGlad
        host.sp.there.go(scene.host != nil ? 1 : 0); host.sp.f.go(1)
        var p = StreetPose(asks ? .asks : scene.isHostGlad ? .sleeps : .stands)
        look(&p, host)
        host.sp.go(p)
        if asks { nudge(host, since: hostBorn) } else { host.nudge = nil; hostBorn = t }
    }
    private var hostBorn = 0.0

    /// Eyes follow the pointer when it is near.
    private func look(_ pose: inout StreetPose, _ who: StudioWho) {
        guard let p = pointer else { return }
        let dx = p.x - who.px, dy = p.y - who.py, d = max(1, (dx * dx + dy * dy).squareRoot()), g = d < 420 ? clamp01(d / 60) * 0.8 : 0
        pose.lx = (blend(pose.lx, dx / d, g) * 12).rounded() / 12; pose.ly = (blend(pose.ly, dy / d, g) * 12).rounded() / 12
    }
    /// The lantern swings when it begins to ask, and again after ever longer waits.
    private func nudge(_ who: StudioWho, since: Double) {
        let a = isStill ? 0 : max(0, Int(log2(max(0.01, (t - since - 0.5) / 9 + 1)).rounded(.down)))
        if who.nudge == nil { who.nudge = a; if !isStill { who.sp.swing.v += 2.2 } }
        if a != who.nudge { who.sp.swing.v += 1.9; who.nudge = a }
    }
    private func isOutside(_ h: BandHouse) -> Bool { !h.data.isShed && (h.data.mood == .waiting || h.data.mood == .failed) }

    private func pose(_ h: BandHouse, _ dt: Double) {
        let who = h.who, out = isOutside(h), works = h.data.mood == .working && !h.data.isShed && who.sp.f.x < 0.25
        var pose = StreetPose(.stands)
        if works {
            // It moves when it really does something, and is still in between.
            if !isStill {
                if h.nextBurst == nil { h.nextBurst = t + 0.6 + h.random(0) * 4 }
                if t >= h.nextBurst! { h.burst = 1.1 + h.random(t) * 1.5; h.nextBurst = t + h.burst + 3 + h.random(t, 2) * 6 }
            }
            if h.burst > 0 { h.burst -= dt; h.k += dt }
            pose = StreetPose(.works(h.data.work), k: h.k + who.seed, isBusy: h.burst > 0)
            if pose.isDown { who.hasHit = true } else if who.hasHit { who.hasHit = false; if h.burst > 0 { who.sp.sq.v += 1.1 } }
        } else {
            h.burst = 0; h.nextBurst = nil
            switch h.data.mood { case .waiting: pose = StreetPose(.asks); case .failed: pose = StreetPose(.stopped); case .paused: pose = StreetPose(.sleeps); default: break }
        }
        if let a = pose.ta { who.ta = a }
        if let b = pose.tb { who.tb = b }
        if out { look(&pose, who) }
        who.sp.f.go(out ? 1 : 0)
        who.sp.there.go(h.data.isShed || h.data.mood == .done || h.data.mood == .idle || h.isOut ? 0 : 1)
        who.sp.go(pose)
        if pose.tool != who.held {
            who.sp.tool.go(0)
            if who.sp.tool.x < 0.06 || who.held == 0 { who.held = pose.tool; who.sp.tool.x = min(who.sp.tool.x, 0.06) }
        } else { who.sp.tool.go(pose.tool != 0 && who.sp.f.x < 0.05 ? 1 : 0) }
        if h.data.mood == .waiting, !h.data.isShed { if !h.isAsking { h.isAsking = true; h.born = t; who.nudge = nil }; nudge(who, since: h.born) } else { h.isAsking = false; who.nudge = nil }
    }

    // MARK: Steps

    private func each(_ run: (inout Spring, Double) -> Void, figures all: (inout StudioWho.Springs) -> Void) {
        run(&fog, 0.004); run(&hostX, 0.02); all(&host.sp)
        for h in houses {
            run(&h.x, 0.02); run(&h.w, 0.02); run(&h.up, 0.002); run(&h.dim, 0.004); run(&h.lamp, 0.004); run(&h.amb, 0.004); run(&h.red, 0.004); run(&h.old, 0.004); run(&h.par, 0.004); run(&h.full, 0.01); run(&h.hover, 0.01)
            for i in h.kids.indices { run(&h.kids[i], 0.004) }
            all(&h.who.sp)
        }
        for p in parcels { run(&p.x, 0.02); run(&p.y, 0.02); run(&p.z, 0.004); run(&p.al, 0.004); run(&p.dim, 0.004); run(&p.hover, 0.01) }
    }
    func step(_ dt: Double) {
        t += dt
        aim(dt)
        if isStill { settle() } else {
            let n = max(1, Int((dt / 0.0042).rounded(.up))), q = dt / Double(n)
            for _ in 0..<n { each({ $0.glide(q, $1) }, figures: { $0.glide(q) }) }
        }
        for h in houses {
            let f = h.who.sp.f.x
            if !isStill, f > 0.97 && h.wasUp <= 0.97 || f < 0.03 && h.wasUp >= 0.03 { h.who.sp.sq.v += 3 }
            h.wasUp = f
        }
        houses.removeAll { $0.isOut && $0.up.x < 0.004 }
        parcels.removeAll { $0.isOut && $0.al.x < 0.01 }
        stand()
    }
    /// The time that passed while the clock slept.
    func skip(_ seconds: Double) { t += max(0, seconds) }
    /// Everything is where it goes.
    func settle() {
        each({ s, _ in s.jump(s.t) }, figures: { $0.settle() })
        stand()
    }
    /// For pictures: as it looks when all has come to rest.
    func rest() { aim(0); settle(); aim(0); settle() }

    var isMoving: Bool {
        var moves = false
        each({ s, _ in if !s.isThere { moves = true } }, figures: { if !$0.areThere { moves = true } })
        return moves
    }
    /// The scene itself goes somewhere: a place, a light, someone coming to the door. A figure at its work or a lantern that
    /// swings is not that: they need far fewer frames.
    var isChanging: Bool {
        var changes = false
        each({ s, _ in if !s.isThere { changes = true } }, figures: { if !$0.f.isThere || !$0.there.isThere { changes = true } })
        return changes
    }
    var isWorking: Bool { !isStill && houses.contains { $0.burst > 0 } }
    /// Seconds until something moves by itself: the next stroke of work, a lantern that asks again. Nil: nothing will.
    var nextMove: Double? {
        guard !isStill else { return nil }
        var next: Double?
        func by(_ s: Double) { next = min(next ?? .infinity, max(0.004, s)) }
        func ask(_ who: StudioWho, _ since: Double) { by(since + 0.52 + 9 * (pow(2, Double((who.nudge ?? 0) + 1)) - 1) - t) }
        for h in houses { if let b = h.nextBurst { by(b - t) }; if h.isAsking { ask(h.who, h.born) } }
        if scene.host != nil, !scene.isHostGlad { ask(host, hostBorn) }
        return next
    }

    // MARK: Places

    func shape(_ h: BandHouse) -> (eaves: Double, roof: Double, glass: Double, left: Double) {
        let W = h.w.x, own = h.random(3), up = h.up.x, big = size.isBig
        if h.data.isShed { let s = Self.shed(size), glass = W - min(big ? 36 : 22, W * 0.3); return (size.quay - s.wall * up, s.roof * up, glass, h.x.x - glass / 2) }
        let (wall, roof) = Self.tall(h.data, width: W, own: own, size), tall = wall + 3 * h.hover.x
        let glass = min(big ? 108 : 76, W - (W < 80 ? 14 : 26))
        return (size.quay - tall * up, roof * up, glass, h.x.x - glass / 2)
    }
    /// Its walls and its roof. Each house has a height of its own.
    static func tall(_ d: BandScene.House, width W: Double, own: Double, _ size: BandSize) -> (wall: Double, roof: Double) {
        let big = size.isBig
        return (size.ground + size.storey + (big ? 12 : 8) + own * (big ? 16 : 8), d.isFlat ? (big ? 22 : 13) : min(big ? 34 : 19, W * 0.42))
    }
    private static func shed(_ size: BandSize) -> (wall: Double, roof: Double) { size.isBig ? (104, 20) : (66, 14) }
    /// The highest a house of this size stands over the planks: a hover card's foot is there.
    static func top(_ d: BandScene.House, _ size: BandSize) -> Double { let t = d.isShed ? shed(size) : tall(d, width: d.width, own: 1, size); return size.quay - t.wall - t.roof }
    private func stand() {
        for h in houses {
            let who = h.who, f = clamp01(who.sp.f.x), there = min(1.05, max(0, who.sp.there.x)), s = shape(h)
            let u = min(size.inside, s.glass / 15), fu = min(size.front, max(h.w.x / 13, u)), side = h.w.x > 110 ? h.w.x * 0.17 : 0
            who.u = blend(u, fu, f)
            who.px = blend(h.x.x, h.x.x + side, f)
            who.py = blend(size.quay - size.bench - 6.4 * u, size.quay + (size.isBig ? 5 : 3) - 6.4 * fu, f) + (f < 0.03 ? (1 - there) * 15 * u : 0)
        }
        host.u = size.front * 1.12; host.px = hostX.x; host.py = size.quay + (size.isBig ? 5 : 3) - 6.4 * host.u + (1 - host.sp.there.x) * 6
    }

    private static let half = BandParcel.wide / 2
    /// The house or the parcel under a point.
    func hit(_ p: SIMD2<Double>) -> String? {
        for l in parcels.reversed() where !l.isOut { if abs(p.x - l.x.x) < Self.half * l.z.x, p.y < l.y.x + 3, p.y > l.y.x - 7 * l.z.x { return l.data.id } }
        guard p.y < size.foot else { return nil }
        for h in houses where !h.isOut { let s = shape(h); if abs(p.x - h.x.x) < h.w.x / 2 + size.gap / 2, p.y > s.eaves - s.roof - 4, p.y < size.quay + 6 { return h.data.id } }
        return nil
    }
    /// Where a hover card's foot is.
    func top(of id: String) -> SIMD2<Double>? {
        if let h = houses.first(where: { $0.data.id == id }) { let s = shape(h); return SIMD2(h.x.x, s.eaves - s.roof) }
        return parcels.first { $0.data.id == id }.map { SIMD2($0.x.x, $0.y.x - 7 * $0.z.x) }
    }

    // MARK: Keys

    /// One number for all that is on the kept picture: the same number, the same picture.
    var stillKey: Int {
        var h = Hasher()
        func add(_ v: Double, _ by: Double = 500) { h.combine(Int((v * by).rounded())) }
        add(size.width); add(size.quay); add(size.foot); add(size.window); h.combine(isDay); add(fog.x)
        for o in houses {
            h.combine(o.data.id); add(o.x.x, 50); add(o.w.x, 50)
            for v in [o.up, o.dim, o.lamp, o.amb, o.red, o.old, o.par, o.full, o.hover] + o.kids { add(v.x) }
            for k in o.data.kids { h.combine(k) }
        }
        for p in parcels { h.combine(p.data.id); add(p.x.x, 50); add(p.y.x, 50); for v in [p.z, p.al, p.dim, p.hover] { add(v.x) } }
        for w in people where w.sp.lant.x > 0.02 { add(w.px, 50); add(w.py, 50); add(w.sp.lant.x); add(w.sp.plx.x, 50) }
        return h.finalize()
    }
    var people: [StudioWho] { houses.map(\.who) + (host.sp.there.x > 0.02 ? [host] : []) }
}
