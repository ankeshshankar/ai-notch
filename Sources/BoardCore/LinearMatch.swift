import Foundation

/// A Linear issue in progress, as the board needs it.
public struct LinearIssue: Equatable, Sendable {
    public var identifier: String
    public var title: String
    public var url: String
    public var branchName: String?
    public init(identifier: String, title: String, url: String, branchName: String? = nil) {
        self.identifier = identifier; self.title = title; self.url = url; self.branchName = branchName
    }
}

/// What the match needs of a pull request.
public struct LinearPRInfo: Equatable, Sendable {
    public var key: String
    public var title: String
    public var branch: String?
    public init(key: String, title: String, branch: String?) { self.key = key; self.title = title; self.branch = branch }
}

public enum LinearMatch {
    /// `https://linear.app/<workspace>/issue/<ID>`; the workspace is from builds.json `linear.workspace`.
    public static func link(workspace: String, id: String) -> String { "https://linear.app/\(workspace)/issue/\(id)" }

    /// The ticket ids (ENG-936) a text names, upper-cased.
    public static func ids(in text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: #"(?i)\b([A-Z]{2,6}-\d{1,6})\b"#)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            Range(m.range(at: 1), in: text).map { String(text[$0]).uppercased() }
        }
    }

    /// The pull request an issue belongs to: the branch Linear names for it, or a ticket id in the
    /// pull request's branch or title. The first (newest) match wins; nil when none.
    public static func pullRequest(for issue: LinearIssue, in prs: [LinearPRInfo]) -> LinearPRInfo? {
        let id = issue.identifier.uppercased()
        if let branch = issue.branchName?.lowercased(), !branch.isEmpty,
           let hit = prs.first(where: { $0.branch?.lowercased() == branch }) { return hit }
        return prs.first { pr in ids(in: (pr.branch ?? "")).contains(id) || ids(in: pr.title).contains(id) }
    }

    /// The issues in a Linear GraphQL answer (`viewer.assignedIssues.nodes`).
    public static func parseIssues(_ data: Data) -> [LinearIssue]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let nodes = (((root["data"] as? [String: Any])?["viewer"] as? [String: Any])?["assignedIssues"] as? [String: Any])?["nodes"] as? [[String: Any]] else { return nil }
        return nodes.compactMap { node in
            guard let id = node["identifier"] as? String, let title = node["title"] as? String else { return nil }
            return LinearIssue(identifier: id, title: title, url: node["url"] as? String ?? "", branchName: node["branchName"] as? String)
        }
    }

    public static let query = #"{ viewer { assignedIssues(filter: { state: { type: { eq: "started" } } }, first: 50, orderBy: updatedAt) { nodes { identifier title url branchName } } } }"#
}
