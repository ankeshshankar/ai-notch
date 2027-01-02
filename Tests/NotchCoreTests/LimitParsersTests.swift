import XCTest
@testable import NotchCore

/// The replies' real shapes, with made-up numbers and names.
final class LimitParsersTests: XCTestCase {
    private let now = 1_798_800_000.0

    private func json(_ text: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any] }
    private func good(_ result: Result<AccountReading, LimitFailure>, line: UInt = #line) -> AccountReading {
        switch result { case .success(let r): return r; case .failure(let f): XCTFail("failed: \(f)", line: line); return AccountReading() }
    }
    private func failure(_ result: Result<AccountReading, LimitFailure>) -> LimitFailure? { if case .failure(let f) = result { f } else { nil } }

    // MARK: Claude Code

    private let claude = #"""
    {"session":{},"subscription_type":"max","rate_limits_available":true,"rate_limits":{
      "five_hour":{"utilization":22,"utilization_precise":22.4,"resets_at":"2027-01-01T18:20:00.003518+00:00"},
      "seven_day":{"utilization":10,"resets_at":"2027-01-06T16:00:00+00:00","limit_dollars":null},
      "seven_day_opus":null,"extra_usage":{"is_enabled":false,"utilization":0},
      "limits":[
        {"kind":"weekly_all","group":"weekly","percent":10,"resets_at":"2027-01-06T16:00:00+00:00","scope":null,"is_active":true},
        {"kind":"weekly_scoped","group":"weekly","percent":1,"resets_at":"2027-01-06T16:00:00+00:00","scope":{"model":{"id":null,"display_name":"Fable"},"surface":null},"is_active":false,"scope_key":"fable"}]},
     "behaviors":null}
    """#

    func testClaudeWindowsAndModelLimits() {
        let r = good(ClaudeLimits.parse(json(claude), account: ["email": "sam@example.com", "subscriptionType": "max"], organization: "org-1", at: now))
        XCTAssertEqual(r.windows.map(\.id), ["session", "week", "model-fable"])
        XCTAssertEqual(r.windows.map(\.used), [22, 10, 1])
        XCTAssertEqual(r.windows.map(\.kind), [.session, .weekly, .model])
        XCTAssertEqual(r.windows[0].resetsAt, 1_798_827_600)
        XCTAssertEqual(r.plan, "max"); XCTAssertEqual(r.email, "sam@example.com")
        XCTAssertNotNil(r.workspace); XCTAssertNotEqual(r.workspace, "org-1", "the id itself is not kept")
        XCTAssertEqual(r.toolLimits?.fiveHour?.usedPercent, 22); XCTAssertEqual(r.toolLimits?.weekly?.minutes, 10080)
    }

    func testClaudeNullFiveHourIsNoRow() {
        var reply = json(claude)
        var rates = reply["rate_limits"] as! [String: Any]
        rates["five_hour"] = NSNull()
        reply["rate_limits"] = rates
        let r = good(ClaudeLimits.parse(reply, account: nil, organization: nil, at: now))
        XCTAssertEqual(r.windows.map(\.id), ["week", "model-fable"], "no 5-hour window, not one at 0%")
        XCTAssertNil(r.toolLimits?.fiveHour); XCTAssertNil(r.email)
    }

    func testClaudeModelScopedIsTheFallback() {
        let r = good(ClaudeLimits.parse(json(#"{"subscription_type":"pro","rate_limits":{"five_hour":{"utilization":null},"seven_day":{"utilization":50,"resets_at":null},"model_scoped":[{"display_name":"Opus","utilization":81,"resets_at":"2027-01-06T16:00:00Z"},{"display_name":"Sonnet","utilization":null}]}}"#), account: nil, organization: nil, at: now))
        XCTAssertEqual(r.windows.map(\.id), ["week", "model-opus"])
        XCTAssertEqual(r.windows[1].label, "Opus week")
    }

    func testClaudeWithoutLimits() {
        XCTAssertEqual(failure(ClaudeLimits.parse(json(#"{"rate_limits_available":false,"rate_limits":null}"#), account: nil, organization: nil, at: now)), .noLimits)
        XCTAssertEqual(failure(ClaudeLimits.parse([:], account: nil, organization: nil, at: now)), .unreadable)
    }

    /// A plan, and no numbers with it: Claude Code could not get them just then. That is not an account without limits.
    func testClaudeLimitsThatCouldNotBeReadKeepTheLastOnes() {
        for reply in [#"{"subscription_type":"max","rate_limits_available":true,"rate_limits":null}"#, #"{"subscription_type":"max","rate_limits":null}"#,
                      #"{"subscription_type":"max","rate_limits_available":true,"rate_limits":{"five_hour":null,"seven_day":null}}"#] {
            let result = failure(ClaudeLimits.parse(json(reply), account: nil, organization: nil, at: now))
            XCTAssertEqual(result, .unreadable, reply)
            let before = AccountReading(windows: [ClaudeLimits.week(10, now + 99)], at: now - 300, plan: "max")
            let after = AccountReading.failed(result ?? .noLimits, at: now, before: before)
            XCTAssertEqual(after.windows, before.windows, "the good numbers stay"); XCTAssertEqual(after.at, before.at)
        }
    }

    // MARK: Codex

    private let account = #"{"account":{"type":"chatgpt","email":"sam@example.com","planType":"plus","workspaceName":null},"requiresOpenaiAuth":true,"workspaceRouting":{"chatgptAccountId":"ws-made-up"}}"#

    private func codex(_ limits: String, account: String? = nil) -> Result<AccountReading, LimitFailure> {
        CodexLimits.parse(account: json(account ?? self.account), limits: json(limits), at: now)
    }

    func testCodexMainLimitOnly() {
        let r = good(codex(#"""
        {"rateLimits":{"limitId":"codex_model_x","primary":{"usedPercent":99,"windowDurationMins":300,"resetsAt":1798827574}},
         "rateLimitsByLimitId":{
           "codex_model_x":{"limitId":"codex_model_x","primary":{"usedPercent":99,"windowDurationMins":300,"resetsAt":1798827574}},
           "codex":{"limitId":"codex","planType":"plus","primary":{"usedPercent":16,"windowDurationMins":300,"resetsAt":1798827574},
                    "secondary":{"usedPercent":2,"windowDurationMins":10080,"resetsAt":1799414374},"individualLimit":null}}}
        """#))
        XCTAssertEqual(r.windows.map(\.id), ["session", "week"]); XCTAssertEqual(r.windows.map(\.used), [16, 2])
        XCTAssertEqual(r.windows.map(\.label), ["5-hour", "Week"])
        XCTAssertEqual(r.plan, "plus"); XCTAssertEqual(r.email, "sam@example.com"); XCTAssertNotEqual(r.workspace, "ws-made-up")
    }

    func testCodexUnknownLimitIdIsNeverTheAccounts() {
        XCTAssertEqual(failure(codex(#"{"rateLimits":{"limitId":"codex_model_x","primary":{"usedPercent":99,"windowDurationMins":300}},"rateLimitsByLimitId":{"codex_model_x":{"primary":{"usedPercent":99}}}}"#)), .noLimits)
        XCTAssertEqual(good(codex(#"{"rateLimits":{"primary":{"usedPercent":7,"windowDurationMins":300}}}"#)).windows.map(\.used), [7], "an old reply names no limit")
        XCTAssertEqual(failure(codex(#"{}"#)), .unreadable)
    }

    func testCodexByLengthNotByPlace() {
        let r = good(codex(#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":40,"windowDurationMins":10080,"resetsAt":1799414374}}}"#))
        XCTAssertEqual(r.windows.map(\.kind), [.weekly], "a weekly limit alone comes as primary")
    }

    func testCodexMonthlyPlanAndCredit() {
        let free = #"{"account":{"type":"chatgpt","email":"sam@example.com","planType":"free"}}"#
        let r = good(codex(#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":61,"windowDurationMins":null,"resetsAt":1799414374}}}"#, account: free))
        XCTAssertEqual(r.windows.map(\.kind), [.monthly], "free and go count by the month")
        XCTAssertEqual(good(codex(#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":61},"secondary":{"usedPercent":9}}}"#)).windows.map(\.kind), [.session, .weekly])
        XCTAssertEqual(good(codex(#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":5,"windowDurationMins":43200}}}"#)).windows.map(\.label), ["Month"])
        let credit = good(codex(#"{"rateLimits":{"limitId":"codex","primary":null,"individualLimit":{"limit":"100","used":"25","remainingPercent":75,"resetsAt":1799414374}}}"#))
        XCTAssertEqual(credit.windows.map(\.label), ["Monthly credit limit"]); XCTAssertEqual(credit.windows.map(\.used), [25])
    }

    func testCodexSignIn() {
        XCTAssertEqual(failure(codex("{}", account: #"{"account":null,"requiresOpenaiAuth":true}"#)), .signedOut)
        XCTAssertEqual(failure(codex("{}", account: #"{"account":{"type":"apiKey"},"requiresOpenaiAuth":true}"#)), .apiKey)
    }

    /// Without a sign-in Codex refuses the limits, and mostly before it answers who is signed in.
    func testCodexRefusalWaitsForTheAccount() {
        let good = #"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":16,"windowDurationMins":300}}}"#
        func both(_ who: String, _ limits: String?, limitsFirst: Bool) -> Result<AccountReading, LimitFailure>? {
            var answers = CodexAnswers()
            let steps: [(String, [String: Any]?)] = [("account/rateLimits/read", limits.map(json)), ("account/read", json(who))]
            for (method, result) in limitsFirst ? steps : steps.reversed() { if let done = answers.take(method, result, at: now) { return done } }
            return nil
        }
        for limitsFirst in [true, false] {
            XCTAssertEqual(both(#"{"account":null,"requiresOpenaiAuth":true}"#, nil, limitsFirst: limitsFirst).flatMap(failure), .signedOut)
            XCTAssertEqual(both(#"{"account":{"type":"apiKey"}}"#, nil, limitsFirst: limitsFirst).flatMap(failure), .apiKey)
            XCTAssertEqual(both(account, nil, limitsFirst: limitsFirst).flatMap(failure), .offline, "signed in, and refused")
            XCTAssertEqual(both(account, good, limitsFirst: limitsFirst).map { self.good($0).windows.map(\.used) }, [16])
        }
        var answers = CodexAnswers()
        XCTAssertNil(answers.take("account/rateLimits/read", nil, at: now), "a refusal alone is no answer: the time limit ends it")
        XCTAssertEqual(answers.take("account/read", nil, at: now).flatMap(failure), .unreadable)
    }

    func testCodexLogEvent() {
        let r = CodexLimits.fromLog(json(#"{"type":"token_count","rate_limits":{"limit_id":"codex","plan_type":"prolite","primary":{"used_percent":100.0,"window_minutes":10080,"resets_in_seconds":3600},"secondary":null}}"#), at: now)!
        XCTAssertEqual(r.source, .log); XCTAssertEqual(r.at, now); XCTAssertEqual(r.plan, "prolite")
        XCTAssertEqual(r.windows, [AccountWindow(id: "week", label: "Week", kind: .weekly, used: 100, resetsAt: now + 3600, minutes: 10080)])
        XCTAssertNil(CodexLimits.fromLog(json(#"{"rate_limits":{"limit_id":"codex_model_x","primary":{"used_percent":1}}}"#), at: now))
        XCTAssertNil(CodexLimits.fromLog(json(#"{"rate_limits":null}"#), at: now))
    }

    // MARK: Cursor

    private func cursor(_ text: String) -> Result<AccountReading, LimitFailure> { CursorLimits.parse(Data(text.utf8), at: now) }

    func testCursorPercentages() {
        // Connect writes an int64 as text; a number is read too.
        let r = good(cursor(#"{"billingCycleStart":"1797724800000","billingCycleEnd":1800403200000,"planUsage":{"totalSpend":1200,"limit":2000,"totalPercentUsed":60.4,"autoPercentUsed":12,"apiPercentUsed":91}}"#))
        XCTAssertEqual(r.windows.map(\.label), ["Overall", "Cursor models", "Other models"]); XCTAssertEqual(r.windows.map(\.used), [60.4, 12, 91])
        XCTAssertEqual(Set(r.windows.map(\.resetsAt)), [1_800_403_200]); XCTAssertEqual(r.windows[0].minutes, 31 * 1440)
        XCTAssertEqual(good(cursor(#"{"billingCycleEnd":"1800403200000","planUsage":{"totalPercentUsed":0}}"#)).windows.map(\.id), ["total"])
    }

    func testCursorWithoutPlanUsage() {
        XCTAssertEqual(failure(cursor(#"{"billingCycleStart":"1797724800000","billingCycleEnd":"1800403200000","spendLimitUsage":{}}"#)), .noPercent)
        XCTAssertEqual(failure(cursor(#"{"billingCycleEnd":"1800403200000","planUsage":{"limit":2000}}"#)), .noPercent)
        XCTAssertEqual(failure(cursor("<html>")), .unreadable); XCTAssertEqual(failure(cursor("{}")), .unreadable)
    }

    func testCursorToken() {
        XCTAssertEqual(CursorLimits.token(Data(#"{"accessToken":"made-up","refreshToken":"x"}"#.utf8)), "made-up")
        XCTAssertNil(CursorLimits.token(Data(#"{"accessToken":""}"#.utf8))); XCTAssertNil(CursorLimits.token(Data("no".utf8)))
    }

    // MARK: Codex's hooks

    private func hook(_ event: String, _ trust: String, enabled: Bool = true, command: String = "'/Applications/AI Notch.app/Contents/MacOS/ai-notch-hook' codex") -> [String: Any] {
        ["eventName": event, "command": command, "enabled": enabled, "trustStatus": trust, "sourcePath": "/Users/sam/.codex/hooks.json"]
    }
    private func trust(_ hooks: [[String: Any]]) -> CodexTrust { CodexTrust.parse(["data": [["cwd": "/Users/sam", "hooks": hooks, "warnings": [], "errors": []]]]) }

    func testHookTrust() {
        XCTAssertEqual(trust([hook("sessionStart", "trusted"), hook("stop", "managed")]), .connected)
        XCTAssertEqual(trust([hook("sessionStart", "trusted"), hook("stop", "untrusted"), hook("preToolUse", "modified")]), .waiting(2, of: 3))
        XCTAssertEqual(trust([hook("sessionStart", "trusted"), hook("stop", "trusted", enabled: false)]), .waiting(1, of: 2), "turned off in Codex")
        XCTAssertEqual(trust([hook("stop", "something new")]), .waiting(1, of: 1), "a state we do not know is not a yes")
    }

    func testOtherHooksAreNotOurs() {
        let other = hook("postToolUse", "untrusted", command: "python3 /Users/sam/post-tool-call.py")
        XCTAssertEqual(trust([hook("stop", "trusted"), other]), .connected)
        XCTAssertEqual(trust([other]), .notConnected); XCTAssertEqual(trust([]), .notConnected)
        XCTAssertEqual(trust([hook("stop", "trusted", command: "/x/ai-notch-hook cursor")]), .notConnected)
        XCTAssertEqual(CodexTrust.parse(["error": "x"]), .couldNotAsk)
        let twice = ["data": [["hooks": [hook("stop", "trusted")]], ["hooks": [hook("stop", "untrusted")]]]]
        XCTAssertEqual(CodexTrust.parse(twice), .waiting(1, of: 1), "one hook listed for two folders is one")
    }
}
