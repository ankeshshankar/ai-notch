import AppKit
import Combine
import DashCore
import NotchCore
import SwiftUI

/// The panel's content: the studio, fed from the app's state, and what a click in it does.
@MainActor
final class StudioStage: NSView {
    struct Stores { let sessions: SessionStore, builds: BuildStore, prod: ProdStore, machine: MachineStore, vpn: VPNStore, reviews: ReviewStore }

    let studio: StudioView
    private unowned let controller: NotchController
    let stores: Stores
    /// The VPN page over the room, and how tall it was, so it opens at its size.
    private var page: ClickThroughHostingView<AnyView>?, pageHeight = 220.0
    private var leaving: DispatchWorkItem?
    /// Finished chats that were opened from here, by when they finished: they only rest now.
    private var seen: [String: Double] = [:]
    /// Production's news that has been pointed at.
    private var pointed = 0
    private var needs: [NotchNeed] = []
    /// Which question of a prompt is on the board, by item, and when the board last turned to another one of the same item.
    private var pages: [String: Int] = [:], turnedAt = 0.0
    /// The agent the notch opened for by itself, once the board has turned to it.
    private var asked: AgentStop?
    private var isDue = false, isFirst = true
    private var bag: Set<AnyCancellable> = []
    private var look: NSKeyValueObservation?
    private var history: Task<Void, Never>?
    /// The newest thing that came while the notch was closed: the lantern is its, and the notch opens on it.
    private var newest: String?
    /// An answer is being shown until then: the next item is not on screen yet, so it takes no click.
    private var busyUntil = 0.0
    private var held: [String: (tool: StudioScene.Tool, since: Double)] = [:]
    private var said: Set<String> = [], words: [StudioMap.Word] = [], speaksUntil = 0.0
    /// Made-up agents for a preview (`--studio-scene 8,approval`).
    var made: StudioScene?

    init(controller: NotchController, stores: Stores) {
        self.controller = controller
        self.stores = stores
        studio = StudioView(notch: CGSize(width: controller.geometry.notchWidth, height: controller.geometry.notchHeight))
        super.init(frame: .zero)
        setNotch(controller.geometry)
        made = StudioFixture.asked
        studio.autoresizingMask = [.width, .height]
        addSubview(studio)
        studio.onShape = { [weak self] rect in self?.controller.shapeRect = rect }
        studio.onReady = { [weak self] in self?.busyUntil = 0; self?.refresh() }
        studio.actions = StudioActions(act: { [weak self] in self?.act($0, $1) }, pick: { [weak self] in self?.pick($0, $1) }, turn: { [weak self] in self?.turn($0) },
                                       dashboard: { [weak self] in self?.showDashboard() }, go: { [weak self] in self?.go($0) }, crew: { [weak self] in self?.leave(to: .agents) }, notice: { [weak self] in self?.open(notice: $0) }, choose: { [weak self] in self?.choose($0) }, open: { [weak self] in self?.controller.open() })
        look = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] app, _ in
            MainActor.assumeIsolated { self?.studio.setLight(app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua) }
        }
        let s = stores
        Publishers.MergeMany(s.sessions.objectWillChange, s.builds.objectWillChange, s.prod.objectWillChange, s.machine.objectWillChange, s.vpn.objectWillChange, s.reviews.objectWillChange,
                             s.sessions.approvals.objectWillChange, s.reviews.sessionLinks.objectWillChange, CommandsStore.shared.objectWillChange)
            .merge(with: HiddenFailures.shared.objectWillChange, StopWatcher.shared.objectWillChange, Reminders.shared.objectWillChange, NotchHistory.shared.objectWillChange, controller.pager.objectWillChange, EffectsPrefs.shared.objectWillChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                guard let self, !isDue else { return }
                isDue = true
                DispatchQueue.main.async { [weak self] in self?.isDue = false; self?.refresh() }
            }
            .store(in: &bag)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: told by the controller

    /// It opened, closed, or its page came or went.
    func follow() {
        if controller.isExpanded, history == nil, made == nil {
            let days = stores.sessions.dayHistory
            history = Task { await NotchHistory.shared.follow(days) }
        } else if !controller.isExpanded, let task = history { task.cancel(); history = nil }
        if controller.isExpanded, let newest { controller.pager.turn(to: newest); self.newest = nil }
        refresh()
    }
    func setNotch(_ g: NotchGeometry) { studio.setNotch(CGSize(width: g.notchWidth, height: g.notchHeight), hasCamera: g.hasNotch, tallest: Double(g.notchHeight + g.maxHeight)) }
    /// The pointer in the window's top-left points.
    func track(_ point: CGPoint?) { studio.track(controller.isExpanded ? point : nil, names: controller.isExpanded && NSEvent.modifierFlags.contains(.option)) }
    /// An answer was taken: whoever asked shows that it heard, then the next one comes.
    func answered(_ id: String, _ mood: StudioItem.Mood) {
        guard mood != .none else { return }
        busyUntil = Date().timeIntervalSince1970 + 1
        studio.react(id, mood)
    }

    /// Esc: what lies on top goes first, the menu, then the page. False when there is only the room.
    func back() -> Bool {
        if studio.over.isMenuOpen { studio.setMenu(false); return true }
        guard controller.isVPNOpen else { return false }
        controller.isVPNOpen = false
        return true
    }
    /// ← and →: the arrows on the board.
    func turn(_ by: Int) { controller.pager.move(by); refresh() }

    // MARK: clicks

    private func act(_ item: StudioItem, _ action: StudioItem.Action) {
        // It only brings the chat to the front, so it needs no moment.
        if action.id == "open", made == nil { if let id = item.agent { jump(id) }; return }
        tap(item) { need in
            let now = Date().timeIntervalSince1970
            switch (action.id, need) {
            case ("next", _): self.turn(item, 1)
            case ("back", _): self.turn(item, -1)
            case _ where self.made != nil: self.pretend(item, action.mood)
            case ("allow", .ask(let ask)), ("chat", .ask(let ask)), ("deny", .ask(let ask)):
                if let decision = StudioMap.decision(action.id) { self.controller.answer(ask.pending.id, decision) }
            case ("submit", .ask(let ask)):
                let picks = self.controller.pager.picks[item.id] ?? [:]
                self.stores.sessions.approvals.answerQuestions(ask.pending.id, picks: ask.pending.request.allQuestions.enumerated().map { i, q in q.options.filter { picks[i]?.contains($0) == true } })
                self.heard(ask)
            case ("answer", _):
                StopWatcher.shared.show(nil)
                self.turnedAt = now
                self.refresh()
            case ("quiet", .stuck(let stops)): StopWatcher.shared.notNow(stops); self.controller.dismiss()
            case ("quiet", _):
                if let stop = StopWatcher.shared.asking { StopWatcher.shared.notNow([stop]) }
                self.controller.dismiss()
            case ("why", .stuck(let stops)): self.controller.dismiss(); AgentsAim.open(stops)
            case ("hide", _): HiddenFailures.shared.hide(need); self.controller.stay()
            case ("log", .failure(let work)): if let url = work.url { self.controller.dismiss(); NSWorkspace.shared.open(url) }
            case ("send", .failure(let work)):
                guard let id = work.session else { return }
                self.stores.reviews.sessionLinks.handOver(work.mark, to: id)
                self.answered(item.id, action.mood)
            case ("alert", .production(let alert)): self.controller.dismiss(); ProductionAim.open(alert.first)
            case ("datadog", .production): self.controller.dismiss(); self.stores.prod.open()
            case ("snooze", .production): self.stores.prod.snooze(); self.controller.stay()
            case ("remind", .reminder(let due)): self.controller.dismiss(); Reminders.shared.act(.open, due.reminder)
            case ("later", .reminder(let due)): self.controller.dismiss(); Reminders.shared.act(.later, due.reminder)
            case ("done", .reminder(let due)): self.controller.dismiss(); Reminders.shared.act(.done, due.reminder)
            default: break
            }
        }
    }
    /// An option of a question: the answer itself when it is the only thing asked, else one more pick.
    private func pick(_ item: StudioItem, _ option: String) {
        tap(item) { need in
            guard case .ask(let ask) = need else { return }
            let all = ask.pending.request.allQuestions, page = item.page
            guard all.indices.contains(page), all[page].options.contains(option) else { return }
            if all.count == 1, !all[0].multiSelect {
                if self.made != nil { return self.pretend(item, .glad) }
                self.stores.sessions.approvals.answer(ask.pending.id, .answer, option: option)
                return self.heard(ask)
            }
            var picks = self.controller.pager.picks[item.id] ?? [:], these = picks[page] ?? []
            if !all[page].multiSelect { these = [option] } else if these.remove(option) == nil { these.insert(option) }
            picks[page] = these
            self.controller.pager.picks[item.id] = picks
            self.refresh()
            // One pick is all this question takes: the next one comes by itself.
            guard !all[page].multiSelect, page + 1 < all.count else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                guard self.pages[item.id] ?? 0 == page, self.controller.pager.pages.shown == item.id else { return }
                self.turn(item, 1)
            }
        }
    }
    /// Only what has been on the board for a moment takes an answer, another question of the same item too.
    private func tap(_ item: StudioItem, _ run: @escaping (NotchNeed) -> Void) {
        guard let need = needs.first(where: { $0.id == item.id }), Date().timeIntervalSince1970 - turnedAt >= 0.25 else { return }
        controller.pager.tap(item.id) { run(need) }
    }
    private func turn(_ item: StudioItem, _ by: Int) {
        guard case .ask(let ask)? = needs.first(where: { $0.id == item.id }) else { return }
        pages[item.id] = min(max(0, item.page + by), max(0, ask.pending.request.allQuestions.count - 1))
        turnedAt = Date().timeIntervalSince1970
        refresh()
    }
    private func heard(_ ask: NotchAsk) {
        guard !stores.sessions.approvals.pending.contains(where: { $0.id == ask.pending.id }) else { return }
        controller.stay()
        answered("ask:\(ask.pending.id)", .glad)
    }
    private func jump(_ id: String) {
        guard let session = stores.sessions.sessions.first(where: { $0.id == id }) else { return }
        controller.dismiss()
        Jump.to(session)
    }
    /// A preview's made-up item: done with.
    private func pretend(_ item: StudioItem, _ mood: StudioItem.Mood) {
        guard let was = made else { return }
        made = StudioFixture.scene(was.agents.count, items: was.items.filter { $0.id != item.id })
        controller.stay()
        answered(item.id, mood)
        refresh()
    }

    // MARK: the scene

    /// What needs you at this moment.
    private var waiting: [NotchNeed] { made.map { $0.items.compactMap { StudioFixture.need($0.id) } } ?? NeedsYou.make(store: stores.sessions, builds: stores.builds, prod: stores.prod, reviews: stores.reviews) }
    var count: Int { waiting.things }

    func refresh() {
        let now = Date().timeIntervalSince1970
        needs = waiting
        let ids = needs.map(\.id), asking = made == nil ? StopWatcher.shared.asking : nil
        let asks = asking.flatMap { stop in needs.first { need in switch need { case .ask, .chat: need.session == stop.session; default: false } }?.id }
        pages = pages.filter { ids.contains($0.key) }
        if !controller.isExpanded, !isFirst, let came = ids.last(where: { !studio.knows($0) }) { newest = came }
        if let newest, !ids.contains(newest) { self.newest = nil }
        var front = newest
        if controller.isExpanded {
            if asking != asked { asked = asking; if let asks { controller.pager.turn(to: asks) } }
            if now >= busyUntil { controller.pager.update(ids) }
            front = controller.pager.pages.shown
        } else { asked = nil }
        let items = needs.map { StudioMap.item($0, now: now, page: pages[$0.id] ?? 0, picks: controller.pager.picks[$0.id] ?? [:], asking: $0.id == asks ? asking : nil) }
        let isOpen = controller.isExpanded, release = made == nil && isOpen ? StudioAbout.release(stores.prod.snapshot.deploys, now: now) : nil
        var scene = made ?? self.scene(now, items, front)
        scene.items = items
        scene.front = front
        if made == nil { scene.release = release?.boat }
        isFirst = false
        studio.show(scene)
        studio.setStanding(limit(now))
        if isOpen { studio.hint(made == nil ? hints(now, scene, release?.line) : StudioFixture.hints(scene)) }
        showPage()
        studio.setOpen(isOpen)
        if !isOpen, made == nil { point(); speak(now) }
    }

    private func scene(_ now: Double, _ items: [StudioItem], _ front: String?) -> StudioScene {
        let store = stores.sessions, lanes = NotchHistory.shared.lanes
        var scene = StudioScene()
        // Whoever has something on the board looks the way that thing is; else the way its first one is.
        func own(_ id: String) -> StudioItem? { items.first { $0.id == front && $0.agent == id } ?? items.first { $0.agent == id } }
        var asked: [String: ApprovalRequest] = [:]
        for need in needs { if case .ask(let ask) = need { asked[ask.pending.request.session] = ask.pending.request } }
        let all = store.listed.compactMap { s -> StudioScene.Agent? in
            let item = own(s.id)
            guard let status = StudioMap.status(s, asks: item != nil, isRed: item?.isRed == true, now: now) else { return nil }
            var agent = StudioScene.Agent(id: s.id, name: store.title(of: s), status: status)
            // What it holds and says shows only inside; closed, a change of it is no reason to draw.
            let requests = NotchLaneRows.requests(s, history: lanes[s.id], now: now)
            agent.tool = tool(s, requests.last?.steps.last { $0.end == nil }?.phrase, now)
            if agent.status == .finished, seen[s.id] == s.finishedAt { agent.status = .resting }
            if controller.isExpanded {
                agent.step = NotchLaneRows.step(s, requests: requests, ask: asked[s.id])
                agent.minutes = (s.phase == .idle ? s.finishedAt : s.turnStartedAt).map { max(0, Int((now - $0) / 60)) } ?? 0
            }
            return agent
        }
        held = held.filter { id, _ in all.contains { $0.id == id } }
        (scene.agents, scene.extra) = StudioMap.agents(all)
        scene.production = stores.prod.hasOpenAlert ? .alert : stores.prod.snoozedCount != nil ? .snoozed : .fine
        let limits = shownLimits(store.claudeLimits), five = current(limits?.fiveHour, now: now)?.usedPercent, week = current(limits?.weekly, now: now)?.usedPercent
        scene.week = 1 - min(100, week ?? 0) / 100
        if let five, NotchFooter.limit(fiveHour: five, weekly: week)?.percent == five, five != week { scene.fiveHours = 1 - min(100, five) / 100 }
        scene.background = store.runningTasks
        scene.sky = StudioFixture.sky ?? .at(Date(timeIntervalSince1970: now))
        return scene
    }
    /// An agent changes its tool many times a minute; its hands keep one for a few seconds.
    private func tool(_ s: SessionState, _ phrase: String?, _ now: Double) -> StudioScene.Tool {
        let next = StudioMap.tool(s, phrase: phrase)
        if let had = held[s.id], had.tool == next || now - had.since < 4 { return had.tool }
        held[s.id] = (next, now)
        return next
    }

    /// Production's news: its item says its name again beside the closed notch; what has no item of its own (a release that
    /// looks worse, a Watchdog story) says it in words.
    private func point() {
        guard let news = stores.prod.headsUp, news.id != pointed else { return }
        pointed = news.id
        if needs.contains(where: { $0.id == "production" }) { studio.point(to: "production") } else { studio.tell(StudioMap.sign(news.title), isRed: true, for: 6) }
    }
    /// Setup → Look → Plan limit: the percent stays beside the closed notch.
    private func limit(_ now: Double) -> (text: String, isRed: Bool)? {
        guard EffectsPrefs.shared.limitOnNotch, made == nil, let limit = ClosedLimit.make(stores.sessions.claudeLimits, now: now) else { return nil }
        return (limit.text, limit.tone == .alert)
    }
    /// Something new to know, one at a time beside the closed notch, and only once.
    private func speak(_ now: Double) {
        var all: [StudioMap.Word] = []
        if stores.vpn.showsSlot { all.append(.init(id: "vpn", text: "VPN is off", seconds: 5)) }
        if stores.machine.showsSlot { all.append(.init(id: "memory", text: "Memory nearly full", seconds: 5)) }
        let prod = stores.prod
        if prod.hasUnseenAlert, !prod.hasOpenAlert { all.append(.init(id: "past", text: "Production had an alert", seconds: 5)) }
        if prod.hasDeployNews { all.append(.init(id: "deploy", text: "Deploy looks worse", seconds: 5)) }
        if prod.hasWatchdogNews { all.append(.init(id: "watchdog", text: "Watchdog has news", seconds: 5)) }
        if let word = StudioMap.limitWord(shownLimits(stores.sessions.claudeLimits), now: now) { all.append(word) }
        words = words.filter { word in all.contains { $0.id == word.id } } + all.filter { !said.contains($0.id) }
        said = Set(all.map(\.id))
        guard now >= speaksUntil, needs.isEmpty, !words.isEmpty else { return }
        let word = words.removeFirst()
        speaksUntil = now + word.seconds + 0.6
        studio.tell(word.text, for: word.seconds)
    }

    // MARK: what is said when asked

    private func hints(_ now: Double, _ scene: StudioScene, _ release: StudioTag.Line?) -> StudioHints {
        let s = stores, prod = s.prod, footer = NotchFooter.make(store: s.sessions, prod: prod)
        var out = StudioHints()
        out.window = footer.prod.map { state in
            let since = (prod.alertingMonitors.compactMap(\.triggeredAt) + prod.snapshot.incidents.compactMap(\.createdAt)).min()
            return StudioAbout.window(state, since: since, until: prod.isSnoozed ? prod.snoozedUntil : nil, grey: prod.greyReason, release: release, now: now)
        }
        out.rail = StudioAbout.rail(shownLimits(s.sessions.claudeLimits), now: now)
        let tasks = CommandsStore.shared.tasks.filter(\.isRunning).compactMap(\.plain) + CommandsStore.shared.commands.compactMap(\.plain)
        out.reel = StudioAbout.reel(scene.background, names: tasks.reduce(into: []) { if !$0.contains($1) { $0.append($1) } })
        let ended = s.sessions.listed.filter { $0.phase == .idle && !$0.isFailed }.compactMap { chat in chat.finishedAt.map { (name: s.sessions.title(of: chat), finishedAt: $0) } }
        out.host = StudioAbout.host(needs: needs.count, working: s.sessions.listed.filter { $0.phase == .working }.count, hasAlert: scene.frontItem?.id == "production", quiet: NotchNow.quietLine(ended, now: now))
        out.notices = NotchNow.notices(builds: s.builds, machine: s.machine, vpn: s.vpn).map { StudioNotice(id: $0.id, text: $0.text, isCalm: $0.isCalm) }
        out.menu = StudioAbout.menu(hasVPN: s.vpn.isOn)
        return out
    }

    /// A click on something in the room: an agent's question or chat, else the dashboard page it stands for.
    private func go(_ spot: StudioSpot) {
        switch spot {
        case .agent(let id):
            if let item = (needs.first { $0.id == controller.pager.pages.shown && $0.session == id } ?? needs.first { $0.session == id }) {
                controller.pager.turn(to: item.id)
                refresh()
            } else if made == nil {
                // Looked at: it puts its parcel down.
                if let s = stores.sessions.sessions.first(where: { $0.id == id }), let end = s.finishedAt { seen[id] = end }
                jump(id)
            }
        case .window, .rail, .reel, .host, .words: if let pane = Self.pane(spot) { leave(to: pane) }
        }
    }
    /// The dashboard page a thing in the room stands for.
    static func pane(_ spot: StudioSpot) -> DashPane? {
        switch spot {
        case .window: .production
        case .rail: .usage
        case .reel: .tasks
        case .host: .today
        case .agent, .words: nil
        }
    }
    /// The notch closes, whatever held it open, and the dashboard opens on that page.
    private func leave(to pane: DashPane) { controller.dismiss(); DashboardController.shared.show(pane: pane) }
    private func showDashboard() { controller.dismiss(); DashboardController.shared.show() }
    private func open(notice id: String) {
        switch id {
        case "vpn": controller.isVPNOpen = true
        case "memory": leave(to: .machine)
        case "review":
            // One review is read on its pull request; of several, the page lists them.
            let runs = NotchReviewRuns.shared.runs
            guard runs.count == 1, let id = runs[0].prID else { return leave(to: .pullRequests) }
            controller.dismiss()
            PRReviewWindowController.shared.openPullRequest(id: id)
        case "builds": leave(to: .builds)
        default: showDashboard()
        }
    }
    private func choose(_ id: String) {
        switch id {
        case "vpn": controller.isVPNOpen = true
        case "setup": controller.dismiss(); SetupWindowController.shared.show()
        case "quit": quit()
        default: break
        }
    }
    private func quit() {
        let s = stores
        let parts = [(s.sessions.working.count, "working"), (s.sessions.waiting.count, "waiting"), (s.builds.activeCount, "running")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        guard !parts.isEmpty else { return NSApp.terminate(nil) }
        let alert = NSAlert()
        alert.messageText = "Quit AI Notch?"
        alert.informativeText = "Running now: " + parts.joined(separator: ", ") + "."
        alert.addButton(withTitle: "Quit"); alert.addButton(withTitle: "Cancel")
        if alert.window.runModalAboveNotch({ alert.runModal() }) == .alertFirstButtonReturn { NSApp.terminate(nil) }
    }

    // MARK: the page

    /// VPN lies over the room. It is laid out only while someone can see it.
    private func showPage() {
        // Switched off in Setup while it was open: there is nothing to show.
        if controller.isVPNOpen, !stores.vpn.isOn { return controller.isVPNOpen = false }
        guard controller.isExpanded, controller.isVPNOpen else {
            // On the way shut the page goes with the notch.
            if controller.isExpanded { studio.setPage(nil) }
            guard page != nil, leaving == nil else { return }
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.leaving = nil; self?.page = nil; self?.studio.dropPage() } }
            leaving = work
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
        }
        leaving?.cancel()
        leaving = nil
        let g = controller.geometry, top = max(g.notchHeight, 38)
        if page == nil {
            let s = stores
            let body = NotchVPNPage(store: s.sessions, approvals: s.sessions.approvals, vpn: s.vpn, needs: { [weak self] in self?.needs ?? [] },
                                    back: { [weak self] in self?.controller.isVPNOpen = false }, maxHeight: min(g.maxHeight, 612 - top)) { [weak self] height in
                DispatchQueue.main.async { self?.pageGrew(Double(height + top)) }
            }
            let view = ClickThroughHostingView(rootView: AnyView(body.padding(.top, top).frame(width: g.pageWidth).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea().environment(\.hoverHub, controller.hover)))
            view.sizingOptions = []
            view.safeAreaRegions = []
            page = view
        }
        studio.setPage(page, width: g.pageWidth, height: pageHeight)
    }
    private func pageGrew(_ height: Double) {
        pageHeight = height
        if let page, controller.isExpanded, controller.isVPNOpen { studio.setPage(page, width: controller.geometry.pageWidth, height: height) }
    }
}
