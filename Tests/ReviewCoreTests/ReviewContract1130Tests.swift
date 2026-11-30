import XCTest
@testable import ReviewCore

/// The 2026-11-30 review contract: follow-up wording, no nit cap, severity label kept in bodies, the perf area.
final class ReviewContract1130Tests: XCTestCase {
    private let saved = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/AINotch/reviews/homes-api-app-3529-42432f024909")

    func testFollowUpPromptStatesTheNewRules() {
        let p = FollowUp.prompt(scratch: "/s", previousHead: "aaaaaaaaaaaaaaaa", newHead: "bbbbbbbbbbbbbbbb")
        for needed in ["scenario is closed", "rows already stored by v1, Manage, scripts", "A partial fix", "stays \"still_open\"",
                       "Review the fix diff itself as new code", "inside a lock or a transaction", "new cost on every request",
                       "new caller of a shared helper", "order of side effects on deletes", "worst outcome, never by the size of the fix",
                       "should be revoked but stays granted", "is blocking", "no limit on nits", "\"intentional\"",
                       "cites a line that prevents the scenario, a measurement or a spec or v1 source", "🔴|🟠|🟡|🟢 **Critical|High|Medium|Low — <title>**"] {
            XCTAssertTrue(p.contains(needed), "missing: \(needed)")
        }
        XCTAssertFalse(p.contains("no severity label"))
    }

    func testPromptOnTheSavedPR3529Inputs() throws {
        let input = saved.appendingPathComponent("followup-input.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: input.path), "saved review inputs not on this machine")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: input)) as? [String: Any])
        let prompt = FollowUp.prompt(scratch: saved.path, previousHead: object["previousHead"] as? String ?? "", newHead: object["newHead"] as? String ?? "")
        XCTAssertTrue(prompt.contains(saved.path))
        XCTAssertTrue(prompt.contains("a new caller of a shared helper"))
        XCTAssertEqual((object["cards"] as? [Any])?.count, 11, "every saved card is in the input, none cut")
    }

    func testNoNitCap() throws {
        let nits = (1...12).map { #"{"id":"c\#($0)","finding":"F\#($0)","severity":"nit","path":"src/a.ts","line":\#($0),"title":"t","body":"🟢 **Low — t\#($0)**\nBody."}"# }
        let cards = CommentParse.file(Data("[\(nits.joined(separator: ","))]".utf8))
        XCTAssertEqual(cards.count, 12)
        XCTAssertEqual(cards.first?.body, "🟢 **Low — t1**\nBody.", "the label is kept as written")
        let follow = #"{"verdict":"APPROVE","gate":"READY","reasons":[],"new":[\#(nits.joined(separator: ","))]}"#
        let result = try XCTUnwrap(FollowUp.parse(Data(follow.utf8)))
        XCTAssertEqual(result.newCards.count, 12)
        XCTAssertTrue(result.newCards.allSatisfy { $0.body.hasPrefix("🟢 **Low — ") })
        XCTAssertNil(GateFile.parse(Data(#"{"gate":"READY","pack":"x","reasons":[],"nitsNotShown":0}"#.utf8))?.nitsLine)
    }

    func testPerfAreaIsLabelledAndOrdered() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        ReviewProgressFixture.writeFull(.listed, to: url)
        ReviewProgressFixture.put(#"{"dispatches":[{"area":"security","chunk":1,"of":1},{"area":"perf","chunk":1,"of":1},{"area":"correctness","chunk":1,"of":1}]}"#, "dispatches.json", url)
        let p = ReviewProgress.read(folder: url, kind: .full, activity: ReviewActivity(tool: "Read", agentsRunning: 1))
        XCTAssertEqual(p.tiles.map(\.shortTitle), ["Correctness", "Performance", "Security"])
        XCTAssertEqual(LaneKind(area: "perf"), .perf)
    }
}
