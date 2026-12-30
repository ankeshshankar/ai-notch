import AppKit
import BoardCore
import DashCore
import SwiftUI

// `AINotch --issues-check`: the Issues page's groups, matches, order, words and states on made-up data. No network and
// nothing on the screen.
@MainActor
enum IssuesCheck {
    static func run() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let now = 1_797_000_000.0
        groups(expect, now)
        agents(expect, now)
        next(expect, now)
        words(expect, now)
        problems(expect, now)
        width(expect)
        print("issues page: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }

    private static func shown(_ d: IssuesData) -> [String] { (d.inProgress + d.inReview + d.upNext + d.doneToday + d.doneBefore).map(\.id) }

    private static func groups(_ expect: (Bool, String) -> Void, _ now: Double) {
        let d = IssuesFixture.state("normal", now: now).data
        expect(d.inProgress.count == 6 && d.inReview.count == 4 && d.upNext.count == 6 && d.doneToday.count == 2 && d.doneBefore.count == 3, "normal: the picture's groups")
        expect(d.open == 16 && d.open == d.inProgress.count + d.inReview.count + d.upNext.count, "16 open is the three groups together")
        expect(d.old.map(\.id) == ["MOB-29"] && d.old[0].detail == "MOB-29, no change for 9 days", "old issues: the shared count's, with how long")
        expect(d.inProgress.first { $0.id == "MOB-29" }?.old == true && d.inProgress.filter(\.old).count == 1, "the old one is marked in its group")

        // Every mix of facts, each twice in the list: an issue shows once, a canceled one never, and the counts agree.
        var issues: [LinearIssue] = [], id = 0
        for kind in [LinearStateKind.triage, .backlog, .unstarted, .started, .completed, .canceled] { for name in ["In Progress", "In Review", "Code review", nil] as [String?] { for p in 0...4 { for hours in [1.0, 192.0, 480.0] as [Double] {
            id += 1
            var i = IssuesFixture.issue("MIX-\(id)", "Mix \(id)", kind, state: name, priority: p, changedHours: hours, now: now)
            i.stateName = name
            if kind == .completed, id % 2 == 0 { i.completedAt = i.updatedAt }
            issues.append(i)
        } } } }
        let work = issues.map { WorkIssue(id: $0.identifier, inProgress: $0.isInProgress, updatedAt: $0.updatedAt) }
        let counts = WorkCounts.make(sessions: [], pullRequests: [], runs: [], issues: work, now: now), g = LinearIssues.groups(issues, now: now)
        let mix = IssuesData.make(.init(issues: issues + issues, total: issues.count * 2, old: counts.oldIssues, now: now)), all = shown(mix)
        expect(all.count == Set(all).count && all.count == g.total, "\(issues.count) mixes: each in one group only (\(all.count) of \(g.total))")
        expect(mix.open == g.open && mix.inProgress.count + mix.inReview.count + mix.upNext.count == g.open, "open is the shared grouping's")
        expect(mix.old.map(\.id) == counts.oldIssues && mix.old.count == counts.oldIssuesCount && mix.old.count > 1, "old issues are the shared count's, in its order")
        expect(Set(mix.old.map(\.id)).isSubset(of: Set(mix.inProgress.map(\.id))), "an old issue is one in progress, never in review")
        let canceled = Set(issues.filter { $0.stateKind == .canceled }.map(\.identifier))
        expect(canceled.isDisjoint(with: all), "a canceled issue is nowhere")

        // Today by Linear's finish time only.
        let start = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        var late = IssuesFixture.issue("D-1", "Late comment", .completed, now: now); late.completedAt = nil; late.updatedAt = now
        let done = IssuesData.make(.init(issues: [IssuesFixture.issue("D-2", "At midnight", .completed, done: start, now: now), IssuesFixture.issue("D-3", "Before", .completed, done: start - 1, now: now), late], now: now))
        expect(done.doneToday.map(\.id) == ["D-2"] && Set(done.doneBefore.map(\.id)) == ["D-1", "D-3"], "done today: from midnight, and only with a finish time")

        let found = IssuesFixture.state("normal", query: "BACKEND urgent", now: now).data
        expect(found.inProgress.map(\.id) == ["SRV-18"] && found.inReview.isEmpty && found.searching && found.open == 16, "search: every word, repository and priority too; the total stays")
        expect(IssuesFixture.state("normal", query: "mob-29", now: now).data.old.count == 1 && IssuesFixture.state("normal", query: "mob-41", now: now).data.old.isEmpty, "search goes over the cards")
    }

    private static func agents(_ expect: (Bool, String) -> Void, _ now: Double) {
        let d = IssuesFixture.state("normal", now: now).data
        func row(_ id: String) -> IssuesData.Row? { (d.inProgress + d.inReview + d.upNext).first { $0.id == id } }
        expect(row("MOB-41")?.note == "Agent running, 24 min" && row("MOB-41")?.tone == .working && row("MOB-41")?.age == "Now", "a running agent, and since when")
        expect(row("SRV-18")?.note == "Agent waiting for you" && row("SRV-18")?.tone == .waiting && row("SRV-18")?.age == "4 min", "an agent that waits")
        expect(row("MOB-29")?.note == "No agent on it" && row("MOB-29")?.age == "9 d", "nobody on it")
        expect(row("MOB-35")?.note == "1 of 2 approved" && row("SRV-09")?.note == "0 of 1 approved", "in review: the pull request's approvals")
        expect(row("MOB-35")?.place == "MOB-35, Mobile app" && row("MOB-41")?.place == "MOB-41, Mobile app", "the repository from the pull request or the agent")

        let one = [IssuesFixture.issue("ENG-9", "Nine", .started, branch: "me/eng-9-nine", now: now)]
        func note(_ branch: String, _ doing: IssueAgent.Doing = .working, issues: [LinearIssue] = one) -> String {
            IssuesData.make(.init(issues: issues, agents: [IssueAgent(doing: doing, repo: "w/r", branch: branch, since: now - 30)], now: now)).inProgress[0].note
        }
        expect(note("ME/ENG-9-NINE") == "Agent running" && note("fix/eng-9") == "Agent running", "an agent matches by Linear's branch or the id in its own")
        expect(note("fix/eng-91") == "No agent on it" && note("main") == "No agent on it", "ENG-91 is not ENG-9, and main is nobody's")
        expect(note("fix/eng-9", .idle) == "Agent finished its turn", "an agent at rest is not running")
        let mixed = [IssueAgent(doing: .idle, repo: "w/r", branch: "a/eng-9", since: now), IssueAgent(doing: .working, repo: "w/r", branch: "b/eng-9", since: now - 600), IssueAgent(doing: .working, repo: "w/r", branch: "c/eng-9", since: now - 60)]
        expect(IssuesData.make(.init(issues: one, agents: mixed, now: now)).inProgress[0].note == "2 agents running, 10 min", "two agents, the longest")
        expect(IssuesData.make(.init(issues: one, agents: mixed + [IssueAgent(doing: .waiting, repo: "w/r", branch: "d/eng-9", since: now)], now: now)).inProgress[0].note == "Agent waiting for you", "one that waits comes first")

        var review = one; review[0].stateName = "In Review"
        func approvals(_ known: Bool, link: String? = nil, agents: [IssueAgent] = []) -> String {
            var r = review; r[0].linkedPR = link
            return IssuesData.make(.init(issues: r, pullsKnown: known, agents: agents, now: now)).inReview[0].note
        }
        expect(approvals(true) == "No open pull request" && approvals(false) == "Approvals not read", "no pull request, and not read, are two things")
        expect(approvals(false, link: "https://bitbucket.org/w/r/pull-requests/71") == "Pull request 71", "Linear's own link is named, without approvals")
        expect(approvals(true, link: "https://bitbucket.org/w/r/pull-requests/71", agents: [mixed[1]]) == "Pull request 71, agent running", "an agent on one in review")
    }

    private static func next(_ expect: (Bool, String) -> Void, _ now: Double) {
        let d = IssuesFixture.state("normal", now: now).data
        expect(d.upNext.map(\.id) == ["SRV-26", "MOB-47", "SRV-28", "MOB-49", "MOB-51", "SRV-30"], "up next: urgent, then the nearest due date, then planned before backlog; got \(d.upNext.map(\.id))")
        expect(d.start?.id == "SRV-26" && d.start?.symbol == nil && (d.start?.detail.hasSuffix("No agent is on it.") ?? false), "start next: the urgent one")
        func make(_ list: [(String, Int, Int?)], agents: [String] = []) -> IssuesData {
            IssuesData.make(.init(issues: list.map { IssuesFixture.issue($0.0, $0.0, .unstarted, priority: $0.1, due: $0.2.map { IssuesFixture.day($0, now) }, now: now) },
                                  agents: agents.map { IssueAgent(doing: .working, repo: "w/r", branch: "me/\($0.lowercased())", since: now) }, now: now))
        }
        expect(make([("A-1", 1, nil), ("A-2", 1, 5), ("A-3", 2, -4), ("A-4", 2, nil)]).upNext.map(\.id) == ["A-2", "A-1", "A-3", "A-4"], "urgent first, due or not; then overdue")
        expect(make([("A-1", 1, nil), ("A-2", 3, 5)], agents: ["A-1"]).start?.id == "A-2", "one with an agent is not picked")
        let taken = make([("A-1", 1, nil)], agents: ["A-1"])
        expect(taken.start == nil && taken.allTaken, "all taken is said")
        let none = make([])
        expect(none.start == nil && !none.allTaken, "nothing planned is not all taken")
        expect(make([("A-1", 2, nil)]).start?.detail == "A-1. High priority. No agent is on it.", "start next without a due date")
        expect(make([("A-1", 0, -1)]).upNext[0].note == "Overdue" && make([("A-1", 0, nil)]).upNext[0].note == "No due date", "up next says when it is due")
    }

    private static func words(_ expect: (Bool, String) -> Void, _ now: Double) {
        let d = IssuesFixture.state("normal", now: now).data
        expect(d.doneToday.allSatisfy { $0.age == "Today" && $0.note.hasPrefix("Done at ") }, "done today, with its time")
        expect(d.inProgress.allSatisfy { $0.help.contains("Click opens it in Linear") && !$0.help.contains("\n\n") && $0.spoken.contains($0.title) && $0.spoken.contains($0.id) }, "hover help and VoiceOver have the whole row")
        let late = IssuesData.make(.init(issues: [IssuesFixture.issue("A-1", "A", .started, due: IssuesFixture.day(-1, now), now: now)], now: now))
        expect(late.inProgress[0].place == "A-1, overdue", "a due date on one in progress")
        var uncounted = IssuesData.Input(); uncounted.issues = [LinearIssue(identifier: "ENG-1", title: "t", url: "")]; uncounted.total = LinearReader.moreThanListed
        expect(IssuesData.make(uncounted).more == "Newest 1", "more than were read is said when Linear gives no count")
        expect(IssuesFixture.state("notes", now: now).data.more == "Newest \(d.open + 5) of 240" && d.more == nil, "more than were read is said")
        var plain = IssuesFixture.issue("A-1", "A", .started, now: now); plain.url = ""; plain.updatedAt = nil; plain.branchName = nil
        let r = IssuesData.make(.init(issues: [plain], now: now)).inProgress[0]
        expect(r.url == nil && r.age == "" && !r.old, "without an address or a change time nothing is made up")
    }

    private static func problems(_ expect: (Bool, String) -> Void, _ now: Double) {
        func p(_ s: BoardSource, _ at: Double = 5) -> IssuesProblem? { IssuesProblem.of(s, readAt: at) }
        expect(p(.ok) == nil && p(.loading, 0) == nil && p(.failed("x")) == nil, "a good read, a first read and one failed read keep the page")
        expect(p(.signInEnded("x"))?.cure == .reconnect && p(.needsKey)?.cure == .reconnect, "an ended sign-in: reconnect helps")
        let changed = p(.outdated("x"))
        expect(changed?.cure == .update && changed?.what == "Linear changed. Update AI Notch." && !(changed?.help.contains("Reconnect to") ?? true), "a changed Linear: update, no promise of reconnecting")
        expect(p(.failed("HTTP 502"), 0)?.what == "Linear did not answer (HTTP 502).", "no list at all: the reason")

        func s(_ l: BoardSource, _ at: Double) -> DKSource { IssuesState(linear: l, readAt: at, now: now).source }
        expect(s(.ok, now - 60) == .fresh && s(.ok, now - 1801) == .old(at: now - 1801) && s(.loading, 0) == .reading, "fresh, old, reading")
        expect(s(.failed("x"), 0) == .failed(reason: "x", lastGood: nil) && s(.failed("x"), 9) == .failed(reason: "x", lastGood: 9), "failed, with or without a last list")
        expect(!s(.needsKey, 0).hasData && !s(.idle, 0).hasData, "never read is never a zero")
        expect(IssuesState(auth: .signedIn(scopes: ["read"])).beyond == nil && IssuesState(auth: .signedIn(scopes: ["read", "write"])).beyond?.contains("write") == true, "more than reading granted is said")
        func again(_ a: LinearSignIn, _ note: String? = nil) -> Bool { IssuesState(auth: a, authNote: note).reconnect }
        expect(!again(.signedIn(scopes: ["read"])) && !again(.waiting) && !again(.working("Signing in")), "connected, or signing in: no Reconnect in the footer")
        expect(again(.signedOut) && again(.signInAgain("expired")) && again(.signedIn(scopes: ["read", "write"])) && again(.signedIn(scopes: ["read"]), "Access was not allowed in Linear."), "ended, refused or more than reading: Reconnect in the footer")
        expect(IssuesBoard.readOnly == "Read only. AI Notch cannot change your issues.", "the promise")
    }

    /// The longest names stay inside their columns, the letters on the counter, and every state can be laid out, wide and small.
    private static func width(_ expect: (Bool, String) -> Void) {
        func scrolls(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrolls) }
        // The page of a window of 1440x900, 1240x800, 1100x700 and 980x620.
        for size in [CGSize(width: 1440, height: 822), CGSize(width: 1240, height: 722), CGSize(width: 1100, height: 622), CGSize(width: 980, height: 542)] {
            let plan = IssuesPlan(width: size.width, height: size.height), at = Int(size.width)
            for name in IssuesFixture.names {
                let state = IssuesFixture.state(name), d = state.data
                let host = NSHostingView(rootView: IssuesBoard(state: state, actions: .init(), chats: IssuesFixture.chats(state)))
                // In a window that is never shown: without one the lists have no content to measure.
                let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
                window.isReleasedWhenClosed = false; window.contentView = host
                host.frame = CGRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)); host.layoutSubtreeIfNeeded()
                let lists = scrolls(host), hasLists = state.problem == nil || state.readAt > 0
                expect(lists.count == (hasLists ? 4 : 0), "\(name) at \(at): four lists, or the words that say why not")
                expect(lists.allSatisfy { (1...$0.frame.width + 1).contains($0.documentView?.frame.width ?? 0) && $0.frame.width <= plan.wide(0) + 21 }, "\(name) at \(at): nothing wider than its column")
                func hidden(_ v: NSScrollView) -> Bool { (v.documentView?.frame.height ?? 0) > v.frame.height + 1 }
                // Few issues: nothing scrolls. Many: their columns do.
                if ["one", "empty"].contains(name) { expect(!lists.contains(where: hidden), "\(name) at \(at): nothing scrolls") }
                if ["many", "crowd"].contains(name) { expect(lists.contains(where: hidden), "\(name) at \(at): the long columns scroll") }
                // One letter for one issue, inside its column; the rest is a number.
                let letters = d.letters(plan)
                for part in IssuesPart.allCases {
                    let n = d.rows(part).count, r = plan.row(n, part.rawValue), mine = letters.filter { $0.part == part }
                    expect(mine.count == r.shown && r.shown + r.more == n && mine.allSatisfy { $0.x - $0.slot / 2 >= plan.left(part.rawValue) - 1 && $0.x + $0.slot / 2 <= plan.left(part.rawValue) + plan.wide(part.rawValue) + 1 },
                           "\(name) at \(at): \(part.title) has a letter for each issue, or says how many more")
                }
            }
        }
    }
}

// `AINotch --issues-bench [--size WxH]`: the page on made-up data in a window in front that takes no click and no focus,
// for about ten seconds. Prints what the main thread did for each kind of change, and what a frame of the crew takes.
@MainActor
enum IssuesBench {
    private final class Script: ObservableObject { @Published var picked: String?; @Published var over: String? }
    private struct Stage: View {
        @ObservedObject var script: Script
        let state: IssuesState
        var body: some View { IssuesBoard(state: state, actions: .init(), chats: IssuesFixture.chats(state), picked: script.picked, over: script.over).background(DK.window) }
    }
    private static var held: [Any] = []

    static func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let size = CommandLine.arguments.contains("--small") ? CGSize(width: 980, height: 542) : CGSize(width: 1440, height: 822)
        let script = Script(), window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: Stage(script: script, state: IssuesFixture.state("normal")))
        window.appearance = NSAppearance(named: .darkAqua)
        window.ignoresMouseEvents = true; window.level = .floating
        if let screen = NSScreen.main { window.setFrameOrigin(CGPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2)) }
        window.orderFrontRegardless()
        let turns = DashTurns()
        var crew: [Double] = []
        IssuesCrew.onAnyFrame = { crew.append($0 * 1000) }
        held = [window, script, turns]
        var isCovered = false
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { _ in MainActor.assumeIsolated { if !window.occlusionState.contains(.visible) { isCovered = true } } }
        func line(_ name: String, _ all: [Double]) {
            let s = all.sorted(); guard !s.isEmpty else { return print("\(name): none") }
            print(String(format: "%@: %d, half under %.2f ms, 95%% under %.2f, longest %.2f, over 8.3 ms %d", name, s.count, s[s.count / 2], s[min(s.count - 1, s.count * 95 / 100)], s.last!, s.filter { $0 > 8.3 }.count))
        }
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            await wait(2.5)
            let ids = ["SRV-26", "MOB-47", "MOB-41", "SRV-15", "MOB-33", "SRV-18"]
            for id in ids { script.over = id; await wait(0.3) }
            script.over = nil; await wait(0.5)
            turns.clear(); crew = []
            for id in ids + ids { script.over = id; await wait(0.12) }
            script.over = nil; await wait(0.4); turns.line("pointer over twelve letters")
            for id in ids { script.picked = id; await wait(0.35) }
            turns.clear(); crew = []
            for id in ids + ids { script.picked = id; await wait(0.35) }
            turns.line("twelve opened"); line("crew frames meanwhile", crew)
            if CommandLine.arguments.contains("--short") { exit(0) }
            script.picked = nil; await wait(1)
            crew = []
            let used = DashTurns.used(); await wait(8)
            line("eight seconds at rest, crew frames", crew); print(String(format: "processor at rest: %.2f%% of one core", (DashTurns.used() - used) / 8 * 100))
            if isCovered { print("something covered the window meanwhile: the crew stood still then") }
            window.orderOut(nil); await wait(0.5); crew = []; let hiddenFrom = DashTurns.used(); await wait(3)
            print(String(format: "hidden: %d crew frames, processor %.2f%%", crew.count, (DashTurns.used() - hiddenFrom) / 3 * 100))
            exit(0)
        }
        app.run()
        exit(0)
    }
}
