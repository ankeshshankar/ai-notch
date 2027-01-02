import AppKit
import BoardCore
import DashCore
import NotchCore
import SwiftUI

/// `AINotch --dashboard-today-check`: the Today page's rules (counts, lanes, bars, releases, sources), and the
/// street with real clicks and keys in a window that is never on the screen (Street/StreetCheck.swift).
@MainActor
enum TodayCheck {
    private static var failures = 0, checks = 0
    private static func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
    private static let now = TodayFixture.clock

    static func run() -> Int32 {
        words(); counts(); fallback(); lanes(); runs(); spans(); releases(); sources(); prompts(); StreetCheck.run(expect); live()
        print("dashboard today check: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }

    // MARK: Sample values

    private static func session(_ id: String, _ phase: Phase, minutes: Double = 10) -> SessionState {
        var s = SessionState(id: id, cwd: "/work/app", now: now - 3600)
        s.phase = phase; s.turnStartedAt = now - minutes * 60; s.updatedAt = now - 5
        return s
    }
    private static func run(_ id: String, _ state: BuildState, _ start: Double, _ end: Double?, detail: String? = "custom: deploy-stage \u{00B7} Me", branch: String? = "feat/parcel-reminders", mine: Bool = true, steps: [PipelineStep] = []) -> BuildRow {
        BuildRow(id: id, source: .bitbucket, state: state, title: "app #\(id)", detail: detail, failure: state == .failed ? "Unit tests failed" : nil, platform: nil, chips: [], startedAt: now - start * 60, finishedAt: end.map { now - $0 * 60 },
                 url: URL(string: "https://bitbucket.org/ws/app/pipelines/results/\(id)")!, links: [], steps: steps, isUnseen: false, isMine: mine, muteKey: "ws/app", muteName: "app", branch: branch)
    }
    private static func mine(_ id: Int, _ title: String, draft: Bool = false, changes: Bool = false, build: BuildState = .succeeded) -> PullRequest {
        var p = BoardFixtures.pr(id, title, draft: draft, changes: changes, build: build); p.updatedAt = now - 60
        return p
    }
    private static func review(_ id: Int, _ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
        var p = mine(id, "Change \(id)"); p.role = .reviewing; p.updatedAt = now - Double(id) * 3600; change(&p); return p
    }

    // MARK: Words

    private static func words() {
        expect(TodayWords.length(250) == "4 min" && TodayWords.length(430 * 60) == "7 h 10 min" && TodayWords.length(7200) == "2 h" && TodayWords.length(9.2 * 86_400) == "9 days" && TodayWords.length(20) == "under 1 min", "lengths in plain words")
        expect(TodayWords.length(-50) == "under 1 min", "a clock that ran ahead gives no negative time")
        expect(TodayWords.branch("feat/parcel-reminders") == "Parcel reminders" && TodayWords.branch("main") == nil, "a branch in words")
        expect(TodayWords.failed(step: "Unit tests", isBuild: false) == "Tests failed" && TodayWords.failed(step: "Deploy to stage", isBuild: false) == "Deploy failed" && TodayWords.failed(step: nil, isBuild: true) == "Build failed", "what failed, in two words")
        var s = session("a", .working)
        s.current = ToolNow(id: "1", name: "Bash", server: nil, since: now)
        expect(TodayWords.step(s) == "Running a command", "a tool in plain words")
        s.current = ToolNow(id: "1", name: "do_it", server: "thing", since: now)
        expect(TodayWords.step(s) == nil, "an unknown tool has no words, never its raw name")
    }

    // MARK: Counts

    private static func counts() {
        var wait = session("w2", .waiting); wait.waitingSince = now - 60
        var longer = session("w1", .waiting); longer.waitingSince = now - 600
        var stopped = session("x", .idle); stopped.failure = "api_error"; stopped.failedAt = now - 60
        let day = 86_400.0
        var mineFailed = mine(50, "Parcel reminders", build: .failed); mineFailed.source = "feat/parcel-reminders"; mineFailed.updatedAt = now - 60
        let otherFailed = mine(51, "Another", build: .failed)
        var prs = [PullRequest]()
        prs.append(review(1)); prs.append(review(5))
        prs.append(review(2) { p in p.isDraft = true })
        prs.append(review(3) { p in p.build?.state = .failed })
        prs.append(review(4) { p in p.build = nil })
        prs.append(review(6) { p in p.myReview = .approved })
        prs.append(review(7) { p in p.updatedAt = now - 31 * day })
        prs.append(review(8) { p in p.myReview = .changesRequested })
        prs.append(mine(60, "In review")); prs.append(mine(61, "Draft", draft: true)); prs.append(mine(62, "Changes", changes: true))
        prs.append(mineFailed); prs.append(otherFailed)
        func work(_ id: String, _ state: WorkTests, _ start: Double, _ end: Double, branch: String = "feat/parcel-reminders", mine: Bool = true) -> WorkRun {
            WorkRun(id: id, repo: WorkPullRequest(mineFailed).repo, title: "app #\(id)", mine: mine, lane: branch, branch: branch, state: state, startedAt: now - start * 60, finishedAt: now - end * 60)
        }
        let runs = [work("1", .failed, 24, 12), work("2", .failed, 90, 80), work("3", .failed, 24, 12, branch: "fix/other", mine: false), work("4", .failed, 60, 50, branch: "fix/again"), work("5", .passed, 30, 20, branch: "fix/again"), work("6", .failed, 1600, 1500, branch: "fix/yesterday")]
        func issue(_ id: String, _ kind: LinearStateKind, _ days: Double) -> LinearIssue { LinearIssue(identifier: id, title: id, url: "", stateKind: kind, updatedAt: now - days * day) }
        let issues = [issue("A", .started, 9), issue("B", .started, 6.9), issue("C", .unstarted, 40), issue("D", .started, 12)].map { WorkIssue(id: $0.identifier, inProgress: $0.isInProgress, updatedAt: $0.updatedAt) }
        // The shared function, on the app's own rows: the page has no rule of its own.
        let c = WorkCounts.make(sessions: [wait, longer, stopped, session("busy", .working)], pullRequests: prs.map(WorkPullRequest.init), runs: runs, issues: issues, production: 2, now: now)
        expect(c.agents == ["w1", "w2"], "agents that wait, the longest first")
        expect(c.stopped.map(\.session) == ["x"], "an agent an error stopped is its own item")
        expect(c.failures.contains { $0.pullRequest == mineFailed.id && $0.title == "Parcel reminders" }, "a failed run and its pull request are one failure")
        expect(c.failures.count == 2 && c.failures.contains { $0.pullRequest == otherFailed.id }, "only my newest failed run of a branch, of the last day: \(c.failures.map(\.id))")
        expect(c.needsYou == 6, "needs you: production once, two agents that wait, one stopped, two failures: \(c.needsYou)")
        expect(c.toReview == [review(5).id, review(1).id], "to review: tests pass, not a draft, not answered, under 30 days, the oldest first")
        expect(c.oldIssues == ["D", "A"], "old issues: started, no change for 7 days")
        expect(c.waitingOnOthers == 2, "waiting on others: mine in review, and one where I asked for changes: \(c.waitingOnOthers)")
    }

    // MARK: Fallback and overlay

    private static func fallback() {
        var wait = session("w", .waiting); wait.waitingSince = now - 240
        let r = SessionHistory.request(wait)
        expect(r?.end == nil && r?.waits.count == 1 && r?.waits.first?.start == now - 240 && r?.waits.first?.end == nil, "a waiting chat: an open request with an open wait")
        let done: SessionState = { var s = session("d", .idle); s.finishedAt = now - 60; s.lastTurnSeconds = 300; return s }()
        expect(SessionHistory.request(done)?.start == now - 360 && SessionHistory.request(done)?.outcome == .finished, "a finished chat: its last request")
        expect(SessionHistory.request({ var s = session("n", .idle); s.finishedAt = nil; return s }()) == nil, "a chat that did nothing has no lane")
        let lanes = TodayLane.make(history: [], sessions: [(wait, "Wait"), (done, "Done")], from: now - 3600, now: now)
        expect(lanes.count == 2 && lanes.allSatisfy { !$0.isComplete }, "the fallback says that earlier work is not known")
        // The state file is ahead of the history.
        let open = DayRequest(id: "r", title: "Search box", start: now - 600, steps: [DayStep(id: "s", phrase: "Running tests", start: now - 600)])
        let waited = SessionHistory.overlay([open], wait)
        expect(waited.count == 1 && waited[0].title == "Search box" && waited[0].waits.last?.end == nil && waited[0].waits.count == 1, "a wait the history has not yet is laid over")
        let ended = SessionHistory.overlay([open], done)
        expect(ended.last?.end == now - 60 && ended.last?.outcome == .finished && ended.last?.steps.last?.end == now - 60, "a finish the history has not yet closes the request and its step")
        var closed = open; closed.end = now - 500
        expect(SessionHistory.overlay([closed], session("w", .working, minutes: 2)).count == 2, "a new request the history has not yet is added")
        var paused = open; paused.waits = [DayWait(start: now - 100)]
        expect(SessionHistory.overlay([paused], session("w", .working)).last?.waits.last?.end != nil, "an answered wait is closed")
    }

    private static func lanes() {
        var wait = session("w", .waiting); wait.waitingSince = now - 240
        var late = session("w0", .waiting); late.waitingSince = now - 20
        var failed = session("f", .idle); failed.failure = "api_error"; failed.failedAt = now - 100; failed.finishedAt = now - 100; failed.lastTurnSeconds = 60
        var done = session("d", .idle); done.finishedAt = now - 60; done.lastTurnSeconds = 300
        let closed = DayLane(id: "old", title: "Closed chat", requests: [DayRequest(id: "o", title: "Old", start: now - 3000, end: now - 2000, outcome: .finished)])
        let gone = DayLane(id: "gone", title: "Yesterday", requests: [DayRequest(id: "g", title: "Old", start: now - 90_000, end: now - 80_000, outcome: .finished)])
        let all = TodayLane.make(history: [closed, gone], sessions: [(done, "Done"), (session("b", .working), "Busy"), (late, "Late"), (failed, "Failed"), (wait, "Wait")], from: now - 3600, now: now)
        expect(all.map(\.id) == ["w", "w0", "f", "b", "d", "old"], "waiting first, then failed, working, finished; nothing outside the time: \(all.map(\.id))")
        expect(all.first { $0.id == "old" }?.isOpen == false && all.first { $0.id == "w" }?.isOpen == true, "a closed chat stays in the day, and has no chat to open")
        expect(all[0].state(now: now).first == "Waiting for you, 4 min" && all[2].state(now: now).first == "Stopped by an error, 1 min ago", "a lane says its state")
        expect(all.first { $0.id == "b" }?.length(request: true, now: now) == "10 min", "the length of this request")
    }

    /// Runs that programs started: on the chat that started them, or in one number.
    private static func runs() {
        struct Day: DayHistoryReading {
            var day: [DayLane]
            func lanes(from: Double, to: Double) -> [DayLane] { day }
        }
        func lane(_ id: String, ago: Double, run: Bool = true, parent: String? = nil) -> DayLane {
            var l = DayLane(id: id, title: id, requests: [DayRequest(id: id, title: id, start: now - ago * 60 - 60, end: now - ago * 60, outcome: .finished)])
            l.isAutomatic = run; l.parent = parent
            return l
        }
        func state(_ id: String, _ phase: Phase, _ starter: Starter? = nil, parent: String? = nil) -> SessionState { var s = session(id, phase); s.startedBy = starter?.rawValue; s.parentId = parent; return s }
        let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        func read(_ shown: [SessionState], _ folded: [SessionState], _ day: [DayLane]) -> TodayDay { TodayDay.read(Day(day: day), chats: shown.map { ($0, $0.id) }, folded: folded, rows: [], span: .day, midnight: midnight, now: now) }
        let mine = state("m", .working), past = [lane("closed", ago: 90, run: false), lane("early", ago: 600), lane("c1", ago: 20, parent: "m"), lane("c2", ago: 20, parent: "closed"), lane("s1", ago: 20), lane("live", ago: 1)]
        let d = read([mine], [state("live", .working, .chat, parent: "m")], past)
        expect(Set(d.lanes.map(\.id)) == ["m", "closed"], "houses for your own chats only: \(d.lanes.map(\.id))")
        expect(d.lanes.first { $0.id == "m" }?.runs == 2 && d.lanes.first { $0.id == "closed" }?.runs == 1 && d.automatic == 2, "every run is counted once, on its chat when that is known")
        expect(d.first == now - 91 * 60, "a script at dawn does not move the start of your day")
        let asks = read([mine, state("live", .waiting, .chat, parent: "m")], [], past)
        expect(asks.lanes.first?.id == "live" && asks.lanes.first { $0.id == "m" }?.runs == 1, "a run that asks for a permission has its own house while it does")
        let quiet = read([], (0..<30).map { state("r\($0)", .working, .script) }, [])
        expect(quiet.lanes.isEmpty && quiet.automatic == 30 && quiet.first == nil, "only automatic runs: no house, and their number")
        for c in [TodayFixture.Case.own, .runs, .quiet] {
            let s = TodayFixture.today(c, span: .day).snapshot
            expect(s.lanes.count == (c == .own ? 4 : 0) && s.automatic + s.lanes.reduce(0) { $0 + $1.runs } == (c == .quiet ? 0 : 30), "the pictures: \(c)")
        }
    }

    private static func spans() {
        let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        expect(TodaySpan.day.start(now: now, first: midnight + 5.5 * 3600) == midnight + 5 * 3600, "an early chat moves the start of the day")
        expect(TodaySpan.day.start(now: midnight + 600, first: nil) == midnight + 600 - 3600, "just after midnight the day still has an hour to show")
    }

    // MARK: Releases

    private static func releases() {
        func step(_ name: String, _ state: BuildState, notRun: Bool = false) -> PipelineStep { var s = PipelineStep(id: name, name: name, state: state); s.notRun = notRun; return s }
        expect(TodayRelease.place(run("1", .running, 5, nil)) == "Stage" && TodayRelease.place(run("1", .running, 5, nil, detail: "custom: deploy-prod")) == "Production", "a deploy's place from what started it")
        expect(TodayRelease.place(run("1", .succeeded, 5, 1, detail: "Me", steps: [step("Test", .succeeded), step("Deploy to dev", .succeeded), step("Deploy to production", .queued)])) == "Dev", "a step that did not run is not where it went")
        expect(TodayRelease.place(run("1", .succeeded, 5, 1, detail: "Me", branch: "deploy-prod-docs", steps: [step("Test", .succeeded)])) == nil, "a branch's name is not a deploy")
        let rows = [run("1", .running, 7, nil), run("2", .failed, 24, 12, detail: "Me"), run("3", .failed, 24, 12, detail: "Me", mine: false), run("4", .succeeded, 50, 40, detail: "Me"), run("5", .succeeded, 200, 190), run("6", .running, 13 * 60, nil), run("7", .canceled, 20, 10)]
        let made = TodayRelease.make(rows, from: now - 3600, now: now)
        expect(made.map(\.id) == ["2", "1"], "deploys and my failed runs in the time, nothing else: \(made.map(\.id))")
        expect(made.first?.words == "Parcel reminders failed" && made.first?.short == "Tests" && made.last?.tone == .working, "a failed run is named by its work")
    }

    // MARK: Sources

    private static func sources() {
        let failed = SourceStatus(text: "Offline", help: "No connection.")
        func isFailed(_ s: DKSource) -> Bool { if case .failed = s { true } else { false } }
        expect(TodaySource.of(on: true, status: nil, at: 0, now: now) == .reading && TodaySource.of(on: true, status: nil, at: now - 60, now: now) == .fresh && TodaySource.of(on: true, status: nil, at: now - 3600, now: now) == .old(at: now - 3600), "reading, fresh and old")
        expect(isFailed(TodaySource.of(on: true, status: failed, at: 0, now: now)) && !TodaySource.of(on: true, status: failed, at: 0, now: now).hasData, "a failure with nothing read has no data")
        if case .off = TodaySource.of(on: false, status: nil, at: 0, now: now) { expect(true, "") } else { expect(false, "a source that is off says it is not set up") }
        expect(TodaySource.of(.failed("x"), readAt: 0, now: now).hasData == false && TodaySource.of(.loading, readAt: now - 60, now: now) == .fresh && TodaySource.of(.loading, readAt: 0, now: now) == .reading, "issues: a failure is never an empty list")
        for broken in [BoardSource.failed("x"), .signInEnded("x"), .outdated("x")] {
            let s = TodaySource.of(broken, readAt: now - 3600, now: now)
            expect(s.hasData && isFailed(s) && s.text("issues")?.contains("Last read at") == true && s.reason?.isEmpty == false, "issues: the last list stays with its time after \(broken)")
        }
        expect(TodaySource.of(.signInEnded("x"), readAt: 0, now: now).reason == "Your Linear sign-in ended" && TodaySource.of(.outdated("x"), readAt: 0, now: now).reason?.contains("Update AI Notch") == true, "issues: what helps is said")
        expect(TodaySource.of(.ok, readAt: now - 3600, now: now) == .old(at: now - 3600), "issues: an old list says so")
        for which in TodayFixture.Case.allCases {
            let s = TodayFixture.today(which).snapshot
            if let n = s.needsYou { expect(n == s.needs.count, "\(which): the number is the number of things on the page: \(n), \(s.needs.count)") }
        }
        expect(isFailed(TodaySource.worst([.fresh, .failed(reason: "", lastGood: nil), .off(reason: "")])) && TodaySource.worst([.fresh, .off(reason: "")]) == .fresh, "the worse of two sources speaks; one not set up is left out")
        // Production.
        var p = ProdSnapshot(); p.access = .ok; p.monitorsAt = now - 30; p.site = "datadoghq.com"
        expect(TodaySource.of(p, now: now) == .fresh && TodayProduction(source: .fresh).line.text == "Production healthy", "production healthy only when it was read")
        expect([LHue.bad, .warn, .grey].map { TodayProduction(source: .fresh, server: $0).line.text } == ["Production has a problem", "Production needs a look", "Production, server not read"] && TodayProduction(source: .fresh, alerts: 1, server: .bad).line.text == "Production, 1 alert open", "production: the server's own figures count too, after an open alert")
        var old = p; old.monitorsAt = now - 1800
        let line = TodayProduction(source: TodaySource.of(old, now: now)).line
        expect(line.tone == .idle && !line.text.contains("healthy"), "old good news is not good news: \(line.text)")
        expect(!TodayProduction(source: TodaySource.of(nil, now: now)).line.text.contains("healthy") && !TodayProduction(source: .failed(reason: "", lastGood: nil)).line.text.contains("healthy"), "no reading, no good news")
        var a = ProdMonitor(id: 7, name: "Sign-in is failing", status: "Alert"); a.triggeredAt = now - 540
        var b = ProdMonitor(id: 8, name: "Older", status: "Alert"); b.triggeredAt = now - 5400
        p.monitors = [b, a, ProdMonitor(id: 9, name: "Slow", status: "Warn")]
        let alert = TodaySource.alert(p, count: 2, rows: [run("9", .succeeded, 20, 12, detail: "custom: deploy-prod"), run("8", .succeeded, 20, 11)])
        expect(alert.title == "Sign-in is failing" && alert.others == 1, "the newest open alert, and how many more")
        expect(alert.line.contains("after the \(TodayWords.clock(now - 720)) release") && alert.release?.absoluteString.hasSuffix("/9") == true, "with the production release before it: \(alert.line)")
        p.monitors = [ProdMonitor(id: 9, name: "Slow", status: "Warn")]
        expect(TodaySource.alert(p, count: 1, rows: []).title == "Production has an open alert", "an alert whose name was not read is still said, and a warning lends it no name")
        p.incidents = [ProdIncident(id: "i1", publicId: 12, title: "Payments are slow", severity: "SEV-2", state: "active", createdAt: now - 600)]
        let incident = TodaySource.alert(p, count: 1, rows: [])
        expect(incident.title == "Payments are slow" && incident.others == 0 && incident.url?.absoluteString.hasSuffix("/incidents/12") == true, "an open incident with no alert is the item")
        let failure = TodayFixture.today(.failure).snapshot
        if case .production? = failure.needs.first { expect(failure.needs[0].tone == .failed, "production stands first, in red") } else { expect(false, "production stands first") }
    }

    // MARK: Prompts

    private static func prompts() {
        func ask(_ tool: String, _ detail: String = "", plain: String? = nil, questions: [ApprovalRequest.Question]? = nil) -> TodayAsk {
            TodayAsk(ApprovalRequest(id: "i", session: "s", agent: nil, agentType: nil, tool: tool, server: nil, detail: detail, sessionRules: [], since: now, questions: questions, preview: nil), plain: plain)
        }
        expect(ask("Bash", "ls").title == "Run this command?" && ask("Bash", "ls", plain: "List the files.").title == "List the files?" && ask("Edit", "a/b.ts").title == "Change b.ts?", "a prompt in words")
        expect(ask("ExitPlanMode").isPlan && ask("AskUserQuestion", questions: [.init(text: "Which?", header: nil, options: ["A", "B"])]).isShort, "a plan, and a question with its own buttons")
        expect(!ask("AskUserQuestion", questions: [.init(text: "Which?", header: nil, options: ["A", "B"], multiSelect: true)]).isShort, "several answers need the form")
        let wide = ask("AskUserQuestion", questions: [.init(text: "Which of the two databases should the new migration run on first, dev or stage?", header: nil, options: ["Dev", "Stage"])])
        expect(!wide.isShort && !wide.titleIsQuestion && wide.title == "A question for you", "a long question stands under the title, once")
    }

    // MARK: The stores

    /// The session store's own history reaches the page: on a folder of its own, with nothing started and nothing shown.
    private static func live() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("today-check-\(UUID().uuidString)", isDirectory: true), before = getenv("CLAUDE_NOTCH_SESSIONS").map { String(cString: $0) }
        setenv("CLAUDE_NOTCH_SESSIONS", base.path, 1)
        defer {
            if let before { setenv("CLAUDE_NOTCH_SESSIONS", before, 1) } else { unsetenv("CLAUDE_NOTCH_SESSIONS") }
            try? FileManager.default.removeItem(at: base)
        }
        guard DayLog.root.path.hasPrefix(base.path) else { return expect(false, "the check has a folder of its own") }
        let store = SessionStore(), time = Date().timeIntervalSince1970, start = max(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 + 1, time - 300)
        let board = ReleaseBoardModel(board: ReleaseBoardStore(fixture: true), sessions: store, builds: nil, reviews: nil, prod: nil), model = TodayModel(board)
        defer { withExtendedLifetime(board) {} }
        func wait(_ done: () -> Bool) { let end = Date().addingTimeInterval(3); while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        model.setVisible(true)
        wait { model.snapshot.needsYou != nil }
        expect(model.snapshot.lanes.isEmpty && !model.snapshot.hasLanes, "a day not read yet is not an empty day")
        DayLog.append([DayEvent(.request, start, id: "r1", text: "Search box", repo: "app"), DayEvent(.turnEnd, start + 1, outcome: .finished)], chat: "live-1", root: DayLog.root)
        store.dayHistory.updateNow([], now: time)
        wait { !model.snapshot.lanes.isEmpty }
        expect(model.snapshot.lanes.map(\.id) == ["live-1"] && model.snapshot.hasLanes, "a change of the history reaches the page: \(model.snapshot.lanes.map(\.id))")
        expect(model.snapshot.lanes.first?.requests.map(\.title) == ["Search box"], "with what was asked")
        model.setVisible(false)
        DayLog.append([DayEvent(.request, start + 2, id: "r2", text: "Second thing", repo: "app")], chat: "live-1", root: DayLog.root)
        store.dayHistory.updateNow([], now: time + 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        expect(model.snapshot.lanes.first?.requests.count == 1, "a page nobody sees reads nothing")
        model.setVisible(true)
        wait { model.snapshot.lanes.first?.requests.count == 2 }
        expect(model.snapshot.lanes.first?.requests.count == 2, "and catches up when it is seen")
        model.setVisible(false)
    }
}

/// How far a page is wider than its window, at each width in turn, in one window far off the screen.
@MainActor
enum DashShrink {
    private final class Seen { var width: CGFloat = 0 }

    static func over(_ page: some View, _ widths: [CGFloat], height: CGFloat = 700) -> [CGFloat] {
        let seen = Seen()
        let host = NSHostingView(rootView: GeometryReader { g in
            page.onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { seen.width = $0 }
                .frame(width: g.size.width, height: g.size.height).environment(\.dkSmall, g.size.width < DK.smallWidth)
        })
        let w = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: widths.first ?? 980, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = host
        w.orderBack(nil)
        defer { w.orderOut(nil) }
        return widths.map { width in
            w.setContentSize(NSSize(width: width, height: height))
            let end = Date().addingTimeInterval(0.25)
            while Date() < end { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            return seen.width - width
        }
    }
}
