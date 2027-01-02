import DashCore
import Foundation
import NotchCore

/// The sample day of the pictures: eight agents at 3:40 on a Wednesday afternoon. Previews and checks only.
struct TodayFixture: DayHistoryReading {
    var all: [DayLane]
    func lanes(from: Double, to: Double) -> [DayLane] {
        all.compactMap { l in
            var l = l
            l.requests = l.requests.filter { ($0.end ?? to) > from && $0.start < to }
            return l.requests.isEmpty ? nil : l
        }
    }

    /// What each chat changed, the last one first.
    static let files: [String: [AgentsFiles.File]] = {
        func f(_ path: String, _ added: Int, _ removed: Int) -> AgentsFiles.File { AgentsFiles.File(path: path, isNew: removed == 0, edits: 3, last: 0, added: added, removed: removed) }
        return ["s1": [f("src/payments/charge.ts", 34, 12), f("src/payments/charge.test.ts", 58, 3), f("db/0142_booking_status.sql", 18, 0)],
                "s2": [f("src/visitors/VisitorList.tsx", 96, 41), f("src/visitors/SearchBox.tsx", 72, 0), f("src/visitors/VisitorList.test.tsx", 44, 6), f("src/visitors/dateLabel.ts", 8, 5), f("src/visitors/VisitorListEmptyScreenWithPicture.tsx", 61, 0)],
                "s3": [f("src/home/HomeScreen.tsx", 21, 9), f("src/home/usePhotos.ts", 38, 4)],
                "s4": [f("src/push/messages.ts", 26, 26)],
                "s5": [f("src/parcels/search.ts", 64, 18), f("db/0143_parcel_index.sql", 9, 0)],
                "s6": [f("src/icons/dark.ts", 41, 2), f("src/icons/index.ts", 12, 12)],
                "s7": [f("src/pass/SharePass.tsx", 53, 7), f("src/pass/passPicture.ts", 88, 0)],
                "s8": []]
    }()

    /// 3:40 PM, today: the pictures' clock.
    static var clock: Double { (Calendar.current.date(bySettingHour: 15, minute: 40, second: 0, of: Date()) ?? Date()).timeIntervalSince1970 }

    enum Case: String, CaseIterable { case today, failure, quiet, question, longQuestion, questions, plan, long, sources, reading, crowded, two, manyTasks, stuck, stuckMany, reminder, one, many, row, names, own, runs }

    /// Linear after its sign-in ended, with or without a list from before.
    static func unread(at: Double?) -> DKSource { .failed(reason: "Your Linear sign-in ended", lastGood: at) }

    typealias Step = (Double, Double, String)
    /// Minutes before now; an end of 0 is still going. A step named "wait" is a wait.
    private static func request(_ id: String, _ title: String, _ now: Double, _ a: Double, _ b: Double, _ steps: [Step] = [], waits: [(Double, Double)] = [], outcome: DayOutcome = .finished) -> DayRequest {
        func t(_ m: Double) -> Double { now - m * 60 }
        let real = steps.filter { $0.2 != "wait" }, stops = steps.filter { $0.2 == "wait" }.map { ($0.0, $0.1) } + waits
        return DayRequest(id: id, title: title, start: t(a), end: b == 0 ? nil : t(b), outcome: b == 0 ? nil : outcome,
                          steps: real.enumerated().map { i, s in DayStep(id: "\(id)-\(i)", phrase: s.2.isEmpty ? nil : s.2, start: t(s.0), end: s.1 == 0 ? nil : t(s.1), outcome: outcome == .failed && i == real.count - 1 ? .failed : nil) },
                          waits: stops.map { DayWait(start: t($0.0), end: $0.1 == 0 ? nil : t($0.1), reason: "permission") })
    }

    static func history(_ n: Double) -> [DayLane] {
        [
            DayLane(id: "s1", title: "Booking payment fix", repository: "Backend", requests: [
                request("a1", "Payment list", n, 430, 383), request("a2", "Payment tests", n, 376, 332), request("a3", "Refund rules", n, 322, 294), request("a4", "Refund screen", n, 288, 214, waits: [(232, 222)]),
                request("a5", "Receipt email", n, 150, 98), request("a6", "Guest names", n, 93, 60),
                request("a7", "Charge fix", n, 48, 22, [(48, 41, "Reading the code"), (41, 33, "Running payment tests"), (33, 29, "wait"), (29, 22, "Fixing the charge")]),
                request("a8", "Stage data", n, 18, 0, [(18, 10, "Writing the update"), (10, 4, "Checking the update"), (4, 0, "wait")])]),
            DayLane(id: "s2", title: "Visitor list redesign", repository: "Mobile app", requests: [
                request("b1", "First layout", n, 320, 268), request("b2", "Empty screen", n, 250, 172, waits: [(205, 197)]),
                request("b3", "Date label", n, 148, 143, [(148, 147, "Find the label"), (147, 146, "Change the date format"), (146, 143, "Run the visitor tests")]),
                request("b4", "New design", n, 72, 41, [(72, 53, "Reading the design"), (53, 41, "Changing the layout")]),
                request("b5", "Search box", n, 24, 0, [(24, 17, "Adding a search box"), (17, 10, "Taking screenshots"), (10, 6, "Checking types"), (6, 0, "Running tests")])]),
            DayLane(id: "s3", title: "Faster home screen", repository: "Mobile app", requests: [
                request("c1", "Read the logs", n, 155, 100), request("c2", "Slow parts", n, 54, 38, [(54, 46, "Listing slow requests"), (46, 38, "Building the app")]),
                request("c3", "Load photos later", n, 11, 0, [(11, 5, "Building the app"), (5, 0, "Measuring the start")])]),
            DayLane(id: "s5", title: "Parcel search", repository: "Backend", requests: [
                request("d1", "Parcel search", n, 57, 32, [(57, 49, "Reading the code"), (49, 32, "Adding the search")]),
                request("d2", "Faster search", n, 26, 0, [(26, 12, "Timing the search"), (12, 0, "Writing the index")])]),
            DayLane(id: "s7", title: "Guest pass sharing", repository: "Mobile app", requests: [
                request("e1", "Share button", n, 100, 62), request("e2", "Pass picture", n, 38, 0, [(38, 26, "Reading the pass screen"), (26, 11, "Drawing the pass picture"), (11, 0, "Building the app")])]),
            DayLane(id: "s4", title: "Push message wording", repository: "Backend", requests: [request("f1", "New wording", n, 10, 1.2, [(10, 5, "Rewording messages"), (5, 1.2, "Running tests")])]),
            DayLane(id: "s6", title: "Dark mode icons", repository: "Mobile app", requests: [request("g1", "Dark icons", n, 35, 15, [(35, 23, "Drawing the icons"), (23, 15, "Checking contrast")])]),
            DayLane(id: "s8", title: "Meter reading export", repository: "Backend", requests: [
                request("h1", "Export file", n, 156, 110), request("h2", "Monthly totals", n, 52, 31, [(52, 44, "Reading the totals"), (44, 31, "Writing the export")])]),
        ]
    }

    static func ask(_ now: Double, tool: String = "Bash", detail: String = "npm run migrate -- --env stage", rules: [String] = ["Bash(npm run migrate:*)"], questions: [ApprovalRequest.Question]? = nil,
                    preview: [ApprovalRequest.PreviewLine]? = nil, id: String = "ask-1", plain: String? = "Update the stage data", session: String = "s1", chat: String = "Booking payment fix", more: Int = 0, helper: String? = nil) -> TodayNeed {
        let r = ApprovalRequest(id: id, session: session, agent: helper, agentType: nil, tool: tool, server: nil, detail: detail, sessionRules: rules, since: now - 250, questions: questions, preview: preview)
        return .ask(.init(request: r, shownAt: now - 250), chat: chat, plain: plain, more: more, helper: helper)
    }

    static func today(_ which: Case = .today, span: TodaySpan = .hour, now n: Double = clock) -> (snapshot: TodaySnapshot, now: Double) {
        func t(_ m: Double) -> Double { n - m * 60 }
        var s = TodaySnapshot()
        var day = history(n)
        let failure = TodayNeed.failure(TodayFailure(id: "f", name: "Parcel reminders", title: "Tests failed", line: "The step \u{201C}Unit tests\u{201D} did not pass.", at: t(12.5), url: URL(string: "https://bitbucket.org/example/app/pipelines/results/7"), handOver: .ready, session: "reminders", mark: "f1"))
        s.needs = [ask(n), failure]
        s.needsYou = 2
        s.toReview = [TodayRow(id: "p1", title: "Visitor photo upload", detail: "Mobile app"), TodayRow(id: "p2", title: "Retry failed payments", detail: "Backend")]
        s.oldIssues = [TodayRow(id: "APP-12", title: "Empty parcel screen", detail: "APP-12", since: n - 9.2 * 86_400)]
        s.waitingOnOthers = 5
        s.production = TodayProduction(source: .fresh)
        s.tasks = [TodayTask(id: "t1", name: "App dev server", chat: "Visitor list redesign", start: t(170), ports: [8081]), TodayTask(id: "t2", name: "Stage watcher", chat: "Booking payment fix", start: t(7))]
        s.builds = .fresh; s.reviews = .fresh; s.issues = .fresh
        func release(_ id: Int, _ a: Double, _ b: Double, _ tone: DKTone, _ words: String, _ short: String? = nil) -> TodayRelease {
            TodayRelease(id: "r\(id)", start: t(a), end: b == 0 ? nil : t(b), tone: tone, words: words, short: short ?? words, url: URL(string: "https://bitbucket.org/example/app/pipelines/results/\(id)"), source: .bitbucket)
        }
        s.releases = [release(1, 412, 398, .done, "Dev"), release(2, 304, 290, .done, "Dev"), release(3, 196, 183, .done, "Stage"), release(4, 45, 36, .done, "Production"),
                      release(5, 24, 12, .failed, "Parcel reminders failed", "Tests"), release(6, 7, 0, .working, "Stage")]
        switch which {
        case .today: break
        case .manyTasks:
            // More names than any width holds on one line.
            s.tasks = ["Release build for the phone", "Wait for the unit tests", "Watch the stage pipeline until it ends", "Check the parcel page against its pictures", "Read the booking service for old names",
                       "Review the payment changes for mistakes", "Measure the start of the app", "Try the visitor list on a small phone", "Look for screens that never load"]
                .enumerated().map { i, name in TodayTask(id: "t\(i)", name: name, chat: "Visitor list redesign", start: t(Double(40 - i * 3))) }
        case .stuck, .stuckMany:
            let phone = AgentStop(kind: .stuck, session: "s1", agent: "phone", name: "Phone checker", chat: "New booking flow", since: t(12))
            s.needs = [ask(n, tool: "AskUserQuestion", detail: "", rules: [], questions: [.init(text: "May I add 20 test bookings?", header: "Bookings", options: ["Yes", "No"])], plain: nil, chat: "New booking flow", helper: "Stage data"), .stuck(phone)]
            day[0] = DayLane(id: "s1", title: "New booking flow", repository: "Backend", requests: [
                request("a1", "Booking flow", n, 63, 0, [(63, 50, "Reading the code"), (50, 34, "Building the screens"), (34, 20, "Testing the screens"), (20, 12, "Checking on a phone"), (12, 0, "Waiting for 4 agents")])])
            if which == .stuckMany { s.needs = [.stuck(AgentStop(kind: .stuck, session: "s5", name: "Parcel search", chat: "Parcel search", since: t(14))), .stuck(phone), failure]; s.needsYou = 3 }
        case .reminder:
            let r = Reminder(kind: .pullRequest, key: "acme/backend#103", name: "Booking slot limits", setAt: t(120), at: n, cameAt: n)
            s.needs = [ask(n), .reminder(DueReminder(reminder: r, line: "Nobody has approved it yet, after 4 days."))]
        case .two: day = Array(day.prefix(2))
        case .one: day = Array(day.prefix(1)); s.needs = [ask(n)]; s.needsYou = 1; s.tasks = [s.tasks[1]]
        case .many, .row:
            let more = ["Refund emails", "Lift booking", "Gate log export", "Notice board", "Water bill screen", "Pool hours", "Lost and found", "Daily help list", "Visitor badge", "Meter photos", "Move-in form", "Night guard list"]
            for (i, name) in more.prefix(which == .many ? 6 : 12).enumerated() { var l = day[1 + i % 7]; l.id = "x\(i)"; l.title = name; day.append(l) }
        case .names:
            let long = ["Shorter names in the visitor list when the phone is small", "Internationalisation", "Read the old booking service and list every place that still uses the first price table", "Dark"]
            for i in day.indices { day[i].title = long[i % 4] }
        case .failure:
            s.needs = [.production(TodayAlert(title: "Sign-in is failing for some people", since: t(9), line: "It began at 3:31 PM, after the 3:28 PM release.", others: 0, url: URL(string: "https://app.datadoghq.com/monitors/1"), release: URL(string: "https://bitbucket.org/example/app/pipelines/results/4"))),
                       ask(n), failure, .stopped(session: "s3", name: "Faster home screen", why: "The API answered with an error.", at: t(6))]
            s.production = TodayProduction(source: .fresh, alerts: 1); s.needsYou = 4
            s.stopped = [TodayTask(id: "t1", name: "App dev server", chat: "Visitor list redesign", start: t(170), end: t(8))]; s.tasks = [s.tasks[1]]
            s.releases[3] = release(4, 24, 12, .done, "Production"); s.releases[4] = release(5, 50, 38, .failed, "Parcel reminders failed", "Tests"); s.releases.removeLast()
            day[2].requests[2] = request("c3", "Load photos later", n, 11, 6, [(11, 8, "Building the app"), (8, 6, "Measuring the start")], outcome: .failed)
        // Thirty runs that programs started: two by the first chat, or all of them by nobody that is known.
        case .own: day = [0, 1, 2, 5].map { day[$0] }; s.automatic = 28
        case .quiet, .runs: s.automatic = which == .runs ? 30 : 0; s.needs = []; s.needsYou = 0; s.toReview = []; s.oldIssues = []; s.waitingOnOthers = 0; s.tasks = []; s.releases = []; day = []
        case .question: s.needs = [ask(n, tool: "AskUserQuestion", detail: "", rules: [], questions: [.init(text: "Which database goes first?", header: "Database", options: ["Dev", "Stage", "Both"])], plain: nil), failure]
        case .longQuestion: s.needs = [ask(n, tool: "AskUserQuestion", detail: "", rules: [], questions: [.init(text: "Which of the two databases should the new migration run on first, dev or stage?", header: "Database", options: ["Dev", "Stage", "Both"])], plain: nil), failure]
        case .questions: s.needs = [ask(n, tool: "AskUserQuestion", detail: "", rules: [], questions: [.init(text: "Which screens need the new search box?", header: "Screens", options: ["Visitors", "Parcels", "Guests", "Staff"], multiSelect: true), .init(text: "When should it ship?", header: "Release", options: ["This week", "Next week"])], plain: nil), failure]
        case .plan: s.needs = [ask(n, tool: "ExitPlanMode", detail: "Plan", preview: [.init(.context, "1. Add the search index"), .init(.context, "2. Fill it for old parcels"), .init(.context, "3. Switch the list to it")], plain: nil), failure]
        case .long: s.needs = [ask(n, detail: "psql \"$STAGE_URL\" -c \"update bookings set status = 'refunded' where id in (select booking_id from refunds where state = 'done' and created_at > now() - interval '30 days')\" && npm run cache:clear -- --all-tenants && npm run notify -- --channel refunds", plain: nil, more: 1),
                               ask(n, tool: "Edit", detail: "src/payments/refund.ts", preview: [.init(.removed, "return amount"), .init(.added, "return amount - fee")], id: "ask-2", plain: nil, session: "s2", chat: "Visitor list redesign"), failure]; s.needsYou = 3
            s.toReview = (1...6).map { TodayRow(id: "p\($0)", title: ["Visitor photo upload", "Retry failed payments", "Shorter names in the visitor list when the phone is small", "Guest pass colours", "Meter export", "Staff list"][$0 - 1], detail: "Mobile app") }
        case .sources:
            s.builds = .failed(reason: "The app password was refused.", lastGood: nil); s.releases = []; s.needsYou = nil; s.needs = [ask(n)]
            s.reviews = .failed(reason: "No connection.", lastGood: t(28)); s.issues = .failed(reason: "Your Linear sign-in ended.", lastGood: nil); s.oldIssues = []
            s.production = TodayProduction(source: .old(at: t(28)))
            for i in day.indices { day[i].waitsAreComplete = false }
        case .reading: s = TodaySnapshot(); s.firstChat = nil; return (s, n)
        case .crowded:
            // A long day: forty requests in one chat, and thirty short steps in the last hour.
            let many = (0..<40).map { i in request("m\(i)", "Small change \(i)", n, 440 - Double(i) * 10, 433 - Double(i) * 10) }
            var steps = [Step]()
            for i in 0..<30 { let a = Double(30 - i); steps.append((a, a - 1, i % 3 == 0 ? "Running tests" : "")) }
            day[1].requests = many + [request("last", "Everything at once in one very long request title", n, 30, 0, steps)]
        }
        let first = day.compactMap { $0.requests.first?.start }.min()
        let from = span.start(now: n, first: first)
        func tone(_ l: DayLane) -> DKTone { let r = l.requests.last!; return r.end == nil ? (r.waits.contains { $0.end == nil } ? .waiting : .working) : r.outcome == .failed ? .failed : .done }
        let live = ["s2": "Running visitor tests", "s3": "Measuring the app start", "s5": "Writing the index", "s7": "Building the app"]
        var lanes = [TodayLane]()
        for l in TodayFixture(all: day).lanes(from: from, to: n) {
            let kind: DKTone = tone(l), last: DayRequest = l.requests.last!
            let begun: Double = day.first { $0.id == l.id }?.requests.first?.start ?? last.start
            let since: Double? = kind == .waiting ? last.waits.last?.start : last.end
            lanes.append(TodayLane(id: l.id, name: l.title, repository: l.repository, tone: kind, step: live[l.id], since: since, chatStart: begun, isOpen: true, requests: l.requests, isComplete: l.waitsAreComplete))
        }
        if which == .stuck || which == .stuckMany {
            let stops = s.needs.compactMap { if case .stuck(let stop) = $0 { stop } else { nil } }, asked = which == .stuck ? ["s1"] : []
            lanes = lanes.map { l in l.with(asking: asked.contains(l.id) ? ["stage"] : [], stuck: stops.filter { $0.session == l.id }) }
        }
        if which == .own, let i = lanes.firstIndex(where: { $0.id == "s1" }) { lanes[i].runs = 2 }
        for kind in [DKTone.waiting, .failed, .working, .done] { s.lanes += lanes.filter { $0.tone == kind } }
        s.releases = s.releases.filter { ($0.end ?? n) > from }
        s.firstChat = first; s.hasLanes = true
        return (s, n)
    }
}
