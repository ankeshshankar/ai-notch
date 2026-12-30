import AppKit
import SwiftUI

/// The band's own rules: order, places, clicks, rest. `AINotch --band-live` shows it in a window for some seconds and
/// counts what is drawn; it also prints the time for one picture.
@MainActor enum BandCheck {
    private static func scene(_ moods: [BandScene.Mood], order: [Int]? = nil) -> BandScene {
        var s = BandScene()
        s.houses = (order ?? Array(moods.indices)).enumerated().map { place, i in BandScene.House(id: "h\(i)", mood: moods[i], work: i % 5 + 1, kids: i == 1 ? [.working, .done] : [], x: 80 + Double(place) * 120, width: 100) }
        return s
    }
    private static let size = BandSize(width: 1440, isBig: true, quay: 354, foot: 394)

    static func run() -> (checks: Int, failures: Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let e = BandEngine(), moods: [BandScene.Mood] = [.waiting, .working, .failed, .done, .idle]
        func run(_ seconds: Double) { var left = seconds; while left > 0 { e.step(1 / 120); left -= 1 / 120 } }
        /// Seconds until nothing moves by itself; more than `most`: it does not come to rest.
        func rest(_ most: Double = 4) -> Double { var t = 0.0; while e.isMoving, t < most { e.step(1 / 120); t += 1 / 120 }; return t }
        e.set(scene(moods), size: size)
        expect(e.houses.map(\.data.id) == ["h0", "h1", "h2", "h3", "h4"], "the houses stand in the list's order")
        expect(e.houses.allSatisfy { $0.up.isThere && $0.up.x == 1 }, "at first all stand there, nothing grows")
        run(0.5)
        expect(e.houses[0].who.sp.f.t == 1 && e.houses[0].who.sp.lant.t == 1, "who waits is before the door with a lantern")
        expect(e.houses[1].who.sp.f.t == 0 && e.houses[1].lamp.t == 1, "who works is inside, with light")
        expect(e.houses[2].red.t == 1 && e.houses[2].amb.t == 0, "an error is red, not orange")
        expect(e.houses[3].who.sp.there.t == 0 && e.houses[3].par.t == 1 && e.houses[4].par.t == 0, "a finished house is dark with a parcel, one at rest has none")
        expect(e.houses[1].kids.map(\.t) == [1, 0.12, 0], "a window for each helper, bright while it works")

        // Clicks: on the house, beside it, over it.
        let h = e.houses[1], s = e.shape(h)
        expect(e.hit(SIMD2(h.x.x, size.quay - 20)) == "h1" && e.hit(SIMD2(h.x.x, s.eaves + 3)) == "h1", "a house is hit at its door and at its roof")
        expect(e.hit(SIMD2(h.x.x, s.eaves - s.roof - 30)) == nil && e.hit(SIMD2(1300, size.quay - 20)) == nil, "the sky and an empty place are no house")

        // Something changes: it goes there and comes to rest.
        _ = rest()
        var next = scene([.working, .working, .failed, .done, .idle], order: [2, 0, 1, 3])
        e.set(next, size: size)
        let before = e.houses.first { $0.data.id == "h0" }!.x.x
        e.step(1 / 120)
        expect(abs(e.houses.first { $0.data.id == "h0" }!.x.x - before) < 8, "a house walks to its new place, it does not jump")
        expect(e.houses.contains { $0.data.id == "h4" && $0.isOut }, "one that left is kept while it goes")
        var most = 0.0, lastX = e.houses.first { $0.data.id == "h2" }!.x.x
        for _ in 0..<240 { e.step(1 / 120); let x = e.houses.first { $0.data.id == "h2" }!.x.x; most = max(most, x - lastX); lastX = x }
        expect(most < 0.02 && abs(lastX - 80) < 0.1, "it goes there without a bounce")
        expect(!e.houses.contains { $0.data.id == "h4" }, "then it is gone")

        // Reduce Motion: there at once, and nothing works by itself.
        e.isStill = true
        next.houses[0].mood = .done; next.houses.reverse()
        for i in next.houses.indices { next.houses[i].x = 80 + Double(i) * 120 }
        e.set(next, size: size); e.step(1 / 120)
        expect(!e.isMoving && !e.isWorking && e.nextMove == nil && abs(e.houses[0].x.x - 80) < 0.01, "Reduce Motion: at its place at once, and at rest")
        e.isStill = false

        // At rest nothing is stepped until the next stroke of work.
        e.set(scene([.done, .idle, .failed]), size: size)
        expect(rest() < 4 && !e.isWorking && e.nextMove == nil, "without work and questions it comes to rest for good")
        let key = e.stillKey; e.step(1 / 120)
        expect(e.stillKey == key, "at rest the picture stays the same")
        e.hovered = "h1"; e.step(1 / 120)
        expect(e.isMoving, "the pointer on a house wakes it")
        e.hovered = nil; _ = rest()
        e.set(scene([.working]), size: size)
        run(3)
        var most2 = 0.0, atRest = 0.0, atFull = 0
        for _ in 0..<2400 { e.step(1 / 60); if e.isChanging { atFull += 1 }; if !e.isMoving, !e.isWorking { atRest += 1 / 60.0 }; most2 = max(most2, e.nextMove ?? 99) }
        expect(atRest > 8 && most2 < 20, "a worker is still for a good part of the time (\(Int(atRest)) of 40 s), and moves again")
        expect(atFull == 0, "a figure at its work asks for no full rate (\(atFull) of 2400)")
        e.set(scene([.waiting]), size: size); e.step(1 / 120)
        expect(e.isChanging, "one who begins to wait does")
        run(3); expect(!e.isChanging, "and only while it comes out")

        // Fog, an empty quay, many houses.
        var fog = BandScene(); fog.isFog = true
        e.set(fog, size: size); _ = rest()
        expect(e.houses.isEmpty && e.fog.x > 0.99 && e.host.sp.there.x < 0.01, "not read: fog, and nobody")
        var none = BandScene(); none.host = 100; none.isHostGlad = true
        e.set(none, size: size); _ = rest()
        expect(e.host.sp.there.t == 1 && e.host.sp.lant.t == 0 && e.nextMove == nil, "none open: the mascot rests without a lantern")
        return (checks, failures)
    }

    /// A window for some seconds: how often it draws, and how long one picture takes.
    nonisolated static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--band-live") else { return }
        MainActor.assumeIsolated { live() }
        exit(0)
    }
    private static func live() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory); app.finishLaunching()
        let room = PageRoom(CGSize(width: 1440, height: 900))
        func map(_ n: Int, _ change: Bool = false) -> AgentsStreet {
            var s = AgentsSample.make(n, ask: "none").snapshot
            if change, let i = s.rows.firstIndex(where: { $0.tone == .working }) { s.rows[i].tone = .done; s.rows.append(s.rows.remove(at: i)) }
            return AgentsStreet(s, room: room, filter: nil, query: "")
        }
        // The time for one picture while everything moves.
        if let renderer = StreetRenderer.now() {
            for n in [8, 20] {
                let e = BandEngine(), a = map(n), b = map(n, true)
                e.set(a.scene, size: a.size); e.rest()
                e.set(b.scene, size: b.size)
                var still = StreetPicture(), movers = StreetPicture(), own: [Double] = [], gpu: [Double] = []
                for _ in 0..<60 {
                    let from = CACurrentMediaTime()
                    e.step(1 / 120)
                    e.drawStill(into: &still, scale: 2); e.drawMovers(into: &movers, scale: 2)
                    own.append(CACurrentMediaTime() - from)
                    if let made = renderer.image(street: still, movers: movers, width: Int(a.size.width * 2), height: Int(a.size.height * 2)) { gpu.append(made.seconds) }
                }
                func words(_ all: [Double]) -> String { let s = all.sorted(); return s.isEmpty ? "none" : String(format: "middle %.2f, worst %.2f ms", s[s.count / 2] * 1000, s[s.count - 1] * 1000) }
                print("\(n) agents, 1440x900 at 2x, everything moves: own \(words(own)); graphics \(words(gpu))")
            }
        }
        let view = BandLayerView(frame: NSRect(x: 0, y: 0, width: 720, height: 396)), area = NSScreen.main?.visibleFrame ?? .zero
        let window = NSWindow(contentRect: NSRect(x: area.maxX - 740, y: area.minY + 20, width: 720, height: 396), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.title = "Band check"; window.contentView = view
        window.orderFrontRegardless()
        func spin(_ seconds: Double) -> Int { let from = view.frames, end = Date().addingTimeInterval(seconds); while Date() < end { if let event = app.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { app.sendEvent(event) } }; return view.frames - from }
        func show(_ s: BandScene) { view.show(s, size: size, hovered: nil, picked: nil, isDay: false, isStill: false, hands: BandHands(pick: { print("picked \($0)") }, open: { print("opened \($0)") })) }
        show(scene([.done, .idle, .failed])); _ = spin(3)
        print("seen: \(window.occlusionState.contains(.visible)); frames in 3 s at rest: \(spin(3))")
        show(scene([.done, .failed, .idle])); print("frames in 3 s after a change: \(spin(3))")
        print("frames in 2 s after that: \(spin(2))")
        show(scene([.working, .working, .idle])); _ = spin(2); print("frames in 6 s with two at work: \(spin(6))")
        func click(_ x: Double, _ y: Double, _ n: Int) { if let e = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: x, y: 396 - y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1) { view.mouseDown(with: e) } }
        click(80, 330, 1); click(200, 330, 1); click(200, 330, 2); click(700, 60, 1)
        window.orderOut(nil); _ = spin(0.3)
        show(scene([.working, .failed, .done])); print("frames in 3 s with the window away: \(spin(3))")
    }
}
