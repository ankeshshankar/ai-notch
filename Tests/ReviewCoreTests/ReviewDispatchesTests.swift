import XCTest
@testable import ReviewCore

final class ReviewDispatchesTests: XCTestCase {
    private func make() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dispatches-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func lens(_ paths: [String]) -> String {
        "AREA: x\nFILES:\n" + paths.map { "- \($0) — nothing found — checked: it\n" }.joined() + "FINDINGS:\nTRACE: none\n"
    }

    /// 24 files in 3 ledger chunks, every area on every chunk; the lead sent data twice (chunks 1+2, then 3) and correctness once.
    private func phantomRun(_ url: URL) {
        ReviewProgressFixture.writeFull(.listed, to: url)
        let files = ReviewProgressFixture.filePaths()
        // The ledger lists data on chunk 1 only; make it name it on all three, so it implies "Data 3".
        let rows = files.enumerated().map { i, path in
            #"{"path":"\#(path)","added":1,"removed":0,"tags":[],"chunk":\#(i / 8 + 1),"reviewers":["data","correctness"],"read":false,"findings":[]}"#
        }
        ReviewProgressFixture.put(#"{"files":[\#(rows.joined(separator: ","))]}"#, "ledger.json", url)
        func list(_ r: Range<Int>) -> String { files[r].map { "\"\($0)\"" }.joined(separator: ",") }
        ReviewProgressFixture.put(#"""
        {"dispatches":[
        {"area":"data","chunk":1,"of":2,"report":"lens-data-1.md","files":[\#(list(0..<16))]},
        {"area":"data","chunk":2,"of":2,"report":"lens-data-2.md","files":[\#(list(16..<24))]},
        {"area":"correctness","chunk":1,"of":1,"report":"lens-correctness-1.md","files":[\#(list(0..<24))]}]}
        """#, "dispatches.json", url)
    }

    func testCardsMatchTheFileWithNoPhantomFromTheLedger() throws {
        let url = make(); defer { try? FileManager.default.removeItem(at: url) }
        phantomRun(url)
        let files = ReviewProgressFixture.filePaths()
        ReviewProgressFixture.put(lens(Array(files[0..<16])), "lens-data-1.md", url)
        let p = ReviewProgress.read(folder: url, kind: .full, activity: ReviewActivity(tool: "Read", agentsRunning: 1))
        XCTAssertEqual(p.reviewers.map(\.shortTitle), ["Data 1", "Data 2", "Correctness"])
        XCTAssertEqual(p.reviewers.map(\.title), ["Data 1 of 2", "Data 2 of 2", "Correctness"])
        XCTAssertEqual(p.reviewers.map(\.state), [.done, .running, .waiting])
        XCTAssertEqual(p.reviewers.map(\.filesGiven), [16, 8, 24])
        XCTAssertEqual(p.filesReported, 16)
        XCTAssertEqual(p.fileMap.first?.reportedBy, ["Data 1"])
    }

    func testARetryReportCountsTowardsItsParentCard() {
        let url = make(); defer { try? FileManager.default.removeItem(at: url) }
        phantomRun(url)
        let files = ReviewProgressFixture.filePaths()
        ReviewProgressFixture.put(#"""
        {"dispatches":[
        {"area":"data","chunk":1,"of":2,"report":"lens-data-1.md","files":["\#(files[0])"]},
        {"area":"data","chunk":2,"of":2,"report":"lens-data-2.md","files":["\#(files[20])"]},
        {"area":"data","chunk":2,"of":2,"report":"lens-data-2b.md","retry":true,"files":["\#(files[20])"]}]}
        """#, "dispatches.json", url)
        ReviewProgressFixture.put(lens([files[0]]), "lens-data-1.md", url)
        ReviewProgressFixture.put("AREA: data\nFILES:\nFINDINGS:\n", "lens-data-2.md", url)
        var p = ReviewProgress.read(folder: url, kind: .full, activity: ReviewActivity(tool: "Read", agentsRunning: 1))
        XCTAssertEqual(p.reviewers.count, 2, "a retry is no card of its own")
        XCTAssertEqual(p.reviewers[1].pass, 2)
        XCTAssertEqual(p.reviewers[1].state, .running, "the old report is not the retry's")
        ReviewProgressFixture.put(lens([files[20]]), "lens-data-2b.md", url)
        p = ReviewProgress.read(folder: url, kind: .full, activity: ReviewActivity(tool: "Read", agentsRunning: 0))
        XCTAssertEqual(p.reviewers.count, 2)
        XCTAssertEqual(p.reviewers.map(\.state), [.done, .done])
        XCTAssertEqual(p.reviewers[1].pass, 2)
    }

    func testAReviewerThatNeverReportedIsNotRunOnceTheFinalCheckStarts() {
        let url = make(); defer { try? FileManager.default.removeItem(at: url) }
        phantomRun(url)
        ReviewProgressFixture.put(lens(Array(ReviewProgressFixture.filePaths()[0..<16])), "lens-data-1.md", url)
        ReviewProgressFixture.put("F1\nGATE: READY", "review.md", url)
        let p = ReviewProgress.read(folder: url, kind: .full, activity: ReviewActivity(tool: nil, agentsRunning: 0))
        XCTAssertEqual(p.reviewers.map(\.state), [.done, .skipped, .skipped])
    }

    func testAnInvalidFileFallsBackToTheLedger() {
        for bad in ["{not json", #"{"dispatches":[]}"#, #"{"dispatches":[{"area":"data"}]}"#, #"{"other":1}"#] {
            let url = make(); defer { try? FileManager.default.removeItem(at: url) }
            ReviewProgressFixture.writeFull(.halfDone, to: url)
            ReviewProgressFixture.put(bad, "dispatches.json", url)
            let p = ReviewProgress.read(folder: url, kind: .full, activity: ReviewActivity(tool: "Read", agentsRunning: 3))
            XCTAssertEqual(p.reviewers.count, 9, "the nine ledger dispatches for: \(bad)")
            XCTAssertEqual(p.reviewers[0].title, "Security 1 of 3")
        }
    }

    func testAMissingFileFallsBackToTheLedger() {
        let url = make(); defer { try? FileManager.default.removeItem(at: url) }
        ReviewProgressFixture.writeFull(.halfDone, to: url)
        XCTAssertNil(ReviewProgress.dispatchPlan(url))
        XCTAssertEqual(ReviewProgress.read(folder: url, kind: .full, activity: nil).reviewers.count, 9)
    }

    func testThePreviewScenarioHasFewerCardsThanTheLedgerImplies() throws {
        let url = make(); defer { try? FileManager.default.removeItem(at: url) }
        let scenario = try XCTUnwrap(ReviewLiveFixture.named("dispatches"))
        ReviewLiveFixture.write(scenario, folder: url, transcriptDir: make(), now: Date().timeIntervalSince1970)
        XCTAssertNotNil(ReviewProgress.dispatchPlan(url))
        let p = ReviewProgress.read(folder: url, kind: .full, activity: nil)
        XCTAssertEqual(p.reviewers.map(\.shortTitle), ["Correctness 1", "Correctness 2", "Correctness 3", "Data 1", "Data 2", "Security"])
        XCTAssertEqual(p.reviewers.map(\.title).suffix(3), ["Data 1 of 2", "Data 2 of 2", "Security"])
    }
}
