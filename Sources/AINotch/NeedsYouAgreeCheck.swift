import BoardCore
import DashCore
import Foundation
import NotchCore

/// One made-up day, every place that says how many things need you: the closed notch, the opened notch (its page and its
/// Agents panel), Today, and the count behind them. Part of `--notch-selfcheck`. Real stores with nothing started: no
/// network, no Keychain, no socket, and a session folder of its own.
@MainActor
enum NeedsYouAgreeCheck {
    static func run(_ expect: (Bool, String) -> Void) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("needs-check-\(UUID().uuidString)", isDirectory: true)
        let before = getenv("CLAUDE_NOTCH_SESSIONS").map { String(cString: $0) }, wasHidden = WorkCounts.hiddenFailures
        setenv("CLAUDE_NOTCH_SESSIONS", base.path, 1)
        defer {
            if let before { setenv("CLAUDE_NOTCH_SESSIONS", before, 1) } else { unsetenv("CLAUDE_NOTCH_SESSIONS") }
            WorkCounts.hiddenFailures = wasHidden
            StopWatcher.shared.injectForCheck(stuck: [])
            try? FileManager.default.removeItem(at: base)
        }
        guard DayLog.root.path.hasPrefix(base.path) else { return expect(false, "the count check has a folder of its own") }
        let wasReminders = Reminders.shared, reminders = Reminders(defaults: nil)
        Reminders.shared = reminders
        defer { Reminders.shared = wasReminders }
        var hidden: Set<String> = []
        WorkCounts.hiddenFailures = { hidden }

        // Two alerts (one thing), a chat that waits, a chat with two prompts (one thing), a stopped chat, and the
        // failed tests of the sample pull requests.
        let now = Date().timeIntervalSince1970
        func chat(_ id: String, _ phase: Phase) -> SessionState {
            var s = SessionState(id: id, cwd: "/tmp/\(id)", now: now - 900)
            s.phase = phase; s.turnStartedAt = now - 900; s.updatedAt = now - 60
            return s
        }
        var waiting = chat("waits", .waiting), stopped = chat("stopped", .idle)
        waiting.waitingSince = now - 60
        stopped.failure = "server_error"; stopped.failedAt = now - 120; stopped.finishedAt = now - 120
        let sessions = SessionStore(), reviews = ReviewStore(), builds = BuildStore(), machine = MachineStore(), vpn = VPNStore()
        sessions.injectForCheck([waiting, stopped, chat("asks", .waiting), chat("works", .working)])
        func prompt(_ id: String) -> ApprovalRequest { ApprovalRequest(id: id, session: "asks", agent: nil, agentType: nil, tool: "Bash", server: nil, detail: "npm test", sessionRules: [], since: now - 30) }
        sessions.approvals.injectForCheck([prompt("p1"), prompt("p2")])
        reviews.loadFixtures()
        var production = ProdSnapshot()
        production.access = .ok; production.monitorsAt = now
        production.monitors = [ProdMonitor(id: 1, name: "Checkout is slow", status: "Alert", triggeredAt: now - 600), ProdMonitor(id: 2, name: "Login errors", status: "Alert", triggeredAt: now - 500)]

        func agree(_ prod: ProdStore, _ what: String, clock: Bool = false, _ change: () -> Void = {}) -> Int {
            let board = ReleaseBoardModel(board: ReleaseBoardStore(fixture: true), sessions: sessions, builds: builds, reviews: reviews, prod: prod), today = TodayModel(board)
            defer { withExtendedLifetime(board) {} }
            today.setVisible(true)
            defer { today.setVisible(false) }
            change()
            // The two clocks: a second for the notch, 15 seconds for Today.
            if clock { sessions.tickForCheck(); today.rebuild() }
            // Long enough for a change to be told, much shorter than the page's own clock (15 s).
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let count = WorkCounts.live(board, now: clock ? Date().timeIntervalSince1970 : now).needsYou
            let page = NeedsYou.make(store: sessions, builds: builds, prod: prod, reviews: reviews)
            let panel = NotchQueue.make(store: sessions, builds: builds, prod: prod, machine: machine, vpn: vpn, needs: page)
            let all = ["page": page.things, "panel": panel.itemCount, "today": today.snapshot.needsYou ?? -1, "today's list": today.snapshot.needs.count]
            expect(all.values.allSatisfy { $0 == count }, "\(what): every place says \(count): \(all.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" })")
            // The pull requests among them: the Pull requests page, and the list beside a single one.
            let counts = WorkCounts.live(board, now: clock ? Date().timeIntervalSince1970 : now), prs = reviews.mine + reviews.toReview
            let shown = PullRequestsData.make(.init(prs: prs, counts: counts, now: now)), side = beside(board, prs, now: clock ? Date().timeIntervalSince1970 : now)
            let requests = counts.pullRequestsNeedingYou
            expect(shown.failed.count + shown.review.count == requests.count + counts.failures.filter { $0.pullRequest == nil }.count && side == requests.count,
                   "\(what): \(requests.count) pull requests need you, beside a single one too: page \(shown.failed.count) failed and \(shown.review.count) to review, list \(side)")
            // The closed notch says the first one, and how many pages follow it.
            var scene = StudioScene()
            scene.items = page.map { StudioMap.item($0, now: now) }
            let said = StudioAbout.closed(scene)
            expect(scene.items.first.map { said == "\($0.name) \($0.what)" + (page.count > 1 ? ", \(page.count - 1) more" : "") } ?? (count < 1 && said == "Nothing needs you"), "\(what): and the closed notch in words: \(said)")
            return count
        }
        // Through the review's own model, with one that needs me pinned and one whose repository is not on this Mac.
        func beside(_ board: ReleaseBoardModel, _ prs: [PullRequest], now: Double) -> Int {
            let list = PRListSource(), name = "needs-check-\(UUID().uuidString)"
            guard let defaults = UserDefaults(suiteName: name) else { return -1 }
            defer { defaults.removePersistentDomain(forName: name) }
            let ids = WorkCounts.live(board, now: now).pullRequestsNeedingYou
            list.prs = reviews.toReview.filter { $0.id != ids.last }; list.mine = reviews.mine.filter { $0.id != ids.last }
            let model = PRReviewWindowModel(store: reviews.autoReview, list: list, defaults: defaults)
            model.countLike(board)
            if let first = ids.first { model.togglePin(first) }
            let side = model.side(selected: prs.last?.id, now: now)
            expect(Set(side.all.map(\.id)).union(side.old.map(\.id)) == Set(prs.map(\.id)), "every pull request is in the list once: \(side.all.count) and \(side.old.count) old of \(prs.count)")
            return side.groups.first { $0.title == "Yours to fix or review" }?.items.count ?? 0
        }
        let alerting = ProdStore(made: production, snoozedFrom: nil, known: nil, now: now)
        let counts = WorkCounts.live(sessions: sessions, reviews: reviews, builds: builds, issues: [], prod: alerting, now: now)
        expect(counts.production == 2 && counts.agents.count == 2 && counts.stopped.count == 1 && !counts.failures.isEmpty, "the sample has one of each: \(counts.production) alerts, \(counts.agents.count) waiting, \(counts.stopped.count) stopped, \(counts.failures.count) failed")
        let mine = counts.pullRequestsNeedingYou.count
        expect(!counts.toReview.isEmpty && counts.failures.contains { $0.pullRequest != nil } && mine < reviews.mine.count + reviews.toReview.count, "the sample has failed ones of mine, some to review and some that are not counted: \(mine)")
        let full = agree(alerting, "all at once")
        expect(full == 4 + counts.failures.count, "two alerts are one thing, and so are two prompts of one chat: \(full)")
        let after = agree(alerting, "one failure hidden while Today is open") {
            hidden = Set(counts.failures.prefix(1).map(\.id))
            HiddenFailures.shared.objectWillChange.send()
        }
        expect(after == full - 1, "Hide takes one away everywhere: \(after)")
        let quiet = agree(ProdStore(made: production, snoozedFrom: now - 10, known: ["m:1", "m:2"], now: now), "production snoozed")
        expect(quiet == full - 2, "a snooze takes production away everywhere: \(quiet)")
        // The prompt was answered: the chat works on, and only the waiting one still asks.
        let answered = agree(alerting, "the prompts answered while Today is open") {
            sessions.injectForCheck([waiting, stopped, chat("asks", .working), chat("works", .working)])
            sessions.approvals.injectForCheck([])
        }
        expect(answered == after - 1, "an answered prompt leaves everywhere: \(answered)")
        // Agents that look stuck: each is one, on one page of the notch; "Not now" takes one away, a chat that is gone too.
        func still(_ agent: String?, _ session: String = "works") -> AgentStop { AgentStop(kind: .stuck, session: session, agent: agent, name: agent ?? session, chat: session, since: now - 900) }
        let two = [still("one"), still("two")]
        let stuck = agree(alerting, "two agents look stuck while Today is open") { StopWatcher.shared.injectForCheck(stuck: two + [still(nil, "gone")]) }
        expect(stuck == answered + 2, "each stuck agent counts, one of a closed chat does not: \(stuck)")
        let later = agree(alerting, "Not now for one of them") { StopWatcher.shared.injectForCheck(stuck: two, notNow: [two[0]]) }
        expect(later == answered + 1, "Not now takes one away everywhere: \(later)")
        let moved = agree(alerting, "they work on") { StopWatcher.shared.injectForCheck(stuck: []) }
        expect(moved == answered, "one that moves leaves everywhere: \(moved)")
        // Reminders: each that is due is one, one that is only set is none.
        let mine2 = Reminder(kind: .pullRequest, key: "x/y#1", name: "One"), works = Reminder(kind: .agent, key: "works", name: "Works")
        reminders.clock = { now - 7200 }
        let set = agree(alerting, "two reminders set") { reminders.set(mine2, .halfHour); reminders.set(works, .twoHours) }
        expect(set == answered, "a reminder that is only set does not count: \(set)")
        let came = agree(alerting, "both came while Today is open") { reminders.tick(now) }
        expect(came == answered + 2, "each that is due counts: \(came)")
        let done = agree(alerting, "Done and In 30 min") { reminders.act(.done, mine2); reminders.clock = { now }; reminders.act(.later, works) }
        expect(done == answered, "and leaves everywhere: \(done)")
        reminders.remove(works.id)
        // Failed tests of a pull request pass their seven days while everything is open: only the clock moves.
        let leaves = Date().timeIntervalSince1970 + 4
        var aging = BoardFixtures.pr(90, "Aging", build: .failed), old = BoardFixtures.pr(91, "Old", build: .failed)
        aging.updatedAt = leaves; aging.build?.failedAt = leaves - WorkCounts.failedTestsFor
        old.updatedAt = leaves; old.build?.failedAt = leaves - WorkCounts.failedTestsFor - 60
        reviews.loadFixtures(adding: [aging, old])
        let young = agree(alerting, "a failure just under seven days old, and one just over", clock: true)
        expect(young == answered + 1, "only the one under seven days counts, whatever was changed on the other since: \(young)")
        let aged = agree(alerting, "it passes seven days while Today is open", clock: true) {
            expect(Date().timeIntervalSince1970 < leaves, "the notch and Today opened before it passed")
            RunLoop.main.run(until: Date(timeIntervalSince1970: leaves + 0.1))
        }
        expect(aged == answered, "and it leaves everywhere, with no restart: \(aged)")
        let page = PullRequestsData.make(.init(prs: reviews.mine + reviews.toReview, counts: .live(sessions: sessions, reviews: reviews, builds: builds, issues: [], prod: alerting, now: Date().timeIntervalSince1970), now: Date().timeIntervalSince1970))
        expect(page.rest?.rows.filter { [aging.id, old.id].contains($0.id) }.map(\.why) == ["Tests failed 7 d ago", "Tests failed 7 d ago"], "both keep their failed mark on the Pull requests page: \(page.rest?.rows.map(\.why) ?? [])")
        // The rest counts at the first moment again, when that one was still under seven days.
        reviews.loadFixtures()
        hidden = Set(counts.failures.map(\.id) + counts.stopped.map(\.id))
        sessions.injectForCheck([chat("works", .working)])
        let calm = ProdStore(made: ProdSnapshot(), snoozedFrom: nil, known: nil, now: now)
        expect(agree(calm, "nothing left") <= 0, "and nothing is nothing")
        for some in [[still("three")], [still("three"), still("two"), still(nil)]] {
            expect(agree(calm, "only \(some.count) that look stuck") { StopWatcher.shared.injectForCheck(stuck: some) } == some.count, "only stuck ones: \(some.count)")
        }
        StopWatcher.shared.injectForCheck(stuck: [])
        reminders.clock = { now - 7200 }
        expect(agree(calm, "only a reminder") { reminders.set(mine2, .halfHour); reminders.tick(now) } == 1, "only a reminder")
    }
}
