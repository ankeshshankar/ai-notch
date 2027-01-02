import AppKit
import SwiftUI

// `AINotch --pages-bench production|usage [--shots <folder> | --film <file.mov>] [--state real] [--size 980x620] [--light]`: a picture page with made-up data in a
// window of its own on the real screen for about 20 seconds. It changes the range, the state and the search, points, presses and
// uses the keys, and prints how long the main thread worked in each turn (`DashTurns`; `--drawn` names the layers drawn anew).
// With `--shots` it takes pictures of its own window half way instead. Clicks and keys go straight to the window: the real pointer is left alone.
@MainActor enum PagesBench {
    @MainActor private final class Way: ObservableObject {
        @Published var pane = DashPane.production
        @Published var range = DashRange.day { didSet { look() } }
        @Published var span = UsageSpan.fortnight { didSet { look() } }
        @Published var measure = UsageMeasure.cost { didSet { look() } }
        @Published var only: String? { didSet { look() } }
        @Published var name = "healthy" { didSet { look() } }
        @Published var query = "" { didSet { look() } }
        @Published var production = ProductionFixture.state("healthy")
        @Published var usage = UsagePageFixture.state("normal")
        var done: [String] = []
        /// The made-up days are put together once for each name, span and measure: the app has its own at hand, so a turn is not
        /// charged for them. What is measured is what the page makes of them, and the drawing.
        private var inputs: [String: UsagePageState.Input] = [:]
        func input(_ name: String) -> UsagePageState.Input {
            let key = "\(name) \(span) \(measure)"
            var i = inputs[key] ?? UsagePageFixture.input(name, span: span, measure: measure)
            inputs[key] = i; i.query = query; i.only = only
            return i
        }
        func prepare(_ names: [String]) { for name in names { for s in UsageSpan.allCases { for m in UsageMeasure.allCases {
            inputs["\(name) \(s) \(m)"] = UsagePageFixture.input(name, span: s, measure: m)
        } } } }
        func look() {
            if pane == .production { production = ProductionFixture.state(name, range: range, query: query) } else { usage = .make(input(name)) }
        }
    }
    private struct Root: View {
        @ObservedObject var way: Way
        var body: some View {
            DashShell {
                DashBar(pane: way.pane, counts: .sample, width: $0, prompt: "", query: .constant(way.query), pick: { _ in }) { EmptyView() }
            } page: {
                Group {
                    if way.pane == .production {
                        ProductionBoard(state: way.production, range: $way.range, actions: .init(open: { _ in way.done.append("open") }, snooze: { way.done.append("snooze") }, unsnooze: { way.done.append("unsnooze") },
                                                                                                setup: { way.done.append("setup") }, retry: { way.done.append("retry") }))
                    } else if way.pane == .usage { UsageBoard(state: way.usage, span: $way.span, only: $way.only) }
                }
                .padding(.top, DK.bar)
            }
        }
    }
    /// Takes keys without being the front app's window.
    private final class Pane: NSWindow {
        override var isKeyWindow: Bool { true }
        override var canBecomeKey: Bool { true }
        override var isMainWindow: Bool { true }
        /// Where the made-up pointer stands: SwiftUI asks for it again when something under it changes its size.
        var pointer = NSPoint(x: 2, y: 2)
        override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
    }
    /// Counts the frames that came too late.
    private final class Clock: NSObject {
        var gaps: [Double] = [], last = 0.0
        @objc func tick(_ link: CADisplayLink) { if last > 0 { gaps.append(link.timestamp - last) }; last = link.timestamp }
        func clear() { gaps = []; last = 0 }
    }

    static func run(_ arguments: [String]) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        UsagePageFixture.seat()
        let shots = DashRender.option("--shots", arguments), way = Way()
        if arguments.contains("usage") { way.pane = .usage; way.name = DashRender.option("--state", arguments) ?? "normal"; way.prepare([way.name, "normal", "near"]) }
        let size = DashRender.option("--size", arguments).map { $0.split(separator: "x").compactMap { Double($0) } } ?? [1440, 900]
        let window = Pane(contentRect: NSRect(x: 0, y: 0, width: size[0], height: size[1]), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.acceptsMouseMovedEvents = true
        window.appearance = NSAppearance(named: arguments.contains("--light") ? .aqua : .darkAqua)
        let host = NSHostingView(rootView: Root(way: way))
        window.contentView = host
        window.center()
        var isCovered = false
        let watch = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { _ in MainActor.assumeIsolated { if !window.occlusionState.contains(.visible) { isCovered = true } } }
        defer { NotificationCenter.default.removeObserver(watch) }
        // Over a full-screen app too, or nothing is drawn and nothing can be measured.
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.level = .floating
        window.orderFrontRegardless()
        // The app's own events too: they tell the window that it can be seen, and only then is it drawn at the screen's pace.
        func wait(_ s: Double) { let end = Date().addingTimeInterval(s); while Date() < end { if let e = app.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { app.sendEvent(e) } } }
        let turns = DashTurns(), clock = Clock(), link = host.displayLink(target: clock, selector: #selector(Clock.tick)), period = 1 / Double(window.screen?.maximumFramesPerSecond ?? 120)
        link.add(to: .main, forMode: .common)

        func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
            guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: size[1] - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else { return }
            window.pointer = e.locationInWindow
            if type == .mouseMoved { host.mouseMoved(with: e); return }
            // Through the queue, so that it is the app's current event as a real press is.
            app.postEvent(e, atStart: true)
            if let next = app.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) { window.sendEvent(next) }
        }
        func click(_ x: Double, _ y: Double) { mouse(.mouseMoved, x, y); mouse(.leftMouseDown, x, y); wait(0.03); mouse(.leftMouseUp, x, y) }
        func key(_ code: UInt16, _ s: String) {
            for t in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code) { window.sendEvent(e) }
            }
            wait(0.05)
        }
        let right = { key(124, "\u{F703}") }, left = { key(123, "\u{F702}") }, up = { key(126, "\u{F700}") }, down = { key(125, "\u{F701}") }, enter = { key(36, "\r") }

        var shot = 0
        func go(_ name: String, _ seconds: Double = 0.75, at moments: [Double] = [0.12, 0.3, 0.9], _ begin: () -> Void) {
            turns.clear(); clock.clear()
            let from = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            begin()
            let asked = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - from) / 1e6
            guard let shots else {
                wait(seconds)
                turns.line("\(name), \(clock.gaps.count) frames, \(clock.gaps.reduce(0) { $0 + max(0, Int(($1 / period).rounded()) - 1) }) missed")
                // Not the page's own: making up the data, or the presses and keys with what they set off at once.
                if asked > 1 { print(String(format: "    asking for it took %.1f ms of the first turns", asked)) }
                return wait(0.3)
            }
            var spent = 0.0
            for m in moments {
                wait(m - spent); spent = m; shot += 1
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l\(window.windowNumber)", "\(shots)/\(String(format: "%02d", shot))-\(name.replacingOccurrences(of: " ", with: "-"))-\(Int(m * 1000)).png"]
                try? p.run(); p.waitUntilExit()
            }
            wait(0.5)
        }
        wait(1.5)
        print("pages-bench \(way.pane): \(window.screen.map { "\($0.maximumFramesPerSecond) Hz" } ?? "no screen"), \(Int(size[0]))x\(Int(size[1])) pt at \(window.backingScaleFactor)x, seen \(window.occlusionState.contains(.visible))")
        let w = size[0], k = size[1] / 900
        if let film = DashRender.option("--film", arguments) {
            // Usage opened from another page, three times, and back: what the screen showed of the window.
            way.pane = .production; wait(1)
            let p = Process(), f = window.frame, top = (NSScreen.screens.first?.frame.maxY ?? f.maxY) - f.maxY
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-v", "-V", "9", "-R\(Int(f.minX)),\(Int(top)),\(Int(f.width)),\(Int(f.height))", film]
            try? p.run(); wait(2)
            for _ in 0..<3 { way.pane = .usage; wait(1.2); way.pane = .production; wait(0.8) }
            while p.isRunning { wait(0.1) }
            print("filmed, exit \(p.terminationStatus)"); return p.terminationStatus
        }
        // The bar has the focus first; the search field would keep it, so the keys come before anything else.
        let steps: [(String, [() -> Void])] = way.pane == .production ? [("the range", [right]), ("the bars", [left, left]), ("the floors", [down, down])]
            : [("the tools", [right, left]), ("the range", [right]), ("the days", [left, right, up, up]), ("the chats", [down, down]), ("the repositories", [down, enter])]
        for (name, keys) in steps { go("keys on \(name)", 0.4, at: [0.8]) { window.selectNextKeyView(nil); wait(0.05); keys.forEach { $0() } } }
        window.makeFirstResponder(nil)
        way.range = .day; way.span = .fortnight; wait(1)
        if way.pane == .production {
            go("seven days") { way.range = .week }
            go("thirty days") { way.range = .month }
            go("back to a day") { way.range = .day }
            go("turn back half way", 1) { way.range = .week; wait(0.2); way.range = .day }
            go("an alert") { way.name = "alert" }
            go("the alert is over") { way.name = "healthy" }
            go("search") { way.query = "parcel" }
            go("search ends") { way.query = "" }
            go("the pointer moves along the bars", 0.7, at: [0.1]) { for i in 0..<40 { mouse(.mouseMoved, w * 0.06 + Double(i) * w * 0.017, 535 * k); wait(0.012) } }
            go("the pointer on a floor", 0.4, at: [0.3]) { mouse(.mouseMoved, w * 0.94, 430 * k) }
            go("the pointer on the range", 0.4, at: [0.05, 0.3]) { mouse(.mouseMoved, 110, 336 * k) }
            go("press seven days", 0.8, at: [0.2, 0.8]) { click(222, 336 * k) }
            mouse(.mouseMoved, 700, 300); way.range = .day; wait(0.8)
            way.name = "alert"; wait(1)
            click(104, 203); click(371, 203); wait(0.3)
            go("press a floor", 0.6, at: [0.5]) { click(w * 0.94, 430 * k) }
        } else {
            go("thirty days") { way.span = .month }
            go("this year") { way.span = .year }
            go("back to fourteen") { way.span = .fortnight }
            go("tokens") { way.measure = .tokens }
            go("cost") { way.measure = .cost }
            go("turn back half way", 1) { way.span = .month; wait(0.2); way.span = .fortnight }
            go("nearly used up") { way.name = "near" }
            go("back to normal") { way.name = "normal" }
            go("search") { way.query = "parcel" }
            go("search ends") { way.query = "" }
            // Everything stands lower with more accounts.
            let room = PageRoom(CGSize(width: size[0], height: size[1])), place = UsagePlace(room, way.usage), row = place.chips + UsagePlace.chip(room) / 2, lists = place.ground + room.pick(5, 6) + room.pick(19, 10) + room.pick(29, 21)
            let column = UsageBoard.column(room), third = { (n: CGFloat) in room.pad + n * (column.width + column.gap) + 60 }
            go("the pointer moves along the days", 0.7, at: [0.1]) { for i in 0..<40 { mouse(.mouseMoved, w * 0.08 + Double(i) * w * 0.0215, 500 * k); wait(0.012) } }
            go("the pointer on a chat", 0.4, at: [0.3]) { mouse(.mouseMoved, w * 0.1, 670 * k) }
            go("the pointer on a limit", 0.4, at: [0.3]) { mouse(.mouseMoved, place.left + 200, place.bands + 8) }
            go("the pointer on the range", 0.4, at: [0.05, 0.3]) { mouse(.mouseMoved, place.x1 - 30, row) }
            go("press thirty days", 0.8, at: [0.2, 0.8]) { click(place.x1 - 180, row) }
            mouse(.mouseMoved, 700, 300); way.span = .fortnight; wait(0.8)
            go("press a repository", 0.6, at: [0.5]) { click(third(1), lists + 13) }
            mouse(.mouseMoved, 700, 300)
            go("press Codex alone", 0.9, at: [0.2, 0.9]) { way.only = "Codex" }
            go("press all tools", 0.9) { way.only = nil }
        }
        mouse(.mouseMoved, 2, 2)
        print("actions asked for: \(way.done.isEmpty ? "none" : way.done.joined(separator: ", ")), first responder \(window.firstResponder.map { "\(type(of: $0))" } ?? "none")")
        guard shots == nil else { print("\(shot) pictures"); return 0 }
        link.isPaused = true; wait(1); turns.clear()
        let cpu = StudioBench.cpuSeconds()
        wait(4)
        if isCovered { print("something covered the window meanwhile: the numbers mean little") }
        print(String(format: "at rest: main thread woke %d times in 4 s, processor %.2f%% of one core", turns.take().count, (StudioBench.cpuSeconds() - cpu) * 25))
        return 0
    }
}
