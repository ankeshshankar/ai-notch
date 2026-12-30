import Foundation

/// The street as parts for the renderer. The order is the order of the picture, from the sky to the counter.
extension StreetEngine {
    private typealias Glow = StreetGlow
    private typealias Row = SIMD4<Double>
    /// The bars of the windows are the clock: every 5 minutes, or every half hour when more is shown.
    private var mark: (y: Double, step: Double, strength: Double) {
        let five = 5 * ppm, step = five >= 21 ? 5.0 : 30, space = step * ppm
        return (y((now / step).rounded(.down) * step), space, five >= 21 ? ease(21, 27, five) : ease(13, 20, space) * (1 - ease(17, 21, five)))
    }
    private func bench(_ p: inout StreetPicture, _ h: StreetHouse) {
        p.bench(x: h.cx, width: h.gw, foot: floorY, deep: size.isBig ? 12 : 10, light: max(h.lamp.x, h.amb.x * 0.16) * h.op, color: h.lamp.x > 0.05 ? Glow.warm * 1.5 : h.data.mood == .failed ? Glow.red : Glow.amber)
    }
    private var lanterns: [(at: SIMD4<Double>, color: SIMD3<Double>)] {
        figures().compactMap { w in
            let s = w.who.sp
            guard s.lant.x > 0.02, let item = w.item else { return nil }
            let u = blend(size.u, size.fu, clamp01(s.f.x)), red = item.data.isRed
            return (Row(w.who.px + s.plx.x * u, w.who.py + s.ply.x * u + 8.3 * u * 0.6, (size.isBig ? 150 : 110) * (red ? 0.8 : 1), 1), (red ? Glow.red : Glow.lantern) * (1.15 * s.lant.x * s.there.x * ease(0.3, 0.9, s.f.x)))
        }.prefix(10).map { $0 }
    }

    /// All that stands still between two changes.
    func drawStreet(into p: inout StreetPicture, scale: Double) {
        let big = size.isBig, red = alarm.x, known = kProduction.x, foot = floorY + 4, mark = mark, low = low
        let lamp = StreetLamp(color: StudioLight.mix(Glow.lamp, Glow.alarm, red), light: blend(StreetLamp.white.light, StreetLamp.red.light, red) * known, beam: blend(StreetLamp.white.beam, StreetLamp.red.beam, red) * (1 - 0.35 * findA.x) * known)
        p.begin(width: width, height: height, scale: scale, isDay: isDay, water: nowY + size.gf * 0.30)
        p.lights(lanterns, ambient: p.ambient)
        p.air(width: width, foot: counterY, water: nowY + size.gf * 0.30, edge: edge, lampX: lightX, lampY: size.lamp, lamp: lamp, turn: turn.x)

        // Production, and what went out.
        p.lighthouse(x: lightX, lampY: size.lamp, foot: foot, half: size.lh, lamp: lamp)
        let s = size.lh / 26
        for r in releases {
            let to = r.data.to ?? now
            guard to > low, nBuilds.x > 0.004 else { continue }
            let y1 = y(max(r.data.from, low)), y2 = max(y(to), y1 + 4), half = StreetPicture.shaft(at: y1, lampY: size.lamp, foot: foot, half: size.lh)
            let w = r.data.kind == .production ? 2 * half - 7 * s : r.data.kind == .dev ? 13 * s : 23 * s, bad = r.data.isBad, quiet = r.data.to == nil ? 0 : 1 - relFull.x
            p.window(StreetPane(x: lightX - w / 2, y: y1 + 1.5, width: w, height: y2 - y1 - 3, light: r.light.x * blend(1, bad ? (isDay ? 0.85 : 0.50) : 0.20, quiet), color: bad ? Glow.red : r.data.isPaused ? Glow.amber : Glow.warm,
                                there: nBuilds.x * ease(0, 3, y2 - y1), hover: r.hover.x, quiet: quiet, back: bad ? 0 : 0.34, bars: (mark.y, mark.step, mark.strength * 0.8)))
        }
        if scene.production != .off { p.fog(lightX, size.lamp + 4, big ? 92 : 66, big ? 58 : 44, 1 - known) }
        if scene.builds != .off {
            let last: Double = if case .lost(let at) = scene.builds { at ?? low } else { low }
            let y0 = y(max(last, low)), y1 = floorY - 6
            p.fog(lightX, (y0 + y1) / 2, big ? 64 : 46, max(60, (y1 - y0) * 0.72), 1 - kBuilds.x)
        }

        // The quay, with the light that falls out of each house.
        p.quay(width: width, y: floorY, foot: counterY, end: edge, pools: houses.filter { $0.op > 0.02 }.prefix(StreetPicture.pools).map { h in
            (SIMD3(h.cx, h.gw * 0.46, max(h.lamp.x, h.amb.x * 0.10) * h.op * h.dim.x), h.lamp.x > h.amb.x * 0.3 ? Glow.warm : h.data.mood == .failed ? Glow.red : Glow.amber)
        })
        p.clip = rowClip
        for h in houses { draw(h, into: &p, mark) }
        p.clip = nil
        reels(into: &p)
        counter(into: &p)
        parcels(into: &p)
    }

    private func reels(into p: inout StreetPicture) {
        guard !reels.isEmpty else { return }
        var place: [String: Int] = [:]
        for r in reels {
            if r.data.isStray {
                p.lights(lanterns, ambient: SIMD3(repeating: isDay ? 0.4 : 0.10 + 0.1 * r.hover.x))
                p.reel(x: strayX, y: floorY + 1, size: size.isBig ? 1.75 : 1.4, turn: r.turn, alpha: 1)
                continue
            }
            guard let h = house(r.data.house), h.op > 0.02 else { continue }
            let n = place[h.id, default: 0]
            place[h.id] = n + 1
            guard n < 1 else { continue }
            p.lights(lanterns, ambient: SIMD3(repeating: isDay ? 0.4 : 0.10 + 0.1 * r.hover.x))
            p.reel(x: reelX(h), y: floorY + 1, size: size.isBig ? 1.75 : 1.4, turn: r.turn, alpha: h.op * (1 - h.sel.x))
        }
        p.lights(lanterns, ambient: p.ambient)
    }
    /// The end of the street, for what no house stands for.
    var strayX: Double { edge - (size.isBig ? 6 : 5) }
    func reelX(_ h: StreetHouse) -> Double { h.gl + h.gw + (size.isBig ? 9 : 7) }

    private func counter(into p: inout StreetPicture) {
        let front = figures().filter { $0.who.sp.f.x > 0.5 && $0.who.sp.there.x > 0.5 }.max { $0.who.sp.lant.x < $1.who.sp.lant.x }
        p.front(width: width, y: counterY, height: size.counter, who: front?.who.px ?? 0, there: front.map { clamp01($0.who.sp.there.x * 2 - 1) } ?? 0)
    }
    private func parcels(into p: inout StreetPicture) {
        let big = size.isBig, scale = shelf.scale, z = (big ? 4.1 : 3.0) * scale
        for q in parcels {
            let al = q.al.x * (q.data.isLetter ? nIssues.x : nReviews.x)
            guard al > 0.01, let x = q.x?.x else { continue }
            let y = counterY - 3 - 2 * q.hover.x + (1 - al) * 16
            if q.data.isLetter { p.letter(x: x, y: y, size: (big ? 1.9 : 1.35) * scale, hover: q.hover.x, alpha: al * q.dim) } else { p.parcel(x: x, y: y, size: z * 0.98, body: q.kin.body, hover: q.hover.x, alpha: al * q.dim) }
        }
        if scene.others > 0 { p.pile(x: pilePlace, y: counterY - 3, size: (big ? 1.9 : 1.4) * scale, count: scene.others, hover: pileHover.x, alpha: nReviews.x) }
        let reviews = scene.reviews == .off ? 0 : 1 - kReviews.x, issues = scene.issues == .off ? 0 : 1 - kIssues.x, y = counterY - (big ? 20 : 16), w = big ? 46 * scale : 26, h = big ? 34.0 : 26
        for q in parcels { if let x = q.x?.x { p.fog(x, y, w, h, (q.data.isLetter ? issues : reviews) * 0.92) } }
        p.fog(pilePlace, y, w * 0.8, h, reviews * 0.92)
    }

    private func draw(_ h: StreetHouse, into p: inout StreetPicture, _ mark: (y: Double, step: Double, strength: Double)) {
        guard h.up.x >= 0.004, h.X + h.W / 2 > size.left - 30, h.X - h.W / 2 < edge + 30 else { return }
        let kin = h.who.who.kin.body, body = SIMD3(max(kin.x, 0.02), max(kin.y, 0.02), max(kin.z, 0.02)), dim = h.dim.x, work = h.lamp.x
        p.wall(StreetWall(x: h.X, width: h.W, eaves: h.wall, foot: floorY, roof: h.roof, isFlat: h.data.isFlat, body: kin, light: max(work, h.amb.x * 0.12), dim: dim, plain: h.plain.x, quiet: 1 - h.full.x, quietFrom: h.yNow))
        guard h.op >= 0.01 else { return }
        let q0 = 1 - h.full.x, back = isDay ? 0.52 : 0.30, dq = blend(1, isDay ? 0.35 : 0.42, q0), wq = blend(1, isDay ? 1.25 : 0.52, q0), soft = blend(1, dim, 0.6)
        let open = h.data.mood == .working && h.step?.to == nil, resting = h.data.mood == .done || h.data.mood == .idle, left = h.gl, wide = h.gw
        func pane(_ y: Double, _ tall: Double, _ light: Double, _ color: SIMD3<Double>) -> StreetPane { StreetPane(x: left, y: y, width: wide, height: tall, light: light, color: color, body: body, bars: mark) }
        // The ground floor is now.
        var ground = pane(nowY + 3, size.gf - 3, max(work * 0.95, h.amb.x * 0.15) * dim, work > 0.05 ? Glow.warm : h.data.mood == .failed ? Glow.red : Glow.amber)
        ground.there = h.op; ground.room = size.gf; ground.frame = 2; ground.lamp = work > 0.05 ? 1.25 : 0; ground.bars.strength = 0
        if resting { ground.quiet = q0; ground.back = isDay ? 0.45 : 0.25 }
        p.window(ground)
        let many = join.x, current = h.step?.id
        if many < 0.99 {
            for r in h.requests {
                for s in r.steps {
                    let d = s.data
                    if let to = d.to, to <= h.lo { continue }
                    let y2 = d.to.map { y($0) } ?? nowY, from = y(max(d.from, h.lo)), y1 = d.waits && d.to == nil ? min(from, y2 - 9) : from, isNow = open && d.id == current
                    let tall = isNow ? floorY - y1 - 2 : y2 - y1 - 4
                    if tall < 1, !isNow, y2 - y1 < 1.2 { continue }
                    let past = d.to == nil ? 0 : 1 - ease(0.2, 0.95, s.light.x), l = s.light.x * (1 + 0.35 * s.hover.x * (1 - s.light.x)) * blend(1, d.waits ? wq : dq, past)
                    var v = pane(y1 + 2, max(1.6, tall), l * (isNow ? dim : 1) * soft, d.waits ? (d.isRed ? Glow.red : Glow.amber) : isNow ? Glow.warm : d.isRed ? Glow.red : Glow.past)
                    v.quiet = q0 * past; v.back = d.waits ? 0 : back; v.kind = d.waits ? 0 : Double(d.kind); v.there = h.op; v.hover = s.hover.x
                    if isNow { v.room = size.gf; v.lamp = 1.25 }
                    p.window(v)
                }
            }
        }
        if many > 0.01 {
            for r in h.requests {
                if let to = r.data.to, to <= h.lo { continue }
                let y2 = r.data.to.map { y($0) } ?? nowY, y1 = y(max(r.data.from, h.lo)), isNow = open && r.data.to == nil, tall = isNow ? floorY - y1 - 2 : y2 - y1 - 3
                let past = isNow ? 0 : 1 - ease(0.2, 0.95, r.light.x), l = r.light.x * (1 + 0.35 * r.hover.x * (1 - r.light.x)) * blend(1, dq, past)
                var v = pane(y1 + 1.5, max(1.6, tall), (isNow ? l * dim : l) * soft, isNow ? Glow.warm : r.data.isBad ? Glow.red : Glow.past)
                v.quiet = q0 * past; v.back = back; v.kind = Double(r.data.kind); v.there = h.op * many; v.hover = r.hover.x
                if isNow { v.room = size.gf; v.lamp = 1.25 }
                p.window(v)
                for w in r.data.waits {
                    if let to = w.to, to <= h.lo { continue }
                    let b = w.to.map { y($0) } ?? nowY, from = y(max(w.from, h.lo)), a = w.to == nil ? min(from, b - 8) : from
                    var v = pane(a + 1.5, max(2, b - a - 3), (w.to == nil ? 1 : 0.55 * wq) * (r.isMatch ? 1 : 0.08), w.isRed ? Glow.red : Glow.amber)
                    v.quiet = w.to == nil ? 0 : q0; v.there = h.op * many; v.frame = 2
                    p.window(v)
                }
            }
        }
        if work > 0.004 || h.amb.x > 0.01 { bench(&p, h) }
        if h.par.x > 0.02 { p.parcel(x: h.cx, y: floorY + 2, size: (size.isBig ? 2.5 : 2) * h.par.x, body: kin, hover: 0.5, alpha: clamp01(h.par.x * 2) * dim * h.op) }
    }

    // MARK: Who moves is drawn over the kept street

    func drawMovers(into p: inout StreetPicture, scale: Double) {
        p.begin(width: width, height: height, scale: scale, isDay: isDay, water: nowY + size.gf * 0.30)
        for w in figures().filter({ !$0.isGone }).sorted(by: { ($0.who.sp.f.x, $0.who.px) < ($1.who.sp.f.x, $1.who.px) }) { draw(w, into: &p) }
    }
    private func draw(_ w: StreetWho, into p: inout StreetPicture) {
        let who = w.who, s = who.sp, u = who.u, x = who.px, y = who.py, f = clamp01(s.f.x)
        let z = u * 0.6, hx = x + s.plx.x * u, hy = y + s.ply.x * u, hang = 8.3 * z, glad = t - who.happyT < 0.9, color = glad ? SIMD3(1, 0.80, 0.56) : w.item?.data.isRed == true ? Glow.red : Glow.lantern
        var lights: [(at: SIMD4<Double>, color: SIMD3<Double>)] = []
        if w.light > 0.01 { lights.append((Row(x, y - 24 * u, 62 * u / 2.4, 0), Glow.warm * (1.75 * w.light))) }
        if s.lant.x > 0.02 { lights.append((Row(hx, hy + hang, 150 * u / 4.6, 1), color * (1.25 * s.lant.x))) }
        if w === host, w.want == nil { lights.append((Row(x + 60, y - 120, 170, 1), SIMD3(0.62, 0.50, 0.38))) }
        let amb = isDay ? Glow.crewDay : f > 0.5 ? Glow.counterNight : Glow.night
        let crew = StreetPicture.crew(who, ambient: amb)
        let bx = x - 14 * u, by = y - 15 * u, bw = 28 * u, bh = 29 * u
        let clip: StreetPicture.Box? = w.isCut ? {
            let foot = floorY - size.bench + 0.4 * u, row = rowClip
            return .init(x: row?.x ?? 0, y: 0, w: row?.w ?? width, h: foot)
        }() : nil
        p.clip = clip
        p.lights(lights, ambient: amb)
        p.put(.body, bx, by, bw, bh, crew: crew)
        p.clip = nil
        if let h = w.house, f < 0.1 {
            p.clip = rowClip
            bench(&p, h)
            p.clip = clip
        } else if f > 0.45 || w.house == nil {
            p.lights(lanterns, ambient: p.ambient)
            let left = min(bx, hx - 28 * z), right = max(bx + bw, hx + 28 * z)
            p.clip = .init(x: left, y: counterY - 9, w: right - left, h: size.counter + 10)
            counter(into: &p)
            p.clip = nil
            p.lights(lights, ambient: amb)
        }
        if !w.isCut || s.there.x > 0.8 {
            if w.house == nil, s.there.x < 0.995 { p.clip = .init(x: bx, y: by, w: bw, h: max(0, counterY - 3 + ease(0.93, 1, s.there.x) * 34 - by)) }
            p.put(.arms, bx, by, bw, bh, crew: crew)
            p.clip = nil
        }
        if s.lant.x > 0.02 { p.lantern(x: hx, y: hy, size: z, color: color, on: s.lant.x, swing: s.swing.x) }
        p.clip = nil
    }
}
