import AppKit
import QuartzCore

// `AINotch --studio-bench [seconds]`, a dev check in a preview window with eight made-up agents: opens, closes, turns back
// half way and answers, and prints for each what the display, the main thread and the graphics processor did. `--closed`
// only stands closed, working and then quiet, and counts what is drawn. `--answers` asks through the built hook, which
// waits for its answer as it does in a chat, and answers by click and by key; it needs scratch folders in the environment.
@MainActor
final class StudioBench {
    nonisolated static let flag = "--studio-bench"
    private static var running: StudioBench?

    /// It starts itself again as a preview that opens and closes, before anything reads the arguments.
    nonisolated static func prepare() {
        var words = CommandLine.arguments
        guard words.contains(flag), !words.contains("--preview"), let path = Bundle.main.executablePath else { return }
        words += ["--preview", "--hover", "--theme", "dark"]
        if !words.contains(StudioFixture.flag), !words.contains("--answers") { words += [StudioFixture.flag, "8,approval"] }
        var pointers = words.map { strdup($0) } + [nil]
        execv(path, &pointers)
    }
    static func runIfAsked(_ controller: NotchController) {
        guard CommandLine.arguments.contains(flag), let stage = controller.stage, let window = NSApp.windows.first(where: { $0 is NotchPanel }) else { return }
        let bench = StudioBench(controller, stage, window)
        running = bench
        Task { await bench.run() }
    }

    private let controller: NotchController, stage: StudioStage, window: NSWindow
    private let probe = StudioProbe()
    private var period: Double { 1 / Double(window.screen?.maximumFramesPerSecond ?? 60) }

    private init(_ controller: NotchController, _ stage: StudioStage, _ window: NSWindow) {
        self.controller = controller
        self.stage = stage
        self.window = window
    }
    /// Keeps a picture of the notch in the folder named after `flag`, where one is.
    private func picture(_ name: String, _ flag: String) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count, !args[i + 1].hasPrefix("--") else { return }
        let folder = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        StudioRender.save(stage.studio, CGSize(width: 820, height: 664), to: folder.appendingPathComponent(name + ".png"))
    }
    private func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func run() async {
        await wait(2.5)
        if CommandLine.arguments.contains("--answers") { await answers() }
        if CommandLine.arguments.contains("--ways") { await ways() }
        guard StudioRenderer.shared != nil, let full = stage.made else { print("studio-bench: no Metal"); exit(2) }
        stage.studio.probe = probe
        let toggle = { self.controller.toggleFromKeyboard() }
        if CommandLine.arguments.contains("--closed") {
            for (name, count) in [("closed, eight at work", 8), ("closed, quiet", 0)] {
                stage.made = StudioFixture.scene(count)
                stage.refresh()
                await wait(2)
                _ = take()
                let cpu = Self.cpuSeconds()
                await wait(10)
                let got = take()
                print(String(format: "%@: %d frames drawn in 10 s, %d layer animations running, processor %.2f%% of one core", name, got.frames.count, window.contentView?.layer.map(Self.animations) ?? 0, (Self.cpuSeconds() - cpu) * 10))
            }
            exit(0)
        }
        print("studio-bench: \(StudioRenderer.shared!.name), \(window.screen.map { "\($0.maximumFramesPerSecond) Hz" } ?? "no screen"), \(Int(StudioView.canvas.width))x\(Int(StudioView.canvas.height)) pt at \(window.backingScaleFactor)x, 8 agents")
        toggle(); await wait(1); toggle(); await wait(0.8)
        print("the first opening is left out of the numbers: \(line(take()))")

        for _ in 0..<5 { toggle(); await wait(0.62); keep("open"); await wait(0.5); _ = take(); toggle(); await wait(0.55); keep("close"); await wait(0.3); _ = take() }
        for after in [0.08, 0.14, 0.22] {
            toggle(); await wait(after); toggle(); await wait(0.6); keep("turned back while opening"); await wait(0.3); _ = take()
            toggle(); await wait(1); _ = take(); toggle(); await wait(after); toggle(); await wait(0.6); keep("turned back while closing"); await wait(0.3); toggle(); await wait(0.8); _ = take()
        }
        toggle(); await wait(1.2); _ = take()
        for mood in [StudioItem.Mood.glad, .sad, .glad] {
            stage.made = StudioFixture.scene(8)
            stage.answered(full.items[0].id, mood)
            stage.refresh()
            await wait(1.1); keep("answered"); _ = take()
            stage.made = full
            stage.refresh()
            await wait(1.3); keep("the next one comes"); _ = take()
        }
        await wait(3); keep("open and at rest, 3 s")
        toggle(); await wait(0.8)
        for (name, all) in order.map({ ($0, kept[$0]!) }) { print("\(name): \(line(all))") }
        exit(0)
    }

    // MARK: the other ways through it

    /// `--ways [folder]`: every click that is not an answer: the menu, the VPN page, the way back, things in the room and
    /// notices with the dashboard page each opens, characters. With a folder it keeps a picture of the menu and the page.
    private func ways() async {
        var fails = 0
        func expect(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { fails += 1 } }
        let studio = stage.studio, over = studio.over
        func at(_ x: Double, _ y: Double) -> CGRect { CGRect(x: studio.bounds.midX + x - 1, y: y - 1, width: 2, height: 2) }
        func menu(_ id: String) -> Bool { click(over.button("studio:menu:\(id)")) }
        func press(_ key: Hotkeys.Key) { Hotkeys.shared.press(key, controller: controller, store: stage.stores.sessions) }
        /// What VoiceOver says, one after the other, asked the way it asks: SwiftUI builds its own part only then.
        func said(_ element: AXUIElement = AXUIElementCreateApplication(getpid()), _ depth: Int = 0) -> [String] {
            func value(_ name: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(element, name as CFString, &v) == .success ? v : nil }
            guard depth < 24, value(kAXRoleAttribute) as? String != kAXMenuBarRole else { return [] }
            let own = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute].compactMap { value($0) as? String }.first { !$0.isEmpty }
            return (depth > 0 ? own.map { [$0] } ?? [] : []) + (value(kAXChildrenAttribute) as? [AXUIElement] ?? []).flatMap { said($0, depth + 1) }
        }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(getpid()), "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        stage.made = StudioFixture.scene(8, "approval", "question", "failure"); stage.refresh(); await wait(0.5)
        expect(studio.accessibilityRole() == .button && studio.accessibilityValue() as? String == "Parcel reminders tests failed, 2 more", "closed, VoiceOver hears \(studio.accessibilityValue() ?? "nothing")")
        expect(studio.accessibilityPerformPress(), "and can press it"); await wait(1.2)
        expect(controller.isExpanded, "it opens")
        let order = Array(said().drop { $0 != "Parcel reminders" }), crew = stage.made!.agents.map(\.name)
        print("     in order: " + order.joined(separator: " | "))
        expect(order.contains("Send to agent"), "the board is first, with its buttons")
        expect(crew.allSatisfy { order.dropFirst().contains($0) } && ["Notch", "Production", "Menu", "Open the dashboard"].allSatisfy(order.contains), "then every character, the room and the marks")
        let guest = studio.accessibilityChildren()?.compactMap { $0 as? StudioVoice }.first { $0.accessibilityLabel() == "Visitor list redesign" }
        expect(guest?.accessibilityPerformPress() == true, "a waiting character can be pressed"); await wait(0.6)
        expect(studio.engine.front?.agent == "visitor", "its question comes to the board")
        press(.back); await wait(0.6)
        expect(studio.engine.front?.agent == "booking", "the left arrow goes one back")
        press(.on); press(.on); await wait(0.6)
        expect(studio.engine.front?.id == stage.made?.items.last?.id, "the right arrow goes on, twice")
        studio.setMenu(true); await wait(0.3)
        expect(said().contains("Setup"), "VoiceOver hears the menu")
        press(.shut); await wait(0.2)
        expect(!over.isMenuOpen && controller.isExpanded, "Esc closes the menu first")
        controller.isVPNOpen = true; await wait(0.8)
        press(.shut); await wait(0.6)
        expect(!controller.isVPNOpen && controller.isExpanded, "then the VPN page")
        press(.shut); await wait(0.8)
        expect(!controller.isExpanded, "then the notch")
        stage.made = StudioFixture.scene(8); stage.refresh()
        controller.toggleFromKeyboard()
        await wait(1)
        expect(controller.isExpanded, "opens by key")
        expect(click(studio.mark("Menu")), "the menu's mark is there"); await wait(0.3)
        expect(over.isMenuOpen, "the menu opens")
        _ = click(at(0, 150)); await wait(0.2)
        expect(!over.isMenuOpen && !controller.isVPNOpen && controller.isExpanded, "a click beside the menu only closes it")
        _ = click(studio.mark("Menu")); await wait(0.5)
        print("     the menu: " + StudioAbout.menu(hasVPN: true).filter { over.button("studio:menu:\($0.id)") != nil }.map(\.title).joined(separator: ", "))
        picture("menu", "--ways")
        expect(menu("vpn"), "the menu offers VPN"); await wait(1.2)
        expect(controller.isVPNOpen && !over.isMenuOpen && studio.engine.page != nil, "VPN opens, \(Int(studio.engine.page?.height ?? 0)) pt tall")
        let back = controller.hover.zones["page:back"] ?? .null, sides = studio.bounds.midX - controller.geometry.pageWidth / 2
        expect(back.minX >= sides && back.minX < sides + 40, "and stands inside the notch, its Back \(Int(back.minX - sides)) pt from the edge")
        picture("vpn", "--ways")
        // Held open for as long as the check needs it.
        controller.open(); await wait(0.8)
        expect(studio.engine.page == nil && studio.pageView == nil, "back in the room, and no page is kept")
        // What you go and read: the notch closes and the dashboard opens on its page. Each time it is closed again, which gives the focus back.
        let dashboard = DashboardController.shared
        func opens(_ what: String, _ pane: DashPane, _ press: () -> Bool) async {
            dashboard.state.pane = pane == .today ? .usage : .today
            if !controller.isExpanded { controller.toggleFromKeyboard() }
            controller.open(); await wait(0.9)
            let pressed = press(); await wait(0.9)
            expect(pressed && dashboard.isOpen && dashboard.state.pane == pane && !controller.isExpanded && studio.pageView == nil,
                   "a click on \(what): the dashboard shows \(dashboard.isOpen ? dashboard.state.pane.title : "nothing"), the notch is \(controller.isExpanded ? "open" : "closed")")
            dashboard.hide(); await wait(0.4)
        }
        for (name, x, y, pane) in [("the window", 0.0, 70.0, DashPane.production), ("the light rail", -150, 45, .usage), ("the reel", -54, 150, .tasks), ("the notch's own character", 0, 146, .today)] { await opens(name, pane) { click(at(x, y)) } }
        await opens("the mark of the dashboard", .today) { click(studio.mark("Open the dashboard")) }
        await opens("\u{201c}Memory nearly full\u{201d}", .machine) { studio.actions.notice("memory"); return true }
        await opens("\u{201c}1 build running\u{201d}", .builds) { studio.actions.notice("builds"); return true }
        await opens("\u{201c}Review 6/18\u{201d}", .pullRequests) { studio.actions.notice("review"); return true }
        stage.made?.extra = 2; stage.refresh()
        await opens("\u{201c}2 more\u{201d}", .agents) { click(over.button("studio:extra")) }
        controller.toggleFromKeyboard(); await wait(0.8)
        stage.made = StudioFixture.scene(8, "approval", "question"); stage.refresh(); await wait(1)
        if let other = studio.engine.crew.first(where: { $0.id == "visitor" }) {
            _ = click(at(StudioSize.slotX(other.slot), 120)); await wait(0.6)
            expect(studio.engine.front?.agent == "visitor", "a click on a waiting character brings its question to the board")
        }
        controller.open()
        controller.isVPNOpen = true; await wait(0.4)
        controller.toggleFromKeyboard(); await wait(0.8)
        expect(!controller.isExpanded && studio.pageView == nil, "closed with a page open: nothing of it is kept")
        controller.toggleFromKeyboard(); await wait(0.8)
        expect(!controller.isVPNOpen, "something needs you: it opens on that, not on the page")
        controller.toggleFromKeyboard()
        print(fails == 0 ? "every way works" : "\(fails) wrong")
        exit(fails == 0 ? 0 : 1)
    }

    // MARK: answers

    /// A prompt from a made-up chat, through the hook next to this app: what it printed, once it has ended.
    private final class Ask {
        let process = Process(), out = Pipe()
        /// `input`: a tool's own input; without one it is a command.
        init(_ id: String, _ command: String, tool: String = "Bash", input given: [String: Any]? = nil) throws {
            let hook = URL(fileURLWithPath: Bundle.main.executablePath!).deletingLastPathComponent().appendingPathComponent("ai-notch-hook")
            func event(_ more: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: ["session_id": id, "cwd": "/private/tmp"].merging(more) { $1 }) }
            func start(_ p: Process, _ data: Data, _ out: Any) throws {
                let input = Pipe()
                p.executableURL = hook
                p.standardInput = input
                p.standardOutput = out
                try p.run()
                input.fileHandleForWriting.write(data)
                try input.fileHandleForWriting.close()
            }
            let first = Process()
            try start(first, event(["hook_event_name": "UserPromptSubmit", "prompt": "Made-up task"]), FileHandle.nullDevice)
            first.waitUntilExit()
            if let given {
                try start(process, event(["hook_event_name": "PermissionRequest", "tool_name": tool, "tool_input": given]), out)
                return
            }
            let rule: [String: Any] = ["type": "addRules", "rules": [["toolName": "Bash", "ruleContent": command]], "behavior": "allow", "destination": "localSettings"]
            try start(process, event(["hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": command, "description": "Made-up command"], "permission_suggestions": [rule]]), out)
        }
        /// What it told the chat; the pipe can be read only once.
        lazy var heard = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        var said: String? { process.isRunning ? nil : heard }
    }
    private func click(_ item: String, _ action: String) -> Bool { click(stage.studio.button(item, action)) }
    private func pick(_ item: String, _ option: String) -> Bool { click(stage.studio.option(item, option)) }
    private func click(_ place: CGRect?) -> Bool {
        guard let r = place else { return false }
        let at = NSPoint(x: r.midX, y: window.frame.height - r.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
            window.sendEvent(e)
        }
        return true
    }
    private func answers() async {
        let env = ProcessInfo.processInfo.environment
        guard env["CLAUDE_NOTCH_SESSIONS"] != nil, env["CLAUDE_NOTCH_SOCKET"] != nil else { print("studio-bench --answers needs CLAUDE_NOTCH_SESSIONS and CLAUDE_NOTCH_SOCKET of its own"); exit(2) }
        var fails = 0
        func expect(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { fails += 1 } }
        let approvals = stage.stores.sessions.approvals
        func press(_ key: Hotkeys.Key) { Hotkeys.shared.press(key, controller: controller, store: stage.stores.sessions) }
        func id(_ command: String) -> String? { approvals.pending.first { $0.request.session == command }.map { "ask:\($0.id)" } }
        do {
            // By click, and not in its first moment.
            let one = try Ask("t-studio-1", "npm run made-up-one")
            for _ in 0..<40 where id("t-studio-1") == nil { await wait(0.1) }
            await wait(0.8)
            guard let first = id("t-studio-1") else { print("FAIL no prompt came"); exit(1) }
            expect(stage.studio.shape.width > controller.geometry.notchWidth, "closed, it shows that a chat waits")
            press(.toggle)
            await wait(0.12)
            _ = click(first, "allow")
            await wait(0.2)
            expect(one.process.isRunning, "a click in its first moment answers nothing")
            await wait(0.9)
            expect(controller.pager.pages.shown == first, "it opens on the prompt")
            expect(click(first, "allow"), "Allow once is there to click")
            await wait(0.6)
            expect(one.said?.contains(#""behavior":"allow""#) == true, "Allow once by click reaches the chat: \(one.said ?? "nothing")")
            expect(controller.isExpanded, "it stays open a moment after an answer")
            for _ in 0..<40 where controller.isExpanded { await wait(0.1) }
            expect(!controller.isExpanded, "then it closes by itself")
            // For this chat, by click.
            let two = try Ask("t-studio-2", "npm run made-up-two")
            for _ in 0..<40 where id("t-studio-2") == nil { await wait(0.1) }
            await wait(0.8)
            press(.toggle)
            await wait(1)
            // It stays above the VPN page, with its buttons whole: Deny, Allow once, and "…" for Allow for this chat.
            controller.isVPNOpen = true
            await wait(1)
            let words = stage.studio.pageView.map(ApprovalsSelfCheck.visibleText(of:)) ?? .failed("no page")
            expect(["VPN", "made-up-two", "Deny", "Allow once"].allSatisfy(words.has), "above the VPN page the prompt keeps its buttons (\(words.line))")
            picture("vpn-approval", "--answers")
            controller.isVPNOpen = false
            await wait(0.8)
            expect(id("t-studio-2").map { click($0, "chat") } == true, "Allow for this chat is there to click")
            await wait(0.6)
            expect(two.said?.contains(#""destination":"session""#) == true, "Allow for this chat stays with the chat: \(two.said ?? "nothing")")
            for _ in 0..<40 where controller.isExpanded { await wait(0.1) }
            // By key: two wait, and one press never answers both.
            let three = try Ask("t-studio-3", "npm run made-up-three"), four = try Ask("t-studio-4", "npm run made-up-four")
            for _ in 0..<40 where approvals.pending.count < 2 { await wait(0.1) }
            await wait(0.8)
            press(.toggle)
            await wait(1)
            press(.allow); press(.allow)
            await wait(0.2)
            press(.allow)
            await wait(0.3)
            let ended = [three, four].filter { !$0.process.isRunning }
            expect(ended.count == 1, "keys pressed twice at once answer one prompt, not two (\(ended.count))")
            expect(ended.first?.said?.contains(#""behavior":"allow""#) == true, "⌃⌥Y reaches the chat")
            await wait(1.6)
            press(.deny)
            await wait(0.6)
            let last = three === ended.first ? four : three
            expect(last.said?.contains(#""behavior":"deny""#) == true, "⌃⌥N reaches the other one: \(last.said ?? "nothing")")
            for _ in 0..<40 where controller.isExpanded { await wait(0.1) }

            // A question with one answer: the option is the answer.
            func comes(_ session: String) async -> String { for _ in 0..<40 where id(session) == nil { await wait(0.1) }; await wait(0.8); return id(session) ?? "" }
            func ask(_ text: String, _ options: [String], many: Bool = false) -> [String: Any] { ["question": text, "header": "Made-up", "multiSelect": many, "options": options.map { ["label": $0, "description": "About \($0)"] }] }
            let five = try Ask("t-studio-5", "", tool: "AskUserQuestion", input: ["questions": [ask("Which day?", ["Today", "Tomorrow"])]])
            var item = await comes("t-studio-5")
            press(.toggle); await wait(1)
            press(.allow); await wait(0.3)
            expect(five.process.isRunning, "a question is not answered by the allow key")
            expect(pick(item, "Tomorrow"), "an option is there to click")
            await wait(0.6)
            expect(five.said?.contains("Tomorrow") == true, "one click on an option reaches the chat: \(five.said ?? "nothing")")
            for _ in 0..<40 where controller.isExpanded { await wait(0.1) }

            // Two questions, the second with several answers; back and forth keeps the picks.
            let six = try Ask("t-studio-6", "", tool: "AskUserQuestion", input: ["questions": [ask("Which day?", ["Today", "Tomorrow"]), ask("Which ways?", ["Mail", "Messages", "Link"], many: true)]])
            item = await comes("t-studio-6")
            press(.toggle); await wait(1)
            _ = click(item, "next"); await wait(0.5)
            expect(stage.studio.option(item, "Mail") == nil, "Next waits for a pick")
            _ = pick(item, "Today"); await wait(1)
            expect(stage.studio.option(item, "Mail") != nil, "one pick brings the next question")
            _ = click(item, "submit"); await wait(0.4)
            expect(six.process.isRunning, "Send waits for every answer")
            _ = pick(item, "Link"); await wait(0.3)
            _ = pick(item, "Mail"); await wait(0.3)
            _ = click(item, "back"); await wait(0.8)
            expect(stage.studio.option(item, "Tomorrow") != nil, "Back goes to the first question")
            _ = click(item, "next"); await wait(0.8)
            _ = click(item, "submit"); await wait(0.6)
            expect(six.said?.contains("Mail, Link") == true && six.said?.contains("Today") == true, "Send carries every pick: \(six.said ?? "nothing")")
            for _ in 0..<40 where controller.isExpanded { await wait(0.1) }

            // A plan.
            let seven = try Ask("t-studio-7", "", tool: "ExitPlanMode", input: ["plan": "1. Made-up step\n2. Another one"])
            item = await comes("t-studio-7")
            press(.toggle); await wait(1)
            expect(click(item, "deny"), "Keep planning is there to click")
            await wait(0.6)
            expect(seven.said?.contains(#""behavior":"deny""#) == true, "Keep planning reaches the chat: \(seven.said ?? "nothing")")
            for ask in [one, two, three, four, five, six, seven] where ask.process.isRunning { ask.process.terminate() }
        } catch { expect(false, "\(error)") }
        print(fails == 0 ? "studio-bench --answers: all as expected" : "studio-bench --answers: \(fails) failed")
        exit(fails == 0 ? 0 : 1)
    }

    // MARK: what it says

    private struct Take { var frames: [StudioProbe.Frame] = [], gpu: [Double] = [], shown: [Double] = [], gaps: [Double] = [], late: [Double] = [], missed = 0, when: [Double] = [] }
    private var kept: [String: Take] = [:], order: [String] = []
    private func take() -> Take {
        var t = Take(frames: probe.frames, gpu: probe.gauge.gpu.take(), shown: probe.gauge.shown.take().filter { $0 > 0 }.sorted())
        probe.frames = []
        t.gaps = zip(t.frames.dropFirst(), t.frames).map { $0.time - $1.time }
        t.late = zip(t.shown.dropFirst(), t.shown).map { $0 - $1 }
        for (one, next) in zip(t.frames, t.frames.dropFirst()) {
            let n = Int(((next.time - one.time) / period).rounded()) - max(1, Int((one.next / period).rounded()))
            if n > 0 { t.missed += n; t.when.append(next.time - t.frames[0].time) }
        }
        return t
    }
    private func keep(_ name: String) {
        let t = take()
        if kept[name] == nil { order.append(name); kept[name] = t; return }
        kept[name]!.frames += t.frames; kept[name]!.gpu += t.gpu; kept[name]!.shown += t.shown; kept[name]!.gaps += t.gaps; kept[name]!.late += t.late; kept[name]!.missed += t.missed; kept[name]!.when += t.when
    }
    private func line(_ t: Take) -> String {
        func at(_ list: [Double], _ share: Double) -> String { list.isEmpty ? "-" : String(format: "%.2f", list.sorted()[min(list.count - 1, Int(Double(list.count) * share))] * 1000) }
        func three(_ list: [Double]) -> String { "\(at(list, 0.5)) / \(at(list, 0.95)) / \(at(list, 1))" }
        let slow = t.late.filter { $0 > 1.5 * period }.count
        return """
        \(t.frames.count) frames, ms as median / 95th / worst
            between frames \(three(t.gaps)), \(t.missed) later than asked\(t.when.isEmpty ? "" : " (seconds in: \(t.when.map { String(format: "%.2f", $0) }.joined(separator: " ")))"); on the screen \(three(t.late)), \(slow) of \(t.shown.count) longer than one step
            graphics processor \(three(t.gpu)); main thread \(three(t.frames.map(\.work))), of it computing \(three(t.frames.map(\.processor)))
        """
    }
    private static func animations(_ layer: CALayer) -> Int { (layer.animationKeys()?.count ?? 0) + (layer.sublayers ?? []).reduce(0) { $0 + animations($1) } }
    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }
}
