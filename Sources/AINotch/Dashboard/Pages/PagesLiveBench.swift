import AppKit
import DashCore
import ReviewCore
import SwiftUI

/// What the main thread does while Agents, Branches, Pull requests, a pull request's own page and Background tasks are used, on made-up
/// data in the whole window frame. The window is on the screen but not to be seen, lets every click through and never takes the focus.
/// `AINotch --pages-live-bench [agents|branches|chats|pull-requests|own-page|tasks] [--size 980x620] [--light] [--drawn]`;
/// how to read the lines: Kit/DashTurns.swift. Measure with a release build.
@MainActor enum PagesLiveBench {
    nonisolated static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--pages-live-bench") else { return }
        MainActor.assumeIsolated { run(arguments) }
        exit(0)
    }

    typealias Stage = PagesLiveCheck.Stage

    /// What the bench changes, and the pages show.
    @MainActor private final class Way: ObservableObject {
        @Published var page = AgentsPageModel(AgentsSample.make(20))
        @Published var look = AgentsLook.list
        @Published var requests = "sixty"
        @Published var query = ""
        /// The state of the opened pull request; nil: the list.
        @Published var own: String?
        @Published var ui = PullRequestDetailUI()
    }
    private struct Root<Page: View>: View {
        let pane: DashPane
        @ObservedObject var way: Way
        @ViewBuilder let page: () -> Page
        var body: some View {
            DashShell {
                DashBar(pane: pane, counts: .sample, width: $0, prompt: DashBarWords.prompt(pane), query: $way.query, pick: { _ in }) {
                    if pane == .agents { AgentsLookSwitch(look: $way.look) }
                }
            } page: { page().padding(.top, DK.bar) }
        }
    }
    private struct Agents: View {
        @ObservedObject var way: Way
        let lanes: BranchesLanes
        var body: some View { AgentsContent(page: way.page, branches: lanes, look: way.look, query: way.query) }
    }
    private struct Requests: View {
        @ObservedObject var way: Way
        private static let states = Dictionary(uniqueKeysWithValues: ["failed", "passed", "running", "long"].map { ($0, PullRequestDetailFixture.shown($0).state) })
        var body: some View {
            if let own = way.own, let state = Self.states[own] { PullRequestDetailBoard(state: state, ui: $way.ui, actions: .init()) } else {
                PullRequestsBoard(state: PullRequestsFixture.state(way.requests, query: way.query), actions: .init())
            }
        }
    }

    private static func run(_ arguments: [String]) {
        PagesLiveCheck.begin()
        let sides = DashRender.option("--size", arguments).map { $0.split(separator: "x").compactMap { Double($0) } } ?? [], size = sides.count == 2 ? CGSize(width: sides[0], height: sides[1]) : CGSize(width: 1440, height: 900)
        let parts: [(String, () -> Void)] = [("agents", { agents(size, arguments) }), ("branches", { branches(size, arguments) }), ("chats", { chats(size, arguments) }),
                                             ("pull-requests", { requests(size, arguments) }), ("own-page", { ownPage(size, arguments) }), ("tasks", { tasks(size, arguments) })]
        let asked = parts.filter { arguments.contains($0.0) }
        print("pages-live-bench \(Int(size.width))x\(Int(size.height)), one frame of a 120 Hz screen is 8.3 ms")
        for (_, go) in asked.isEmpty ? parts : asked { go() }
    }

    /// One page on its stage, with its own watch.
    @MainActor private final class Bench {
        let stage: Stage, turns: DashTurns, name: String
        init<V: View>(_ name: String, _ view: V, _ size: CGSize, _ arguments: [String], turns: DashTurns) {
            self.name = name; self.turns = turns
            stage = Stage(view, size)
            stage.window.appearance = NSAppearance(named: arguments.contains("--light") ? .aqua : .darkAqua)
            // Over a full-screen app too, or nothing is drawn and nothing can be measured.
            stage.window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            stage.window.orderFrontRegardless()
            Stage.spin(1.5)
            print("== \(name): seen \(stage.window.occlusionState.contains(.visible)), \(stage.window.backingScaleFactor)x")
        }
        func go(_ what: String, _ seconds: Double = 0.5, _ act: () -> Void) {
            Stage.spin(0.05); turns.clear(); act(); Stage.spin(seconds); turns.line("\(name), \(what)")
        }
        func each<T>(_ what: String, _ all: [T], _ seconds: Double, _ act: (T) -> Void) { go(what) { for one in all { act(one); Stage.spin(seconds) } } }
        /// The pointer, from the window's top left corner.
        func point(_ x: Double, _ y: Double) {
            let p = NSPoint(x: x, y: stage.size.height - y)
            stage.window.acceptsMouseMovedEvents = true; stage.window.pointer = p
            guard let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: stage.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
            stage.window.sendEvent(e)
            if let band = stage.band { band.mouseMoved(with: e) }
        }
        func along(_ what: String, from a: CGPoint, to b: CGPoint) {
            go(what) { for i in 0...50 { let t = Double(i) / 50; point(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t); Stage.spin(0.012) } }
            point(4, 4); Stage.spin(0.3)
        }
        func scroll() {
            func find(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(find) }
            let long = stage.window.contentView.map(find)?.filter { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 40 } ?? []
            guard !long.isEmpty else { return print("\(name): no list is longer than its place") }
            for (i, s) in long.enumerated() {
                let clip = s.contentView, end = (s.documentView?.frame.height ?? 0) - clip.bounds.height
                go("list \(i + 1) of \(long.count) scrolled down and back") {
                    for k in 0...120 { let part = CGFloat(1 - abs(Double(k) / 60 - 1)); clip.scroll(to: NSPoint(x: 0, y: end * part)); s.reflectScrolledClipView(clip); Stage.spin(0.008) }
                }
            }
        }
        func rest(_ what: String) {
            Stage.spin(1.5); turns.clear()
            let used = DashTurns.used(); Stage.spin(4)
            print(String(format: "%@, %@: %d turns in 4 s, processor %.2f%% of one core", name, what, turns.take().count, (DashTurns.used() - used) * 25))
        }
        func end() { stage.close(); Stage.spin(0.3) }
    }
    /// One for all: each would watch for ever.
    private static let turns = DashTurns()

    private static func agents(_ size: CGSize, _ arguments: [String]) {
        let way = Way(), lanes = BranchesSample.lanes(17), room = PageRoom(size), rows = way.page.snapshot.rows
        let b = Bench("Agents", Root(pane: .agents, way: way) { Agents(way: way, lanes: lanes) }, size, arguments, turns: turns)
        let map = AgentsStreet(way.page.snapshot, room: room, filter: nil, query: ""), side = Double(room.pad) + 200
        b.along("the pointer over the houses", from: CGPoint(x: 30, y: Double(map.quay) - 30), to: CGPoint(x: size.width - 30, y: Double(map.quay) - 30))
        b.along("the pointer over the rows", from: CGPoint(x: side, y: Double(map.ground) + 50), to: CGPoint(x: side, y: size.height - 60))
        b.each("ten opened", Array(rows.prefix(10)), 0.35) { way.page.picked = $0.id }
        b.scroll()
        if let head = map.heads.last {
            let chip = CGPoint(x: head.x + 14, y: map.quay + room.pick(24, 17))
            b.go("a count chosen") { b.stage.click(chip) }
            b.go("and let go") { b.stage.click(chip) }
        }
        func changed(_ tone: DKTone) -> AgentsPageModel {
            var s = AgentsSample.make(20)
            if let i = s.snapshot.rows.lastIndex(where: { $0.tone == .working }) { s.snapshot.rows[i].tone = tone; s.snapshot.rows.insert(s.snapshot.rows.remove(at: i), at: tone == .waiting ? 0 : s.snapshot.rows.count) }
            return AgentsPageModel(s)
        }
        b.go("an agent finishes", 1.2) { way.page = changed(.done) }
        b.go("an agent asks", 1.2) { way.page = changed(.waiting) }
        b.go("search", 0.8) { way.query = "book" }
        b.go("search ends", 0.8) { way.query = "" }
        b.go("to Branches", 1) { way.look = .branches }
        b.go("back to the list", 1) { way.look = .list }
        b.rest("at rest")
        b.end()
    }

    private static func branches(_ size: CGSize, _ arguments: [String]) {
        let way = Way(), run = BranchesSample.run(17), now = BranchesSample.zero + 900, model = BranchesModel(sample: run, chat: BranchesSample.chat, now: now), lanes = BranchesLanes(sample: model)
        way.look = .branches; way.page = AgentsPageModel(BranchesSample.page(run, now: now, withPrompt: true))
        let b = Bench("Branches", Root(pane: .agents, way: way) { Agents(way: way, lanes: lanes) }, size, arguments, turns: turns)
        let h = size.height, w = size.width, live = run.on(at: now).filter { $0 != BranchRun.chat && run.isLive($0, at: now) }
        b.along("the pointer over the houses", from: CGPoint(x: 30, y: h * 0.29), to: CGPoint(x: w - 30, y: h * 0.29))
        b.along("the pointer over the lines", from: CGPoint(x: w * 0.05, y: h * 0.625), to: CGPoint(x: w * 0.7, y: h * 0.625))
        b.along("the pointer over the names", from: CGPoint(x: w * 0.75, y: h * 0.45), to: CGPoint(x: w * 0.75, y: h * 0.84))
        b.each("each opened", live, 0.35) { model.selected = $0 }
        b.go("closed") { model.selected = nil }
        b.go("a count chosen") { model.filter = .working }
        b.go("and let go") { model.filter = nil }
        b.go("all finished shown", 0.8) { model.all = true }
        b.go("folded again", 0.8) { model.all = false }
        b.go("the last 20 minutes", 0.8) { model.near = true }
        b.go("the whole run", 0.8) { model.near = false }
        b.go("six seconds of the replay", 6) { model.seek(run.start); model.play() }
        b.go("back to live", 0.8) { model.goLive() }
        b.rest("at rest")
        b.end()
    }

    private static func chats(_ size: CGSize, _ arguments: [String]) {
        let way = Way(), lanes = BranchesSample.lanes(17, chats: 6, isMany: true), now = BranchesSample.zero + 900
        way.look = .branches; way.page = AgentsPageModel(BranchesSample.page(BranchesSample.run(17), now: now, withPrompt: true, chats: 6))
        let b = Bench("Six chats", Root(pane: .agents, way: way) { Agents(way: way, lanes: lanes) }, size, arguments, turns: turns)
        let h = size.height, w = size.width
        b.along("the pointer over the lanes", from: CGPoint(x: w * 0.4, y: h * 0.42), to: CGPoint(x: w * 0.4, y: h * 0.84))
        b.go("a count chosen") { lanes.filter = .working }
        b.go("and let go") { lanes.filter = nil }
        b.go("a chat opened", 1) { lanes.open("s-two") }
        b.go("back to all", 1) { lanes.back() }
        b.go("six seconds of the replay", 6) { lanes.seek(lanes.shown.start); lanes.play() }
        b.go("back to live", 0.8) { lanes.goLive() }
        b.rest("at rest")
        b.end()
    }

    private static func requests(_ size: CGSize, _ arguments: [String]) {
        let way = Way(), b = Bench("Pull requests", Root(pane: .pullRequests, way: way) { Requests(way: way) }, size, arguments, turns: turns), room = PageRoom(size)
        let map = PullRequestsStreet(PullRequestsFixture.state("sixty"), room: room), h = size.height
        b.along("the pointer over the quay", from: CGPoint(x: 30, y: Double(map.quay) - 14), to: CGPoint(x: size.width - 30, y: Double(map.quay) - 14))
        for part in [PullRequestsStreet.Part.yours, .waiting] {
            let x = Double(map.column(part).x) + 60
            b.along("the pointer over \(part.title)", from: CGPoint(x: x, y: Double(map.ground) + 30), to: CGPoint(x: x, y: h - 50))
        }
        b.scroll()
        b.go("other pull requests come", 1.2) { way.requests = "normal" }
        b.go("back to sixty", 1.2) { way.requests = "sixty" }
        b.go("search", 0.8) { way.query = "visitor" }
        b.go("search ends", 0.8) { way.query = "" }
        b.go("one opened", 1) { way.own = "failed" }
        b.go("back to the list", 1) { way.own = nil }
        b.rest("at rest")
        b.end()
    }

    private static func ownPage(_ size: CGSize, _ arguments: [String]) {
        let way = Way(); way.own = "failed"
        let b = Bench("Own page", Root(pane: .pullRequests, way: way) { Requests(way: way) }, size, arguments, turns: turns), h = size.height, w = size.width
        b.along("the pointer over the doors", from: CGPoint(x: 30, y: h * 0.38), to: CGPoint(x: w - 30, y: h * 0.38))
        b.along("the pointer over the list", from: CGPoint(x: w * 0.1, y: h * 0.5), to: CGPoint(x: w * 0.1, y: h * 0.92))
        b.along("the pointer over the findings", from: CGPoint(x: w * 0.7, y: h * 0.5), to: CGPoint(x: w * 0.7, y: h * 0.92))
        b.scroll()
        b.each("six others opened", ["passed", "running", "long", "failed", "passed", "failed"], 0.6) { way.own = $0 }
        let modes: [(String, PullRequestDetailUI.Mode)] = [("changed files", .files), ("commits", .commits), ("reviewers", .reviewers), ("the full report", .report)]
        for (name, mode) in modes {
            b.go("\(name) opened", 0.7) { way.ui.mode = mode }
            b.go("\(name) closed", 0.7) { way.ui.mode = .overview }
        }
        b.rest("at rest")
        b.end()
    }

    private struct Tasks: View {
        @ObservedObject var feed: TasksPageFeed
        @State private var filter = TasksFilter.all
        @State private var sort = TasksSort.active
        var body: some View { TasksBoard(state: feed.state, filter: $filter, sort: $sort, actions: TasksActions(hold: feed.actions.hold)).onChange(of: filter) { show() }.onChange(of: sort) { show() } }
        private func show() { feed.show(filter: filter, sort: sort, query: "") }
    }
    /// Forty chats with ten tasks each. A scan comes every three seconds while the page is seen, as the app does it.
    private static func tasks(_ size: CGSize, _ arguments: [String]) {
        let feed = TasksPageFeed(), way = Way()
        feed.take(TasksPageFixture.many())
        let b = Bench("Background tasks, 404", Root(pane: .tasks, way: way) { Tasks(feed: feed) }, size, arguments, turns: turns), at = TasksPlace(PageRoom(size), isWhole: false)
        b.along("the pointer over the houses", from: CGPoint(x: 30, y: Double(at.floor) - 14), to: CGPoint(x: size.width - 30, y: Double(at.floor) - 14))
        b.along("the pointer over the rows", from: CGPoint(x: 300, y: Double(at.ground) + 80), to: CGPoint(x: 300, y: size.height - 50))
        b.scroll()
        b.each("ten scans", Array(1...10), 0.3) { feed.take(TasksPageFixture.many(turn: $0)) }
        b.go("search", 0.8) { feed.show(filter: .all, sort: .active, query: "parcel") }
        b.go("search ends", 0.8) { feed.show(filter: .all, sort: .active, query: "") }
        b.go("only the ended ones", 0.8) { feed.show(filter: .ended, sort: .active, query: "") }
        b.go("all again", 0.8) { feed.show(filter: .all, sort: .active, query: "") }
        b.rest("at rest")
        // As in the app: a scan every three seconds.
        turns.clear()
        let used = DashTurns.used()
        for turn in 11...14 { feed.take(TasksPageFixture.many(turn: turn)); Stage.spin(3) }
        print(String(format: "Background tasks, 404, with a scan every 3 s: processor %.2f%% of one core", (DashTurns.used() - used) / 12 * 100))
        b.end()
    }
}
