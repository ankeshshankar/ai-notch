import AppKit
import SwiftUI

/// What the pointer does on the picture, told to the page.
struct BandHands {
    var over: (String?) -> Void = { _ in }
    var pick: (String) -> Void = { _ in }
    var open: (String) -> Void = { _ in }
}

/// The band in the page: a layer that is drawn only while something on it moves, and only while the window can be seen.
struct BandPicture: View {
    let scene: BandScene, size: BandSize
    var hovered: String?, picked: String?
    /// What it shows, in one sentence.
    let words: String
    var hands = BandHands()
    @Environment(\.colorScheme) private var look
    @Environment(\.dkPicture) private var isPicture
    @ObservedObject private var prefs = MotionPrefs.shared

    var body: some View {
        Group {
            if isPicture {
                if let image = BandStill.image(scene, size: size, isDay: look == .light, hovered: hovered, picked: picked) { Image(decorative: image, scale: 2) }
            } else {
                BandHost(scene: scene, size: size, hovered: hovered, picked: picked, isDay: look == .light, isStill: prefs.reduce, hands: hands)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
        .accessibilityAddTraits(.isImage)
    }
}

/// The band at rest, for pictures.
@MainActor enum BandStill {
    static func image(_ scene: BandScene, size: BandSize, isDay: Bool, hovered: String?, picked: String?) -> CGImage? {
        guard let renderer = StreetRenderer.now() else { return nil }
        let engine = BandEngine()
        engine.isStill = true; engine.isDay = isDay; engine.hovered = hovered; engine.picked = picked
        engine.set(scene, size: size)
        // A moment of work, so nobody stands with empty hands.
        engine.rest(); engine.step(0.01); engine.rest()
        var still = StreetPicture(), movers = StreetPicture()
        engine.drawStill(into: &still, scale: 2)
        engine.drawMovers(into: &movers, scale: 2)
        return renderer.image(street: still, movers: movers, width: Int(size.width * 2), height: Int(size.height * 2))?.image
    }
}

private struct BandHost: NSViewRepresentable {
    let scene: BandScene, size: BandSize, hovered: String?, picked: String?, isDay: Bool, isStill: Bool, hands: BandHands
    func makeNSView(context: Context) -> BandLayerView { BandLayerView(frame: .zero) }
    func updateNSView(_ view: BandLayerView, context: Context) { view.show(scene, size: size, hovered: hovered, picked: picked, isDay: isDay, isStill: isStill, hands: hands) }
}

/// The layer, its clock and its pointer. The clock runs from a change until all has come to rest, and wakes for the next
/// stroke of work; it stands still while the window is hidden or covered.
final class BandLayerView: NSView {
    let engine = BandEngine()
    private var renderer: StreetRenderer?
    private var metal: CAMetalLayer?
    private var hands = BandHands()
    private var link: CADisplayLink?
    private var alarm: Timer?
    private var last = 0.0, kept: Int?, scale = 2.0
    /// Every frame of the screen until then; after it only while the scene changes. A figure at its work is drawn at the street's calm rate.
    private var quickUntil = 0.0, rated: CAFrameRateRange?
    private var still = StreetPicture(), movers = StreetPicture()
    /// Frames drawn, for the checks.
    private(set) var frames = 0

    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        NotificationCenter.default.addObserver(self, selector: #selector(seen), name: MotionGate.changed, object: nil)
        if let shared = StreetRenderer.shared { take(shared) } else { StreetRenderer.prepare { [weak self] in if let r = $0 { self?.take(r) } } }
    }
    required init?(coder: NSCoder) { fatalError() }
    private func take(_ shared: StreetRenderer) {
        let own = shared.another(), made = own.makeLayer()
        renderer = own; metal = made
        made.isOpaque = true
        layer?.addSublayer(made)
        place(); run()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        guard let window else { link?.invalidate(); link = nil; alarm?.invalidate(); renderer?.forget(); kept = nil; return }
        NotificationCenter.default.addObserver(self, selector: #selector(seen), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        scale = window.backingScaleFactor
        place(); run()
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); scale = Double(window?.backingScaleFactor ?? 2); kept = nil; place(); run() }
    override func layout() { super.layout(); place() }
    private func place() {
        guard let metal, engine.size.width > 1 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let box = CGRect(x: 0, y: 0, width: engine.size.width, height: engine.size.height)
        if metal.frame != box || metal.contentsScale != scale {
            metal.contentsScale = scale; metal.frame = box
            metal.drawableSize = CGSize(width: (box.width * scale).rounded(), height: (box.height * scale).rounded())
            kept = nil
        }
        CATransaction.commit()
    }

    func show(_ scene: BandScene, size: BandSize, hovered: String?, picked: String?, isDay: Bool, isStill: Bool, hands: BandHands) {
        self.hands = hands
        let isSame = scene == engine.scene && size == engine.size && hovered == engine.hovered && picked == engine.picked && isDay == engine.isDay && isStill == engine.isStill
        guard !isSame || kept == nil else { return }
        let resized = size != engine.size
        engine.isDay = isDay; engine.isStill = isStill; engine.hovered = hovered; engine.picked = picked
        engine.set(scene, size: size)
        if resized { place(); draw() }
        run(quick: 0.4)
    }

    // MARK: The clock

    private var isSeen: Bool { (window?.occlusionState.contains(.visible) ?? false) && !MotionGate.suspended }
    @objc private func seen() { if isSeen { run() } else { link?.isPaused = true; alarm?.invalidate() } }
    private func run(quick seconds: Double = 0) {
        if seconds > 0 { quickUntil = max(quickUntil, CACurrentMediaTime() + seconds) }
        guard isSeen, renderer != nil, engine.size.width > 1 else { return }
        alarm?.invalidate(); alarm = nil
        if link == nil {
            let made = displayLink(target: self, selector: #selector(tick))
            made.isPaused = true
            made.add(to: .main, forMode: .common)
            link = made; rated = nil
        }
        pace(isQuick: seconds > 0 || CACurrentMediaTime() < quickUntil)
        guard let link, link.isPaused else { return }
        last = CACurrentMediaTime()
        link.isPaused = false
    }
    private func pace(isQuick: Bool) {
        let process = ProcessInfo.processInfo, isSpared = process.isLowPowerModeEnabled || process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        let rate = !isQuick ? CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30) : DashPulse.shared.isOn ? DashPulse.rate : isSpared ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) : CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        if rate != rated { rated = rate; link?.preferredFrameRateRange = rate }
    }
    @objc private func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp, dt = now - last
        guard dt > 0 else { return }
        last = now
        engine.step(min(dt, 0.05))
        draw()
        guard isSeen, engine.isMoving || engine.isWorking else { return rest() }
        pace(isQuick: now < quickUntil || engine.isChanging)
    }
    private func rest() {
        link?.isPaused = true
        guard isSeen, let wait = engine.nextMove else { return }
        let slept = CACurrentMediaTime()
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in MainActor.assumeIsolated { guard let self else { return }; self.engine.skip(CACurrentMediaTime() - slept); self.run() } }
        timer.tolerance = min(0.5, wait * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        alarm = timer
    }
    private func draw() {
        guard let renderer, let metal, metal.drawableSize.width > 1 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let key = engine.stillKey, isNew = key != kept || !renderer.hasKept
        if isNew { engine.drawStill(into: &still, scale: scale) }
        engine.drawMovers(into: &movers, scale: scale)
        if renderer.draw(street: isNew ? still : nil, movers: movers, in: metal) { kept = key; frames += 1 }
    }

    // MARK: The pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    private func point(_ e: NSEvent) -> SIMD2<Double> { let p = convert(e.locationInWindow, from: nil); return SIMD2(Double(p.x), Double(p.y)) }
    override func mouseMoved(with event: NSEvent) {
        let p = point(event)
        engine.pointer = p
        // The words over the picture come first.
        let isMine = window?.contentView.flatMap { $0.hitTest($0.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) } === self
        hands.over(isMine ? engine.hit(p) : nil)
        run(quick: 0.3)
    }
    override func mouseExited(with event: NSEvent) { engine.pointer = nil; hands.over(nil); run() }
    override func mouseDown(with event: NSEvent) {
        let id = engine.hit(point(event))
        isTaken = id != nil
        guard let id else { return super.mouseDown(with: event) }
        if event.clickCount == 2 { hands.open(id) } else if event.clickCount == 1 { hands.pick(id) }
    }
    /// The end of a click that was taken here is not told to the page: it would wait for that click's beginning.
    override func mouseUp(with event: NSEvent) { if !isTaken { super.mouseUp(with: event) } }
    private var isTaken = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
