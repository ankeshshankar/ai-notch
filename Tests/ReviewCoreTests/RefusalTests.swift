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

    func testOneRefusedCallDoesNotLockApproveWhenEveryFileWasRead() {
        let out = output()
        XCTAssertEqual(out.denied, ["Bash"])
        XCTAssertEqual(out.deniedDetail, ["Bash python3 -I -c"], "the call is named, never its arguments")

        let allRead = record(coverage: #"{"files":12,"read":12,"unread":[]}"#)
        XCTAssertTrue(ReviewGate.check(.approve, record: allRead, currentHead: head, pipeline: .green).isAllowed)
        XCTAssertEqual(allRead.refusalText, "Refused: Bash python3 -I -c. No file was left unread.")

        let unread = record(coverage: #"{"files":12,"read":10,"unread":["a.ts","b.ts"]}"#)
        XCTAssertFalse(ReviewGate.check(.approve, record: unread, currentHead: head, pipeline: .green).isAllowed)
        XCTAssertEqual(unread.refusalText, "Refused: Bash python3 -I -c. 2 files were not read.")

        // No coverage: the plain approve stays off, but "Approve anyway" is offered and names the refusal.
        let unknown = record(coverage: nil)
        XCTAssertFalse(ReviewGate.check(.approve, record: unknown, currentHead: head, pipeline: .green).isAllowed)
        var replies = RepliesFile()
        replies.myRoots = []
        replies.resolvedOnBitbucket = []
        let override = ReviewGate.checkOverride(cards: [], replies: replies, record: unknown, currentHead: head, pipeline: .green)
        XCTAssertTrue(override.isAvailable)
        XCTAssertTrue(override.info?.lines.contains("Refused: Bash python3 -I -c. The run did not say whether every file was read.") == true)
    }

    func testARefusedCallNameNeverCarriesAValue() {
        XCTAssertEqual(Refusal.describe(tool: "Bash", input: ["command": "curl -s -H 'X: y' https://example.com"]), "Bash curl -s -H")
        XCTAssertEqual(Refusal.describe(tool: "Bash", input: ["command": "TOKEN=abc curl https://example.com"]), "Bash")
        XCTAssertEqual(Refusal.describe(tool: "Bash", input: ["command": "git --token=abc log"]), "Bash git")
        XCTAssertEqual(Refusal.describe(tool: "Read", input: ["file_path": "/scratch/deep/file.ts"]), "Read file.ts")
    }
}
