import Foundation

// Reading my issues from Linear's MCP server. Linear has renamed its tools once already
// (`list_issues` became `ListIssues` with a required `view`), so which call is made follows what the
// server lists. The transport is passed in, so the whole conversation is unit-tested without a network.

/// One HTTP answer of the MCP conversation, as the transport saw it.
public struct LinearAnswer: Sendable {
    public var data: Data?
    /// A short reason when there is no data.
    public var problem: String?
    /// Set when the sign-in is over: only signing in again helps.
    public var signInEnded: Bool
    /// The MCP session the server opened, if any.
    public var session: String?
    public init(data: Data? = nil, problem: String? = nil, signInEnded: Bool = false, session: String? = nil) {
        self.data = data; self.problem = problem; self.signInEnded = signInEnded; self.session = session
    }
}

/// What a read ended with. A failure is never an empty list: only `.issues` carries one.
public enum LinearReadResult: Equatable, Sendable {
    /// Everything assigned to me; `total` is Linear's own count, larger than the list when the page cap cut it
    /// (`LinearReader.moreThanListed` when Linear does not say how many there are).
    case issues([LinearIssue], total: Int)
    /// The sign-in is over. Signing in again helps.
    case signInEnded(String)
    /// Linear answers in a way this version does not know. Signing in again does not help; an update does.
    case changed(String)
    /// Anything that may pass on its own: no network, a server error.
    case failed(String)
}

/// The way to ask for my issues, from the tools the server lists.
public enum LinearPlan: Equatable, Sendable {
    /// `ListIssues` with a `view`, and `GetCurrentUser` for my id.
    case views
    /// The older `list_issues` with `assignee: "me"`.
    case assignee(limit: Bool, orderBy: Bool, cursor: Bool)

    public static func of(tools: [[String: Any]]) -> LinearPlan? {
        func properties(_ wanted: LinearOAuth.Tool) -> [String: Any]? {
            guard let tool = tools.first(where: { $0["name"] as? String == wanted.rawValue }) else { return nil }
            return (tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
        }
        if let p = properties(.listIssues), p["view"] != nil, properties(.currentUser) != nil { return .views }
        if let p = properties(.oldListIssues), p["assignee"] != nil { return .assignee(limit: p["limit"] != nil, orderBy: p["orderBy"] != nil, cursor: p["cursor"] != nil) }
        return nil
    }
}

public enum LinearReader {
    /// `ListIssues` gives at most 50 at a time.
    public static let pageSize = 50
    /// At most this many pages of issues (newest change first), so a very long history cannot run on.
    public static let maxPages = 20
    /// The total of a list the page cap cut when Linear gives no count.
    public static let moreThanListed = -1
    /// The fields the pane shows. The server's own default leaves out the address, due date and branch.
    static let fields = ["identifier", "title", "url", "status", "priority", "updatedAt", "completedAt", "dueDate", "gitBranchName"]

    public typealias Post = @Sendable (_ body: Data?, _ session: String?) async -> LinearAnswer

    public static func read(post: Post) async -> LinearReadResult {
        var shape = LinearShape()
        return await read(shape: &shape, post: post)
    }

    /// The read, and in `shape` what the answers looked like: why it ended in `.changed`, for the log.
    public static func read(shape: inout LinearShape, post: Post) async -> LinearReadResult {
        func failure(_ a: LinearAnswer) -> LinearReadResult {
            a.signInEnded ? .signInEnded(a.problem ?? "Your Linear sign-in ended.") : .failed(a.problem ?? "no answer")
        }
        let first = await post(LinearOAuth.initializeBody, nil)
        guard let hello = first.data else { return failure(first) }
        shape.saw("initialize", hello)
        let session = first.session
        _ = await post(LinearOAuth.initializedBody, session)

        // The tool list may come in pages of its own.
        var tools: [[String: Any]] = [], cursor: String?
        for _ in 0..<maxPages {
            let answer = await post(LinearOAuth.toolsListBody(cursor: cursor), session)
            guard let data = answer.data else { return failure(answer) }
            guard let result = LinearOAuth.message(data)?["result"] as? [String: Any], let page = result["tools"] as? [[String: Any]] else {
                shape.saw("tools/list", data)
                return .changed("the tool list is not readable")
            }
            tools += page
            shape.saw(tools: tools)
            guard let next = result["nextCursor"] as? String, !next.isEmpty, next != cursor else { break }
            cursor = next
        }

        switch LinearPlan.of(tools: tools) {
        case nil:
            return .changed("it no longer lists a tool this version knows")
        case .assignee(let limit, let orderBy, let cursor):
            var asked: [String: Any] = ["assignee": "me"]
            if limit { asked["limit"] = 100 }
            if orderBy { asked["orderBy"] = "updatedAt" }
            let arguments = asked
            return await pages(.oldListIssues, size: limit ? 100 : .max, session: session, shape: &shape, post: post) { (_, next: String?) -> [String: Any]? in
                guard let next else { return arguments }
                return cursor ? arguments.merging(["cursor": next]) { $1 } : nil
            }
        case .views:
            let me: String
            switch await call(.currentUser, [:], session: session, shape: &shape, post: post) {
            case .failure(let problem): return problem.result
            case .success(let object):
                let user = (object as? [String: Any]).map { $0["user"] as? [String: Any] ?? $0 }
                guard let id = user?["id"] as? String, !id.isEmpty else { return .changed("it no longer says who is signed in") }
                me = id
            }
            // The fuller fields first; a server that refuses one of them is asked again for its default ones.
            func assigned(_ select: Bool, _ shape: inout LinearShape) async -> LinearReadResult {
                await pages(.listIssues, size: pageSize, session: session, shape: &shape, post: post) { (skip: Int, _) -> [String: Any]? in
                    var arguments: [String: Any] = ["view": ["type": "User", "userId": me, "facet": "assigned"], "limit": pageSize, "skip": skip, "orderBy": "updatedAt"]
                    if select { arguments["select"] = Dictionary(uniqueKeysWithValues: fields.map { ($0, true) }) }
                    return arguments
                }
            }
            let full = await assigned(true, &shape)
            if case .changed = full { return await assigned(false, &shape) }
            return full
        }
    }

    /// Every page of the issues assigned to me, `size` rows at most in each. `arguments` asks for the page after
    /// the rows skipped or at the cursor, nil when the tool cannot be asked for more. One page that fails fails
    /// the read: part of a list must not pass for all of it.
    private static func pages(_ tool: LinearOAuth.Tool, size: Int, session: String?, shape: inout LinearShape, post: Post,
                              arguments: (_ skip: Int, _ cursor: String?) -> [String: Any]?) async -> LinearReadResult {
        var issues: [LinearIssue] = [], seen = Set<String>(), total: Int?, skip = 0, cursor: String?
        for _ in 0..<maxPages {
            guard let asked = arguments(skip, cursor) else { break }
            switch await call(tool, asked, session: session, shape: &shape, post: post) {
            case .failure(let problem): return problem.result
            case .success(let object):
                guard let page = page(object) else { return .changed("its issue list is not readable") }
                // An issue that moved between two pages is counted once.
                for issue in page.issues where seen.insert(issue.identifier).inserted { issues.append(issue) }
                skip += page.rows
                total = page.total
                // Linear's own word on whether there is more; without it its count, then a page that is not full.
                let more = page.more ?? page.total.map { skip < $0 } ?? (page.rows >= size)
                guard more, page.rows > 0 else { return .issues(issues, total: max(total ?? 0, issues.count)) }
                if tool == .oldListIssues {
                    guard let next = page.cursor, next != cursor else { return .issues(issues, total: cut(issues.count, of: total)) }
                    cursor = next
                }
            }
        }
        return .issues(issues, total: cut(issues.count, of: total))
    }

    /// The total of a list that is not all of it.
    private static func cut(_ listed: Int, of total: Int?) -> Int { total.flatMap { $0 > listed ? $0 : nil } ?? moreThanListed }

    /// One tool call; how it was answered goes into `shape`.
    private static func call(_ tool: LinearOAuth.Tool, _ arguments: [String: Any], session: String?, shape: inout LinearShape, post: Post) async -> Result<Any, Problem> {
        let answer = await post(LinearOAuth.callBody(tool: tool, arguments: arguments), session)
        guard let data = answer.data else {
            return .failure(Problem(result: answer.signInEnded ? .signInEnded(answer.problem ?? "Your Linear sign-in ended.") : .failed(answer.problem ?? "no answer")))
        }
        let read = payload(data)
        shape.saw(tool.rawValue + (arguments["select"] == nil ? "" : " with fields"), data)
        return read
    }

    private struct Problem: Error { var result: LinearReadResult }

    /// The JSON a tool answered with. A refused call (unknown tool, arguments it does not take) means
    /// Linear changed; any other tool error may pass.
    private static func payload(_ data: Data) -> Result<Any, Problem> {
        guard let message = LinearOAuth.message(data) else { return .failure(Problem(result: .changed("its answer is not readable"))) }
        if let error = message["error"] as? [String: Any] {
            let code = error["code"] as? Int ?? 0
            return .failure(Problem(result: code == -32601 || code == -32602 ? .changed("it refused the request") : .failed("Linear answered with an error")))
        }
        guard let result = message["result"] as? [String: Any] else { return .failure(Problem(result: .changed("its answer is not readable"))) }
        let texts = (result["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
        if result["isError"] as? Bool == true {
            let words = texts.joined(separator: " ").lowercased()
            let refused = ["invalid", "validation", "unknown", "unrecognized", "not found", "required"].contains { words.contains($0) }
            return .failure(Problem(result: refused ? .changed("it refused the request") : .failed("Linear answered with an error")))
        }
        // The structured answer is the data itself; the text beside it may be written for people.
        if let structured = result["structuredContent"] as? [String: Any], !structured.isEmpty { return .success(structured) }
        for text in texts { if let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) { return .success(object) } }
        return .failure(Problem(result: .changed("its answer is not readable")))
    }

    /// The issues of one answer (`issues`, or a bare array), Linear's own total, how many rows it held, whether
    /// Linear says there are more (`page.hasMore`, or the older `hasNextPage`), and the older tool's cursor.
    /// Nil when there is no list, or when there are rows and none can be read.
    static func page(_ object: Any) -> (issues: [LinearIssue], total: Int?, rows: Int, more: Bool?, cursor: String?)? {
        let root = object as? [String: Any]
        guard let nodes = root?["issues"] as? [[String: Any]] ?? object as? [[String: Any]] else { return nil }
        let issues = nodes.filter { $0["trashed"] as? Bool != true }.compactMap(LinearIssues.issue(from:))
        if issues.isEmpty, nodes.contains(where: { $0["trashed"] as? Bool != true }) { return nil }
        let more = (root?["page"] as? [String: Any])?["hasMore"] as? Bool ?? root?["hasNextPage"] as? Bool
        return (issues, root?["totalCount"] as? Int, nodes.count, more, (root?["cursor"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }
}

/// The last list Linear gave, with its time: shown (and dated) while a later read fails, also after a restart.
public struct LinearLastGood: Codable, Equatable, Sendable {
    public var at: Double
    public var total: Int
    public var issues: [LinearIssue]
    public init(at: Double, total: Int, issues: [LinearIssue]) { self.at = at; self.total = total; self.issues = issues }

    /// What to keep after a read: a list replaces the old one, a failure never does.
    public static func after(_ result: LinearReadResult, previous: LinearLastGood?, now: Double) -> LinearLastGood? {
        if case .issues(let list, let total) = result { return LinearLastGood(at: now, total: total, issues: list) }
        return previous
    }

    /// Whether the file needs this read: the list is another one than `saved`, or the time in the file is an hour
    /// behind (after a restart the list is dated by it until the first read).
    public func isWorthSaving(over saved: LinearLastGood?) -> Bool {
        guard let saved else { return true }
        return total != saved.total || issues != saved.issues || abs(at - saved.at) >= 3600
    }
}
