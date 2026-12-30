import Foundation

/// The band as parts for the renderer: the street's own (`StreetParts`), from the sky to the planks.
extension BandEngine {
    private typealias Glow = StreetGlow
    private var ambient: SIMD3<Double> { isDay ? Glow.day : Glow.night }
    /// The shed's walls: tarred boards, by day a warm grey.
    private var tar: SIMD3<Double> { isDay ? SIMD3(0.36, 0.31, 0.27) : SIMD3(0.115, 0.105, 0.105) }

    private func color(_ who: StudioWho, _ mood: BandScene.Mood?) -> SIMD3<Double> { mood == .failed ? Glow.red : Glow.lantern }
    private var lanterns: [(at: SIMD4<Double>, color: SIMD3<Double>)] {
        let own = houses.map { ($0.who, Optional($0.data.mood)) } + (host.sp.there.x > 0.02 ? [(host, nil)] : [])
        return own.filter { $0.0.sp.lant.x > 0.02 }.prefix(10).map { who, mood in
            (SIMD4(who.px + who.sp.plx.x * who.u, who.py + who.sp.ply.x * who.u + 8.3 * who.u * 0.6, (size.isBig ? 150 : 105) * (mood == .failed ? 0.8 : 1), 1), color(who, mood) * (1.15 * who.sp.lant.x * min(1, who.sp.there.x) * ease(0.3, 0.9, who.sp.f.x)))
        }
    }

    /// All that stands still between two changes.
    func drawStill(into p: inout StreetPicture, scale: Double) {
        let w = size.width, bar = Double(DK.bar), H = max(size.window, size.foot + bar + 40), seaAt = size.water + bar
        p.begin(width: w, height: size.height, scale: scale, isDay: isDay, water: size.water)
        p.lights(lanterns, ambient: ambient)
        // The sky goes on from the one behind the bar, without a seam.
        let top = bar * (1 - seaAt / H) / (1 - bar / H) - bar
        p.put(.sky, 0, 0, w, size.foot + 2, SIMD4(size.water, w, size.foot, top), SIMD4(-4000, 0, 0, 0), SIMD4(Glow.lamp, 0))
        p.quay(width: w, y: size.quay, foot: size.foot, end: w + 60, pools: houses.filter { $0.up.x > 0.02 }.prefix(24).map { h in
            let s = shape(h), lamp = h.lamp.x
            return (SIMD3(h.x.x, s.glass * 0.46, max(lamp, (h.data.isShed ? 0.55 : 0.10) * max(h.amb.x, h.red.x)) * h.up.x * h.dim.x), lamp > max(h.amb.x, h.red.x) * 0.3 ? Glow.warm : h.red.x > h.amb.x ? Glow.red : Glow.amber)
        })
        // Under the planks the front of the quay, for the groups' words: dark wood, by day too.
        p.front(width: w, y: size.quay + size.lip, height: size.foot - size.quay - size.lip + 3)
        for h in houses { draw(h, into: &p) }
        for q in parcels where q.al.x > 0.01 {
            p.parcel(x: q.x.x, y: q.y.x - 2 * q.hover.x + (1 - q.al.x) * 14, size: q.z.x, body: q.data.mood == .idle ? tar * 1.5 : q.kin.body, hover: q.hover.x, alpha: q.al.x * q.dim.x)
        }
        // What is not read lies in fog: banks of it over the quay, each of its own size.
        if fog.x > 0.004 {
            let tall = size.isBig ? 96.0 : 66
            for (x, y, wide, high, much) in [(0.13, 0.50, 0.15, 0.80, 0.9), (0.40, 0.85, 0.22, 1.10, 1), (0.66, 0.42, 0.17, 0.74, 0.85), (0.90, 0.95, 0.15, 1.05, 1)] { p.fog(w * x, size.quay - tall * y, w * wide, tall * high, fog.x * much) }
        }
    }

    private func draw(_ h: BandHouse, into p: inout StreetPicture) {
        guard h.up.x > 0.004 else { return }
        let s = shape(h), big = size.isBig, own = h.data.isShed ? tar : h.who.kin.body
        // Where nobody is at work the colour of the walls goes back into the dusk.
        let grey = (own.x + own.y + own.z) / 3 * SIMD3(0.86, 0.98, 1.16), kin = own + (grey - own) * (h.data.isShed ? 0 : h.old.x * (isDay ? 0.4 : 0.6)), body = SIMD3(max(kin.x, 0.02), max(kin.y, 0.02), max(kin.z, 0.02)), dim = h.dim.x, lamp = h.lamp.x, sign = max(h.amb.x, h.red.x)
        let from = size.quay - (big ? 6 : 4), q0 = 1 - h.full.x
        p.wall(StreetWall(x: h.x.x, width: h.w.x, eaves: s.eaves, foot: size.quay, roof: s.roof, isFlat: h.data.isFlat || h.data.isShed, body: kin, light: max(lamp, sign * (h.data.isShed ? 0.35 : 0.12)), dim: dim))
        guard h.up.x > 0.3 else { return }
        let shown = ease(0.3, 1, h.up.x), signColor = h.red.x > h.amb.x ? Glow.red : Glow.amber, backs = isDay ? 0.52 : 0.30
        if h.data.isShed {
            var door = StreetPane(x: s.left, y: size.quay - (big ? 74 : 46), width: s.glass, height: big ? 70 : 43, light: max(lamp * 0.8, sign * 0.72) * dim * shown, color: lamp > sign ? Glow.warm : signColor, body: body)
            door.there = shown; door.frame = 2; door.quiet = q0 * h.old.x; door.back = backs; door.hover = h.hover.x
            door.lamp = 0
            p.window(door)
            return
        }
        // The ground floor: the room of the one who lives here.
        let floor = min(size.ground - (big ? 6 : 4), size.quay - s.eaves - 4)
        guard floor > 8 else { return }
        var ground = StreetPane(x: s.left, y: size.quay - floor - 2, width: s.glass, height: floor, light: max(lamp * 0.95, sign * 0.15) * dim * shown * (1 + 0.12 * h.hover.x), color: lamp > 0.05 ? Glow.warm : signColor, body: body)
        ground.there = shown; ground.room = size.ground; ground.frame = 2; ground.lamp = lamp > 0.05 ? 1.25 * min(1, lamp) : 0; ground.hover = h.hover.x
        ground.quiet = h.old.x * q0; ground.back = isDay ? 0.45 : 0.25
        p.window(ground)
        // Upstairs a window for each helper; the others are dark.
        let n = h.w.x < 52 ? 1 : h.w.x < 84 ? 2 : 3, space = big ? 6.0 : 4, wide = (s.glass - space * Double(n - 1)) / Double(n), tall = size.storey - (big ? 14 : 8), y = from - floor - (big ? 12 : 8) - tall
        if y > s.eaves, tall > 3 {
            for i in 0..<n {
                let on = h.kids[i].x * (1 - h.old.x * 0.7), mood = i < h.data.kids.count ? h.data.kids[i] : .idle
                var v = StreetPane(x: s.left + Double(i) * (wide + space), y: y, width: wide, height: tall, light: on * 0.72 * dim * shown * (1 + 0.2 * h.hover.x), color: mood == .waiting ? Glow.amber : mood == .failed ? Glow.red : Glow.warm, body: body)
                v.there = shown; v.quiet = (1 - on) * q0; v.back = isDay ? 0.45 : 0.25; v.kind = 0; v.hover = h.hover.x
                p.window(v)
            }
        }
        if lamp > 0.004 || sign > 0.01 { bench(h, into: &p) }
        if h.par.x > 0.02 { p.parcel(x: h.x.x, y: size.quay + 2, size: (big ? 2.7 : 2) * h.par.x * min(1, h.w.x / 70), body: kin, hover: 0.4 + 0.6 * h.hover.x, alpha: clamp01(h.par.x * 2) * dim) }
    }
    private func bench(_ h: BandHouse, into p: inout StreetPicture) {
        let s = shape(h), lamp = h.lamp.x
        p.bench(x: h.x.x, width: s.glass, foot: size.quay, deep: size.isBig ? 12 : 10, light: max(lamp, max(h.amb.x, h.red.x) * 0.16) * h.up.x * h.dim.x, color: lamp > 0.05 ? Glow.warm * 1.5 : h.red.x > h.amb.x ? Glow.red : Glow.amber)
    }

    // MARK: Who moves is drawn over the kept picture

    func drawMovers(into p: inout StreetPicture, scale: Double) {
        p.begin(width: size.width, height: size.height, scale: scale, isDay: isDay, water: size.water)
        for h in houses.filter({ !$0.data.isShed && $0.who.sp.there.x > 0.01 && $0.up.x > 0.3 }).sorted(by: { ($0.who.sp.f.x, $0.who.px) < ($1.who.sp.f.x, $1.who.px) }) { draw(h.who, of: h, into: &p) }
        if host.sp.there.x > 0.02 { draw(host, of: nil, into: &p) }
    }
    private func draw(_ who: StudioWho, of h: BandHouse?, into p: inout StreetPicture) {
        let s = who.sp, u = who.u, x = who.px, y = who.py, f = clamp01(s.f.x), z = u * 0.6, hx = x + s.plx.x * u, hy = y + s.ply.x * u, color = color(who, h?.data.mood), isIn = h != nil && f < 0.03
        var lights: [(at: SIMD4<Double>, color: SIMD3<Double>)] = []
        let lamp = (h.map { max($0.lamp.x, 0.22) * $0.dim.x } ?? (scene.isHostGlad ? 2.1 : 0.3)) * (1 - 0.7 * f)
        if lamp > 0.01 { lights.append((SIMD4(x, y - 24 * u, 62 * u / 2.4, 0), Glow.warm * (1.75 * lamp))) }
        if s.lant.x > 0.02 { lights.append((SIMD4(hx, hy + 8.3 * z, 150 * u / 4.6, 1), color * (1.25 * s.lant.x))) }
        let amb = isDay ? Glow.crewDay : f > 0.5 ? Glow.counterNight : Glow.night, crew = StreetPicture.crew(who, ambient: amb)
        let bx = x - 14 * u, by = y - 15 * u, bw = 28 * u, bh = 29 * u
        let inside: StreetPicture.Box? = isIn ? .init(x: 0, y: 0, w: size.width, h: size.quay - size.bench + 0.4 * u) : nil
        p.clip = inside
        p.lights(lights, ambient: amb)
        p.put(.body, bx, by, bw, bh, crew: crew)
        p.clip = nil
        if let h, f < 0.1 { bench(h, into: &p) }
        if !isIn || s.there.x > 0.8 { p.put(.arms, bx, by, bw, bh, crew: crew) }
        if s.lant.x > 0.02 { p.lantern(x: hx, y: hy, size: z, color: color, on: s.lant.x, swing: s.swing.x) }
    }
}
