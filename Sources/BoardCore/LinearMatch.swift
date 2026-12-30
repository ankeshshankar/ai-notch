import Foundation
import NotchCore

/// What kind of state an issue is in (Linear's own state types).
public enum LinearStateKind: String, Codable, Sendable {
    case triage, backlog, unstarted, started, completed, canceled

    /// The kind from Linear's type word, else guessed from the state's name (the MCP server may send only the name).
    public static func of(type: String?, name: String?) -> LinearStateKind {
        if let t = type?.lowercased(), let k = LinearStateKind(rawValue: t) { return k }
        let n = (name ?? "").lowercased()
        if n.contains("cancel") || n.contains("duplicate") || n.contains("won't") { return .canceled }
        if n.contains("not started") || n.contains("unstarted") { return .unstarted }
        if n.contains("done") || n.contains("complete") || n.contains("released") || n.contains("merged") { return .completed }
        if n.contains("progress") || n.contains("review") || n.contains("started") || n.contains("testing") { return .started }
        if n.contains("triage") { return .triage }
        if n.contains("backlog") { return .backlog }
        if n.contains("todo") || n.contains("to do") || n.contains("ready") || n.contains("unstarted") { return .unstarted }
        return .unstarted
    }
}

/// A Linear issue assigned to me, as the board and the Linear pane need it.
public struct LinearIssue: Codable, Equatable, Sendable {
    public var identifier: String
    public var title: String
    public var url: String
    public var branchName: String?
    public var stateName: String?
    public var stateKind: LinearStateKind
    /// Linear's priority: 0 none, 1 urgent, 2 high, 3 medium, 4 low.
    public var priority: Int
    public var cycle: String?
    public var dueDate: String?
    public var completedAt: Double?
    public var updatedAt: Double?
    /// A pull request attached to the issue (its address), when Linear has one.
    public var linkedPR: String?
    public init(identifier: String, title: String, url: String, branchName: String? = nil,
                stateName: String? = nil, stateKind: LinearStateKind = .started, priority: Int = 0, cycle: String? = nil,
                dueDate: String? = nil, completedAt: Double? = nil, updatedAt: Double? = nil, linkedPR: String? = nil) {
        self.identifier = identifier; self.title = title; self.url = url; self.branchName = branchName
        self.stateName = stateName; self.stateKind = stateKind; self.priority = priority; self.cycle = cycle
        self.dueDate = dueDate; self.completedAt = completedAt; self.updatedAt = updatedAt; self.linkedPR = linkedPR
    }

    /// Being worked on by me. Linear counts "In Review" as started too; that one waits on a reviewer.
    public var isInProgress: Bool { stateKind == .started && !(stateName ?? "").lowercased().contains("review") }

    public static func priorityName(_ p: Int) -> String {
        ["No priority", "Urgent", "High", "Medium", "Low"][min(max(p, 0), 4)]
    }
}

/// My issues in the groups the Linear pane shows.
public struct LinearGroups: Equatable, Sendable {
    public var started: [LinearIssue] = []
    public var todo: [LinearIssue] = []
    public var backlog: [LinearIssue] = []
    public var done: [LinearIssue] = []
    /// Open issues (not done): the sidebar badge.
    public var open: Int { started.count + todo.count + backlog.count }
    public var total: Int { open + done.count }
}

public enum LinearIssues {
    /// Most urgent first (1...4, then none), then newest change, then id; so the order is stable.
    static func before(_ a: LinearIssue, _ b: LinearIssue) -> Bool {
        let pa = a.priority == 0 ? 9 : a.priority, pb = b.priority == 0 ? 9 : b.priority
        if pa != pb { return pa < pb }
        if (a.updatedAt ?? 0) != (b.updatedAt ?? 0) { return (a.updatedAt ?? 0) > (b.updatedAt ?? 0) }
        return a.identifier < b.identifier
    }

    /// Started first, then Todo, Backlog (Triage included); Done keeps only what finished within `doneDays`, newest
    /// first. Canceled issues are left out.
    public static func groups(_ issues: [LinearIssue], now: Double, doneDays: Double = 14) -> LinearGroups {
        var g = LinearGroups()
        for i in issues {
            switch i.stateKind {
            case .started: g.started.append(i)
            case .unstarted: g.todo.append(i)
            case .backlog, .triage: g.backlog.append(i)
            case .completed:
                if let at = i.completedAt ?? i.updatedAt, now - at <= doneDays * 86_400 { g.done.append(i) }
            case .canceled: break
            }
        }
        g.started.sort(by: before); g.todo.sort(by: before); g.backlog.sort(by: before)
        g.done.sort { ($0.completedAt ?? $0.updatedAt ?? 0) > ($1.completedAt ?? $1.updatedAt ?? 0) }
        return g
    }

    /// Epoch seconds from an ISO 8601 text, with or without fractional seconds.
    public static func date(_ text: String?) -> Double? {
        ISODate.seconds(text)
    }

    /// The pull request number in an address (`.../pull-requests/412`, `.../pull/412`).
    public static func prNumber(_ url: String?) -> Int? {
        guard let url else { return nil }
        for marker in ["/pull-requests/", "/pull/"] {
            if let r = url.range(of: marker) {
                let digits = url[r.upperBound...].prefix { $0.isNumber }
                if let n = Int(digits) { return n }
            }
        }
        return nil
    }

    /// "Due Thu" within a week, "Due 18 Dec" later, "Overdue" past; `soon` is true when due within 3 days or overdue.
    public static func due(_ day: String?, now: Double, calendar: Calendar = .current) -> (text: String, soon: Bool)? {
        guard let day, day.count >= 10 else { return nil }
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: String(day.prefix(10))) else { return nil }
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: now))
        let days = calendar.dateComponents([.day], from: today, to: d).day ?? 0
        if days < 0 { return ("Overdue", true) }
        if days == 0 { return ("Due today", true) }
        if days < 7 { f.dateFormat = "EEE"; return ("Due " + f.string(from: d), days <= 3) }
        f.dateFormat = "d MMM"; return ("Due " + f.string(from: d), false)
    }

    /// One issue from either answer shape: the MCP tool's (`status`, `priority` as object, name or number, `cycle` as text or
    /// object, `gitBranchName`) or the GraphQL one (`state { name type }`, `priority`, `cycle { number name }`).
    public static func issue(from node: [String: Any]) -> LinearIssue? {
        guard let id = node["identifier"] as? String ?? node["id"] as? String, id.contains("-"), let title = node["title"] as? String else { return nil }
        func text(_ v: Any?) -> String? {
            if let s = v as? String, !s.isEmpty { return s }
            if let o = v as? [String: Any] { return text(o["name"]) ?? text(o["title"]) ?? (o["number"] as? Int).map { "Cycle \($0)" } }
            if let n = v as? Int { return "Cycle \(n)" }
            return nil
        }
        let stateObject = node["state"] as? [String: Any]
        let stateName = text(node["status"]) ?? text(node["state"])
        let stateType = (stateObject?["type"] as? String) ?? (node["statusType"] as? String)
        var priority = 0
        let names = ["urgent": 1, "high": 2, "medium": 3, "low": 4]
        if let n = node["priority"] as? Int { priority = n }
        else if let name = node["priority"] as? String { priority = names[name.lowercased()] ?? 0 }
        else if let o = node["priority"] as? [String: Any] {
            if let v = o["value"] as? Int { priority = v }
            else if let name = (o["name"] as? String)?.lowercased() { priority = names[name] ?? 0 }
        }
        var pr: String? = node["pullRequest"] as? String
        let attachments = (node["attachments"] as? [[String: Any]]) ?? ((node["attachments"] as? [String: Any])?["nodes"] as? [[String: Any]]) ?? []
        for a in attachments where pr == nil {
            if let u = a["url"] as? String, u.contains("/pull-requests/") || u.contains("/pull/") { pr = u }
        }
        return LinearIssue(identifier: id, title: title, url: node["url"] as? String ?? "",
                           branchName: node["gitBranchName"] as? String ?? node["branchName"] as? String,
                           stateName: stateName, stateKind: .of(type: stateType, name: stateName), priority: priority,
                           cycle: text(node["cycle"]), dueDate: (node["dueDate"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(10)) },
                           completedAt: date(node["completedAt"] as? String), updatedAt: date(node["updatedAt"] as? String), linkedPR: pr)
    }
}

/// What the match needs of a pull request.
public struct LinearPRInfo: Equatable, Sendable {
    public var key: String
    public var title: String
    public var branch: String?
    public init(key: String, title: String, branch: String?) { self.key = key; self.title = title; self.branch = branch }
}

/// The pull requests by branch and by the ticket ids they name, read once, so matching hundreds of
/// issues doesn't read every title again for each one.
public struct LinearPRIndex: Sendable {
    private var byBranch: [String: LinearPRInfo] = [:]
    private var byID: [String: LinearPRInfo] = [:]

    public init(_ prs: [LinearPRInfo]) {
        for pr in prs {
            if let branch = pr.branch?.lowercased(), !branch.isEmpty, byBranch[branch] == nil { byBranch[branch] = pr }
            for id in LinearMatch.ids(in: pr.branch ?? "") + LinearMatch.ids(in: pr.title) where byID[id] == nil { byID[id] = pr }
        }
    }

    /// The branch Linear names for the issue, else its id in a branch or title; the first (newest) wins.
    public func pullRequest(for issue: LinearIssue) -> LinearPRInfo? {
        if let branch = issue.branchName?.lowercased(), let hit = byBranch[branch] { return hit }
        return byID[issue.identifier.uppercased()]
    }
}

public enum LinearMatch {
    /// `https://linear.app/<workspace>/issue/<ID>`; the workspace is from builds.json `linear.workspace`.
    public static func link(workspace: String, id: String) -> String { "https://linear.app/\(workspace)/issue/\(id)" }

    private static let idPattern = try! NSRegularExpression(pattern: #"(?i)\b([A-Z]{2,6}-\d{1,6})\b"#)

    /// The ticket ids (ENG-936) a text names, upper-cased.
    public static func ids(in text: String) -> [String] {
        idPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            Range(m.range(at: 1), in: text).map { String(text[$0]).uppercased() }
        }
    }

    /// The pull request an issue belongs to: the branch Linear names for it, or a ticket id in the
    /// pull request's branch or title. The first (newest) match wins; nil when none.
    /// For many issues build one `LinearPRIndex` and ask that.
    public static func pullRequest(for issue: LinearIssue, in prs: [LinearPRInfo]) -> LinearPRInfo? {
        LinearPRIndex(prs).pullRequest(for: issue)
    }

    /// The issues in a Linear GraphQL answer (`viewer.assignedIssues.nodes`).
    public static func parseIssues(_ data: Data) -> [LinearIssue]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let nodes = (((root["data"] as? [String: Any])?["viewer"] as? [String: Any])?["assignedIssues"] as? [String: Any])?["nodes"] as? [[String: Any]] else { return nil }
        return nodes.compactMap(LinearIssues.issue(from:))
    }

    /// Everything assigned to me except canceled work (the pane keeps recent Done and drops older).
    public static let query = #"{ viewer { assignedIssues(filter: { state: { type: { neq: "canceled" } } }, first: 100, orderBy: updatedAt) { nodes { identifier title url branchName priority dueDate completedAt updatedAt state { name type } cycle { number name } attachments { nodes { url } } } } } }"#
}
