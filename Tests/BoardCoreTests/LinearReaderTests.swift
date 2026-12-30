import XCTest
@testable import BoardCore

/// Linear's MCP server on canned answers; keeps every body it was sent.
final class FakeLinear: @unchecked Sendable {
    let tools: String
    private var answers: [String: [String]]
    private(set) var bodies: [[String: Any]] = []
    var fail: LinearAnswer?
    /// Fails every call to this tool.
    var failTool: String?

    init(tools: String, calls: [String: [String]]) { self.tools = tools; answers = calls }

    static let oldTools = #"{"result":{"tools":[{"name":"list_issues","inputSchema":{"properties":{"assignee":{}}}}]}}"#
    static let newTools = #"{"result":{"tools":[{"name":"CreateIssue"},{"name":"GetCurrentUser"},{"name":"ListIssues","inputSchema":{"properties":{"view":{},"limit":{},"skip":{}}}}]}}"#
    static let me = text(#"{"id":"u-1","name":"Sample"}"#)

    /// A tool answer whose text is `json`.
    static func text(_ json: String, error: Bool = false) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["result": ["isError": error, "content": [["type": "text", "text": json]]] as [String: Any]])
        return String(decoding: data, as: UTF8.self)
    }
    static func issues(_ range: Range<Int>, total: Int) -> String {
        let rows = range.map { ["identifier": "ENG-\($0)", "title": "Sample \($0)", "status": "In Progress", "priority": "High"] }
        let data = try! JSONSerialization.data(withJSONObject: ["issues": rows, "totalCount": total] as [String: Any])
        return text(String(decoding: data, as: UTF8.self))
    }

    var calls: [(name: String, arguments: [String: Any])] {
        bodies.compactMap { b in
            guard let p = b["params"] as? [String: Any], let name = p["name"] as? String else { return nil }
            return (name, p["arguments"] as? [String: Any] ?? [:])
        }
    }

    var post: LinearReader.Post {
        { [self] body, _ in
            if let fail { return fail }
            let object = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
            bodies.append(object)
            switch object["method"] as? String {
            case "tools/list": return LinearAnswer(data: Data(tools.utf8))
            case "tools/call":
                let name = (object["params"] as? [String: Any])?["name"] as? String ?? ""
                if name == failTool { return LinearAnswer(problem: "HTTP 500") }
                guard var list = answers[name], !list.isEmpty else { return LinearAnswer(data: Data(#"{"error":{"code":-32602}}"#.utf8)) }
                let next = list.removeFirst()
                answers[name] = list
                return LinearAnswer(data: Data(next.utf8))
            default: return LinearAnswer(data: Data(#"{"result":{}}"#.utf8), session: "s")
            }
        }
    }
}

final class LinearReaderTests: XCTestCase {
    func testRenamedToolsAreReadPageByPage() async {
        let server = FakeLinear(tools: FakeLinear.newTools, calls: ["GetCurrentUser": [FakeLinear.me],
            "ListIssues": [FakeLinear.issues(0..<50, total: 120), FakeLinear.issues(50..<100, total: 120), FakeLinear.issues(100..<120, total: 120)]])
        guard case .issues(let list, let total) = await LinearReader.read(post: server.post) else { return XCTFail("the renamed tools must be read") }
        XCTAssertEqual(list.count, 120)
        XCTAssertEqual(total, 120)
        XCTAssertEqual(list.first?.priority, 2, "priority as a plain name")
        XCTAssertEqual(list.first?.stateKind, .started, "status as a plain name")
        let pages = server.calls.filter { $0.name == "ListIssues" }
        XCTAssertEqual(pages.compactMap { $0.arguments["skip"] as? Int }, [0, 50, 100])
        XCTAssertTrue(pages.allSatisfy { ($0.arguments["limit"] as? Int) == 50 })
        XCTAssertTrue(pages.allSatisfy { ($0.arguments["view"] as? [String: Any])?["userId"] as? String == "u-1" })
    }

    func testRefusedFieldsFallBackToTheDefaultOnes() async {
        let server = FakeLinear(tools: FakeLinear.newTools, calls: ["GetCurrentUser": [FakeLinear.me],
            "ListIssues": [FakeLinear.text("Invalid arguments", error: true), FakeLinear.issues(0..<2, total: 2)]])
        guard case .issues(let list, _) = await LinearReader.read(post: server.post) else { return XCTFail("asks again without the fields") }
        XCTAssertEqual(list.count, 2)
        XCTAssertNil(server.calls.last?.arguments["select"])
    }

    /// An answer as Linear gives it now: words in the text, the data in `structuredContent`, no count.
    private func structured(_ object: [String: Any]) -> String {
        let result: [String: Any] = ["content": [["type": "text", "text": "Sample words"]], "structuredContent": object]
        return String(decoding: try! JSONSerialization.data(withJSONObject: ["result": result]), as: UTF8.self)
    }
    private func page(_ range: Range<Int>, more: Bool) -> String {
        let rows: [[String: Any]] = range.map { ["id": "00000000-0000-4000-8000-000000000001", "identifier": "ENG-\($0)", "title": "Sample \($0)", "status": "Todo", "priority": "No priority", "dueDate": NSNull(), "completedAt": NSNull()] }
        return structured(["page": ["offset": range.lowerBound, "count": range.count, "hasMore": more] as [String: Any], "issues": rows])
    }

    func testStructuredAnswersAndHasMore() async {
        let me = structured(["user": ["id": "u-1"]])
        // A short page with more behind it is not the end; a full one that is the last is.
        let server = FakeLinear(tools: FakeLinear.newTools, calls: ["GetCurrentUser": [me], "ListIssues": [page(0..<30, more: true), page(30..<80, more: false)]])
        guard case .issues(let list, let total) = await LinearReader.read(post: server.post) else { return XCTFail("structured answers must be read") }
        XCTAssertEqual(list.count, 80)
        XCTAssertEqual(total, 80)
        XCTAssertEqual(server.calls.compactMap { $0.arguments["skip"] as? Int }, [0, 30])
        let none = FakeLinear(tools: FakeLinear.newTools, calls: ["GetCurrentUser": [me], "ListIssues": [page(0..<0, more: false)]])
        let empty = await LinearReader.read(post: none.post)
        XCTAssertEqual(empty, .issues([], total: 0))
        let long = FakeLinear(tools: FakeLinear.newTools, calls: ["GetCurrentUser": [me], "ListIssues": (0..<LinearReader.maxPages).map { page($0 * 50..<$0 * 50 + 50, more: true) }])
        guard case .issues(let cut, let of) = await LinearReader.read(post: long.post) else { return XCTFail("a cut list is a list") }
        XCTAssertEqual(cut.count, 1000)
        XCTAssertEqual(of, LinearReader.moreThanListed)
    }

    func testTheOldToolIsReadPageByPage() async {
        let tools = #"{"result":{"tools":[{"name":"list_issues","inputSchema":{"properties":{"assignee":{},"limit":{},"cursor":{}}}}]}}"#
        let server = FakeLinear(tools: tools, calls: ["list_issues": [
            FakeLinear.text(#"{"issues":[{"id":"ENG-1","title":"a"}],"hasNextPage":true,"cursor":"c1"}"#), FakeLinear.text(#"{"issues":[{"id":"ENG-2","title":"b"}],"hasNextPage":false}"#)]])
        guard case .issues(let list, let total) = await LinearReader.read(post: server.post) else { return XCTFail("the old tool must be read") }
        XCTAssertEqual(list.map(\.identifier), ["ENG-1", "ENG-2"])
        XCTAssertEqual(total, 2)
        XCTAssertEqual(server.calls.map { $0.arguments["cursor"] as? String }, [nil, "c1"])
    }

    func testEventStreams() {
        func id(_ text: String) -> String? { (LinearOAuth.message(Data(text.utf8))?["result"] as? [String: Any])?["id"] as? String }
        for separator in ["\u{2028}", "\u{2029}", "\u{85}"] {
            XCTAssertEqual(id("event: message\ndata: {\"result\":{\"id\":\"a\(separator)b\"}}\n\n"), "a\(separator)b", "JSON may hold it as it is")
        }
        for end in ["\n", "\r\n", "\r"] {
            XCTAssertEqual(id("data: {\"method\":\"x\"}\(end)\(end)data: {\"result\":\(end)data: {\"id\":\"two lines\"}}\(end)\(end)"), "two lines")
        }
        XCTAssertEqual(id("data: {\"method\":\"x\"}\ndata: {\"result\":{\"id\":\"no blank line\"}}"), "no blank line")
        XCTAssertNil(id("data: half a mess"))
    }

    /// The log gets the reason in names, types and codes; nothing Linear holds gets in.
    func testWhatIsLoggedHoldsNamesOnly() async {
        let secret = "Private title 7", ident = "0b1c2d3e-0000-4000-8000-000000000001"
        let odd = String(decoding: try! JSONSerialization.data(withJSONObject: ["result": ["content": [["type": "text", "text": secret]],
            "structuredContent": [ident: 1, "ENG-7": 2, secret: 3, "rows": []] as [String: Any]] as [String: Any]]), as: UTF8.self)
        let server = FakeLinear(tools: FakeLinear.newTools, calls: ["GetCurrentUser": [FakeLinear.me], "ListIssues": [odd]])
        var shape = LinearShape()
        let result = await LinearReader.read(shape: &shape, post: server.post)
        XCTAssertEqual(result, .changed("it refused the request"))
        XCTAssertEqual(shape.line, "3 tools [CreateIssue GetCurrentUser ListIssues]; ListIssues has view; initialize: json, result []; "
            + "GetCurrentUser: json, result [content isError], content 1: text [id name]; "
            + "ListIssues with fields: json, result [content structuredContent], content 1: text not json, structured [rows +3]; ListIssues: json, error -32602")
        var unknown = LinearShape()
        _ = await LinearReader.read(shape: &unknown, post: FakeLinear(tools: #"{"error":{"code":-32600,"message":"Private title 7"}}"#, calls: [:]).post)
        XCTAssertEqual(unknown.line, "0 tools []; no ListIssues; initialize: json, result []; tools/list: json, error -32600")
    }

    func testAFailureIsNeverAnEmptyList() async {
        // Linear changed: no tool this version knows, or an answer it cannot read.
        for (tools, calls) in [(#"{"result":{"tools":[{"name":"FindIssues"}]}}"#, [:]),
                               (FakeLinear.newTools, ["GetCurrentUser": [FakeLinear.me], "ListIssues": [FakeLinear.text(#"{"rows":[]}"#), FakeLinear.text(#"{"rows":[]}"#)]])] as [(String, [String: [String]])] {
            guard case .changed = await LinearReader.read(post: FakeLinear(tools: tools, calls: calls).post) else { return XCTFail("changed, not a list") }
        }
        // The sign-in is over.
        let ended = FakeLinear(tools: "", calls: [:]); ended.fail = LinearAnswer(problem: "expired", signInEnded: true)
        let endedResult = await LinearReader.read(post: ended.post)
        XCTAssertEqual(endedResult, .signInEnded("expired"))
        // A server error on a later page: not the first page passed off as everything.
        let broken = FakeLinear(tools: FakeLinear.newTools, calls: ["GetCurrentUser": [FakeLinear.me]]); broken.failTool = "ListIssues"
        let brokenResult = await LinearReader.read(post: broken.post)
        XCTAssertEqual(brokenResult, .failed("HTTP 500"))
        // None of them replaces the last good list; a real empty list does.
        let kept = LinearLastGood(at: 100, total: 1, issues: [LinearIssue(identifier: "ENG-1", title: "t", url: "")])
        for result in [endedResult, brokenResult, .changed("x")] { XCTAssertEqual(LinearLastGood.after(result, previous: kept, now: 200), kept) }
        XCTAssertEqual(LinearLastGood.after(.issues([], total: 0), previous: kept, now: 200), LinearLastGood(at: 200, total: 0, issues: []))
    }

    /// The list is written when it changed, and otherwise once an hour for its time.
    func testAnUnchangedListIsNotWrittenAgain() {
        let list = [LinearIssue(identifier: "ENG-1", title: "t", url: ""), LinearIssue(identifier: "ENG-2", title: "u", url: "")]
        let saved = LinearLastGood(at: 1000, total: 2, issues: list)
        XCTAssertTrue(saved.isWorthSaving(over: nil))
        XCTAssertFalse(LinearLastGood(at: 1030, total: 2, issues: list).isWorthSaving(over: saved))
        XCTAssertFalse(LinearLastGood(at: 1000 + 3599, total: 2, issues: list).isWorthSaving(over: saved))
        XCTAssertTrue(LinearLastGood(at: 1000 + 3600, total: 2, issues: list).isWorthSaving(over: saved))
        XCTAssertTrue(LinearLastGood(at: 1030, total: 3, issues: list).isWorthSaving(over: saved))
        XCTAssertTrue(LinearLastGood(at: 1030, total: 2, issues: list.reversed()).isWorthSaving(over: saved))
        XCTAssertTrue(LinearLastGood(at: 1030, total: 0, issues: []).isWorthSaving(over: saved))
        // An hour of reads every 30 seconds: one write, where each read used to be one.
        var file: LinearLastGood?, writes = 0
        for t in stride(from: 0.0, to: 3600, by: 30) {
            let read = LinearLastGood(at: t, total: 2, issues: list)
            if read.isWorthSaving(over: file) { file = read; writes += 1 }
        }
        XCTAssertEqual(writes, 1)
    }

    /// Only reads can be sent: the closed list of tools is exactly these, and a whole read sends nothing else,
    /// even when the server offers tools that change things.
    func testOnlyReadToolsCanBeCalled() async {
        XCTAssertEqual(Set(LinearOAuth.Tool.allCases.map(\.rawValue)), ["ListIssues", "GetCurrentUser", "list_issues"])
        let new = FakeLinear(tools: FakeLinear.newTools, calls: ["GetCurrentUser": [FakeLinear.me], "ListIssues": [FakeLinear.issues(0..<1, total: 1)]])
        let old = FakeLinear(tools: FakeLinear.oldTools, calls: ["list_issues": [FakeLinear.issues(0..<1, total: 1)]])
        _ = await LinearReader.read(post: new.post)
        _ = await LinearReader.read(post: old.post)
        XCTAssertEqual(new.calls.map(\.name), ["GetCurrentUser", "ListIssues"])
        XCTAssertEqual(old.calls.map(\.name), ["list_issues"])
        XCTAssertTrue((new.bodies + old.bodies).allSatisfy { ["initialize", "notifications/initialized", "tools/list", "tools/call"].contains($0["method"] as? String ?? "") })
    }

    func testAsksForReadOnlyAndSaysWhenMoreWasGranted() throws {
        XCTAssertEqual(LinearOAuth.scopes, ["read"])
        let url = try XCTUnwrap(LinearOAuth.authorizeURL(clientId: "c", redirect: "http://127.0.0.1:8000/cb", state: "s", challenge: "h"))
        let scope = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "scope" }.map(\.value)
        XCTAssertEqual(scope, ["read"])
        XCTAssertEqual(LinearOAuth.beyondRead(["read"]), [])
        XCTAssertEqual(LinearOAuth.beyondRead(["read", "write", "issues:create"]), ["write", "issues:create"])
    }

    func testStatusNames() {
        XCTAssertEqual(LinearStateKind.of(type: nil, name: "Not Started"), .unstarted)
        XCTAssertEqual(LinearStateKind.of(type: nil, name: "In Review"), .started)
        XCTAssertEqual(LinearIssues.issue(from: ["identifier": "ENG-1", "title": "t", "priority": "Urgent"])?.priority, 1)
        XCTAssertEqual(LinearIssues.issue(from: ["identifier": "ENG-1", "title": "t", "priority": "No priority"])?.priority, 0)
    }
}
