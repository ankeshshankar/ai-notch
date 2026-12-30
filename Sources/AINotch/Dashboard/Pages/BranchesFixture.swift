import DashCore
import NotchCore
import SwiftUI

// Invented data for pictures and checks of the Agents page's Branches view; nothing here is read from the Mac, unless asked.
// `AINotch --dashboard-render branches <out.png> [--light] [--size WxH] [--count 0|1|17|40] [--at <minutes from the start>] [--selected <id>]
//  [--filter you|stuck|working|done] [--all] [--near] [--long] [--no-cost | --part-cost] [--no-prompt] [--none]
//  [--play <seconds>] [--marks] [--chats 2...6 [--open <chat id>]] [--real <chat id>]`
// The check of the view is in BranchesCheck.swift.

enum BranchesSample {
    /// 4:00 PM today: every minute below is counted from it.
    static let zero = Calendar.current.date(bySettingHour: 16, minute: 0, second: 0, of: Date())!.timeIntervalSince1970
    static let chat = "s-booking"

    /// Which of its costs are known.
    enum Cost { case all, part, none }

    /// The same numbers every time.
    private struct Dice { var seed: UInt64; mutating func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) } }

    /// Makes a chat's agents one after the other.
    private struct Maker {
        let now: Double
        var long = false, known = Cost.all
        var dice = Dice(seed: 7), all: [BranchAgent] = []
        mutating func steps(_ from: Double, _ to: Double, _ rate: Double, _ files: [String] = ["bookings.ts", "rules.ts", "slots.test.ts"], _ weight: (Double, Double, Double) = (4, 4, 2)) -> [AgentStep] {
            var out: [AgentStep] = [], t = from
            while t < min(to, now) {
                let q = dice.next() * 10, file = files[Int(dice.next() * Double(files.count)) % files.count], at = zero + t * 60
                let tool = q < weight.0 ? ("Read", ["file_path": file]) : q < weight.0 + weight.1 ? ("Edit", ["file_path": file]) : ("Bash", ["command": ["npm test", "npx tsc --noEmit", "git status"][Int(dice.next() * 3) % 3]])
                let words = AgentStepWords.of(tool: tool.0, input: tool.1)
                out.append(AgentStep(id: "\(all.count)-\(out.count)", at: at, end: at + 6, sort: words.sort, doing: words.doing, did: words.did))
                t += (0.5 + dice.next()) / rate
            }
            return out
        }
        mutating func add(_ id: String, _ name: String, _ parent: String?, _ from: Double, _ to: Double?, _ result: String?, _ task: String, _ model: String, _ cost: Double, _ steps: [AgentStep], _ asks: [BranchAgent.Ask] = []) {
            // It takes no step while it waits.
            let steps = steps.filter { s in !asks.contains { $0.from < s.at && s.at < $0.to ?? .infinity } }
            let to = to.flatMap { $0 <= now ? $0 : nil }, isNew = id == "price" && known == .part
            all.append(BranchAgent(id: id, parent: parent, name: long ? name + " with a much longer name than there is room for on this line" : name, task: task, model: isNew ? "A new model" : model, from: zero + from * 60, to: to.map { zero + $0 * 60 }, result: result, resultMore: result, steps: steps, last: steps.last?.at))
            all[all.count - 1].asks = asks.filter { $0.from <= zero + now * 60 }
            // As much with every step.
            if known != .none, !(known == .part && id == "a11y") { all[all.count - 1].spends = steps.map { AgentSpend(at: $0.at, cost: isNew ? nil : cost / Double(steps.count)) } }
        }
        func asked(_ text: String, _ from: Double, _ to: Double? = nil, _ answer: BranchAgent.Ask.Answer = .unknown) -> BranchAgent.Ask { .init(text: text, from: zero + from * 60, to: to.map { zero + $0 * 60 }, answer: answer) }
    }
    private static let o = "Opus 5.6", n = "Sonnet 5.6", h = "Haiku 5.5", screen = ["BookingScreen.tsx", "TimeSlots.tsx", "slotColors.ts"], plan = ["plan.md", "booking.md"]
    private static let read = (9.0, 0.0, 1.0), check = (5.0, 0.0, 5.0)

    static func run(_ count: Int, now: Double = 15, long: Bool = false, cost known: Cost = .all) -> BranchRun {
        var m = Maker(now: now, long: long, known: known)
        let pay = ["PaymentSheet.tsx", "usePayment.ts"]
        let read = Self.read, check = Self.check
        m.add(BranchRun.chat, "Main chat", nil, -48, nil, nil, "Build the new booking flow and test it.", o, 9.8,
            m.steps(-48, -44, 2, plan) + m.steps(-38, -34, 1.6, plan) + m.steps(-30, -28, 2, plan) + m.steps(-12, -10, 2, plan) + m.steps(-8, -6, 2, plan) + m.steps(0.4, 2.6, 2.5, plan) + m.steps(8, 9, 3, plan),
            count > 1 ? [m.asked("Which payment page comes first?", -26, -20.5, .pick("Card payment"))] : [])
        guard count > 0 else { return BranchRun(m.all, start: zero - 48 * 60) }
        m.add("screen", "Screen builder", BranchRun.chat, -30, nil, nil, "Build the booking screen from the approved design.", o, 2.4, m.steps(-29, 34, 1.5, screen), [m.asked("May I delete the old booking screen?", -15.2, -13.4, .no("No, keep it"))])
        guard count > 1 else { return BranchRun(m.all, start: zero - 48 * 60) }
        m.add("design", "Design reader", BranchRun.chat, -46, -38, "3 notes", "Read the booking designs and note what is new.", h, 0.05, m.steps(-45, -38.5, 1.5, plan, read))
        m.add("docs", "Docs reader", BranchRun.chat, -45, -40, "2 links", "Find how the calendar package handles time zones.", h, 0.03, m.steps(-44, -40.5, 1.4, plan, read))
        m.add("rules", "Booking rules", BranchRun.chat, -37, -12, "2 commits, 41 tests pass", "Write the rules for who can book which slot.", o, 1.65, m.steps(-36, -12.5, 1.3))
        m.add("rrev", "Rules reviewer", "rules", -21, -14, "1 fix asked", "Check the booking rules against the spec.", o, 0.4, m.steps(-20, -14.5, 1.4, plan, check))
        m.add("api", "API builder", BranchRun.chat, -34, -8, "3 commits", "Add the booking endpoints.", o, 1.9, m.steps(-33, -8.5, 1.3))
        m.add("apit", "API tester", "api", -22, -11, "18 checks pass", "Call every new endpoint and check the answers.", n, 0.22, m.steps(-21, -11.5, 1.4, plan, check))
        m.add("icon", "Icon maker", "screen", -25, -18, "4 icons", "Export the slot icons.", h, 0.04, m.steps(-24, -18.5, 1.4))
        m.add("test", "Test writer", "screen", -10, 4, "5 tests, all pass", "Write tests for the time slot list.", n, 0.32, m.steps(-9, 3.8, 1.7))
        m.add("phone", "Phone checker", "screen", -6, nil, nil, "Open the screen on a phone and take pictures.", h, 0.06, m.steps(-5, 1.6, 1.6, screen, check))
        if now > 2 { m.all[m.all.count - 1].steps.append(AgentStep(id: "sim", at: zero + 120, sort: .run, doing: "Starting the app", did: "Started the app")); m.all[m.all.count - 1].last = zero + 120; m.all[m.all.count - 1].steps[m.all[m.all.count - 1].steps.count - 1].end = zero + 120 }
        m.add("a11y", "Text size checker", "screen", 14, nil, nil, "Check the screen with large text.", h, 0.03, m.steps(14.6, 34, 1.6, screen, check))
        m.add("pay", "Payment builder", BranchRun.chat, -28, nil, nil, "Take payment when a slot is booked.", o, 2.1, m.steps(-27, 21.6, 1.4, pay), [m.asked("May I change the prices?", -12, -6.4, .yes("Yes, change them"))])
        m.add("rec", "Receipt maker", "pay", -17, -13, "1 commit", "Make the receipt that is sent after payment.", n, 0.28, m.steps(-16, -13.5, 1.4, pay))
        m.add("price", "Price checker", "pay", -3, nil, nil, "Compare every price with the price list.", n, 0.35, m.steps(-2, 15.7, 1.5, pay), [m.asked("May I read the price list?", 9.1, 9.5, .yes("Yes"))])
        m.add("sheet", "Sheet reader", "price", 1, 6, "120 prices read", "Read the price list.", h, 0.02, m.steps(1.6, 5.7, 1.8, plan, read))
        m.add("stage", "Stage data", BranchRun.chat, 2.7, nil, nil, "Add test bookings so the screen has something to show.", n, 0.18, m.steps(3.3, 6.8, 1.8), [m.asked("May I add 20 test bookings?", 7)])
        m.add("review", "Code reviewer", BranchRun.chat, 9, nil, nil, "Review the booking rules and the endpoints.", o, 0.6, m.steps(9.6, 34, 1.5, plan, check))
        // More of them: half at work, half over, a third of them helpers of others.
        for i in 17..<max(17, count) {
            let from = -40 + Double(i - 17) * 2, parent = i % 3 == 0 ? "x\(i - 1)" : BranchRun.chat
            m.add("x\(i)", "Checker \(i - 16)", i == 17 ? BranchRun.chat : parent, from, i % 2 == 0 ? min(14, from + 14) : nil, i % 4 == 0 ? nil : "\(i) files checked", "Check part \(i - 16).", h, 0.05, m.steps(from + 0.5, i % 2 == 0 ? min(13.7, from + 13.7) : from + 30, 0.8))
        }
        return BranchRun(m.all.filter { $0.id == BranchRun.chat || $0.from <= zero + now * 60 }, start: zero - 48 * 60)
    }

    /// The chats that stand together: this one first, then smaller ones, each in a state of its own.
    static let names: [(id: String, name: String)] = [(chat, "New booking flow"), ("s-two", "Visitor list redesign"), ("s-search", "Faster search"), ("s-notes", "Release notes"), ("s-clean", "Settings clean-up"), ("s-old", "Old reports")]
    static func other(_ id: String, now: Double = 15, long: Bool = false) -> BranchRun {
        var m = Maker(now: now, long: long)
        let main = BranchRun.chat, begins: Double
        switch id {
        case "s-two":
            begins = -33
            m.add(main, "Main chat", nil, -33, nil, nil, "Make the visitor list easier to read.", o, 3.1, m.steps(-33, -29, 2, plan) + m.steps(-21, -19, 2, plan) + m.steps(-8, -6, 2, plan) + m.steps(5, 7, 2, plan))
            m.add("read", "Contacts reader", main, -31, -22, "2 notes", "Read how contacts are stored.", h, 0.06, m.steps(-30, -22.4, 1.3, plan, read))
            m.add("list", "List builder", main, -28, nil, nil, "Build the new visitor list.", o, 1.72, m.steps(-27, 34, 1.3, screen))
            m.add("row", "Row tester", "list", -18, -9, "12 checks pass", "Test every kind of row.", n, 0.21, m.steps(-17, -9.4, 1.4, plan, check))
            m.add("pic", "Picture checker", main, -10, nil, nil, "Compare the list with the design.", h, 0.09, m.steps(-9, -0.8, 1.4, plan, check))
        case "s-search":
            begins = -20
            m.add(main, "Main chat", nil, -20, nil, nil, "Search feels slow. Find out why and fix it.", o, 1.95, m.steps(-20, -16, 2, plan) + m.steps(-11, -9, 2, plan) + m.steps(1, 3, 2, plan))
            m.add("q", "Query reader", main, -18, -12, "slowest query found", "Find the slowest query.", h, 0.05, m.steps(-17, -12.4, 1.5, plan, read))
            m.add("ix", "Index builder", main, -16, nil, nil, "Add the missing index.", o, 1.02, m.steps(-15, 34, 1.4))
            m.add("sp", "Speed tester", "ix", -4, nil, nil, "Measure every search.", n, 0.14, m.steps(-3, 34, 1.3, plan, check))
            m.add("ca", "Cache builder", main, 3, nil, nil, "Keep the last ten searches.", n, 0.2, m.steps(3.8, 34, 1.4))
        case "s-notes":
            begins = -6
            m.add(main, "Main chat", nil, -6, nil, nil, "Write the release notes for this week.", n, 0.42, m.steps(-6, 34, 1.4, plan))
        case "s-clean":
            begins = -24
            m.add(main, "Main chat", nil, -24, nil, nil, "Remove the settings nobody uses.", o, 1.36, m.steps(-24, -21, 2, plan) + m.steps(-10, -7, 2, plan) + m.steps(9, 12, 2, plan), [m.asked("Which of these 6 settings should stay?", 12)])
            m.add("sr", "Settings reader", main, -21, -10, "31 settings listed", "List every setting.", h, 0.08, m.steps(-20, -10.4, 1.3, plan, read))
            m.add("dead", "Unused code finder", main, -5, nil, nil, "Find code that no setting turns on.", n, 0.27, m.steps(-4, 34, 1.3, plan, read))
        default:
            begins = 4
            m.add(main, "Main chat", nil, 4, nil, nil, "Move the old reports to the archive.", n, 0.18, m.steps(4, 7, 2, plan) + m.steps(9, 10, 2, plan))
            m.add("rf", "Report finder", main, 7, nil, nil, "Find reports older than a year.", h, 0.04, m.steps(7.6, 34, 1.4, plan, read))
        }
        return BranchRun(m.all.filter { $0.id == main || $0.from <= zero + now * 60 }, start: zero + begins * 60)
    }

    /// Every form a question's mark has, a line for each: `--marks`.
    static func marks() -> BranchRun {
        let all: [(String, Double, Double?, BranchAgent.Ask.Answer)] = [("Waiting now", 7, nil, .unknown), ("You said yes", 1, 6, .yes("Yes, change them")), ("You said no", 0, 5, .no("No, keep it")),
            ("You picked an answer", 2, 7, .pick("Card payment")), ("In under a minute", 5, 5.4, .yes("Yes")), ("Not known", 1, 6, .unknown), ("Closed", 3, 8, .closed)]
        func steps(_ id: String, _ from: Double, _ to: Double) -> [AgentStep] {
            stride(from: from, to: to, by: 0.8).enumerated().map { i, t in let sort: [AgentStepSort] = [.read, .edit, .read, .run]; return AgentStep(id: "\(id)-\(i)-\(from)", at: zero + t * 60, end: zero + t * 60 + 6, sort: sort[i % 4], doing: "Reading a file", did: "Read a file") }
        }
        var chat = BranchAgent(id: BranchRun.chat, parent: nil, name: "Main chat", from: zero - 600, steps: steps("c", -10, -7))
        chat.task = "Show every mark."
        return BranchRun([chat] + all.enumerated().map { i, m in
            var a = BranchAgent(id: "m\(i)", parent: BranchRun.chat, name: m.0, from: zero - 480 + Double(i) * 20, steps: steps("m\(i)", -6, m.1) + (m.2.map { steps("n\(i)", $0 + 0.5, 15) } ?? []))
            a.asks = [.init(text: "May I change the prices?", from: zero + m.1 * 60, to: m.2.map { zero + $0 * 60 }, answer: m.3)]
            return a
        }, start: zero - 600)
    }

    /// The view on one chat with the others beside it, or all of them together.
    @MainActor static func lanes(_ count: Int, chats: Int = 4, isMany: Bool = false, long: Bool = false) -> BranchesLanes {
        let now = zero + 900, all = names.prefix(max(1, chats)).map { c in BranchesModel(sample: c.id == chat ? run(count, long: long) : other(c.id, long: long), chat: c.id, now: now) }
        return BranchesLanes(sample: all[0], chats: all, isMany: isMany)
    }

    /// `--release-board-preview --pane agents --branches <count>`: the whole page on one made-up run, to click through.
    static let clicks: Int? = { let a = CommandLine.arguments; return a.firstIndex(of: "--branches").flatMap { $0 + 1 < a.count ? Int(a[$0 + 1]) : nil } }()
    /// Its buttons do nothing: each only says on stderr that it was asked to.
    @MainActor static func toClick(_ count: Int) -> AgentsPageModel {
        func say(_ s: String) { FileHandle.standardError.write(Data("action \(s)\n".utf8)) }
        return AgentsPageModel(page(run(count), now: zero + 15 * 60), actions: AgentsActions(
            answer: { id, _, _ in say("answer \(id)") }, submit: { id, _ in say("submit \(id)") }, open: { say("open \($0)") }, stop: { say("stop \($0)") }, pause: { say("pause \($0)") }, note: { say("note \($0)") }))
    }

    static func times(_ started: Double) -> AgentTimes { AgentTimes(SessionState(id: "", cwd: "", now: started)) }

    /// The page's own data around it: this chat, the others, and what "Stage data" and "Settings clean-up" ask.
    static func page(_ run: BranchRun, now: Double, withPrompt: Bool = true, chats: Int = 4) -> AgentsSample {
        var s = AgentsSample(now: now)
        s.snapshot.source = .fresh
        s.snapshot.rows = names.prefix(max(1, chats)).map { c in
            var row = AgentsRow(id: c.id, name: c.name, place: "mobile", tone: .working, doing: "Working", times: times(now - 3780)); row.canOpen = true
            return row
        }
        s.picked = chat
        if withPrompt, let ask = run.agents["stage"]?.asks.last {
            let q = ApprovalRequest.Question(text: ask.text, header: nil, options: ["Yes, add them", "No"], multiSelect: false)
            var request = ApprovalRequest(id: "q1", session: chat, agent: "stage", agentType: nil, tool: "AskUserQuestion", server: nil, detail: "", sessionRules: [], since: ask.from)
            request.questions = [q]
            s.asks = [AgentsAsk(id: "q1", session: chat, chat: "New booking flow", since: ask.from, pending: .init(request: request, shownAt: ask.from), fromHelper: true)]
        }
        if withPrompt, chats > 4, let ask = other("s-clean").agents[BranchRun.chat]?.asks.last {
            var request = ApprovalRequest(id: "q2", session: "s-clean", agent: nil, agentType: nil, tool: "AskUserQuestion", server: nil, detail: "", sessionRules: [], since: ask.from)
            request.questions = [ApprovalRequest.Question(text: ask.text, header: nil, options: ["Language", "Theme", "Text size"], multiSelect: true)]
            s.asks.append(AgentsAsk(id: "q2", session: "s-clean", chat: "Settings clean-up", since: ask.from, pending: .init(request: request, shownAt: ask.from), fromHelper: false))
        }
        return s
    }
}

struct BranchesPicture: View {
    @StateObject var page: AgentsPageModel
    @StateObject var lanes: BranchesLanes
    var body: some View {
        DashPicture(pane: .agents, look: .branches) {
            AgentsContent(page: page, branches: lanes, look: .branches)
        }
    }
}

@MainActor
enum BranchesPicturePage {
    static func register() {
        DashRender.pages["branches"] = { a in
            BranchTip.pointed = DashRender.option("--tip", a)
            if let chats = DashRender.option("--chats", a).flatMap(Int.init) { return AnyView(many(chats, a)) }
            let model: BranchesModel, page: AgentsSample
            if let id = DashRender.option("--real", a) {
                guard let real = real(id) else { print("no such chat, or its state is not known"); exit(2) }
                (model, page) = real
            } else {
                let run = a.contains("--marks") ? BranchesSample.marks() : BranchesSample.run(DashRender.option("--count", a).flatMap(Int.init) ?? 17, long: a.contains("--long"), cost: a.contains("--no-cost") ? .none : a.contains("--part-cost") ? .part : .all), now = BranchesSample.zero + 900
                model = a.contains("--none") ? BranchesModel(sample: nil, chat: nil, now: now) : BranchesModel(sample: run, chat: BranchesSample.chat, now: now)
                page = a.contains("--none") ? AgentsSample(now: now) : BranchesSample.page(run, now: now, withPrompt: !a.contains("--no-prompt"))
            }
            model.all = a.contains("--all"); model.near = a.contains("--near")
            model.selected = DashRender.option("--selected", a); model.filter = DashRender.option("--filter", a).flatMap(BranchState.Kind.init(rawValue:))
            if let m = DashRender.option("--at", a).flatMap(Double.init), let start = model.run?.start { model.seek(start + m * 60) }
            // The replay as it goes on from there, stopped after so many seconds.
            if let s = DashRender.option("--play", a).flatMap(Double.init) { model.play(byHand: true); model.advance(s) }
            return AnyView(BranchesPicture(page: AgentsPageModel(page), lanes: BranchesLanes(sample: model)))
        }
        // Several chats together, or one of them opened from there.
        func many(_ chats: Int, _ a: [String]) -> BranchesPicture {
            let lanes = BranchesSample.lanes(17, chats: chats, isMany: true, long: a.contains("--long")), now = BranchesSample.zero + 900
            lanes.near = a.contains("--near"); lanes.filter = DashRender.option("--filter", a).flatMap(BranchState.Kind.init(rawValue:))
            if let m = DashRender.option("--at", a).flatMap(Double.init) { lanes.seek(lanes.shown.start + m * 60) }
            if let s = DashRender.option("--play", a).flatMap(Double.init) { lanes.play(byHand: true); lanes.advance(s) }
            if let id = DashRender.option("--open", a) { lanes.open(id, agent: DashRender.option("--selected", a)) }
            return BranchesPicture(page: AgentsPageModel(BranchesSample.page(BranchesSample.run(17), now: now, withPrompt: !a.contains("--no-prompt"), chats: chats)), lanes: lanes)
        }
        DashRender.pages["branches-answer"] = { _ in
            let run = BranchesSample.run(17), now = BranchesSample.zero + 900
            return AnyView(BranchAnswer(ask: BranchesSample.page(run, now: now).asks.first, now: now, actions: AgentsActions()).padding(20))
        }
    }

    /// One real chat, read once from its state and logs. For looking at it on this Mac.
    private static func real(_ id: String) -> (BranchesModel, AgentsSample)? {
        guard let data = try? Data(contentsOf: NotchPaths.sessions.appendingPathComponent(id + ".json")), let state = try? JSONDecoder.notch.decode(SessionState.self, from: data) else { return nil }
        let now = Date().timeIntervalSince1970, done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var run: BranchRun?
        let source = BranchesModel.source(state, pending: [], tasks: [])
        Task.detached {
            let reader = BranchReader(), began = CACurrentMediaTime()
            run = await reader.run(source, changed: nil, now: now)
            let first = CACurrentMediaTime(), bytes = await reader.bytesRead
            _ = await reader.run(source, changed: nil, now: now)
            print("read \(bytes >> 20) MB in \(Int((first - began) * 1000)) ms, again in \(Int((CACurrentMediaTime() - first) * 1000)) ms")
            done.signal()
        }
        done.wait()
        guard let run else { return nil }
        var page = AgentsSample(now: now)
        page.snapshot.source = .fresh
        page.snapshot.rows = [AgentsRow(id: id, name: state.sessionTitle ?? state.project, place: state.project, tone: .working, doing: "", times: BranchesSample.times(state.startedAt))]
        let asks = run.agents.values.flatMap(\.asks)
        print("\(run.agents.count - 1) agents, \(run.agents.values.reduce(0) { $0 + $1.steps.count }) steps, \(BranchRun.length(now - run.start)), \(asks.count) questions, \(asks.filter { $0.answer != .unknown }.count) with a known answer")
        return (BranchesModel(sample: run, chat: id, now: now), page)
    }
}
