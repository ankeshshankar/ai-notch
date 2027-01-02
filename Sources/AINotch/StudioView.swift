import AppKit
import Combine
import QuartzCore
import SwiftUI

/// The notch on the screen. It is told a StudioScene and whether it is open; StudioEngine moves everything, the room is
/// drawn by StudioRenderer, the closed notch by StudioClosedLayers, and the words are SwiftUI views laid out where they
/// rest. A frame's picture and its words leave in one transaction. When nothing moves, nothing runs.
@MainActor
final class StudioView: NSView {
    let engine = StudioEngine()
    let keys = StudioKeys()
    var actions = StudioActions()
    /// The outline it rests in, in this view's top-left points: what the pointer opens and closes it by.
    var onShape: ((CGRect) -> Void)?
    /// An answer has been taken in: the app's state is asked for again.
    var onReady: (() -> Void)?

    /// The room's picture, wide and tall enough for the largest board and its shadow.
    static let canvas = CGSize(width: 760, height: 664)

    private let stage = StudioLayerHost()
    private let closed = StudioClosedLayers()
    private var metal: CAMetalLayer?
    private var picture = StudioFrame()
    /// By the name of the words on them (StudioItem.card).
    private(set) var cards: [String: StudioCardWords] = [:]
    let menuMark = StudioPiece(), boardMark = StudioPiece()
    /// What VoiceOver goes through in the room, by what it is; each stays the same one for as long as it is there.
    var voices: [StudioSpot: StudioVoice] = [:]
    private var link: CADisplayLink?
    private var last = 0.0
    private var alarm: Timer?
    private var tokens: [NSObjectProtocol] = []
    private var scale = 2.0
    private var saidShape = CGRect.null
    private var prefs: AnyCancellable?, contrast: AnyCancellable?
    private var hasShown = false, cap = 264.0
    /// Names, details, notices and the menu.
    private(set) lazy var over = StudioOver(engine: engine, keys: keys, view: self)
    /// A page of words over the room: black over the drawing, and the page itself in the notch's outline.
    private let cover = CAShapeLayer(), window2 = StudioClip()
    private(set) var pageView: NSView?

    /// Set for a bench: every frame drawn, and the graphics processor's seconds for it.
    var probe: StudioProbe?

    override var isFlipped: Bool { true }

    init(notch: CGSize) {
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(stage)
        stage.root.addSublayer(closed.root)
        cover.fillColor = CGColor(srgbRed: 0x0a / 255, green: 0x0a / 255, blue: 0x0b / 255, alpha: 1)
        cover.isHidden = true
        stage.root.addSublayer(cover)
        window2.isHidden = true
        addSubview(window2)
        addSubview(menuMark)
        addSubview(boardMark)
        engine.signWidth = StudioClosedLayers.signWidth
        engine.reshow = { [weak self] in self?.onReady?() }
        engine.calm = Motion.reduce
        engine.isStrong = StudioInk.isStrong
        setNotch(notch)
        showMenuMark()
        showBoardMark()
        over.actions = StudioActions(go: { [weak self] in self?.actions.go($0) }, crew: { [weak self] in self?.actions.crew() }, notice: { [weak self] in self?.actions.notice($0) }, choose: { [weak self] in self?.setMenu(false); self?.actions.choose($0) })
        prefs = MotionPrefs.shared.$reduce.sink { [weak self] in self?.engine.calm = $0; self?.run() }
        contrast = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification).receive(on: RunLoop.main).sink { [weak self] _ in
            if let self, engine.isStrong != StudioInk.isStrong { renew() }
        }
        MotionGate.start()
        tokens.append(NotificationCenter.default.addObserver(forName: MotionGate.changed, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.run() } })
        StudioRenderer.prepare { [weak self] in self?.furnish() }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { for token in tokens { NotificationCenter.default.removeObserver(token) } }

    // MARK: what it is told

    /// `tallest`: how far down it may reach on this screen.
    func setNotch(_ size: CGSize, hasCamera: Bool = true, tallest: Double = 612) {
        engine.hasCamera = hasCamera
        engine.notch = (size.width, size.height)
        // Under the crew and over the counter: the board, less its own edges and header.
        cap = max(110, min(tallest, Double(Self.canvas.height) - 52) - StudioSize.boardY - 14 - StudioSize.counter - 61)
        run()
    }
    func show(_ scene: StudioScene) {
        guard !hasShown || scene != engine.scene || engine.items.map(\.id) != scene.items.map(\.id) else { return }
        hasShown = true
        catchUp()
        let said = (engine.sign, engine.number), front = engine.front?.id
        engine.show(scene) { [unowned self] in words(for: $0, in: scene).height }
        // Closed, most of what changes is not to be seen: then nothing is drawn.
        if engine.isOpen || engine.pace != .none || said != (engine.sign, engine.number) { run() }
        if engine.front?.id != front { speakUp() }
    }
    /// Words that stay beside the closed notch; nil takes them away.
    func setStanding(_ words: (text: String, isRed: Bool)?) {
        guard words?.text != engine.standing?.text || words?.isRed != engine.standing?.isRed else { return }
        catchUp()
        engine.standing = words
        if !engine.isOpen { run() }
    }
    /// The system's contrast changed: everything with words on it is written again.
    private func renew() {
        catchUp()
        engine.isStrong = StudioInk.isStrong
        for words in cards.values { words.board.removeFromSuperview(); words.counter.removeFromSuperview() }
        cards = [:]
        for card in engine.cards where !card.isOut { _ = words(for: card.item, in: engine.scene) }
        menuMark.forget()
        boardMark.forget()
        showMenuMark()
        showBoardMark()
        over.renew()
        run()
    }
    /// The words for the pointer, the notices and the menu.
    func hint(_ hints: StudioHints) {
        guard hints != over.hints else { return }
        catchUp()
        over.hints = hints
        if engine.isOpen { run() }
    }
    func setMenu(_ open: Bool) {
        guard open != over.isMenuOpen, engine.isOpen || !open else { return }
        catchUp()
        over.setMenu(open)
        showMenuMark()
        run()
        speakUp()
    }
    private func showBoardMark() { boardMark.show(StudioTopMark(kind: .dashboard, label: "Open the dashboard") { [weak self] in self?.actions.dashboard() }) }
    private func showMenuMark() { menuMark.show(StudioTopMark(kind: .menu, label: "Menu", isOn: over.isMenuOpen) { [weak self] in guard let self else { return }; setMenu(!over.isMenuOpen) }) }
    /// Lays a page over the room, or takes it away; `height` is how far down it reaches.
    func setPage(_ view: NSView?, width: Double = 0, height: Double = 0) {
        catchUp()
        if let view, view !== pageView {
            pageView?.removeFromSuperview()
            pageView = view
            window2.addSubview(view)
            view.frame = bounds
        }
        let was = engine.page == nil
        engine.setPage(view == nil ? nil : (width, height))
        run()
        if was != (view == nil) { speakUp() }
    }
    /// What was laid out for a page nobody sees any more.
    func dropPage() { pageView?.removeFromSuperview(); pageView = nil }
    /// The item that is there already says its name beside the closed notch again.
    func point(to id: String) { catchUp(); engine.point(to: id); run() }
    /// It is on the stage already.
    func knows(_ id: String) -> Bool { engine.items.contains { $0.id == id } }
    var shape: CGRect { saidShape.isNull ? .zero : saidShape }
    func setOpen(_ open: Bool) {
        guard open != engine.isOpen else { return }
        catchUp()
        engine.setOpen(open)
        run()
        speakUp()
    }
    func react(_ id: String, _ mood: StudioItem.Mood) { catchUp(); engine.react(id, mood); run() }
    func tell(_ text: String, isRed: Bool = false, for seconds: Double = 5) { catchUp(); engine.tell(text, isRed: isRed, for: seconds); run() }

    /// The pointer in this view's points, nil when the notch is closed; and whether ⌥ is held.
    func track(_ point: CGPoint?, names: Bool) {
        if keys.areShown != names { keys.areShown = names }
        for piece in pieces { piece.track(isReachable(piece) ? point : nil) }
        let at = point.map { SIMD2(Double($0.x - bounds.midX), Double($0.y)) }, was = over.spot
        over.track(at, words: point == nil ? nil : asked)
        if over.isMoving || was != over.spot { run() }
        guard at != engine.pointer else { return }
        engine.pointer = at
        // Someone is about to click: the screen's clock is up to speed before the movement starts, not a step after.
        if at != nil { fullUntil = CACurrentMediaTime() + 1; if link?.isPaused == false { rate(.full) } }
        if engine.isOpen, engine.calm { run() }
    }

    // MARK: getting ready

    /// Everything the first opening needs, made while nothing is asked for yet.
    private func furnish() {
        drawSigns()
        guard let renderer = StudioRenderer.shared else { return run() }
        let layer = renderer.makeLayer()
        layer.isHidden = true
        stage.root.insertSublayer(layer, above: closed.root)
        metal = layer
        size()
        draw()
        run()
    }
    /// The closed notch's line and lantern, drawn once for this screen and this menu bar.
    private func drawSigns() {
        if let renderer = StudioRenderer.shared { closed.art = StudioClosedArt(renderer, scale: scale, onLight: engine.onLight) } else if StudioRenderer.isMissing { closed.art = StudioClosedArt(plain: scale, onLight: engine.onLight) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard let window else { return }
        tokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.run() } })
        rescale()
        run()
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); rescale() }
    private func rescale() {
        let new = Double(window?.backingScaleFactor ?? 2)
        guard new != scale else { return }
        scale = new
        drawSigns()
        size()
        run()
    }
    /// The pictures of the closed notch for a light or a dark menu bar.
    func setLight(_ isLight: Bool) {
        guard isLight != engine.onLight else { return }
        engine.onLight = isLight
        drawSigns()
        run()
    }
    override func layout() {
        super.layout()
        size()
        draw()
    }
    private func size() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.frame = bounds
        stage.root.frame = bounds
        closed.scale = scale
        closed.root.frame = CGRect(x: bounds.midX, y: 0, width: 0, height: 0)
        if let metal {
            metal.contentsScale = scale
            metal.frame = CGRect(x: bounds.midX - Self.canvas.width / 2, y: 0, width: Self.canvas.width, height: Self.canvas.height)
            metal.drawableSize = CGSize(width: Self.canvas.width * scale, height: Self.canvas.height * scale)
        }
        CATransaction.commit()
    }

    // MARK: the clock

    /// Nothing is drawn for a screen nobody sees.
    private var isSeen: Bool { window.map { $0.occlusionState.contains(.visible) } ?? false && !MotionGate.suspended }

    /// The time that passed while the clock stood still.
    private func catchUp() {
        guard link?.isPaused ?? true else { return }
        let now = CACurrentMediaTime()
        if last > 0 { engine.skip(now - last) }
        last = now
    }
    private func run() {
        sayShape()
        guard isSeen else { link?.isPaused = true; return }
        alarm?.invalidate()
        alarm = nil
        if link == nil {
            let made = displayLink(target: self, selector: #selector(tick))
            made.isPaused = true
            made.add(to: .main, forMode: .common)
            link = made
        }
        // Something was asked of it: from the very next frame it is as fast as the screen.
        rate(.full)
        guard let link, link.isPaused else { return }
        catchUp()
        link.isPaused = false
    }
    private var rated = CAFrameRateRange.default
    /// A change of the clock's speed costs a step, so it slows down only once nothing has moved for a while.
    private var fullUntil = 0.0
    private func rate(_ pace: StudioEngine.Pace) {
        let process = ProcessInfo.processInfo, isSpared = process.isLowPowerModeEnabled || process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        let range: CAFrameRateRange = switch pace {
        case .full: isSpared ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) : CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        default: isSpared || engine.crew.isEmpty ? CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30) : CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
        if range != rated { rated = range; link?.preferredFrameRateRange = range }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp, dt = now - last
        guard dt > 0 else { return }
        last = now
        probe?.begin(link)
        // A frame that came late never makes a leap.
        engine.step(min(dt, 0.05))
        over.step(min(dt, 0.05), calm: engine.calm)
        draw()
        let pace = engine.pace
        if pace == .full { fullUntil = max(fullUntil, now + 0.6) }
        if (pace == .none && !over.isMoving) || !isSeen { rest() } else { rate(now < fullUntil ? .full : pace) }
        probe?.end(1 / Double(rated.preferred ?? 120))
    }
    /// Stands still until it is told something, or until the next thing it does by itself.
    private func rest() {
        link?.isPaused = true
        guard let wait = engine.wakesIn else { return }
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.run() } }
        timer.tolerance = min(0.5, wait * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        alarm = timer
    }

    // MARK: a frame

    private var origin: SIMD2<Double> { SIMD2(Double(Self.canvas.width / 2), 0) }
    private func fill() { engine.frame(&picture, size: SIMD2(Double(Self.canvas.width), Double(Self.canvas.height)), origin: origin, scale: scale) }

    private func draw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if engine.isRoomShown, StudioRenderer.isMissing {
            // Without Metal: the same words, on black.
            fill()
            closed.root.isHidden = true
        } else if engine.isRoomShown, let metal, let renderer = StudioRenderer.shared {
            fill()
            guard renderer.draw(&picture, in: metal, gauge: probe?.gauge) else { return }
            if metal.isHidden { metal.isHidden = false; closed.root.isHidden = true }
        } else {
            if let metal, !metal.isHidden { metal.isHidden = true; picture.forget() }
            if closed.root.isHidden { closed.root.isHidden = false }
            showClosed()
        }
        place()
        sayShape()
    }
    /// The page and what hides the room under it, in the outline as it is now.
    private func placePage() {
        let p = engine.pageS.x, isBare = StudioRenderer.isMissing, isThere = engine.isRoomShown && (p > 0.005 || isBare)
        if cover.isHidden == isThere { cover.isHidden = !isThere }
        let alpha = isThere ? ease(0.35, 0.95, p) * engine.words.chrome : 0, isGone = pageView == nil || alpha < 0.01
        if window2.isHidden != isGone { window2.isHidden = isGone }
        guard isThere else { return }
        let o = engine.outline
        cover.frame = CGRect(x: bounds.midX, y: 0, width: 0, height: 0)
        cover.path = StudioShape.path(x: o.x, width: o.width, height: o.height, radius: o.radius, flare: 0)
        cover.opacity = Float(isBare ? 1 : ease(0, 0.5, p))
        guard !isGone else { return }
        // Its own top corners lie above the screen. What is on it stays where it is in the window.
        let rect = CGRect(x: bounds.midX + o.x - o.width / 2, y: -40, width: o.width, height: o.height + 40)
        if window2.frame != rect { window2.frame = rect; window2.setBoundsOrigin(rect.origin) }
        // It was laid out before the window had its size, or the screen changed.
        if let page = pageView, page.frame != bounds { page.frame = bounds }
        window2.layer?.cornerRadius = o.radius
        window2.alphaValue = alpha
    }
    private func showClosed() {
        closed.show(engine.closed, sign: engine.sign, ink: engine.signIsRed ? StudioInk.signRed : engine.signIsCalm ? StudioInk.signCalm : StudioInk.signAmber, number: engine.number, hardware: engine.hasCamera ? engine.notch : nil, bar: engine.notch.height)
    }
    private func sayShape() {
        let s = engine.restingShape, rect = CGRect(x: bounds.midX + s.x - s.width / 2, y: 0, width: s.width, height: s.height)
        guard rect != saidShape else { return }
        saidShape = rect
        onShape?(rect)
    }

    // MARK: the words

    /// What can be clicked, the uppermost last: the menu is over everything.
    private var pieces: [StudioPiece] { cards.values.flatMap { [$0.board, $0.counter] } + [menuMark, boardMark] + over.pieces }

    /// What the pointer is on among the words, when there is something to say about it.
    private var asked: (key: String, tag: StudioTag, x: Double, y: Double)? {
        for card in engine.cards where !card.isOut {
            guard let words = cards[card.item.card] else { continue }
            if words.board.hovered == "studio:more", let box = words.board.button("studio:more") {
                return ("studio:more", StudioTag(title: card.item.name, lines: card.item.more.map { .init(text: $0) }), Double(box.midX - bounds.midX), Double(box.maxY) + 6)
            }
            if let key = words.counter.hovered, let action = card.item.actions.first(where: { key == "studio:\(card.item.id):\($0.id)" }), let help = action.help, let box = words.counter.button(key) {
                return (key, StudioTag(title: "", lines: [.init(text: help)]), Double(box.midX - bounds.midX), Double(box.minY) - 40)
            }
        }
        return nil
    }

    private func words(for item: StudioItem, in scene: StudioScene) -> StudioCardWords {
        let place = scene.items.count > 1 ? scene.items.firstIndex { $0.id == item.id }.map { (index: $0, count: scene.items.count) } : nil
        let card = cards[item.card] ?? {
            let made = StudioCardWords()
            // Under a page, and under what is said about it.
            addSubview(made.board, positioned: .below, relativeTo: window2)
            addSubview(made.counter, positioned: .below, relativeTo: window2)
            cards[item.card] = made
            return made
        }()
        card.show(item, place: place, cap: cap, keys: keys, actions: StudioActions(act: { [weak self] in self?.actions.act($0, $1) }, pick: { [weak self] in self?.actions.pick($0, $1) }, turn: { [weak self] in self?.actions.turn($0) }))
        return card
    }

    private func place() {
        let w = engine.isRoomShown ? engine.words : StudioEngine.Words(), x = Double(bounds.midX), half = w.width / 2
        func snap(_ y: Double) -> Double { (y * scale).rounded() / scale }
        menuMark.put(x - half + 10, 6, w.chrome)
        boardMark.put(x + half - 44, 6, w.chrome)
        over.place(x)
        placePage()
        guard !cards.isEmpty else { return }
        var live = Set<String>()
        let rest = StudioSize.boardY
        for card in engine.cards {
            guard let words = cards[card.item.card] else { continue }
            live.insert(card.item.card)
            let alpha = engine.isRoomShown ? engine.alpha(of: card) : 0, left = x + StudioSize.boardX
            words.board.put(left, snap(w.boardY), alpha, shift: card.x.x, rest: rest)
            words.counter.put(left, snap(w.counterY), alpha, shift: card.x.x, rest: engine.height.t - StudioSize.counter)
        }
        for (id, words) in cards where !live.contains(id) {
            words.board.removeFromSuperview()
            words.counter.removeFromSuperview()
            cards[id] = nil
        }
    }

    /// Only what can be read can be clicked; the room itself takes the click, so it never goes through to the window below.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard engine.isOpen, let superview else { return nil }
        let at = convert(point, from: superview)
        for piece in pieces.reversed() where piece.isLive && isReachable(piece) { if let hit = piece.hitTest(at) { return hit } }
        if !over.isMenuOpen, !window2.isHidden, window2.alphaValue > 0.6, let hit = window2.hitTest(at) { return hit }
        return self
    }
    /// While the menu is open a click anywhere else only closes it.
    private func isReachable(_ piece: StudioPiece) -> Bool { !over.isMenuOpen || piece === menuMark || piece === over.pieces.last }
    private var pressed: StudioSpot?, isClosing = false
    private func spot(_ event: NSEvent) -> StudioSpot? {
        let at = convert(event.locationInWindow, from: nil)
        return over.hit(SIMD2(Double(at.x - bounds.midX), Double(at.y)))
    }
    override func mouseDown(with event: NSEvent) {
        isClosing = over.isMenuOpen
        if isClosing { setMenu(false) } else { pressed = spot(event) }
    }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil; isClosing = false }
        guard !isClosing, let pressed, spot(event) == pressed else { return }
        actions.go(pressed)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Where an action of an item is seen, for a check that clicks it.
    func button(_ item: String, _ action: String) -> CGRect? { engine.cards.last { $0.item.id == item && !$0.isOut }.flatMap { cards[$0.item.card]?.counter.button("studio:\(item):\(action)") } }
    /// The two marks in the top row, by name.
    func mark(_ name: String) -> CGRect { (name == "Menu" ? menuMark : boardMark).frame }
    /// The same for an option of its question.
    func option(_ item: String, _ title: String) -> CGRect? { engine.cards.last { $0.item.id == item && !$0.isOut }.flatMap { cards[$0.item.card]?.board.button("studio:option:\(title)") } }

    // MARK: pictures

    /// Pictures finer than the screen's, for a film.
    func draws(at new: Double) { scale = new; drawSigns(); size() }
    /// Steps by hand, for pictures and checks without a screen.
    func advance(_ seconds: Double, by dt: Double = 1 / 120) {
        var left = seconds
        while left > 1e-6 { engine.step(min(dt, left)); over.step(min(dt, left), calm: engine.calm); left -= dt }
        draw()
    }
    /// The notch as it is now over `context`, whose zero is the top left, y down, `points` wide.
    func paint(in context: CGContext, width points: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let x = points / 2
        func image(_ image: CGImage, _ rect: CGRect, _ alpha: Double = 1) {
            context.saveGState()
            context.setAlpha(alpha)
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(origin: .zero, size: rect.size))
            context.restoreGState()
        }
        if engine.isRoomShown {
            fill()
            if let renderer = StudioRenderer.shared, let made = renderer.image(&picture, width: Int(Self.canvas.width * scale), height: Int(Self.canvas.height * scale)) {
                image(made.image, CGRect(x: x - Self.canvas.width / 2, y: 0, width: Self.canvas.width, height: Self.canvas.height))
            }
        } else {
            showClosed()
            context.saveGState()
            // On the screen this view's own layer turns y down; pictures of it need such a layer too, or they stand on their heads.
            let sheet = CALayer(), turned = CALayer(), box = CGRect(x: 0, y: 0, width: points, height: 200)
            sheet.frame = box
            turned.frame = box
            turned.isGeometryFlipped = true
            sheet.addSublayer(turned)
            let home = closed.root.frame
            turned.addSublayer(closed.root)
            closed.root.frame.origin = CGPoint(x: x, y: 0)
            context.translateBy(x: 0, y: box.height)
            context.scaleBy(x: 1, y: -1)
            sheet.render(in: context)
            stage.root.insertSublayer(closed.root, at: 0)
            closed.root.frame = home
            context.restoreGState()
        }
        place()
        if !cover.isHidden, let path = cover.path {
            context.saveGState()
            context.translateBy(x: x, y: 0)
            context.addPath(path)
            context.clip()
            context.setAlpha(Double(cover.opacity))
            context.setFillColor(cover.fillColor!)
            context.fill(CGRect(x: -points, y: 0, width: 2 * points, height: bounds.height))
            context.restoreGState()
            if !window2.isHidden, let page = pageView, let rep = page.bitmapImageRepForCachingDisplay(in: page.bounds) {
                page.cacheDisplay(in: page.bounds, to: rep)
                context.saveGState()
                context.translateBy(x: x, y: 0)
                context.addPath(path)
                context.clip()
                context.translateBy(x: -bounds.midX, y: 0)
                if let shot = rep.cgImage { image(shot, page.bounds, window2.alphaValue) }
                context.restoreGState()
            }
        }
        for piece in cards.values.flatMap({ [$0.board, $0.counter] }) + [menuMark, boardMark] + over.all where !piece.isHidden {
            guard let shot = piece.shot(scale) else { continue }
            image(shot, piece.seen.offsetBy(dx: x - bounds.midX, dy: 0), piece.alphaValue)
        }
    }
}

/// A view whose layers are its own. y goes down in them, as everywhere in the studio: AppKit turns them for `isFlipped`.
final class StudioLayerHost: NSView {
    let root = CALayer()
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = root
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The notch's outline as a window on the page: it opens over the page, the page does not move.
final class StudioClip: NSView {
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { let hit = super.hitTest(point); return hit === self ? nil : hit }
}

/// The two pieces of an item's words, and how tall the board has to be for them.
@MainActor
final class StudioCardWords {
    let board = StudioPiece(), counter = StudioPiece()
    private(set) var height = 0.0
    private var shown: (item: StudioItem, index: Int?, count: Int?)?

    func show(_ item: StudioItem, place: (index: Int, count: Int)?, cap: Double, keys: StudioKeys, actions: StudioActions) {
        if let shown, shown.item == item, shown.index == place?.index, shown.count == place?.count { return }
        let isNew = shown == nil || shown?.item != item
        shown = (item, place?.index, place?.count)
        board.show(StudioBoardWords(item: item, place: place, actions: actions, cap: cap))
        if isNew { counter.show(StudioCounterWords(item: item, keys: keys, actions: actions)) }
        height = Double(board.frame.height)
    }
}

/// One piece of words: laid out once, where it rests, and moved with its layer alone.
@MainActor
final class StudioPiece: NSView {
    private let hub = HoverHub()
    private var host: ClickThroughHostingView<AnyView>?
    private var shift = CGPoint.zero
    /// It can be read, so it can be clicked.
    var isLive: Bool { !isHidden && alphaValue > 0.6 }
    /// The notch is always dark; the dashboard's street is light by day.
    var look = ColorScheme.dark
    nonisolated static let space = "studio.piece"
    override var isFlipped: Bool { true }
    /// Words do not move the window. AppKit then need not look through each piece whenever one comes or goes.
    override var mouseDownCanMoveWindow: Bool { false }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ view: some View) {
        let root = AnyView(view.coordinateSpace(.named(Self.space)).environment(\.hoverHub, hub).environment(\.colorScheme, look))
        if let host { host.rootView = root } else {
            let made = ClickThroughHostingView(rootView: root)
            made.sizingOptions = [.intrinsicContentSize]
            // In a window with a title bar, words first laid out under it would get its height as empty room.
            made.safeAreaRegions = []
            addSubview(made)
            host = made
        }
        guard let host else { return }
        let size = host.fittingSize
        setFrameSize(size)
        host.frame = CGRect(origin: .zero, size: size)
    }

    /// Colours are read when words are made: it makes them anew.
    func forget() { host?.removeFromSuperview(); host = nil }

    /// `rest` is where its top will be once it stands still; it is laid out and clicked there.
    func put(_ x: Double, _ y: Double, _ alpha: Double, shift dx: Double = 0, rest: Double? = nil) {
        let isGone = alpha < 0.01
        if isHidden != isGone { isHidden = isGone }
        guard !isGone else { return }
        let home = CGPoint(x: x, y: rest ?? y)
        if frame.origin != home { setFrameOrigin(home) }
        let moved = CGPoint(x: dx, y: y - Double(home.y))
        if moved != shift {
            shift = moved
            layer?.sublayerTransform = CATransform3DMakeTranslation(moved.x, moved.y, 0)
        }
        if abs(alphaValue - alpha) > 0.002 { alphaValue = alpha }
    }
    /// Where a button on it is seen, by its hover name.
    func button(_ key: String) -> CGRect? { hub.zones[key]?.offsetBy(dx: seen.minX, dy: seen.minY) }
    /// The name of what the pointer is on.
    var hovered: String? { isLive ? hub.hovered : nil }
    /// Where it is seen now.
    var seen: CGRect { frame.offsetBy(dx: shift.x, dy: shift.y) }
    func track(_ point: CGPoint?) { hub.update(isLive ? point.map { CGPoint(x: $0.x - frame.minX, y: $0.y - frame.minY) } : nil) }

    /// Its picture, without a screen.
    func shot(_ scale: Double) -> CGImage? {
        guard let host, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((host.bounds.width * scale).rounded(.up)), pixelsHigh: Int((host.bounds.height * scale).rounded(.up)), bitsPerSample: 8, samplesPerPixel: 4,
                                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.cgImage
    }
}

/// What a bench listens to.
@MainActor
final class StudioProbe {
    /// `next` is how soon the following frame was asked for.
    struct Frame { var time: Double, target: Double, duration: Double, work: Double, processor: Double, next: Double }
    var frames: [Frame] = []
    let gauge = StudioGauge()
    private var from = 0.0, used = 0.0
    private weak var link: CADisplayLink?

    func begin(_ link: CADisplayLink) { self.link = link; from = CACurrentMediaTime(); used = Self.thread() }
    func end(_ next: Double) {
        guard let link else { return }
        frames.append(Frame(time: link.timestamp, target: link.targetTimestamp, duration: link.duration, work: CACurrentMediaTime() - from, processor: Self.thread() - used, next: next))
    }
    private static func thread() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }
}

/// Told from the graphics processor's own threads: its seconds for each frame, and when each came on the screen.
final class StudioGauge: Sendable {
    let gpu = StudioTimes(), shown = StudioTimes()
}

final class StudioTimes: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [Double] = []
    func add(_ x: Double) { lock.withLock { list.append(x) } }
    func take() -> [Double] { lock.withLock { let all = list; list = []; return all } }
}
