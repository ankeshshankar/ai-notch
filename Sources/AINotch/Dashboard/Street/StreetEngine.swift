import Foundation

extension Spring {
    /// A step that ends: within `eps` of its target it is there, and nothing has to be drawn for it any more.
    @inline(__always) mutating func glide(_ h: Double, _ eps: Double) {
        guard !isThere else { return }
        step(h)
        if abs(t - x) < eps, abs(v) < eps * 12 { x = t; v = 0 }
    }
    var isThere: Bool { x == t && v == 0 }
}
extension StudioWho.Springs {
    mutating func glide(_ h: Double) {
        withUnsafeMutableBytes(of: &self) { raw in
            let all = raw.bindMemory(to: Spring.self)
            for i in all.indices { all[i].glide(h, 0.004) }
        }
    }
    var areThere: Bool { withUnsafeBytes(of: self) { raw in raw.bindMemory(to: Spring.self).allSatisfy(\.isThere) } }
}

/// One of the crew on the street: at its bench in a house, or at the counter with a lantern.
@MainActor final class StreetWho {
    let who: StudioWho
    var burst = 0.0, nextBurst: Double?, k = 0.0
    var want: StreetItem?, item: StreetItem?
    var isAsking = false, wasUp = 0.0, isCut = false, isGone = true, light = 0.0
    var isHappy = false, counterX: Double?
    var box = StreetPicture.Box(x: 0, y: 0, w: 0, h: 0)
    weak var house: StreetHouse?

    init(id: String, kin: StudioKin, index: Int) {
        who = StudioWho(id: id, kin: kin, kinIndex: index)
        who.sp.duck.jump(0)
        who.sp.f.tune(0.56, 0.82); who.sp.there.tune(0.42, 0.86); who.sp.tool.tune(0.26, 0.9)
    }
    func random(_ t: Double, _ salt: Double = 0) -> Double {
        let v = sin(who.seed * 12.9898 + (t + salt) * 78.233) * 43758.5453
        return v - v.rounded(.down)
    }
}

/// One thing that needs you, on its way to the counter, at it, or leaving.
@MainActor final class StreetItem {
    var data: StreetScene.Item
    var al = Spring(0, 0.24, 1), px: Spring?
    var place = 9, at = 0.0, born: Double, isBusy = false, isOut = false
    init(_ data: StreetScene.Item, at t: Double) { self.data = data; born = t }
}

@MainActor final class StreetWindow {
    var data: StreetScene.Step
    var light: Spring, hover = Spring(0, 0.16, 1), isMatch = true
    init(_ data: StreetScene.Step) { self.data = data; light = Spring(data.to == nil ? data.waits ? 0.2 : 1 : data.waits ? 0.46 : 0.15, 0.5, 1) }
}
@MainActor final class StreetRequest {
    var data: StreetScene.Request
    var steps: [StreetWindow], light: Spring, hover = Spring(0, 0.16, 1), isMatch = true
    init(_ data: StreetScene.Request) { self.data = data; steps = data.steps.map(StreetWindow.init); light = Spring(data.to == nil ? 1 : 0.16, 0.5, 1) }
}

@MainActor final class StreetHouse {
    var data: StreetScene.House
    let who: StreetWho
    var requests: [StreetRequest]
    var x = Spring(0, 0.5, 0.96), w = Spring(0, 0.5, 0.96), up = Spring(0, 0.8, 0.94), dim = Spring(1, 0.3, 1), sel = Spring(0, 0.44, 1), lamp = Spring(0, 0.36, 1), amb = Spring(0, 0.4, 1)
    var par = Spring(0, 0.4, 0.7), plain = Spring(0, 0.4, 1), full = Spring(0, 0.30, 1), old: Spring, edge: Spring
    var isFresh = true, isSeen: Bool, isMatch = true
    // Where it stands in this frame.
    var X = 0.0, W = 0.0, gw = 0.0, gl = 0.0, cx = 0.0, lo = 0.0, wall = 0.0, roof = 0.0, top = 0.0, op = 0.0, yNow = 0.0
    /// 1 inside the row, 0 where the row is cut.
    var inside = 1.0

    init(_ data: StreetScene.House, who: StreetWho, now: Double) {
        self.data = data
        self.who = who
        requests = data.requests.map(StreetRequest.init)
        old = Spring(data.mood == .done || data.mood == .idle ? 1 : 0, 0.7, 1)
        isSeen = data.mood == .idle || (data.mood == .done && now - (data.requests.last?.to ?? data.since ?? now) > 20)
        edge = Spring(0, 0.6, 1)
        edge.jump(step?.from ?? data.first)
        who.house = self
    }
    var step: StreetScene.Step? { data.requests.last?.steps.last }
    var id: String { data.id }
    var start: Double { data.requests.last?.from ?? data.first }

    func take(_ next: StreetScene.House, now: Double) {
        if next.mood == .done, data.mood != .done { isSeen = false }
        if next.mood == .working || next.mood == .waiting { isSeen = false }
        if next.mood == .idle { isSeen = true }
        data = next
        requests = next.requests.map { r in
            guard let old = requests.first(where: { $0.data.id == r.id }) else { return StreetRequest(r) }
            old.data = r
            old.steps = r.steps.map { s in
                guard let was = old.steps.first(where: { $0.data.id == s.id }) else { return StreetWindow(s) }
                was.data = s
                return was
            }
            return old
        }
    }
}
@MainActor final class StreetRelease {
    var data: StreetScene.Release
    var light: Spring, hover = Spring(0, 0.16, 1), isMatch = true
    init(_ data: StreetScene.Release) { self.data = data; light = Spring(data.to == nil ? 1 : 0.6, 0.5, 1) }
}
@MainActor final class StreetParcel {
    var data: StreetScene.Parcel
    let kin: StudioKin
    var hover = Spring(0, 0.2, 0.8), al = Spring(0, 0.3, 1), x: Spring?, isOut = false, dim = 1.0
    init(_ data: StreetScene.Parcel, kin: StudioKin) { self.data = data; self.kin = kin }
}
@MainActor final class StreetReel {
    var data: StreetScene.Reel
    var hover = Spring(0, 0.2, 1), turn = 0.0
    init(_ data: StreetScene.Reel) { self.data = data }
}

/// The sizes of the big window and of the small one.
struct StreetSizes: Equatable {
    var isBig: Bool, line: Double, gf: Double, u: Double, top: Double, left: Double, right: Double, need: Double, rest: Double, counter: Double, card: Double, fu: Double, lamp: Double, lh: Double
    var gap: Double, gw: Double, sel: Double, place: [Double], pw: Double, bench: Double, button: Double, least: Double, most: Double
    static let big = StreetSizes(isBig: true, line: 62, gf: 68, u: 2.4, top: 134, left: 92, right: 262, need: 284, rest: 196, counter: 88, card: 122, fu: 4.6, lamp: 85, lh: 26, gap: 13, gw: 90, sel: 424, place: [30, 558], pw: 500, bench: 10, button: 34, least: 76, most: 168)
    static let small = StreetSizes(isBig: false, line: 59, gf: 54, u: 1.95, top: 118, left: 78, right: 138, need: 232, rest: 160, counter: 66, card: 104, fu: 3.7, lamp: 72, lh: 19, gap: 9, gw: 62, sel: 338, place: [20, 440], pw: 384, bench: 8.5, button: 32, least: 60, most: 120)
}

/// Everything that moves on the street: who lives there, what is lit, who comes to the counter. No drawing and no views in here.
@MainActor final class StreetEngine {
    enum Spot: Equatable {
        case step(house: String, request: String, step: String)
        case wait(house: String, request: String, step: String)
        case request(house: String, request: String)
        case wall(house: String), ground(house: String)
        case release(String), light
        var house: String? {
            switch self {
            case .step(let h, _, _), .wait(let h, _, _), .request(let h, _), .wall(let h), .ground(let h): h
            case .release, .light: nil
            }
        }
    }

    private(set) var width = 1440.0, height = 900.0, size = StreetSizes.big
    private(set) var scene = StreetScene(), shelf = StreetShelf(width: 1440)
    let lines = StreetShelf.Kind.allCases.map { StreetLine($0) }
    private(set) var houses: [StreetHouse] = [], releases: [StreetRelease] = [], parcels: [StreetParcel] = [], reels: [StreetReel] = []
    private(set) var queue: [StreetItem] = [], leaving: [StreetItem] = []
    let host = StreetWho(id: "host", kin: .host, index: 20)
    private var own: [String: StreetWho] = [:]
    /// Answered, and still in what the stores say for a moment.
    private var answered: [String: Double] = [:]
    private var timers: [(at: Double, run: () -> Void)] = []

    /// Seconds this street has been running, and the minute of the day it shows.
    private(set) var t = 0.0, now = 0.0
    /// The clock: the real one, or a set minute for pictures.
    var clock: () -> Double = { StreetScene.minute(Date().timeIntervalSince1970) }
    var isStill = false, isDay = false
    /// No work is shown while nobody looks.
    var hasBeat = true
    /// Reduce Motion in a window: what appears or goes may still fade.
    var hasFades = false
    /// More contrast is asked for: the past is as clear as what is pointed at.
    var isStrong = false

    // The street's own springs.
    private(set) var span = Spring(log(60), 0.62, 1), join = Spring(0, 0.5, 1), foot = Spring(284, 0.56, 1), alarm = Spring(0, 0.7, 1), turn = Spring(0, 3.2, 1), calm = Spring(0, 0.4, 1)
    private(set) var selA = Spring(0, 0.26, 1), timeA = Spring(0, 0.16, 1), findA = Spring(0, 0.3, 1), relFull = Spring(0, 0.30, 1), row = Spring(0, 0.6, 0.96)
    private(set) var kProduction = Spring(1, 0.6, 1), kBuilds = Spring(1, 0.6, 1), kReviews = Spring(1, 0.6, 1), kIssues = Spring(1, 0.6, 1)
    private(set) var nBuilds = Spring(1, 0.6, 1), nReviews = Spring(1, 0.6, 1), nIssues = Spring(1, 0.6, 1), pileHover = Spring(0, 0.2, 1)
    /// 0 on this page, 1 on another one.
    var cam = Spring(0, 0.62, 1)

    // What the pointer and the keys are on.
    var pointer: SIMD2<Double>?
    /// The pointer has not moved since something moved under it: 1 no hover, 2 no line of time either.
    var stale = 0
    var over: String?, hoverName: String?, hoverParcel: String?, hoverPile = false, hoverLine: StreetShelf.Kind?, hoverReel: String?, hoverLight = false, focus: String?
    private(set) var spot: Spot?
    private(set) var selected: String?
    /// The one whose words stay while its house closes.
    private(set) var shown: String?
    private(set) var find = "", found = 0
    private(set) var isAllDay = false
    private(set) var isOnPage = true

    // The place of things in this frame.
    private(set) var counterY = 0.0, floorY = 0.0, nowY = 0.0, topY = 0.0, ppm = 1.0, edge = 0.0, lightX = 0.0
    func y(_ minute: Double) -> Double { nowY - (now - minute) * ppm }
    func minute(atY y: Double) -> Double { now - (nowY - y) / ppm }
    var low: Double { now - exp(span.x) }

    init() { foot.jump(size.rest) }

    // MARK: What is known

    private static let minute = 1.0
    func figures() -> [StreetWho] { houses.map(\.who) + [host] + own.values.sorted { $0.who.id < $1.who.id } }
    func house(_ id: String?) -> StreetHouse? { id.flatMap { id in houses.first { $0.id == id } } }
    func item(_ id: String) -> StreetItem? { queue.first { $0.data.id == id } }
    private func figure(for i: StreetItem) -> StreetWho {
        switch i.data.who {
        case .host: return host
        case .house(let id):
            if let h = house(id), h.up.t > 0, h.who.want == nil || h.who.want === i { return h.who }
            return stranger(i, seat: StudioCast.seat(id, not: []))
        case .own(let id):
            let taken = Set(houses.map(\.who.who.kinIndex))
            return stranger(i, seat: StudioCast.seat(id, not: taken.count < StudioKin.all.count ? taken : []))
        }
    }
    private func stranger(_ i: StreetItem, seat: Int) -> StreetWho {
        if let w = own[i.data.id] { return w }
        let w = StreetWho(id: "own-" + i.data.id, kin: StudioKin.all[seat], index: seat)
        own[i.data.id] = w
        return w
    }

    func resize(_ w: Double, _ h: Double) {
        guard w != width || h != height, w > 0, h > 0 else { return }
        let was = size
        width = w; height = h
        size = w >= DashShellSize.big ? .big : .small
        shelf = StreetShelf(width: w)
        geometry()
        if was != size {
            foot.jump(queue.isEmpty ? size.rest : size.need)
            for i in queue + leaving where i.px != nil { i.px!.jump(size.place[min(i.place, 1)]) }
        }
        stale = 2
        layout(jump: true)
        parcelPlaces(jump: true)
        geometry()
    }

    /// What the stores say now. `jump` for the first look and for pictures.
    func set(_ next: StreetScene, jump: Bool = false) {
        let was = scene
        scene = next
        if jump { now = clock() }
        for h in next.houses {
            if let old = houses.first(where: { $0.id == h.id }) { old.take(h, now: now); old.up.go(1) } else {
                let any = Set(houses.map(\.who.who.kinIndex)), seat = StudioCast.seat(h.id, not: any.count < StudioKin.all.count ? any : [])
                let new = StreetHouse(h, who: StreetWho(id: h.id, kin: StudioKin.all[seat], index: seat), now: now)
                new.up.go(1)
                if jump { new.up.jump(1) }
                houses.append(new)
            }
        }
        for h in houses where !next.houses.contains(where: { $0.id == h.id }) {
            h.up.go(0)
            if selected == h.id { select(nil) }
        }
        // The row stands in the order it is given; a house that closes goes where it stood, beside the same neighbour.
        var row = next.houses.compactMap { n in houses.first { $0.id == n.id } }
        for (i, h) in houses.enumerated() where !row.contains(where: { $0 === h }) {
            let left = houses[..<i].last { l in row.contains { $0 === l } }
            row.insert(h, at: left.flatMap { l in row.firstIndex { $0 === l } }.map { $0 + 1 } ?? 0)
        }
        houses = row
        releases = next.releases.map { r in
            let one = releases.first { $0.data.id == r.id } ?? StreetRelease(r)
            one.data = r
            return one
        }
        for p in next.parcels {
            if let old = parcels.first(where: { $0.data.id == p.id && !$0.isOut }) { old.data = p } else { parcels.append(StreetParcel(p, kin: StudioKin.all[StudioCast.seat(p.id, not: [])])) }
        }
        for p in parcels where !next.parcels.contains(where: { $0.id == p.data.id }) { p.isOut = true }
        parcels.sort { a, b in
            (next.parcels.firstIndex { $0.id == a.data.id } ?? 99) < (next.parcels.firstIndex { $0.id == b.data.id } ?? 99)
        }
        parcelPlaces(jump: jump || was.parcels.isEmpty)
        reels = next.reels.map { r in
            let one = reels.first { $0.data.id == r.id } ?? StreetReel(r)
            one.data = r
            return one
        }
        items(next.items)
        if was.isAlarm, !next.isAlarm, !isStill, !jump { turn.x -= .pi }
        light()
        layout(jump: false)
        if jump { settle() }
    }
    private func items(_ next: [StreetScene.Item]) {
        answered = answered.filter { id, at in next.contains { $0.id == id } && t - at < 6 }
        for i in queue where !i.isBusy && !next.contains(where: { $0.id == i.data.id }) { drop(i) }
        for n in next where answered[n.id] == nil {
            if let old = queue.first(where: { $0.data.id == n.id }) { old.data = n; continue }
            let new = StreetItem(n, at: t)
            queue.insert(new, at: queue.firstIndex { $0.data.rank > n.rank } ?? queue.count)
        }
        arrange()
    }
    private func drop(_ i: StreetItem) {
        guard let at = queue.firstIndex(where: { $0 === i }) else { return }
        queue.remove(at: at)
        i.isOut = true
        i.al.go(0)
        leaving.append(i)
    }
    /// The other one steps forward: the queue turns by one behind the first.
    func turnQueue() {
        guard queue.count > 2 else { return }
        queue.append(queue.remove(at: 1))
        arrange()
    }
    /// An answer was given: a short sign of joy or of sorrow, and then it goes back to its house.
    func answer(_ id: String, isGlad: Bool) {
        guard let i = item(id), !i.isBusy else { return }
        i.isBusy = true
        let w = figure(for: i)
        if isGlad { w.who.happyT = t; w.isHappy = true } else { w.who.sadT = t }
        after(isStill ? 0.02 : isGlad ? 0.42 : 0.5) { [weak self] in
            guard let self else { return }
            answered[id] = t
            drop(i)
            arrange()
        }
    }
    /// It was put aside, not answered.
    func putAway(_ id: String) {
        guard let i = item(id) else { return }
        answered[id] = t
        drop(i)
        arrange()
    }
    /// False while it is too soon: it has just come, or has just moved to this place. `late` is the time since the last step.
    func isArmed(_ id: String, late: Double = 0) -> Bool {
        guard let i = item(id), !i.isBusy else { return false }
        return t + late - max(i.born, i.at) >= ApprovalCenter.armDelay
    }
    /// Time in which nothing was drawn, because nothing moved.
    func wait(_ s: Double) { if s > 0 { t += s } }
    func after(_ s: Double, _ run: @escaping () -> Void) { timers.append((t + s, run)) }

    /// Two of them have a place on the quay; the others wait behind, one press away.
    private func arrange() {
        for (n, i) in queue.enumerated() {
            if i.place != n, n < 2 { i.at = t + (i.place == 9 ? 0 : 0.2) }
            i.place = n
        }
        for i in queue {
            let goal = size.place[min(i.place, 1)]
            if i.px == nil { i.px = Spring(goal, 0.46, 0.92) } else if !leaving.isEmpty, !isStill {
                after(0.16) { [weak self, weak i] in
                    guard let self, let i, !i.isOut else { return }
                    i.px?.go(size.place[min(i.place, 1)])
                }
            } else { i.px?.go(goal) }
            i.al.go(i.place < 2 ? 1 : 0)
        }
        for f in figures() { f.want = nil }
        for i in queue where i.place < 2 {
            let f = figure(for: i)
            if f.want == nil { f.want = i } else { stranger(i, seat: f.who.kinIndex).want = i }
        }
        if (foot.t == size.rest) != queue.isEmpty { stale = 2 }
        layout()
    }

    // MARK: The row of houses

    private var room: Double { width - size.right - size.left }
    /// How much of the row does not fit, in points.
    private(set) var overflow = 0.0
    private func layout(jump: Bool = false) {
        let all = houses.filter { $0.up.t > 0 }, open = house(selected).flatMap { $0.up.t > 0 ? $0 : nil }
        let wide = open == nil ? 0 : min(size.sel, room * 0.5)
        func slim(_ h: StreetHouse) -> Double { all.count > 9 && h.isSeen ? (size.isBig ? 0.84 : 0.62) : 1 }
        let sum = all.reduce(0) { $0 + ($1 === open ? 0 : slim($1)) }
        // Sixteen (twelve in a small window) stand side by side; with more the row slides.
        let each = max(all.count > 9 ? min(size.least / 0.86, room / (size.isBig ? 16 : 12)) : size.least, min((room - wide) / max(1, sum), size.most))
        var x = size.left
        for h in all {
            let w = h === open ? wide : each * slim(h)
            if h.isFresh || jump { h.x.jump(x + w / 2); h.w.jump(w - size.gap); h.isFresh = false } else { h.x.go(x + w / 2); h.w.go(w - size.gap) }
            h.sel.go(h === open ? 1 : 0)
            h.plain.go(h === open ? 1 : 0)
            x += w
        }
        overflow = max(0, x - size.left - room - 1)
        var goal = min(row.t, overflow)
        if let open {
            // The opened house is seen whole.
            goal = min(goal, open.x.t - wide / 2 - size.left)
            goal = max(goal, open.x.t + wide / 2 - size.left - room)
        }
        if jump { row.jump(max(0, goal)) } else { row.go(max(0, goal)) }
        selA.go(open == nil ? 0 : 1)
        foot.go(queue.isEmpty ? size.rest : size.need)
        calm.go(queue.isEmpty ? 1 : 0)
    }
    /// How many houses are hidden before and after the part that is seen.
    var hidden: (before: Int, after: Int) {
        guard overflow > 0 else { return (0, 0) }
        let all = houses.filter { $0.up.t > 0 }
        return (all.filter { $0.x.t - row.t < size.left }.count, all.filter { $0.x.t - row.t > size.left + room }.count)
    }
    func turnRow(_ way: Double) {
        let goal = min(overflow, max(0, row.t + way * (room - size.least * 1.5)))
        guard goal != row.t else { return }
        stale = max(stale, 1)
        row.go(goal)
    }
    func scrollRow(_ dx: Double) {
        guard overflow > 0 else { return }
        row.jump(min(overflow, max(0, row.x - dx)))
        stale = 0
    }

    private func parcelPlaces(jump: Bool = false) {
        let last = pilePlace - shelf.gap, all = parcels.filter { !$0.isOut }
        for (i, p) in all.enumerated() {
            let goal = last - Double(all.count - 1 - i) * shelf.step
            if p.x == nil || jump { p.x = Spring(goal, 0.42, 0.92) } else { p.x!.go(goal) }
            p.al.go(1)
        }
        for p in parcels where p.isOut { p.al.go(0) }
        // One line for each kind; when one goes, the next closes up. Where the things have names, only the pile needs words.
        var n = 0.0
        for l in lines {
            let count = scene.count(l.kind), shows = count > 0 && (!shelf.isNamed || l.kind == .others)
            if count > 0 { l.count = count }
            if shows {
                if jump || l.al.x < 0.01 { l.row.jump(n) } else { l.row.go(n) }
                n += 1
            }
            l.al.go(shows ? 1 : 0)
        }
    }
    var pilePlace: Double { width - shelf.pile }

    // MARK: Light

    private func light() {
        let f = find.lowercased()
        func has(_ s: String?) -> Bool { s.map { $0.lowercased().contains(f) } ?? false }
        var n = 0
        for h in houses {
            let name = !f.isEmpty && (has(h.data.name) || has(h.data.repository))
            var any = name
            for r in h.requests {
                let whole = !f.isEmpty && has(r.data.words)
                var some = false
                for s in r.steps {
                    let m = f.isEmpty || name || whole || has(s.data.words)
                    s.isMatch = m
                    if !f.isEmpty, m { n += 1; some = true }
                    let base = s.data.to == nil ? (h.data.mood == .working ? 1 : 0.92) : s.data.waits ? 0.46 : 0.15
                    s.light.go(m ? (f.isEmpty ? base : max(base, 0.62)) : 0.045)
                }
                r.isMatch = f.isEmpty || name || whole || some
                if some || whole { any = true }
                r.light.go(!r.isMatch ? 0.045 : !f.isEmpty ? 0.62 : r.data.to == nil ? (h.data.mood == .working ? 1 : 0.17) : 0.16)
            }
            h.isMatch = f.isEmpty || any
            h.dim.go(!f.isEmpty && !any ? 0.38 : selected != nil && selected != h.id ? 0.72 : 1)
            h.lamp.go(h.data.mood == .working ? 1 : 0)
            h.amb.go(h.data.mood == .waiting || h.data.mood == .failed ? 1 : 0)
            h.par.go(h.data.mood == .done && !h.isSeen ? 1 : 0)
        }
        for r in releases {
            let m = f.isEmpty || has(r.data.name) || has(r.data.words) || "release".contains(f)
            if !f.isEmpty, m { n += 1 }
            r.isMatch = m
            r.light.go(m ? (r.data.to == nil ? 1 : f.isEmpty ? 0.6 : 0.8) : 0.05)
        }
        for p in parcels { p.dim = f.isEmpty || has(p.data.name) ? 1 : 0.25 }
        for l in lines where l.kind != .others {
            let own = parcels.filter { !$0.isOut && $0.data.isLetter == (l.kind == .issue) }
            l.dim = own.isEmpty || own.contains { $0.dim == 1 } ? 1 : 0.25
        }
        found = f.isEmpty ? 0 : n
        findA.go(f.isEmpty ? 0 : 1)
    }
    func search(_ q: String) {
        guard q != find else { return }
        find = q
        light()
    }
    func show(minutes: Double, allDay: Bool, jump: Bool = false) {
        isAllDay = allDay
        if jump { span.jump(log(minutes)); join.jump(allDay ? 1 : 0) } else {
            if abs(span.t - log(minutes)) > 0.02 { stale = 2 }
            span.go(log(minutes)); join.go(allDay ? 1 : 0)
        }
    }
    func select(_ id: String?) {
        if let id, house(id).map({ $0.up.t < 1 }) ?? true { return }
        guard id != selected else { return }
        stale = max(stale, 1)
        selected = id
        if let id { shown = id }
        if let h = house(id), h.data.mood == .done {
            after(isStill ? 0 : 0.5) { [weak self, weak h] in
                guard let self, let h, selected == h.id else { return }
                h.isSeen = true
                light()
            }
        }
        light()
        layout()
    }
    func markSeen(_ id: String) { house(id)?.isSeen = true; light() }
    func go(away: Bool) { isOnPage = !away; cam.go(away ? 1 : 0) }

    // MARK: Time

    private func geometry() {
        counterY = height - size.counter
        floorY = height - foot.x
        nowY = floorY - size.gf
        topY = size.top
        ppm = (nowY - topY) / exp(span.x)
        edge = width - size.right + size.gap + 2
        lightX = width - size.right * 0.5 + 2
    }
    private func place(_ h: StreetHouse) {
        let W = h.w.x, X = h.x.x - row.x, up = h.up.x
        h.X = X; h.W = W
        h.gw = max(6, min(size.gw, W - min(18, W * 0.36)))
        h.gl = blend(X - h.gw / 2, X - W / 2 + 16, h.sel.x)
        h.cx = h.gl + h.gw / 2
        h.lo = low
        h.wall = blend(floorY + 6, min(y(max(h.data.first, h.lo)) - 9, nowY - 16), up)
        h.roof = size.isBig ? 26 : 19
        h.top = h.wall - h.roof
        h.inside = overflow <= 0 && row.x < 0.5 ? 1 : ease(-0.1, 0.45, min(X - size.left, size.left + room - X) / max(1, W))
        h.op = ease(0.72, 1, up) * h.inside
        h.yNow = blend(min(y(max(h.edge.x, h.lo)), nowY - 9), floorY + 90, h.old.x)
    }
    /// The part of the window where houses are drawn, when the row is longer than it.
    var rowClip: StreetPicture.Box? { overflow > 0 || row.x > 0.5 ? .init(x: size.left - size.gap / 2, y: 0, w: room + size.gap / 2, h: height) : nil }

    private func pose(_ w: StreetWho, _ h: StreetHouse?, _ dt: Double) {
        let who = w.who, n = w.want, asks = n != nil, red = asks && n!.data.isRed && !n!.data.isAlert, alert = asks && n!.data.isAlert
        let calmHost = w === host && !asks && queue.isEmpty
        let happy = t - who.happyT < (w.isHappy ? 1.1 : 0.62), sad = t - who.sadT < 0.7
        let works = h != nil && h!.data.mood == .working && !asks && who.sp.f.x < 0.25 && !w.isHappy
        var pose = StreetPose(.stands)
        if works {
            // It moves when it really does something, and is still in between.
            if hasBeat, !isStill {
                if w.nextBurst == nil { w.nextBurst = t + 0.6 + w.random(0) * 4 }
                if t >= w.nextBurst! { w.burst = 1.1 + w.random(t) * 1.5; w.nextBurst = t + w.burst + 3 + w.random(t, 2) * 6 }
            }
            if w.burst > 0 { w.burst -= dt; w.k += dt }
            let k = w.k + who.seed
            pose = StreetPose(.works(h!.step.map { $0.kind == 0 || $0.kind > 5 ? $0.kind == 6 ? 5 : 2 : $0.kind } ?? 2), k: k, isBusy: w.burst > 0)
            if pose.isDown { who.hasHit = true } else if who.hasHit { who.hasHit = false; if w.burst > 0 { who.sp.sq.v += 1.1 } }
        } else if asks { pose = StreetPose(red ? .stopped : alert ? .alarm : .asks) } else if calmHost { pose = StreetPose(.sleeps) }
        if happy {
            let lant = pose.lant
            pose = StreetPose(.glad)
            pose.lant = lant
        }
        if sad { pose = StreetPose(.sad, t: t - who.sadT) }
        if let a = pose.ta { who.ta = a }
        if let b = pose.tb { who.tb = b }
        if let p = pointer, asks, !happy, !sad {
            let dx = p.x - who.px, dy = p.y - who.py, d = max(1, (dx * dx + dy * dy).squareRoot()), g = d < 420 ? clamp01(d / 60) * 0.8 : 0
            pose.lx = (blend(pose.lx, dx / d, g) * 12).rounded() / 12; pose.ly = (blend(pose.ly, dy / d, g) * 12).rounded() / 12
        }
        who.sp.f.go(h != nil ? (asks ? 1 : 0) : 1)
        who.sp.there.go(h != nil ? (asks || h!.data.mood == .working || who.sp.f.x > 0.02 ? 1 : 0) : (asks || calmHost ? 1 : 0))
        who.sp.go(pose)
        let tool = pose.tool
        if tool != who.held {
            who.sp.tool.go(0)
            if who.sp.tool.x < 0.06 || who.held == 0 { who.held = tool; who.sp.tool.x = min(who.sp.tool.x, 0.06) }
        } else { who.sp.tool.go(tool != 0 && who.sp.f.x < 0.05 ? 1 : 0) }
        if let n {
            let a = isStill ? 0 : max(0, Int(log2(max(0.01, (t - n.born - 0.5) / 9 + 1)).rounded(.down)))
            if who.nudge == nil { who.nudge = a }
            if a != who.nudge { who.sp.swing.v += 1.9; who.nudge = a }
            if !w.isAsking, !isStill { who.sp.swing.v += 2.2 }
            w.isAsking = true
            w.item = n
        } else { w.isAsking = false; who.nudge = nil }
        if !happy { w.isHappy = false }
    }

    /// Where the pointer is. Nothing under the bar, over a card, or before the pointer moved again.
    func hit(_ p: SIMD2<Double>) -> Spot? {
        let x = p.x, y = p.y
        guard isOnPage, y >= DashShellSize.bar else { return nil }
        let m = minute(atY: y)
        if abs(x - lightX) < 34 {
            for r in releases where nBuilds.t > 0 {
                if y > size.lamp + 20, m >= r.data.from - 1, r.data.to.map({ m <= $0 + 1 }) ?? (y < nowY + 4) { return .release(r.data.id) }
            }
            if y > size.lamp - 34, y < floorY + 14 { return .light }
        }
        guard y >= topY - 46, y <= floorY, rowClip.map({ x > $0.x && x < $0.x + $0.w }) ?? true else { return nil }
        for h in houses {
            guard abs(x - h.X) <= h.W / 2, h.up.x >= 0.9 else { continue }
            if y < h.top { return nil }
            if y > nowY { return .ground(house: h.id) }
            if join.t > 0.5 {
                for r in h.data.requests { for w in r.waits where m >= w.from && w.to.map({ m <= $0 }) ?? true { return .wait(house: h.id, request: r.id, step: w.id) } }
                for r in h.data.requests where m >= r.from && r.to.map({ m <= max($0, r.from + 4 / ppm) }) ?? true { return .request(house: h.id, request: r.id) }
            } else {
                for r in h.data.requests { for s in r.steps where m >= s.from && s.to.map({ m <= $0 }) ?? true { return .step(house: h.id, request: r.id, step: s.id) } }
            }
            return .wall(house: h.id)
        }
        return nil
    }

    func step(_ dt: Double) {
        t += dt
        while let i = timers.firstIndex(where: { t >= $0.at }) { timers.remove(at: i).run() }
        geometry()
        let raw = clock()
        if (raw - now) * ppm >= 0.5 || raw < now { now = raw }
        if let id = over, item(id) == nil { over = nil }
        aim()
        alarm.go(scene.isAlarm ? 1 : 0)
        for h in houses { pose(h.who, h, dt) }
        pose(host, nil, dt)
        for w in own.values { pose(w, nil, dt) }
        if isStill {
            // Nothing moves; the way to another page is a short fade.
            let from = cam.x
            settle()
            if hasFades { cam.x = from + min(max(cam.t - from, -dt / 0.16), dt / 0.16) }
        } else {
            let n = max(1, Int((dt / 0.0042).rounded(.up))), q = dt / Double(n)
            for _ in 0..<n { glide(q) }
        }
        for w in figures() {
            let f = w.who.sp.f.x
            if f > 0.985, w.wasUp < 0.985, !isStill { w.who.sp.sq.v += 4 }
            if f < 0.03, w.wasUp >= 0.03, !isStill { w.who.sp.sq.v += 3.6 }
            w.wasUp = f
        }
        for r in reels where r.data.id == hoverReel && !isStill { r.turn += dt * 3 }
        leaving.removeAll { $0.al.x < 0.01 && $0.al.t == 0 }
        own = own.filter { id, w in w.want != nil || w.who.sp.there.x > 0.02 || queue.contains { $0.data.id == id } }
        parcels.removeAll { $0.isOut && $0.al.x < 0.01 }
        let count = houses.count
        houses.removeAll { $0.up.t == 0 && $0.up.x < 0.004 }
        if houses.count != count { layout() }
        geometry()
        for h in houses { place(h) }
        for w in figures() { stand(w) }
    }
    private func aim() {
        let p = pointer != nil && over == nil && stale == 0 ? hit(pointer!) : nil
        spot = p
        for h in houses {
            for r in h.requests {
                r.hover.go(p == .request(house: h.id, request: r.data.id) ? 1 : 0)
                for s in r.steps { s.hover.go(p == .step(house: h.id, request: r.data.id, step: s.data.id) ? 1 : 0) }
            }
            h.full.go(isStrong || p?.house == h.id || hoverName == h.id || focus == h.id || selected == h.id || !find.isEmpty && h.isMatch ? 1 : 0)
            h.old.go(h.data.mood == .done || h.data.mood == .idle ? 1 : 0)
            h.edge.go(join.t > 0.5 ? h.start : h.step?.from ?? h.start)
        }
        var release = false
        for r in releases {
            let on = p == .release(r.data.id)
            r.hover.go(on ? 1 : 0)
            release = release || on || (!find.isEmpty && r.isMatch)
        }
        relFull.go(release || p == .light || hoverLight ? 1 : 0)
        kProduction.go(scene.production == .yes ? 1 : 0); kBuilds.go(scene.builds == .yes ? 1 : 0); kReviews.go(scene.reviews == .yes ? 1 : 0); kIssues.go(scene.issues == .yes ? 1 : 0)
        func was(_ k: StreetScene.Known) -> Double { k == .never || k == .off ? 0 : 1 }
        nBuilds.go(was(scene.builds)); nReviews.go(was(scene.reviews)); nIssues.go(was(scene.issues))
        for q in parcels { q.hover.go(q.data.id == hoverParcel || hoverLine == (q.data.isLetter ? .issue : .review) ? 1 : 0) }
        for r in reels { r.hover.go(r.data.id == hoverReel ? 1 : 0) }
        pileHover.go(hoverPile ? 1 : 0)
        let line = stale < 2 && over == nil && isOnPage && (pointer.map { $0.y > topY - 1 && $0.y < nowY + 1 && $0.x > 14 && $0.x < lightX + 40 } ?? false)
        timeA.go(line ? 1 : 0)
    }

    /// Every spring there is, once: `run` changes it, and says whether to go on.
    private func each(_ run: (inout Spring, Double) -> Void, figures all: (inout StudioWho.Springs) -> Void) {
        run(&span, 0.0004); run(&join, 0.004); run(&foot, 0.02); run(&alarm, 0.003); run(&turn, 0.002); run(&calm, 0.004); run(&selA, 0.004); run(&timeA, 0.004); run(&findA, 0.004); run(&relFull, 0.004); run(&row, 0.05); run(&cam, 0.001)
        run(&kProduction, 0.003); run(&kBuilds, 0.003); run(&kReviews, 0.003); run(&kIssues, 0.003); run(&nBuilds, 0.003); run(&nReviews, 0.003); run(&nIssues, 0.003); run(&pileHover, 0.01)
        for h in houses {
            run(&h.x, 0.02); run(&h.w, 0.02); run(&h.up, 0.002); run(&h.dim, 0.004); run(&h.sel, 0.002); run(&h.lamp, 0.004); run(&h.amb, 0.004); run(&h.par, 0.004); run(&h.plain, 0.004); run(&h.full, 0.004); run(&h.old, 0.004); run(&h.edge, 0.01)
            for r in h.requests { run(&r.light, 0.004); run(&r.hover, 0.01); for s in r.steps { run(&s.light, 0.004); run(&s.hover, 0.01) } }
        }
        for r in releases { run(&r.light, 0.004); run(&r.hover, 0.01) }
        for p in parcels { run(&p.hover, 0.01); run(&p.al, 0.004); if p.x != nil { run(&p.x!, 0.02) } }
        for l in lines { run(&l.al, 0.004); run(&l.row, 0.004) }
        for r in reels { run(&r.hover, 0.01) }
        for i in queue + leaving { run(&i.al, 0.004); if i.px != nil { run(&i.px!, 0.02) } }
        for w in figures() { all(&w.who.sp) }
    }
    private func glide(_ h: Double) { each({ $0.glide(h, $1) }, figures: { $0.glide(h) }) }
    /// Everything is where it goes.
    func settle() { each({ s, _ in s.jump(s.t) }, figures: { $0.settle() }) }
    /// For pictures: the whole street as it looks when all has come to rest.
    func rest(seconds: Double = 0) {
        let was = isStill
        isStill = true
        for _ in 0..<4 { step(seconds > 0 ? seconds / 4 : 0.008) }
        isStill = was
    }

    /// Something is on its way to another place, or an answer is taken: shown as fast as the screen can.
    var isGliding: Bool {
        var moves = false
        each({ s, _ in if !s.isThere { moves = true } }, figures: { if !$0.f.isThere || !$0.there.isThere { moves = true } })
        return moves || figures().contains { t - $0.who.happyT < 1.2 || t - $0.who.sadT < 0.8 }
    }
    /// Somebody works, blinks or looks round where it stands: that needs only 30 pictures a second, and no word moves with it.
    var isActing: Bool {
        hoverReel != nil && !isStill || figures().contains { $0.burst > 0 && $0.house?.data.mood == .working || !$0.who.sp.areThere }
    }
    /// Seconds until something moves by itself: half a point of the clock, the next stroke of work, a lantern that asks again.
    var nextMove: Double {
        var next = max(0, 0.5 / max(0.01, ppm) - (clock() - now)) * 60 + 0.01
        for x in timers { next = min(next, x.at - t) }
        if !isStill {
            for w in figures() {
                if hasBeat, let b = w.nextBurst, w.house?.data.mood == .working { next = min(next, b - t) }
                if let n = w.want { next = min(next, n.born + 0.52 + 9 * (pow(2, Double((w.who.nudge ?? 0) + 1)) - 1) - t) }
            }
        }
        return max(0.004, next)
    }

    /// Where one of the crew stands now: in its house, on its way, or at the counter.
    private func stand(_ w: StreetWho) {
        let who = w.who, f = clamp01(who.sp.f.x), there = min(1.05, max(0, who.sp.there.x)), fu = size.fu, atCounter = counterY - 3 - 6.4 * fu, off = 46 * fu / 4.6
        if let p = w.want?.px { w.counterX = p.x + off } else if w === host, queue.isEmpty, who.sp.there.x < 0.05 { w.counterX = size.place[0] + off }
        let qx = w.counterX ?? size.place[0] + off
        if let h = w.house {
            let u = min(size.u, h.gw / 16), by = floorY - size.bench - 6.4 * u, fX = 1 - (1 - f) * (1 - f), fY = pow(f, 2.2), arc = sin(pow(f, 0.55) * .pi) * 46
            who.u = blend(u, fu, pow(f, 1.5))
            who.px = blend(h.cx, qx, fX)
            who.py = blend(by, atCounter, fY) - arc + (f < 0.03 ? (1 - there) * 15 * u : 0)
            w.isCut = f < 0.03
            w.isGone = there < 0.02 && f < 0.02 || f < 0.03 && h.op < 0.05
            w.light = h.lamp.x * (1 - f)
        } else {
            who.u = fu; who.px = qx; who.py = atCounter + (1 - there) * 24 * fu
            w.isCut = false; w.isGone = there < 0.02; w.light = 0
        }
    }

    /// One number for all that is on the kept street: the same number, the same picture.
    var streetKey: Int {
        var h = Hasher()
        func add(_ v: Double, _ by: Double = 1000) { h.combine(Int((v * by).rounded())) }
        add(now, 10000); add(foot.x, 100); add(span.x, 10000); add(join.x); add(alarm.x); add(turn.x, 5000); add(findA.x); add(relFull.x); add(row.x, 20); add(width); add(height); h.combine(isDay)
        for o in houses {
            h.combine(o.id); h.combine(o.data.mood); add(o.X, 50); add(o.W, 50)
            add(o.up.x); add(o.dim.x); add(o.sel.x); add(o.lamp.x); add(o.amb.x); add(o.par.x); add(o.plain.x); add(o.full.x); add(o.old.x); add(o.edge.x, 100)
            for r in o.requests { add(r.light.x); add(r.hover.x, 100); add(r.data.from, 100); for s in r.steps { add(s.light.x); add(s.hover.x, 100); add(s.data.from, 100); add(s.data.to ?? 0, 100) } }
        }
        for r in releases { add(r.light.x); add(r.hover.x, 100); add(r.data.to ?? 0, 100) }
        for p in parcels { add(p.hover.x, 100); add(p.al.x); add(p.x?.x ?? 0, 20); add(p.dim) }
        add(pileHover.x, 100); h.combine(scene.others)
        for k in [kProduction, kBuilds, kReviews, kIssues, nBuilds, nReviews, nIssues] { add(k.x) }
        for r in reels { add(r.turn, 100); add(r.hover.x, 100) }
        for w in figures() where w.who.sp.lant.x > 0.02 { add(w.who.px, 50); add(w.who.py, 50); add(w.who.sp.lant.x); add(w.who.sp.plx.x, 50) }
        return h.finalize()
    }
    /// The same for those who move over it.
    var moversKey: Int {
        var h = Hasher()
        func add(_ v: Double, _ by: Double = 1000) { h.combine(Int((v * by).rounded())) }
        for w in figures() where !w.isGone {
            let s = w.who.sp
            add(w.who.px, 100); add(w.who.py, 100); add(w.who.u, 100); add(w.light, 100); h.combine(w.who.held)
            for v in [s.lx, s.ly, s.shut, s.curve, s.smile, s.mouth, s.flat, s.brow, s.pupil, s.droop, s.lean, s.sq, s.plx, s.ply, s.prx, s.pry, s.tool, s.lant, s.swing, s.glow] { add(v.x) }
            add(w.who.ta); add(w.who.tb)
        }
        return h.finalize()
    }
}
