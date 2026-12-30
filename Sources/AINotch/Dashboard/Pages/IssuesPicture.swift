import AppKit
import SwiftUI

// What stands behind and before the letters: the sky, the house where the work goes on, the counter, and the agents in
// their windows. The street is one still picture, made anew when something in it changed. The agents have two small
// layers of their own, one behind the letters and one with their paws before them.

/// One agent in its window.
struct IssuesPerson: Equatable, Identifiable {
    /// The issue.
    var id: String
    /// The chat: the same one of the crew has it on every page.
    var chat: String
    /// Only in made-up pictures.
    var seat: Int?
    var isWaiting: Bool
    /// The middle of its window; how much smaller it is where there are many.
    var x: Double, scale: Double
    /// Its letter is up in the light, and it with it.
    var isUp: Bool
}

struct IssuesPicture: View, Equatable {
    let plan: IssuesPlan
    let letters: [IssuesLetter]
    /// Could not be read: fog lies on the counter.
    let isLost: Bool

    private struct Key: Hashable {
        struct Window: Hashable { var x: Double, slot: Double, light: Int, body: Int }
        var windows: [Window], isLost: Bool, counter: Double
    }
    let seats: [String: Int]
    private var key: Key {
        Key(windows: letters.filter { $0.part == .progress }.map { l in
            Key.Window(x: l.x, slot: l.slot, light: l.doing == .waiting ? 2 : l.doing == .working ? 1 : 0, body: l.doing == nil ? -1 : seats[l.id] ?? -1)
        }, isLost: isLost, counter: plan.counter)
    }

    nonisolated static func == (a: Self, b: Self) -> Bool { a.plan == b.plan && a.letters == b.letters && a.isLost == b.isLost && a.seats == b.seats }

    var body: some View {
        let key = key, plan = plan
        StreetStill(key: key) { p, size in Self.draw(&p, key, plan, width: size.width) }
            .frame(width: plan.width, height: plan.ground)
            // It joins the window's own sky under the line of the week.
            .mask { VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 56); Color.black } }
            .background(alignment: .bottom) { IssuesBareCounter(strip: plan.strip) }
    }

    private static func draw(_ p: inout StreetPicture, _ key: Key, _ plan: IssuesPlan, width: Double) {
        let big = plan.isBig, cy = plan.counter, wh = plan.windows, top = plan.eaves
        func lights(_ more: [(at: SIMD4<Double>, color: SIMD3<Double>)] = []) { p.lights(more, ambient: p.isDay ? IssuesLight.day : IssuesLight.night) }
        lights()
        // The night over the whole window, the sea at its foot.
        p.put(.sky, 0, 0, width, cy + 2, SIMD4(cy - (big ? 34 : 24), width + 50, cy + 2, -DK.bar), SIMD4(0, 0, 0, 0), .zero)
        p.wall(StreetWall(x: plan.houseLeft + plan.houseWide / 2, width: plan.houseWide + (big ? 14 : 8), eaves: top, foot: cy, roof: plan.roof, isFlat: true, body: SIMD3(0.135, 0.140, 0.150), light: 0.5))
        var lit: [(at: SIMD4<Double>, color: SIMD3<Double>)] = []
        let cap = Int((plan.houseWide + 1) / plan.slot)
        // Windows without an issue are not there: the wall is whole.
        for w in key.windows {
            let narrow = w.slot / plan.slot, gw = w.slot - (big ? 8 : 6) * narrow, body = StudioKin.all.indices.contains(w.body) ? StudioKin.all[w.body].body : SIMD3(0.20, 0.21, 0.23)
            var pane = StreetPane(x: w.x - gw / 2, y: cy - wh, width: gw, height: wh)
            pane.light = w.light == 2 ? (p.isDay ? 0.62 : 0.90) : w.light == 1 ? 0.92 : 0
            pane.color = w.light == 2 ? IssuesLight.amber : IssuesLight.warm
            pane.body = body; pane.room = wh * 0.6; pane.frame = 2; pane.bars = (0, 1e4, 0)
            pane.lamp = w.light == 1 ? (big ? 0.95 : 0.7) * max(0.6, narrow) : 0
            p.window(pane)
            if w.light > 0, lit.count < 12 { lit.append((SIMD4(w.x, cy - 46, big ? 80 : 56, 0), (w.light == 2 ? IssuesLight.amber : IssuesLight.warm) * (0.7 * (w.light == 2 ? 0.5 : 0.75) * (key.windows.count > cap ? 0.7 : 1)))) }
        }
        lights(lit)
        p.front(width: width, y: cy, height: plan.strip + 2)
        lights()
        if key.isLost {
            for i in 0..<4 { p.fog(plan.left(i) + plan.wide(i) * 0.45, cy - (big ? 26 : 18), plan.wide(i) * 0.46, big ? 40 : 28, 1) }
        }
    }
}

/// The counter without a graphics processor, and until the picture is there.
private struct IssuesBareCounter: View {
    let strip: Double
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(spacing: 0) {
            DashLight.color(scheme == .light ? SIMD3(0.20, 0.135, 0.09) : SIMD3(0.012, 0.009, 0.008)).frame(height: 8)
            DashLight.color(scheme == .light ? SIMD3(0.075, 0.048, 0.032) : SIMD3(0.0052, 0.0036, 0.0028)).frame(height: strip)
        }
    }
}

/// The lamp over the chosen letter as it falls on the counter: it moves without a new picture.
struct IssuesLamp: View {
    let x: Double, plan: IssuesPlan
    let id: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let half = plan.isBig ? 330.0 : 220
        ZStack(alignment: .top) {
            Self.pool(SIMD3(0.128, 0.075, 0.033), plan, half).frame(width: 2 * half, height: 8)
            Self.pool(SIMD3(0.058, 0.035, 0.016), plan, half).frame(width: 2 * half, height: plan.strip).mask { LinearGradient(colors: [.black, .black.opacity(0.35)], startPoint: .top, endPoint: .bottom) }.offset(y: 8)
        }
        .blendMode(.plusLighter)
        .opacity(scheme == .light ? 0.5 : 1)
        .position(x: x, y: plan.counter - 8 + (plan.strip + 8) / 2)
        .animation(.dashSnappy, value: id)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private static func pool(_ c: SIMD3<Double>, _ plan: IssuesPlan, _ half: Double) -> LinearGradient {
        let up = plan.isBig ? 150.0 : 96
        return LinearGradient(stops: stride(from: -1.0, through: 1.0, by: 0.125).map { t in
            let k = IssuesLight.lamp(t * half, up, reach: up) / IssuesLight.lamp(0, up, reach: up) * IssuesLight.smooth(1, 0.8, abs(t))
            // As a colour with little of it, not as a dark one: so it can never be a dark box.
            return Gradient.Stop(color: Color(.sRGB, red: 1, green: c.y / c.x, blue: c.z / c.x, opacity: c.x * k), location: (t + 1) / 2)
        }, startPoint: .leading, endPoint: .trailing)
    }
}

// MARK: The agents

/// Moves the agents in their windows. A frame is made only while something moves: springs on their way, or somebody at
/// work, in bursts with a rest between; nothing at all while nobody sees the window.
@MainActor final class IssuesCrew: ObservableObject {
    struct Scene: Equatable { var people: [IssuesPerson] = [], plan = IssuesPlan(width: 1440, height: 822), isDay = false }
    /// Where the two layers are, on the page: over the house, and as far to its left as a lantern shines.
    struct Box: Equatable { var x: Double, y: Double, width: Double, height: Double }

    private final class One {
        let who: StudioWho
        var person: IssuesPerson
        /// How far it has come up behind the counter, and up with its letter.
        var there = Spring(0, 0.5, 1), up = Spring(0, 0.25, 1), x: Spring
        var since = 0.0, blinkAt = 0.0
        var isLeaving = false
        init(_ who: StudioWho, _ person: IssuesPerson) { self.who = who; self.person = person; x = Spring(person.x, 0.62, 1) }
    }
    private(set) var scene = Scene()
    private var all: [One] = []
    private var back = StudioFrame(), front = StudioFrame()
    private var t = 0.0, busyUntil = 0.0
    private weak var backView: IssuesCrewLayer?, frontView: IssuesCrewLayer?
    private var link: CADisplayLink?, last = 0.0, wake: Timer?, watches: [NSObjectProtocol] = []
    /// What a frame takes on the main thread, for the bench.
    static var onAnyFrame: ((Double) -> Void)?

    static func box(_ plan: IssuesPlan) -> Box {
        let side = plan.isBig ? 60.0 : 40
        return Box(x: plan.houseLeft - side, y: plan.eaves - 8, width: plan.houseWide + 2 * side, height: plan.counter - plan.eaves + 18)
    }
    static func seat(_ p: IssuesPerson) -> Int { p.seat ?? StudioCast.seat(p.chat, not: []) }

    func show(_ next: Scene, isMoving: Bool) {
        guard next != scene || all.isEmpty else { return }
        let first = all.isEmpty && scene.people.isEmpty, resized = next.plan != scene.plan
        scene = next
        for p in next.people {
            if let one = all.first(where: { $0.person.id == p.id && $0.person.chat == p.chat }) { one.person = p; one.isLeaving = false } else {
                let seat = Self.seat(p), one = One(StudioWho(id: p.chat, kin: StudioKin.all[seat], kinIndex: seat), p)
                all.append(one)
                if first || !isMoving { one.there.jump(1); aim(one); one.who.sp.settle(); one.up.jump(p.isUp ? 1 : 0) }
            }
        }
        for one in all where !next.people.contains(where: { $0.id == one.person.id && $0.chat == one.person.chat }) { one.isLeaving = true }
        for one in all {
            one.there.go(one.isLeaving ? 0 : 1); one.up.go(one.person.isUp ? 1 : 0)
            if resized { one.x.jump(one.person.x) } else { one.x.go(one.person.x) }
        }
        if !isMoving { for one in all { aim(one); one.who.sp.settle(); one.there.jump(one.there.t); one.up.jump(one.up.t); one.x.jump(one.x.t) } }
        all.removeAll { $0.isLeaving && $0.there.x < 0.01 }
        run()
    }

    /// Where its parts go now.
    private func aim(_ one: One) {
        let w = one.who, isWaiting = one.person.isWaiting, isAwake = t < busyUntil && !isWaiting
        var pose = StreetPose(.stands)
        pose.pl = SIMD2(-5.4, 5.2); pose.pr = SIMD2(5.4, 5.2)
        if isWaiting { pose.ly = -0.05; pose.mouth = 0.6; pose.lant = 1 } else {
            pose.ly = 0.62; pose.lx = 0.1
            if isAwake {
                // It reads its sheet line by line, and taps on it now and then.
                let k = t + w.seed, tap = max(0, sin(k * 1.1)) > 0.6 ? max(0, sin(k * 17)) : 0
                pose.lx = 0.45 * sin(k * 2.1)
                pose.ly = 0.62 + 0.10 * sin(k * 0.9)
                pose.pr.y -= 0.8 * tap
            }
        }
        if isAwake || isWaiting { pose.shut = t < one.blinkAt + 0.11 && t > one.blinkAt ? 1 : 0 }
        w.sp.go(pose)
        w.sp.there.go(1)
    }

    private func step(_ dt: Double) {
        t += dt
        for one in all { if t > one.blinkAt + 0.12 { one.blinkAt = t + 1.4 + 2.2 * abs(sin(t * 7.7 + one.who.seed)) }; aim(one) }
        let n = max(1, Int((dt / 0.004).rounded(.up))), h = dt / Double(n)
        for one in all { for _ in 0..<n { one.who.sp.step(h); one.there.step(h); one.up.step(h); one.x.step(h) } }
        all.removeAll { $0.isLeaving && $0.there.x < 0.01 && $0.there.still }
    }
    private var isStill: Bool {
        all.allSatisfy { one in
            guard one.there.still, one.up.still, one.x.still else { return false }
            return withUnsafeBytes(of: one.who.sp) { $0.bindMemory(to: Spring.self).allSatisfy(\.still) }
        }
    }

    // MARK: Frames

    private func make(_ frame: inout StudioFrame, arms: Bool, scale: Double) {
        let box = Self.box(scene.plan), plan = scene.plan, big = plan.isBig, cy = plan.counter, ambient = IssuesLight.night
        func f(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> SIMD4<Float> { SIMD4(Float(x), Float(y), Float(w), Float(h)) }
        frame.begin()
        // A lamp over each. They stand close, so each lamp gives as much less as it gets from the others.
        for one in all.prefix(14) {
            let u = (big ? 2.3 : 1.55) * one.person.scale, y = place(one), up = 20 * u, reach = 62 * u / 2.4
            func fall(_ dx: Double) -> Double { 1 / (1 + 4 * (dx * dx + up * up) / (reach * reach)) }
            let all = all.prefix(14).reduce(0.0) { $0 + $1.there.x * fall($1.x.x - one.x.x) }
            frame.light(one.x.x, y - up, reach, 0, IssuesLight.warm * (1.6 * (1 + 0.9 * one.up.x) * one.there.x * fall(0) / max(all, fall(0))))
        }
        frame.common(org: SIMD4(Float(-box.x), Float(-box.y), Float(scale), 0), view: f(box.width * scale, box.height * scale, 0, 0), panel: SIMD4(0, 1e5, 1e5, 1), flare: 0, railHalf: 0, room: 0, cam: .zero, ambient: ambient,
                     window: .zero, rail: .zero, sky: .of(.night), stars: 0, beam: .zero, beamColor: .zero, boat: .zero, face: 0)
        for one in all {
            let w = one.who, u = (big ? 2.3 : 1.55) * one.person.scale, y = place(one)
            w.u = u; w.px = one.x.x; w.py = y
            frame.crew(arms: arms, f(w.px - 14 * u, y - 15 * u, 28 * u, 29 * u), StudioFrame.free, StreetPicture.crew(w, ambient: ambient))
        }
        guard arms else { return }
        for one in all where one.who.sp.lant.x > 0.01 {
            let r = (big ? 1.5 : 1.05) * max(0.75, one.person.scale), slot = plan.slot * one.person.scale, on = one.who.sp.lant.x * one.there.x
            let hx = one.x.x - (slot - (big ? 8 : 6)) / 2 + 2, hy = cy - plan.windows + (big ? 20 : 13), gx = big ? 54.0 : 36, gy = big ? 36.0 : 24
            frame.prop(.glow, f(hx - gx, hy + 8 * r - gy, 2 * gx, 2 * gy), StudioFrame.free, false, SIMD4(hx, hy + 8 * r, gx, gy), SIMD4((scene.isDay ? 0.05 : 0.42) * on, 0, 0, 0), StudioLight.shown(SIMD3(1, 0.60, 0.13)), .zero)
            frame.prop(.lantern, f(hx - 20 * r, hy - 10 * r, 40 * r, 32 * r), StudioFrame.free, false, SIMD4(hx, hy, r, 8.3 * r), SIMD4(min(1, on * 1.4), one.who.sp.swing.x, 0, 0), SIMD3(1, 0.60, 0.13), .zero)
        }
    }
    /// Its middle: it comes up behind the counter, and higher when its letter is up.
    private func place(_ one: One) -> Double {
        let plan = scene.plan, k = one.person.scale
        return plan.counter - (plan.isBig ? 52 : 33.5) * (0.72 + 0.28 * k) - (plan.lift + plan.size * 2.6) * one.up.x + (1 - one.there.x) * (plan.isBig ? 60 : 40)
    }
    /// Off screen nobody waits for the shaders: they are made on the spot.
    private static let forPictures = try? StudioRenderer()
    func image(arms: Bool, scale: Double) -> CGImage? {
        guard let renderer = StudioRenderer.shared ?? Self.forPictures, !all.isEmpty else { return nil }
        let box = Self.box(scene.plan)
        var frame = StudioFrame()
        make(&frame, arms: arms, scale: scale)
        return renderer.image(&frame, width: Int((box.width * scale).rounded()), height: Int((box.height * scale).rounded()))?.image
    }

    // MARK: The clock

    fileprivate func attach(_ view: IssuesCrewLayer) {
        if view.isFront { frontView = view } else { backView = view }
        link?.invalidate(); link = nil
        for w in watches { NotificationCenter.default.removeObserver(w) }
        watches = []
        guard let window = view.window else { return }
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            watches.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.run() } })
        }
        // A locked or sleeping screen stops it as well.
        MotionGate.start()
        watches.append(NotificationCenter.default.addObserver(forName: MotionGate.changed, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.run() } })
        run()
    }
    private var isSeen: Bool { (backView?.window ?? frontView?.window).map { $0.occlusionState.contains(.visible) } ?? false && !MotionGate.suspended }
    private var works: Bool { !Motion.reduce && all.contains { !$0.person.isWaiting && !$0.isLeaving } }

    func run() {
        wake?.invalidate(); wake = nil
        guard isSeen, let host = backView ?? frontView else { link?.isPaused = true; return }
        guard StudioRenderer.shared != nil else { StudioRenderer.prepare { [weak self] in if StudioRenderer.shared != nil { self?.run() } }; return }
        if link == nil {
            let made = host.displayLink(target: self, selector: #selector(tick))
            made.isPaused = true
            made.add(to: .main, forMode: .common)
            link = made
        }
        guard let link, link.isPaused else { return }
        last = 0
        link.isPaused = false
    }
    @objc private func tick(_ link: CADisplayLink) {
        let began = CACurrentMediaTime(), now = link.targetTimestamp, dt = last > 0 ? min(now - last, 0.05) : 1.0 / 60
        last = now
        step(dt)
        draw()
        let isAwake = works && t < busyUntil
        // Quick while something is on its way, and at half the pace while somebody only works.
        link.preferredFrameRateRange = all.contains { !$0.there.still || !$0.up.still || !$0.x.still } ? CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120) : CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        Self.onAnyFrame?(CACurrentMediaTime() - began)
        if !isSeen || (isStill && !isAwake) { rest() }
    }
    private func rest() {
        link?.isPaused = true
        guard isSeen, works else { return }
        // Then it works again for a little while.
        let timer = Timer(timeInterval: 2.5 + 3.5 * abs(sin(t * 3.1)), repeats: false) { [weak self] _ in MainActor.assumeIsolated {
            guard let self else { return }
            self.busyUntil = self.t + 2.4
            self.run()
        } }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        wake = timer
    }
    private func draw() {
        guard let renderer = StudioRenderer.shared else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for view in [backView, frontView].compactMap({ $0 }) {
            guard let layer = view.ready(renderer) else { continue }
            if view.isFront { make(&front, arms: true, scale: view.scale); renderer.draw(&front, in: layer) } else { make(&back, arms: false, scale: view.scale); renderer.draw(&back, in: layer) }
        }
    }
}

/// One of the two layers the agents are drawn in.
final class IssuesCrewLayer: NSView {
    let isFront: Bool
    private weak var crew: IssuesCrew?
    private var metal: CAMetalLayer?
    override var isFlipped: Bool { true }
    var scale: Double { Double(window?.backingScaleFactor ?? 2) }

    init(_ crew: IssuesCrew, isFront: Bool) {
        self.crew = crew
        self.isFront = isFront
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); crew?.attach(self) }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); crew?.run() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); crew?.run() }

    func ready(_ renderer: StudioRenderer) -> CAMetalLayer? {
        guard bounds.width >= 1, bounds.height >= 1 else { return nil }
        let made = metal ?? {
            let l = renderer.makeLayer()
            layer?.addSublayer(l)
            metal = l
            return l
        }()
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        if made.frame != bounds { made.frame = bounds }
        if made.contentsScale != scale { made.contentsScale = scale }
        if made.drawableSize != size { made.drawableSize = size }
        return made
    }
}

private struct IssuesCrewHost: NSViewRepresentable {
    let crew: IssuesCrew, isFront: Bool
    func makeNSView(context: Context) -> IssuesCrewLayer { IssuesCrewLayer(crew, isFront: isFront) }
    func updateNSView(_ view: IssuesCrewLayer, context: Context) {}
}

/// The agents behind the letters, or their paws and lanterns before them.
struct IssuesCrewView: View {
    @ObservedObject var crew: IssuesCrew
    let scene: IssuesCrew.Scene
    let isFront: Bool
    @Environment(\.dkPicture) private var isPicture

    var body: some View {
        let box = IssuesCrew.box(scene.plan)
        Group {
            if isPicture { if let image = still { Image(decorative: image, scale: 2).resizable() } } else { IssuesCrewHost(crew: crew, isFront: isFront) }
        }
        .frame(width: box.width, height: box.height)
        // Behind the counter: what is lower than its top does not show. The paws lie before it.
        .mask(alignment: .top) { Rectangle().frame(height: isFront ? box.height : scene.plan.counter - box.y) }
        .offset(x: box.x, y: box.y)
        .onChange(of: scene, initial: true) { if !isPicture, !isFront { crew.show(scene, isMoving: !Motion.reduce) } }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private var still: CGImage? {
        crew.show(scene, isMoving: false)
        return crew.image(arms: isFront, scale: 2)
    }
}
