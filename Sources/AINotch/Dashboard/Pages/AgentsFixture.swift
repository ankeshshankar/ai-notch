import DashCore
import NotchCore
import SwiftUI

// Invented data for pictures and checks of the Agents page; nothing here is read from the Mac.
// `AINotch --dashboard-render agents <out.png> [--light] [--size WxH] [--count 0|1|8|15|20] [--ask bash|edit|question|form|plan|window|three|none]
//  [--picked <n>] [--query <text>] [--filter waiting|failed|running|finished] [--source reading|failed|old|off] [--open] [--long]`
// `AINotch --agents-page-check`: the page's rules, no window.

struct AgentsSample {
    var snapshot = AgentsSnapshot()
    var now: Double
    var asks: [AgentsAsk] = []
    var picked: String?
    var detail: [String: AgentsDetail] = [:]
    var files: [String: AgentsFiles.Answer] = [:]
    var lines: [AgentsFiles.Line] = []

    /// Today at 3:40 PM, so every clock time in a picture is the same.
    static let clock = Calendar.current.date(bySettingHour: 15, minute: 40, second: 0, of: Date())!.timeIntervalSince1970

    /// `runs`: as many automatic ones, two of them started by the first chat.
    static func make(_ count: Int, ask: String = "bash", long: Bool = false, runs: Int = 0) -> AgentsSample {
        let now = clock, m = 60.0
        func at(_ h: Int, _ min: Int) -> Double { now + Double((h - 15) * 60 + min - 40) * 60 }
        func going(_ step: Double, _ request: Double, _ chat: Double) -> AgentTimes {
            var s = SessionState(id: "", cwd: "", now: now - chat * m)
            s.phase = .working; s.turnStartedAt = now - request * m; s.current = ToolNow(id: "", name: "Bash", server: nil, since: now - step * m)
            return AgentTimes(s)
        }
        func over(_ ago: Double, _ chat: Double) -> AgentTimes {
            var s = SessionState(id: "", cwd: "", now: now - chat * m)
            s.phase = .idle; s.finishedAt = now - ago * m
            return AgentTimes(s)
        }
        func kid(_ name: String, _ doing: String, _ min: Double, background: Bool = false) -> AgentsKid { AgentsKid(id: name, name: name, isBackground: background, doing: doing, start: now - min * m, note: background ? "npm run watch" : "Explore, 14 tool calls") }
        let can = AgentsControls(canAsk: true, takesNote: true)
        var rows = [
            AgentsRow(id: "a1", name: "Booking payment fix", place: "Backend", tone: .waiting, doing: "Waiting for you", times: going(4, 18, 430), kids: [kid("Stage watcher", "Watching the stage deploy", 7, background: true)], memory: 41, controls: can),
            AgentsRow(id: "a2", name: "Visitor list redesign", place: "Mobile app", tone: .working, doing: "Running visitor tests", times: going(6, 24, 320),
                      kids: [kid("Search tests", "Writing three tests", 3), kid("App dev server", "Running, no errors", 170, background: true)], memory: 62, model: "Opus 5.6", controls: can),
            AgentsRow(id: "a3", name: "Faster home screen", place: "Mobile app", tone: .working, doing: "Measuring the app start", times: going(5, 11, 155), memory: 88, isTight: true, controls: can),
            AgentsRow(id: "a4", name: "Parcel search", place: "Backend", tone: .working, doing: "Writing the index", times: going(12, 26, 57), kids: [kid("Index options", "Comparing three options", 8)], memory: 18, controls: can),
            AgentsRow(id: "a5", name: "Guest pass sharing", place: "Mobile app", tone: .working, doing: "Building the app", times: going(11, 38, 100), memory: 30, controls: can),
            AgentsRow(id: "a6", name: "Push message wording", place: "Backend", tone: .done, doing: "Finished", times: over(1.2, 10), lastRequest: 8.8 * m),
            AgentsRow(id: "a7", name: "Dark mode icons", place: "Mobile app", tone: .done, doing: "Finished", times: over(15, 35), lastRequest: 20 * m),
            AgentsRow(id: "a8", name: "Meter reading export", place: "Backend", tone: .done, doing: "Finished", times: over(31, 156), lastRequest: 21 * m),
        ]
        if count > 8 || long { rows[1].kids += [AgentsKid(id: "old", name: "Search in the old app", isBackground: false, doing: "Finished", tone: .done, start: now - 9 * m, end: now - 4 * m)] }
        let names = ["Room booking rules", "Monthly bill summary", "Clean up old flags", "Helper ratings", "Catalogue photos", "Front desk notes", "Notice board drafts", "Payment receipts", "Lost and found list", "Street names in search", "Older phones", "Holiday calendar"]
        for (i, n) in names.enumerated() {
            let d = Double(i)
            rows.append(AgentsRow(id: "b\(i)", name: n, place: i % 2 == 0 ? "Web app" : "Backend, started by Parcel search", tone: i == 0 ? .failed : i < 4 ? .working : .idle, doing: i == 0 ? "Stopped by an error" : i < 4 ? "Reading files" : "Idle",
                                  times: i == 0 ? over(3, 40) : i < 4 ? going(d, 7 + d, 90 + d) : over(200 + d * 40, 300 + d * 60), lastRequest: i == 0 ? 12 * m : i < 4 ? nil : 14 * m))
        }
        for i in rows.indices { rows[i].work = [2, 5, 4, 3, 5, 1][i % 6] }
        // With runs, the four chats of Today's picture.
        if runs > 0 { rows = [0, 1, 2, 5, 3, 4].map { rows[$0] } + rows[6...] }
        rows = Array(rows.prefix(count))
        if ask == "none", !rows.isEmpty { rows[0].tone = .working; rows[0].doing = "Reading files" }
        if long, rows.count > 3 {
            var under = kid("Test phone log", "Running", 2, background: true); under.under = "Search tests"
            rows[1].kids.insert(under, at: 1)
            rows[1].name = "Redesign the visitor list with a search box and filters for guests and deliveries"
            rows[1].place = "mobile-workspace-scaffold-and-more, started by Booking payment fix"
            rows[1].doing = "Running the visitor tests on both phones again after the last change"
            rows[1].kids[0].name = "Write tests for the search and the empty list"; rows[1].kids[0].doing = "Reading connected tools and the old tests for the same screen"
            rows[2].name = "customer-notifications-settings-screen-v2"
        }
        var s = AgentsSample(now: now)
        s.snapshot = AgentsSnapshot(rows: rows.sorted(by: AgentsSnapshot.before), helpers: count > 3 ? 2 : 0, background: count > 1 ? 2 : 0)
        if count > 0 { s.asks = asks(ask, now: now) }
        if runs > 0 {
            let names = ["Check the refund rules", "Read the booking service", "Compare the two layouts", "Look for old flags", "Count the slow requests", "Write the release note", "Name the new icons", "Sort the parcel list"]
            let all = (0..<runs).map { i -> AgentsRow in
                let d = Double(i), isLive = i < 4
                var r = AgentsRow(id: "run\(i)", name: names[i % 8], place: i % 3 == 0 ? "Backend" : "Mobile app", tone: isLive ? .working : i == 6 ? .failed : i > 24 ? .idle : .done,
                                  doing: i == 3 ? "Looks stuck, quiet for 14 min" : isLive ? ["Reading files", "Searching the code", "Running tests"][i] : i == 6 ? "Stopped by an error" : i > 24 ? "Ended before it was done" : "Finished",
                                  times: isLive ? going(i == 3 ? 14 : d + 1, d * 2 + 3, d * 2 + 3) : over(d * 6, d * 6 + 4), lastRequest: isLive ? nil : 4 * m, agent: i % 2 == 0 ? "Cursor" : "Claude Code")
                r.isRun = true; r.canOpen = false; r.isHanging = i == 3; r.place += count > 0 && i < 2 ? ", started by Booking payment fix" : ", started by a program"
                return r
            }
            let mine = count > 0 ? min(2, runs) : 0
            if mine > 0, let first = s.snapshot.rows.firstIndex(where: { $0.id == "a1" }) { s.snapshot.rows[first].runs = Array(all.prefix(mine)) }
            s.snapshot.automatic = Array(all.dropFirst(mine))
        }

        func step(_ i: Int, _ h: Int, _ min: Int, _ text: String, _ length: Double?) -> AgentsStep { AgentsStep(id: "s\(i)", start: at(h, min), end: length.map { at(h, min) + $0 * m }, text: text, tone: length == nil ? .working : .done) }
        func request(_ i: Int, _ h: Int, _ min: Int, _ title: String, _ length: Double) -> AgentsRequest { AgentsRequest(id: "r\(i)", start: at(h, min), end: at(h, min) + length * m, title: title, tone: .done) }
        s.detail["a2"] = AgentsDetail(id: "a2", history: .known, request: AgentsRequest(id: "r5", start: at(15, 16), end: nil, title: long ? "Add a search box that finds guests by name, flat and phone number" : "Add a search box", tone: .working),
                                      steps: [step(1, 15, 16, "Add the search box", 7), step(2, 15, 23, "Start the simulator", 2), step(3, 15, 25, "Take screenshots", 5), step(4, 15, 30, "Check types", 4), step(5, 15, 34, "Run the visitor tests", nil)],
                                      earlier: [request(4, 14, 28, "Match the new design", 31), request(3, 13, 12, "Fix the date label", 5), request(2, 11, 30, "Draw the empty screen", 78), request(1, 10, 20, "Build the first layout", 52)], count: 5, since: at(10, 20))
        if long {
            s.detail["a2"]?.steps = (0..<9).map { step($0, 15, 16 + $0 * 2, $0 == 3 ? "Check the types of every package again" : "Change the list", $0 == 8 ? nil : 2) }
            s.detail["a2"]?.steps[6].tone = .failed
        }
        func file(_ name: String, _ min: Double, new: Bool = false) -> AgentsFiles.File { .init(path: "/work/app/src/" + name, isNew: new, edits: 3, last: now - min * m) }
        s.files["a2"] = .known([file(long ? "VisitorSearchWithFiltersForGuestsAndDeliveries.test.tsx" : "VisitorSearch.tsx", 3, new: true), file("VisitorList.tsx", 5), file("strings.ts", 9), file("useVisitors.ts", 20), file(".env.local", 30)])
        s.files["a3"] = .known([]); s.files["a1"] = .failed
        s.lines = [.init(kind: .same, text: "export function VisitorSearch() {"), .init(kind: .removed, text: "  const [text] = useState('')"), .init(kind: .added, text: "  const [text, setText] = useState('')"), .init(kind: .same, text: "  return (")]
        return s
    }

    static func asks(_ kind: String, now: Double) -> [AgentsAsk] {
        func ask(_ id: String, _ tool: String, _ detail: String, rules: [String] = [], questions: [ApprovalRequest.Question]? = nil, preview: [ApprovalRequest.PreviewLine]? = nil, plain: String? = nil, chat: String = "Booking payment fix", ago: Double = 4) -> AgentsAsk {
            let r = ApprovalRequest(id: id, session: "a1", agent: nil, agentType: nil, tool: tool, server: nil, detail: detail, sessionRules: rules, since: now - ago * 60, questions: questions, preview: preview)
            return AgentsAsk(id: id, session: "a1", chat: chat, since: r.since, pending: .init(request: r, shownAt: now), plain: plain)
        }
        let bash = ask("p1", "Bash", "npm run migrate -- --env stage", rules: ["Bash(npm run migrate:*)"], plain: "Update the stage data")
        switch kind {
        case "none": return []
        case "long": return [ask("p1", "Bash", "cd /work/backend && NODE_ENV=stage npm run migrate -- --env stage --from 2026-12-01 --to 2026-12-23 --collection bookings --batch 500 && npm run verify", rules: ["Bash(npm run migrate:*)"], plain: "Update the booking data on stage and check that every payment still has its booking")]
        case "edit": return [ask("p1", "Edit", "src/booking/payment.ts", rules: ["Edit"], preview: [.init(.removed, "const paid = true"), .init(.added, "const paid = order.paid")])]
        case "question": return [ask("p1", "AskUserQuestion", "", questions: [.init(text: "Which payment date should count?", header: "Date", options: ["Day paid", "Day booked"])])]
        case "form": return [ask("p1", "AskUserQuestion", "", questions: [.init(text: "When a guest cancels after the payment, which of these should the booking list show until the refund is done?", header: "Refunds", options: ["The booking with a refund label", "Nothing", "Both, one under the other"])])]
        case "plan": return [ask("p1", "ExitPlanMode", "", rules: ["Edit"], preview: [.init(.context, "1. Add the date"), .init(.context, "2. Test it")])]
        case "window": return [AgentsAsk(id: "chat-a1", session: "a1", chat: "Booking payment fix", since: now - 240, reason: AgentsAsk.reason("permission"))]
        case "three": return [bash, ask("p2", "Write", "docs/plan.md", chat: "Parcel search", ago: 2), AgentsAsk(id: "chat-a5", session: "a5", chat: "Guest pass sharing", since: now - 60, reason: AgentsAsk.reason("you"))]
        default: return [bash]
        }
    }
}

/// The page with sample data, and what the arguments ask for.
private struct AgentsPicture: View {
    @StateObject var page: AgentsPageModel
    let query: String, filter: AgentsFilter?, opened: Set<String>, hovered: String?
    var body: some View {
        DashPicture(pane: .agents, counts: DashCounts(needsYou: 2, agents: page.snapshot.rows.count { [.waiting, .working].contains($0.tone) }, pullRequests: 3), query: query) {
            AgentsContent(page: page, query: query, opened: opened, filter: filter, hovered: hovered, isOnPicture: hovered != nil)
        }
    }
}

@MainActor
enum AgentsPicturePage {
    static func register() {
        DashRender.pages["agents"] = { a in
            var s = AgentsSample.make(DashRender.option("--count", a).flatMap(Int.init) ?? 8, ask: DashRender.option("--ask", a) ?? "bash", long: a.contains("--long"), runs: DashRender.option("--runs", a).flatMap(Int.init) ?? 0)
            s.picked = DashRender.option("--picked", a)
            switch DashRender.option("--source", a) {
            case "reading": s = AgentsSample(snapshot: AgentsSnapshot(source: .reading), now: s.now)
            case "failed": s = AgentsSample(snapshot: AgentsSnapshot(source: .failed(reason: "", lastGood: nil)), now: s.now)
            case "off": s = AgentsSample(snapshot: AgentsSnapshot(source: .off(reason: "This window has no chats to read.")), now: s.now)
            default: break
            }
            return AnyView(AgentsPicture(page: AgentsPageModel(s), query: DashRender.option("--query", a) ?? "", filter: DashRender.option("--filter", a).flatMap(AgentsFilter.init(rawValue:)), opened: Set(a.contains("--open") ? ["a2"] : []).union(a.contains("--open-runs") ? [AgentsLine.othersKey, AgentsLine.key("a1")] : []), hovered: DashRender.option("--hover", a)))
        }
        // The parts that open over the page: a picture of a window has no popovers in it.
        DashRender.pages["agents-changes"] = { _ in
            let s = AgentsSample.make(8)
            let files: [AgentsFiles.File] = if case .known(let f)? = s.files["a2"] { f } else { [] }
            return AnyView(HStack(alignment: .top, spacing: 30) {
                AgentsChanges(chat: "Visitor list redesign", files: files, transcript: "", lines: { _, _ in s.lines }, open: files.first?.path)
                if let r = AgentsSample.asks("form", now: s.now).first?.pending?.request { PromptForm(request: r, note: "For any other answer, open the chat.") { _ in } }
            }.padding(20))
        }
    }
}

@MainActor
enum AgentsPageCheck {
    nonisolated static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--agents-page-check") else { return }
        // Set before anything asks for a path: this check never reads or writes the app's own files.
        let own = NSTemporaryDirectory() + "agents-page-\(getpid())"
        setenv("CLAUDE_NOTCH_SESSIONS", own, 1); setenv("CLAUDE_NOTCH_SOCKET", own + ".sock", 1)
        let failed = MainActor.assumeIsolated { let a = rules(), b = clicks(socket: own + ".sock"), c = visits(in: own + "-visits"), d = BandCheck.run(); return (checks: a.checks + b.checks + c.checks + d.checks, failures: d.failures + a.failures + b.failures + c.failures) }
        // The file reader is an actor: the main thread waits for it here.
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var more = (0, 0)
        Task.detached { more = await files(); done.signal() }
        done.wait()
        try? FileManager.default.removeItem(atPath: own)
        print("agents-page-check: \(failed.checks - failed.failures + more.0 - more.1)/\(failed.checks + more.0) passed")
        exit(failed.failures + more.1 == 0 ? 0 : 1)
    }

    /// A prompt from a hook reaches the page, and a click on it goes back through the approval centre with its rules.
    static func clicks(socket: String) -> (checks: Int, failures: Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        func spin(_ seconds: Double, until done: () -> Bool = { false }) { let end = Date().addingTimeInterval(seconds); while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        // The store is not started: no scan, no list of processes, only its approval centre on a socket of its own.
        let store = SessionStore(), page = AgentsPageModel(store)
        store.approvals.start()
        defer { store.approvals.stop() }
        page.setVisible(true)
        func prompt(_ id: String) -> Int32? {
            guard let fd = ApprovalSocket.connect(to: socket), ApprovalSocket.send(ApprovalRequest(id: id, session: "t-page", agent: nil, agentType: nil, tool: "Bash", server: nil, detail: "ls " + id, sessionRules: [], since: Date().timeIntervalSince1970), to: fd) else { return nil }
            return fd
        }
        guard let one = prompt("one") else { return (1, 1) }
        spin(3) { !page.asks.isEmpty }
        guard let two = prompt("two") else { return (1, 1) }
        spin(3) { page.asks.count == 2 }
        expect(page.asks.map(\.id) == ["one", "two"] && page.asks[0].detail == "ls one", "the page has the prompts, oldest first")
        page.actions.answer("two", .allow, nil)
        expect(store.approvals.pending.count == 2, "a click in the first 0.6 s does nothing")
        spin(0.7)
        page.actions.answer("gone", .allow, nil)
        expect(store.approvals.pending.count == 2, "a click for a prompt that is gone answers no other one")
        page.actions.answer("two", .deny, nil)
        var poller = pollfd(fd: two, events: Int16(POLLIN), revents: 0)
        let reply = poll(&poller, 1, 3000) > 0 ? ApprovalSocket.readLine(from: two).flatMap { try? JSONDecoder().decode(ApprovalReply.self, from: $0) } : nil
        expect(reply?.id == "two" && reply?.decision == .deny, "the click answers exactly the prompt it was on")
        spin(1) { page.asks.count == 1 }
        expect(page.asks.map(\.id) == ["one"], "an answered prompt leaves the page at once")
        page.setVisible(false)
        let three = prompt("three")
        spin(0.4)
        expect(store.approvals.pending.count == 2 && page.asks.count == 1, "a page that is not seen does not follow")
        page.setVisible(true)
        expect(page.asks.map(\.id) == ["one", "three"], "it reads again when it is seen")
        for fd in [one, two, three].compactMap({ $0 }) { close(fd) }
        return (checks, failures)
    }

    /// The page is left and opened again in the window itself: a log that was read once is not read again.
    static func visits(in folder: String) -> (checks: Int, failures: Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let logs = folder + "/t-visits/subagents", chat = folder + "/t-visits.jsonl", now = Date().timeIntervalSince1970
        try? FileManager.default.createDirectory(atPath: logs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        // A chat with 12 helpers, 6.5 MB in all, as Claude Code writes them.
        let stamp = Date(timeIntervalSince1970: now - 600).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let entry = #"{"type":"assistant","timestamp":"\#(stamp)","message":{"id":"m","content":[{"type":"text","text":"\#(String(repeating: "word ", count: 200))"}]}}"# + "\n"
        for path in [chat] + (1...12).map({ logs + "/agent-h\($0).jsonl" }) { try? String(repeating: entry, count: 450).write(toFile: path, atomically: true, encoding: .utf8) }
        for i in 1...12 { try? #"{"description":"Helper \#(i)","agentType":"builder"}"#.write(toFile: logs + "/agent-h\(i).meta.json", atomically: true, encoding: .utf8) }

        let store = SessionStore(), board = ReleaseBoardStore(fixture: true), state = DashboardState()
        var s = SessionState(id: "t-visits", cwd: "/work/app", now: now - 900)
        s.phase = .working; s.turnStartedAt = now - 900; s.updatedAt = now; s.transcriptPath = chat
        s.agents = (1...12).map { AgentNow(id: "h\($0)", type: "builder", startedAt: now - 800) }
        store.injectForCheck([s])
        let model = ReleaseBoardModel(board: board, sessions: store, builds: nil, reviews: nil, prod: nil, fixture: true)
        for look in [AgentsLook.list, .branches] {
            // For this process only: nothing of it is kept.
            UserDefaults.standard.setVolatileDomain([AgentsLook.key: look.rawValue, BranchesLanes.key: "one"], forName: UserDefaults.argumentDomain)
            state.pane = .linear; state.visible = true
            let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1240, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentViewController = DashboardController.host(DashboardRoot(model: model, board: board, state: state))
            window.orderBack(nil)
            defer { window.orderOut(nil) }
            func spin(_ seconds: Double) { let end = Date().addingTimeInterval(seconds); while Date() < end { window.contentView?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
            spin(0.5)
            /// Every byte the page's readers have read so far.
            func read() -> Int {
                let done = DispatchSemaphore(value: 0), run = AgentsReaders.run(of: s.id), files = AgentsReaders.files
                nonisolated(unsafe) var sum = 0
                Task.detached { sum = await files.bytesRead + run.bytesRead; done.signal() }
                done.wait()
                return sum
            }
            for visit in 1...3 {
                let before = read()
                state.pane = .agents; spin(1.5)
                let first = read() - before
                // The list reads the edits, Branches the steps too.
                expect(visit == 1 ? first > 0 : first == 0, "\(look.rawValue), visit \(visit): read \(first) bytes")
                state.visible = false; spin(0.3); state.visible = true; spin(1)
                expect(read() - before == first, "\(look.rawValue), visit \(visit): left open and covered, it read \(read() - before - first) bytes more")
                state.pane = .linear; spin(0.3)
            }
            window.contentViewController = nil
        }
        return (checks, failures)
    }

    static func rules() -> (checks: Int, failures: Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let now = 1_797_000_000.0

        // Three separate times.
        var s = SessionState(id: "t-1", cwd: "/work/app", now: now - 7000)
        s.phase = .working; s.turnStartedAt = now - 1440; s.current = ToolNow(id: "x", name: "Bash", server: nil, since: now - 20)
        let lane = DayLane(id: "t-1", title: "Visitors", requests: [
            DayRequest(id: "r1", title: "First", start: now - 6000, end: now - 5000, outcome: .failed),
            DayRequest(id: "r2", title: "Second", start: now - 1440, steps: [DayStep(id: "1", phrase: "Reading files", start: now - 1440, end: now - 400, outcome: .finished), DayStep(id: "2", phrase: "Running tests", start: now - 360)]),
        ])
        let t = AgentTimes(s)
        expect(t.step == now - 20 && t.request == now - 1440 && t.chat == now - 7000, "step, request and chat have their own start")
        expect(AgentTimes(s, chatStart: now - 90_000).chat == now - 90_000, "a chat opened again keeps its first day")
        var working = AgentsRow(id: "t-1", name: "Visitors", place: "app", tone: .working, doing: "Running tests", times: t, lastRequest: 540)
        let said = AgentsTimeWords(working, now: now)
        expect(said.step == "under 1 min" && said.request == "24 min" && said.chat == "1 h 56 min", "a running one: this request, not how long the last one took")
        working.times.step = nil
        expect(AgentsTimeWords(working, now: now).step == "\u{2013}" && AgentsTimeWords(working, now: now).request == "24 min", "a step that is not known does not take another time's place")
        var waits = s; waits.phase = .waiting; waits.waitingSince = now - 240
        expect(AgentTimes(waits).step == now - 240, "a waiting agent's step is its wait")
        let prompted = AgentsSnapshot.live([s], title: { _ in "Visitors" }, lanes: [:], tasks: .shared, asking: ["t-1": now - 90], now: now).rows[0]
        expect(prompted.tone == .waiting && prompted.times.step == now - 90 && prompted.times.request == now - 1440, "a chat whose prompt can be answered here waits, whatever its last state says")
        var ended = s; ended.phase = .idle; ended.finishedAt = now - 60; ended.lastTurnSeconds = 540
        var still = ended, held = waits; still.id = "t-2"; held.id = "t-3"
        for asked in [Set<String>(), ["t-1"], ["t-2"]] {
            let page = AgentsSnapshot.live([s, still, held], title: { _ in "Visitors" }, lanes: [:], tasks: .shared, asking: Dictionary(uniqueKeysWithValues: asked.map { ($0, now - 90) }), now: now).rows
            expect(AgentsSnapshot.active([s, still, held], asking: asked, now: now) == page.count { $0.tone == .waiting || $0.tone == .working }, "the sidebar counts the chats that the page shows as waiting or running")
        }
        let e = AgentTimes(ended)
        expect(e.ended == now - 60 && e.request == nil, "a finished one has its end, and no request going on")
        var row = AgentsRow(id: "t-1", name: "Visitors", place: "app", tone: .done, doing: "Finished", times: e, lastRequest: ended.lastTurnSeconds)
        expect(AgentsTimeWords(row, now: now).step == "1 min ago" && AgentsTimeWords(row, now: now).request == "9 min", "its words")
        expect(AgentsTimeWords(row, now: now).spoken(row).contains("the last request took 9 min"), "a finished request is not called this request")
        row.lastRequest = nil
        expect(AgentsTimeWords(row, now: now).request == "\u{2013}" && AgentsTimeWords(row, now: now).spoken(row).contains("not known"), "an unknown time is a dash and is said, never zero")

        // The tone, and the words for what it does.
        expect(AgentsSnapshot.tone(ended, now: now) == .done && AgentsSnapshot.tone(ended, now: now + AgentGroups.readyFor) == .idle, "finished for two hours, then idle")
        expect(AgentsWords.doing(s, lane: lane) == "Running tests", "the step's phrase")
        s.current = nil
        expect(AgentsWords.doing(s, lane: nil) == "Thinking", "no tool, no history: thinking")
        expect(AgentsWords.length(30) == "under 1 min" && AgentsWords.length(240) == "4 min" && AgentsWords.length(25800) == "7 h 10 min" && AgentsWords.length(7200) == "2 h" && AgentsWords.length(9 * 86400) == "9 days", "lengths in words")

        // Helpers and background tasks.
        var a = AgentNow(id: "k1", type: "Explore", startedAt: now - 100); a.description = "Search tests"
        var gone = AgentNow(id: "k2", type: "Explore", startedAt: now - 900); gone.endedAt = now - 400
        s.agents = [gone, a]; s.backgroundTasks = 2
        let task = AgentTask(id: "b", kind: .monitor, title: "Watch the deploy", start: now - 50)
        let kids = AgentsKids.of(s, tasks: [task], now: now)
        expect(kids.map(\.name) == ["Search tests", "Watch the deploy"], "helpers and tasks, and no old ones")
        expect(kids.map(\.isBackground) == [false, true], "which is which")
        expect(AgentsKids.of(s, tasks: nil, now: now).last?.name == "2 background tasks" && AgentsKids.of(s, tasks: [], now: now).map(\.name) == ["Search tests"], "before its log is read its last count is used, then only what the log has")
        let server = AgentTask(id: "c", kind: .shell, title: "Dev server", start: now - 40, agent: "k1"), left = AgentTask(id: "d", kind: .shell, title: "Log reader", start: now - 40, agent: "k2")
        let twin = AgentTask(id: "k1", kind: .agent, title: "Search tests", start: now - 100), over = AgentTask(id: "e", kind: .shell, title: "Old build", start: now - 900, end: .failed, endedAt: now - 400)
        let all = [left, server, twin, task, over]
        var port = CommandsStore.TaskRow(id: "t-1/c", taskId: "c", sessionId: "t-1", owner: "", kind: .shell, start: now - 40); port.ports = [8081]
        let nest = AgentsKids.of(s, tasks: all, rows: ["c": port], now: now)
        expect(nest.map(\.name) == ["Search tests", "Dev server", "Log reader", "Watch the deploy"] && nest.map(\.under) == [nil, "Search tests", nil, nil], "a task stands under the helper that started it, one of an ended helper under the chat, a background helper once")
        expect(nest[1].doing == "Running on port 8081" && nest[2].note?.hasPrefix("Started by a helper that is over") == true, "its port, and who started it")
        let run = AgentsKids.running([s], tasks: ["t-1": all, "t-9": [task]]), blind = AgentsKids.running([s], tasks: [:])
        expect(run.helpers == 1 && run.background == 3 && blind.background == 2, "the header counts what runs, of these chats only")
        row.kids = (0..<5).map { AgentsKid(id: "\($0)", name: "\($0)", isBackground: false, doing: "", tone: $0 == 4 ? .done : .working) }
        expect(row.shownKids(open: false).count == 3 && row.moreKids(open: false) == "2 more" && row.shownKids(open: true).count == 5 && row.moreKids(open: true) == "Show fewer", "three under an agent, the rest on a click")

        // The table.
        for n in [0, 1, 8, 15, 20] {
            let x = AgentsSample.make(n).snapshot
            expect(x.rows.count == n && AgentsFilter.allCases.reduce(0) { $0 + x.count($1) } == n, "\(n) agents: every one is in one count")
        }
        let many = AgentsSample.make(15).snapshot
        expect(AgentsFilter.allCases.map(\.word) == ["waiting", "stopped", "running", "finished", "idle"], "the header says stopped, as the row does")
        expect(many.rows.first?.tone == .waiting && many.rows[1].tone == .failed && many.rows.last?.tone == .idle, "waiting first, then failed; idle last")
        expect(many.rows.first { $0.id == many.first }?.tone == .working, "the side panel begins with a running one")
        expect(many.rows.filter { $0.matches("visitor TESTS") }.map(\.id) == ["a2"], "search takes every word, anywhere in the row")
        let longName = "Redesign the visitor list with a search box and filters"
        for w in stride(from: 90.0, through: 300, by: 30) {
            let fit = AgentsText.fit(longName, w, 13.5, .semibold), words = fit.replacingOccurrences(of: "\u{2026}", with: "")
            expect(DKFit.width(fit, 13.5, .semibold) <= w && longName.hasPrefix(words) && (words == longName || longName.dropFirst(words.count).first == " "), "a name in \(Int(w)) points is whole words")
        }
        expect(AgentsWords.file("VisitorSearch.tsx", width: 400) == "VisitorSearch.tsx" && AgentsWords.file("visitor-search-with-many-words.tsx", width: 130).hasSuffix(".tsx"), "a file keeps its ending")

        // The side panel.
        row.tone = .working; row.times = t
        let d = AgentsDetail.make(row, lane: lane, isLoaded: true)
        expect(d.request?.title == "Second" && d.steps.map(\.text) == ["Reading files", "Running tests"] && d.steps.last?.end == nil, "this request's steps")
        expect(d.earlier.map(\.title) == ["First"] && d.earlier[0].tone == .failed && d.count == 2, "the earlier ones, with how they ended")
        expect(AgentsDetail.make(row, lane: nil, isLoaded: false).history == .reading && AgentsDetail.make(row, lane: nil, isLoaded: true).history == .none, "being read is not the same as none")
        row.tone = .done; row.times = e
        expect(AgentsDetail.make(row, lane: lane, isLoaded: true).steps.allSatisfy { $0.end != nil }, "nothing goes on in a finished chat")
        var asked = lane; asked.requests[1].waits = [DayWait(start: now - 100)]
        row.tone = .waiting
        expect(AgentsDetail.make(row, lane: asked, isLoaded: true).steps.filter { $0.end == nil }.map(\.tone) == [.waiting], "while it waits, only the wait goes on")

        // The card: what is asked, never a wider yes.
        func ask(_ k: String) -> AgentsAsk { AgentsSample.asks(k, now: now)[0] }
        expect(ask("bash").title == "Update the stage data?" && ask("bash").detail == "npm run migrate -- --env stage" && ask("bash").allowsSession, "a command: its words, itself letter by letter")
        var ruled = ask("bash"); ruled.pending?.request.askRule = "Bash(npm run *)"
        expect(!ruled.allowsSession, "an ask rule of yours leaves no session button")
        ruled = ask("bash"); ruled.pending?.request.sessionRules = []
        expect(!ruled.allowsSession, "no suggestion, no session button")
        expect(ask("question").isOneClick && ask("question").detail == nil && ask("plan").isPlan && ask("window").pending == nil, "a question, a plan, and a chat to open")
        let q = ApprovalRequest.Question(text: "Which?", header: nil, options: ["A", "B", "C"], multiSelect: true)
        expect(PromptForm.toggled("A", in: ["C"], of: q) == ["A", "C"] && PromptForm.toggled("A", in: ["A"], of: q).isEmpty, "several picks, in the question's order")
        expect(PromptForm.toggled("B", in: ["A"], of: .init(text: "Which?", header: nil, options: ["A", "B"])) == ["B"], "one pick replaces the other")
        let whole = AgentsCommand.fit("ls -la", width: 400), cut = AgentsCommand.fit("git push origin main && rm -rf build && npm run deploy", width: 200)
        expect(whole.whole && !cut.whole && cut.text.hasSuffix("\u{2026}") && "git push origin main && rm -rf build && npm run deploy".hasPrefix(cut.text.dropLast()), "a command that does not fit says so")
        expect(!AgentsCommand.fit("ls\nrm -rf build", width: 40).whole, "a second line is never hidden")
        expect(AgentsChanges.isPrivate("/a/.env.local") && AgentsChanges.isPrivate("/a/AuthKey_1.p8") && !AgentsChanges.isPrivate("/a/environment.ts"), "a file for secrets is not shown")
        runs(expect)
        for kind in ["bash", "long", "edit", "question", "form", "plan", "three", "none"] {
            let over = DashShrink.over(AgentsContent(page: AgentsPageModel(AgentsSample.make(8, ask: kind)), query: ""), [1512, 1232, 1183, 1112, 1032, 904])
            expect(over.allSatisfy { $0 < 1 }, "\(kind): the page is wider than its window by \(over.map { Int($0) }) at 1512, 1232, 1183, 1112, 1032 and 904")
        }
        return (checks, failures)
    }

    /// Changed files, from a transcript written for this.
    /// Automatic runs: in no count, closed at first, and never out of reach.
    private static func runs(_ expect: (Bool, String) -> Void) {
        // The list: two under the first chat, 28 in the last row.
        let s = AgentsSample.make(4, runs: 30).snapshot, key = AgentsLine.key("a1")
        func lines(_ opened: Set<String> = [], filter: AgentsFilter? = nil, query: String = "") -> [AgentsLine] { AgentsLine.list(s, filter: filter, query: query, opened: opened) }
        func n(_ lines: [AgentsLine]) -> Int { lines.count { if case .run = $0 { true } else { false } } }
        expect(s.rows.count == 4 && AgentsFilter.allCases.reduce(0) { $0 + s.count($1) } == 4, "the counts are of your own chats")
        expect(lines().map(\.id) == ["a1", key, "a2", "a3", "a6", "runs"], "closed: one line under the chat that started some, one at the end")
        expect(n(lines(["runs"])) == 28 && n(lines([key])) == 2 && lines([key])[2].id == "run0", "a click opens one of them")
        expect(n(lines(["runs"], filter: .running)) == 0 && !lines(filter: .running).contains(.others), "a count that was clicked shows your chats only")
        expect(lines(query: "refund").map(\.id) == ["a1", key, "run0", "runs"] + s.automatic.filter { $0.matches("refund") }.map(\.id), "a search opens what it finds")
        expect(Set(lines(["runs", key]).map(\.id)).count == lines(["runs", key]).count, "no line twice")
        expect(AgentsRunsMark(s.automatic).words.map(\.text) == ["1 running", "1 failed", "1 looks stuck"] && AgentsRunsMark(s.automatic).words.map(\.isBad) == [false, true, true], "the closed row marks one that failed and one that hangs")
        expect(AgentsRunsMark([]).words.isEmpty, "nothing to say, nothing said")
        expect(s.row("run9")?.isRun == true && s.row("run1")?.isRun == true && s.first == "a2", "a run can be picked; the panel begins with a chat of yours")
        expect(AgentsLine.more(Array(lines().suffix(1)), runs: 28) == "28 automatic runs below" && AgentsLine.more(Array(lines(["runs"]).suffix(3)), runs: 28) == "3 more runs below" && AgentsLine.more(Array(lines().suffix(2)), runs: 28) == "1 more below, finished", "what is below the edge: chats first")
        let only = AgentsSample.make(0, runs: 30).snapshot
        expect(!only.isEmpty && AgentsLine.list(only, filter: nil, query: "", opened: []) == [.others] && AgentsSample.make(0).snapshot.isEmpty, "with runs only the page is not empty")

        // From the chats: who counts, who stands where.
        let now = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 + 50_000
        func chat(_ id: String, _ phase: Phase, _ starter: Starter? = nil, parent: String? = nil) -> SessionState {
            var c = SessionState(id: id, cwd: "/work/app", now: now - 900)
            c.phase = phase; c.turnStartedAt = now - 600; c.updatedAt = now - 5; c.startedBy = starter?.rawValue; c.parentId = parent
            return c
        }
        func day(_ id: String, _ title: String, _ outcome: DayOutcome, ago: Double, parent: String? = nil) -> DayLane {
            var l = DayLane(id: id, title: title, requests: [DayRequest(id: id, title: title, start: now - ago - 60, end: now - ago, outcome: outcome)])
            l.isAutomatic = true; l.parent = parent
            return l
        }
        let mine = chat("m", .working), child = chat("r1", .working, .chat, parent: "m"), script = chat("r2", .working, .script)
        let over = [day("d1", "Done one", .finished, ago: 300, parent: "m"), day("d2", "Broken one", .failed, ago: 200), day("d3", "Killed one", .stopped, ago: 100), day("d4", "Of a closed chat", .finished, ago: 400, parent: "z"), day("old", "Yesterday", .finished, ago: 60_000)]
        var closed = day("z", "Closed chat", .finished, ago: 500); closed.isAutomatic = false
        let lanes = Dictionary(uniqueKeysWithValues: (over + [closed]).map { ($0.id, $0) })
        func live(_ shown: [SessionState], _ folded: [SessionState], asking: [String: Double] = [:], hanging: [String: Double] = [:]) -> AgentsSnapshot {
            AgentsSnapshot.live(shown, folded: folded, title: { ["m": "My chat", "r1": "Child", "r2": "Script"][$0.id] ?? $0.project }, lanes: lanes, tasks: .shared, asking: asking, hanging: hanging, now: now)
        }
        let all = live([mine], [child, script])
        expect(all.rows.map(\.id) == ["m"] && all.count(.running) == 1 && AgentsSnapshot.active([mine], asking: [], now: now) == 1, "one agent at work, whatever programs started")
        expect(all.rows[0].runs.map(\.id) == ["r1", "d1"], "its runs under it, what goes on first: \(all.rows[0].runs.map(\.id))")
        expect(all.automatic.map(\.id) == ["r2", "d3", "d2", "d4"] && all.ofEnded == 1, "the others at the end, not yesterday's: \(all.automatic.map(\.id))")
        expect(all.automatic.first { $0.id == "d3" }.map { $0.tone == .idle && $0.doing == "Ended before it was done" } == true, "one whose process went away is not called finished")
        expect(all.automatic.first { $0.id == "d2" }?.tone == .failed && AgentsRunsMark(all.automatic).failed == 1, "one that failed is marked")
        expect(all.rows[0].runs.allSatisfy { $0.isRun && !$0.canOpen } && all.rows[0].runs[0].place.hasSuffix("started by My chat") && all.automatic[0].place.hasSuffix("started by a program") && all.automatic[3].place.hasSuffix("started by Closed chat"), "each says who started it")
        let asks = live([mine, child], [script], asking: ["r1": now - 30])
        expect(asks.rows.map(\.id) == ["r1", "m"] && asks.rows[0].tone == .waiting && !asks.rows[0].isRun && asks.rows[1].runs.map(\.id) == ["d1"], "one that asks stands first among your chats, and is counted once")
        let stuck = live([mine], [child, script], hanging: ["r2": now - 840]).automatic[0]
        expect(stuck.isHanging && stuck.doing.hasPrefix("Looks stuck, quiet for 14 min"), "one that hangs says since when: \(stuck.doing)")

        // The wish of Today's quiet entry is taken once.
        AgentsAim.showRuns()
        expect(AgentsAim.shared.takeRuns() && !AgentsAim.shared.takeRuns(), "Today's entry opens the runs once")
        for (count, open) in [(4, false), (4, true), (0, false), (0, true)] {
            let over = DashShrink.over(AgentsContent(page: AgentsPageModel(AgentsSample.make(count, runs: 30)), query: "", opened: open ? ["runs", key] : []), [1512, 1232, 1032, 904])
            expect(over.allSatisfy { $0 < 1 }, "with runs the page is wider than its window by \(over.map { Int($0) })")
        }
    }

    nonisolated static func files() async -> (Int, Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agents-page-check-\(ProcessInfo.processInfo.processIdentifier)"), log = dir.appendingPathComponent("chat.jsonl")
        defer { try? FileManager.default.removeItem(at: dir) }
        let helpers = dir.appendingPathComponent("chat/subagents")
        try? FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        func line(_ path: String, _ time: String, _ rest: String) -> String { #"{"type":"user","timestamp":"\#(time)","toolUseResult":{"filePath":"\#(path)",\#(rest)}}"# + "\n" }
        let edit = #""structuredPatch":[{"oldStart":1,"lines":[" a","-b","+c"]}]"#
        let first = line("/w/New.swift", "2026-12-23T10:00:00.000Z", #""type":"create","content":"x\ny","structuredPatch":[]"#) + #"{"type":"user","message":"no edit"}"# + "\n" + line("/private/tmp/x.txt", "2026-12-23T10:01:00.000Z", edit) + line("/w/Old.swift", "2026-12-23T10:02:00.000Z", edit)
        try? first.write(to: log, atomically: true, encoding: .utf8)
        let reader = AgentsFiles()
        guard case .known(let one) = await reader.files(of: log.path) else { return (1, 1) }
        expect(one.map(\.name) == ["Old.swift", "New.swift"] && one.map(\.isNew) == [false, true], "edited files, newest first, without scratch files")
        let part = String(line("/w/New.swift", "2026-12-23T10:05:00.000Z", edit))
        if let h = try? FileHandle(forWritingTo: log) { _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(part.dropLast(10).utf8)); try? h.close() }
        guard case .known(let half) = await reader.files(of: log.path) else { return (checks + 1, failures + 1) }
        expect(half == one, "half a line is not read")
        if let h = try? FileHandle(forWritingTo: log) { _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(part.suffix(10).utf8)); try? h.close() }
        try? line("/w/Helper.swift", "2026-12-23T10:06:00.000Z", edit).write(to: helpers.appendingPathComponent("agent-1.jsonl"), atomically: true, encoding: .utf8)
        guard case .known(let all) = await reader.files(of: log.path) else { return (checks + 1, failures + 1) }
        expect(all.map(\.name) == ["Helper.swift", "New.swift", "Old.swift"] && all[1].edits == 2, "what was added since is read, and the helpers' files too")
        let lines = await reader.lines(of: "/w/New.swift", transcript: log.path)
        expect(lines.map(\.text) == ["x", "y", "", "a", "b", "c"] && lines.map(\.kind) == [.added, .added, .gap, .same, .removed, .added], "each edit's own lines")
        let none = await reader.files(of: dir.appendingPathComponent("none.jsonl").path)
        expect(none == .failed, "a record that cannot be read is a failure, not an empty list")
        return (checks, failures)
    }
}
