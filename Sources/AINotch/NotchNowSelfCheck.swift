import AppKit
import DashCore
import Foundation
import NotchCore

// `AINotch --notch-selfcheck`: the rules of the redesigned notch. What counts as "needs you", a hidden failure
// that stays away until a newer one, paging that keeps the item on screen, a click that answers only that item, the
// shortcuts, and what an agent is said to do. What is drawn of it is `--studio-selfcheck`. Exits 1 on any failure. No
// window, no network, no session files; the approvals part listens on a socket of its own.

@MainActor
enum NotchNowSelfCheck {
    nonisolated static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--notch-selfcheck") else { return }
        exit(MainActor.assumeIsolated { run() })
    }

    private static var failures = 0, checks = 0

    private static func expect(_ condition: Bool, _ what: String) {
        checks += 1
        if !condition { failures += 1; print("FAIL \(what)") }
    }

    static func run() -> Int32 {
        counts()
        failedWork()
        hiding()
        brokenThings()
        snoozing()
        paging()
        rightItem()
        words()
        steps()
        keys()
        standStill()
        NeedsYouAgreeCheck.run(expect)
        HandOverCheck.run(expect)
        print("notch selfcheck: \(checks - failures)/\(checks) ok")
        return failures == 0 ? 0 : 1
    }

    nonisolated static let now: Double = 1_800_000_000

    static func request(_ id: String, session: String, tool: String = "Bash", detail: String = "npm test", questions: [ApprovalRequest.Question]? = nil, since: Double = now - 60) -> ApprovalRequest {
        var r = ApprovalRequest(id: id, session: session, agent: nil, agentType: nil, tool: tool, server: nil, detail: detail, sessionRules: [], since: since)
        r.questions = questions
        return r
    }

    static func ask(_ id: String, session: String) -> NotchQueue.Ask {
        .init(pending: .init(request: request(id, session: session), shownAt: now - 60), chat: session, kind: "Claude Code", since: now - 60, more: 0, project: "app")
    }

    /// One run of the user's work, in a lane of its own unless named.
    static func run(_ id: String, _ state: WorkTests = .failed, lane: String? = nil, ended: Double = 700, mine: Bool = true, branch: String? = "feat/parcel-reminders") -> WorkRun {
        WorkRun(id: id, repo: "ws/store", title: "Pipeline", mine: mine, lane: lane ?? id, branch: branch, state: state, startedAt: now - ended - 200, finishedAt: now - ended)
    }

    /// What is known of such a run, for its words.
    static func words(reason: String? = "Unit tests", selector: String? = nil, repo: String? = "store", branch: String? = "feat/parcel-reminders") -> NotchRun {
        NotchRun(startedAt: now - 900, reason: reason, selector: selector, repo: repo, branch: branch)
    }

    static func stopped(_ id: String, at: Double) -> SessionState {
        var s = session(id, .idle)
        s.failure = "api_error"; s.finishedAt = now - at; s.failedAt = now - at
        return s
    }

    /// The notch's list over the shared count, with plain words.
    static func needs(_ counts: WorkCounts, asks: [NotchQueue.Ask] = [], alert: ProductionAlert? = nil) -> [NotchNeed] {
        NeedsYou.make(counts, production: alert, asks: asks, waiting: { .init(session: $0, name: $0, reason: nil, since: now) },
                      stopped: { .init(session: $0.session, name: $0.session, reason: nil, at: $0.at) },
                      failed: { f in FailedWorks.make(f, run: words(), stopped: f.stopped.map { .init(session: $0.session, name: $0.session, reason: nil, at: $0.at) }) })
    }

    static func counted(_ sessions: [SessionState] = [], prs: [WorkPullRequest] = [], runs: [WorkRun] = [], production: Int = 0, asking: Set<String> = [], places: [String: WorkCounts.Place] = [:],
                        hidden: Set<String> = []) -> WorkCounts {
        WorkCounts.make(sessions: sessions, pullRequests: prs, runs: runs, issues: [], production: production, asking: asking, places: places, hidden: hidden, now: now)
    }

    private static func pullRequest(_ key: String?) -> WorkPullRequest {
        WorkPullRequest(id: "ws/store#7", repo: "ws/store", number: 7, branch: "feat/parcel-reminders", title: "Remind people of parcels", mine: true, tests: key == nil ? .passed : .failed, testKey: key,
                        openedAt: now - 90_000, updatedAt: now - 60)
    }

    // MARK: What counts

    private static func counts() {
        expect(NeedsYou.words(0) == nil && NeedsYou.words(1) == "1 thing needs you" && NeedsYou.words(2) == "2 things need you", "the words agree with the number")
        let c = counted([session("a", .waiting), session("b", .waiting), session("w", .working)], runs: [run("r")], asking: ["a"])
        let all = needs(c, asks: [ask("1", session: "a"), ask("2", session: "a")])
        expect(all.map(\.id) == ["ask:1", "chat:b", "fail:r"], "an agent counts once however many prompts it has; then agents without a prompt, then failures")
        expect(needs(counted()).isEmpty, "nothing waiting and nothing failed counts nothing")
        expect(all.map(\.session) == ["a", "b", nil], "each item knows its agent")
        expect(all.count == c.needsYou, "the notch shows as many things as the shared number says")
        // A prompt whose chat does not say yet that it waits.
        let early = counted([session("w", .working)], asking: ["w", "gone"])
        expect(needs(early, asks: [ask("1", session: "w"), ask("2", session: "gone")]).map(\.id) == ["ask:1", "ask:2"] && early.needsYou == 2, "every prompt that can be answered here is counted and shown")
        let order = needs(counted([session("a", .waiting), session("b", .waiting)], asking: ["b"]), asks: [ask("1", session: "b")])
        expect(order.map(\.id) == ["ask:1", "chat:a"], "a prompt to answer here comes before a chat that waits")
    }

    private static func failedWork() {
        func ids(_ runs: [WorkRun], hidden: Set<String> = []) -> [String] { needs(counted(runs: runs, hidden: hidden)).map(\.id) }
        expect(ids([run("r")]) == ["fail:r"], "a failed run of mine counts")
        expect(ids([run("r", mine: false)]).isEmpty, "a colleague's failure does not")
        expect(ids([run("r", lane: "l"), run("s", .passed, lane: "l", ended: 100)]).isEmpty, "a newer passed run of the same work ends it")
        expect(ids([run("r", lane: "l"), run("s", .running, lane: "l", ended: 100)]).isEmpty, "a newer running one too")
        expect(ids([run("r"), run("s", .passed, ended: 100)]) == ["fail:r"], "another work's pass does not end it")
        expect(ids([run("r", ended: 86_500)]).isEmpty, "a day-old failure no longer asks")
        expect(ids([run("r"), run("s", ended: 100, branch: "x")]) == ["fail:s", "fail:r"], "newest failure first")
        expect(FailedWorks.title(words()) == "Tests failed", "a test step is \"Tests failed\"")
        expect(FailedWorks.title(words(reason: "Deploy to stage")) == "Deploy failed", "a deploy step is \"Deploy failed\"")
        expect(FailedWorks.title(words(reason: nil, selector: "custom: deploy-stage")) == "Deploy failed", "so is a deploy pipeline with no step known")
        expect(FailedWorks.title(words(reason: nil)) == "Pipeline failed", "an unknown step says only what is known")
        expect(FailedWorks.name(words()) == "Parcel reminders", "a branch reads as plain words")
        expect(FailedWorks.name(words(branch: "fix/eng-929-login-loop")) == "ENG-929 login loop", "a ticket id stays a ticket id")
        expect(FailedWorks.name(words(repo: "store-api-app", branch: "main")) == "Store api app (main)", "the main branch is named by its repository")
        expect(FailedWorks.line(words())?.contains("Unit tests") == true && FailedWorks.line(words(reason: nil)) == nil, "the second line only when the step is known")
        let lone = counted(runs: [run("r")]).failures[0], pr = counted(prs: [pullRequest("k1")]).failures[0]
        expect(FailedWorks.make(lone, run: words(), chats: [("s1", "Parcel texts")]).name == "Parcel texts" && FailedWorks.make(lone, run: words(), chats: [("s1", "Parcel texts")]).session == "s1", "the chat on the branch gives the name")
        expect(FailedWorks.make(lone, run: words(), chats: [("s1", "A"), ("s2", "B")]).name == "Parcel reminders", "two chats on it do not")
        let page = URL(string: "https://example.com/pr")
        expect(FailedWorks.make(pr, run: nil, url: page).name == "Remind people of parcels" && FailedWorks.make(pr, run: nil, url: page).title == "Tests failed" && FailedWorks.make(pr, run: nil, url: page).url == page, "a pull request whose run is not known has its title and its page")
    }

    private static func hiding() {
        let suite = "ai-notch-selfcheck-hidden"
        guard let defaults = UserDefaults(suiteName: suite) else { return expect(false, "defaults of its own") }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let hidden = HiddenFailures(defaults: defaults)
        func left(_ prs: [WorkPullRequest], _ runs: [WorkRun]) -> [String] { needs(counted(prs: prs, runs: runs, hidden: hidden.ids)).map(\.id) }
        let both = needs(counted(runs: [run("r", lane: "l"), run("x", ended: 600, branch: "x")]))
        hidden.hide(both.first { $0.id == "fail:r" }!, now: now)
        expect(left([], [run("r", lane: "l"), run("x", ended: 600, branch: "x")]) == ["fail:x"], "Hide drops that failure and only that one")
        expect(left([], [run("r", lane: "l"), run("s", lane: "l", ended: 100)]) == ["fail:s"], "a newer failure of the same work shows again")
        // A pull request keeps its id from one failure to the next.
        let first = needs(counted(prs: [pullRequest("k1")]))
        hidden.hide(first[0], now: now)
        var touched = pullRequest("k1")
        touched.updatedAt = now
        expect(left([pullRequest("k1")], []).isEmpty && left([touched], []).isEmpty, "a hidden pull request stays away while it is the same failure, also after a comment")
        expect(left([pullRequest("k2")], []) == ["fail:ws/store#7|k2"], "its next failure shows again")
        expect(HiddenFailures(defaults: defaults).marks == hidden.marks, "it stays hidden after a restart")
        hidden.hide(both.first { $0.id == "fail:x" }!, now: now + HiddenFailures.keepFor)
        expect(hidden.marks["r"] == nil && hidden.marks["x"] != nil, "an old note is dropped")
    }

    /// Production and stopped agents: one item for all alerts, never hidden; a stopped agent and its failed step are one.
    private static func brokenThings() {
        let suite = "ai-notch-selfcheck-stopped"
        guard let defaults = UserDefaults(suiteName: suite) else { return expect(false, "defaults of its own") }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let hidden = HiddenFailures(defaults: defaults)
        let alert = ProductionAlert(names: ["Checkout is slow", "Login errors"], since: now - 60)
        let stop = stopped("s", at: 500), other = stopped("z", at: 400), places = ["s": WorkCounts.Place(repo: "WS/store", branch: "feat/parcel-reminders")]
        let c = counted([session("a", .waiting), session("b", .waiting), other], runs: [run("r")], production: 2, asking: ["a"])
        let all = needs(c, asks: [ask("1", session: "a")], alert: alert)
        expect(all.map(\.id) == ["production", "ask:1", "chat:b", "stop:z@\(Int(now - 400))", "fail:r"], "production is first and one item for all its alerts; then prompts, waiting, stopped, failed")
        expect(all.count == c.needsYou, "with all kinds at once the number is still the shared one")
        expect(all.map(\.isRed) == [true, false, false, true, true] && all[0].title == "2 production alerts" && all[3].title == "Agent stopped", "what broke is red and has its words")
        expect(ProductionAlert(names: ["Checkout is slow"], since: nil).title == "Production alert" && alert.line == "Checkout is slow, and 1 more.", "one alert, and the line for more")
        // The same work.
        func list(_ sessions: [SessionState]) -> [NotchNeed] { needs(counted(sessions, runs: [run("r")], places: places, hidden: hidden.ids)) }
        let merged = list([stop, other])
        expect(merged.map(\.id) == ["stop:z@\(Int(now - 400))", "fail:r"], "a failed step and the agent stopped on its branch count once")
        guard case .failure(let work) = merged.last, case .stopped(let agent) = merged.first else { return expect(false, "the failure stands for both") }
        expect(work.stopped.map(\.session) == ["s"], "and the page can say so")
        hidden.hide(merged[1], now: now)
        expect(list([stop, other]).map(\.id) == ["stop:z@\(Int(now - 400))"], "Hide takes the failure and its stopped agent, not another one")
        hidden.hide(.stopped(agent), now: now)
        expect(list([stop, other]).isEmpty, "a stopped agent can be hidden")
        expect(list([stopped("z", at: 10)]).map(\.id) == ["stop:z@\(Int(now - 10))"], "it counts again when it is stopped again")
        expect(list([session("z", .working)]).isEmpty, "a chat that went on is no longer counted")
        let before = hidden.marks
        for need in all[0...2] { hidden.hide(need, now: now) }
        expect(hidden.marks == before, "production, a prompt and a waiting chat cannot be hidden")
        expect(needs(counted(production: 1, hidden: hidden.ids), alert: alert).count == 1, "production stays while it is open")
    }

    /// A snoozed production: out of the number and off the board until the snooze ends, a new alert at once.
    private static func snoozing() {
        let old = WorkAlert(id: "m:1", startedAt: now - 600), dateless = WorkAlert(id: "i:a", startedAt: nil), fresh = WorkAlert(id: "m:2", startedAt: now + 300), late = WorkAlert(id: "m:3", startedAt: now - 5)
        let snooze = WorkSnooze(from: now, until: now + 3600, known: ["m:1", "i:a"])
        func asking(_ open: [WorkAlert], _ at: Double, _ s: WorkSnooze? = snooze) -> [String] { WorkSnooze.asking(open, snooze: s, now: at).map(\.id) }
        expect(asking([old, dateless], now, nil) == ["m:1", "i:a"], "with no snooze every open alert asks")
        expect(asking([old, dateless], now + 10).isEmpty, "snoozed, those that were open do not")
        expect(asking([old, fresh], now + 400) == ["m:2"], "one that opens during the snooze does")
        expect(asking([old, late], now + 60) == ["m:3"], "so does one that began before it but was not known yet")
        expect(asking([WorkAlert(id: "m:1", startedAt: now + 900)], now + 1000) == ["m:1"], "and the same one, closed and opened again")
        expect(asking([old, dateless], now + 3600) == ["m:1", "i:a"], "when the snooze ends the old ones ask again")
        expect(asking([old, fresh], now + 400, WorkSnooze(from: now, until: now + 3600, known: nil)) == ["m:2"], "a snooze that did not note what was open goes by the start times")
        // The store itself: two alerts and an incident, snoozed when only the first was open.
        func store(_ at: Double, from: Double?, monitors: [ProdMonitor], incidents: [ProdIncident] = []) -> ProdStore {
            var snapshot = ProdSnapshot()
            snapshot.access = .ok; snapshot.monitorsAt = at; snapshot.monitors = monitors; snapshot.incidents = incidents
            return ProdStore(made: snapshot, snoozedFrom: from, known: from == nil ? nil : ["m:1"], now: at)
        }
        let one = ProdMonitor(id: 1, name: "Checkout is slow", status: "Alert", triggeredAt: now - 600), two = ProdMonitor(id: 2, name: "Login errors", status: "Alert", triggeredAt: now + 300)
        let quiet = store(now + 10, from: now, monitors: [one])
        expect(quiet.askingCount == 0 && !quiet.hasOpenAlert && quiet.snoozedCount == 1 && ProductionAlert.open(quiet) == nil, "the snoozed store asks for nothing and still knows its one alert")
        let more = store(now + 400, from: now, monitors: [one, two], incidents: [.init(id: "a", publicId: nil, title: "Payments down", severity: nil, state: "active", createdAt: now + 350)])
        expect(more.askingCount == 2 && more.hasOpenAlert && more.snoozedCount == nil && ProductionAlert.open(more) == .init(names: ["Login errors", "Payments down"], first: "m:2", since: now + 300), "a new alert and an incident count, by their own names")
        let after = store(now + ProdStore.snoozeFor, from: now, monitors: [one])
        expect(after.askingCount == 1 && after.snoozedCount == nil && ProductionAlert.open(after)?.names == ["Checkout is slow"], "after the hour the old one is back")
        expect(store(now + 10, from: nil, monitors: [one]).askingCount == 1 && store(now + 10, from: nil, monitors: []).askingCount == 0, "with no snooze it counts what is open")
        // The number, the closed notch and the words.
        func said(_ open: [WorkAlert], _ at: Double) -> String {
            let asking = WorkSnooze.asking(open, snooze: snooze, now: at).count
            var scene = StudioFixture.scene(1)
            scene.items = needs(counted([session("w", .working)], production: asking), alert: .init(names: ["Checkout is slow"])).map { StudioMap.item($0, now: at) }
            return StudioAbout.closed(scene) + (scene.items.contains(where: \.isRed) ? ", red" : "")
        }
        expect(said([old], now + 10) == "1 agent working", "snoozed, the closed notch shows what runs")
        expect(said([old, fresh], now + 400) == "Production alert, red", "a new alert turns it red again: \(said([old, fresh], now + 400))")
        expect(NotchFooter.words(.snoozed(1)) == "Production: 1 alert, snoozed" && NotchFooter.words(.snoozed(3)) == "Production: 3 alerts, snoozed", "the words still say what is open")
        expect(NotchFooter.words(.alert(1)) == "Production alert" && NotchFooter.words(.alert(more.askingCount)) == "Production: 2 alerts", "and how many, the same number as the card")
        expect(BackgroundWords.full(1) == "1 background task" && BackgroundWords.full(2) == "2 background tasks" && BackgroundWords.short(2) == "2 in background", "background tasks have one name")
    }

    // MARK: Paging

    private static func paging() {
        var pages = NotchPages()
        pages.update(["a", "b", "c"], now: 10)
        expect(pages.shown == "a" && pages.label == "1 of 3" && !pages.canGoBack && pages.canGoForward, "it opens on the first of three")
        expect(!pages.accepts("a", now: 10.5) && pages.accepts("a", now: 10.7), "a page takes no click in its first moment")
        pages.move(1, now: 11)
        expect(pages.shown == "b" && pages.label == "2 of 3" && !pages.accepts("b", now: 11.5) && pages.accepts("b", now: 11.7), "the next page waits a moment too")
        expect(!pages.accepts("a", now: 20), "a click for a page that left does nothing")
        pages.update(["x", "a", "b", "c"], now: 12)
        expect(pages.shown == "b" && pages.label == "3 of 4" && pages.accepts("b", now: 12), "a new item keeps the page on screen and its buttons ready")
        pages.update(["c", "b"], now: 13)
        expect(pages.shown == "b" && pages.label == "2 of 2", "a new order keeps it too")
        pages.update(["a", "b", "c"], now: 14)
        pages.update(["a", "c"], now: 15)
        expect(pages.shown == "c" && !pages.accepts("c", now: 15.5) && !pages.accepts("b", now: 20), "when the item goes, the next one takes its place, and not the click meant for the old one")
        pages.update(["a"], now: 16)
        expect(pages.shown == "a" && pages.label == nil, "at the end it goes back one; one item has no pager")
        pages.update([], now: 17)
        expect(pages.shown == nil && !pages.accepts("a", now: 30), "nothing left, nothing to click")
        pages.update(["a", "b"], now: 18)
        pages.move(5, now: 19)
        pages.move(-1, now: 19)
        expect(pages.shown == "a", "it never pages past an end")
        pages.move(1, now: 20)
        pages.reset()
        pages.update(["a", "b"], now: 21)
        expect(pages.shown == "a", "a closed notch starts at the first item again")
    }

    /// Two prompts on a socket of its own: while the second is on screen the first goes away, and the click still
    /// reaches the second one's hook.
    private static func rightItem() {
        let path = NSTemporaryDirectory() + "ai-notch-notch-selfcheck-\(getpid()).sock"
        unlink(path)
        let center = ApprovalCenter(path: path)
        center.start()
        defer { center.stop() }
        func spin(_ seconds: Double, until done: () -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        }
        var hooks: [String: Int32] = [:]
        for (i, id) in ["n1", "n2", "n3"].enumerated() {
            guard let fd = ApprovalSocket.connect(to: path), ApprovalSocket.send(request(id, session: "s\(i)", since: Date().timeIntervalSince1970), to: fd) else { return expect(false, "a hook reaches the notch") }
            hooks[id] = fd
            spin(3) { center.pending.count == i + 1 }
        }
        defer { hooks.values.forEach { close($0) } }
        func ids() -> [String] {
            needs(counted(asking: Set(center.pending.map(\.request.session))), asks: center.pending.map { .init(pending: $0, chat: $0.request.session, kind: "Claude Code", since: 0, more: 0, project: "") }).map(\.id)
        }
        func reply(_ id: String, wait: Int32) -> ApprovalReply? {
            guard let fd = hooks[id] else { return nil }
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&p, 1, wait) > 0, let line = ApprovalSocket.readLine(from: fd) else { return nil }
            return try? JSONDecoder().decode(ApprovalReply.self, from: line)
        }
        let pages = NotchPager()
        func t() -> Double { Date().timeIntervalSince1970 }
        pages.update(ids())
        pages.move(1)
        expect(pages.pages.shown == "ask:n2" && pages.pages.label == "2 of 3", "the second prompt is on screen")
        expect(!pages.tap("ask:n2") { center.answer("n2", .allow) } && center.pending.count == 3, "a click in the page's first moment answers nothing")
        spin(NotchPages.armDelay + 0.2) { false }
        // The first one is answered somewhere else right before the click.
        if let fd = hooks.removeValue(forKey: "n1") { close(fd) }
        spin(3) { center.pending.count == 2 }
        pages.update(ids())
        expect(pages.pages.shown == "ask:n2" && pages.pages.label == "1 of 2", "the prompt on screen stays when the one before it goes")
        expect(pages.tap("ask:n2") { center.answer("n2", .deny) }, "its button takes the click")
        let got = reply("n2", wait: 3000)
        expect(got?.id == "n2" && got?.decision == .deny, "and the answer reaches the hook of the item on screen")
        expect(center.pending.map(\.id) == ["n3"] && reply("n3", wait: 200) == nil, "the other prompt is untouched")
        // The click that was meant for n2, once more, after n3 took its place.
        pages.update(ids())
        expect(pages.pages.shown == "ask:n3" && !pages.tap("ask:n2") { center.answer("n3", .allow) } && !pages.tap("ask:n3") { center.answer("n3", .allow) } && center.pending.count == 1,
               "a second click at the same place does not answer the prompt that took it")
    }

    // MARK: Words

    private static func words() {
        let font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        func whole(_ cut: String, of text: String) -> Bool {
            guard cut.hasSuffix("\u{2026}") else { return cut == text }
            let head = cut.dropLast()
            return text.hasPrefix(head) && (text.dropFirst(head.count).first.map { !$0.isLetter && !$0.isNumber } ?? true)
        }
        let long = "Push message wording for the parcel and visitor reminders"
        for room in stride(from: CGFloat(60), through: 400, by: 20) {
            let cut = WholeWords.fit(long, width: room, font: font)
            expect(whole(cut, of: long) && WholeWords.width(cut, font) <= room, "a name cut at \(Int(room)) pt ends at a word and fits (\(cut))")
        }
        let branch = "feature/customer-social-v2-notifications"
        expect(whole(WholeWords.fit(branch, width: 150, font: font), of: branch), "a branch with no spaces is cut at a mark")
        let about = "The list shows today only. The tab reads the last 90 days, newest first, and it opens in about a day of work because the older visits have to be copied into the new table first."
        let two = WholeWords.lines(about, 2, width: 436, font: font), rows = two.components(separatedBy: "\n")
        expect(rows.count == 2 && rows.allSatisfy { WholeWords.width($0, font) <= 436 } && whole(rows.joined(separator: " "), of: about), "an option's description is cut at two lines, at a word (\(two))")
        expect(WholeWords.lines("What the visitor typed at the gate.", 2, width: 436, font: font) == "What the visitor typed at the gate.", "a description that fits stays whole")
        expect(WholeWords.fit("Parcel reminders", width: 148, font: font) == "Parcel reminders", "a name that fits stays whole")
        expect(PlainTime.ago(30) == "just now" && PlainTime.ago(720) == "12 min ago" && PlainTime.length(3900) == "1 h 5 min" && PlainTime.length(7200) == "2 h", "times read as plain words")
    }

    static func session(_ id: String, _ phase: Phase, started: Double = now - 1500) -> SessionState {
        var s = SessionState(id: id, cwd: "/tmp/\(id)", now: started)
        s.phase = phase
        s.turnStartedAt = started
        s.updatedAt = now
        return s
    }

    // MARK: Agents that stand still

    private static func standStill() {
        func stuck(_ session: String, _ agent: String? = nil, _ ago: Double = 720) -> AgentStop { AgentStop(kind: .stuck, session: session, agent: agent, name: agent ?? session, chat: session, since: now - ago) }
        let chats = [session("a", .waiting), session("w", .working), session("v", .working)]
        let some = [stuck("w", "Phone checker"), stuck("w", "Price checker", 900), stuck("v")]
        let counts = WorkCounts.make(sessions: chats, pullRequests: [], runs: [run("r")], issues: [], production: 0, asking: ["a"], stuck: some, now: now)
        let list = needs(counts, asks: [ask("1", session: "a")])
        expect(list.map(\.id) == ["ask:1", "stuck", "fail:r"] && list.map(\.weight) == [1, 3, 1] && list.things == counts.needsYou, "a question first, then all stuck ones on one page, and each counts")
        // On the board.
        func item(_ need: NotchNeed) -> StudioItem { StudioMap.item(need, now: now) }
        let three = item(list[1]), one = item(.stuck([some[0]]))
        expect(one.name == "Phone checker" && one.what == "looks stuck" && one.agent == "w" && !one.isRed, "one stuck agent is named, and its chat comes to the front")
        expect(three.name == "3 agents" && three.what == "look stuck" && three.actions.map(\.id) == ["why", "quiet"], "several are counted, on one page")
        let waits = AgentStop(kind: .waits, session: "a", name: "a", chat: "Stage data", since: now - 360)
        let long = StudioMap.item(list[0], now: now, asking: waits)
        expect(long.actions.map(\.id) == ["answer", "quiet"] && long.page != item(list[0]).page, "a question that waited long says so first, and can be put off")
        var helper = request("1", session: "p")
        helper.agent = "h"; helper.agentType = "stage-data"
        expect(item(.ask(.init(pending: .init(request: helper, shownAt: 0), chat: "Parcels", kind: "Claude Code", since: now, more: 0, project: ""))).name == "Parcels (stage-data)", "the helper that asks is named")
        // A reminder: after the stuck ones, before the failures, amber.
        let due = [Reminder(kind: .pullRequest, key: "x/y#1", name: "Clean up old logs", at: now, cameAt: now), Reminder(kind: .agent, key: "v", name: "v", at: now, cameAt: now)]
        let reminded = WorkCounts.make(sessions: chats, pullRequests: [], runs: [run("r")], issues: [], production: 0, asking: ["a"], stuck: some, reminders: due, now: now)
        let withDue = needs(reminded, asks: [ask("1", session: "a")])
        let order = ["ask:1", "stuck"] + due.map { "remind:" + $0.id } + ["fail:r"]
        expect(withDue.map(\.id) == order && withDue.things == reminded.needsYou && reminded.needsYou == counts.needsYou + 2, "each reminder is a page of its own and counts one: \(withDue.map(\.id))")
        let bell = StudioMap.item(withDue[2], now: now)
        expect(bell.name == "Clean up old logs" && bell.what == "your reminder" && !bell.isRed && bell.actions.map(\.id) == ["remind", "later", "done"], "a reminder is named, and can be opened, put off or done")
        // The pager and the way to the Agents page.
        var pages = NotchPages()
        pages.update(["ask:1", "stuck", "fail:r"], now: 10)
        pages.turn(to: "stuck", now: 11)
        expect(pages.shown == "stuck" && !pages.accepts("stuck", now: 11.3) && pages.accepts("stuck", now: 11.7), "an alert opens its page, which takes no click in its first moment")
        pages.turn(to: "gone", now: 12)
        expect(pages.shown == "stuck", "a page that is not there changes nothing")
        let pager = NotchPager()
        pager.turn(to: "stuck")
        pager.update(["ask:1", "stuck"])
        expect(pager.pages.shown == "stuck", "a page asked for before the list was made is shown with it")
        expect(AgentsAim.wish(for: [some[0]]) == .init(session: "w", agent: "Phone checker") && AgentsAim.wish(for: [some[2]]) == .init(session: "v", agent: BranchRun.chat) && AgentsAim.wish(for: some) == .init(session: "w", agent: nil) && AgentsAim.wish(for: []) == nil,
               "See why goes to the one, or to all that look stuck")
    }

    // MARK: Keys, and what comes first

    private static func keys() {
        let q = ApprovalRequest.Question(text: "Which?", header: nil, options: ["A", "B"])
        let asks = [request("q", session: "a", questions: [q]), request("1", session: "b"), request("2", session: "c")]
        expect(PanelMemory.keeps(closedFor: 2, needs: 0), "a panel left a moment ago comes back")
        expect(!PanelMemory.keeps(closedFor: 60, needs: 0), "a panel left long ago gives way to the page")
        expect(!PanelMemory.keeps(closedFor: 2, needs: 1), "something that needs you comes before a panel")
        expect(AnswerKeys.target(onPage: false, shown: nil, pending: asks)?.id == "1", "closed: the oldest prompt, never a question")
        expect(AnswerKeys.target(onPage: true, shown: "ask:2", pending: asks)?.id == "2", "open: the prompt on screen")
        expect(AnswerKeys.target(onPage: true, shown: "ask:q", pending: asks) == nil && AnswerKeys.target(onPage: true, shown: "fail:w@1", pending: asks) == nil && AnswerKeys.target(onPage: true, shown: "ask:gone", pending: asks) == nil,
               "open on a question, a failure or an answered prompt: the keys do nothing")
    }

    // MARK: What an agent is said to do

    private static func steps() {
        var waiting = session("a", .waiting)
        waiting.waitingSince = now - 300
        let working = session("b", .working)
        var ended = session("c", .idle)
        ended.finishedAt = now - 600
        ended.lastTurnSeconds = 900
        func row(_ s: SessionState, _ lane: DayLane? = nil, ask: ApprovalRequest? = nil) -> (requests: [DayRequest], step: String) {
            let requests = NotchLaneRows.requests(s, history: lane, now: now)
            return (requests, NotchLaneRows.step(s, requests: requests, ask: ask))
        }
        expect(row(waiting).requests.first?.waits.first?.start == now - 300 && row(waiting).step == "Waiting for you", "with no history a waiting agent still says that it waits")
        expect(row(working).requests.count == 1 && row(working).requests[0].end == nil, "a working one has its running request")
        expect(row(ended).requests.first?.end == now - 600 && row(ended).requests.first?.start == now - 1500 && row(ended).step == "Finished", "a finished one has the request that ended")
        let q = ApprovalRequest.Question(text: "Which one?", header: "Choice", options: ["A", "B"], multiSelect: false)
        expect(row(waiting, ask: request("1", session: "a", tool: "AskUserQuestion", questions: [q])).step == "Has a question", "a question says so")
        let day = DayLane(id: "a", title: "a", repository: nil, waitsAreComplete: true, requests: [
            DayRequest(id: "r1", title: "", start: now - 3000, end: now - 2400, outcome: .finished, steps: [DayStep(id: "1", phrase: "Read the code", start: now - 3000, end: now - 2400)]),
            DayRequest(id: "r2", title: "", start: now - 1500, steps: [DayStep(id: "2", phrase: "Editing files", start: now - 1500)])])
        let merged = row(waiting, day)
        expect(merged.requests.count == 2 && merged.requests[1].waits.contains { $0.end == nil }, "the live wait is laid over the history")
        let live = row(session("b", .working), day)
        expect(live.step == "Editing files", "the step is the history's own phrase")
    }
}
