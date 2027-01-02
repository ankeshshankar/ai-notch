import AppKit
import NotchCore
import SwiftUI

// `AINotch --tasks-page-check`: the Background tasks page. Its groups, order, filter and search on made-up tasks, the same
// numbers as the notch's own count, and in a real window nobody sees: nothing moves under the pointer, Stop reaches the task that
// was clicked, and a scan draws only the lines it changed.
@MainActor
enum TasksPageCheck {
    typealias F = TasksPageFixture
    typealias Say = (Bool, String) -> Void

    static func run() -> Int32 {
        var checks = 0, failures = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        F.seat()
        groups(expect); order(expect); search(expect); held(expect); picture(expect); words(expect); feed(expect); live(expect); scale(expect)
        print("tasks-page-check: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }

    // MARK: Groups and numbers

    private static func groups(_ expect: Say) {
        let input = F.input("normal"), book = TasksBook(input), s = book.state(filter: .all, sort: .active, query: "")
        expect(Set(s.groups.map(\.id)) == ["t0", "t1", "t2", "t3", "t4", "t5", TasksBook.terminals], "a group for every chat, and one for your terminals")
        expect(s.shownRows == input.tasks.count + input.commands.count, "every task and every command has one line: \(s.shownRows)")
        expect(Set(s.groups.flatMap(\.rows).map(\.id)).count == s.shownRows, "no line twice")
        // The notch counts the same lists the same way.
        let notch = CommandsCount(tasks: input.tasks, commands: input.commands)
        expect(s.count == notch && notch.words == ["12 running", "1 long command", "2 in your terminals"], "the notch's numbers: \(notch.words)")
        expect(s.groups.reduce(0) { $0 + $1.running } == notch.all, "the groups' running add up to them")
        expect(s.houses.reduce(0) { $0 + $1.running } == notch.all && s.houses.reduce(0) { $0 + $1.windows.count } == s.shownRows, "the houses have a window for each, lit when it runs")
        expect(s.ended == input.tasks.count { !$0.isRunning } && s.failed == 2, "ended \(s.ended), failed \(s.failed)")
        // Stop was clicked on both; one of them has ended since.
        var clicked = input; clicked.stopping = ["t1|b", "t1|f"]
        let after = TasksBook(clicked).rows
        expect(after["t1|b"]?.isStopping == true && after["t1|f"]?.isStopping == false, "a task that ended says how, not \u{201C}Stopping\u{201D}: \(after["t1|f"]?.state ?? "not there")")
        func group(_ id: String) -> TasksPageState.Group? { s.groups.first { $0.id == id } }
        func row(_ id: String) -> TasksPageState.Row? { s.groups.flatMap(\.rows).first { $0.id == id } }
        expect(group("t1").map { [$0.name, $0.tool, $0.folder, $0.counts, $0.cpu, $0.memory] } == ["Visitor list redesign", "Claude Code", "mobile-app", "4 running, 1 ended, 1 failed", "363%", "3.4 GB"], "a chat's line: \(group("t1")?.counts ?? "")")
        expect(group(TasksBook.terminals)?.chat == nil && group("t3")?.chat == "t3", "a chat can be shown, your terminals cannot")
        expect(group("t4")?.rows.first?.kind == .long, "a long command stands with its chat")
        // Nothing invented.
        expect(row("t0|d").map { [$0.cpu, $0.memory, $0.command] } == ["", "", ""] && row("t0|d")?.canStop == false, "a helper has no process: no figures and no Stop")
        expect(row("t1|e").map { $0.cpu + $0.memory } == "" && row("t1|e")?.canStop == false && row("t1|e")?.state == "Failed 1 m ago", "an ended one: \(row("t1|e")?.state ?? "")")
        expect(row("t2|b")?.isCode == true && row("t2|b")?.command == "" && row("t2|b")?.title == "python3 -m http.server 8000", "without a plain line the command is the title, once")
        expect(row("t0|a")?.ports == [3000, 9229] && row("t0|a")?.canStop == true, "ports and Stop where there is a process")
        expect(row("c3")?.cpu == "" && row("c2")?.cpu == "3%", "under one percent says nothing")
        for name in F.names where name != "off" {
            let i = F.input(name), t = TasksBook(i).state(filter: .all, sort: .active, query: "")
            expect(t.count == CommandsCount(tasks: i.tasks, commands: i.commands) && t.shownRows == i.tasks.count + i.commands.count && t.ended == i.tasks.count { !$0.isRunning }, "\(name): the same numbers as the notch")
        }
        expect(F.state("off").groups.isEmpty && F.state("off").isOff && !F.state("first").hasScanned, "off and not known yet are not the same as nothing")
        var two = input
        two.commands.append(.init(id: "l1", pid: 1, start: input.now - 50, text: "sleep 99", owner: "backend (ended)", sessionId: nil, fromAgent: true, cwd: "/work/backend", cpu: 0, memory: 0, ports: [], plain: nil))
        let left = TasksBook(two).state(filter: .all, sort: .active, query: "").groups.first { $0.id.hasPrefix("left") }
        expect(left?.name == "backend" && left?.chat == nil && left?.memory == "", "what an ended chat left running has its own group: \(left?.name ?? "")")
        expect(TasksBook.memory(nil) == "" && TasksBook.memory(0) == "" && TasksBook.memory(412 << 20) == "410 MB" && TasksBook.memory(1180 << 20) == "1.2 GB" && TasksBook.cpu(nil) == "" && TasksBook.cpu(3.42) == "342%", "sizes and shares in words")
    }

    // MARK: Filter and order

    private static func order(_ expect: Say) {
        let book = TasksBook(F.input("normal"))
        func list(_ f: TasksFilter = .all, _ s: TasksSort = .active) -> [TasksPageState.Group] { book.state(filter: f, sort: s, query: "").groups }
        func ids(_ g: [TasksPageState.Group]) -> [String] { g.map(\.id) }
        expect(list(.running).flatMap(\.rows).allSatisfy(\.isRunning) && list(.running).flatMap(\.rows).count == 15, "Running: only what runs")
        expect(list(.ended).flatMap(\.rows).allSatisfy { $0.end != nil } && list(.ended).flatMap(\.rows).count == 6, "Ended: what is over, the failed ones too")
        expect(list(.failed).flatMap(\.rows).map(\.id).sorted() == ["t1|e", "t5|a"], "Failed: what reported that it failed, not what was stopped")
        expect(list(.failed).first { $0.id == "t1" }?.counts == "4 running, 1 ended, 1 failed", "a filter does not change what a chat's line says")
        expect(ids(list()) == ["t1", "t4", "t2", "t0", "t3", TasksBook.terminals, "t5"] || ids(list()).first == "t1" && ids(list()).last == "t5", "most active first, a chat where all is over last: \(ids(list()))")
        expect(ids(list(.all, .longest)).prefix(2) == [TasksBook.terminals, "t0"] && ids(list(.all, .longest)).last == "t5", "longest running: \(ids(list(.all, .longest)))")
        expect(ids(list(.all, .memory)).prefix(3) == ["t1", "t0", "t4"], "most memory: \(ids(list(.all, .memory)))")
        expect(list(.all, .memory).first { $0.id == "t1" }?.rows.prefix(2).map(\.id) == ["t1|b", "t1|a"], "also within a chat")
        for s in TasksSort.allCases { for g in list(.all, s) { let running = g.rows.map(\.isRunning); expect(running == running.sorted { $0 && !$1 }, "\(s), \(g.name): what is over stands under what runs") } }
        // A few percent more or less move nothing.
        var a = F.input("normal"); let before = ids(TasksBook(a).state(filter: .all, sort: .active, query: "").groups)
        for (k, v) in a.busy { a.busy[k] = v * 1.02 }
        for (k, u) in a.use { a.use[k] = .init(cpu: u.cpu.map { $0 * 1.02 }, memory: u.memory + (2 << 20)) }
        expect(ids(TasksBook(a).state(filter: .all, sort: .active, query: "").groups) == before, "small changes of the share do not move a chat")
    }

    private static func search(_ expect: Say) {
        func found(_ q: String, _ f: TasksFilter = .all) -> [String] { F.state("normal", filter: f, query: q).groups.flatMap(\.rows).map(\.id).sorted() }
        expect(found("visitor").count == 6, "a chat's name finds all its tasks: \(found("visitor"))")
        expect(found("PAYMENT TESTS") == ["t0|b"], "a plain line, in any case: \(found("PAYMENT TESTS"))")
        expect(found("svgo") == ["t5|b"], "a command")
        expect(found(":8081") == ["t1|a"] && found("6006") == ["c2"], "a port")
        expect(found("mobile-app").count == 8 && found("design-kit storybook") == ["c2"], "a folder, and two words that stand in different places")
        expect(found("visitor", .failed) == ["t1|e"] && found("nothing like this").isEmpty, "with the filter, and nothing")
        expect(F.state("normal", query: "zzz").count == F.state("normal").count, "a search does not change what runs")
    }

    // MARK: Under the pointer

    private static func held(_ expect: Say) {
        let input = F.input("normal"), shown = TasksBook(input).state(filter: .all, sort: .active, query: "")
        var later = input
        later.tasks.removeAll { $0.id == "t1|f" || $0.sessionId == "t5" }             // gone from the list
        if let k = later.tasks.firstIndex(where: { $0.id == "t1|b" }) { later.tasks[k].end = .completed; later.tasks[k].endedAt = later.now - 1 }
        later.tasks.append(.init(id: "t3|new", taskId: "new", sessionId: "t3", owner: "t3", kind: .shell, plain: "New one", command: "true", start: later.now, pid: 4, pidStart: 1))
        later.busy["t0|a"] = 6; later.use["t0|a"] = .init(cpu: 6, memory: 900 << 20)
        let book = TasksBook(later), fresh = book.state(filter: .all, sort: .active, query: ""), kept = book.held(shown, fresh)
        expect(kept.groups.map { [$0.id] + $0.rows.map(\.id) } == shown.groups.map { [$0.id] + $0.rows.map(\.id) }, "held: every line is where it was")
        expect(fresh.groups.first?.id == "t0" && kept.groups.first?.id == "t1", "held: another chat is busier now and waits")
        func row(_ s: TasksPageState, _ id: String) -> TasksPageState.Row? { s.groups.flatMap(\.rows).first { $0.id == id } }
        expect(row(kept, "t0|a")?.cpu == "600%" && row(kept, "t1|b")?.end == .completed && row(kept, "t1|b")?.canStop == false, "held: the figures and the states are the new ones")
        expect(row(kept, "t1|f")?.isGone == true && row(kept, "t1|f")?.canStop == false && row(kept, "t5|a")?.isGone == true, "held: what is gone stays, and cannot be stopped")
        expect(kept.waiting == 1 && fresh.waiting == 0 && row(kept, "t3|new") == nil, "held: a new one waits, and is counted")
        expect(kept.count == fresh.count && kept.houses == fresh.houses, "held: the headline and the picture go on")
    }

    private static func picture(_ expect: Say) {
        for size in [CGSize(width: 980, height: 620), CGSize(width: 1440, height: 900), CGSize(width: 1920, height: 1200), CGSize(width: 2560, height: 1440)] {
            for name in ["normal", "one", "ended", "many", "long"] {
                let s = F.state(name), at = TasksPlace(PageRoom(size), isWhole: false), set = TasksHouses(s.houses, place: at), what = "\(name) at \(Int(size.width))"
                expect(set.all.count + set.more == s.houses.count, "\(what): every chat has a house or is counted")
                expect(zip(set.all, set.all.dropFirst()).allSatisfy { $0.left + $0.width < $1.left } && (set.all.last.map { $0.left + $0.width } ?? 0) <= size.width - at.room.pad + 1, "\(what): no house covers another")
                expect(set.all.allSatisfy { set.top($0) >= at.sky }, "\(what): the headline is free")
                expect(set.all.allSatisfy { h in (h.house.windows.count + h.columns - 1) / h.columns * Int(set.pitch.height * 10) <= Int((at.floor - set.top(h) - h.roof) * 10) + 1 }, "\(what): every window has room in its house")
                expect(size.height - at.ground > 320, "\(what): room for the list")
            }
        }
        // More chats than houses: the ones where something runs come first.
        var houses = (0..<200).map { TasksPageState.House(id: "h\($0)", name: "H", windows: [$0 % 2 == 0 ? .lit : .dark]) }
        let set = TasksHouses(houses, place: TasksPlace(PageRoom(CGSize(width: 980, height: 620)), isWhole: false))
        expect(set.more > 0 && set.all.count + set.more == 200 && set.all.allSatisfy { $0.house.running == 1 }, "200 chats: \(set.all.count) houses, all awake, and \(set.more) more")
        houses = [.init(id: "h", name: "H", windows: Array(repeating: .lit, count: 500))]
        let big = TasksHouses(houses, place: TasksPlace(PageRoom(CGSize(width: 980, height: 620)), isWhole: false))
        expect(big.all.count == 1 && big.top(big.all[0]) >= big.place.sky, "500 tasks in one chat: the house keeps under the headline")
    }

    private static func words(_ expect: Say) {
        func w(_ name: String) -> [String] { let w = TasksWords(state: F.state(name)); return [w.headline, w.line] }
        expect(w("normal") == ["12 tasks are running", "Also 1 long command and 2 in your terminals. Together they use 682% CPU and 6.3 GB. 6 ended lately, 2 of them failed."], "\(w("normal"))")
        expect(w("one") == ["1 task is running", "It uses 2% CPU and 410 MB."], "\(w("one"))")
        expect(w("ended") == ["No task is running", "2 ended lately, 1 of them failed."], "\(w("ended"))")
        expect(w("empty")[0] == "Nothing running in the background" && w("off")[0] == "The list is off" && w("first")[0] == "Looking at what runs", "nothing, off and not known yet say so")
        // A log that could not be read: none is never said, and the number has what the chat last said.
        expect(w("blind") == ["No task is known to run", "1 log not read, so there may be some."], "\(w("blind"))")
        expect(w("unread")[0] == "15 tasks are running" && w("unread")[1].hasPrefix("2 logs not read, 3 said to run. Also 1 long command and 2 in your terminals. Together they use 661% CPU and ") && w("unread")[1].hasSuffix(" GB. 6 ended lately, 2 of them failed."), "\(w("unread"))")
        // In the smallest window too the line is there to its end.
        let room = PageRoom(CGSize(width: 980, height: 620)), least = room.w - 2 * room.pad
        for name in F.names { let wide = DKFit.width(w(name)[1], 13, .regular); expect(wide <= least, "\(name): all of the line fits at 980x620: \(Int(wide)) of \(Int(least))") }
        var over = F.input("ended"), one = F.input("one"); over.unread = 1; one.unread = 1
        func say(_ i: TasksBook.Input) -> [String] { let w = TasksWords(state: TasksBook(i).state(filter: .all, sort: .active, query: "")); return [w.headline, w.line] }
        expect(say(over) == ["No task is known to run", "1 log not read, so there may be some. 2 ended lately, 1 of them failed."], "\(say(over))")
        expect(say(one) == ["1 task is running", "1 log not read, so there may be more. The known one uses 2% CPU and 410 MB."], "\(say(one))")
        func noStop(_ name: String) -> [String] { F.state(name).groups.flatMap(\.rows).filter { !$0.noStop.isEmpty }.map(\.id) }
        expect(noStop("unread") == ["t1|a"] && noStop("normal").isEmpty && noStop("many").isEmpty, "No Stop stands only where the process is not certain: \(noStop("unread")) \(noStop("normal"))")
        for name in F.names { expect(!TasksWords(state: F.state(name)).line.contains(". .") && !TasksWords(state: F.state(name)).line.contains("  "), "\(name): the line reads well") }
    }

    private static func feed(_ expect: Say) {
        let feed = TasksPageFeed()
        expect(!feed.state.hasScanned, "before the first scan the page says it looks")
        feed.take(F.input("normal"))
        let first = feed.state.groups.map(\.id)
        var later = F.input("normal"); later.busy["t0|a"] = 6
        feed.hold(true); feed.take(later)
        expect(feed.state.groups.map(\.id) == first, "feed: held while it is pointed at")
        feed.show(filter: .all, sort: .longest, query: "")
        expect(feed.state.groups.first?.id == TasksBook.terminals, "feed: another order is there at once")
        feed.show(filter: .all, sort: .active, query: ""); feed.take(F.input("normal")); feed.take(later)
        feed.hold(false)
        expect(feed.state.groups.first?.id == "t0", "feed: let go, and it is in order")
        var times = 0
        let watch = feed.$state.dropFirst().sink { _ in times += 1 }
        feed.take(later)
        expect(times == 0, "feed: a scan that found nothing new publishes nothing")
        watch.cancel()
    }

    // MARK: In a window

    /// The page on a feed of its own, as it is in the dashboard.
    @MainActor private final class Live: ObservableObject {
        let feed = TasksPageFeed()
        @Published var filter = TasksFilter.all
        @Published var sort = TasksSort.active
        /// The page says somebody is in its list.
        var isHeld = false
        var stopped: [String] = [], shown: [String] = [], ports: [Int] = []
        lazy var actions = TasksActions(stop: { [unowned self] in stopped.append($0) }, chat: { [unowned self] in shown.append($0) }, port: { [unowned self] in ports.append($0) }, hold: { [unowned self] in isHeld = $0; feed.hold($0) }, order: feed.actions.order, setup: {})
    }
    private struct Root: View {
        @ObservedObject var live: Live
        @ObservedObject var feed: TasksPageFeed
        var body: some View { TasksBoard(state: feed.state, filter: $live.filter, sort: $live.sort, actions: live.actions).padding(.top, DK.bar) }
    }

    private static func live(_ expect: Say) {
        PagesLiveCheck.begin()
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: "AXEnhancedUserInterface")
        let live = Live()
        live.feed.take(F.input("normal"))
        let size = CGSize(width: 1440, height: 900), stage = PagesLiveCheck.Stage(Root(live: live, feed: live.feed), size)
        defer { stage.close() }
        func middle(_ i: PagesLiveCheck.Item) -> CGPoint { CGPoint(x: i.frame.midX, y: i.frame.midY) }
        func button(_ name: String) -> PagesLiveCheck.Item? { stage.find("AXButton", name) }
        guard let stop = button("Stop Build the app for the simulator") else { return expect(false, "VoiceOver finds Stop with the name of its task") }
        expect(button("Show chat Visitor list redesign") != nil && button("Open localhost port 8081") != nil && button("Stop Write the search tests") == nil, "Show chat, the ports by name, and no Stop for a helper")
        // The first click asks, and while it asks nothing moves, whatever a scan brings.
        stage.click(middle(stop))
        expect(live.stopped.isEmpty && button("Confirm stop Build the app for the simulator") != nil, "one click stops nothing")
        var later = F.input("normal")
        later.busy["t0|a"] = 6
        later.tasks.insert(.init(id: "t1|new", taskId: "new", sessionId: "t1", owner: "t1", kind: .shell, plain: "New and busy", command: "true", start: later.now - 9000, pid: 4, pidStart: 1), at: 0); later.busy["t1|new"] = 9
        live.feed.take(later); stage.settle()
        let now = button("Confirm stop Build the app for the simulator")?.frame.midY ?? -100
        expect(abs(now - stop.frame.midY) < 1, "the line stands still while another chat gets busier and a new task comes")
        expect(button("1 new") != nil, "what waits is counted")
        stage.move(middle(stop)); stage.click(middle(stop))
        expect(live.stopped == ["t1|b"], "the second click stops the line that was clicked: \(live.stopped)")
        stage.move(CGPoint(x: 800, y: 130))
        expect(live.feed.state.groups.first?.id == "t1" && live.feed.state.groups.first?.rows.first?.id == "t1|new" || live.feed.state.waiting == 0, "then the list is in order again")
        // Two lines: the second takes the question over.
        if let a = button("Stop Start the app's dev server"), let b = button("Stop Build the app for the simulator") {
            live.stopped = []
            stage.click(middle(a)); stage.click(middle(b))
            expect(live.stopped.isEmpty, "a click on another Stop asks for that one: \(live.stopped)")
            stage.click(middle(b))
            expect(live.stopped == ["t1|b"], "and stops that one: \(live.stopped)")
        } else { expect(false, "both Stops are there") }
        live.shown = []
        if let show = button("Show chat of Write the search tests") { stage.click(middle(show)); expect(live.shown == ["t1"], "a helper's Show chat brings its chat: \(live.shown)") } else { expect(false, "a helper has Show chat") }
        if let port = button("Open localhost port 8081") { stage.click(middle(port)); expect(live.ports == [8081], "a port opens") }
        // Fold by mouse.
        if let head = stage.tree().first(where: { $0.role == "AXButton" && $0.label == "Visitor list redesign" && $0.value.contains("open") }) {
            stage.click(CGPoint(x: head.frame.minX + 60, y: head.frame.midY))
            expect(button("Stop Build the app for the simulator") == nil && stage.tree().contains { $0.label == "Visitor list redesign" && $0.value.contains("folded") }, "a click on a chat's line folds it")
            live.feed.take(F.input("normal")); stage.settle()
            expect(button("Stop Build the app for the simulator") == nil, "and it stays folded after a scan")
            // Its house in the picture opens it again.
            let set = TasksHouses(live.feed.state.houses, place: TasksPlace(PageRoom(size), isWhole: false))
            if let h = set.all.first(where: { $0.house.id == "t1" }) { stage.click(CGPoint(x: h.left + h.width / 2, y: set.place.floor - 20)) }
            expect(button("Stop Build the app for the simulator") != nil, "a click on its house opens it")
        } else { expect(false, "VoiceOver finds the chat's line, open") }
        // The pointer alone is enough: it rests on a line, and nothing moves until it leaves.
        // Again if the system took the made-up pointer away between the move and the scan: that is a hand that left.
        var order: [String] = []
        for _ in 0..<5 {
            stage.move(CGPoint(x: 800, y: 130)) { !live.isHeld }; live.feed.take(F.input("normal")); stage.settle()
            order = live.feed.state.groups.map(\.id)
            stage.move(CGPoint(x: 300, y: 620)) { live.isHeld }; live.feed.take(later); stage.settle()
            if live.isHeld { break }
        }
        expect(live.feed.state.groups.map(\.id) == order && live.feed.state.waiting == 1, "the pointer on the list keeps it still: \(live.feed.state.waiting) waiting, \(live.feed.state.groups.map(\.id)) was \(order)")
        stage.move(CGPoint(x: 800, y: 130)) { !live.isHeld }; stage.settle()
        expect(live.feed.state.waiting == 0 && live.feed.state.groups.contains { $0.rows.contains { $0.id == "t1|new" } }, "and lets it go when it leaves")
        // A filter that hides everything of some chats, and back.
        live.filter = .failed; live.feed.show(filter: .failed, sort: .active, query: ""); stage.settle()
        expect(stage.tree().contains { $0.label == "Check the types" } && button("Show chat Parcel search") == nil, "Failed shows the failed ones, open")
        // The keys: fold and open the first chat, go down to its first task that can be stopped, stop it with Delete, twice.
        live.filter = .all; live.feed.show(filter: .all, sort: .active, query: ""); stage.move(CGPoint(x: 800, y: 130)) { !live.isHeld }; stage.settle()
        guard let first = live.feed.state.groups.first(where: { $0.rows.contains(where: \.canStop) }), let row = first.rows.firstIndex(where: \.canStop), let at = live.feed.state.groups.firstIndex(where: { $0.id == first.id }) else { return expect(false, "a task that can be stopped") }
        func isFolded(_ i: Int) -> Bool { stage.tree().contains { $0.label == live.feed.state.groups[i].name && $0.value.contains("folded") } }
        for _ in 0..<6 where !isFolded(0) { stage.tab(); stage.up(); stage.down(); for _ in 0..<12 { stage.up() }; stage.press(123, "\u{F702}", [.numericPad, .function]) }
        expect(isFolded(0), "the left arrow folds the chat the keys are on")
        stage.enter()
        expect(!isFolded(0), "Return opens it again")
        live.stopped = []
        for _ in 0..<(live.feed.state.groups[..<at].reduce(0) { $0 + 1 + $1.rows.count } + row + 1) { stage.down() }
        stage.hold(51, "\u{7F}")
        expect(live.stopped.isEmpty && button("Confirm stop " + first.rows[row].title) != nil, "Delete asks for a second press, however long it is held: \(live.stopped), \(first.rows[row].title)")
        stage.press(51, "\u{7F}")
        expect(live.stopped == [first.rows[row].id], "which stops the task: \(live.stopped)")
    }

    /// Forty chats with ten tasks each.
    private static func scale(_ expect: Say) {
        let live = Live()
        live.feed.take(F.many())
        let size = CGSize(width: 1440, height: 900), stage = PagesLiveCheck.Stage(Root(live: live, feed: live.feed), size)
        defer { stage.close() }
        stage.settle(20)
        expect(live.feed.state.shownRows == 404, "404 lines: \(live.feed.state.shownRows)")
        let seen = stage.tree().count { $0.role == "AXButton" && ($0.label.hasPrefix("Stop ") || $0.label.hasPrefix("Show chat of")) }
        expect(seen > 8 && seen < 80, "only the lines in sight are made: \(seen) buttons")
        func visible() -> [TasksPageState.Row] { Array(live.feed.state.groups.flatMap(\.rows).prefix(60)) }
        for turn in 1...4 {
            let before = visible()
            TasksRowLine.drawn = 0
            live.feed.take(F.many(turn: turn)); stage.settle(6)
            let after = visible(), changed = zip(before, after).count { $0 != $1 }
            expect(TasksRowLine.drawn <= changed + 2 && changed < 20, "scan \(turn): \(TasksRowLine.drawn) lines drawn, \(changed) of the first 60 changed")
        }
        let started = Date()
        var states = 0
        for turn in 0..<20 { states += TasksBook(F.many(turn: turn)).state(filter: .all, sort: .active, query: "step 1").shownRows }
        let each = -started.timeIntervalSinceNow / 20 * 1000
        print(String(format: "404 tasks: the page's state is made in %.1f ms (%d lines found)", each, states / 20))
    }
}
