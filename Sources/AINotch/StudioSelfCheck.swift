import AppKit
import DashCore
import Foundation
import NotchCore

// `AINotch --studio-selfcheck` (also under its old name, `--strip-selfcheck`): the notch's room on made-up agents. What
// each thing that waits says and offers, what the closed notch shows and that it draws nothing at rest, that words of any
// length have their room and the buttons their place, and the words for the pointer, the menu and VoiceOver. Nothing on
// the screen. Exits 1 on any failure.

@MainActor
enum StudioSelfCheck {
    nonisolated static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--studio-selfcheck") || arguments.contains("--strip-selfcheck") else { return }
        exit(MainActor.assumeIsolated { run() })
    }

    private static var failures = 0, checks = 0
    private static func expect(_ condition: Bool, _ what: String) {
        checks += 1
        if !condition { failures += 1; print("FAIL \(what)") }
    }

    private static func run() -> Int32 {
        _ = NSApplication.shared
        // Until its graphics are ready an open notch shows no words, so nothing is looked at before that.
        StudioRenderer.prepare()
        let end = Date().addingTimeInterval(20)
        while StudioRenderer.shared == nil, !StudioRenderer.isMissing, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        expect(StudioRenderer.shared != nil || StudioRenderer.isMissing, "the graphics are ready, or known to be missing")
        items()
        crew()
        closed()
        limit()
        room()
        about()
        print(failures == 0 ? "studio selfcheck: \(checks)/\(checks) ok" : "studio selfcheck: \(failures) of \(checks) FAILED")
        return failures == 0 ? 0 : 1
    }

    private typealias F = StudioFixture
    private static func isWhole(_ cut: String, of text: String) -> Bool {
        guard cut.hasSuffix("\u{2026}") else { return cut == text }
        let head = cut.dropLast()
        return text.hasPrefix(head) && (text.dropFirst(head.count).first.map { !$0.isLetter && !$0.isNumber } ?? true)
    }

    // MARK: what waits

    private static func items() {
        func actions(_ name: String, page: Int = 0, picks: [Int: Set<String>] = [:], waited: Double? = nil) -> [String] { F.item(name, page: page, picks: picks, waited: waited)?.actions.map(\.id) ?? [] }
        for (name, need) in F.needs {
            let item = StudioMap.item(need, now: F.now)
            // A stuck agent is amber here: nothing broke, it needs a look.
            expect(item.id == need.id && item.isRed == (need.isRed && need.id != "stuck") && !item.name.isEmpty && !item.what.isEmpty, "\(name) says whose it is and what it wants")
            expect(Set(item.actions.map(\.id)).count == item.actions.count && item.actions.filter(\.isPrimary).count <= 1 && !item.actions.isEmpty, "\(name) has its buttons, one of them the main one")
            expect(WholeWords.width(item.sign, StudioFont.ns(13, 550)) <= 150 && isWhole(item.sign, of: item.sign.hasSuffix("\u{2026}") ? item.name : item.sign), "\(name)'s short name fits beside the closed notch: \(item.sign)")
        }
        // All stuck agents are one thing, so one stuck and three stuck are two versions of it.
        expect(Set(F.needs.map(\.need.id)).count == F.needs.count - 1, "every made-up item has an id of its own")
        // Approvals: once, for this chat when the prompt offers it, or no. Never always.
        expect(StudioMap.approvalActions(rules: []).map(\.title) == ["Allow once", "Deny"], "with no rule to offer there is no answer for the whole chat")
        expect(StudioMap.approvalActions(rules: ["x"]).map(\.title) == ["Allow once", "Allow for this chat", "Deny"], "with one there is, and none for longer")
        expect(StudioMap.approvalActions(isPlan: true, rules: ["x"]).map(\.title) == ["Approve plan", "Approve, accept edits", "Keep planning"], "a plan has its own words")
        expect(StudioMap.approvalActions(rules: ["x"]).map(\.key) == ["⌃⌥Y", nil, "⌃⌥N"], "the two shortcuts stand on their buttons")
        expect(StudioMap.decision("allow") == .allow && StudioMap.decision("chat") == .allowSession && StudioMap.decision("deny") == .deny && StudioMap.decision("open") == nil && StudioMap.decision("submit") == nil, "only the three answers answer an approval")
        // A question: the labels it offered, as they are, and no way to allow it.
        for name in ["question", "several", "many", "form"] {
            guard let item = F.item(name), case .ask(let ask)? = F.needs.first(where: { $0.name == name })?.need, case .ask(let text, let options, let isMany) = item.body else { expect(false, "\(name) is a question"); continue }
            let q = ask.pending.request.allQuestions[0]
            expect(text == q.text && options.map(\.title) == q.options && isMany == q.multiSelect, "\(name) shows its own options and no other")
            expect(!item.actions.contains { StudioMap.decision($0.id) != nil }, "\(name) cannot be allowed or denied")
        }
        expect(actions("question") == ["open"] && actions("several") == ["next", "open"] && actions("several", page: 1) == ["back", "submit", "open"] && actions("many") == ["submit", "open"], "one click answers one question; several go one by one")
        func send(_ picks: [Int: Set<String>]) -> StudioItem.Action? { F.item("several", page: 1, picks: picks)?.actions.first { $0.id == "submit" } }
        expect(send([0: ["Today"]])?.isOff == true && send([0: ["Today"], 1: ["Let it go at once"]])?.isOff == false && send([0: ["Today"], 1: ["Let it go at once"]])?.title == "Send 2 answers", "Send waits for every answer")
        expect(F.item("several")?.actions.first?.isOff == true && F.item("several", picks: [0: ["Today"]])?.actions.first?.isOff == false, "so does Next")
        expect(F.item("several", page: 9)?.page == 1, "there is no question after the last one")
        // An agent that has waited long: the notch opens by itself, and says first who it is.
        expect(actions("approval", waited: 6) == ["answer", "quiet"] && actions("question", waited: 6) == ["open", "quiet"] && actions("chat", waited: 6) == ["open", "quiet"], "one that waited long can be put off")
        // The others keep what they could do.
        expect(actions("production") == ["alert", "datadog", "snooze"], "a production alert can be opened, opened in Datadog and snoozed")
        expect(actions("failure") == ["send", "log", "hide"] && actions("deploy") == ["log", "hide"], "a failure can be handed over when a chat is there, read and hidden")
        expect(F.item("handed")?.actions.first?.isOff == true && F.item("copied")?.actions.first?.id == "open", "one that was handed over is not sent twice")
        expect(actions("stopped") == ["open", "hide"] && actions("chat") == ["open"] && actions("stuck") == ["why", "quiet"] && actions("reminder") == ["remind", "later", "done"], "a stopped agent, a chat that waits, a stuck one and a reminder")
        expect(F.item("failure")?.hasRack == true && F.item("deploy")?.hasRack == false && F.item("production")?.agent == nil && F.item("stucks")?.name == "3 agents", "failed tests stand on the counter, production is the notch's own")
        // A command reads whole; a file by its name, its place on the board.
        func wants(_ tool: String, _ detail: String) -> String { var r = NotchNowSelfCheck.request("1", session: "s", tool: tool, detail: detail); r.detail = detail; return StudioMap.wants(r) }
        expect(wants("Bash", "npm test") == "wants to run" && wants("Edit", "~/a/HomeScreen.tsx") == "wants to edit HomeScreen.tsx" && wants("Write", "/a/b.md") == "wants to write b.md", "what it wants, in a few words")
        if case .command(let text)? = F.item("long")?.body, case .ask(let ask)? = F.needs.first(where: { $0.name == "long" })?.need { expect(text == ask.pending.request.detail, "a long command is there to its end") } else { expect(false, "a long command is a command") }
    }

    // MARK: who is there

    private static func crew() {
        func session(_ phase: Phase, finished: Double? = nil, updated: Double = F.now) -> SessionState {
            var s = SessionState(id: "s", cwd: "/tmp/s", now: F.now - 900)
            s.phase = phase; s.finishedAt = finished; s.updatedAt = updated
            return s
        }
        func status(_ s: SessionState, asks: Bool = false, isRed: Bool = false) -> StudioScene.Status? { StudioMap.status(s, asks: asks, isRed: isRed, now: F.now) }
        expect(status(session(.working)) == .working && status(session(.waiting)) == .waiting, "who works types, who waits stands at the counter")
        expect(status(session(.idle, finished: F.now - 60)) == .finished && status(session(.idle, finished: F.now - 4000)) == nil && status(session(.idle, updated: F.now - 60)) == .resting && status(session(.idle, updated: F.now - 4000)) == nil, "a finished chat keeps its place for an hour")
        expect(status(session(.working), asks: true) == .waiting && status(session(.idle, finished: F.now - 60), asks: true, isRed: true) == .failed, "what is on the board goes over what the chat does")
        func tool(_ phrase: String?, _ name: String? = nil, server: String? = nil) -> StudioScene.Tool {
            var s = session(.working)
            s.current = name.map { ToolNow(id: "1", name: $0, server: server, since: F.now) }
            return StudioMap.tool(s, phrase: phrase)
        }
        expect(tool("Running visitor tests") == .tests && tool("Building the app") == .builds && tool("Looking at the browser") == .looks && tool("Reading the code") == .reads && tool("Changing the layout") == .writes, "what it holds follows the words of its step")
        expect(tool(nil, "Read") == .reads && tool(nil, "Edit") == .writes && tool(nil, "Bash") == .builds && tool(nil, "Task") == .helpers && tool(nil, "x", server: "Figma") == .looks && tool(nil) == .writes, "else its tool")
        // More agents than places: who needs you never goes without one.
        var many = (0..<12).map { StudioScene.Agent(id: "\($0)", name: "Agent \($0)", status: .working) }
        many[10].status = .waiting; many[11].status = .failed; many[0].status = .resting
        let shown = StudioMap.agents(many)
        expect(shown.shown.count == StudioMap.places && shown.extra == 4 && shown.shown.prefix(2).map(\.id) == ["10", "11"] && !shown.shown.contains { $0.id == "0" }, "eight places, the pressing ones first, the rest counted")
        // Nobody changes place when another one leaves or its state changes.
        let engine = StudioEngine()
        engine.show(F.scene()) { _ in 150 }
        engine.step(1)
        let places = Dictionary(uniqueKeysWithValues: engine.crew.map { ($0.id, $0.slot) })
        var fewer = F.scene(8, "approval")
        fewer.agents.remove(at: 1)
        fewer.agents.append(.init(id: "new", name: "New", status: .working))
        engine.show(fewer) { _ in 150 }
        for _ in 0..<240 { engine.step(1 / 60) }
        expect(fewer.agents.dropLast().allSatisfy { a in engine.crew.first { $0.id == a.id }?.slot == places[a.id] }, "everyone stays where they sit when others come and go")
    }

    // MARK: closed

    private static func closed() {
        let quiet = StudioEngine.Closed()
        /// The hardware's own outline, with no light and no word on it.
        func isBare(_ c: StudioEngine.Closed) -> Bool {
            c.line < 0.002 && c.lantern == 0 && c.sign < 0.002 && c.number < 0.002 && abs(c.x) < 0.01 && abs(c.width - quiet.width) < 0.02 && abs(c.height - quiet.height) < 0.01 && c.flare < 0.01
        }
        func engine(_ first: StudioScene) -> StudioEngine {
            let e = StudioEngine()
            e.signWidth = StudioClosedLayers.signWidth
            e.show(first) { _ in 150 }
            return e
        }
        /// Fully there. A spring that came to rest may miss its end by less than anyone can see.
        func isFull(_ part: Double) -> Bool { abs(part - 1) < 0.001 }
        func run(_ e: StudioEngine, _ seconds: Double) { for _ in 0..<Int(seconds * 120) { e.step(1 / 120) } }
        /// Asleep: nothing is drawn, and nothing will wake it before that many seconds.
        func rests(_ e: StudioEngine, _ seconds: Double = .infinity) -> Bool { e.pace == .none && (e.wakesIn ?? .infinity) >= seconds }

        let none = engine(F.scene(0))
        run(none, 3)
        expect(isBare(none.closed) && rests(none), "quiet, it is the hardware and nothing else, and draws nothing")
        for count in [1, 3, 8] {
            let e = engine(F.scene(0))
            e.show(F.scene(count)) { _ in 150 }
            run(e, 4)
            let c = e.closed
            expect(isFull(c.line) && c.lantern == 0 && c.sign == 0 && c.number == 0 && abs(c.x) < 0.01 && abs(c.width - quiet.width) < 0.01 && rests(e), "\(count) at work: a line of light, no words, no wider, and at rest")
        }
        // Something came: its lantern and its short name for six seconds, to the left only.
        for name in F.needs.map(\.name) {
            guard let item = F.item(name) else { continue }
            let e = engine(F.scene())
            run(e, 1)
            e.show(F.scene(items: [item])) { _ in 150 }
            run(e, 3)
            var c = e.closed
            expect(isFull(c.lantern) && isFull(c.sign) && e.sign == item.sign && c.number == 0 && abs(c.red - (item.isRed ? 1 : 0)) < 0.01, "\(name) comes: a lantern and \u{201C}\(item.sign)\u{201D}\(item.isRed ? " in red" : "")")
            expect(abs(c.x + c.width / 2 - quiet.width / 2) < 0.01 && c.signX >= c.x - c.width / 2, "\(name): it grows to the left only, and the name has its room")
            run(e, 7)
            c = e.closed
            expect(isFull(c.lantern) && c.sign == 0 && c.number == 0 && abs(c.width - quiet.width - 30) < 0.5, "\(name), later: the lantern alone")
        }
        let two = engine(F.scene())
        run(two, 1)
        two.show(F.scene(8, "approval", "question")) { _ in 150 }
        run(two, 9)
        expect(isFull(two.closed.number) && two.number == 2, "two wait: the lantern with their number")
        expect(StudioEngine.swings(after: 3600) <= 9, "an hour of waiting moves the lantern \(StudioEngine.swings(after: 3600)) times, each later than the one before")
        // Answered, and nothing left.
        two.show(F.scene()) { _ in 150 }
        run(two, 4)
        expect(two.closed.lantern == 0 && abs(two.closed.width - quiet.width) < 0.01 && two.closed.gold < 0.001 && rests(two), "answered, the line is back")
        // Finished: green for a moment.
        let done = engine(F.scene(1))
        run(done, 2)
        var ended = F.scene(1)
        ended.agents[0].status = .finished
        done.show(ended) { _ in 150 }
        run(done, 1)
        expect(done.closed.green > 0.9 && done.closed.sign == 0, "the last one finished: the line is green")
        run(done, 4)
        expect(isBare(done.closed) && rests(done), "then quiet")
        // A notice, and that it waits for what needs you.
        done.tell("VPN is off")
        run(done, 2)
        expect(isFull(done.closed.sign) && done.sign == "VPN is off" && done.closed.lantern == 0 && !done.signIsRed, "a notice says its words, with no lantern")
        run(done, 5)
        expect(isBare(done.closed) && rests(done), "and goes after five seconds")
        done.standing = ("72%", false)
        run(done, 2)
        expect(isFull(done.closed.sign) && done.sign == "72%" && rests(done), "the plan's percent stays, and draws nothing")
        done.show(F.scene(1, "production")) { _ in 150 }
        run(done, 2)
        expect(done.sign == "Production" && done.closed.red > 0.99, "what needs you goes over it")
        // Turned back half way: it ends where it began.
        let back = engine(F.scene())
        run(back, 2)
        let before = back.closed
        for after in [0.03, 0.1, 0.2, 0.35, 0.6] { back.setOpen(true); run(back, after); back.setOpen(false); run(back, 3); expect(back.closed == before && !back.isRoomShown && rests(back), "opened for \(after) s and turned back, it is as it was") }
        // Reduce Motion: there at once.
        let calm = engine(F.scene())
        calm.calm = true
        calm.show(F.scene(8, "approval")) { _ in 150 }
        calm.step(1 / 60)
        expect(isFull(calm.closed.lantern) && isFull(calm.closed.sign) && calm.pace == .none, "with Reduce Motion it is there at once")
        calm.setOpen(true)
        calm.step(1 / 60)
        expect(calm.p.x == 1 && calm.pace == .none, "and so is the open notch, and nobody moves in it")
        // A screen without a camera: the same signs around a strip of its own.
        let flat = engine(F.scene(0))
        flat.hasCamera = false
        flat.notch = (120, 24)
        run(flat, 2)
        expect(abs(flat.closed.width - 120) < 0.01 && abs(flat.closed.height - 24) < 0.01 && abs(flat.closed.x) < 0.01 && rests(flat), "without a camera it is a small strip")
        flat.show(F.scene(8, "approval")) { _ in 150 }
        run(flat, 3)
        expect(isFull(flat.closed.lantern) && isFull(flat.closed.sign) && flat.closed.fit < 0.7, "with the same lantern, as small as the menu bar")
    }

    private static func limit() {
        let now = 1_000.0
        expect(!ClosedLimit.isOn(nil) && !ClosedLimit.isOn(["prod", "ram"]) && ClosedLimit.isOn(["ram", "limit"]), "limit: off unless it was saved")
        expect(ClosedLimit.saved(["ram"], on: true) == ["ram", "limit"] && ClosedLimit.saved(["limit", "ram"], on: false) == ["ram"] && ClosedLimit.saved(["limit"], on: true) == ["limit"] && ClosedLimit.saved(nil, on: false) == [], "limit: the switch changes its own name only")
        func used(_ percent: Double) -> LimitWindow { LimitWindow(usedPercent: percent, resetsAt: now + 60, minutes: nil) }
        func limits(_ five: Double, _ week: Double) -> ToolLimits { ToolLimits(fiveHour: used(five), weekly: used(week), plan: nil, at: now, source: "usage") }
        expect(ClosedLimit.make(limits(38, 71), now: now) == ClosedLimit(percent: 71, tone: .warning) && ClosedLimit.make(nil, now: now) == nil, "limit: the higher of the two, nothing when unknown")
        expect(LimitTone.of(five: nil, week: nil) == .calm && LimitTone.of(five: used(69), week: used(10)) == .calm && LimitTone.of(five: used(10), week: used(70)) == .warning && LimitTone.of(five: used(90), week: used(10)) == .alert, "limit: amber from 70, red from 90")
        expect(StudioMap.limitWord(limits(10, 89), now: now) == nil && StudioMap.limitWord(nil, now: now) == nil, "nothing is said of a plan that has enough left")
        expect(StudioMap.limitWord(limits(10, 94), now: now)?.text == "6% of the week left" && StudioMap.limitWord(limits(96, 91), now: now)?.text == "4% of the 5 hours left", "nearly out, it says which and how much is left")
    }

    // MARK: open

    /// Words of any length: the board never leaves its room, and no button moves or lies over another one.
    private static func room() {
        let view = StudioView(notch: CGSize(width: 220, height: 38)), box = CGRect(x: 0, y: 0, width: 796, height: 700)
        let window = NSWindow(contentRect: box, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.show(F.scene())
        view.setOpen(true)
        view.advance(2)
        func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.51 }
        /// Shows it, lets it come to rest, and looks at every button.
        func look(_ item: StudioItem, _ what: String, tallest: Double) -> [CGRect] {
            view.show(F.scene(items: [item]))
            view.advance(1.6)
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            let shape = view.shape, words = view.cards[item.card]
            expect(shape.maxY <= tallest + 0.5 && close(shape.width, 684), "\(what): \(Int(shape.height)) pt tall, in its room")
            let buttons = item.actions.compactMap { view.button(item.id, $0.id) }
            expect(buttons.count == item.actions.count && buttons.allSatisfy { shape.insetBy(dx: 20, dy: 4).contains($0) } && zip(buttons, buttons.dropFirst()).allSatisfy { $0.maxX <= $1.minX }, "\(what): every button inside, none over another: \(buttons.map { "\(Int($0.minX))-\(Int($0.maxX))" })")
            if let words {
                expect(words.board.seen.maxY <= words.counter.seen.minY + 0.5, "\(what): the words end above the counter")
                expect(buttons.allSatisfy { close(shape.maxY - $0.midY, shape.maxY - buttons[0].midY) && close($0.height, buttons[0].height) }, "\(what): the buttons stand in one row")
            } else { expect(false, "\(what): it is on the board") }
            return buttons.map { CGRect(x: $0.minX, y: shape.maxY - $0.maxY, width: $0.width, height: $0.height) }
        }
        let some = "Move the date step before the guest step and show the price while you choose, then keep the old flow behind a switch until two weeks have passed. "
        func text(_ n: Int) -> String { String(String(repeating: some, count: n / some.count + 1).prefix(n)) }
        guard let base = F.item("approval") else { return expect(false, "there is an approval") }
        for tallest in [612.0, 480] {
            view.setNotch(CGSize(width: 220, height: 38), tallest: tallest)
            var kept: [CGRect]?
            for n in [1, 12, 40, 60, 61, 90, 129, 130, 131, 260, 700, 3000] {
                for (kind, body) in [("command", StudioItem.Body.command(text(n))), ("sentence", .say(text(n))), ("plan", .plan(text(n).split(separator: ",").map(String.init))), ("change", .change([.init(kind: .removed, text: text(n)), .init(kind: .added, text: text(n / 2))], file: "~/" + text(n).replacingOccurrences(of: " ", with: "/"))),
                                     ("question", .ask(text(n), options: [.init(title: "Yes", detail: text(n / 3)), .init(title: "No"), .init(title: "Later")], isMany: false))] {
                    var item = base
                    item.id = "\(kind)-\(n)"
                    item.name = String(text(n).prefix(80))
                    item.what = n > 60 ? "wants to edit " + text(min(n, 200)).replacingOccurrences(of: " ", with: "-") : "wants to run"
                    item.body = body
                    let found = look(item, "a \(kind) of \(n) letters", tallest: tallest)
                    if let kept { expect(zip(kept, found).allSatisfy { close($0.minX, $1.minX) && close($0.minY, $1.minY) && close($0.width, $1.width) } && kept.count == found.count, "a \(kind) of \(n) letters: the buttons stay where they were") } else { kept = found }
                }
            }
            for (name, need) in F.needs { _ = look(StudioMap.item(need, now: F.now), name, tallest: tallest) }
        }
        // An option can be clicked once it is seen, and a menu over the room takes the clicks.
        view.setNotch(CGSize(width: 220, height: 38))
        if let question = F.item("question") {
            _ = look(question, "a question", tallest: 612)
            guard case .ask(_, let options, _) = question.body else { return expect(false, "a question has options") }
            let boxes = options.compactMap { view.option(question.id, $0.title) }
            expect(boxes.count == options.count && zip(boxes, boxes.dropFirst()).allSatisfy { $0.maxY <= $1.minY } && boxes.allSatisfy { $0.height >= 44 }, "each option has a row of its own, tall enough to hit")
        }
        view.setOpen(false)
        view.advance(3)
        expect(view.engine.isRoomShown == false && view.cards.values.allSatisfy { $0.board.isHidden && $0.counter.isHidden }, "closed, no word of it is left")
        window.contentView = nil
    }

    // MARK: words

    private static func about() {
        let now = F.now
        expect(StudioAbout.window(.healthy, now: now).lines.map(\.text) == ["All good"] && StudioAbout.window(.alert(2), since: now - 540, now: now).lines.map(\.text) == ["2 alerts, open 9 min"] && StudioAbout.window(.alert(1), now: now).lines.first?.tone == .red, "the window says how production is")
        expect(StudioAbout.window(.snoozed(1), until: now + 60, now: now).lines.first?.text.hasPrefix("1 alert, snoozed until ") == true && StudioAbout.window(.unknown, grey: "Needs access", now: now).lines.map(\.text) == ["Needs access"], "and that it is snoozed, or not checked")
        let limits = ToolLimits(fiveHour: LimitWindow(usedPercent: 41, resetsAt: now + 600, minutes: 300), weekly: LimitWindow(usedPercent: 86, resetsAt: now + 90_000, minutes: 10080), plan: nil, at: now, source: "usage")
        expect(StudioAbout.rail(limits, now: now)?.title == "Weekly limit 14% left" && StudioAbout.rail(limits, now: now)?.lines.last?.text == "5-hour limit 59% left" && StudioAbout.rail(nil, now: now) == nil, "the rail says both limits, the week first")
        expect(StudioAbout.reel(0, names: []) == nil && StudioAbout.reel(5, names: ["a", "b", "c", "d"])?.lines.map(\.text) == ["a", "b", "c", "2 more"], "the reel names three background tasks")
        func host(_ needs: Int, _ working: Int, _ alert: Bool = false) -> String? { StudioAbout.host(needs: needs, working: working, hasAlert: alert, quiet: "No agent is running.").lines.first?.text }
        expect(host(0, 0) == "No agent is running." && host(0, 2) == "2 agents working" && host(1, 2) == "1 needs you" && host(3, 0) == "3 need you" && host(1, 0, true) == "Watching production", "the notch's own character says the day")
        // VoiceOver, closed.
        expect(StudioAbout.closed(F.scene(0)) == "Nothing needs you" && StudioAbout.closed(F.scene(3)) == "3 agents working" && StudioAbout.closed(F.scene(8, "approval")) == "Booking payment fix wants to run", "VoiceOver hears the closed notch")
        expect(StudioAbout.closed(F.scene(8, "approval", "question", "failure")) == "Booking payment fix wants to run, 2 more", "and how many more there are")
        expect(StudioAbout.closed(F.scene(0), isLidAwake: true) == "Nothing needs you, staying awake with the lid closed", "and that the Mac stays awake with the lid closed")
        // The menu.
        expect(StudioAbout.menu(hasVPN: true).map(\.title) == ["VPN", "Setup", "Quit AI Notch"], "the menu has only what has no dashboard page")
        expect(StudioAbout.menu(hasVPN: false).map(\.title) == ["Setup", "Quit AI Notch"], "VPN is not offered while it is off in Setup")
        expect([StudioSpot.window, .rail, .reel, .host].map(StudioStage.pane) == [.production, .usage, .tasks, .today] && StudioStage.pane(.agent("a")) == nil, "each thing in the room has its dashboard page; an agent has its chat")
        // The notch could be pinned once: what an older version saved is dropped.
        let old = UserDefaults(suiteName: "AINotch.check.pin")
        old?.set(true, forKey: "notch.pinned")
        if let old { NotchController.forgetPin(old) }
        expect(old != nil && old?.object(forKey: "notch.pinned") == nil, "a notch pinned in an older version is not pinned any more")
        old?.removePersistentDomain(forName: "AINotch.check.pin")
        // An agent under the pointer.
        var agent = StudioScene.Agent(id: "a", name: "Parcel search", status: .working, step: "Writing the index", minutes: 26)
        expect(StudioOver.about(agent, item: nil) == StudioTag(title: "Parcel search", lines: [.init(text: "Writing the index, 26 min")]), "a character says its chat, its step and for how long")
        agent.status = .finished
        expect(StudioOver.about(agent, item: nil).lines.map(\.text) == ["Finished 26 min ago"], "or when it finished")
        agent.status = .failed
        expect(StudioOver.about(agent, item: F.item("stopped")).lines == [.init(text: "Stopped by an error", tone: .red)], "or what went wrong")
        // The light outside, by the hour.
        func sky(_ hour: Int) -> StudioScene.Sky? { Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()).map { .at($0) } }
        expect(sky(2) == .night && sky(6) == .dawn && sky(12) == .day && sky(18) == .dusk && sky(22) == .night, "the window's light follows the day")
        // A file by its own end, a plan's line by its number.
        expect(StudioBoardWords.path("~/Code/app/Home.tsx") == "~/Code/app/Home.tsx" && StudioBoardWords.path("/" + String(repeating: "folder/", count: 40) + "Home.tsx").hasSuffix("folder/Home.tsx") && StudioBoardWords.path("/" + String(repeating: "folder/", count: 40) + "Home.tsx").hasPrefix("\u{2026}/folder/"), "a long path keeps its end, in whole folders")
        let step = StudioBoardWords.planLine("  2. Show the **price**"), heading = StudioBoardWords.planLine("## Checks"), dash = StudioBoardWords.planLine("- No price")
        expect(step.mark == "2." && step.text == "Show the price" && step.indent == 12 && heading.isHeading && heading.text == "Checks" && dash.mark == "\u{2022}" && dash.text == "No price", "a plan's numbers, dashes and headings")
    }
}
