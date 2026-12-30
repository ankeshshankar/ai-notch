import Foundation

/// Every movement in the studio is one of these, so a new target keeps the place and the speed it has: that is what
/// lets the notch turn back half way without a jump.
struct Spring {
    var x: Double
    var t: Double
    var v = 0.0
    private var k: Double
    private var c: Double

    init(_ x: Double, _ response: Double, _ damping: Double) {
        self.x = x
        t = x
        let w = 2 * Double.pi / response
        k = w * w
        c = 2 * damping * w
    }

    mutating func tune(_ response: Double, _ damping: Double) {
        let w = 2 * Double.pi / response
        k = w * w
        c = 2 * damping * w
    }
    @inline(__always) mutating func step(_ h: Double) {
        v += (k * (t - x) - c * v) * h
        x += v * h
    }
    @inline(__always) mutating func go(_ target: Double) { t = target }
    mutating func jump(_ target: Double) { x = target; t = target; v = 0 }
    var still: Bool { abs(t - x) < 0.0008 && abs(v) < 0.004 }
}

@inline(__always) func clamp01(_ x: Double) -> Double { x < 0 ? 0 : x > 1 ? 1 : x }
@inline(__always) func blend(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
@inline(__always) func ease(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = clamp01((x - a) / (b - a)); return t * t * (3 - 2 * t) }

/// The family: one body plan, told apart by outline first and colour second.
struct StudioKin: Equatable {
    var body: SIMD3<Double>
    var shade: SIMD3<Double>
    /// Half width, half height, top radius, foot radius, taper.
    var hw: Double, hh: Double, rt: Double, rf: Double, taper: Double
    var ears: Double

    private init(_ body: Int, _ shade: Int, _ hw: Double, _ hh: Double, _ rt: Double, _ rf: Double, _ taper: Double, _ ears: Double) {
        self.body = Self.linear(body)
        self.shade = Self.linear(shade)
        (self.hw, self.hh, self.rt, self.rf, self.taper, self.ears) = (hw, hh, rt, rf, taper, ears)
    }
    private static func linear(_ hex: Int) -> SIMD3<Double> {
        func part(_ shift: Int) -> Double { pow(Double((hex >> shift) & 0xff) / 255, 2.2) }
        return SIMD3(part(16), part(8), part(0))
    }

    /// The app's own mascot: it keeps the notch.
    static let host = StudioKin(0xD97857, 0x994F38, 7, 7, 4.4, 4.4, 0, 0)
    static let all = [
        StudioKin(0xD08698, 0x8A4C5E, 6.2, 7.4, 5.2, 4.4, 0.08, 1),
        StudioKin(0x56A3A3, 0x2F6468, 7.2, 6.7, 5.4, 4.2, 0.04, 2),
        StudioKin(0xD3B07C, 0x8D6D44, 6.9, 6.8, 4.6, 4.2, 0.05, 4),
        StudioKin(0x6E90CE, 0x3E568C, 6.6, 7.1, 6.4, 4.6, 0.10, 3),
        StudioKin(0x93A97D, 0x586B47, 7.3, 6.5, 3.0, 3.2, 0, 5),
        StudioKin(0xC6C4BC, 0x807D75, 6.4, 7.2, 5.8, 4.6, 0.06, 7),
        StudioKin(0xA9A24F, 0x6A652A, 6.7, 6.9, 6.2, 4.6, 0.12, 6),
        StudioKin(0x9A7FA6, 0x5E4A69, 7.0, 6.7, 6.0, 4.4, 0.08, 8),
        StudioKin(0x8496AA, 0x4C5B6C, 6.9, 6.7, 4.2, 4.0, 0.03, 2),
        StudioKin(0xB98C70, 0x75523D, 6.5, 7.0, 5.4, 4.4, 0.07, 1),
        StudioKin(0x7FB79B, 0x497562, 6.8, 6.9, 5.6, 4.4, 0.05, 3),
        StudioKin(0x7D7ABF, 0x484680, 7.0, 6.8, 4.8, 4.0, 0.06, 4),
        StudioKin(0x6FA0B8, 0x3F6577, 6.5, 7.1, 6.0, 4.6, 0.09, 7),
    ]
}

/// Which of the family plays which chat: the same one in the notch and in the dashboard.
enum StudioCast {
    nonisolated(unsafe) private static var seats: [String: Int] = [:]
    /// One that nobody else plays when there is one, else the one seen least.
    static func seat(_ id: String, not taken: Set<Int>) -> Int {
        if let k = seats[id], !taken.contains(k) { return k }
        let count = { k in seats.values.reduce(0) { $0 + ($1 == k ? 1 : 0) } }
        let free = StudioKin.all.indices.filter { !taken.contains($0) }
        let k = (free.isEmpty ? Array(StudioKin.all.indices) : free).min { (count($0), $0) < (count($1), $1) } ?? 0
        if seats[id] == nil { seats[id] = k }
        return k
    }
}

/// Sizes, in points.
enum StudioSize {
    static let bench = 174.0, face = 27.0
    /// The open room with nobody waiting.
    static let quiet = bench + 34
    static let boardY = bench + face + 13
    static let boardX = -196.0, boardWidth = 518.0
    static let counter = 60.0
    static let frontX = -241.0
    /// Points per unit of a character: at the bench, and in front.
    static let small = 2.25, big = 4.7
    static let railY = 46.0
    static let wide = 684.0
    static let places = 8
    static func slotX(_ i: Int) -> Double { (i % 2 == 1 ? -1 : 1) * (106 + Double(i / 2) * 66) }
}

/// One of the crew: who it is, how it feels, and the springs it moves on.
final class StudioWho {
    /// Every part that moves. All fields are springs, so they are stepped as one row of them.
    struct Springs {
        var duck = Spring(1, 0.34, 0.78), sx = Spring(0, 0.6, 1), f = Spring(0, 0.52, 0.80), there = Spring(0, 0.85, 1), hang = Spring(0, 0.7, 0.72), lit = Spring(0, 0.35, 1)
        var lx = Spring(0, 0.16, 0.9), ly = Spring(0, 0.16, 0.9), shut = Spring(0, 0.13, 1), curve = Spring(-1, 0.2, 1), smile = Spring(0, 0.2, 1), mouth = Spring(0, 0.2, 1), flat = Spring(0, 0.2, 1), brow = Spring(1, 0.2, 1), pupil = Spring(1, 0.2, 1)
        var droop = Spring(0, 0.35, 0.6), lean = Spring(0, 0.35, 0.6), sq = Spring(0, 0.26, 0.38)
        var plx = Spring(-5, 0.17, 0.75), ply = Spring(6, 0.17, 0.75), prx = Spring(5, 0.17, 0.75), pry = Spring(6, 0.17, 0.75)
        var tool = Spring(0, 0.26, 0.8), lant = Spring(0, 0.3, 0.8), swing = Spring(0, 0.8, 0.2), glow = Spring(0, 0.25, 1), far = Spring(1, 0.4, 1), par = Spring(0, 0.35, 0.7), sink = Spring(0, 0.5, 0.8)

        mutating func step(_ h: Double) {
            withUnsafeMutableBytes(of: &self) { raw in
                for i in raw.bindMemory(to: Spring.self).indices { raw.bindMemory(to: Spring.self)[i].step(h) }
            }
        }
        mutating func settle() {
            withUnsafeMutableBytes(of: &self) { raw in
                let all = raw.bindMemory(to: Spring.self)
                for i in all.indices { all[i].jump(all[i].t) }
            }
        }
    }
    enum Mood { case host, working, waiting, failed, finished, resting, gone }

    let id: String
    let kin: StudioKin
    let kinIndex: Int
    let seed: Double
    var slot = -1
    var mood = Mood.gone
    var tool = StudioScene.Tool.writes
    var sp = Springs()
    var toolSince = 0.0, doneT = -9.0, happyT = -9.0, sadT = -9.0
    /// What is in its hands now (0 nothing, 8 the parcel), and that thing's two moving parts.
    var held = 0, ta = 0.0, tb = 0.0
    var askedAt: Double?, nudge: Int?
    var px = 0.0, py = 0.0, u = 0.0, isInFront = false
    var lanternGlad = 0.0
    var hasHit = false, landed = false, wasFront = false, frontSpeed = 0.0

    init(id: String, kin: StudioKin, kinIndex: Int) {
        self.id = id
        self.kin = kin
        self.kinIndex = kinIndex
        seed = Double(kinIndex) * 7.13 + 1
    }
    var isGone: Bool { mood == .gone && sp.there.x < 0.01 && sp.duck.x > 0.97 }
    func use(_ tool: StudioScene.Tool, at t: Double) {
        guard tool != self.tool else { return }
        self.tool = tool
        toolSince = t
    }
}

/// The studio's whole state between one frame and the next: who is where, what is lit, how far open it is. It takes a
/// StudioScene, whether the notch is open and where the pointer is, and is stepped by the clock. It knows nothing of
/// Metal, windows or text: `frame()` says what to draw, `closed` what the closed notch looks like, `cards` where the
/// words go.
final class StudioEngine {
    // MARK: what it is told

    private(set) var scene = StudioScene()
    private(set) var isOpen = false
    /// The hardware's size on this screen.
    var notch = (width: 220.0, height: 38.0) { didSet { if notch != oldValue { slot() } } }
    /// A screen without a camera has no hardware to stand for the closed notch: it is a small black strip, always there.
    var hasCamera = true
    /// A low menu bar has less room under it: the lantern beside the closed notch is that much smaller.
    var fit: Double { min(1, notch.height / 37.5) }
    /// Reduce Motion: the same places and signs, without the way between them.
    var calm = false
    /// Increase Contrast: the open notch has a line around it that can be seen on any wallpaper.
    var isStrong = false
    /// A light menu bar behind the closed notch.
    var onLight = false
    /// The pointer, points from the top middle of the screen; nil when it is far.
    var pointer: SIMD2<Double>?
    var hovered: String?
    /// The width of the short name beside the closed notch, with its margins.
    var signWidth: (String) -> Double = { Double($0.count) * 7 + 15 }
    /// What stands in the top row beside the camera needs at least this much room.
    var leastWidth = 0.0 { didSet { if leastWidth != oldValue { layout() } } }
    /// A page of words lies over the room, and takes its place in the outline: its whole size. Nil: the room itself.
    private(set) var page: (width: Double, height: Double)?

    // MARK: springs

    private(set) var t = 0.0
    private(set) var p = Spring(0, 0.46, 0.86)
    private(set) var stage = Spring(0, 0.44, 0.92)
    private(set) var height = Spring(300, 0.40, 1)
    private(set) var leftWing = Spring(0, 0.42, 0.86)
    private var board = Spring(0, 0.40, 0.9), alarm = Spring(0, 0.9, 1), snoozed = Spring(0, 0.9, 1), alone = Spring(0, 1.1, 1), rail = Spring(1, 0.8, 1), rack = Spring(0, 0.3, 0.8)
    private(set) var noticeS = Spring(0, 0.4, 0.9)
    /// How much of the page is there, and how tall it is.
    private(set) var pageS = Spring(0, 0.34, 1), pageH = Spring(StudioSize.quiet, 0.40, 1)
    private(set) var signA = Spring(0, 0.3, 1), numberS = Spring(0, 0.3, 1)
    private var door = Spring(0, 0.34, 0.95), lineX = Spring(0, 0.46, 0.95), lineW = Spring(30, 0.46, 0.95), lanternS = Spring(0, 0.36, 0.9), gold = Spring(0, 0.3, 1), green = Spring(0, 0.24, 1), red = Spring(0, 0.3, 1)
    private(set) var width = Spring(500, 0.44, 0.95)
    private var sky = StudioSky.of(.night), skyMoves = false
    private var beam = 0.9, reel = 0.0, tubes = 0.0

    // MARK: who and what

    let host = StudioWho(id: "", kin: .host, kinIndex: 8)
    private(set) var crew: [StudioWho] = []
    private var everyone: [StudioWho] { [host] + crew }
    /// What waits, as it stands on the stage: an answered item stays until its character has shown it heard.
    private(set) var items: [StudioItem] = []
    private var frontId: String?
    private var busyId: String?
    /// The words of an item, coming or going.
    struct Card {
        var item: StudioItem
        var height: Double
        var alpha = Spring(0, 0.22, 1)
        var x = Spring(0, 0.36, 0.9)
        var isOut = false
        var direction = 1.0
    }
    private(set) var cards: [Card] = []
    private var after: [(at: Double, run: () -> Void)] = []
    private var signId: String?, signAt = -9.0
    private var notice: (text: String, isRed: Bool, till: Double)?
    private var finishedAt = -9.0
    private var isFirst = true
    /// The item whose lantern hangs by the closed notch, kept while it fades.
    private weak var asker: StudioWho?
    private(set) var sign = "", signIsRed = false, signIsCalm = false, number = 0

    var front: StudioItem? { items.first { $0.id == frontId } ?? items.first }
    private func who(_ item: StudioItem?) -> StudioWho? { item.map { i in i.agent.flatMap { id in crew.first { $0.id == id } } ?? host } }

    init() {
        host.mood = .host
        host.sp.there.jump(1)
        host.sp.duck.jump(0)
        layout()
    }

    // MARK: events

    /// Takes the app's state. `heights` is how tall each item's words are on the board, laid out at their final size.
    func show(_ new: StudioScene, height heightOf: (StudioItem) -> Double) {
        let old = scene
        scene = new
        for agent in new.agents {
            let w = crew.first { $0.id == agent.id && $0.mood != .gone } ?? arrive(agent.id)
            let mood: StudioWho.Mood = switch agent.status { case .working: .working; case .waiting: .waiting; case .failed: .failed; case .finished: .finished; case .resting: .resting }
            if mood == .finished, w.mood != .finished {
                w.doneT = isFirst ? -9 : t
                if !isFirst, !isOpen, items.isEmpty { finishedAt = t }
            }
            if mood == .working, w.mood != .working { w.toolSince = t }
            w.use(agent.tool, at: t)
            // Whoever was just answered finishes its nod first.
            if busyId == nil || who(items.first { $0.id == busyId }) !== w { w.mood = mood }
        }
        let here = Set(new.agents.map(\.id))
        for w in crew where w.mood != .gone && !here.contains(w.id) { w.mood = .gone }

        let known = Set(items.map(\.id))
        for item in new.items where !known.contains(item.id) {
            if !isFirst {
                who(item)?.sp.sq.v += 5
                if !isOpen { signId = item.id; signAt = t }
            }
        }
        // An answered item keeps its place until its character has shown it.
        var next = new.items
        if let busyId, let kept = items.first(where: { $0.id == busyId }), !next.contains(where: { $0.id == busyId }) { next.insert(kept, at: 0) }
        let before = front?.id, was = front
        items = next
        frontId = busyId ?? new.front
        for item in items {
            if let i = cards.firstIndex(where: { $0.item.card == item.card && !$0.isOut }) {
                cards[i].item = item
                cards[i].height = heightOf(item)
            } else {
                cards.append(Card(item: item, height: heightOf(item)))
            }
        }
        let live = Set(items.map(\.id)), shown = Set(items.map(\.card))
        for i in cards.indices where !shown.contains(cards[i].item.card) { cards[i].isOut = true }
        // The next question of the same item.
        if let was, let now = front, was.id == now.id, was.page != now.page {
            let d: Double = now.page > was.page ? 1 : -1
            for i in cards.indices { if cards[i].item.card == was.card { cards[i].direction = -d } else if cards[i].item.card == now.card { cards[i].x.jump(d * 14) } }
        }
        if let before, let now = front?.id, before != now, live.contains(before), let a = items.firstIndex(where: { $0.id == before }), let b = items.firstIndex(where: { $0.id == now }) {
            let d: Double = b > a ? 1 : -1
            for i in cards.indices { if cards[i].item.id == before { cards[i].direction = -d } else if cards[i].item.id == now { cards[i].x.jump(d * 14) } }
        }
        if old.notice != new.notice, new.notice == nil { notice = nil }
        if isFirst { skyMoves = false; sky = StudioSky.of(new.sky); isFirst = false; settleFirst() }
        layout()
        stageTo()
    }

    /// The owner answered the item on the board: its character nods or sulks, then the next one comes.
    func react(_ id: String, _ mood: StudioItem.Mood) {
        guard mood != .none, let item = items.first(where: { $0.id == id }), let w = who(item) else { return }
        busyId = id
        if mood == .glad { w.happyT = t; w.sp.sq.v -= 6 } else { w.sadT = t }
        after.append((t + (calm ? 0 : mood == .glad ? 0.34 : 0.42), { [weak self] in
            guard let self else { return }
            self.busyId = nil
            self.reshow?()
        }))
    }
    /// Asks the app for its state again (after an answer has been shown).
    var reshow: (() -> Void)?

    /// Words beside the closed notch for a few seconds.
    func tell(_ text: String, isRed: Bool = false, for seconds: Double = 5) { notice = (text, isRed, t + seconds); slot() }
    /// Words that stay beside the closed notch while nothing else is said there; nil takes them away.
    var standing: (text: String, isRed: Bool)? { didSet { slot() } }

    /// Lays a page over the room, changes its size, or takes it away again. Behind a closed notch it is simply there.
    func setPage(_ size: (width: Double, height: Double)?) {
        guard size?.width != page?.width || size?.height != page?.height else { return }
        if let size { if page == nil, pageS.x < 0.02 { pageH.jump(blend(StudioSize.quiet, height.x, clamp01(stage.x))) }; pageH.go(size.height) }
        page = size
        pageS.go(size == nil ? 0 : 1)
        layout()
        if p.x < 0.02, !isOpen { pageS.jump(pageS.t); pageH.jump(pageH.t) }
    }
    /// Beside the closed notch, an item says its name once more, as if it had just come.
    func point(to id: String) {
        guard !isOpen, let item = items.first(where: { $0.id == id }) else { return }
        signId = id
        signAt = t
        who(item)?.sp.sq.v += 5
        slot()
    }

    func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        slot()
        let mine = who(front)
        for w in everyone {
            let isMine = w === mine
            if open ? p.x < 0.02 : p.x > 0.98 { w.sp.far.jump(isMine ? 0 : 1) } else { w.sp.far.go(isMine ? 0 : 1) }
        }
        if !open { signId = nil; hovered = nil }
        stageTo()
    }

    private func arrive(_ id: String) -> StudioWho {
        crew.removeAll { $0.isGone }
        let used = Set(crew.filter { $0.mood != .gone }.map(\.kinIndex)), any = Set(crew.map(\.kinIndex))
        let k = StudioCast.seat(id, not: any.count < StudioKin.all.count ? any : used)
        let w = StudioWho(id: id, kin: StudioKin.all[k], kinIndex: k)
        let taken = Set(crew.filter { !$0.isGone }.map(\.slot))
        w.slot = (0...).first { !taken.contains($0) } ?? 0
        w.sp.sx.jump(StudioSize.slotX(w.slot))
        w.sp.duck.jump(isFirst || p.x < 0.02 ? 0 : 1)
        // Behind a closed notch nobody walks in: it is there when you open.
        if isFirst || p.x < 0.02 { w.sp.there.jump(1); w.sp.hang.jump(1); w.sp.lit.jump(1) }
        w.toolSince = t
        crew.append(w)
        return w
    }

    /// The first scene is simply there.
    private func settleFirst() {
        layout()
        for path in [\StudioEngine.leftWing, \.door, \.lineX, \.lineW, \.lanternS, \.gold, \.green, \.red] as [ReferenceWritableKeyPath<StudioEngine, Spring>] { self[keyPath: path].jump(self[keyPath: path].t) }
        rail.jump(scene.fiveHours ?? scene.week)
        for w in everyone { w.sp.settle() }
    }

    private func layout() {
        let live = crew.filter { $0.mood != .gone }
        let n = max(live.count, (live.map(\.slot).max() ?? -1) + 1)
        width.go(page?.width ?? min(StudioSize.wide, max(leastWidth, !items.isEmpty || n > 6 ? StudioSize.wide : n > 4 ? 600 : scene.notice != nil ? 570 : 500)))
        if p.x < 0.02, !isOpen { width.jump(width.t) }
        slot()
    }

    private func stageTo() {
        guard let front else {
            if calm || !isOpen { stage.go(0) } else { after.append((t + 0.09, { [weak self] in if self?.front == nil { self?.stage.go(0) } })) }
            return
        }
        stage.go(1)
        guard let card = cards.first(where: { $0.item.card == front.card && !$0.isOut }) else { return }
        let h = StudioSize.boardY + card.height + 14 + StudioSize.counter
        if stage.x < 0.02 { height.jump(h) } else { height.go(h) }
    }

    /// Closed, one thing at a time: the first of these that is true is what you see; everything else waits inside.
    private func slot() {
        let f = front
        let working = crew.filter { $0.mood == .working }.count
        let isDone = f == nil && t - finishedAt < 1.7
        let said = f == nil ? notice.flatMap { t < $0.till ? (text: $0.text, isRed: $0.isRed) : nil } ?? standing : nil
        let isFresh = f != nil && signId == f?.id && t - signAt < 6
        let words = isOpen ? "" : f != nil ? (isFresh ? f!.sign : "") : said?.text ?? ""
        if f != nil { asker = who(f); red.go(f!.isRed ? 1 : 0); if gold.x < 0.02 { red.jump(red.t) } }
        let mark = f != nil ? 30.0 : 0
        self.mark = mark
        if !words.isEmpty { sign = words; signIsRed = f?.isRed ?? said?.isRed ?? false; signIsCalm = f == nil && !signIsRed }
        let n = f != nil && words.isEmpty && items.count > 1 && !isOpen ? items.count : 0
        if n > 0 { number = n }
        if !isOpen || p.x < 0.5 { leftWing.go(mark + (words.isEmpty ? (n > 0 ? 18 : 0) : signWidth(words) + (mark > 0 ? 0 : 10))) }
        door.go(f == nil && (isDone || working > 0) ? 1 : 0)
        lineX.go(f != nil ? lanternX + 1 : 0)
        lineW.go(f != nil ? 11 : isDone ? 26 : 22 + 3.2 * Double(min(8, working)))
        lanternS.go(f != nil ? 1 : 0)
        gold.go(f != nil ? 1 : 0)
        green.go(isDone ? 1 : 0)
        signA.go(words.isEmpty ? 0 : 1)
        numberS.go(n > 0 ? 1 : 0)
    }
    private(set) var mark = 0.0
    private var half: Double { notch.width / 2 }
    private var lanternX: Double { -(half + 15.5) }

    // MARK: one step of time

    /// Time that passed while nothing moved and nothing was drawn.
    func skip(_ seconds: Double) { t += max(0, seconds) }

    func step(_ dt: Double) {
        t += dt
        if !after.isEmpty {
            let due = after.filter { $0.at <= t }
            after.removeAll { $0.at <= t }
            for item in due { item.run() }
        }
        p.go(isOpen ? 1 : 0)
        if !isOpen, p.x < 0.02 { for w in everyone { w.sp.far.jump(0) } }
        slot()
        board.go(front != nil ? 1 : 0)
        alarm.go(scene.production == .alert ? 1 : 0)
        snoozed.go(scene.production == .snoozed ? 1 : 0)
        alone.go(crew.contains { $0.mood != .gone } ? 0 : 1)
        rail.go(scene.fiveHours ?? scene.week)
        noticeS.go(scene.notice != nil ? 1 : 0)
        rack.go(front?.hasRack == true ? 1 : 0)
        if calm { tubes = 4 } else if front?.hasRack == true, p.x > 0.8 { tubes = min(4, tubes + dt * 4.2) } else if !isOpen || rack.x < 0.02 { tubes = 0 }

        let n = max(1, Int((dt / 0.0042).rounded(.up))), h = dt / Double(n)
        for _ in 0..<n {
            p.step(h); stage.step(h); height.step(h); leftWing.step(h); width.step(h); pageS.step(h); pageH.step(h)
            board.step(h); alarm.step(h); snoozed.step(h); alone.step(h); rail.step(h); noticeS.step(h); rack.step(h)
            signA.step(h); numberS.step(h); door.step(h); lineX.step(h); lineW.step(h); lanternS.step(h); gold.step(h); green.step(h); red.step(h)
            pose(host, h)
            for w in crew where !w.isGone { pose(w, h) }
            let shown = front?.card
            for i in cards.indices {
                let on = !cards[i].isOut && cards[i].item.card == shown
                let isFree = on && !cards.indices.contains { $0 != i && cards[$0].alpha.x > 0.07 }
                cards[i].alpha.go(isFree ? 1 : 0)
                cards[i].alpha.tune(on ? 0.22 : 0.13, 1)
                cards[i].x.go(on ? 0 : cards[i].direction * 10)
                cards[i].alpha.step(h)
                cards[i].x.step(h)
            }
        }
        if calm { settle() } else if isOpen || p.x > 0.02 {
            beam += dt * (scene.production == .fine ? 0.62 : 0)
            reel += dt * 2.1
        }
        cards.removeAll { $0.isOut && $0.alpha.x < 0.01 }
        crew.removeAll { $0.isGone }
        skyMoves = sky.move(to: StudioSky.of(scene.sky), calm ? 1 : 1 - exp(-dt * 2.2))
    }

    private func settle() {
        for path in [\StudioEngine.p, \.stage, \.height, \.leftWing, \.width, \.pageS, \.pageH, \.board, \.alarm, \.snoozed, \.alone, \.rail, \.noticeS, \.rack, \.signA, \.numberS, \.door, \.lineX, \.lineW, \.lanternS, \.gold, \.green, \.red] as [ReferenceWritableKeyPath<StudioEngine, Spring>] { self[keyPath: path].jump(self[keyPath: path].t) }
        for w in everyone { w.sp.settle() }
        for i in cards.indices { cards[i].alpha.jump(cards[i].isOut ? 0 : cards[i].item.card == front?.card ? 1 : 0); cards[i].x.jump(0) }
    }

    private static func random(_ a: Double, _ b: Double = 0) -> Double { let s = sin(a * 127.1 + b * 311.7) * 43758.5453; return s - s.rounded(.down) }

    /// What it feels and does, as targets for its springs.
    private func pose(_ w: StudioWho, _ dt: Double) {
        let mine = t + w.seed * 3.1, isF = who(front) === w, open = p.x
        var shut = 0.0, curve = -1.0, smile = 0.0, mouth = 0.0, flat = 0.0, brow = 1.0, pupil = 1.0, droop = 0.0, lean = 0.0, lx = 0.0, ly = 0.0, lit = 0.0, lant = 0.0, glow = 0.0, par = 0.0
        var left = SIMD2(-5.2, 6.1), right = SIMD2(5.2, 6.1), tool = 0
        let k = t - w.toolSince, happy = t - w.happyT < 0.62, sad = t - w.sadT < 0.7
        switch w.mood {
        case .working:
            lit = 1; tool = w.tool.rawValue; ly = 0.72
            switch w.tool {
            case .reads:
                left = SIMD2(-5.7, 5.0); right = SIMD2(5.7, 5.0)
                let c = (k + 1.2).truncatingRemainder(dividingBy: 2.9)
                w.ta = c > 2.3 ? (c - 2.3) / 0.6 : 0
                if w.ta > 0 { right = SIMD2(5.6 - 1.2 * sin(w.ta * 3.14), 5.0 - 1.6 * sin(w.ta * 3.14)) }
                lx = sin(k * 1.9) * 0.55
            case .writes:
                let b = sin(k * 2.1) > -0.45
                left = SIMD2(-5.7, 5.5 - (b ? 0.75 * max(0, sin(k * 21)) : 0)); right = SIMD2(5.7, 5.5 - (b ? 0.75 * max(0, sin(k * 21 + 2.4)) : 0))
                glow = b ? 0.95 : 0.8; lx = sin(k * 2.6) * 0.4
                if !b { ly = 0.5 }
            case .tests:
                w.ta = min(4, (k * 0.62).truncatingRemainder(dividingBy: 5.4)); w.tb = 0
                let i = min(3, w.ta.rounded(.down)), n = max(0, sin(w.ta.truncatingRemainder(dividingBy: 1) * 6.28)) * 0.7
                left = SIMD2(-5.8, 5.6); right = SIMD2(8.6, 1.9 - n); ly = 0.6; lx = 0.35 + 0.12 * i
            case .builds:
                let c = (k * 1.45).truncatingRemainder(dividingBy: 1), hit = c < 0.28 ? ease(0, 0.28, c) : 1 - ease(0.34, 0.95, c)
                w.tb = hit; w.ta = clamp01(k.truncatingRemainder(dividingBy: 5.8) / 0.45)
                right = SIMD2(8.2 - hit * 3.0, 1.2 + hit * 1.3); left = SIMD2(-6.2, 5.0); ly = 0.6; lx = -0.15; brow = 0.6
                if c < 0.28, !w.hasHit, !calm { w.hasHit = true }
                if c > 0.28, w.hasHit { w.hasHit = false; w.sp.sq.v += 1.1 }
            case .looks:
                let turn = (k / 1.5).truncatingRemainder(dividingBy: 1)
                w.ta = (((k / 1.5).rounded(.down) + ease(0.55, 1, turn)) * 0.5).truncatingRemainder(dividingBy: 1)
                right = SIMD2(6.6, 4.4 - 0.5 * ease(0.5, 0.9, turn)); left = SIMD2(-5.8, 5.6); lx = 0.85; ly = 0.55; glow = 0.45; lean = 0.03
            case .helpers:
                w.ta = (k / 1.6).truncatingRemainder(dividingBy: 1)
                left = SIMD2(-6.9, 5.2); right = SIMD2(6.9, 5.2); lx = sin(k * 0.8) * 0.8; ly = 0.55
            }
        case .waiting: lant = 1; left = SIMD2(-8.6, -3.4); right = SIMD2(6.6, 4.4); mouth = 0.75; lx = 0.12; ly = -0.1; pupil = 1.08
        case .failed: lant = 1; left = SIMD2(-8.6, -2.6); right = SIMD2(5.6, 5.6); brow = 0.45; flat = 1; droop = 0.55; ly = 0.25
        case .finished:
            let k = t - w.doneT
            if k < 1.6 {
                // It lifts the parcel for a moment, then rests beside it.
                lit = 1; tool = 8
                let o: Double = w.slot % 2 == 1 ? -1 : 1, up = ease(0.05, 0.40, k) * (1 - ease(1.05, 1.5, k))
                w.ta = blend(0, 9.6, up) * o; w.tb = blend(3.6, -6.2, up)
                let a = SIMD2(blend(3.4, 8.6, up) * o, w.tb + blend(1.2, 3.4, up)), b = SIMD2(blend(-3.4, -5.6, up) * o, blend(w.tb + 1.2, 5.8, up))
                left = o < 0 ? a : b; right = o < 0 ? b : a
                lx = o * 0.6; shut = ease(0.45, 0.55, k); curve = 1; smile = 1
            } else { shut = 1; droop = 0.75; par = 1; lean = 0.03 }
        case .resting: shut = 1; droop = 0.75; lean = 0.03
        case .host:
            if scene.production == .alert { lant = 1; left = SIMD2(-8.6, -3.2); brow = 0.7; pupil = 0.72; mouth = 0.55 }
            else if isF { lant = 1; left = SIMD2(-8.6, -3.2); lx = 0.12; ly = -0.1 }
            else if !crew.contains(where: { $0.mood != .gone }) { shut = 1; droop = 0.8; lean = 0.03 }
            else if open < 0.1 { ly = 0.30; lx = -0.12 }
            else { ly = -0.5; lx = 0.2 + sin(t * 0.35) * 0.7 }
        case .gone: break
        }
        if happy { shut = 1; curve = 1; smile = 1; mouth = 0; lant = 1; left = SIMD2(-8.6, -5.2); right = SIMD2(9.6, -4.6) }
        if sad { droop = 1; brow = 0.5; flat = 1; mouth = 0; lant = 0; lx = sin((t - w.sadT) * 18) * 0.8; left = SIMD2(-5, 6); right = SIMD2(5, 6) }
        // Someone is near: whoever is awake looks up at them.
        let isAwake = shut < 0.5 && !sad
        if let pointer, isAwake, isOpen {
            let atYou = isF ? 0.7 : hovered != nil && hovered == w.id ? 1 : w.mood == .host ? 0.25 : 0
            if atYou > 0 {
                let d = pointer - SIMD2(w.px, w.py), far = max((d.x * d.x + d.y * d.y).squareRoot(), 1), g = clamp01(far / 60)
                lx = blend(lx, d.x / far * g, atYou); ly = blend(ly, d.y / far * g, atYou)
            }
        }
        if isAwake, !calm, open >= 0.02, (mine * (0.23 + 0.05 * Self.random(w.seed))).truncatingRemainder(dividingBy: 1) < 0.032 { shut = 1 }

        withUnsafeMutablePointer(to: &w.sp) { s in
            // Only one in front; it holds its board with the right paw.
            s.pointee.f.go(isF ? 1 : 0)
            if isF, !happy, !sad, w.mood != .gone {
                right = SIMD2(9.0, 0.3 - (w.mood == .waiting && !calm ? 0.25 * max(0, sin(t * 1.3)) : 0))
                if w.mood == .waiting { lean = calm ? 0 : sin(t * 1.3) * 0.012 }
            }
            s.pointee.lx.go(lx); s.pointee.ly.go(ly); s.pointee.shut.go(shut)
            if shut > 0.5 { s.pointee.curve.go(curve) }
            s.pointee.smile.go(smile); s.pointee.mouth.go(mouth); s.pointee.flat.go(flat); s.pointee.brow.go(brow); s.pointee.pupil.go(pupil); s.pointee.droop.go(droop); s.pointee.lean.go(lean)
            s.pointee.plx.go(left.x); s.pointee.ply.go(left.y); s.pointee.prx.go(right.x); s.pointee.pry.go(right.y)
            s.pointee.lant.go(lant); s.pointee.glow.go(glow); s.pointee.lit.go(lit); s.pointee.par.go(par)
            s.pointee.sink.go(w.mood == .resting || w.mood == .finished && t - w.doneT > 2 ? 1 : 0)
            // It puts one thing down before it takes the next.
            if tool != w.held {
                s.pointee.tool.go(0)
                if s.pointee.tool.x < 0.06 || w.held == 0 { w.held = tool; s.pointee.tool.x = min(s.pointee.tool.x, 0.06) }
            } else { s.pointee.tool.go(tool != 0 && (s.pointee.f.x < 0.05 || isF) ? 1 : 0) }
            s.pointee.there.go(w.mood == .gone ? 0 : 1); s.pointee.hang.go(w.mood != .gone && s.pointee.there.x > 0.8 ? 1 : 0); s.pointee.duck.go(w.mood == .gone ? 1 : 0)

            let was = s.pointee.f.v
            s.pointee.step(dt)
            if w.frontSpeed > 1.2, was > 0, s.pointee.f.x > 0.985, !w.landed, isF { w.landed = true; s.pointee.sq.v += 4.5 }
            if s.pointee.f.x < 0.5 { w.landed = false }
            if w.wasFront, s.pointee.f.x < 0.03, !isF { w.wasFront = false; s.pointee.sq.v += 4 }
            if s.pointee.f.x > 0.5 { w.wasFront = true }
            w.frontSpeed = s.pointee.f.v
            // Still waiting while closed: the lantern swings on arrival, then again after 9 s, 18, 36, 72. It asks less and less often.
            if isF, !calm, open < 0.02 {
                let since = t - (w.askedAt ?? t)
                if w.askedAt == nil { w.askedAt = t }
                let n = Self.swings(after: since)
                if n != w.nudge { s.pointee.swing.v += 1.7; w.nudge = n }
            } else if !isF { w.askedAt = nil; w.nudge = nil }
            s.pointee.swing.go(open < 0.02 ? 0 : min(0.5, max(-0.5, -(s.pointee.f.v * 0.10) + s.pointee.plx.v * 0.004)))
        }
    }

    static func swings(after seconds: Double) -> Int { max(0, Int(log2(max(0.1, (seconds - 0.5) / 9 + 1)).rounded(.down))) }

    // MARK: how often to draw

    enum Pace { case none, gestures, full }
    var pace: Pace {
        let isMoving = !(p.still && stage.still && height.still && width.still && pageS.still && pageH.still && leftWing.still && signA.still && noticeS.still && rack.still && numberS.still && door.still && lineX.still && lineW.still && lanternS.still && gold.still && green.still && red.still)
        if isMoving || (skyMoves && p.x > 0.02) || !after.isEmpty || (rack.t == 1 && tubes < 4 && p.x > 0.8) { return .full }
        if isOpen || p.x > 0.02 {
            // The page hides the room: nothing in it needs to move.
            if page != nil, isOpen { return .none }
            // Cards, a walk to the front or back, an answer: as fast as the screen. Typing, blinking, the light outside: half of it.
            if cards.contains(where: { !$0.alpha.still || !$0.x.still }) { return .full }
            if everyone.contains(where: { !$0.sp.f.still || !$0.sp.there.still || !$0.sp.hang.still }) || t - host.happyT < 1 || crew.contains(where: { t - $0.happyT < 1 || t - $0.sadT < 1 }) { return .full }
            return calm ? .none : .gestures
        }
        if let asker, front != nil, !asker.sp.swing.still { return .full }
        return .none
    }
    /// Closed and at rest nothing runs; this is when it has to wake by itself, in seconds from now.
    var wakesIn: Double? {
        var next = Double.infinity
        for item in after { next = min(next, item.at - t) }
        guard !isOpen else { return next.isFinite ? next : nil }
        if let f = front {
            if signId == f.id, t - signAt < 6 { next = min(next, signAt + 6.02 - t) }
            if let w = who(f), let at = w.askedAt, !calm { next = min(next, at + 0.52 + 9 * (pow(2, Double(w.nudge ?? 0) + 1) - 1) - t) }
        }
        if let notice, t < notice.till { next = min(next, notice.till + 0.02 - t) }
        if t - finishedAt < 1.7 { next = min(next, finishedAt + 1.72 - t) }
        return next.isFinite ? max(0.01, next) : nil
    }
    /// Metal draws from here on; below it the closed notch is a few plain layers.
    var isRoomShown: Bool { p.x > 0.012 }

    // MARK: the closed notch

    struct Closed: Equatable {
        var x = 0.0, width = 220.0, height = 38.0, radius = 10.0, flare = 0.0
        var line = 0.0, lineX = 0.0, lineHalf = 0.0, lineY = 0.0
        /// How much of each colour is on it: amber, red, green over the warm of the lamps.
        var gold = 0.0, red = 0.0, green = 0.0
        var lantern = 0.0, lanternX = 0.0, lanternY = 0.0, sway = 0.0, fit = 1.0
        var sign = 0.0, signX = 0.0, number = 0.0, numberX = 0.0
    }
    var closed: Closed {
        var c = Closed()
        let bright: Double = onLight ? 1 : 0
        c.height = notch.height + door.x * (2.6 + 0.6 * bright)
        c.width = notch.width + leftWing.x
        c.x = -leftWing.x / 2
        c.flare = flare
        c.line = clamp01(door.x)
        c.lineX = lineX.x
        c.lineHalf = lineW.x
        c.lineY = c.height - 1.5 - 0.3 * bright
        c.gold = clamp01(gold.x)
        c.red = clamp01(red.x)
        c.green = clamp01(green.x)
        c.lantern = lanternS.x > 0.01 ? clamp01(gold.x * 1.2) : 0
        c.lanternX = lanternX
        c.lanternY = -(1 - clamp01(lanternS.x)) * 30
        c.fit = fit
        c.sway = asker?.sp.swing.x ?? 0
        let w = signW, opened = clamp01((leftWing.x - mark) / max(1, w))
        c.sign = ease(0.93, 1, opened) * clamp01(signA.x)
        c.signX = -(half + mark) - w + (mark > 0 ? 14 : 5)
        c.number = ease(0.5, 1, numberS.x) * (1 - clamp01(signA.x * 3))
        c.numberX = -(half + mark) - 5.5
        return c
    }
    /// The curve into the menu bar's edge. A quiet closed notch has none: it is exactly the hardware.
    private var flare: Double { 6 * clamp01(door.x + leftWing.x / 12 + p.x * 10) * (1 - ease(0, 0.35, p.x)) }
    private var signW: Double { sign.isEmpty ? 1 : signWidth(sign) }
    private var lineColor: SIMD3<Double> {
        func ink(_ i: StudioClosedArt.Ink) -> SIMD3<Double> { StudioClosedArt.color(i, onLight: onLight) }
        return StudioLight.mix(StudioLight.mix(StudioLight.mix(ink(.warm), ink(.amber), clamp01(gold.x)), ink(.red), clamp01(gold.x) * red.x), ink(.green), clamp01(green.x))
    }

    // MARK: the words

    /// Where the board and the counter are, for the words on them.
    struct Words {
        var isOpen = false
        /// The chrome: menu, dashboard, notice.
        var chrome = 0.0
        var boardY = 0.0, counterY = 0.0
        var width = 0.0
        /// The outline while open, for the pointer.
        var height = 0.0
    }
    private(set) var words = Words()
    /// How much of the room's own words is seen: they are gone before the page's come.
    var room: Double { 1 - ease(0, 0.45, pageS.x) }
    func alpha(of card: Card) -> Double { clamp01(card.alpha.x) * words.chrome * room * ease(0.6, 0.95, stage.x) * (1 - ease(5, 40, height.t - height.x)) }
    /// The outline at rest in the state it is in now, points from the top middle of the screen.
    var restingShape: (x: Double, width: Double, height: Double) {
        if isOpen { return (0, width.t, page?.height ?? (front == nil ? StudioSize.quiet : height.t)) }
        return (-leftWing.t / 2, notch.width + leftWing.t, notch.height + door.t * 2.6)
    }
    /// The outline now.
    private(set) var outline = (x: 0.0, width: 220.0, height: 38.0, radius: 10.0)

    // MARK: what to draw

    /// The whole picture as a list of parts; StudioRenderer turns it into light. `origin` is where the middle of the
    /// screen's top edge lies in the picture, `size` the picture, both in points.
    func frame(_ f: inout StudioFrame, size: SIMD2<Double>, origin: SIMD2<Double>, scale: Double) {
        typealias Z = StudioSize
        let p = self.p.x, pc = clamp01(p), p0 = max(0, p), s = min(1.02, max(0, stage.x)), al = clamp01(alarm.x)
        let bright: Double = onLight ? 1 : 0, openHeight = blend(blend(Z.quiet, height.x, s), pageH.x, clamp01(pageS.x)), closedHeight = notch.height + door.x * (2.6 + 0.6 * bright)
        // Never smaller than the hardware.
        let panel = (x: blend(-leftWing.x / 2, 0, p0), w: blend(notch.width + leftWing.x, width.x, p0), h: blend(closedHeight, openHeight, p0), r: blend(10, 26, pc))
        outline = (panel.x, panel.w, panel.h, panel.r)
        let E = panel.h, sc = blend(0.54, 1, p), camY = blend(closedHeight, Z.bench, p), room = ease(0.06, 0.62, p), counterY = E - Z.counter
        words = Words(isOpen: isOpen, chrome: ease(0.80, 0.97, p), boardY: Z.boardY + (E - openHeight) + (1 - s) * 26, counterY: counterY, width: panel.w, height: E)

        // Places
        for w in everyone {
            let live = max(0, w.sp.there.x), isHost = w === host, sX = isHost ? 0 : w.sp.sx.x
            let walk = isHost ? 0 : (1 - live) * (sX < 0 ? -1 : 1) * (372 - abs(sX)), bob = isHost || live >= 0.97 || live <= 0.03 ? 0 : abs(sin(live * 15)) * 3
            let bx = (sX + walk) * sc, by = (170 - 6.4 * Z.small - bob - Z.bench) * sc + camY
            let fy = counterY - 3 - 6.4 * Z.big, k = clamp01(w.sp.f.x), kx = 1 - (1 - k) * (1 - k), ky = pow(k, 2.2), arc = sin(pow(k, 0.55) * 3.14159) * 44 * pc
            let ox = blend(bx, Z.frontX, kx), oy = blend(by, fy, ky) - arc, ou = blend(Z.small * sc, Z.big, pow(k, 1.5))
            let pe = blend(min(1.03, max(0, p)), 1, clamp01(w.sp.far.x) * ease(0, 0.02, p))
            w.px = blend(closedPlace.x, ox, pe); w.py = blend(closedPlace.y, oy, pe); w.u = blend(0.8, ou, pe); w.isInFront = k > 0.02
        }

        // Lights
        f.begin()
        let hostF = clamp01(host.sp.f.x)
        for i in 0..<Z.places {
            guard let w = crew.first(where: { $0.slot == i && !$0.isGone }) else {
                f.light(0, -900, 1, 0, .zero)
                f.lamps[i] = .zero
                continue
            }
            let on = w.sp.lit.x * room * clamp01(w.sp.there.x), y = (blend(Z.railY + 4, 92, w.sp.hang.x) - Z.bench) * sc + camY
            f.light(w.sp.sx.x * sc, y, 64 * sc, 0, StudioLight.warm * (1.75 * on * (hovered == w.id ? 1.35 : 1)))
            f.lamps[i] = SIMD4(Float(w.sp.sx.x * sc), Float(w.sp.hang.x), Float(on), Float(clamp01(w.sp.there.x * 1.5)))
        }
        let mine = who(front)
        var lanterns: [Lantern] = []
        for w in everyone where w.sp.lant.x >= 0.02 && p > 0.012 {
            let isGlad = t - w.happyT < 0.9, isMine = w === mine, k = clamp01(w.sp.f.x)
            let isRed = w === host ? (isMine ? front?.isRed == true : true) : w.mood == .failed
            var z = blend(1.55 * sc, 2.9, k)
            let handX = w.px + w.sp.plx.x * w.u, handY = w.py + w.sp.ply.x * w.u, standX = w.px - w.u * 10.5, standY = w.py + 6.4 * w.u - 5.1 * z
            z = blend(1.42 * fit, z, pc)
            let hx = blend(w.px + lanternX - closedPlace.x, blend(standX, handX, k), pc)
            let hy = blend(w.py - closedPlace.y, blend(standY, handY, k), pc) - (1 - clamp01(lanternS.x)) * 30 * (1 - pc)
            let hang = blend(20.4 * fit, 8.3 * z * k, pc)
            w.lanternGlad += ((isGlad ? 1 : 0) - w.lanternGlad) * (calm ? 1 : 0.16)
            let on = clamp01(w.sp.lant.x) * (isMine ? 1 : ease(0.25, 0.6, p)), color = StudioLight.mix(isRed ? StudioLight.red : StudioLight.amber, SIMD3(1, 0.80, 0.56), w.lanternGlad)
            lanterns.append(Lantern(who: w, isMine: isMine, x: hx, y: hy, z: z, hang: hang, color: color, on: on, cord: 1 - ease(0, 0.18, p), sway: w.sp.swing.x + (calm ? 0 : sin(t * 1.7 + w.seed) * 0.025) * k))
            if f.lightCount < 13 { f.light(hx, hy + hang, blend(20, blend(40, 150, k), pc), 1, color * (on * blend(0.2, blend(0.7, 1.25, k), pc))) }
        }
        do {
            let on = (host.sp.shut.x < 0.5 || scene.production == .alert ? 1 : 0.55) * room * (1 - hostF), g = ease(0.05, 0.35, p), quiet = clamp01(alone.x)
            f.light(blend(lanternX, 0, g), blend(-3, (112 - Z.bench) * sc + camY, g), blend(34, 58 * sc, g), 1,
                    StudioLight.mix(SIMD3(1, 0.82, 0.64), SIMD3(0.72, 0.86, 1), quiet) * blend(0.85 * on, 1.05 * room, quiet * (1 - al) * (1 - hostF)))
        }
        let angle = beam.truncatingRemainder(dividingBy: 2 * .pi), snz = clamp01(snoozed.x)
        let glare = pow(max(sin(angle), 0), 14) * (1 - al) + al * (0.62 + (calm ? 0 : 0.10 * sin(t * 1.25)))
        let beamColor = StudioLight.mix(SIMD3(1, 0.86, 0.62), SIMD3(1, 0.10, 0.055), max(al, snz))
        let window = StudioLight.mix(sky.window, SIMD3(0.62, 0.05, 0.035), al * 0.85) * (1 + 0.10 * glare * (1 - al))
        let dim = SIMD3(0.030, 0.036, 0.050), ambient = StudioLight.mix(dim, StudioLight.mix(dim, SIMD3(0.085, 0.012, 0.012), 0.5), al) * (scene.sky == .day ? 1.9 : 1)

        // Opening: the light under the door spreads until it is the room's.
        let free = StudioFrame.free
        let reveal = p > 0.985 ? free : SIMD4(Float(blend(lineX.x, 0, ease(0, 0.5, p))), Float(panel.h + 2), Float(blend(26, 1000, pow(pc, 1.25))), Float(blend(3, 760, pow(pc, 1.55))))
        f.common(org: SIMD4(Float(origin.x), Float(origin.y), Float(scale), Float(p)), view: SIMD4(Float(size.x * scale), Float(size.y * scale), 0, 0),
                 panel: SIMD4(Float(panel.x), Float(panel.w), Float(panel.h), Float(panel.r)), flare: flare, railHalf: width.x / 2 - 26, room: room,
                 cam: SIMD4(Float(sc), Float(sc), Float(camY), Float(Z.bench)), ambient: ambient, window: window * room,
                 rail: SIMD4(Float(clamp01(rail.x)), 1, Float(ease(0.70, 0.97, 1 - rail.x)), Float((Z.railY - Z.bench) * sc + camY)), sky: sky, stars: sky.stars * (1 - al * 0.6),
                 beam: SIMD4(Float(al > 0.5 ? 0 : angle), Float(blend(blend(scene.sky == .day ? 0.35 : 1, 0.45, snz), 1.25, al)), Float(glare * (1 - 0.6 * snz)), 1), beamColor: beamColor,
                 boat: SIMD4(Float(scene.release?.progress ?? 0), scene.release == nil ? 0 : 1, scene.release?.isBad == true ? 1 : 0, scene.fiveHours == nil ? 0 : 1), face: blend(Z.quiet - Z.bench, Z.face, s))
        for (i, w) in crew.prefix(8).enumerated() { f.shadows[i] = SIMD4(Float(w.px), w.isInFront ? 0 : Float(clamp01(w.sp.there.x)), 0, 0) }
        f.shadows[8] = SIMD4(Float(host.px), host.isInFront ? 0 : 1, 0, 0)

        let left = panel.x - panel.w / 2 - 1, wide = panel.w + 2
        func prop(_ kind: StudioFrame.Thing, _ x: Double, _ y: Double, _ w: Double, _ h: Double, a: SIMD4<Double> = .zero, b: SIMD4<Double> = .zero, color: SIMD3<Double> = .zero, more: SIMD3<Double> = .zero, rev: SIMD4<Float>? = nil, isClipped: Bool = true) {
            f.prop(kind, SIMD4(Float(x), Float(y), Float(w), Float(h)), rev ?? reveal, isClipped, a, b, color, more)
        }
        prop(.shadow, -origin.x, -origin.y, size.x, min(size.y, panel.h + 56), a: SIMD4(pc, 0, 0, 0), isClipped: false)
        prop(.black, left - 8, 0, wide + 16, panel.h + 1)

        // Whoever steps out of the lantern's light is not hidden by the light that opens the room.
        func own(_ w: StudioWho) -> SIMD4<Float> { w === mine ? SIMD4(Float(w.px), Float(w.py), Float(max(0.1, 360 * p * p)), Float(max(0.1, 360 * p * p))) : reveal }
        func draw(_ w: StudioWho, arms: Bool) {
            f.crew(arms: arms, SIMD4(Float(w.px - 14 * w.u), Float(w.py - 15 * w.u), Float(28 * w.u), Float(25 * w.u)), own(w), look(w, pc: pc, p: p, room: room, ambient: ambient))
        }
        let present = everyone.filter { !$0.isGone }, back = present.filter { !$0.isInFront }, fore = present.filter(\.isInFront).sorted { $0.sp.f.x < $1.sp.f.x }
        if p > 0.015 { f.room(SIMD4(Float(left), 0, Float(wide), Float(min(panel.h + 1, camY + 4))), reveal) }
        if p > 0.02 { for w in back { draw(w, arms: false) } }
        if p > 0.015 {
            f.bench(SIMD4(Float(left), Float(camY - 12 * sc), Float(wide), Float(panel.h - camY + 14 * sc)), reveal)
            if scene.background > 0 {
                let y = (169.5 - Z.bench) * sc + camY
                prop(.reel, -68 * sc, y - 20 * sc, 28 * sc, 22 * sc, a: SIMD4(-54 * sc, y, 2 * sc, reel), b: SIMD4(0, room * ease(0.72, 0.96, p), 0, 0))
            }
            for w in back { draw(w, arms: true) }
        }
        for w in back where w.sp.par.x > 0.02 && p > 0.02 {
            let k = w.sp.par.x, u = blend(1.05, 2 * sc, pc), y = camY + blend(-0.3, -sc, pc)
            prop(.parcel, w.px - 5 * u, y - 8 * u, 10 * u, 9 * u, a: SIMD4(w.px, y, u * k, 0), b: SIMD4(blend(2.4, 1, pc), clamp01(k * 2), 0, 0), color: w.kin.body)
        }

        // Front stage
        func hang(_ l: Lantern) {
            guard l.on > 0.01 else { return }
            let g = l.z * 17, rev = l.isMine ? free : reveal
            prop(.glow, l.x - g * 1.6, l.y + l.hang - g * 1.6, g * 3.2, g * 3.2, a: SIMD4(l.x, l.y + l.hang, blend(14.5 * fit, g * 1.6, pc), blend(19 * fit, g * 1.6, pc)), b: SIMD4(l.on * blend(0.34, 0.36, pc), 0, 0, 0), color: StudioLight.shown(l.color), rev: rev)
            prop(.lantern, l.x - l.z * 12 - l.hang * 0.6, l.y - l.z * 10, l.z * 24 + l.hang * 1.2, l.z * 18 + l.hang, a: SIMD4(l.x, l.y, l.z, l.hang), b: SIMD4(clamp01(l.on * 1.4), l.sway, 1 - pc, 0), color: l.color, more: SIMD3(0, 0, 8 * l.cord), rev: rev)
        }
        for l in lanterns where !l.who.isInFront { hang(l) }
        if p > 0.02, s > 0.01, let item = front ?? cards.first(where: \.isOut)?.item {
            let a = ease(0.74, 0.93, p) * ease(0.35, 0.9, s), bw = min(Z.boardWidth, panel.x + panel.w / 2 - 20 - Z.boardX), bh = height.x - Z.boardY - 14 - Z.counter, y = words.boardY
            if bw > 40 {
                // More from this chat: the sheets behind the board.
                for k in stride(from: Double(min(2, item.after)), to: 0, by: -1) {
                    prop(.board, Z.boardX - 24, y - 24, bw + 48, bh + 60, a: SIMD4(Z.boardX + 9 * k, y - 6 * k, bw - 18 * k, bh), b: SIMD4(13, a * (1 - 0.28 * k), 0, 0))
                }
                prop(.board, Z.boardX - 24, y - 20, bw + 48, bh + 60, a: SIMD4(Z.boardX, y, bw, bh), b: SIMD4(15, a, 0, 0), color: item.isRed ? StudioLight.red : StudioLight.amber)
            }
        }
        for w in fore where p > 0.02 { draw(w, arms: false) }
        if p > 0.02, s > 0.01 {
            let w = fore.last, k = w.map { clamp01(($0.sp.f.x - 0.75) * 4) } ?? 0
            prop(.counter, left, counterY - 9, wide, Z.counter + 11, a: SIMD4(counterY, Z.counter, w?.px ?? 0, k), b: SIMD4(1, ease(0, 0.25, s) * ease(0.05, 0.4, p), 0, 0))
        }
        for w in fore where p > 0.02 { draw(w, arms: true) }
        // The tests that failed, on the counter.
        let there = rack.x * ease(0.5, 0.9, p) * s
        if there > 0.01 {
            var stand = look(host, pc: pc, p: p, room: room, ambient: ambient)
            let u = 4.4, x = 286.0, y = counterY - 3 - 6.4 * u
            stand.c0 = SIMD4(Float(x), Float(y), Float(u), 0)
            stand.c1 = SIMD4(0, 7, 4, 4)
            stand.tool = SIMD4(3, Float(there), Float(tubes), 1)
            stand.amb = SIMD4(0.20, 0.19, 0.18, 0)
            stand.arm = .zero
            f.crew(arms: true, SIMD4(Float(x - 8 * u), Float(y - u), Float(16 * u), Float(9 * u)), reveal, stand)
        }
        for l in lanterns where l.who.isInFront { hang(l) }
        // The light under the door, as long as it is not the room's yet.
        if door.x > 0.01, p < 0.5 {
            let w = blend(lineW.x, max(lineW.x, panel.w * 0.42), ease(0, 0.3, p)), x = blend(lineX.x, 0, ease(0, 0.4, p))
            prop(.line, x - w * 2, panel.h - 9, w * 4, 30, a: SIMD4(x, panel.h - 1.5 - 0.3 * bright, w, 0.72 + 0.3 * bright), b: SIMD4(clamp01(door.x) * (1 - ease(0.06, 0.42, p)), 0.16, 0, 0), color: StudioLight.shown(lineColor), isClipped: false)
        }
        // The open notch's edge is a hairline; closed there is none, it is the hardware's own black.
        if p > 0.02 { prop(.edge, left - 2, 0, wide + 4, panel.h + 3, a: SIMD4(blend(0, isStrong ? 0.55 : 0.085, ease(0.12, 0.5, p)), 0, 0, 0), isClipped: false) }
    }

    /// Where a character is while the notch is closed: behind the hardware, by the lantern.
    private var closedPlace: SIMD2<Double> { SIMD2(-(half - 24), notch.height / 2 + 2.6) }

    private struct Lantern {
        var who: StudioWho
        var isMine: Bool
        var x: Double, y: Double, z: Double, hang: Double
        var color: SIMD3<Double>
        var on: Double, cord: Double, sway: Double
    }

    private func look(_ w: StudioWho, pc: Double, p: Double, room: Double, ambient: SIMD3<Double>) -> StudioCrew {
        let q = w.sp, s = w.kin
        let breath = calm ? 0 : sin(t * 2.6 + w.seed) * 0.5 + 0.5, isAsleep = q.shut.x > 0.8 && q.shut.t > 0.5, up = 1 + (isAsleep ? 0.030 : 0.022) * breath, squash = q.sq.x * 0.05, rush = min(0.10, abs(q.f.v) * 0.012)
        let isAlone = w === host && !crew.contains { $0.mood != .gone } && scene.production != .alert
        let dim = blend(1, 0.86, clamp01(q.sink.x)) * (isAlone ? blend(0.62, 0.86, pc) : 1) * (hovered != nil && hovered == w.id ? 1.12 : 1)
        func v(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> SIMD4<Float> { SIMD4(Float(a), Float(b), Float(c), Float(d)) }
        func c(_ x: SIMD3<Double>) -> SIMD4<Float> { v(x.x, x.y, x.z, 0) }
        return StudioCrew(
            c0: v(w.px, w.py, w.u, q.lean.x), c1: v(s.hw, s.hh, s.rt, s.rf), c2: v(s.taper, s.ears, q.droop.x, 7 - s.hh),
            c3: v(-s.hh + (7 - s.hh) + s.hh * 2 * 0.40, min(3.05, s.hw * 0.44), clamp01(q.shut.x), q.curve.x), c4: v(q.lx.x, q.ly.x, q.pupil.x, clamp01(q.brow.x)),
            c5: v(q.mouth.x, clamp01(q.smile.x), clamp01(q.flat.x), 0), c6: v(1 - squash * 0.9 - rush * 0.5 + (up - 1) * -0.3, up + squash + rush, dim, q.glow.x * room),
            paw: v(q.plx.x, q.ply.x, q.prx.x, q.pry.x), tool: v(Double(w.held), min(1.15, max(0, q.tool.x)) * (w.held == 8 ? 1 : ease(0.12, 0.5, p)), w.ta, w.tb),
            body: c(s.body), shade: c(s.shade), glow: c(w.held == 5 ? SIMD3(0.42, 0.62, 0.66) : SIMD3(0.50, 0.68, 0.78)), amb: c(ambient),
            arm: v(max(ease(0.02, 0.16, p), max(clamp01(q.lant.x * 1.2), w.held == 8 ? 1 : 0)), max(ease(0.02, 0.16, p), w.held == 8 ? 1 : 0), 0, 0))
    }
}

/// The colours of the lights, linear.
enum StudioLight {
    static let warm = SIMD3(1, 0.66, 0.33), amber = SIMD3(1, 0.60, 0.13), red = SIMD3(1, 0.13, 0.075)
    @inline(__always) static func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> { a + (b - a) * t }
    /// As the screen shows it.
    static func shown(_ c: SIMD3<Double>) -> SIMD3<Double> { SIMD3(pow(c.x, 1 / 2.2), pow(c.y, 1 / 2.2), pow(c.z, 1 / 2.2)) }
}

/// What is outside the window at an hour.
struct StudioSky {
    var a: SIMD3<Double>, b: SIMD3<Double>, sea: SIMD3<Double>, stars: Double
    /// The moon or the sun: x, y, size, there.
    var orb: SIMD4<Double>, orbColor: SIMD3<Double>, window: SIMD3<Double>

    static func of(_ sky: StudioScene.Sky) -> StudioSky {
        switch sky {
        case .night: StudioSky(a: SIMD3(0.0035, 0.0065, 0.017), b: SIMD3(0.012, 0.026, 0.046), sea: SIMD3(0.004, 0.010, 0.019), stars: 0.9, orb: SIMD4(-36, 82, 5.2, 1), orbColor: SIMD3(0.62, 0.68, 0.72), window: SIMD3(0.10, 0.15, 0.24))
        case .dawn: StudioSky(a: SIMD3(0.028, 0.045, 0.10), b: SIMD3(0.42, 0.20, 0.12), sea: SIMD3(0.045, 0.045, 0.07), stars: 0.15, orb: SIMD4(-30, 109, 6, 1), orbColor: SIMD3(1, 0.52, 0.25), window: SIMD3(0.42, 0.26, 0.20))
        case .day: StudioSky(a: SIMD3(0.10, 0.23, 0.40), b: SIMD3(0.32, 0.46, 0.55), sea: SIMD3(0.05, 0.13, 0.19), stars: 0, orb: SIMD4(-38, 74, 5.4, 1), orbColor: SIMD3(1, 0.93, 0.78), window: SIMD3(0.42, 0.50, 0.56))
        case .dusk: StudioSky(a: SIMD3(0.030, 0.030, 0.085), b: SIMD3(0.33, 0.115, 0.095), sea: SIMD3(0.040, 0.030, 0.060), stars: 0.35, orb: SIMD4(-34, 111, 6.4, 1), orbColor: SIMD3(1, 0.34, 0.16), window: SIMD3(0.34, 0.19, 0.22))
        }
    }

    /// A step towards `to`; true while there is still some way to go.
    mutating func move(to: StudioSky, _ k: Double) -> Bool {
        var far = 0.0
        func toward(_ x: inout SIMD3<Double>, _ y: SIMD3<Double>) { let d = y - x; far += abs(d.x) + abs(d.y) + abs(d.z); x += d * k }
        toward(&a, to.a); toward(&b, to.b); toward(&sea, to.sea); toward(&orbColor, to.orbColor); toward(&window, to.window)
        let d = to.orb - orb
        far += abs(d.x) + abs(d.y) + abs(d.z) + abs(to.stars - stars)
        orb += d * k
        stars += (to.stars - stars) * k
        return far > 0.004
    }
}
