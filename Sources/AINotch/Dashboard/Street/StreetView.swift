import AppKit
import Combine
import DashCore
import NotchCore
import SwiftUI

/// Today as a street of houses. The picture is one Metal layer; the words and the buttons are SwiftUI pieces that are placed
/// in the same step. Nothing here reads or decides: it shows a snapshot and hands clicks to `TodayActions`.
struct TodayStreet: NSViewRepresentable {
    @ObservedObject var model: TodayModel
    let actions: TodayActions
    let query: String
    var offer: LinearOffer?
    /// There was a Linear sign-in once (a workspace is known).
    var linearBefore = false
    /// The page in front.
    var toward = DashPane.today
    /// For pictures: what the pointer is on, as "house", "house:request", "light", "pile", "parcel:id" or "line:review".
    var pointed: String?
    @Environment(\.colorScheme) private var look
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dkPicture) private var isPicture

    func makeNSView(context: Context) -> StreetHost { StreetHost(model: model) }
    func updateNSView(_ v: StreetHost, context: Context) {
        v.take(.init(snapshot: model.snapshot, now: model.now, span: model.span, open: model.open, query: query, toward: toward, ink: StreetInk(isDay: look == .light, isStrong: contrast == .increased),
                     isPicture: isPicture, isLive: model.isLive, linearBefore: linearBefore, pointed: pointed, files: model.files, again: model.again), actions: actions, offer: offer)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: StreetHost, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions(by: CGSize(width: 1440, height: 900)) }
}

/// A piece of words, made again only when what it says changes.
@MainActor final class StreetWord {
    let piece = StudioPiece()
    private var key: AnyHashable?
    var fade = Spring(1, 0.2, 1)
    /// It still says what somebody else said.
    var isBlank = true
    /// With a pace, it may keep what it says for a few frames more. Says whether it is up to date.
    @discardableResult func show(_ key: some Hashable, _ ink: StreetInk, pace: StreetPace? = nil, _ view: () -> some View) -> Bool {
        let next = AnyHashable([AnyHashable(key), AnyHashable(ink.isDay), AnyHashable(ink.isStrong)])
        guard next != self.key else { isBlank = false; return true }
        if let pace, !pace.may() { return false }
        let from = CACurrentMediaTime()
        self.key = next
        isBlank = false
        piece.look = ink.isDay ? .light : .dark
        piece.show(view())
        // Putting it on the screen at the end of the frame costs as much again.
        pace?.left -= (CACurrentMediaTime() - from) * 2
        return true
    }
    var size: CGSize { piece.frame.size }
}

/// New words take longer than anything else a frame does. They are made a few in each frame, before they are seen.
@MainActor final class StreetPace {
    fileprivate(set) var left = 0.0, waits = false, isFree = true
    func begin(isFree: Bool) { left = 0.002; waits = false; self.isFree = isFree }
    func may() -> Bool {
        if isFree || left > 0 { return true }
        waits = true
        return false
    }
}

/// Lines drawn into a small view: the pointer's minute, and from a window to its words.
private final class StreetLines: NSView {
    var lines: [(CGPoint, CGPoint)] = [] { didSet { needsDisplay = true } }
    var color = NSColor.white { didSet { if color != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) {
        color.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        for (a, b) in lines { path.move(to: a); path.line(to: b) }
        path.stroke()
    }
}
private final class StreetPictureView: NSView {
    var image: CGImage? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) { if let image { NSImage(cgImage: image, size: bounds.size).draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil) } }
}
private final class StreetStage: NSView {
    override var isFlipped: Bool { true }
    /// The street decides who is hit.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor final class StreetHost: NSView {
    struct Input {
        var snapshot: TodaySnapshot, now: Double, span: TodaySpan, open: String?, query: String, toward: DashPane, ink: StreetInk, isPicture: Bool, isLive: Bool, linearBefore: Bool, pointed: String?, files: AgentsFiles.Answer, again = TodayModel.Again.no
        var isAway: Bool { toward != .today }
    }
    enum Target: Equatable { case house(String), parcel(String), line(StreetShelf.Kind), pile, reel(String), light, release(String), before, after }

    let engine = StreetEngine()
    private let model: TodayModel
    private(set) var input: Input?
    private var actions = TodayActions()
    private var offer: LinearOffer?
    private var ink = StreetInk()
    private var sm: StreetSizes { engine.size }

    // The picture.
    private let stage = StreetStage(), back = StudioLayerHost(), picture = StreetPictureView(), words = StreetStage()
    private var metal: CAMetalLayer?, renderer: StreetRenderer?, isAsked = false
    private var street = StreetPicture(), movers = StreetPicture()
    private var streetKey: Int?, moversKey: Int?
    let gauge = StudioGauge()
    /// A bench listens here: every frame's work in seconds, and whether the kept street was drawn again.
    var onFrame: ((_ work: Double, _ hasStreet: Bool) -> Void)?

    // The words.
    private var names: [String: StreetWord] = [:], lineCount: [String: Int] = [:]
    private var ticks: [Int: StreetWord] = [:]
    private let nowWord = StreetWord(), atWord = StreetWord(), range = StreetWord(), calm = StreetWord(), hover = StreetWord(), empty = StreetWord(), who = StreetWord(), filed = StreetWord(), before = StreetWord(), after = StreetWord(), note = StreetWord(), runs = StreetWord()
    private struct Label { var word: StreetWord, isHead: Bool, minute: () -> Double, at = 0.0 }
    private let pace = StreetPace()
    private var isAllNew = true, spare: [StreetWord] = [], fills: [() -> Void] = []
    private(set) lazy var access = StreetAccess(self)
    private var labels: [Label] = [], labelKey: AnyHashable?, labelHouse: String?
    private var ghosts: [(word: StreetWord, a: Spring)] = []
    private var parcels: [String: StreetWord] = [:], counts: [StreetShelf.Kind: StreetWord] = [:]
    @MainActor private struct Card {
        var card: StreetCard
        let words = StreetWord(), buttons = StreetWord(), state = StreetCardState()
    }
    private var cards: [String: Card] = [:]
    private let atLine = StreetLines(), leads = StreetLines()
    private var calmA = Spring(0, 0.4, 1), emptyA = Spring(0, 0.3, 1), tagA = Spring(0, 0.14, 1), noteA = Spring(0, 0.24, 1)
    private var tagPlace = CGPoint.zero, tagKey: AnyHashable?
    private var notice: StreetNotice?, noticeUntil = 0.0

    // Time.
    private var link: CADisplayLink?, last = 0.0, alarm: Timer?, rated = CAFrameRateRange.default
    private var tokens: [NSObjectProtocol] = [], bag = Set<AnyCancellable>(), options: Any?
    private var quickUntil = 0.0, isFull = true, wasGliding = false, isGliding = false
    private(set) var isQuick = true
    private var lastAct = 0.0, holdUntil = 0.0, isStarted = false
    private var pressed: Target?, target: Target?
    private var popover: NSPopover?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { !(input?.isAway ?? true) }

    init(model: TodayModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        for v in [stage, back, picture, words] { v.wantsLayer = true }
        addSubview(stage)
        stage.addSubview(back); stage.addSubview(picture); stage.addSubview(words)
        picture.isHidden = true
        for v in [atLine, leads] { v.wantsLayer = true; v.isHidden = true; words.addSubview(v) }
        for w in [nowWord, atWord, range, note, calm, empty, who, filed, before, after, runs] { words.addSubview(w.piece) }
        words.addSubview(hover.piece)
        MotionPrefs.shared.$reduce.sink { [weak self] on in self?.engine.isStill = on; self?.engine.hasFades = on; self?.wake() }.store(in: &bag)
        MotionGate.start()
        tokens.append(NotificationCenter.default.addObserver(forName: MotionGate.changed, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.wake() } })
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { MainActor.assumeIsolated { tokens.forEach(NotificationCenter.default.removeObserver); if let options { NSEvent.removeMonitor(options) }; alarm?.invalidate(); link?.invalidate() } }

    // MARK: What is shown

    /// A search or another time changes much at once, here and in the bar. The street takes it in the next frame, so that
    /// neither has to wait for the other and no movement begins in a long one.
    func take(_ next: Input, actions: TodayActions, offer: LinearOffer?) {
        if let was = input, isSeen, !next.isPicture, later != nil || was.query != next.query || was.span != next.span {
            later = { [weak self] in self?.set(next, actions: actions, offer: offer) }
            wake()
        } else {
            later = nil
            set(next, actions: actions, offer: offer)
        }
    }
    private var later: (() -> Void)?
    private func set(_ next: Input, actions: TodayActions, offer: LinearOffer?) {
        let was = input, isFirst = was == nil
        self.actions = actions
        if self.offer !== offer {
            self.offer = offer
            offer?.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.wake() } }.store(in: &bag)
        }
        input = next
        if was?.ink != next.ink { isAllNew = true }
        if next.isAway { toward = next.toward }
        ink = next.ink
        engine.isDay = next.ink.isDay
        engine.isStrong = next.ink.isStrong
        engine.isStill = next.isPicture || Motion.reduce
        engine.hasFades = !next.isPicture && Motion.reduce
        if let was, was.snapshot != next.snapshot || was.span != next.span || was.query != next.query { calmly() }
        let fixed = StreetScene.minute(next.now)
        engine.clock = next.isLive ? { StreetScene.minute(Date().timeIntervalSince1970) } : { fixed }
        // While words are searched for, the whole day is shown; then the time comes back that was there before.
        let span = next.query.isEmpty ? next.span : .day, wasSpan = was.map { $0.query.isEmpty ? $0.span : .day }
        let minutes = max(60, (next.now - span.start(now: next.now, first: next.snapshot.firstChat)) / 60)
        if let wasSpan, wasSpan != span, TodaySpan.allCases.firstIndex(of: span)! < TodaySpan.allCases.firstIndex(of: wasSpan)!, !engine.isStill { holdUntil = CACurrentMediaTime() + 0.62 }
        if bounds.width > 0 { engine.resize(bounds.width, bounds.height) }
        if was?.snapshot != next.snapshot || was?.now != next.now || was?.query.isEmpty != next.query.isEmpty { scene(jump: isFirst) }
        engine.show(minutes: minutes, allDay: span != .hour, jump: isFirst)
        engine.search(next.query)
        engine.select(next.open)
        if let was, !next.isPicture { access.tell(was.snapshot, next.snapshot, now: next.now) }
        if was?.isAway != next.isAway || was?.query.isEmpty == false && next.query.isEmpty { claim() }
        if was?.isAway != next.isAway {
            engine.go(away: next.isAway)
            engine.pointer = nil
            engine.stale = 2
            if next.isAway { popover?.close() }
            if isFirst { engine.settle() }
        }
        if next.isPicture { needsLayout = true } else if isFirst { frame(0) } else { wake() }
    }

    /// The snapshot as a street. Houses that leave the time shown stay until it has closed over them.
    private func scene(jump: Bool = false) {
        guard let input else { return }
        var next = StreetScene(input.snapshot, now: input.now, room: engine.shelf.room)
        let left = holdUntil - CACurrentMediaTime()
        isHeld = !jump && (left > 0 || holds)
        let stand = engine.scene.houses.map(\.id)
        func place(_ id: String, _ i: Int) -> Int { stand.firstIndex(of: id) ?? stand.count + i }
        if left > 0, !jump {
            next.houses = next.houses.map { n in engine.scene.houses.first { $0.id == n.id && $0.requests.count > n.requests.count } ?? n } + engine.scene.houses.filter { h in !next.houses.contains { $0.id == h.id } }
            DispatchQueue.main.asyncAfter(deadline: .now() + left + 0.02) { [weak self] in self?.scene(); self?.wake() }
        }
        // As they stand, new ones at the end.
        if isHeld { next.houses = next.houses.enumerated().sorted { place($0.element.id, $0.offset) < place($1.element.id, $1.offset) }.map(\.element) }
        for n in input.snapshot.needs {
            let card = StreetCard(n, now: input.now)
            if cards[card.id] == nil { cards[card.id] = Card(card: card) } else { cards[card.id]!.card = card }
        }
        engine.set(next, jump: jump)
        labelKey = nil
    }

    /// The houses stand in the order of who needs you. While the pointer is on them, one is open or the keys walk along them,
    /// they stay where they are; the new order comes when that ends.
    private var isHeld = false
    private var holds: Bool {
        let e = engine
        return e.selected != nil || e.focus != nil || (e.over == nil && e.pointer.map { $0.y > e.topY - 24 && $0.y < e.floorY + 44 && $0.x < e.width - sm.right } ?? false)
    }
    private func settleOrder() { if isHeld, !holds, holdUntil < CACurrentMediaTime() { scene() } }

    // MARK: Time

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tokens.dropFirst().forEach(NotificationCenter.default.removeObserver)
        tokens = Array(tokens.prefix(1))
        if let options { NSEvent.removeMonitor(options); self.options = nil }
        guard let window else { link?.invalidate(); link = nil; alarm?.invalidate(); return }
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didChangeBackingPropertiesNotification] {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] n in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if n.name == NSWindow.didResignKeyNotification { self.option(false) }
                    if self.isSeen { self.needsLayout = true }
                    self.wake()
                }
            })
        }
        options = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
            MainActor.assumeIsolated { self?.option(e.window === self?.window && e.modifierFlags.contains(.option)) }
            return e
        }
        needsLayout = true
        claim()
        wake()
    }
    /// The shortcuts answer the prompt that waits longest: only its buttons say them.
    private func option(_ on: Bool) {
        let first = input?.snapshot.needs.first { if case .ask = $0 { true } else { false } }?.id
        for (id, c) in cards where c.state.option != (on && id == first) { c.state.option = on && id == first }
    }
    /// Keys go to the street when nothing else in the window has them.
    private func claim() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let window, input?.isAway == false, window.firstResponder === window || window.firstResponder == nil else { return }
            window.makeFirstResponder(self)
        }
    }
    /// With Reduce Motion the new picture fades in over the old one, and nothing moves.
    private func calmly() {
        guard Motion.reduce, input?.isPicture != true, isSeen, !isGone, let layer = stage.layer else { return }
        let fade = CATransition()
        fade.type = .fade; fade.duration = 0.16
        layer.add(fade, forKey: "calm")
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for v in [stage, back, picture, words] where v.frame != bounds { v.frame = bounds }
        let had = engine.shelf
        engine.resize(bounds.width, bounds.height)
        if had != engine.shelf || !isStarted { isStarted = true; scene(jump: true) }
        fit()
        CATransaction.commit()
        if input?.isPicture == true { still() } else { frame(0); wake() }
    }

    /// The surface the street is drawn on is as large as the page.
    private func fit() {
        guard let metal, bounds.width > 0, bounds.height > 0 else { return }
        let scale = window?.backingScaleFactor ?? 2, size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        metal.frame = bounds
        if metal.contentsScale != scale { metal.contentsScale = scale }
        if metal.drawableSize != size { metal.drawableSize = size; streetKey = nil }
    }
    var surface: CGSize? { metal?.drawableSize }

    private var isSeen: Bool { window.map { $0.occlusionState.contains(.visible) } ?? false && !MotionGate.suspended }
    /// Another page covers it whole.
    private var isGone: Bool { engine.cam.t == 1 && engine.cam.x > 0.999 }

    /// `quick`: somebody did something, or something new is shown. What moves by itself runs at a lower rate.
    func wake(quick: Bool = true) {
        guard input?.isPicture != true else { return }
        if quick { isFull = true; quickUntil = CACurrentMediaTime() + 0.4 }
        guard isSeen else { link?.isPaused = true; alarm?.invalidate(); return }
        alarm?.invalidate(); alarm = nil
        if link == nil {
            let made = displayLink(target: self, selector: #selector(tick))
            made.isPaused = true
            made.add(to: .main, forMode: .common)
            link = made
        }
        guard let link else { return }
        run(quick: quick || isQuick && !link.isPaused)
        guard link.isPaused else { return }
        let now = CACurrentMediaTime()
        if last > 0 { engine.wait(now - last) }
        last = now
        link.isPaused = false
    }
    private func run(quick: Bool) {
        isQuick = quick
        let process = ProcessInfo.processInfo, isSpared = process.isLowPowerModeEnabled || process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        let rate = !quick ? CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30) : isSpared ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) : CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        if rate != rated { rated = rate; link?.preferredFrameRateRange = rate }
    }
    @objc private func tick(_ link: CADisplayLink) {
        guard isSeen else { link.isPaused = true; return }
        if let set = later { later = nil; set() }
        let dt = min(max(link.targetTimestamp - last, 0), 0.05)
        last = link.targetTimestamp
        frame(dt)
        if !isGone {
            let isGliding = isGliding || areWordsMoving
            if isGliding || engine.isActing { run(quick: isGliding || last < quickUntil); return }
            if last > quickUntil, warm() { return }
        }
        link.isPaused = true
        guard !isGone else { return }
        let next = min(engine.nextMove, noticeUntil > 0 ? max(0.01, noticeUntil - CACurrentMediaTime()) : .infinity)
        alarm = Timer.scheduledTimer(withTimeInterval: next, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.wake(quick: false) } }
        alarm?.tolerance = min(0.5, next * 0.1)
    }
    private var areWordsMoving: Bool {
        pace.waits || !fills.isEmpty || !calmA.isThere || !emptyA.isThere || !tagA.isThere || !noteA.isThere || !ghosts.isEmpty || names.values.contains { !$0.fade.isThere } || ticks.values.contains { !$0.fade.isThere }
    }

    private func frame(_ dt: Double) {
        guard bounds.width > 0, input != nil else { return }
        let from = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        engine.step(dt)
        isGliding = engine.isGliding
        let moves = dt == 0 || isFull || isGliding || wasGliding || areWordsMoving
        if moves { glide(dt) }
        let isDrawn = draw()
        if moves || isDrawn, !isGone {
            pace.begin(isFree: isAllNew)
            place()
            isAllNew = false; isFull = false; wasGliding = isGliding
        }
        if moves { camera() }
        CATransaction.commit()
        onFrame?(CACurrentMediaTime() - from, isDrawn)
    }

    private func draw() -> Bool {
        guard let renderer, let metal else {
            if !isAsked { isAsked = true; StreetRenderer.prepare { [weak self] r in self?.start(r) } }
            return false
        }
        guard !isGone, isSeen else { return false }
        let a = engine.streetKey, b = engine.moversKey, isNew = a != streetKey || !renderer.hasKept
        guard isNew || b != moversKey else { return false }
        if isNew { engine.drawStreet(into: &street, scale: metal.contentsScale) }
        engine.drawMovers(into: &movers, scale: metal.contentsScale)
        if renderer.draw(street: isNew ? street : nil, movers: movers, in: metal, gauge: onFrame == nil ? nil : gauge) { streetKey = a; moversKey = b }
        return isNew
    }
    private func start(_ r: StreetRenderer?) {
        guard let r else { return }
        renderer = r
        let made = r.makeLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        back.root.addSublayer(made)
        metal = made
        streetKey = nil
        // With the shaders already made by another page this runs inside `layout`, and a layout asked for there never comes.
        fit()
        CATransaction.commit()
        wake()
    }
    /// The way to another page: closer to what stands for it, and out of sight.
    private func camera() {
        let cam = Motion.reduce ? 0 : engine.cam.x, a = 1 - (Motion.reduce ? engine.cam.x : ease(0.35, 0.95, cam))
        if abs(stage.alphaValue - a) > 0.002 || a == 0 || a == 1, stage.alphaValue != a { stage.alphaValue = a }
        if stage.isHidden != (a == 0) { stage.isHidden = a == 0 }
        guard let layer = stage.layer else { return }
        guard cam > 0.0005 else { if !CATransform3DIsIdentity(layer.sublayerTransform) { layer.sublayerTransform = CATransform3DIdentity }; return }
        let z = 1 + cam * 1.1, e = eye, ey = layer.contentsAreFlipped() ? e.y : bounds.height - e.y
        let x = e.x - layer.anchorPoint.x * bounds.width, y = ey - layer.anchorPoint.y * bounds.height
        var m = CATransform3DMakeTranslation(x, y, 0)
        m = CATransform3DScale(m, z, z, 1)
        layer.sublayerTransform = CATransform3DTranslate(m, -x, -y, 0)
    }
    /// The page the way goes to; on the way back, the one it came from.
    private var toward = DashPane.agents
    private var eye: CGPoint {
        let W = engine.width, c = engine.counterY - 20
        return switch toward {
        case .agents, .today: CGPoint(x: sm.left + 200, y: engine.floorY - 20)
        case .pullRequests: CGPoint(x: W - sm.right * 0.6, y: c)
        case .linear: CGPoint(x: W - sm.right * 0.4, y: c)
        case .builds: CGPoint(x: engine.lightX, y: (engine.topY + engine.nowY) / 2)
        case .production, .health: CGPoint(x: engine.lightX, y: sm.lamp)
        case .usage: CGPoint(x: W / 2, y: sm.top)
        case .tasks: engine.reels.first.flatMap { box(of: $0) }.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: engine.strayX, y: engine.floorY - 8)
        case .code: CGPoint(x: sm.left + 330, y: engine.topY + 40)
        case .machine: CGPoint(x: W / 2, y: engine.floorY + 30)
        }
    }

    // MARK: Words

    /// A picture has everything at its place at once.
    private var isInstant: Bool { input?.isPicture ?? false }
    private func glide(_ dt: Double) {
        let isFree = engine.queue.isEmpty && (input?.snapshot.hasLanes ?? false)
        calmA.go(isFree && engine.scene.reviews != .never ? 1 : 0)
        emptyA.go((input?.snapshot.hasLanes ?? false) && engine.scene.houses.isEmpty || engine.find.isEmpty == false && engine.found == 0 ? 1 : 0)
        func run(_ s: inout Spring) { if isInstant { s.jump(s.t) } else { s.glide(dt, 0.004) } }
        run(&calmA); run(&emptyA); run(&tagA); run(&noteA)
        for w in names.values { run(&w.fade) }
        for w in ticks.values { run(&w.fade) }
        for i in ghosts.indices { run(&ghosts[i].a) }
        ghosts.removeAll { g in if g.a.x < 0.01 { retire(g.word); return true }; return false }
    }
    /// A piece of words to use again: that costs less than a new one.
    private func word() -> StreetWord { if let w = spare.popLast() { return w }; let w = StreetWord(); add(w); return w }
    private func retire(_ w: StreetWord) { w.isBlank = true; w.piece.put(0, 0, 0); if spare.count < 24 { spare.append(w) } else { w.piece.removeFromSuperview() } }
    /// While nothing moves, some pieces are made ahead, one in each frame, so that the first house opens as fast as the next.
    private var warmed = 0
    private func warm() -> Bool {
        guard warmed < 16, isSeen, labelHouse == nil, input?.isPicture == false else { return false }
        warmed += 1
        let s = sm, wide = s.isBig ? 300.0 : 230
        switch warmed {
        case 1: who.show("warm", ink) { StreetWhoBox(name: "A name", state: ["At work"], tone: nil, ink: ink, isBig: s.isBig, width: wide, lane: nil, now: 0, chat: {}) }; who.isBlank = true
        case 2: filed.show("warm", ink) { StreetFiles(files: .known([]), folder: nil, name: "A name", ink: ink, isBig: s.isBig, width: wide, most: 3) }; filed.isBlank = true
        default:
            guard spare.count < 14 else { warmed = 16; return false }
            let w = StreetWord()
            add(w)
            w.show("warm", ink) { StreetLabel(text: "Some words of a step", length: "2 min", tone: ink.label, quiet: ink.length, isHead: warmed < 6, isBig: s.isBig, width: wide) }
            retire(w)
        }
        return true
    }
    private func add(_ w: StreetWord) { words.addSubview(w.piece, positioned: .below, relativeTo: hover.piece) }

    private func place() {
        guard let input else { return }
        placeTime(input)
        placeNames()
        placeHouse(input)
        placeCards()
        placeQuay()
        placeNotice(input)
        placeTag()
    }

    private func placeTime(_ input: Input) {
        let e = engine, s = sm, x = s.left - 80, big = s.isBig
        let minutes = exp(e.span.t), each = minutes <= 75 ? 15.0 : minutes <= 300 ? 60 : 120
        let far = exp(max(e.span.x, e.span.t)), first = ((e.now - far) / each).rounded(.up) * each
        var want = Set<Int>(), m = first
        while m < e.now - 0.22 * each { want.insert(Int(m)); m += each }
        for m in want where ticks[m] == nil {
            let w = word()
            w.fade = Spring(pace.isFree || isInstant ? 1 : 0, 0.3, 1)
            ticks[m] = w
        }
        func near(_ y: Double) -> Double { e.timeA.x * (1 - ease(14, 26, abs((e.pointer?.y ?? -99) - y))) }
        // The latest first: those are the ones that stay when the time gets shorter.
        for (m, w) in ticks.sorted(by: { $0.key > $1.key }) {
            let y = e.y(Double(m)), isWanted = want.contains(m)
            if !isWanted, w.fade.x < 0.01 { retire(w); ticks[m] = nil; continue }
            let isMade = w.show([AnyHashable(m), AnyHashable(big)], ink, pace: pace) { StreetMark(text: TodayWords.clock(StreetScene.time(Double(m))), tone: ink.axis, isStrong: false, isBig: big) }
            w.fade.go(isWanted && isMade ? 1 : 0)
            if isInstant { w.fade.jump(w.fade.t) }
            w.piece.put(x, y - 7, w.fade.x * ease(e.topY - 22, e.topY - 8, y) * (1 - near(y)) * (1 - ease(e.nowY - 20, e.nowY - 10, y)), rest: input.isPicture ? nil : 0)
        }
        nowWord.show(big, ink) { StreetMark(text: "Now", tone: ink.strong, isStrong: true, isBig: big) }
        nowWord.piece.put(x, e.nowY - 7, 1 - near(e.nowY), rest: input.isPicture ? nil : 0)
        if e.timeA.x > 0.01, let p = e.pointer {
            let at = e.minute(atY: p.y).rounded()
            atWord.show([AnyHashable(at), AnyHashable(big)], ink) { StreetMark(text: TodayWords.clock(StreetScene.time(at)), tone: ink.at, isStrong: true, isBig: big) }
            atWord.piece.put(x, p.y - 7, e.timeA.x, rest: input.isPicture ? nil : 0)
            let wide = e.lightX - s.left + 44
            atLine.color = NSColor(ink.at).withAlphaComponent(0.20)
            if atLine.isHidden { atLine.isHidden = false }
            let f = CGRect(x: s.left - 6, y: p.y.rounded() - 1, width: wide, height: 2)
            if atLine.frame.size != f.size { atLine.frame = f; atLine.lines = [(CGPoint(x: 0, y: 1), CGPoint(x: wide, y: 1))] } else if atLine.frame != f { atLine.setFrameOrigin(f.origin) }
            atLine.alphaValue = e.timeA.x
        } else {
            atWord.piece.put(x, 0, 0)
            if !atLine.isHidden { atLine.isHidden = true }
        }
        let span = input.query.isEmpty ? input.span : .day
        range.show(span, ink) { StreetRange(chosen: span, ink: ink) { [weak self] s in self?.pick(s) } }
        range.piece.put(s.isBig ? 18 : 12, s.line, 1)
        placeRuns(input)
        if emptyA.x > 0.01 {
            let text = !e.find.isEmpty ? "Nothing matches \u{201C}\(e.find)\u{201D}" : input.snapshot.automatic > 0 ? "None of your chats worked " + (input.span == .day ? "today" : input.span == .hour ? "in the last hour" : "in the last 4 hours")
                : input.span == .day ? "No agent worked today" : "No agent worked in the last \(input.span == .hour ? "hour" : "4 hours")"
            empty.show([text, "\(big)"], ink) { Text(text).font(StudioFont.system(big ? 15 : 13.5, 500)).foregroundStyle(ink.length).lineLimit(1).truncationMode(.middle).frame(maxWidth: 460).fixedSize() }
        }
        empty.piece.put((s.left + (e.width - s.right - s.left) / 2 - empty.size.width / 2).rounded(), (e.nowY - 40).rounded(), emptyA.x)
    }

    /// What ran today without you, one quiet entry beside the time shown: no house, no mark. It opens them in Agents.
    private func placeRuns(_ input: Input) {
        let s = sm, n = input.snapshot.automatic
        if n > 0 {
            runs.show([AnyHashable(n)], ink) { StreetRuns(count: n, ink: ink) { [weak self] in self?.actions.automatic() } }
        }
        // Over the first house's wall, or right after longer words for the time.
        runs.piece.put(max(s.left, (s.isBig ? 18 : 12) + range.size.width + 8), (s.line + (range.size.height - runs.size.height) / 2).rounded(), n > 0 ? 1 : 0)
    }

    private func placeNames() {
        let e = engine, s = sm
        for (id, w) in names where e.house(id) == nil { retire(w); names[id] = nil; lineCount[id] = nil }
        for h in e.houses {
            let w = names[h.id] ?? { let w = word(); w.fade = Spring(pace.isFree || isInstant ? 1 : 0, 0.2, 1); names[h.id] = w; return w }()
            let wide = max(40, h.w.t + s.gap - 4), isNeed = h.data.mood == .waiting || h.data.mood == .failed, isPast = h.data.mood == .done || h.data.mood == .idle
            let size = s.isBig ? 12.5 : 11.5, weight = isNeed || ink.isDay ? 600.0 : 500, name = StreetText.cut(h.data.name, size, weight, in: wide - 1), lines = StreetText.lines(name, size, weight, in: wide), most = s.isBig ? 3 : 2
            if h.sel.t < 1 || h.sel.x < 0.3 {
                let isMade = w.show([AnyHashable(h.data.name), AnyHashable(h.data.mood), AnyHashable(wide.rounded()), AnyHashable(e.focus == h.id), AnyHashable(e.hoverName == h.id)], ink, pace: pace) {
                    StreetName(text: name, tone: h.data.mood == .waiting ? ink.need : h.data.mood == .failed ? ink.bad : isPast && e.hoverName != h.id ? ink.rest : ink.name, isBig: s.isBig, isNeed: isNeed, width: wide, most: most, isFocused: e.focus == h.id, ring: ink.ring)
                }
                // It moves up or down with the number of its lines: then it comes in anew.
                if isMade {
                    let n = min(lines, most)
                    if let old = lineCount[h.id], old != n { w.fade.jump(e.isStill ? 1 : 0) }
                    lineCount[h.id] = n
                    w.fade.go(1)
                }
            }
            let a = h.op * w.fade.x * (1 - ease(0, 0.35, h.sel.x)) * ease(50, 57, h.W + s.gap) * blend(1, h.dim.x, 0.6), half = w.size.width / 2
            w.piece.put((h.x.t - e.row.t - half).rounded(), e.floorY + 7, a, shift: h.X - (h.x.t - e.row.t), rest: e.height - e.foot.t + 7)
        }
        let hidden = e.hidden, y = e.height - e.foot.t - 40
        before.show(hidden.before, ink) { Button("\u{2039} \(hidden.before) more") { [weak self] in self?.turn(-1) }.buttonStyle(.street(.slate, isBig: s.isBig, isSmall: true, isDay: ink.isDay)) }
        after.show(hidden.after, ink) { Button("\(hidden.after) more \u{203A}") { [weak self] in self?.turn(1) }.buttonStyle(.street(.slate, isBig: s.isBig, isSmall: true, isDay: ink.isDay)) }
        before.piece.put(s.left - 12 - before.size.width, y, hidden.before > 0 ? 1 : 0)
        after.piece.put(e.width - s.right + 2, y, hidden.after > 0 ? 1 : 0)
    }

    /// The opened house: every request and step beside its window, and its name with the way to the chat.
    private func placeHouse(_ input: Input) {
        let e = engine, s = sm
        guard let h = e.house(e.selected) else {
            if labelHouse != nil { bury() }
            if !leads.isHidden { leads.isHidden = true }
            return
        }
        if labelHouse != h.id { bury(); labelHouse = h.id }
        defer { while !fills.isEmpty, pace.may() { fills.removeFirst()() } }
        let span = input.query.isEmpty ? input.span : .day, x = h.gl + h.gw + (s.isBig ? 22 : 16), wide = h.w.t - 30 - min(s.gw, h.w.t - 18) - (s.isBig ? 22 : 16)
        let key = AnyHashable([AnyHashable(h.id), AnyHashable(span), AnyHashable(Int(e.now)), AnyHashable(s.isBig), AnyHashable(wide.rounded()), AnyHashable(h.data.requests.map { "\($0.id) \($0.words) \($0.steps.count)" })])
        if key != labelKey { labelKey = key; say(h, span: span, wide: wide, input) }
        let a = ease(0.72, 1, h.sel.x), gap = s.isBig ? 18.0 : 15, half = s.isBig ? 8.5 : 7.5
        // Each one at its window; where they would touch, they are pushed apart, and never below Now.
        var ys = labels.map { $0.isHead ? e.y(max($0.minute(), e.low)) - 2 : e.y($0.minute()) - half }
        let want = ys
        for i in ys.indices.dropFirst() { ys[i] = max(ys[i], ys[i - 1] + gap) }
        var least = e.nowY - gap + 2
        for i in ys.indices.reversed() { ys[i] = min(ys[i], least); least = ys[i] - gap }
        var lines: [(CGPoint, CGPoint)] = []
        let from = h.gl + h.gw + 5, room = x - 5 - from
        for (i, l) in labels.enumerated() {
            let y = ys[i], over = ease(e.topY - 24, e.topY - 6, y)
            l.word.piece.put(x, y, l.word.isBlank ? 0 : a * over, rest: input.isPicture ? nil : 0)
            if !l.isHead, over > 0.5 { lines.append((CGPoint(x: 0, y: want[i] + half), CGPoint(x: room, y: y + half))) }
        }
        if a > 0.01, room > 2 {
            let box = CGRect(x: from, y: 0, width: room, height: e.nowY + 4)
            if leads.frame != box { leads.frame = box }
            leads.color = ink.isDay ? NSColor.black : NSColor.white
            leads.lines = lines
            leads.isHidden = false
            leads.alphaValue = a * 0.28
        } else if !leads.isHidden { leads.isHidden = true }
        who.piece.put((h.x.t - e.row.t - h.w.t / 2).rounded(), e.floorY + 9, a, shift: h.X - (h.x.t - e.row.t), rest: e.height - e.foot.t + 9)
        // On the ground floor, beside the agent: the files its chat changed.
        let top = s.isBig ? 7.0 : 4, most = Int((s.gf - top) / (s.isBig ? 17 : 15))
        filed.show([AnyHashable(h.id), AnyHashable(StreetFiles.key(input.files)), AnyHashable(s.isBig), AnyHashable(wide.rounded())], ink, pace: pace) {
            StreetFiles(files: input.files, folder: model.session(h.id)?.cwd, name: h.data.name, ink: ink, isBig: s.isBig, width: wide, most: most)
        }
        filed.piece.put(x, e.nowY + top, input.files == .unknown ? 0 : a * ease(0.93, 1, h.sel.x), rest: input.isPicture ? nil : 0)
    }
    private func say(_ h: StreetHouse, span: TodaySpan, wide: Double, _ input: Input) {
        // The same house says something else: its words are kept, and only what changed is written again.
        var old = labels.map(\.word)
        labels = []; fills = []
        defer { old.forEach(retire) }
        let e = engine, s = sm, low = e.now - exp(e.span.t), lane = input.snapshot.lanes.first { $0.id == h.id }
        func length(_ a: Double, _ b: Double) -> String { b - a < 1 ? "< 1 min" : TodayWords.length((b - a) * 60) }
        func label(_ text: String, _ long: String, _ tone: Color, isHead: Bool, _ minute: @escaping () -> Double) {
            let w = old.isEmpty ? word() : old.removeFirst(), ink = ink, isBig = s.isBig
            fills.append { [pace] in w.show([AnyHashable(text), AnyHashable(long), AnyHashable(tone), AnyHashable(isHead), AnyHashable(isBig), AnyHashable(wide.rounded())], ink, pace: pace) { StreetLabel(text: text, length: long, tone: tone, quiet: ink.length, isHead: isHead, isBig: isBig, width: wide) } }
            labels.append(Label(word: w, isHead: isHead, minute: minute))
        }
        let requests = h.data.requests.filter { ($0.to ?? e.now) > low + 1 }
        // As many steps as there is room for: the long ones, in their order.
        let most = max(0, Int((e.height - e.foot.t - s.gf - e.topY) / (s.isBig ? 18 : 15)) - requests.count)
        var steps = span == .hour ? requests.flatMap { r in r.steps.count > 1 ? r.steps.filter { ($0.to ?? e.now) > low + 1 }.map(\.id) : [] } : []
        if steps.count > most {
            let all = requests.flatMap(\.steps)
            steps = Array(steps.sorted { a, b in
                func long(_ id: String) -> Double { all.first { $0.id == id }.map { $0.to == nil ? .infinity : $0.to! - $0.from } ?? 0 }
                return long(a) > long(b)
            }.prefix(most))
        }
        for r in requests {
            let times = span == .hour ? length(r.from, r.to ?? e.now) : TodayWords.span(StreetScene.time(r.from), r.to.map(StreetScene.time)) + ", " + length(r.from, r.to ?? e.now)
            label(r.words, times, r.isBad ? ink.bad : ink.strong, isHead: true) { r.from }
            for step in r.steps where steps.contains(step.id) {
                label(step.words, length(step.from, step.to ?? e.now), step.waits ? ink.need : step.isRed ? ink.bad : ink.label, isHead: false) { [weak e] in
                    guard let e else { return 0 }
                    return ((step.to ?? e.now) + max(step.from, e.low)) / 2
                }
            }
        }
        // Every step with its time is one click away when not all of them fit beside the windows.
        let hasMore = requests.reduce(0) { $0 + $1.stepCount } > steps.count, state = lane.map { $0.state(now: input.now) }?.first ?? "", isOpen = lane?.isOpen ?? false
        let extra = lane?.isComplete == false ? "Earlier work not recorded" : nil, whole = lane.flatMap { wholeChat($0) }, started = lane.flatMap { $0.runs > 0 ? AutomaticRuns.words($0.runs) : nil }
        let width = h.w.t, stands = ([[state, whole, started, extra], [state, whole, started], [state, started, extra], [state, started], [state, extra]] as [[String?]]).map { $0.compactMap { $0 }.joined(separator: ". ") }
        fills.insert({ [who, pace, ink = self.ink, weak self] in who.show([AnyHashable(h.id), AnyHashable(stands), AnyHashable(width.rounded()), AnyHashable(hasMore), AnyHashable(isOpen), AnyHashable(s.isBig), AnyHashable(h.data.name)], ink, pace: pace) {
            StreetWhoBox(name: h.data.name, state: stands, tone: h.data.mood == .waiting ? ink.need : h.data.mood == .failed ? ink.bad : nil, ink: ink, isBig: s.isBig, width: width, lane: hasMore ? lane : nil, now: input.now,
                         chat: isOpen ? { self?.chat(h.id) } : nil)
        } }, at: 0)
    }
    /// How long the whole chat took: said where more than its last hour is shown.
    private func wholeChat(_ lane: TodayLane) -> String? {
        guard let input, input.span != .hour else { return nil }
        return "Whole chat \(lane.length(request: false, now: input.now))"
    }
    /// The words of the house that closes stay a moment and fade where they are.
    private func bury() {
        for l in labels where l.word.piece.alphaValue > 0.05 && !l.word.piece.isHidden && !engine.isStill { var a = Spring(l.word.piece.alphaValue, 0.14, 1); a.go(0); ghosts.append((l.word, a)) }
        for l in labels where !ghosts.contains(where: { $0.word === l.word }) { retire(l.word) }
        labels = []; fills = []; labelKey = nil; labelHouse = nil
        who.piece.put(0, 0, 0)
        filed.piece.put(0, 0, 0)
    }

    private func placeCards() {
        let e = engine, s = sm, off = 91 * s.fu / 4.6, wide = s.pw - off, open = ease(0.80, 0.98, (e.foot.x - s.rest) / (s.need - s.rest)), all = e.queue + e.leaving
        for (id, c) in cards where !all.contains(where: { $0.data.id == id }) && !(input?.snapshot.needs.contains { $0.id == id } ?? false) { c.words.piece.removeFromSuperview(); c.buttons.piece.removeFromSuperview(); cards[id] = nil }
        for i in all {
            guard let c = cards[i.data.id], let px = i.px else { continue }
            guard i.al.x > 0.01 || i.al.t > 0 else { c.words.piece.put(0, 0, 0); c.buttons.piece.put(0, 0, 0); continue }
            if c.words.piece.superview == nil { add(c.words); add(c.buttons) }
            let id = i.data.id, card = c.card
            if !i.isOut, c.state.isFirst != (i.place == 0) { c.state.isFirst = i.place == 0 }
            if c.state.isOver != (e.over == id) { c.state.isOver = e.over == id }
            let behind = i.place == 1 ? max(0, e.queue.count - 2) : 0
            c.words.show([AnyHashable(card.key), AnyHashable(s.isBig), AnyHashable(behind)], ink) { StreetCardWords(card: card, ink: ink, isBig: s.isBig, width: wide, behind: behind, state: c.state, turn: { [weak self] in self?.engine.turnQueue(); self?.wake() }, submit: { [weak self] in self?.submit($0, id) }) }
            c.buttons.show([AnyHashable(card.key), AnyHashable(s.isBig)], ink) { StreetCardButtons(card: card, ink: ink, isBig: s.isBig, width: wide, state: c.state, act: { [weak self] in self?.act($0, id) }, submit: { [weak self] in self?.submit($0, id) }) }
            let a = ease(0.25, 1, i.al.x) * (i.isOut ? 1 : open), x = px.t + off, dy = (1 - i.al.x) * 8, y = e.counterY - 14 - s.card
            c.words.piece.put(x, y + dy, a, shift: px.x - px.t, rest: y)
            let by = e.counterY + (s.counter - s.button) / 2
            c.buttons.piece.put(x, by + dy, a, shift: px.x - px.t, rest: by)
        }
        let x = s.place[0] + 92 * s.fu / 4.6
        calm.show(s.isBig, ink) { Text("Nothing needs you").font(StudioFont.system(s.isBig ? 17 : 15.5, 550)).foregroundStyle(ink.calm).lineLimit(1).fixedSize() }
        calm.piece.put(x, (e.counterY - 3 - 7.4 * s.fu - 6).rounded(), min(calmA.x, e.calm.x) * ease(0.6, 1, e.host.who.sp.there.x))
    }

    private func placeQuay() {
        let e = engine
        for (id, w) in parcels where !e.parcels.contains(where: { $0.data.id == id }) { w.piece.removeFromSuperview(); parcels[id] = nil }
        placeCounts()
        guard e.shelf.isNamed else { for w in parcels.values { w.piece.put(0, 0, 0) }; return }
        for p in e.parcels {
            guard let x = p.x else { continue }
            let w = parcels[p.data.id] ?? { let w = StreetWord(); add(w); parcels[p.data.id] = w; return w }()
            w.show([p.data.name], ink) {
                Text(p.data.name).font(StudioFont.system(12, 500)).foregroundStyle(ink.parcel).multilineTextAlignment(.center).lineLimit(2).truncationMode(.tail)
                    .frame(width: min(92, StreetText.balance(p.data.name, 12, 500, in: 92).width + 1)).fixedSize(horizontal: false, vertical: true)
            }
            w.piece.put((x.t - w.size.width / 2).rounded(), e.counterY + 19, p.al.x * p.dim * min(p.data.isLetter ? e.nIssues.x : e.nReviews.x, 1), shift: x.x - x.t)
        }
    }
    /// How many there are: under the pile, or one line for each kind where the things have no names.
    private func placeCounts() {
        let e = engine, shelf = e.shelf
        for l in e.lines where l.count > 0 {
            let w = counts[l.kind] ?? { let w = StreetWord(); add(w); counts[l.kind] = w; return w }(), text = l.kind.words(l.count)
            let isLit = !shelf.isNamed && (e.hoverLine == l.kind || l.kind == .others && e.hoverPile || e.parcels.contains { $0.data.id == e.hoverParcel && $0.data.isLetter == (l.kind == .issue) && l.kind != .others })
            w.show([AnyHashable(text), AnyHashable(isLit), AnyHashable(shelf.isNamed)], ink) {
                let wide = CGFloat(min(62, StreetText.balance(text, 12, 500, in: 62).width + 1))
                return Text(text).font(StudioFont.system(12, 500)).foregroundStyle(isLit ? ink.strong : ink.parcel).multilineTextAlignment(.center).lineLimit(shelf.isNamed ? 2 : 1)
                    .frame(width: shelf.isNamed ? wide : nil).fixedSize(horizontal: !shelf.isNamed, vertical: true)
            }
            let x = shelf.isNamed ? e.pilePlace - w.size.width / 2 : e.pilePlace + shelf.reach - w.size.width, y = e.counterY + shelf.top
            w.piece.put(x.rounded(), y + l.row.x * shelf.pitch, l.al.x * l.dim * min(l.kind == .issue ? e.nIssues.x : e.nReviews.x, 1), rest: y + l.row.t * shelf.pitch)
        }
    }
    /// A line stands for all of its kind, and for the thing itself when there is only one.
    private func meant(by kind: StreetShelf.Kind) -> Target {
        guard kind != .others else { return .pile }
        let all = engine.parcels.filter { !$0.isOut && $0.data.isLetter == (kind == .issue) }
        return all.count == 1 && !all[0].data.isRest ? .parcel(all[0].data.id) : .line(kind)
    }

    // MARK: Notice

    private func placeNotice(_ input: Input) {
        let s = sm, next = StreetNotice.make(input.snapshot, again: input.again, offer: input.query.isEmpty && offer?.shows(connectedBefore: input.linearBefore) == true)
        if next != notice, next != nil { notice = next }
        noteA.go(next == nil ? 0 : 1)
        if isInstant { noteA.jump(noteA.t) }
        guard noteA.x > 0.01, let notice else { note.piece.put(0, 0, 0); return }
        let from = max(s.isBig ? 216.0 : 208, runs.piece.isLive ? runs.piece.seen.maxX + 16 : 0).rounded(.up)
        note.show([AnyHashable(notice), AnyHashable(s.isBig), AnyHashable(from)], ink) { StreetNoticeView(notice: notice, ink: ink, isBig: s.isBig, width: engine.width - from - s.right, act: { [weak self] a in self?.notice(a) }) }
        note.piece.put(from, s.line - 2, noteA.x)
    }
    private func notice(_ a: StreetNotice.Act) {
        switch a {
        case .again: actions.reload()
        case .later: offer?.notNow()
        case .reconnect: offer?.reconnect()
        }
    }

    // MARK: What the pointer is on

    private func placeTag() {
        let e = engine
        let made = e.over == nil && e.isOnPage && e.stale == 0 ? tagText() : nil
        if let made {
            hover.show([AnyHashable(made.title), AnyHashable(made.lines)], ink) { DashTag(title: made.title, line: made.lines.first ?? "", more: Array(made.lines.dropFirst()), tone: made.isNeed ? .waiting : made.isBad ? .failed : nil, most: 2, widest: 268, isPale: ink.isDay) }
            let size = hover.size
            var x = made.at.x, y = made.at.y
            if made.isFree { if x + 16 + size.width > e.width - 8 { x -= 14 + size.width } else { x += 16 }; y -= 52 } else { x -= size.width / 2; y -= size.height - 40 }
            tagPlace = CGPoint(x: min(max(8, x), e.width - 8 - size.width).rounded(), y: min(max(58, y), e.height - 12 - size.height).rounded())
        }
        tagA.go(made == nil ? 0 : 1)
        if isInstant { tagA.jump(tagA.t) }
        hover.piece.put(tagPlace.x, tagPlace.y, tagA.x)
    }
    struct Tag { var title: String, lines: [String], isNeed = false, isBad = false, at: CGPoint, isFree = false }
    private func times(_ a: Double, _ b: Double?) -> String {
        let from = StreetScene.time(a)
        guard let b else { return "Since \(TodayWords.clock(from)), \(TodayWords.length((engine.now - a) * 60))" }
        return "\(TodayWords.span(from, StreetScene.time(b))), \(b - a < 1 ? "under 1 min" : TodayWords.length((b - a) * 60))"
    }
    private func houseTag(_ id: String, at: CGPoint, isFree: Bool = false) -> Tag? {
            let e = engine
            guard let input, let h = e.house(id), let lane = input.snapshot.lanes.first(where: { $0.id == id }) else { return nil }
            var lines = [lane.state(now: input.now).first ?? ""]
            if let r = lane.requests.last { lines.append(r.end == nil ? "\(r.title), \(TodayWords.length(input.now - r.start))" : r.title) }
            if let whole = wholeChat(lane) { lines.append(whole) }
            if lane.runs > 0 { lines.append(AutomaticRuns.words(lane.runs)) }
            if let place = lane.repository { lines.append(place) }
            if !lane.isComplete { lines.append("Earlier work not recorded") }
            return Tag(title: h.data.name, lines: lines, isNeed: h.data.mood == .waiting, isBad: h.data.mood == .failed, at: at, isFree: isFree)
    }
    /// What is said about a thing of the street: at the pointer, and to VoiceOver.
    func tag(_ t: Target) -> Tag? {
        guard let input else { return nil }
        let e = engine, s = sm
        switch t {
        case .house(let id): return e.house(id).flatMap { houseTag(id, at: CGPoint(x: $0.X, y: e.nowY - 40)) }
        case .parcel(let id):
            guard let p = e.parcels.first(where: { $0.data.id == id }), let x = p.x?.x else { return nil }
            let at = CGPoint(x: x, y: e.counterY - (s.isBig ? 56 : 50) - 8)
            if p.data.isRest { return Tag(title: p.data.name, lines: ["Press to see all of them"], at: at) }
            if p.data.isLetter {
                let row = input.snapshot.oldIssues.first { $0.id == id }
                return Tag(title: p.data.name, lines: [row?.since.map { "No change for \(TodayWords.length(input.now - $0))" }, "Press to open the issue"].compactMap { $0 }, at: at)
            }
            return Tag(title: p.data.name, lines: [input.snapshot.toReview.first { $0.id == id }?.detail, "Press to review"].compactMap { $0 }, at: at)
        case .line(let kind):
            let all = e.parcels.filter { !$0.isOut && $0.data.isLetter == (kind == .issue) }.compactMap { $0.x?.x }, rows = kind == .issue ? input.snapshot.oldIssues : input.snapshot.toReview
            guard let first = all.first, let last = all.last else { return nil }
            var lines = rows.prefix(2).map(\.title)
            if rows.count > 2 { lines.append("and \(rows.count - 2) more") }
            lines.append("Press to see all of them")
            return Tag(title: kind.words(rows.count), lines: lines, at: CGPoint(x: (first + last) / 2, y: e.counterY - (s.isBig ? 56 : 50) - 8))
        case .pile:
            if case .failed(_, let last) = input.snapshot.reviews { return Tag(title: "Could not load pull requests", lines: [last.map { "Last read at \(TodayWords.clock($0))" }].compactMap { $0 }, at: CGPoint(x: e.pilePlace, y: e.counterY - 52)) }
            let n = input.snapshot.waitingOnOthers
            return Tag(title: n.map { $0 == 0 ? "Nothing waits on others" : "\($0) wait\($0 == 1 ? "s" : "") on others" } ?? "Not known", lines: ["Nothing for you to do yet"], at: CGPoint(x: e.pilePlace, y: e.counterY - 52))
        case .reel(let id):
            guard let r = e.reels.first(where: { $0.data.id == id }) else { return nil }
            if r.data.isStray {
                let own = Set(e.reels.map(\.data.id)), some = input.snapshot.tasks.filter { !own.contains($0.id) }, bad = input.snapshot.stopped, at = CGPoint(x: e.strayX, y: e.floorY - 38)
                if some.isEmpty, bad.count == 1 { return Tag(title: bad[0].name, lines: ["Stopped with an error", bad[0].chat], isBad: true, at: at) }
                if some.count == 1, bad.isEmpty { return Tag(title: some[0].name, lines: ["Started by \(some[0].chat)", TodayWords.length(input.now - some[0].start)], at: at) }
                return Tag(title: some.isEmpty ? "Background tasks" : "\(some.count) more background task\(some.count == 1 ? "" : "s")", lines: [bad.isEmpty ? nil : "\(bad.count) stopped with an error", "Press to see all of them"].compactMap { $0 }, isBad: !bad.isEmpty, at: at)
            }
            guard let t = input.snapshot.tasks.first(where: { $0.id == id }), let h = e.house(r.data.house) else { return nil }
            return Tag(title: t.name, lines: [(t.ports.isEmpty ? "" : "port \(t.ports.map(String.init).joined(separator: ", ")), ") + TodayWords.length(input.now - t.start)], at: CGPoint(x: h.gl + h.gw + 8, y: e.floorY - 38))
        case .light:
            let p = input.snapshot.production, line = p.line, at = CGPoint(x: e.lightX, y: s.lamp + 74)
            var known = p
            known.source = .fresh
            let isBad = known.line.tone == .failed
            switch p.source {
            case .old(let time): return Tag(title: known.line.text, lines: ["Last read at \(TodayWords.clock(time))"], isBad: isBad, at: at)
            case .failed(_, let last):
                let when = last.map { "Last read at \(TodayWords.clock($0))" }
                return isBad && last != nil ? Tag(title: known.line.text, lines: ["Could not load production", when].compactMap { $0 }, isBad: true, at: at) : Tag(title: "Could not load production", lines: [when].compactMap { $0 }, at: at)
            default: return Tag(title: line.text, lines: [], isBad: line.tone == .failed, at: at)
            }
        case .release(let id): return releaseTag(id, at: CGPoint(x: e.lightX, y: e.nowY))
        case .before, .after: return nil
        }
    }
    private func releaseTag(_ id: String, at: CGPoint) -> Tag? {
        guard let r = input?.snapshot.releases.first(where: { $0.id == id }) else { return nil }
        let word = r.end == nil ? r.tone == .waiting ? "Waits to go on" : "On its way" : r.tone == .failed ? "Did not go through" : "Out"
        return Tag(title: r.words, lines: [word, times(StreetScene.minute(r.start), r.end.map(StreetScene.minute))], isNeed: r.tone == .waiting && r.end == nil, isBad: r.tone == .failed, at: at, isFree: true)
    }
    private func tagText() -> Tag? {
        let e = engine
        switch target {
        case .house(let id) where e.spot == nil || e.hoverName == id: return tag(.house(id))
        case .house, .release, nil: break
        case let t?: return tag(t)
        }
        guard let p = e.pointer else { return nil }
        let at = CGPoint(x: p.x, y: p.y)
        switch e.spot {
        case .step(let h, let r, let id), .wait(let h, let r, let id):
            guard let request = e.house(h)?.data.requests.first(where: { $0.id == r }), let step = request.steps.first(where: { $0.id == id }) else { return nil }
            var lines = [times(step.from, step.to)]
            if step.count > 1 { lines.append("with \(step.count - 1) short step\(step.count == 2 ? "" : "s")") }
            if request.words != step.words { lines.append(request.words) }
            return Tag(title: step.words, lines: lines, isNeed: step.waits, isBad: step.isRed, at: at, isFree: true)
        case .request(let h, let r):
            guard let request = e.house(h)?.data.requests.first(where: { $0.id == r }) else { return nil }
            return Tag(title: request.words, lines: [request.isBad ? "Failed" : nil, times(request.from, request.to), request.stepCount > 1 ? "\(request.stepCount) steps" : nil].compactMap { $0 }, isBad: request.isBad, at: at, isFree: true)
        case .wall(let h), .ground(let h): return houseTag(h, at: at, isFree: true)
        case .release(let id): return releaseTag(id, at: at)
        case .light, nil: return nil
        }
    }

    /// Where a reel stands, if it can be seen.
    func box(of r: StreetReel) -> CGRect? {
        let e = engine
        if r.data.isStray { return CGRect(x: e.strayX - 12, y: e.floorY - 20, width: 24, height: 26) }
        guard let h = e.house(r.data.house), h.op > 0.5, h.sel.t == 0 else { return nil }
        return CGRect(x: h.gl + h.gw - 3, y: e.floorY - 20, width: 24, height: 26)
    }
    private func find(_ p: CGPoint) -> Target? {
        let e = engine, s = sm
        guard e.isOnPage, p.y >= 74 else { return nil }
        for h in e.houses { if let w = names[h.id], w.piece.isLive, w.piece.seen.contains(p) { return .house(h.id) } }
        if p.y > e.counterY - (s.isBig ? 42 : 36), p.y < e.counterY + s.counter {
            for (kind, w) in counts where w.piece.isLive && w.piece.seen.insetBy(dx: -4, dy: 0).contains(p) { return meant(by: kind) }
        }
        // The things end where the lines under them begin.
        if p.y > e.counterY - (s.isBig ? 42 : 36), p.y < e.counterY + (e.shelf.isNamed ? 54 : e.shelf.top - 1) {
            for q in e.parcels where !q.isOut { if let x = q.x?.x, abs(p.x - x) < min(46, e.shelf.step / 2) { return .parcel(q.data.id) } }
            if abs(p.x - e.pilePlace) < min(24, e.shelf.pile), p.y < e.counterY + 28, e.scene.reviews != .never, e.scene.reviews != .off { return .pile }
        }
        for r in e.reels { if let box = box(of: r), box.contains(p) { return .reel(r.data.id) } }
        switch e.hit(SIMD2(p.x, p.y)) {
        case .light: return .light
        case .release(let id): return .release(id)
        case let spot?: return spot.house.map { .house($0) }
        case nil: return nil
        }
    }
    func aim(_ p: CGPoint?) {
        let e = engine
        e.over = p.flatMap { p in e.queue.prefix(2).first { i in cards[i.data.id].map { $0.words.piece.isLive && $0.words.piece.seen.union($0.buttons.piece.seen).contains(p) } ?? false }?.data.id }
        e.pointer = p.map { SIMD2($0.x, $0.y) }
        if e.stale > 0, p != nil { e.stale = 0 }
        let t = e.over == nil ? p.flatMap(find) : nil
        target = t
        e.hoverName = if case .house(let id) = t, let p, names[id]?.piece.seen.contains(p) ?? false { id } else { nil }
        e.hoverParcel = if case .parcel(let id) = t { id } else { nil }
        e.hoverLine = if case .line(let kind) = t { kind } else { nil }
        e.hoverReel = if case .reel(let id) = t { id } else { nil }
        e.hoverPile = t == .pile; e.hoverLight = t == .light
        settleOrder()
        wake()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    override func mouseMoved(with event: NSEvent) { guard input?.isAway == false else { return }; engine.focus = nil; let p = point(event); aim(p.y < 72 ? nil : p) }
    override func mouseExited(with event: NSEvent) { aim(nil) }
    override func scrollWheel(with event: NSEvent) {
        guard engine.overflow > 0 else { return super.scrollWheel(with: event) }
        let dx = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        engine.scrollRow(dx * (event.hasPreciseScrollingDeltas ? 1 : 12))
        wake()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard bounds.contains(p), input?.isAway == false, p.y >= 56 else { return nil }
        for w in [range, note, before, after, runs] + (labelHouse == nil ? [] : [who, filed]) where w.piece.isLive && w.piece.seen.contains(p) { if let v = w.piece.hitTest(words.convert(p, from: self)) { return v } }
        for i in engine.queue.prefix(2) where !i.isBusy {
            guard let c = cards[i.data.id] else { continue }
            for w in [c.buttons, c.words] where w.piece.isLive && w.piece.seen.contains(p) { if let v = w.piece.hitTest(words.convert(p, from: self)) { return v } }
        }
        return self
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = point(event)
        aim(p)
        pressed = target
    }
    override func mouseUp(with event: NSEvent) {
        let p = point(event), t = engine.over == nil ? find(p) : nil
        defer { pressed = nil }
        guard t == pressed else { return }
        guard let t else { if engine.over == nil, model.open != nil { select(nil) }; return }
        press(t)
    }

    // MARK: Keys

    /// Left and right open the next house, Return its chat, Space the first one or closes it, Esc ends the search and then closes.
    override func keyDown(with event: NSEvent) {
        guard input?.isAway == false, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return super.keyDown(with: event) }
        let all = engine.houses.filter { $0.up.t > 0 }.map(\.id), at = engine.selected.flatMap(all.firstIndex)
        switch event.keyCode {
        case 123, 124:
            guard !all.isEmpty else { return }
            let right = event.keyCode == 124
            select(all[at.map { min(all.count - 1, max(0, $0 + (right ? 1 : -1))) } ?? (right ? 0 : all.count - 1)])
        case 36, 76:
            guard let id = engine.selected, input?.snapshot.lanes.first(where: { $0.id == id })?.isOpen == true else { return super.keyDown(with: event) }
            chat(id)
        case 49 where !all.isEmpty: select(at == nil ? all.first : nil)
        case 53:
            if input?.query.isEmpty == false { actions.clear() } else if engine.selected != nil { select(nil) } else { super.keyDown(with: event) }
        default: super.keyDown(with: event)
        }
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { input?.isAway == false ? access.children() : [] }
    /// The pieces of words in the order they are read.
    var spokenNotice: StudioPiece? { note.piece.isLive ? note.piece : nil }
    var spokenRange: StudioPiece { range.piece }
    var spokenCards: [(id: String, name: String, pieces: [StudioPiece])] {
        engine.queue.prefix(2).filter { !$0.isBusy }.compactMap { i in cards[i.data.id].map { (i.data.id, $0.card.name, [$0.words.piece, $0.buttons.piece]) } }
    }
    var spokenHouse: [StudioPiece] {
        guard labelHouse != nil else { return [] }
        return labels.map(\.word.piece).filter(\.isLive) + [filed.piece, who.piece].filter(\.isLive)
    }
    var spokenRuns: StudioPiece? { runs.piece.isLive ? runs.piece : nil }
    var spokenTurns: (before: StudioPiece?, after: StudioPiece?) { (before.piece.isLive ? before.piece : nil, after.piece.isLive ? after.piece : nil) }

    // MARK: Acting

    func press(_ t: Target) {
        guard let input else { return }
        switch t {
        case .house(let id): select(engine.selected == id ? nil : id)
        case .parcel(let id):
            guard let p = engine.parcels.first(where: { $0.data.id == id }) else { return }
            if p.data.isRest { actions.open(p.data.isLetter ? .issues : .pullRequests) }
            else if p.data.isLetter { actions.web(input.snapshot.oldIssues.first { $0.id == id }?.url, .linear) }
            else { actions.review(id) }
        case .line(let kind): actions.open(kind == .issue ? .issues : .pullRequests)
        case .pile: actions.open(.pullRequests)
        case .reel(let id): tasks(id)
        case .light: actions.open(.production)
        case .release(let id):
            guard let r = input.snapshot.releases.first(where: { $0.id == id }) else { return }
            if r.url != nil { actions.web(r.url, r.source) } else { actions.open(.releases) }
        case .before: turn(-1)
        case .after: turn(1)
        }
    }
    private func turn(_ way: Double) { engine.turnRow(way); wake() }
    private func pick(_ s: TodaySpan) { engine.stale = 2; if model.span != s { model.span = s } }
    func select(_ id: String?) { calmly(); model.open = id; engine.select(id); settleOrder(); wake() }
    private func chat(_ id: String) { engine.markSeen(id); actions.chat(id); wake() }

    private var late: Double { link?.isPaused == false ? 0 : max(0, CACurrentMediaTime() - last) }
    private func act(_ a: StreetCard.Act, _ id: String) {
        guard let card = cards[id]?.card, engine.isArmed(id, late: late), CACurrentMediaTime() - lastAct > 0.43 else { return }
        lastAct = CACurrentMediaTime()
        calmly()
        func answer(_ d: ApprovalDecision, _ option: String? = nil) {
            guard case .ask(let p, _, _, _, _) = card.need else { return }
            engine.answer(id, isGlad: d != .deny)
            model.answers.answer(p.id, d, option)
        }
        switch a {
        case .allow: answer(.allow)
        case .session: answer(.allowSession)
        case .deny: answer(.deny)
        case .option(let o): answer(.answer, o)
        case .form: cards[id]?.state.showsForm = true
        case .whole: cards[id]?.state.showsWhole = true
        case .chat(let s): chat(s)
        case .why: if case .stuck(let s) = card.need { actions.why(s) }
        case .remind(let r):
            guard case .reminder(let due) = card.need else { return }
            actions.remind(r, due.reminder)
            if r != .open { r == .done ? engine.answer(id, isGlad: true) : engine.putAway(id) }
        case .alert: if case .production(let p) = card.need { if p.url != nil { actions.web(p.url, .datadog) } else { actions.open(.production) } }
        case .release: if case .production(let p) = card.need { actions.web(p.release, .bitbucket) }
        case .production: actions.open(.production)
        case .log: if case .failure(let f) = card.need { actions.web(f.url, f.source) }
        case .send: if case .failure(let f) = card.need { actions.send(f) }
        case .hide: actions.hide(card.need); engine.putAway(id)
        }
        wake()
    }
    private func submit(_ picks: [[String]], _ id: String) {
        guard case .ask(let p, _, _, _, _) = cards[id]?.card.need else { return }
        lastAct = CACurrentMediaTime()
        engine.answer(id, isGlad: true)
        model.answers.submit(p.id, picks)
        wake()
    }
    /// The bench answers without a store behind it.
    func bench(answer id: String) { engine.answer(id, isGlad: true); wake() }
    /// The commands that run in the background.
    private func tasks(_ id: String) {
        guard let input, let r = engine.reels.first(where: { $0.data.id == id }), let box = box(of: r) else { return }
        popover?.close()
        let made = NSPopover()
        made.behavior = .transient
        made.contentViewController = NSHostingController(rootView: StreetTasks(tasks: input.snapshot.tasks, stopped: input.snapshot.stopped, now: input.now))
        made.show(relativeTo: box, of: self, preferredEdge: .minY)
        popover = made
    }

    // MARK: For the checks

    /// Runs `seconds` by hand, frame after frame, as a window on the screen does.
    func move(_ seconds: Double) {
        for _ in 0..<max(1, Int((seconds * 60).rounded(.up))) { isFull = true; frame(1 / 60) }
        last = CACurrentMediaTime()
    }
    /// Every piece of words that can be read now, and where it stands.
    var placed: [(what: String, box: CGRect)] {
        var all = names.map { ("name " + $0.key, $0.value.piece) } + ticks.map { ("time \($0.key)", $0.value.piece) } + parcels.map { ("parcel " + $0.key, $0.value.piece) } + labels.enumerated().map { ("step \($0.offset)", $0.element.word.piece) }
        all += counts.map { ("line " + $0.key.rawValue, $0.value.piece) }
        for i in engine.queue + engine.leaving { if let c = cards[i.data.id] { all += [("words " + i.data.id, c.words.piece), ("buttons " + i.data.id, c.buttons.piece)] } }
        all += [("time shown", range.piece), ("notice", note.piece), ("calm", calm.piece), ("empty", empty.piece), ("who", who.piece), ("files", filed.piece), ("before", before.piece), ("after", after.piece), ("runs", runs.piece), ("now", nowWord.piece)]
        // The words themselves: without the room for a name's ring and the empty left of a time.
        return all.filter { $0.1.isLive }.map { what, piece in
            let box = piece.seen
            return (what, what.hasPrefix("name") ? box.insetBy(dx: 5, dy: 2) : what.hasPrefix("time ") && what != "time shown" || what == "now" ? CGRect(x: box.maxX - 50, y: box.minY, width: 50, height: box.height) : box)
        }
    }

    // MARK: A picture without a screen

    private func still() {
        guard let input, let r = StreetRenderer.now() else { return }
        engine.isStill = true
        engine.rest()
        if let p = input.pointed { point(at: p); engine.rest() }
        glide(0); glide(0)
        engine.drawStreet(into: &street, scale: 2)
        engine.drawMovers(into: &movers, scale: 2)
        picture.image = r.image(street: street, movers: movers, width: Int(bounds.width * 2), height: Int(bounds.height * 2))?.image
        picture.isHidden = false
        place(); glide(0); place()
        camera()
    }
    private func point(at name: String) {
        let e = engine, parts = name.split(separator: ":", maxSplits: 1).map(String.init)
        var p: CGPoint?
        if name == "light" { p = CGPoint(x: e.lightX, y: sm.lamp) } else if name == "pile" { p = CGPoint(x: e.pilePlace, y: e.counterY - 10) }
        else if parts[0] == "parcel", parts.count == 2 { p = e.parcels.first { $0.data.id == parts[1] }?.x.map { CGPoint(x: $0.x, y: e.counterY - 10) } }
        else if parts[0] == "line", parts.count == 2 { place(); p = StreetShelf.Kind(rawValue: parts[1]).flatMap { counts[$0] }.map { CGPoint(x: $0.piece.seen.midX, y: $0.piece.seen.midY) } }
        else if parts[0] == "release", parts.count == 2 { p = e.releases.first { $0.data.id == parts[1] }.map { CGPoint(x: e.lightX, y: e.y((max($0.data.from, e.low) + ($0.data.to ?? e.now)) / 2)) } }
        else if let h = e.house(parts[0]) {
            p = CGPoint(x: h.X, y: e.floorY + 12)
            place()
            if parts.count == 2 {
                if let s = h.data.requests.flatMap(\.steps).first(where: { $0.id == parts[1] }) { p = CGPoint(x: h.X, y: e.y((max(s.from, e.low) + (s.to ?? e.now)) / 2)) }
                else if let r = h.data.requests.first(where: { $0.id == parts[1] }) { p = CGPoint(x: h.X, y: e.y((max(r.from, e.low) + (r.to ?? e.now)) / 2)) }
            }
        }
        aim(p)
    }
}

/// Under the opened house: its name, how it stands, and the way to its chat.
struct StreetWhoBox: View {
    let name: String
    /// How it stands, the fullest words first: the first that fit are shown.
    let state: [String]
    let tone: Color?, ink: StreetInk, isBig: Bool, width: Double, lane: TodayLane?, now: Double
    let chat: (() -> Void)?
    @State private var showsSteps = false

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(StudioFont.system(isBig ? 13.5 : 12.5, 650)).foregroundStyle(ink.card).lineLimit(1).truncationMode(.tail)
                ViewThatFits(in: .horizontal) { ForEach(Array(state.enumerated()), id: \.offset) { Text($0.element) } }
                    .font(StudioFont.system(isBig ? 12.5 : 11.5, 400)).foregroundStyle(tone ?? ink.what).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if let lane {
                Button("Steps") { showsSteps = true }.buttonStyle(.street(.plain, isBig: isBig, isSmall: true, isDay: ink.isDay)).help("Every step, with its time")
                    .popover(isPresented: $showsSteps, arrowEdge: .bottom) { StreetSteps(lane: lane, now: now) }
            }
            if let chat { Button("Open chat", action: chat).buttonStyle(.street(.slate, isBig: isBig, isSmall: true, isDay: ink.isDay)) }
        }
        .frame(width: width, height: 34)
    }
}

/// Every request of the time shown with all its steps, also those too short for a window.
struct StreetSteps: View {
    let lane: TodayLane, now: Double
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(lane.requests.reversed()) { r in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(r.title).font(.dk(.row)).foregroundStyle(DK.ink1).lineLimit(2)
                            Spacer(minLength: 8)
                            Text(Self.state(r, now: now)).font(.dk(.rowSub)).foregroundStyle(r.outcome == .failed ? DK.red : DK.ink2).fixedSize()
                        }
                        let lines = TodayStep.lines(r, now: now)
                        if lines.isEmpty { Text("No steps recorded").font(.dk(.rowSub)).foregroundStyle(DK.ink3) }
                        ForEach(Array(lines.enumerated()), id: \.offset) { TodayStep.row($1) }
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 440).frame(minHeight: 80, maxHeight: 420)
    }
    static func state(_ r: DayRequest, now: Double) -> String {
        guard let end = r.end else { return "Running for \(TodayWords.length(now - r.start))" }
        let long = TodayWords.length(end - r.start)
        return switch r.outcome {
        case .failed: "Failed after \(long)"
        case .stopped: "Stopped after \(long)"
        default: "Finished in \(long)"
        }
    }
}

/// What runs in the background, and what stopped with an error in the last hour.
struct StreetTasks: View {
    let tasks: [TodayTask], stopped: [TodayTask], now: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Background tasks").font(.dk(.row)).foregroundStyle(DK.ink1)
            ForEach(tasks) { t in
                HStack(spacing: 8) {
                    Text(t.name).font(.dk(.rowSub)).foregroundStyle(DK.ink1).lineLimit(1)
                    Text(([t.chat] + (t.ports.isEmpty ? [] : ["port \(t.ports.map(String.init).joined(separator: ", "))"])).joined(separator: ", ")).font(.dk(.rowSub)).foregroundStyle(DK.ink3).lineLimit(1)
                    Spacer(minLength: 12)
                    Text(TodayWords.length(now - t.start)).font(.dk(.rowSub)).foregroundStyle(DK.ink2).fixedSize()
                }
            }
            ForEach(stopped) { t in Text("\(t.name) of \(t.chat) stopped with an error").font(.dk(.rowSub)).foregroundStyle(DK.red).lineLimit(2) }
        }
        .padding(16).frame(width: 400, alignment: .leading)
    }
}

/// One line under the week: the first that is true.
enum StreetNotice: Hashable {
    enum Act { case again, later, reconnect }
    case chats, again, done(String), offer, failed([String], String?), old(String, String)

    static func make(_ s: TodaySnapshot, again: TodayModel.Again = .no, offer: Bool) -> StreetNotice? {
        if !s.hasLanes { return .chats }
        switch again {
        case .no: break
        case .reading: return .again
        case .done(let at): return .done(TodayWords.clock(at))
        }
        let all: [(String, DKSource)] = [("pull requests", s.reviews), ("issues", s.issues), ("releases", s.builds), ("production", s.production.source)]
        var bad: [String] = [], last: Double?
        for (name, source) in all { if case .failed(_, let good) = source { bad.append(name); if let good { last = min(last ?? good, good) } } }
        if !bad.isEmpty { return .failed(bad.count > 3 ? ["everything"] : bad, last.map(TodayWords.clock)) }
        if offer { return .offer }
        for (name, source) in all { if case .old(let at) = source { return .old(name, TodayWords.clock(at)) } }
        return nil
    }
    var words: (strong: String, quiet: String?) {
        switch self {
        case .chats: ("Reading chats", nil)
        case .again: ("Reading everything again", nil)
        case .done(let at): ("Everything read at \(at)", nil)
        case .offer: ("Reconnect Linear to read your issues again.", "Read only. AI Notch cannot change your issues.")
        case .failed(let names, let last): ("Could not load \(names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + names.last!)", last.map { "Last read at \($0)" })
        case .old(let name, let at): (name.prefix(1).uppercased() + name.dropFirst(), "last read at \(at)")
        }
    }
}
struct StreetNoticeView: View {
    let notice: StreetNotice, ink: StreetInk, isBig: Bool, width: Double
    let act: (StreetNotice.Act) -> Void
    var body: some View {
        let w = notice.words, isQuiet = switch notice { case .chats, .again, .done: true; default: false }, isTwo = notice == .offer && !isBig
        HStack(spacing: 8) {
            if notice == .chats || notice == .again { DashSpinner(size: 12).accessibilityHidden(true) }
            if case .failed = notice { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(ink.warn).accessibilityHidden(true) }
            let layout = isTwo ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Text(w.strong).font(StudioFont.system(isTwo ? 12.5 : 13, isQuiet ? 500 : 600)).foregroundStyle(isQuiet ? ink.note : ink.noteStrong).lineLimit(1)
                if let q = w.quiet { Text(q).font(StudioFont.system(isTwo ? 12 : 13, 400)).foregroundStyle(ink.note).lineLimit(1) }
            }
            .layoutPriority(-1)
            switch notice {
            case .chats, .again, .done: EmptyView()
            case .offer:
                button("Not now", .plain, .later)
                button("Reconnect Linear", .slate, .reconnect).help("Signs in to Linear again in your browser, for reading only")
            case .failed, .old: button("Read again", .slate, .again)
            }
        }
        .frame(maxWidth: width, alignment: .leading).frame(height: 28).fixedSize()
        .accessibilityElement(children: .contain).accessibilityLabel(w.strong)
    }
    private func button(_ title: String, _ kind: DashButtonStyle.Kind, _ a: StreetNotice.Act) -> some View { Button(title) { act(a) }.buttonStyle(.street(kind, isBig: isBig, isSmall: true, isDay: ink.isDay)) }
}
