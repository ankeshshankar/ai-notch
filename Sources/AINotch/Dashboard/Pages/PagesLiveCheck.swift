import AppKit
import DashCore
import SwiftUI

/// Agents, Branches, Pull requests and a pull request's own page inside the whole window frame, used as a person does:
/// real mouse and key events through the window, and what VoiceOver is told. The window is on the screen but not
/// to be seen, lets every click through and never takes the focus. `AINotch --pages-live-check [--size 980x620] [--tree]`; `--tree` prints every element VoiceOver finds.
@MainActor enum PagesLiveCheck {
    nonisolated static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--pages-live-check") else { return }
        exit(MainActor.assumeIsolated {
            let sides = DashRender.option("--size", arguments).map { $0.split(separator: "x").compactMap { Double($0) } } ?? []
            if sides.count == 2 { size = CGSize(width: sides[0], height: sides[1]) }
            return run(tree: arguments.contains("--tree"))
        })
    }

    /// The window every page is checked in.
    private static var size = CGSize(width: 1440, height: 900)

    /// The window counts as the key one, so the pointer, the keys and the focus work without taking them from anyone.
    final class Window: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        /// Also wider than the screen it is on.
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
        /// Where the made-up pointer stands: SwiftUI asks for it again when something under it changes. Outside the window until it is moved. Nil: the real one.
        var pointer: NSPoint? = NSPoint(x: -40, y: -40)
        override var mouseLocationOutsideOfEventStream: NSPoint { pointer ?? super.mouseLocationOutsideOfEventStream }
    }

    /// The frame around a page, with the bar's choices working.
    private struct Frame<Page: View>: View {
        let pane: DashPane
        @State var look = AgentsLook.list
        @State var query = ""
        @ViewBuilder let page: (AgentsLook, String) -> Page
        var body: some View {
            DashShell {
                DashBar(pane: pane, counts: .sample, width: $0, prompt: DashBarWords.prompt(pane), query: $query, pick: { _ in }) {
                    if pane == .agents { AgentsLookSwitch(look: $look) }
                }
            } page: { page(look, query).padding(.top, DK.bar) }
        }
    }

    struct Item { var role: String, label: String, value: String, help: String, isOn: Bool, frame: CGRect, item: NSObject }

    /// The page hears the made-up pointer only. AppKit tells it where the user's own one is, in this window too, which would take the made-up one away.
    private final class Page<Root: View>: NSHostingView<Root> {
        override func mouseEntered(with e: NSEvent) { if PagesLiveCheck.isPointing { super.mouseEntered(with: e) } }
        override func mouseMoved(with e: NSEvent) { if PagesLiveCheck.isPointing { super.mouseMoved(with: e) } }
        override func mouseExited(with e: NSEvent) { if PagesLiveCheck.isPointing { super.mouseExited(with: e) } }
    }
    private static var isPointing = false

    /// One page in its window.
    @MainActor final class Stage {
        let window: Window, size: CGSize
        init<V: View>(_ view: V, _ asked: CGSize? = nil) {
            let size = asked ?? PagesLiveCheck.size
            self.size = size
            let area = NSScreen.main?.frame ?? .zero, place = NSRect(x: area.minX, y: area.minY, width: size.width, height: size.height)
            window = Window(contentRect: place, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            DashboardController.configure(window)
            let host = Page(rootView: view)
            host.sizingOptions = []; host.safeAreaRegions = []
            window.contentView = host
            window.setFrame(place, display: true)
            // Seen by nobody and in nobody's way, but on the screen: gestures and movements only go on in a window that is.
            window.alphaValue = 0.004; window.ignoresMouseEvents = true; window.hasShadow = false
            // Over the user's windows and on every desktop: one they bring to the front would cover it, and a covered page hears nothing.
            window.level = .statusBar; window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.orderFrontRegardless()
            settle(12)
        }
        func settle(_ n: Int = 8) { for _ in 0..<n { window.contentView?.layoutSubtreeIfNeeded(); Self.spin(0.04) } }
        static func spin(_ seconds: Double) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                guard let e = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) else { continue }
                // Where the user's own pointer is, is not for the page: SwiftUI would follow that one.
                if ![.mouseMoved, .mouseEntered, .mouseExited, .cursorUpdate].contains(e.type) { NSApp.sendEvent(e) }
            }
        }
        func close() { window.orderOut(nil); window.close() }

        /// By way of the queue, so that it is the app's current event, as a real one is: SwiftUI looks at that one too, and it would be whatever the user did last.
        private static func current(_ e: NSEvent) -> NSEvent {
            NSApp.postEvent(e, atStart: true)
            // The user's own moves may stand in the queue too; those are for nobody here.
            for _ in 0..<50 { if let next = NSApp.nextEvent(matching: NSEvent.EventTypeMask(type: e.type), until: nil, inMode: .default, dequeue: true), next.windowNumber == e.windowNumber, next.locationInWindow == e.locationInWindow { return next } }
            return e
        }
        /// From the window's top left corner, as the pages count.
        private func send(_ type: NSEvent.EventType, _ p: CGPoint, _ clicks: Int) {
            if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: size.height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseDown ? 1 : 0) { window.sendEvent(Self.current(e)) }
        }
        func click(_ p: CGPoint, _ times: Int = 1) {
            for n in 1...times { send(.leftMouseDown, p, n); Self.spin(0.03); send(.leftMouseUp, p, n); Self.spin(0.03) }
            // Longer than the double click's time: the next click is a new one.
            settle(Int(NSEvent.doubleClickInterval / 0.04) + 4)
        }
        /// `heard`: out of the window and in again until the page shows it. A page that lays itself out anew at the wrong moment forgets that a pointer is in it.
        func move(_ p: CGPoint, until heard: () -> Bool) { for _ in 0..<4 { move(p); if heard() { return }; point(NSPoint(x: -40, y: -40)) } }
        /// A made-up pointer on the page.
        func move(_ p: CGPoint) {
            // A few small steps, as a hand makes.
            for step in [3.0, 2, 1, 0] { point(NSPoint(x: p.x - step, y: size.height - p.y)); Self.spin(0.03) }
            settle()
        }
        /// Told to the views that watch the pointer. AppKit would tell them only once the real pointer has come into the window.
        /// The event is a move each time: SwiftUI asks one that says "entered" for a tracking area, which cannot be given to a made-up one.
        private func point(_ p: NSPoint) {
            window.pointer = p
            guard let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0).map(Self.current) else { return }
            func tell(_ v: NSView) {
                v.subviews.forEach(tell)
                for a in v.trackingAreas where a.owner === v && a.options.contains(.mouseEnteredAndExited) {
                    let isIn = (a.options.contains(.inVisibleRect) ? v.visibleRect : a.rect).contains(v.convert(p, from: nil)), was = under.contains(ObjectIdentifier(v))
                    if isIn, !was { under.insert(ObjectIdentifier(v)); v.mouseEntered(with: e) }
                    if isIn, a.options.contains(.mouseMoved) { v.mouseMoved(with: e) }
                    if !isIn, was { under.remove(ObjectIdentifier(v)); v.mouseExited(with: e) }
                }
            }
            PagesLiveCheck.isPointing = true; defer { PagesLiveCheck.isPointing = false }
            if let view = window.contentView { tell(view) }
        }
        private var under = Set<ObjectIdentifier>()
        /// A click that comes through the app's own queue, so that it is the app's current event, as a real one is.
        func realClick(_ p: CGPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: size.height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) { NSApp.postEvent(e, atStart: false) }
                Self.spin(0.05)
            }
            settle(Int(NSEvent.doubleClickInterval / 0.04) + 4)
        }
        /// How bright the window is at a point, 0 to 1.
        func light(_ p: CGPoint) -> CGFloat {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return -1 }
            view.cacheDisplay(in: view.bounds, to: rep)
            let k = CGFloat(rep.pixelsWide) / view.bounds.width
            guard let c = rep.colorAt(x: Int(p.x * k), y: Int(p.y * k))?.usingColorSpace(.sRGB) else { return -1 }
            return (c.redComponent + c.greenComponent + c.blueComponent) / 3
        }
        /// A key that stays down: the press and the repeats the keyboard sends, each the app's current event.
        func hold(_ code: UInt16, _ characters: String, repeats: Int = 6) {
            func send(_ type: NSEvent.EventType, _ isRepeat: Bool) {
                guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: isRepeat, keyCode: code) else { return }
                let now = Self.current(e)
                if type == .keyUp || !window.performKeyEquivalent(with: now) { window.sendEvent(now) }
                Self.spin(0.04)
            }
            send(.keyDown, false)
            for _ in 0..<repeats { send(.keyDown, true) }
            send(.keyUp, false)
            settle()
        }
        func press(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { continue }
                if type == .keyDown, window.performKeyEquivalent(with: e) { break }
                window.sendEvent(e)
            }
            settle()
        }
        /// To the next part of the page. The key itself goes by way of the application, which is not in front here.
        func tab() { window.selectNextKeyView(nil); settle() }
        func up() { press(126, "\u{F700}", [.numericPad, .function]) }
        func down() { press(125, "\u{F701}", [.numericPad, .function]) }
        func right() { press(124, "\u{F703}", [.numericPad, .function]) }
        func enter() { press(36, "\r") }
        func escape() { press(53, "\u{1B}") }

        /// Every list that scrolls, and where it stands.
        var lists: [(view: NSScrollView, frame: CGRect)] {
            func all(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(all) }
            return window.contentView.map(all)?.map { v in
                let f = v.convert(v.bounds, to: nil)
                return (v, CGRect(x: f.minX, y: size.height - f.maxY, width: f.width, height: f.height))
            } ?? []
        }
        /// Scrolls the list under a point to its end.
        func scrollDown(at p: CGPoint) {
            guard let list = lists.first(where: { $0.frame.contains(p) })?.view, let page = list.documentView else { return }
            let far = max(0, page.bounds.height - list.contentView.bounds.height)
            list.contentView.scroll(to: NSPoint(x: 0, y: page.isFlipped ? far : 0)); list.reflectScrolledClipView(list.contentView); settle()
        }

        var band: BandLayerView? {
            func find(_ v: NSView) -> BandLayerView? { v as? BandLayerView ?? v.subviews.lazy.compactMap(find).first }
            return window.contentView.flatMap(find)
        }
        /// The words that fly on the map, the first of them that has a way to go.
        var pill: BranchPillFace.Face? {
            func find(_ v: NSView) -> BranchPillFace.Face? { (v as? BranchPillFace.Face).flatMap { $0.way != 0 ? $0 : nil } ?? v.subviews.lazy.compactMap(find).first }
            return window.contentView.flatMap(find)
        }
        /// How far those words are under their own place now, as the screen shows them.
        func gone(_ face: BranchPillFace.Face) -> Double? {
            guard let root = window.contentView?.layer?.presentation(), let own = face.layer?.presentation(), let shown = face.pill.layer?.presentation(), let top = band?.layer?.presentation() else { return nil }
            func y(_ l: CALayer) -> Double { Double(l.convert(CGPoint(x: l.bounds.midX, y: l.bounds.midY), to: root).y) }
            // Whatever way the layers count: the picture is over the map.
            return (y(shown) - y(own)) * (y(own) > y(top) ? 1 : -1)
        }
        /// The middle of a house or a parcel, near the ground.
        func house(_ id: String) -> CGPoint? {
            guard let band else { return nil }
            if let p = band.engine.parcels.first(where: { $0.data.id == id }) { return CGPoint(x: p.x.x, y: Double(DK.bar) + p.y.x - 3.5 * p.z.x) }
            return band.engine.houses.first { $0.data.id == id }.map { CGPoint(x: $0.x.x, y: Double(DK.bar) + band.engine.size.quay - 14) }
        }
        func hover(_ p: CGPoint) {
            guard let band, let e = NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: p.x, y: size.height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
            band.mouseMoved(with: e); settle()
        }

        /// What VoiceOver finds, in its order.
        func tree() -> [Item] {
            var out: [Item] = []
            func get(_ item: NSObject, _ name: String) -> Any? { let s = NSSelectorFromString(name); return item.responds(to: s) ? item.perform(s)?.takeUnretainedValue() : nil }
            func words(_ item: NSObject, _ name: String) -> String { get(item, name) as? String ?? (get(item, name) as? NSAttributedString)?.string ?? "" }
            func walk(_ item: NSObject, _ depth: Int) {
                guard depth < 60 else { return }
                let role = words(item, "accessibilityRole"), title = words(item, "accessibilityTitle"), label = words(item, "accessibilityLabel")
                var frame = (item as? any NSAccessibilityElementProtocol)?.accessibilityFrame() ?? .zero
                frame = CGRect(x: frame.minX - window.frame.minX, y: window.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
                let picked = NSSelectorFromString("isAccessibilitySelected"), isOn = item.responds(to: picked) && unsafeBitCast(item.method(for: picked), to: (@convention(c) (NSObject, Selector) -> Bool).self)(item, picked)
                out.append(Item(role: role, label: label.isEmpty ? title : label, value: [words(item, "accessibilityValue"), words(item, "accessibilityValueDescription")].first { !$0.isEmpty } ?? "", help: words(item, "accessibilityHelp"), isOn: isOn, frame: frame, item: item))
                for child in get(item, "accessibilityChildren") as? [NSObject] ?? [] { walk(child, depth + 1) }
            }
            if let view = window.contentView { walk(view, 0) }
            return out
        }
        /// `under`: further down than this; the bar over a page has counts of its own.
        func find(_ role: String, _ words: String, under y: CGFloat = -1) -> Item? { tree().first { $0.role == role && $0.frame.minY > y && ($0.label.contains(words) || $0.value.contains(words)) } }
    }

    /// Never the front app: in this process it only believes it is, else a page waits forever for a second click.
    static func begin() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        if let asked = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive)) { method_setImplementation(asked, imp_implementationWithBlock({ _ in true } as @convention(block) (AnyObject) -> Bool)) }
        // Nor does the user's pointer count, wherever it is asked for, while a window has a made-up one.
        guard !isBegun, let real = class_getClassMethod(NSEvent.self, #selector(getter: NSEvent.mouseLocation)) else { return }
        isBegun = true
        typealias Where = @convention(c) (AnyObject, Selector) -> NSPoint
        let name = #selector(getter: NSEvent.mouseLocation), old = unsafeBitCast(method_getImplementation(real), to: Where.self)
        let made: @convention(block) (AnyObject) -> NSPoint = { from in
            MainActor.assumeIsolated { NSApp.windows.lazy.compactMap { w in (w as? Window)?.pointer.map { w.convertPoint(toScreen: $0) } }.first } ?? old(from, name)
        }
        method_setImplementation(real, imp_implementationWithBlock(made))
    }
    private static var isBegun = false

    static func run(tree isPrinted: Bool) -> Int32 {
        begin()
        let app = NSApplication.shared
        // SwiftUI makes its tree only when someone listens.
        app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: "AXEnhancedUserInterface")
        var checks = 0, failures = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        func show(_ name: String, _ stage: Stage) {
            guard isPrinted else { return }
            print("== \(name)")
            for i in stage.tree() where !i.role.isEmpty { print("\(i.role)|\(i.label)|\(i.value)|\(i.help.replacingOccurrences(of: "\n", with: " / "))|\(i.isOn ? "on" : "")|\(Int(i.frame.minX)),\(Int(i.frame.minY)) \(Int(i.frame.width))x\(Int(i.frame.height))") }
        }
        agents(expect, show)
        branches(expect, show)
        chats(expect, show)
        pullRequests(expect, show)
        ownPage(expect, show)
        bar(expect)
        print("pages-live-check: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }

    typealias Say = (Bool, String) -> Void

    /// The pages in the bar: a click opens one and leaves no ring around it; the arrow keys go on from there, with a ring.
    private static func bar(_ expect: Say) {
        final class Picked: ObservableObject { @Published var tab = DashTab.agents }
        struct Host: View {
            @ObservedObject var picked: Picked
            var body: some View { DashNav(tab: picked.tab, counts: .sample, width: PagesLiveCheck.size.width, pick: { picked.tab = $0 }).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(.black) }
        }
        let picked = Picked(), stage = Stage(Host(picked: picked))
        func at(_ t: DashTab, _ y: CGFloat) -> CGPoint { CGPoint(x: DashShellSize.middle(t, size.width), y: y) }
        // The ring's upper edge is 3 to 5 points down.
        func ring(_ t: DashTab) -> CGFloat { stage.light(at(t, 4)) }
        stage.realClick(at(.releases, 30))
        expect(picked.tab == .releases, "Bar: a click opens a page (\(picked.tab))")
        expect(ring(.releases) < 0.1, "Bar: a click leaves no ring (\(ring(.releases)))")
        stage.right()
        expect(picked.tab == .production, "Bar: the arrow keys go on from the page clicked (\(picked.tab))")
        expect(ring(.production) > 0.3, "Bar: with the arrow keys there is a ring (\(ring(.production)))")
        stage.close()
    }

    private static func agents(_ expect: Say, _ show: (String, Stage) -> Void) {
        var opened: [String] = [], answers: [String] = []
        var acts = AgentsActions()
        acts.open = { opened.append($0) }; acts.answer = { id, decision, _ in answers.append("\(id) \(decision)") }
        let sample = AgentsSample.make(8), page = AgentsPageModel(sample, actions: acts), rows = page.snapshot.rows
        let stage = Stage(Frame(pane: .agents) { look, query in AgentsContent(page: page, look: look, query: query) })
        show("Agents", stage)
        func row(_ i: Int) -> CGPoint { stage.find("AXButton", rows[i].name + ", ").map { CGPoint(x: $0.frame.minX + 300, y: $0.frame.midY) } ?? .zero }

        // The picture: the pointer, a click, a double click.
        if let house = stage.house(rows[3].id) {
            stage.hover(house)
            expect(stage.band?.engine.hovered == rows[3].id, "Agents: the pointer on a house lights it")
            stage.hover(CGPoint(x: house.x, y: 120))
            expect(stage.band?.engine.hovered == nil, "Agents: away from it the light goes")
            stage.click(house)
            expect(page.selected?.id == rows[3].id && opened.isEmpty, "Agents: a click on a house picks its agent, and opens nothing")
            expect(stage.find("AXHeading", rows[3].name) != nil, "Agents: its details stand at the right")
            stage.click(house, 2)
            expect(opened == [rows[3].id], "Agents: a double click on a house opens the chat once (\(opened.count))")
        } else { expect(false, "Agents: the houses are there") }

        // The list: a click, the keys, a double click.
        opened = []
        stage.click(row(1))
        expect(page.selected?.id == rows[1].id && opened.isEmpty, "Agents: a click on a row picks it")
        stage.down()
        expect(page.selected?.id == rows[2].id, "Agents: arrow down goes to the next one")
        stage.up(); stage.up()
        expect(page.selected?.id == rows[0].id, "Agents: arrow up goes back")
        stage.up()
        expect(page.selected?.id == rows[0].id, "Agents: and stops at the first")
        for _ in 0..<12 { stage.down() }
        expect(page.selected?.id == rows.last?.id, "Agents: and at the last")
        stage.enter()
        expect(opened == [rows.last?.id ?? ""], "Agents: Return opens the chat")
        stage.escape()
        expect(page.selected?.id == rows.last?.id && opened.count == 1, "Agents: Escape changes nothing on the page")

        // The counts on the planks are filters.
        func shown() -> [String] { let names = stage.tree().filter { $0.role == "AXButton" && $0.label.contains(", whole chat") }.map(\.label); return rows.filter { r in names.contains { $0.hasPrefix(r.name + ", ") } }.map(\.id) }
        let running = rows.filter { $0.tone == .working }
        for _ in 0..<12 { stage.up() }
        if let chip = stage.find("AXButton", "\(running.count) running", under: DashShellSize.bar) {
            stage.click(CGPoint(x: chip.frame.midX, y: chip.frame.midY))
            expect(shown() == running.map(\.id), "Agents: a count shows only those (\(shown().count) of \(running.count))")
            expect(stage.find("AXButton", "\(running.count) running", under: DashShellSize.bar)?.isOn == true, "Agents: VoiceOver says which count is chosen")
            stage.click(CGPoint(x: chip.frame.midX, y: chip.frame.midY))
            expect(shown().count == rows.count, "Agents: again shows all (\(shown().count))")
        } else { expect(false, "Agents: the counts are there") }

        // Answers: one click is one answer. That a second one, or one too early, does nothing is the approval centre's
        // part (AgentsPageCheck asks the centre itself).
        if let deny = stage.find("AXButton", "Deny") {
            stage.click(CGPoint(x: deny.frame.midX, y: deny.frame.midY))
            expect(answers.count == 1 && answers[0].contains("deny"), "Agents: Deny answers once (\(answers))")
        } else { expect(false, "Agents: the question has its buttons") }
        spoken(stage, "Agents", expect, [("AXHeading", "Update the stage data?"), ("AXButton", "Allow once"), ("AXImage", "A street with a house for each agent"), ("AXGroup", "Agents"), ("AXMenuButton", "Actions for"), ("AXButton", "Open chat")])
        stage.close()
    }

    private static func branches(_ expect: Say, _ show: (String, Stage) -> Void) {
        var opened: [String] = [], acts = AgentsActions()
        acts.open = { opened.append($0) }
        let run = BranchesSample.run(17), now = BranchesSample.zero + 900, model = BranchesModel(sample: run, chat: BranchesSample.chat, now: now)
        let page = AgentsPageModel(BranchesSample.page(run, now: now, withPrompt: true), actions: acts), lanes = BranchesLanes(sample: model)
        let stage = Stage(Frame(pane: .agents, look: .branches) { look, _ in AgentsContent(page: page, branches: lanes, look: look) })
        show("Branches", stage)
        // On opening: who waits for you and who looks stuck, each with its button, and no row cut by an edge.
        if let map = stage.lists.max(by: { $0.frame.height * $0.frame.width < $1.frame.height * $1.frame.width })?.frame {
            func isWhole(_ i: Item?) -> Bool { i.map { $0.frame.minY >= map.minY - 1 && $0.frame.maxY <= map.maxY + 1 } ?? false }
            func shown(_ i: Item) -> Double { BranchRows.shown(i.frame.midY - map.minY, from: 0, room: map.height) }
            func rows() -> [Item] { stage.tree().filter { i in i.role == "AXButton" && abs(i.frame.height - 40) < 1 && run.agents.values.contains { i.label.hasPrefix($0.name + ", ") } } }
            for words in ["Phone checker, ", "See why: Phone checker", "Stage data, ", "Answer: Stage data"] { expect(isWhole(stage.find("AXButton", words)), "Branches: \"\(words)\" is in view on opening") }
            let first = rows(), half = first.filter { shown($0) > 0 && shown($0) < 1 }, hidden = first.filter { shown($0) < 0.5 }, under = hidden.filter { $0.frame.midY > map.midY }
            expect(first.count > 4 && half.isEmpty, "Branches: no row is half gone on opening (\(first.count) rows, \(half.count) half)")
            let below = stage.find("AXButton", "more below"), above = stage.find("AXButton", "more above")
            expect(below?.label == (under.isEmpty ? nil : "\(under.count) more below") && above?.label == (hidden.count == under.count ? nil : "\(hidden.count - under.count) more above"), "Branches: what is hidden is said (\(hidden.count - under.count) above, \(under.count) below; \(above?.label ?? "-"), \(below?.label ?? "-"))")
            if let below, let next = under.min(by: { $0.frame.midY < $1.frame.midY }) {
                stage.click(CGPoint(x: below.frame.midX, y: below.frame.midY)); stage.settle(12)
                expect(isWhole(stage.tree().first { $0.role == "AXButton" && $0.label == next.label }), "Branches: a click on it brings the next one into view")
                expect(stage.find("AXButton", "more below")?.label != below.label, "Branches: and says what is hidden from there")
            }
        } else { expect(false, "Branches: the map is there") }
        if let house = stage.house("phone") {
            stage.hover(house)
            expect(stage.band?.engine.hovered == "phone", "Branches: the pointer on a house lights it")
            stage.click(house)
            expect(model.selected == "phone", "Branches: a click on a house opens its agent")
            stage.escape()
            expect(model.selected == nil, "Branches: Escape closes it")
        } else { expect(false, "Branches: the houses are there") }
        if let name = stage.find("AXButton", "Phone checker, ") {
            stage.click(CGPoint(x: name.frame.minX + 30, y: name.frame.midY - 9))
            expect(model.selected == "phone", "Branches: a click on a name opens it")
            let answer = stage.find("AXButton", "Answer: Stage data")
            expect(answer != nil, "Branches: what needs you keeps its button while another one is opened")
            stage.escape()
        } else { expect(false, "Branches: the names are there") }
        if let chip = stage.find("AXButton", "5 working") {
            stage.click(CGPoint(x: chip.frame.midX, y: chip.frame.midY))
            expect(model.filter == .working && stage.find("AXButton", "5 working")?.isOn == true, "Branches: a count on the planks chooses those")
            stage.click(CGPoint(x: chip.frame.midX, y: chip.frame.midY))
            expect(model.filter == nil, "Branches: again lets go")
        } else { expect(false, "Branches: the counts are there") }
        // In the replay, words fly from the line that starts an agent to its own, or back: the layer goes, nothing is painted anew.
        model.play()
        var isSeen = false
        for _ in 0..<600 where !isSeen {
            Stage.spin(0.02)
            guard let face = stage.pill, face.pill.layer?.animation(forKey: BranchPillFace.Face.key) != nil, let gone = stage.gone(face) else { continue }
            isSeen = true
            let first = gone / face.way
            Stage.spin(BranchesModel.pillTime * 0.5)
            let middle = (stage.gone(face) ?? 0) / face.way
            expect(first > 0.85 && first < 1.02 && middle > 0.02 && middle < 0.7, "Branches: words start at the other line and come nearer (\(String(format: "%.2f, %.2f", first, middle)) of the way left)")
        }
        expect(isSeen, "Branches: words fly in the replay")
        let isGoing = DashPulse.shared.isOn
        model.goLive(); stage.settle(); Stage.spin(BranchEase.time + 0.2)
        expect(isGoing && !DashPulse.shared.isOn, "Branches: the replay has its steps, and at rest there are none")
        if let list = stage.find("AXButton", "List") {
            stage.click(CGPoint(x: list.frame.midX, y: list.frame.midY))
            expect(stage.find("AXButton", "Open chat") != nil && stage.find("AXSlider", "Time") == nil, "Branches: List in the bar goes back to the list")
        } else { expect(false, "Branches: the bar has List") }
        stage.close()
    }

    /// Six chats, a lane for each: those the lower edge hides are said, and the words lead there.
    private static func chats(_ expect: Say, _ show: (String, Stage) -> Void) {
        let lanes = BranchesSample.lanes(17, chats: 6, isMany: true), now = BranchesSample.zero + 900
        let page = AgentsPageModel(BranchesSample.page(BranchesSample.run(17), now: now, withPrompt: true, chats: 6))
        // A window a little lower than the others: in the lowest one the way to the last chat then also hides the first.
        let stage = Stage(Frame(pane: .agents, look: .branches) { look, _ in AgentsContent(page: page, branches: lanes, look: look) }, CGSize(width: size.width, height: size.height - 14))
        show("Six chats", stage)
        guard let map = stage.lists.max(by: { $0.frame.height * $0.frame.width < $1.frame.height * $1.frame.width })?.frame else { return expect(false, "Six chats: the lanes are there") }
        func names() -> [Item] { stage.tree().filter { $0.role == "AXButton" && $0.help == "Opens this chat full size" }.sorted { $0.frame.midY < $1.frame.midY } }
        /// Folded ones: their middle is 8 under the middle of the name.
        func under() -> [Item] { names().dropFirst().filter { BranchRows.shown($0.frame.midY + 8 - map.minY, from: 0, room: map.height) < 0.5 && $0.frame.midY > map.midY } }
        func over() -> [Item] { names().filter { BranchRows.shown($0.frame.midY + 8 - map.minY, from: 0, room: map.height) < 0.5 && $0.frame.midY < map.midY } }
        let first = under(), below = stage.find("AXButton", "more below")
        expect(names().count == 6 && below?.label == (first.isEmpty ? nil : "\(first.count) more below"), "Six chats: what is hidden is said (\(first.count) below; \(below?.label ?? "-"))")
        expect(stage.find("AXButton", " above") == nil, "Six chats: nothing is above on opening")
        if let below {
            stage.click(CGPoint(x: below.frame.midX, y: below.frame.midY)); stage.settle(12)
            expect(under().isEmpty && stage.find("AXButton", "more below") == nil, "Six chats: a click on it brings them into view (\(under().count), \(stage.find("AXButton", "more below")?.label ?? "-"))")
            let above = stage.find("AXButton", " above")
            // "1 more above", or "1 needs you above".
            expect(above.map { $0.label.hasPrefix("\(over().count) ") && $0.label.hasSuffix(" above") } ?? over().isEmpty, "Six chats: and says what is hidden above then (\(over().count) above; \(above?.label ?? "-"))")
            expect(size.height > 700 || above != nil, "Six chats: in the lowest window there is a way back up to check")
            if let above {
                stage.click(CGPoint(x: above.frame.midX, y: above.frame.midY)); stage.settle(12)
                expect(stage.find("AXButton", " above") == nil && stage.find("AXButton", "more below")?.label == below.label, "Six chats: and back (\(above.label), then \(stage.find("AXButton", " above")?.label ?? "-"), \(stage.find("AXButton", "more below")?.label ?? "-"))")
            }
        }
        lanes.play(); Stage.spin(0.5)
        let isGoing = DashPulse.shared.isOn && lanes.at > lanes.shown.start
        lanes.goLive(); stage.settle(); Stage.spin(BranchEase.time + 0.2)
        expect(isGoing && !DashPulse.shared.isOn, "Six chats: the replay has its steps, and at rest there are none")
        stage.close()
    }

    private static func pullRequests(_ expect: Say, _ show: (String, Stage) -> Void) {
        var opened: [String] = [], muted: [String] = [], links: [URL] = [], acts = PullRequestsActions()
        acts.open = { opened.append($0) }; acts.mute = { muted.append($0) }; acts.log = { links.append($0) }
        let state = PullRequestsFixture.state("normal"), d = state.data
        let stage = Stage(Frame(pane: .pullRequests) { _, query in PullRequestsBoard(state: PullRequestsFixture.state("normal", query: query), actions: acts) })
        show("Pull requests", stage)
        func click(_ role: String, _ words: String, _ x: CGFloat = 0.3) -> Bool {
            guard let i = stage.find(role, words) else { return false }
            stage.click(CGPoint(x: i.frame.minX + i.frame.width * x, y: i.frame.midY)); return true
        }
        if let first = d.review.first, let parcel = stage.house(first.id) {
            stage.hover(parcel)
            expect(stage.band?.engine.hovered == first.id, "Pull requests: the pointer on a parcel lights it")
            stage.click(parcel)
            expect(opened == [first.id], "Pull requests: a click on a parcel opens it (\(opened.count))")
            opened = []
            expect(click("AXButton", first.pr.title + ", ") && opened == [first.id], "Pull requests: a click on a row opens it")
        } else { expect(false, "Pull requests: the parcels are there") }
        // Each row can be muted by VoiceOver too, and the row that is asked is the one that is muted.
        func mute(_ words: String) -> Bool {
            // Asked by its name: a SwiftUI element answers this without being an `NSAccessibilityProtocol`.
            let ask = NSSelectorFromString("accessibilityCustomActions")
            guard let item = stage.find("AXButton", words)?.item, item.responds(to: ask),
                  let act = (item.perform(ask)?.takeUnretainedValue() as? [NSAccessibilityCustomAction])?.first(where: { $0.name == "Mute notifications" }) else { return false }
            if let handler = act.handler { return handler() }
            guard let target = act.target as? NSObject, let what = act.selector else { return false }
            _ = target.perform(what, with: act)
            return true
        }
        for (id, title) in [(d.failed.first?.id, d.failed.first?.title), (d.review.first?.id, d.review.first?.pr.title), (d.inReview.first?.id, d.inReview.first?.title)] {
            guard let id, let title else { expect(false, "Pull requests: a row of each kind"); continue }
            muted = []
            expect(mute(title + ", ") && muted == [id], "Pull requests: \u{201C}\(title)\u{201D} can be muted from its row (\(muted))")
        }
        // Each one to review says so, and nothing else does.
        let offers = stage.tree().filter { $0.role == "AXButton" && $0.label.hasPrefix("Review: ") }.map(\.label)
        expect(offers == d.review.map { "Review: " + $0.pr.title }, "Pull requests: a Review button on each to review and on no other (\(offers.count))")
        for r in d.review {
            opened = []
            expect(click("AXButton", "Review: " + r.pr.title, 0.5) && opened == [r.id], "Pull requests: Review opens it, as the row does")
        }
        if let band = stage.band?.engine {
            let asked = Set(d.review.map(\.id)), paw: Double = band.host.px + 8.4 * band.host.u
            var gifts: [ClosedRange<Double>] = []
            for p in band.parcels where asked.contains(p.data.id) { let half: Double = 3.4 * p.z.x; gifts.append((p.x.x - half)...(p.x.x + half)) }
            gifts.sort { $0.lowerBound < $1.lowerBound }
            let isClear = zip(gifts, gifts.dropFirst()).allSatisfy { a, b in b.lowerBound - a.upperBound >= 5 }
            expect(gifts.count == 2 && isClear, "Pull requests: those to review stand clear of each other (\(gifts))")
            expect((gifts.first?.lowerBound ?? 0) - paw >= 5, "Pull requests: and of the one with the lantern (\(Int(paw)))")
        }
        if let coming = d.coming.first, let parcel = stage.house(coming.id) {
            opened = []; stage.click(parcel)
            expect(opened.isEmpty && links.isEmpty, "Pull requests: what is not opened yet has nothing to open")
        }
        if let m = state.merged.first {
            links = []
            expect(click("AXButton", m.title + ", ") && links == [m.url].compactMap { $0 }, "Pull requests: a merged one opens Bitbucket")
        }
        // The keys: from the row that was clicked last, or the first one.
        opened = []
        stage.down(); stage.enter()
        let first = opened.first
        expect(first != nil, "Pull requests: arrow down and Return open one")
        stage.down(); stage.enter()
        expect(opened.count == 2 && opened[1] != first, "Pull requests: arrow down goes on")
        stage.up(); stage.enter()
        expect(opened.count == 3 && opened[2] == first, "Pull requests: arrow up goes back")
        opened = []
        expect(click("AXButton", "See details: ", 0.5) && opened == [d.failed.first?.id ?? ""], "Pull requests: See details opens the failed one")
        links = []
        expect(click("AXButton", "Open the log: ", 0.5) && links.count == 1, "Pull requests: Open the log opens it")
        // The end of a list in view is not faded, though the free room under it is not in view.
        if stage.size == CGSize(width: 1440, height: 900), let quiet = stage.find("AXButton", "old review requests"), let list = stage.lists.first(where: { $0.frame.contains(CGPoint(x: quiet.frame.midX, y: quiet.frame.midY)) }) {
            expect(quiet.frame.maxY - 7 <= list.frame.maxY && !PageFade.hasMore(at: 0, height: list.frame.height, content: list.view.documentView?.bounds.height ?? 0, end: PullRequestsLook.end(true)), "Pull requests: \"Not counted.\" stands in full, and nothing lies over it (\(Int(list.frame.maxY - quiet.frame.maxY)))")
        }
        // They stand at the foot of their list: a small window has to be scrolled there first.
        if let i = stage.find("AXButton", "old review requests") { stage.scrollDown(at: CGPoint(x: i.frame.midX, y: i.frame.minY)) }
        expect(stage.find("AXButton", "old review requests")?.value == "Hidden" && click("AXButton", "old review requests") && stage.find("AXButton", "old review requests")?.value == "Shown", "Pull requests: Show opens the quiet ones")
        spoken(stage, "Pull requests", expect, [("AXHeading", "Yours to fix or review, 3"), ("AXHeading", "Coming next, 3"), ("AXHeading", "Waiting on others, 5"), ("AXHeading", "Merged today, 3"), ("AXImage", "A quay with a parcel"), ("AXMenuButton", "More")])
        stage.close()
    }

    private struct Own: View {
        final class Kept: ObservableObject { @Published var ui = PullRequestDetailUI() }
        @ObservedObject var kept: Kept
        let state: PullRequestDetailState, actions: PullRequestDetailActions
        var body: some View { PullRequestDetailBoard(state: state, ui: $kept.ui, actions: actions) }
    }
    private static func ownPage(_ expect: Say, _ show: (String, Stage) -> Void) {
        var said: [String] = [], acts = PullRequestDetailActions()
        acts.back = { said.append("back") }; acts.pick = { said.append("pick \($0)") }; acts.approve = { said.append("approve") }
        acts.requestChanges = { said.append("changes") }; acts.post = { said.append("post") }; acts.open = { _ in said.append("open") }
        let kept = Own.Kept(), state = PullRequestDetailFixture.shown("failed").state
        let stage = Stage(Frame(pane: .pullRequests) { _, _ in Own(kept: kept, state: state, actions: acts) })
        show("A pull request", stage)
        func click(_ role: String, _ words: String) -> Bool {
            guard let i = stage.find(role, words) else { return false }
            said = []; stage.click(CGPoint(x: i.frame.midX, y: i.frame.midY)); return true
        }
        expect(click("AXButton", "All pull requests") && said == ["back"], "Own page: All pull requests goes back")
        said = []; stage.press(33, "[", .command)
        expect(said == ["back"], "Own page: Command [ goes back (\(said))")
        expect(click("AXButton", "Request changes") && said == ["changes"], "Own page: Request changes asks once")
        expect(click("AXButton", "Approve with 1 failing step") && said == ["approve"], "Own page: Approve asks once")
        expect(click("AXButton", "Post 3 comments") && said == ["post"], "Own page: Post asks once")
        // A small window has no list beside the pull request: "All pull requests" goes back to it.
        if size.width >= 1084 { expect(click("AXButton", "Retry failed payments") && said.count == 1 && said[0].hasPrefix("pick "), "Own page: another one in the list opens") }
        for (name, mode) in [("Changed files", PullRequestDetailUI.Mode.files), ("Commits", .commits), ("Reviewers", .reviewers), ("Branch", .branch)] {
            expect(click("AXButton", name) && kept.ui.mode == mode, "Own page: \(name) opens")
            stage.escape()
            expect(kept.ui.mode == .overview, "Own page: Escape closes \(name)")
        }
        expect(click("AXButton", "More") && kept.ui.menu, "Own page: the menu opens")
        spoken(stage, "Own page", expect, [("AXHeading", "Search in the visitor list"), ("AXHeading", "Pipeline, Failed"), ("AXHeading", "Review, 1 must change"), ("AXImage", "door 4 of 6")])
        stage.close()
    }

    /// Everything a person can press has a name, and what is only read is text to VoiceOver.
    private static func spoken(_ stage: Stage, _ name: String, _ expect: Say, _ wanted: [(String, String)]) {
        let all = stage.tree()
        for (role, words) in wanted { expect(all.contains { $0.role == role && ($0.label.contains(words) || $0.value.contains(words)) }, "\(name): VoiceOver finds \(role) \(words)") }
        // A scroll bar's own parts have neither a name nor a size.
        let bare = all.filter { ["AXButton", "AXMenuButton", "AXImage", "AXCheckBox", "AXSlider"].contains($0.role) && $0.frame.width > 1 && $0.label.isEmpty && $0.value.isEmpty }
        expect(bare.isEmpty, "\(name): every button and picture has a name (\(bare.map { "\($0.role) \($0.frame)" }))")
        let odd = all.filter { $0.role == "AXUnknown" }
        expect(odd.isEmpty, "\(name): nothing without a role (\(odd.prefix(4).map(\.label)))")
        let twice = all.filter { ["AXButton", "AXStaticText"].contains($0.role) && ($0.label + $0.value).contains("..") }
        expect(twice.isEmpty, "\(name): no doubled full stops")
    }
}
