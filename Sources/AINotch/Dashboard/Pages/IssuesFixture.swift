import BoardCore
import DashCore
import Foundation

/// Made-up issues for the pictures and the checks. They go through `WorkCounts` and `IssuesData.make` like the real ones.
@MainActor
enum IssuesFixture {
    static let names = ["normal", "empty", "many", "long", "one", "reading", "failed", "unread", "old", "ended", "endedempty", "refused", "off", "changed", "waiting", "notes", "crowd", "taken", "clear"]

    static func issue(_ id: String, _ title: String, _ kind: LinearStateKind, state: String? = nil, priority: Int = 3, changedHours: Double = 24, due: String? = nil, done: Double? = nil, branch: String? = nil, now: Double) -> LinearIssue {
        let name = state ?? (kind == .started ? "In Progress" : kind == .completed ? "Done" : kind == .backlog ? "Backlog" : "Todo")
        return LinearIssue(identifier: id, title: title, url: "https://linear.app/acme/issue/\(id)", branchName: branch ?? "me/\(id.lowercased())", stateName: name, stateKind: kind, priority: priority, dueDate: due,
                           completedAt: done, updatedAt: done ?? now - changedHours * 3600)
    }

    static func pull(_ id: Int, _ repo: String, branch: String, approved: Int, of: Int = 2, now: Double) -> PullRequest {
        var p = PullRequestsFixture.pr(id, "Work on \(branch)", repo, mine: true, openedHours: 30, approved: approved, of: of, now: now)
        p.source = branch
        return p
    }

    /// "yyyy-MM-dd", so many days from now.
    static func day(_ days: Int, _ now: Double) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date(timeIntervalSince1970: now + Double(days) * 86_400))
    }

    static func input(_ name: String, query: String = "", now: Double) -> IssuesData.Input {
        // Today's finished ones at fixed times, whatever the hour is now.
        let start = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970, noon = start + 86_000
        let app = "acme/mobile-app", api = "acme/backend"
        func i(_ id: String, _ t: String, _ k: LinearStateKind, _ p: Int, _ h: Double = 24, state: String? = nil, due: Int? = nil, done: Double? = nil) -> LinearIssue {
            issue(id, t, k, state: state, priority: p, changedHours: h, due: due.map { day($0, noon) }, done: done, now: noon)
        }
        var issues = [
            i("MOB-41", "Redesign the visitor list", .started, 2, 1), i("SRV-18", "Bookings are charged twice", .started, 1, 2), i("MOB-38", "Home screen opens slowly", .started, 2, 3),
            i("SRV-22", "Search for a parcel", .started, 3, 1), i("MOB-44", "Share a guest pass", .started, 3, 2), i("MOB-29", "Empty parcel screen", .started, 4, 24 * 9 + 1),
            i("MOB-35", "Parcel photo viewer", .started, 3, 25, state: "In Review"), i("SRV-15", "Limit booking slots", .started, 2, 30, state: "In Review"),
            i("SRV-12", "Member search is slow", .started, 3, 50, state: "In Review"), i("SRV-09", "Remove old logs", .started, 4, 97, state: "In Review"),
            i("SRV-26", "Late fee on bills is wrong", .unstarted, 1, 25, due: 2), i("MOB-47", "Remember the last flat", .unstarted, 3, 49, due: 9), i("MOB-49", "Bigger text in passes", .unstarted, 3, 50),
            i("SRV-28", "Weekly gate report", .unstarted, 4, 73, due: 14), i("MOB-51", "Show the parcel shelf", .backlog, 4, 98), i("SRV-30", "Delete unused photos", .backlog, 0, 122),
            i("MOB-33", "Gate names on passes", .completed, 3, done: start + 12.34 * 3600), i("SRV-14", "Rules for push messages", .completed, 2, done: start + 10.52 * 3600)]
        for (n, t) in ["Faster login check", "Fix the lift notice", "New sign-out text"].enumerated() { issues.append(i("SRV-0\(n + 1)", t, .completed, 3, done: start - Double(n + 1) * 86_400)) }
        func agent(_ d: IssueAgent.Doing, _ repo: String, _ id: String, _ minutes: Double) -> IssueAgent { IssueAgent(doing: d, repo: repo, branch: "me/\(id.lowercased())", since: noon - minutes * 60) }
        var agents = [agent(.working, app, "MOB-41", 24), agent(.waiting, api, "SRV-18", 4), agent(.working, app, "MOB-38", 11), agent(.working, api, "SRV-22", 26), agent(.working, app, "MOB-44", 38)]
        var prs = [pull(135, "mobile-app", branch: "me/mob-35", approved: 1, now: noon), pull(115, "backend", branch: "me/srv-15", approved: 0, now: noon), pull(112, "backend", branch: "me/srv-12", approved: 0, now: noon),
                   pull(109, "backend", branch: "me/srv-09", approved: 0, of: 1, now: noon)]
        switch name {
        case "empty", "reading", "unread", "off", "endedempty", "refused": issues = []; agents = []; prs = []
        case "one": issues = [issues[0]]
        case "many":
            issues = (0..<100).map { n in i("BIG-\(n + 1)", "Issue number \(n + 1) of the hundred", [.started, .unstarted, .backlog][n % 3], n % 5, Double(n) * 4, state: n % 6 == 0 ? "In Review" : nil, due: n % 4 == 0 ? n / 4 - 3 : nil) }
        case "crowd":
            // Sixty, twelve, one and none.
            let titles = ["Late fee on bills is wrong", "Remember the last flat", "Bigger text in passes", "Weekly gate report", "Show the parcel shelf", "Search for a parcel"]
            issues = (0..<73).map { n in i("BIG-\(n + 1)", titles[n % 6], n < 60 ? .unstarted : .started, n % 4 + 1, Double(n) * 4, state: n == 72 ? "In Review" : nil, due: n % 9 == 0 ? n / 4 + 2 : nil) }
            agents = [61, 63, 64, 68].map { agent($0 == 63 ? .waiting : .working, app, "BIG-\($0)", Double($0 - 50)) }
        case "taken":
            issues = issues.filter { $0.stateKind != .backlog && !["SRV-28", "MOB-49"].contains($0.identifier) }
            agents = [agent(.working, api, "SRV-26", 12), agent(.working, app, "MOB-47", 5), agent(.working, app, "MOB-41", 24)]
        case "clear": issues = issues.filter { $0.stateKind != .unstarted && $0.stateKind != .backlog && $0.identifier != "MOB-29" }; agents.removeAll { $0.doing == .waiting }
        case "long":
            let t = "Show the visitor photo, the vehicle number and the expected time of arrival on the guard tablet when the network connection is slow or missing"
            issues = [i("LONGTEAM-10412", t, .started, 1, 24 * 40, due: -3), i("LONGTEAM-10413", t, .started, 1, 2, state: "In Review", due: 40), i("LONGTEAM-10414", t, .unstarted, 1, 2, due: -2),
                      i("LONGTEAM-10415", "PleaseDoNotEverSplitThisSingleVeryLongIssueTitleWithoutAnySpacesInIt", .unstarted, 0, 2), i("LONGTEAM-10416", t, .completed, 3, done: start + 3600)]
            agents = [agent(.waiting, "acme/customer-notifications-service", "LONGTEAM-10412", 700)]
            prs = [pull(9, "customer-notifications-service", branch: "me/longteam-10413", approved: 3, of: 12, now: noon)]
            agents.append(agent(.working, "acme/customer-notifications-service", "LONGTEAM-10413", 700))
        default: break
        }
        let old = WorkCounts.make(sessions: [], pullRequests: [], runs: [], issues: issues.map { WorkIssue(id: $0.identifier, inProgress: $0.isInProgress, updatedAt: $0.updatedAt) }, now: noon).oldIssues
        return IssuesData.Input(issues: issues, total: name == "notes" ? 240 : issues.count, prs: prs, pullsKnown: name != "notes", agents: agents, old: old, query: query, now: noon)
    }

    /// The chats of the made-up agents, each with its place in the crew.
    static func chats(_ state: IssuesState) -> [String: IssueChat] {
        let known: [String: (name: String, seat: Int, minutes: Double)] = ["MOB-41": ("Redesign the visitor list", 0, 24), "SRV-18": ("Fix the double booking charge", 1, 4), "MOB-38": ("Make the home screen faster", 2, 11),
                                                                         "SRV-22": ("Parcel search in the API", 3, 26), "MOB-44": ("Guest pass sharing", 4, 38)]
        let rows = (state.data.upNext + state.data.inProgress + state.data.inReview).filter { $0.tone != nil }
        return Dictionary(uniqueKeysWithValues: rows.enumerated().map { n, r in
            let k = known[r.id]
            return (r.id, IssueChat(id: "chat-\(r.id)", name: k?.name, doing: r.tone == .waiting ? .waiting : .working, since: state.now - (k?.minutes ?? 12) * 60, seat: k?.seat ?? n % 5))
        })
    }

    static func state(_ name: String, query: String = "", now: Double = Date().timeIntervalSince1970) -> IssuesState {
        let given = input(name, query: query, now: now), now = given.now
        var s = IssuesState(data: .make(given), linear: .ok, readAt: now - 60, query: query, now: now)
        switch name {
        case "reading": s.linear = .loading; s.readAt = 0
        case "failed": s.linear = .failed("HTTP 502"); s.readAt = now - 1800
        case "unread": s.linear = .failed("HTTP 502"); s.readAt = 0
        case "old": s.readAt = now - 7200
        case "ended": s.linear = .signInEnded("expired"); s.readAt = now - 1800; s.auth = .signInAgain("expired")
        case "endedempty": s.linear = .signInEnded("expired"); s.readAt = 0; s.auth = .signInAgain("expired")
        case "waiting": s.linear = .signInEnded("expired"); s.readAt = now - 1800; s.auth = .waiting
        case "refused": s.linear = .signInEnded("expired"); s.readAt = 0; s.auth = .signInAgain("expired"); s.authNote = "Access was not allowed in Linear."
        case "off": s.linear = .needsKey; s.readAt = 0; s.auth = .signedOut
        case "changed": s.linear = .outdated("tools"); s.readAt = now - 1800
        case "notes": s.auth = .signedIn(scopes: ["read", "write"]); s.pulls = .failed(reason: "Bitbucket did not answer (HTTP 502)", lastGood: nil)
        default: break
        }
        return s
    }
}
