import XCTest
@testable import BoardCore

final class PostHogOAuthTests: XCTestCase {
    func testPKCEChallengeMatchesRFCVector() {
        // RFC 7636 appendix B.
        XCTAssertEqual(PostHogOAuth.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testRandomIsUrlSafeAndFresh() {
        let a = PostHogOAuth.random(96), b = PostHogOAuth.random(96)
        XCTAssertNotEqual(a, b)
        XCTAssertGreaterThanOrEqual(a.count, 128)
        XCTAssertNil(a.rangeOfCharacter(from: CharacterSet(charactersIn: "+/=")))
    }

    func testRegistrationBodyIsAPublicLoopbackClient() throws {
        let body = try XCTUnwrap(PostHogOAuth.registrationBody(redirects: [PostHogOAuth.redirect(8000)]))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(object["token_endpoint_auth_method"] as? String, "none")
        XCTAssertEqual(object["redirect_uris"] as? [String], ["http://127.0.0.1:8000/oauth/callback"])
        XCTAssertEqual(object["grant_types"] as? [String], ["authorization_code", "refresh_token"])
        XCTAssertEqual(object["client_name"] as? String, "AI Notch")
    }

    func testScopesAreReadOnly() {
        XCTAssertEqual(PostHogOAuth.scopes, ["feature_flag:read", "openid", "project:read", "query:read"])
        XCTAssertFalse(PostHogOAuth.scopes.contains { $0.hasSuffix(":write") })
    }

    func testAuthorizeURLCarriesPKCEAndState() throws {
        let url = try XCTUnwrap(PostHogOAuth.authorizeURL(host: "https://us.posthog.com", clientId: "cid", redirect: PostHogOAuth.redirect(8080), state: "st", challenge: "ch"))
        let items = Dictionary(uniqueKeysWithValues: try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(url.host, "us.posthog.com")
        XCTAssertTrue(url.absoluteString.hasPrefix("https://us.posthog.com/oauth/authorize/?"))
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(items["code_challenge"], "ch")
        XCTAssertEqual(items["state"], "st")
        XCTAssertEqual(items["response_type"], "code")
        XCTAssertEqual(items["scope"], "feature_flag:read openid project:read query:read")
        XCTAssertEqual(items["redirect_uri"], "http://127.0.0.1:8080/oauth/callback")
    }

    func testParseRegistration() {
        let ok = Data(#"{"client_id":"abc","redirect_uris":["http://127.0.0.1:8000/oauth/callback"]}"#.utf8)
        XCTAssertEqual(try? PostHogOAuth.parseRegistration(status: 201, data: ok, redirects: []).get().clientId, "abc")
        let bad = PostHogOAuth.parseRegistration(status: 400, data: Data(#"{"error":"invalid_redirect_uri"}"#.utf8), redirects: [])
        if case .failure(.refused(let why)) = bad { XCTAssertTrue(why.contains("invalid_redirect_uri")) } else { XCTFail("refused expected") }
        if case .failure(.transient) = PostHogOAuth.parseRegistration(status: 503, data: Data(), redirects: []) {} else { XCTFail("transient expected") }
    }

    func testParseTokenAndRefreshRotation() throws {
        let data = Data(#"{"access_token":"A1","refresh_token":"R2","expires_in":3600,"scope":"query:read openid"}"#.utf8)
        let issued = try PostHogOAuth.parseToken(status: 200, data: data).get()
        XCTAssertEqual(issued.refresh, "R2")
        XCTAssertEqual(issued.scopes, ["query:read", "openid"])
        let old = PostHogOAuth.Token(access: "A0", refresh: "R1", expiry: 100, scopes: [], clientId: "c", host: "https://us.posthog.com", redirectUris: [], signedInAt: 0)
        let next = PostHogOAuth.renewed(old, with: issued, now: 1000)
        XCTAssertEqual(next.access, "A1")
        XCTAssertEqual(next.refresh, "R2")
        XCTAssertEqual(next.expiry, 4600)
        // No new refresh token: the old one stays.
        let kept = PostHogOAuth.renewed(old, with: try PostHogOAuth.parseToken(status: 200, data: Data(#"{"access_token":"A9"}"#.utf8)).get(), now: 0)
        XCTAssertEqual(kept.refresh, "R1")
        XCTAssertEqual(kept.expiry, 3600)
    }

    func testTokenErrorsAreClassified() {
        func failure(_ status: Int, _ json: String) -> PostHogOAuth.Failure? {
            if case .failure(let f) = PostHogOAuth.parseToken(status: status, data: Data(json.utf8)) { return f }
            return nil
        }
        if case .invalidGrant = failure(400, #"{"error":"invalid_grant"}"#) {} else { XCTFail() }
        if case .invalidClient = failure(401, #"{"error":"invalid_client"}"#) {} else { XCTFail() }
        if case .transient = failure(500, "") {} else { XCTFail() }
        if case .refused = failure(403, #"{"error":"access_denied"}"#) {} else { XCTFail() }
        if case .transient = failure(200, "{}") {} else { XCTFail() }
    }

    func testRefreshDecisionAndForms() {
        let token = PostHogOAuth.Token(access: "A", refresh: "R", expiry: 1000, scopes: [], clientId: "c", host: "h", redirectUris: [], signedInAt: 0)
        XCTAssertFalse(token.needsRefresh(now: 600))
        XCTAssertTrue(token.needsRefresh(now: 700))
        XCTAssertTrue(token.needsRefresh(now: 2000))
        var gone = token; gone.access = ""
        XCTAssertTrue(gone.needsRefresh(now: 0))
        let form = String(decoding: PostHogOAuth.formBody(PostHogOAuth.refreshForm(clientId: "c", refresh: "a b+c")), as: UTF8.self)
        XCTAssertEqual(form, "grant_type=refresh_token&client_id=c&refresh_token=a%20b%2Bc")
        let code = String(decoding: PostHogOAuth.formBody(PostHogOAuth.codeForm(clientId: "c", code: "x", redirect: "http://127.0.0.1:8000/oauth/callback", verifier: "v")), as: UTF8.self)
        XCTAssertTrue(code.contains("code_verifier=v") && code.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A8000%2Foauth%2Fcallback"))
    }

    func testSignInWinsOverKeyAndEndedFallsBack() {
        let token = PostHogOAuth.Token(access: "A", refresh: "R", expiry: 1, scopes: [], clientId: "c", host: "h", redirectUris: [], signedInAt: 0)
        XCTAssertEqual(PostHogOAuth.source(token: token, key: "k"), .oauth)
        XCTAssertEqual(PostHogOAuth.source(token: nil, key: "k"), .personalKey)
        var ended = token; ended.ended = "gone"
        XCTAssertEqual(PostHogOAuth.source(token: ended, key: "k"), .personalKey)
        XCTAssertEqual(PostHogOAuth.source(token: ended, key: nil), .none)
        XCTAssertEqual(PostHogOAuth.source(token: nil, key: ""), .none)
    }
}

final class LinearOAuthTests: XCTestCase {
    func testScopeIsReadOnlyAndAuthorizeURL() throws {
        XCTAssertEqual(LinearOAuth.scopes, ["read"])
        let url = try XCTUnwrap(LinearOAuth.authorizeURL(clientId: "c", redirect: PostHogOAuth.redirect(8000), state: "s", challenge: "h"))
        XCTAssertTrue(url.absoluteString.hasPrefix("https://mcp.linear.app/authorize?"))
        XCTAssertTrue(url.absoluteString.contains("code_challenge_method=S256") && url.absoluteString.contains("scope=read"))
    }

    func testArgumentsFollowTheToolSchema() async {
        let schema = #"{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"x"},{"name":"list_issues","inputSchema":{"properties":{"assignee":{},"state":{},"limit":{}}}}]}}"#
        let server = FakeLinear(tools: schema, calls: ["list_issues": [FakeLinear.text(#"{"issues":[]}"#)]])
        _ = await LinearReader.read(post: server.post)
        let args = server.calls.first?.arguments
        XCTAssertEqual(args?["assignee"] as? String, "me")
        XCTAssertNil(args?["state"])
        XCTAssertEqual(args?["limit"] as? Int, 100)
        XCTAssertNil(args?["orderBy"])
        let none = FakeLinear(tools: #"{"result":{"tools":[{"name":"list_issues","inputSchema":{"properties":{}}}]}}"#, calls: [:])
        guard case .changed = await LinearReader.read(post: none.post) else { return XCTFail("no assignee: not a list it can ask for") }
        XCTAssertTrue(none.calls.isEmpty)
    }

    func testParseIssuesFromJSONAndEventStream() async {
        let inner = #"{\"issues\":[{\"identifier\":\"ENG-935\",\"title\":\"Orders\",\"url\":\"https://linear.app/a/issue/ENG-935\",\"gitBranchName\":\"feat/v\"}]}"#
        let json = Data(#"{"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"\#(inner)"}]}}"#.utf8)
        func read(_ answer: Data) async -> [LinearIssue]? {
            let server = FakeLinear(tools: FakeLinear.oldTools, calls: ["list_issues": [String(decoding: answer, as: UTF8.self)]])
            if case .issues(let list, _) = await LinearReader.read(post: server.post) { return list }
            return nil
        }
        let first = await read(json)
        XCTAssertEqual(first?.first?.branchName, "feat/v")
        let sse = Data(("event: message\ndata: " + String(decoding: json, as: UTF8.self) + "\n\n").utf8)
        let second = await read(sse)
        XCTAssertEqual(second?.first?.identifier, "ENG-935")
        let third = await read(Data(#"{"result":{"isError":true,"content":[]}}"#.utf8))
        XCTAssertNil(third)
    }
}
