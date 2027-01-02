import AppKit
import DashCore
import NotchCore
import SwiftUI

/// Part of `AINotch --dashboard-today-check`: nothing on the street is lost, covered or cut at any size the window has, and
/// real clicks and keys do what they say. In a window that is never on the screen.
@MainActor enum StreetCheck {
    private static let now = TodayFixture.clock

    static func run(_ expect: (Bool, String) -> Void) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        surface(expect); scenes(expect); fits(expect); shelf(expect); clicks(expect); keys(expect); field(expect); offer(expect); spoken(expect); calm(expect)
    }

    /// The street on a model, in a window far off the screen.
    @MainActor private final class Stage {
        final class Way: ObservableObject { @Published var query = ""; @Published var toward = DashPane.today }
        struct Root: View {
            @ObservedObject var model: TodayModel
            @ObservedObject var way: Way
            let actions: TodayActions, offer: LinearOffer?
            var body: some View { TodayStreet(model: model, actions: actions, query: way.query, offer: offer, linearBefore: offer != nil, toward: way.toward) }
        }
        let model: TodayModel, way = Way(), window: NSWindow, view: NSView
        var host: StreetHost!

        init(_ model: TodayModel, _ size: CGSize = CGSize(width: 1440, height: 900), actions: TodayActions = TodayActions(), offer: LinearOffer? = nil) {
            self.model = model
            window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -30000, y: -30000), size: size), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden
            let made = NSHostingView(rootView: Root(model: model, way: way, actions: actions, offer: offer))
            made.safeAreaRegions = []
            view = made
            window.contentView = view
            window.orderBack(nil)
            settle()
            func find(_ v: NSView) -> StreetHost? { v as? StreetHost ?? v.subviews.lazy.compactMap(find).first }
            host = find(view)
            host.move(1.5)
        }
        func settle(_ seconds: Double = 0.03) {
            let end = Date().addingTimeInterval(seconds)
            repeat { view.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) } while Date() < end
        }
        func size(_ w: Double, _ h: Double) { window.setFrame(NSRect(x: -30000, y: -30000, width: w, height: h), display: false); settle(); host.move(1.2); if view.bounds.size != CGSize(width: w, height: h) { print("street check: the window is \(view.bounds.size), not \(w) x \(h)") } }
        /// A click where the window has this point of the street.
        func click(_ p: CGPoint) {
            let at = host.convert(p, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(e) }
            }
            settle(); host.move(0.05)
        }
        func box(_ what: String) -> CGRect { host.placed.first { $0.what == what }?.box ?? .null }
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: code) { host.keyDown(with: e) }
            settle(); host.move(0.8)
        }
        func close() { window.orderOut(nil) }
    }
    private static func stage(_ which: TodayFixture.Case, _ size: CGSize = CGSize(width: 1440, height: 900), span: TodaySpan = .hour, answers: TodayModel.Answers? = nil, actions: TodayActions = TodayActions(), offer: LinearOffer? = nil) -> Stage {
        let sample = TodayFixture.today(which, span: span), model = TodayModel(sample.snapshot, now: sample.now, span: span)
        if let answers { model.answers = answers }
        return Stage(model, size, actions: actions, offer: offer)
    }

    /// The shaders are there before the street is: another page was shown first.
    private static func surface(_ expect: (Bool, String) -> Void) {
        guard StreetRenderer.now() != nil else { return }
        let s = stage(.today), scale = s.window.backingScaleFactor, size = s.host.bounds.size
        let want = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        expect(size.width > 1 && s.host.surface == want, "after another page: the street has a surface as large as the page, not \(s.host.surface.map { "\($0)" } ?? "none")")
        s.close()
    }

    // MARK: Nothing is lost

    private static func scenes(_ expect: (Bool, String) -> Void) {
        for which in TodayFixture.Case.allCases {
            for span in TodaySpan.allCases {
                let s = TodayFixture.today(which, span: span).snapshot, at = "\(which) \(span.rawValue)", scene = StreetScene(s, now: now, room: 3)
                expect(scene.houses.map(\.id) == s.lanes.filter { !$0.requests.isEmpty }.map(\.id), "\(at): a house for every agent, in the lanes' order")
                expect(scene.items.map(\.id) == s.needs.map(\.id), "\(at): everything that needs you has its place, in its order")
                expect(scene.parcels.count <= 3 && scene.toReview == s.toReview.count && scene.oldIssues == s.oldIssues.count && scene.others == s.waitingOnOthers ?? 0, "\(at): the shelf has room for its things and knows how many there are")
                expect(scene.releases.count == s.releases.count, "\(at): every release is a window of the lighthouse")
                let own = Set(scene.reels.map(\.id))
                expect(s.tasks.allSatisfy { own.contains($0.id) || own.contains("stray") } && (s.stopped.isEmpty || own.contains("stray")), "\(at): every background task can be reached")
                for h in scene.houses {
                    for r in h.requests {
                        expect(r.to.map { $0 >= r.from } ?? true && zip(r.steps, r.steps.dropFirst()).allSatisfy { $0.from <= $1.from }, "\(at) \(h.id): windows in the order of time")
                        if let lane = s.lanes.first(where: { $0.id == h.id })?.requests.first(where: { $0.id == r.id }) { expect(r.stepCount >= lane.steps.count, "\(at) \(h.id) \(r.id): every step is counted: \(r.stepCount) of \(lane.steps.count)") }
                    }
                }
            }
        }
        // Tasks of a chat whose house is not shown.
        var s = TodayFixture.today().snapshot
        s.tasks.append(TodayTask(id: "lost", name: "Old watcher", chat: "A chat of yesterday", start: now - 600))
        expect(StreetScene(s, now: now, room: 3).reels.contains { $0.isStray }, "a task without a house has a place at the end of the street")
    }

    // MARK: Nothing is covered or cut

    private static func fits(_ expect: (Bool, String) -> Void) {
        func look(_ s: Stage, _ at: String) {
            let all = s.host.placed, edge = s.host.bounds.insetBy(dx: -1, dy: -1)
            for (i, a) in all.enumerated() {
                expect(a.box.minX >= edge.minX && a.box.maxX <= edge.maxX && a.box.maxY <= edge.maxY, "\(at): \(a.what) is cut by the window: \(a.box)")
                for b in all[(i + 1)...] {
                    let shared = a.box.insetBy(dx: 1, dy: 1.5).intersection(b.box.insetBy(dx: 1, dy: 1.5))
                    expect(shared.isNull || shared.isEmpty, "\(at): \(a.what) covers \(b.what) by \(Int(shared.width))x\(Int(shared.height))")
                }
            }
        }
        /// Every kind on the shelf that has something is said in words: by the names of its things, or by its line.
        func counted(_ s: Stage, _ at: String) {
            let e = s.host.engine, now = s.model.snapshot, seen = Set(s.host.placed.map(\.what)), things = e.parcels.filter { !$0.isOut }.map(\.data)
            func known(_ k: StreetScene.Known) -> Bool { k != .never && k != .off }
            if e.shelf.isNamed {
                expect(!known(e.scene.reviews) || things.allSatisfy { seen.contains("parcel " + $0.id) }, "\(at): every thing on the shelf has its name: \(seen.filter { $0.hasPrefix("parcel") }) of \(things.map(\.name))")
            } else {
                expect(seen.contains("line review") == (known(e.scene.reviews) && !now.toReview.isEmpty) && seen.contains("line issue") == (known(e.scene.issues) && !now.oldIssues.isEmpty), "\(at): a line for the reviews and one for the old issues: \(seen.filter { $0.hasPrefix("line") })")
            }
            expect(seen.contains("line others") == (known(e.scene.reviews) && now.waitingOnOthers ?? 0 > 0), "\(at): what waits on others is said when there is something, and only then")
            expect(things.allSatisfy { !$0.isLetter } == now.oldIssues.isEmpty && things.allSatisfy(\.isLetter) == now.toReview.isEmpty, "\(at): reviews and old issues both have a place")
        }
        for which in TodayFixture.Case.allCases {
            let s = stage(which)
            for (w, h) in [(1512.0, 945.0), (1440, 900), (1330, 840), (1240, 800), (1232, 800), (1112, 760), (1032, 700), (980, 620)] {
                s.size(w, h)
                look(s, "\(which) \(Int(w))")
                counted(s, "\(which) \(Int(w))")
            }
            for id in s.model.snapshot.lanes.map(\.id).prefix(which == .names ? 4 : 2) {
                for (w, h) in [(1440.0, 900.0), (980, 620)] {
                    s.size(w, h); s.host.select(id); s.settle(); s.host.move(1.5)
                    look(s, "\(which) \(Int(w)) \(id) open")
                }
            }
            s.close()
        }
        // The window has a title bar, and its height is not added to words that were made under it.
        let real = stage(.today)
        expect(real.box("now").height == 14 && real.box("parcel p1").height < 34, "words have no empty room above them: \(real.box("now").height) \(real.box("parcel p1").height)")
        real.close()
        let day = stage(.today, span: .day)
        look(day, "all day")
        day.host.select("s1"); day.settle(); day.host.move(1.5)
        look(day, "all day, s1 open")
        day.close()
    }

    // MARK: The shelf

    private static func shelf(_ expect: (Bool, String) -> Void) {
        func row(_ n: Int, _ isLetter: Bool) -> [StreetScene.Parcel] { (0..<n).map { StreetScene.Parcel(id: "\(isLetter)\($0)", name: "one", isLetter: isLetter, isRest: false) } }
        for room in 2...6 {
            for a in 0...8 {
                for b in 0...8 {
                    let all = StreetShelf.things(row(a, false), row(b, true), room: room)
                    func sum(_ isLetter: Bool) -> Int { all.filter { $0.isLetter == isLetter }.reduce(0) { $0 + ($1.isRest ? Int($1.name.prefix { $0.isNumber }) ?? 0 : 1) } }
                    expect(all.count <= room && sum(false) == a && sum(true) == b && Set(all.map(\.id)).count == all.count, "\(a) reviews and \(b) old issues on \(room) places: \(all.map(\.name))")
                }
            }
        }
        typealias Kind = StreetShelf.Kind
        expect(Kind.review.words(2) == "2 to review" && Kind.issue.words(1) == "1 old issue" && Kind.issue.words(3) == "3 old issues" && Kind.others.words(1) == "1 waits on others" && Kind.others.words(5) == "5 wait on others", "the words of the shelf")
        expect(StreetShelf(width: 980).room == 3 && StreetShelf(width: 1240).room == 3 && !StreetShelf(width: 1240).isNamed && StreetShelf(width: 1440).room == 3 && StreetShelf(width: 1440).isNamed, "three places in the smallest window, in the smallest big one and at 1440")

        var opened: [String] = [], actions = TodayActions()
        actions.open = { opened.append("\($0)") }; actions.review = { opened.append("review " + $0) }; actions.web = { url, _ in opened.append("web \(url?.lastPathComponent ?? "-")") }
        for (w, h) in [(980.0, 620.0), (1240, 800), (1440, 900)] {
            let s = stage(.today, CGSize(width: w, height: h), actions: actions), e = s.host.engine, at = "at \(Int(w))", issue = s.model.snapshot.oldIssues[0]
            s.host.move(1)
            func middle(_ what: String) -> CGPoint { let b = s.box(what); return CGPoint(x: b.midX, y: b.midY) }
            for p in e.parcels {
                guard let x = p.x?.x else { continue }
                for y in [e.counterY - 20, e.counterY + (e.shelf.isNamed ? 30 : 6)] {
                    s.click(CGPoint(x: x, y: y))
                    expect(opened.last == (p.data.isLetter ? "web \(issue.url?.lastPathComponent ?? "-")" : "review " + p.data.id), "\(at): \(p.data.name) opens where it lies: \(opened.last ?? "-")")
                }
            }
            if !e.shelf.isNamed {
                s.click(middle("line review"))
                expect(opened.last == "pullRequests", "\(at): the line of two reviews opens Pull requests: \(opened.last ?? "-")")
                expect(s.host.tag(.line(.review))?.lines.first == s.model.snapshot.toReview[0].title, "\(at): pointing at it says which they are")
                s.click(middle("line issue"))
                expect(opened.last == "web \(issue.url?.lastPathComponent ?? "-")", "\(at): the line of one old issue opens that issue: \(opened.last ?? "-")")
            }
            opened.append("")
            s.click(middle("line others"))
            expect(opened.last == "pullRequests", "\(at): the words of the pile open Pull requests: \(opened.last ?? "-")")
            // Not known is not none, and none is not said.
            for n in [nil, 0] as [Int?] {
                var snapshot = s.model.snapshot
                snapshot.waitingOnOthers = n
                s.model.show(snapshot, now: now); s.settle(0.45); s.host.move(1)
                expect(!s.host.placed.contains { $0.what == "line others" }, "\(at): no words for \(n.map(String.init) ?? "a number that is not known")")
            }
            s.close()
        }

        // The length of the whole chat, where more than its last hour is shown.
        for span in TodaySpan.allCases {
            let s = stage(.today, span: span)
            for lane in s.model.snapshot.lanes where !lane.requests.isEmpty {
                let said = s.host.tag(.house(lane.id))?.lines.filter { $0.hasPrefix("Whole chat ") } ?? []
                expect(said == (span == .hour ? [] : ["Whole chat " + lane.length(request: false, now: s.model.now)]), "\(span.rawValue) \(lane.id): the card at its name says how long the whole chat took: \(said)")
            }
            s.close()
        }
    }

    // MARK: Clicks

    private static func clicks(_ expect: (Bool, String) -> Void) {
        var got: [(String, ApprovalDecision, String?)] = [], sent: [String] = [], hidden: [String] = [], opened: [String] = []
        var actions = TodayActions()
        actions.send = { sent.append($0.title) }; actions.hide = { hidden.append($0.id) }
        actions.open = { opened.append("\($0)") }; actions.review = { opened.append("review " + $0) }; actions.chat = { opened.append("chat " + $0) }
        actions.web = { url, _ in opened.append(url.map { "web \($0.lastPathComponent)" } ?? "web nil") }
        let s = stage(.today, answers: .init(answer: { got.append(($0, $1, $2)) }), actions: actions), need = s.model.snapshot.needs[0]
        guard case .ask(let first, _, _, _, _) = need else { return expect(false, "the sample begins with a prompt") }
        func button(_ id: String, _ x: Double) -> CGPoint { let b = s.box("buttons " + id); return CGPoint(x: b.minX + x, y: b.midY) }
        /// A prompt that takes the place of the first one.
        func next(_ id: String) {
            var snapshot = s.model.snapshot
            snapshot.needs[0] = TodayFixture.ask(now, id: id)
            s.model.show(snapshot, now: now)
            s.settle(0.45); s.host.move(0.1)
        }
        s.click(button(need.id, 50))
        expect(got.count == 1 && got.first?.0 == first.id && got.first?.1 == .allow, "Allow once answers the prompt shown: \(got)")
        s.click(button(need.id, 50))
        expect(got.count == 1, "a second click on the same prompt does nothing")
        next("second")
        let id = s.model.snapshot.needs[0].id
        s.click(button(id, 50))
        expect(got.count == 1, "a prompt that took its place waits first")
        s.settle(0.5); s.host.move(1)
        s.click(button(id, 285))
        expect(got.count == 2 && got.last?.0 == "second" && got.last?.1 == .deny, "Deny answers the new one: \(got)")
        next("third")
        s.settle(0.5); s.host.move(1.4)
        s.click(button(s.model.snapshot.needs[0].id, 180))
        expect(got.count == 3 && got.last?.0 == "third" && got.last?.1 == .allowSession, "Allow for this chat is its own button: \(got.last.map { "\($0)" } ?? "-") \(s.box("buttons " + s.model.snapshot.needs[0].id)) \(s.host.engine.isArmed(s.model.snapshot.needs[0].id))")

        // The failure takes the first place when the third has gone.
        let failure = s.model.snapshot.needs[1].id
        s.settle(0.5); s.host.move(1.8)
        let left = s.host.placed.filter { $0.what.hasSuffix("third") }
        expect(left.isEmpty && s.host.engine.leaving.isEmpty, "the words of an answered prompt go with it: \(left)")
        s.click(button(failure, 50))
        expect(opened.last?.hasPrefix("web") == true, "Open the log opens it: \(opened)")
        s.settle(0.5); s.host.move(0.3)
        s.click(button(failure, 160))
        expect(sent.count == 1, "Send to agent gives it on once: \(sent)")
        s.settle(0.5); s.host.move(0.3)
        s.click(button(failure, 255))
        expect(hidden == [failure], "Hide puts it away: \(hidden)")

        let name = s.box("name s2")
        s.click(CGPoint(x: name.midX, y: name.midY)); s.host.move(1)
        expect(s.model.open == "s2", "a click on a name opens its house")
        s.click(CGPoint(x: s.box("name s4").midX, y: s.box("name s4").midY)); s.host.move(1)
        expect(s.model.open == "s4", "a click on another opens that one instead")
        let p1 = s.box("parcel p1")
        s.click(CGPoint(x: p1.midX, y: p1.minY - 14))
        expect(opened.last == "review p1", "a parcel opens its review: \(opened.last ?? "-")")
        s.click(CGPoint(x: s.host.engine.pilePlace, y: s.host.engine.counterY - 8))
        expect(opened.last == "pullRequests", "the pile opens Pull requests: \(opened.last ?? "-")")
        s.click(CGPoint(x: s.host.engine.lightX, y: s.host.engine.size.lamp))
        expect(opened.last == "production", "the lamp opens Production: \(opened.last ?? "-")")
        s.close()

        // A question is answered with its own words, and with no other.
        var said: [(String, ApprovalDecision, String?)] = []
        let q = stage(.question, answers: .init(answer: { said.append(($0, $1, $2)) })), b = q.box("buttons " + q.model.snapshot.needs[0].id)
        q.click(CGPoint(x: b.minX + 65, y: b.midY))
        expect(said.count == 1 && said.first?.1 == .answer && said.first?.2 == "Dev", "a question is answered with its first option: \(said)")
        q.close()
    }

    // MARK: Keys

    /// The search field of the bar takes the keyboard before it opens, and gives it back.
    private static func field(_ expect: (Bool, String) -> Void) {
        final class Words: ObservableObject { @Published var query = "" }
        struct Bar: View {
            @ObservedObject var words: Words
            var body: some View { DashBar(pane: .today, counts: .sample, width: 1440, prompt: "Search", query: $words.query, pick: { _ in }) { EmptyView() } }
        }
        let words = Words(), window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1440, height: 80), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Bar(words: words))
        window.orderBack(nil)
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.5)) }
        settle()
        expect(!(window.firstResponder is NSText), "nothing is typed into before the search is opened")
        for n in 1...2 {
            NotificationCenter.default.post(name: .boardFocusSearch, object: nil); settle()
            let typing = window.firstResponder as? NSTextView
            expect(typing != nil, "the search has the keyboard, time \(n): \(window.firstResponder.map { "\(type(of: $0))" } ?? "-")")
            typing?.insertText("tests", replacementRange: NSRange(location: NSNotFound, length: 0)); settle()
            expect(words.query == "tests", "what is typed is searched for: \(words.query)")
            typing?.doCommand(by: #selector(NSResponder.cancelOperation(_:))); settle()
            expect(words.query.isEmpty && !(window.firstResponder is NSText), "Esc ends the search and gives the keyboard back")
        }
        window.orderOut(nil)
    }

    private static func keys(_ expect: (Bool, String) -> Void) {
        var chats: [String] = [], cleared = 0
        var actions = TodayActions()
        actions.chat = { chats.append($0) }; actions.clear = { cleared += 1 }
        let s = stage(.today, actions: actions), ids = s.host.engine.houses.map(\.id)
        expect(s.host.acceptsFirstResponder, "the street takes keys")
        s.key(124); expect(s.model.open == ids.first, "right opens the first house: \(s.model.open ?? "-")")
        s.key(124); expect(s.model.open == ids[1], "and then the next")
        s.key(123); s.key(123); expect(s.model.open == ids.first, "left goes back, and stays at the first")
        s.key(36); expect(chats == [ids[0]], "Return opens its chat: \(chats)")
        s.key(53); expect(s.model.open == nil, "Esc closes the house")
        s.key(123); expect(s.model.open == ids.last, "left opens the last one when none is open")
        s.way.query = "tests"; s.settle()
        s.key(53); expect(cleared == 1 && s.model.open != nil, "Esc ends the search first")
        s.way.query = ""; s.settle()
        s.key(49); expect(s.model.open == nil, "Space closes it")
        s.key(124, .command); expect(s.model.open == nil, "a key with Command is not the street's")
        s.way.toward = .agents; s.settle()
        expect(!s.host.acceptsFirstResponder && s.host.accessibilityChildren()?.isEmpty == true, "under another page it has no keys and says nothing")
        s.close()
    }

    // MARK: The Linear offer

    /// Real clicks, and a sign-in that is only counted: no browser and no Keychain.
    private static func offer(_ expect: (Bool, String) -> Void) {
        let suite = "ai-notch-selfcheck-linear-offer"
        guard let defaults = UserDefaults(suiteName: suite) else { return expect(false, "defaults of its own") }
        defer { defaults.removePersistentDomain(forName: suite) }
        var signIns = 0
        func fresh(_ status: LinearSignIn = .signedIn(scopes: ["read"])) -> (LinearOffer, LinearAuthModel) {
            let auth = LinearAuthModel()
            auth.take(status, note: nil)
            return (LinearOffer(auth: auth, defaults: defaults, signIn: { signIns += 1 }), auth)
        }
        defaults.removePersistentDomain(forName: suite)

        // Shown, by nobody's click.
        let (first, _) = fresh(), page = stage(.quiet, offer: first), row = page.box("notice")
        expect(first.shows(connectedBefore: false) && !row.isNull, "the offer has a line of its own")
        expect(signIns == 0 && !first.answered, "drawing the page signs in to nothing and answers nothing")
        expect(page.model.snapshot.needsYou == 0 && page.model.snapshot.needs.isEmpty, "the offer is not one of the things that need you")
        page.click(CGPoint(x: row.minX + 60, y: row.midY))
        expect(!first.answered && signIns == 0, "a click on its words does nothing")
        page.click(CGPoint(x: row.maxX - 172, y: row.midY)); page.host.move(0.6)
        expect(first.answered && signIns == 0, "Not now answers it and opens no browser: \(first.answered) \(signIns)")
        expect(!first.shows(connectedBefore: true) && page.box("notice").isNull, "and it leaves")
        page.close()
        let (again, _) = fresh(.signInAgain("expired"))
        expect(again.answered && !again.shows(connectedBefore: true), "Not now stays answered after a restart")
        again.reconnect()
        expect(signIns == 0, "an answered offer cannot open the browser")

        // Reconnect Linear.
        defaults.removePersistentDomain(forName: suite)
        let (second, auth) = fresh(), other = stage(.quiet, offer: second), line = other.box("notice")
        other.click(CGPoint(x: line.maxX - 50, y: line.midY))
        expect(second.answered && signIns == 1, "Reconnect Linear starts one sign-in: \(second.answered) \(signIns)")
        other.close()
        second.reconnect()
        expect(signIns == 1, "a second click does not open the browser again")
        auth.take(.signedOut, note: "Access was not allowed in Linear.")
        expect(!second.shows(connectedBefore: true) && !fresh().0.shows(connectedBefore: true), "a refused sign-in does not bring it back, also after a restart")

        // When there is something to offer, and a sign-in made elsewhere.
        defaults.removePersistentDomain(forName: suite)
        let (third, status) = fresh(.signedOut)
        expect(!third.shows(connectedBefore: false) && third.shows(connectedBefore: true), "signed out: only when Linear was connected before")
        status.take(.waiting, note: nil)
        expect(!third.shows(connectedBefore: true), "not while a sign-in runs")
        status.take(.signInAgain("expired"), note: nil)
        expect(third.shows(connectedBefore: false), "an ended sign-in is offered again")
        NotificationCenter.default.post(name: .linearSignedIn, object: nil)
        expect(third.answered && signIns == 1, "a sign-in made in Setup or on Issues answers it")
        expect(LinearOffer.key == "linear.reconnectOffer.v1", "the answer given on the old overview still counts")
    }

    // MARK: Reduce Motion

    private static func calm(_ expect: (Bool, String) -> Void) {
        let was = MotionPrefs.shared.reduce
        MotionPrefs.shared.reduce = true
        defer { MotionPrefs.shared.reduce = was }
        let s = stage(.today), e = s.host.engine
        s.host.select("s2"); s.settle(); s.host.move(1 / 60)
        expect(e.house("s2")?.sel.x == 1, "with Reduce Motion a house is open at once: \(e.house("s2")?.sel.x ?? -1)")
        s.host.move(0.4)
        expect(!e.isGliding && !e.isActing, "and nothing moves after it: \(e.isGliding) \(e.isActing)")
        let before = s.host.placed.map(\.box)
        s.host.move(3)
        expect(!e.isActing && s.host.placed.map(\.box) == before, "no figure moves by itself")
        s.way.toward = .agents; s.settle(); s.host.move(0.2)
        expect(e.cam.x == 1, "another page comes without a flight: \(e.cam.x)")
        s.way.toward = .today; s.settle(); s.host.move(0.2)
        expect(e.cam.x == 0 && e.house("s2")?.sel.x == 1, "and Today is as it was")
        s.close()
    }

    // MARK: VoiceOver

    private static func spoken(_ expect: (Bool, String) -> Void) {
        func groups(_ s: Stage) -> [StreetSpot] { (s.host.accessibilityChildren() ?? []).compactMap { $0 as? StreetSpot } }
        func words(_ g: StreetSpot?) -> [String] { (g?.accessibilityChildren() ?? []).compactMap { ($0 as? StreetSpot)?.accessibilityLabel() } }
        let s = stage(.failure), all = groups(s)
        expect(all.map { $0.accessibilityLabel() } == ["Needs you", "Agents", "Background tasks", "To review", "Production and releases", "Time shown"], "the groups in the order of the page: \(all.compactMap { $0.accessibilityLabel() })")
        let agents = words(all.dropFirst().first)
        expect(agents.count == s.host.engine.houses.count && agents.first?.hasPrefix("Booking payment fix, Waiting for you, 4 min") == true, "one button for each agent, with its state: \(agents.first ?? "-")")
        expect(words(all.dropFirst(2).first).count == s.host.engine.reels.count, "every reel is said: \(words(all.dropFirst(2).first))")
        expect(words(all.dropFirst(3).first).last == "Waiting on others, 5", "what waits on others is said: \(words(all.dropFirst(3).first))")
        if let house = all.dropFirst().first?.accessibilityChildren()?.first as? StreetSpot {
            expect(house.accessibilityPerformPress(), "a house can be pressed")
            s.settle(); s.host.move(1.2)
            expect(s.model.open == s.host.engine.houses.first?.id, "and opens")
        } else { expect(false, "the first agent is a button") }
        s.close()
        let quiet = stage(.quiet)
        expect(words(groups(quiet).first).first == "Nothing needs you", "a quiet street says so")
        quiet.close()
    }
}
