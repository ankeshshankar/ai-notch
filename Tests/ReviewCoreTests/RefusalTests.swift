import XCTest
@testable import ReviewCore

/// A review whose one refused call was a helper script (shaped like a real run: every file was still read).
final class RefusalTests: XCTestCase {
    private let head = "abcdef123456"

    private func output() -> ReviewOutput {
        let json = #"""
        {"type":"result","is_error":false,"result":"VERDICT: APPROVE","total_cost_usd":1.2,"duration_ms":60000,"session_id":"s1",
         "permission_denials":[{"tool_name":"Bash","tool_use_id":"t1","tool_input":{"command":"python3 -I -c \"import json; print(json.load(open('/scratch/gate.json')))\"","description":"check"}},
                               {"tool_name":"Bash","tool_use_id":"t2","tool_input":{"command":"python3 -I -c \"print(2)\""}}]}
        """#
        return ReviewOutput.parse(Data(json.utf8))!
    }

    private func record(coverage: String?) -> ReviewRecord {
        let out = output()
        var r = ReviewRecord(key: "w/r/1", head: head, phase: .done, auto: false, queuedAt: 0)
        r.verdict = .approve
        r.findings = ReviewFindings()
        r.denied = out.denied
        r.deniedDetail = out.deniedDetail
        let cov = coverage.map { #","coverage":"# + $0 } ?? ""
        r.mergeGate = GateFile.parse(Data(#"{"gate":"READY","reasons":[]\#(cov)}"#.utf8))
        return r
    }

    func testARefusedCallIsNamedInTheConfirm() {
        let out = output()
        XCTAssertEqual(out.denied, ["Bash"])
        XCTAssertEqual(out.deniedDetail, ["Bash python3 -I -c"], "the call is named, never its arguments")
        let cases: [(String?, String)] = [(#"{"files":12,"read":12,"unread":[]}"#, "Refused: Bash python3 -I -c. No file was left unread."),
                                          (#"{"files":12,"read":10,"unread":["a.ts","b.ts"]}"#, "Refused: Bash python3 -I -c. 2 files were not read."),
                                          (nil, "Refused: Bash python3 -I -c. The run did not say whether every file was read.")]
        for (coverage, text) in cases {
            let r = record(coverage: coverage)
            XCTAssertEqual(r.refusalText, text)
            XCTAssertTrue(ReviewGate.check(.approve, record: r, currentHead: head, pipeline: .green).isAllowed)
            let facts = ConfirmFacts(action: .approve, record: r, currentHead: head, pipeline: PipelineFacts(state: .passed))
            XCTAssertTrue(facts.cautions.contains { $0.isWarning && $0.text == text }, text)
        }
    }

    func testARefusedCallNameNeverCarriesAValue() {
        XCTAssertEqual(Refusal.describe(tool: "Bash", input: ["command": "curl -s -H 'X: y' https://example.com"]), "Bash curl -s -H")
        XCTAssertEqual(Refusal.describe(tool: "Bash", input: ["command": "TOKEN=abc curl https://example.com"]), "Bash")
        XCTAssertEqual(Refusal.describe(tool: "Bash", input: ["command": "git --token=abc log"]), "Bash git")
        XCTAssertEqual(Refusal.describe(tool: "Read", input: ["file_path": "/scratch/deep/file.ts"]), "Read file.ts")
    }
}
