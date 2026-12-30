import Foundation

// The street's parts, for Today and for every other page. A page says where a part stands and how it is; it does not say
// how it looks. All places are points from the picture's upper left corner. Lights are set before the parts they fall on.

/// The colours of light, linear.
enum StreetGlow {
    static let warm = SIMD3(1, 0.68, 0.365), past = SIMD3(1, 0.60, 0.28), amber = SIMD3(1, 0.47, 0.075), lantern = SIMD3(1, 0.60, 0.13), red = SIMD3(1, 0.13, 0.075)
    static let lamp = SIMD3(1, 0.84, 0.60), alarm = SIMD3(1, 0.11, 0.06)
    static let night = SIMD3(0.034, 0.040, 0.056), counterNight = SIMD3(0.036, 0.042, 0.056), day = SIMD3(0.55, 0.56, 0.58), crewDay = SIMD3(repeating: 0.34)
}

/// The lamp of a lighthouse: a colour and how bright it is.
struct StreetLamp: Equatable {
    var color: SIMD3<Double>, light: Double, beam: Double
    static let white = StreetLamp(color: StreetGlow.lamp, light: 0.95, beam: 0.82)
    static let amber = StreetLamp(color: StreetGlow.amber, light: 1.10, beam: 1.00)
    static let red = StreetLamp(color: StreetGlow.alarm, light: 1.25, beam: 1.25)
    static let off = StreetLamp(color: StreetGlow.lamp, light: 0, beam: 0)
}

/// A house: its middle, its width, where its wall ends above and where it stands.
struct StreetWall {
    var x: Double, width: Double, eaves: Double, foot: Double, roof = 26.0, isFlat = false
    /// The colour of who lives there (`StudioKin.body`).
    var body: SIMD3<Double>
    /// Light from its door on the wall, and how much it is dimmed (1 not at all).
    var light = 0.0, dim = 1.0, plain = 0.0
    /// 1: the wall above `quietFrom` steps back into the sky.
    var quiet = 0.0, quietFrom = 0.0
}
/// A window: its glass, and the light in it.
struct StreetPane {
    var x: Double, y: Double, width: Double, height: Double
    var light = 0.0, color = StreetGlow.warm, body = SIMD3(0.42, 0.40, 0.38)
    /// On the sill: 1 read, 2 wrote, 3 tested, 4 built, 5 looked at the app, 0 nothing.
    var kind = 0.0
    var there = 1.0, hover = 0.0, frame = 1.6
    /// The size of the lamp that hangs in it, 0 for none.
    var lamp = 0.0
    /// Height of the open room at its foot: the ground floor.
    var room = 0.0
    var quiet = 0.0, back = 0.0
    /// Bars across the glass: the height of one of them, the way to the next, how strong.
    var bars = (y: 0.0, step: 30.0, strength: 0.0)
}

extension StreetPicture {
    private func row(_ c: SIMD3<Double>, _ w: Double = 0) -> SIMD4<Double> { SIMD4(c, w) }
    var ambient: SIMD3<Double> { isDay ? StreetGlow.day : StreetGlow.night }

    /// Starts a picture in the night or the day. `water` is where the sea begins; below the picture for none.
    mutating func begin(width: Double, height: Double, scale: Double, isDay: Bool, water: Double) {
        begin(width: width, height: height, scale: scale, sky: isDay ? .day : .night, water: water)
        lights([], ambient: ambient)
    }

    private mutating func misc(_ kind: Double, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ a: SIMD4<Double>, _ b: SIMD4<Double> = .zero, _ color: SIMD3<Double> = .zero) {
        put(.misc, x, y, w, h, SIMD4(kind, 0, 0, 0), a, b, row(color))
    }
    private mutating func prop(_ kind: Double, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ a: SIMD4<Double>, _ b: SIMD4<Double>, _ color: SIMD3<Double> = .zero) {
        put(.prop, x, y, w, h, SIMD4(kind, 0, 0, 0), a, b, row(color), .zero)
    }

    // MARK: Around the houses

    /// The sky and, from `water` down, the sea, over the whole width; `foot` is where the picture's front begins.
    /// `lamp` stands at (`lampX`, `lampY`): its beam is on the sky and its light on the water.
    mutating func air(width: Double, foot: Double, water: Double, edge: Double, lampX: Double, lampY: Double, lamp: StreetLamp, turn: Double = 0) {
        put(.sky, 0, 0, width, foot + 2, SIMD4(water, edge, foot, 0), SIMD4(lampX, lampY, lamp.beam, turn), row(lamp.color))
    }
    /// The lighthouse on its rock. `half`: half its width at the foot (26 large, 19 small).
    mutating func lighthouse(x: Double, lampY: Double, foot: Double, half: Double, lamp: StreetLamp) {
        let s = half / 26
        misc(1, x - 70 * s, lampY - 34 * s, 140 * s, foot - lampY + 54 * s, SIMD4(x, lampY, foot, half), SIMD4(lamp.light, 0, 0, 0), lamp.color)
    }
    /// Half the width of its shaft at a height: for windows on it.
    static func shaft(at y: Double, lampY: Double, foot: Double, half: Double) -> Double {
        let s = half / 26, t = clamp01((y - lampY - 13 * s) / (foot - lampY - 13 * s))
        return blend(15.5, 26, pow(t, 1.25)) * s
    }
    /// The planks from `y` down, until `end` on the right. `pools`: middle, half width and strength of the light of each door.
    mutating func quay(width: Double, y: Double, foot: Double, end: Double, pools: [(at: SIMD3<Double>, color: SIMD3<Double>)] = []) {
        quay(0, y - 1, min(width, end + 1), foot - y + 3, end: end, pools)
    }
    /// The front of the quay, where one stands who needs you. `who`: the middle of the one before it, `there` how much.
    mutating func front(width: Double, y: Double, height: Double, who: Double = 0, there: Double = 0) {
        prop(5, 0, y - 9, width, height + 10, SIMD4(y, height, who, there), SIMD4(1, 1, 0, 0))
    }
    /// What could not be read. Its middle, half its width and height.
    mutating func fog(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ strength: Double) {
        guard strength > 0.004 else { return }
        misc(7, x - w * 1.7, y - h * 1.7, w * 3.4, h * 3.4, SIMD4(x, y, w, h), SIMD4(strength, 0, 0, 0))
    }

    // MARK: Houses

    mutating func wall(_ v: StreetWall) {
        let top = v.eaves - v.roof, b = SIMD3(max(v.body.x, 0.02), max(v.body.y, 0.02), max(v.body.z, 0.02))
        put(.wall, v.x - v.width / 2 - 2, top - 3, v.width + 4, v.foot - top + 4, SIMD4(v.quiet, v.quietFrom, isDay ? 0.80 : 0.86, 0), SIMD4(v.x, v.width, v.eaves, v.foot), SIMD4(v.isFlat ? 1 : 0, v.roof, v.light, v.plain), row(b), row(StreetGlow.warm, v.dim))
    }
    mutating func window(_ v: StreetPane) {
        put(.window, v.x - 22, v.y - 16, v.width + 44, v.height + 32, SIMD4(v.quiet, v.back, 0, 0), SIMD4(v.x, v.y, v.width, max(1.6, v.height)), SIMD4(v.light, v.kind, v.bars.y, v.bars.step), SIMD4(v.there, v.bars.strength, v.room, v.hover),
            row(v.color), row(v.body), SIMD4(v.frame, v.lamp, 0, 0))
    }
    /// The bench in an open ground floor.
    mutating func bench(x: Double, width: Double, foot: Double, deep: Double, light: Double, color: SIMD3<Double>) {
        misc(3, x - width / 2, foot - deep, width, deep, SIMD4(x, foot - deep, width / 2, light), SIMD4(foot, 0, 0, 0), color)
    }

    // MARK: Things that stand somewhere. (x, y): the middle of the foot

    /// A parcel: a review. `size` 4 on the quay, 2.5 at a door. `hover` 0…1. A failed one is red whatever its paper is:
    /// its colour is not mixed with the brown of the others, and dark enough to stay red in the light of the day.
    mutating func parcel(x: Double, y: Double, size z: Double, body: SIMD3<Double>, isFailed: Bool = false, hover: Double = 0, alpha: Double = 1) {
        let r = max(12, 8.6 * z), red = isDay ? SIMD3(0.200, 0.016, 0.012) : SIMD3(0.560, 0.075, 0.055)
        prop(6, x - r, y - 1.32 * r, 2 * r, 1.45 * r, SIMD4(x, y, z, isFailed ? 1 : 0), SIMD4(1 + hover, alpha, 0, 0), isFailed ? red : body)
    }
    /// A letter: an issue. `size` 1.9 large, 1.35 small.
    mutating func letter(x: Double, y: Double, size z: Double, hover: Double = 0, alpha: Double = 1) {
        misc(4, x - 18 * z, y - 24 * z, 36 * z, 26 * z, SIMD4(x, y, z, 0), SIMD4(hover, alpha, 0, 0))
    }
    /// What waits on others: at most eight lie on it.
    mutating func pile(x: Double, y: Double, size z: Double, count: Int, hover: Double = 0, alpha: Double = 1) {
        misc(5, x - 13.7 * z, y - 17 * z, 27.4 * z, 18.5 * z, SIMD4(x, y, z, Double(count)), SIMD4(hover, alpha, 0, 0))
    }
    /// A reel: a background task. `turn` in radians.
    mutating func reel(x: Double, y: Double, size z: Double, turn: Double, alpha: Double = 1) {
        prop(7, x - 6 * z, y - 10 * z, 12 * z, 10 * z, SIMD4(x, y, z, turn), SIMD4(0, alpha, 0, 0))
    }
    /// A lantern that hangs from (x, y), and the light around it. `on` 0…1.
    mutating func lantern(x: Double, y: Double, size z: Double, color: SIMD3<Double> = StreetGlow.lantern, on: Double = 1, swing: Double = 0) {
        let hang = 8.3 * z, g = z * 27.2
        prop(2, x - g, y + hang - g, 2 * g, 2 * g, SIMD4(x, y + hang, g, g), SIMD4(on * 0.36, 0, 0, 0), StudioLight.shown(color))
        prop(3, x - z * 12 - hang * 0.6, y - z * 10, z * 24 + hang * 1.2, z * 18 + hang, SIMD4(x, y, z, hang), SIMD4(clamp01(on * 1.4), swing, 0, 0), color)
    }
    /// The light of that lantern on what is drawn after it.
    static func shine(x: Double, y: Double, size z: Double, color: SIMD3<Double> = StreetGlow.lantern, reach: Double = 150, strength: Double = 1.15) -> (at: SIMD4<Double>, color: SIMD3<Double>) {
        (SIMD4(x, y + 8.3 * z, reach, 1), color * strength)
    }

    // MARK: The crew

    /// One of the crew as its springs have it; `py` is its middle, its feet are 6.4 sizes below.
    static func crew(_ who: StudioWho, ambient: SIMD3<Double>) -> StudioCrew {
        let s = who.sp, kin = who.kin, rush = min(0.10, abs(s.f.v) * 0.012), sq = s.sq.x * 0.05
        func r(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> SIMD4<Float> { SIMD4(Float(a), Float(b), Float(c), Float(d)) }
        func c(_ v: SIMD3<Double>) -> SIMD4<Float> { SIMD4(SIMD3<Float>(v), 0) }
        return StudioCrew(
            c0: r(who.px, who.py, who.u, s.lean.x), c1: r(kin.hw, kin.hh, kin.rt, kin.rf), c2: r(kin.taper, kin.ears, s.droop.x, 7 - kin.hh), c3: r(7 - 2 * kin.hh + kin.hh * 2 * 0.40, min(3.05, kin.hw * 0.44), clamp01(s.shut.x), s.curve.x),
            c4: r(s.lx.x, s.ly.x, s.pupil.x, clamp01(s.brow.x)), c5: r(s.mouth.x, clamp01(s.smile.x), clamp01(s.flat.x), 0), c6: r(1 - sq * 0.9 - rush * 0.5, 1 + sq + rush, 1, s.glow.x), paw: r(s.plx.x, s.ply.x, s.prx.x, s.pry.x),
            tool: r(Double(who.held), min(1.15, max(0, s.tool.x)), who.ta, who.tb), body: c(kin.body), shade: c(kin.shade), glow: c(who.held == 5 ? SIMD3(0.42, 0.62, 0.66) : SIMD3(0.50, 0.68, 0.78)), amb: c(ambient), arm: r(1, 1, 0, 0))
    }
    /// One of the crew who stands still: `id` is the chat's, so it is the same one on every page. Its feet are at (x, y);
    /// it is about 13 sizes high (2.4 in a house, 4.6 on the quay). `light`: how much of a warm lamp falls on it.
    @MainActor mutating func person(_ id: String, _ act: StreetAct, x: Double, y: Double, size u: Double, light: Double = 1) {
        let who = StreetPose.still(id, act)
        who.u = u; who.px = x; who.py = y - 6.4 * u
        var all: [(at: SIMD4<Double>, color: SIMD3<Double>)] = light > 0.01 ? [(SIMD4(x, who.py - 24 * u, 26 * u, 0), StreetGlow.warm * (1.75 * light))] : []
        let color = act == .stopped ? StreetGlow.red : StreetGlow.lantern, hx = x + who.sp.plx.x * u, hy = who.py + who.sp.ply.x * u, isLit = who.sp.lant.x > 0.02
        if isLit { all.append(Self.shine(x: hx, y: hy, size: u * 0.6, color: color, reach: 150 * u / 4.6, strength: 1.25)) }
        let amb = isDay ? StreetGlow.crewDay : StreetGlow.counterNight
        lights(all, ambient: amb)
        let crew = Self.crew(who, ambient: amb)
        put(.body, x - 14 * u, who.py - 15 * u, 28 * u, 29 * u, crew: crew)
        put(.arms, x - 14 * u, who.py - 15 * u, 28 * u, 29 * u, crew: crew)
        if isLit { lantern(x: hx, y: hy, size: u * 0.6, color: color) }
        lights([], ambient: ambient)
    }
}

/// What one of the crew does.
enum StreetAct: Hashable {
    /// 1 reads, 2 writes, 3 tests, 4 builds, 5 looks at the app.
    case works(Int)
    /// Asks you something, was stopped, tells of an alert: with a lantern.
    case asks, stopped, alarm
    /// Awake with nothing in its hands, or asleep.
    case stands, sleeps
    case glad, sad
}

/// Where the parts of a body go for what it does. Springs take it there.
struct StreetPose {
    var shut = 0.0, curve = -1.0, smile = 0.0, mouth = 0.0, flat = 0.0, brow = 1.0, pupil = 1.0, droop = 0.0, lean = 0.0, lx = 0.0, ly = 0.0, tool = 0, lant = 0.0, glow = 0.0
    var pl = SIMD2(-5.2, 6.1), pr = SIMD2(5.2, 6.1)
    /// The tool's own two parts; nil leaves them.
    var ta: Double?, tb: Double?
    /// The hammer is down.
    var isDown = false

    /// `k`: seconds it has worked; `isBusy`: it types now. `t`: seconds since it became sad.
    init(_ act: StreetAct, k: Double = 0, isBusy: Bool = false, t: Double = 0) {
        switch act {
        case .works(let kind):
            tool = kind; ly = 0.72
            switch kind {
            case 1:
                pl = SIMD2(-5.7, 5); pr = SIMD2(5.7, 5)
                let c = (k + 1.2).truncatingRemainder(dividingBy: 2.9), a = c > 2.3 ? (c - 2.3) / 0.6 : 0
                ta = a
                if a > 0 { pr = SIMD2(5.6 - 1.2 * sin(a * 3.14), 5 - 1.6 * sin(a * 3.14)) }
                lx = sin(k * 1.9) * 0.55
            case 2:
                let on = isBusy ? 0.75 : 0
                pl = SIMD2(-5.7, 5.5 - on * max(0, sin(k * 21))); pr = SIMD2(5.7, 5.5 - on * max(0, sin(k * 21 + 2.4)))
                glow = 0.9; lx = sin(k * 2.6) * 0.4
            case 3:
                let a = min(4, (k * 0.62).truncatingRemainder(dividingBy: 5.4)), z = max(0, sin(a.truncatingRemainder(dividingBy: 1) * 6.28)) * 0.7
                ta = a; tb = 0
                pl = SIMD2(-5.8, 5.6); pr = SIMD2(8.6, 1.9 - z)
                ly = 0.6; lx = 0.35 + 0.12 * min(3, a.rounded(.down))
            case 4:
                let c = (k * 1.45).truncatingRemainder(dividingBy: 1), hit = c < 0.28 ? ease(0, 0.28, c) : 1 - ease(0.34, 0.95, c)
                tb = hit; ta = 1; isDown = c < 0.28
                pr = SIMD2(8.2 - hit * 3, 1.2 + hit * 1.3); pl = SIMD2(-6.2, 5)
                ly = 0.6; lx = -0.15; brow = 0.6
            default:
                let p = (k / 1.5).truncatingRemainder(dividingBy: 1)
                ta = (((k / 1.5).rounded(.down) + ease(0.55, 1, p)) * 0.5).truncatingRemainder(dividingBy: 1)
                pr = SIMD2(6.6, 4.4 - 0.5 * ease(0.5, 0.9, p)); pl = SIMD2(-5.8, 5.6)
                lx = 0.85; ly = 0.55; glow = 0.45; lean = 0.03
            }
        case .asks: lant = 1; pr = SIMD2(6.4, 5.2); pl = SIMD2(-8.6, -3.4); mouth = 0.75; lx = 0.12; ly = -0.1; pupil = 1.08
        case .stopped: lant = 1; pr = SIMD2(6.4, 5.2); pl = SIMD2(-8.6, -2.6); brow = 0.45; flat = 1; droop = 0.55; ly = 0.25
        case .alarm: lant = 1; pr = SIMD2(6.4, 5.2); pl = SIMD2(-8.6, -3.2); brow = 0.7; pupil = 0.8; mouth = 0.55
        case .stands: break
        case .sleeps: shut = 1; curve = 1; smile = 1; pl = SIMD2(-5.4, 6); pr = SIMD2(5.4, 6)
        case .glad: shut = 1; curve = 1; smile = 1; pl = SIMD2(-8.6, -5.2); pr = SIMD2(8.6, -5.4)
        case .sad: droop = 1; brow = 0.5; flat = 1; lx = sin(t * 18) * 0.8; pl = SIMD2(-5, 6); pr = SIMD2(5, 6)
        }
    }

    /// One who is there already, in the middle of what it does.
    @MainActor static func still(_ id: String, _ act: StreetAct) -> StudioWho {
        let seat = StudioCast.seat(id, not: []), who = StudioWho(id: id, kin: id == "host" ? .host : StudioKin.all[seat], kinIndex: seat)
        let p = StreetPose(act, k: who.seed)
        who.sp.duck.jump(0)
        who.sp.go(p)
        who.sp.curve.go(p.curve)
        who.held = p.tool; who.ta = p.ta ?? 0; who.tb = p.tb ?? 0
        who.sp.tool.go(p.tool == 0 ? 0 : 1)
        who.sp.f.go(p.lant); who.sp.there.go(1)
        who.sp.settle()
        return who
    }
}
extension StudioWho.Springs {
    mutating func go(_ p: StreetPose) {
        lx.go(p.lx); ly.go(p.ly); shut.go(p.shut)
        if p.shut > 0.5 { curve.go(p.curve) }
        smile.go(p.smile); mouth.go(p.mouth); flat.go(p.flat); brow.go(p.brow); pupil.go(p.pupil); droop.go(p.droop); lean.go(p.lean)
        plx.go(p.pl.x); ply.go(p.pl.y); prx.go(p.pr.x); pry.go(p.pr.y); lant.go(p.lant); glow.go(p.glow)
    }
}
