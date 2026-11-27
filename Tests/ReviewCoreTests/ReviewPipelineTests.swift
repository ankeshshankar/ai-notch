import XCTest
@testable import ReviewCore

final class ReviewPipelineTests: XCTestCase {
    private var dirs: [URL] = []
    override func tearDown() { dirs.forEach { try? FileManager.default.removeItem(at: $0) }; dirs = [] }

    private func tmp() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        dirs.append(url)
        return url
    }

    /// Writes a fixture run and reads it back the way the app does.
    private func read(_ name: String) throws -> (run: ReviewPipelineFixture.Run, progress: ReviewProgress, start: Double, now: Double) {
        let run = try XCTUnwrap(ReviewPipelineFixture.run(name))
        let base = tmp()
        let folder = base.appendingPathComponent("run", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date().timeIntervalSince1970
        let start = now - run.elapsed
        let transcript = ReviewPipelineFixture.write(run, folder: folder, transcriptDir: base.appendingPathComponent("t", isDirectory: true), sessionName: "s", start: start)
        let live = ReviewLiveTracker().update(transcript: transcript, now: now)
        return (run, ReviewProgress.read(folder: folder, kind: .full, live: live, now: now), start, now)
    }

    func testNames() {
        XCTAssertEqual(PipelineNames.agentID(area: "correctness", chunk: 2), "COR-2")
        XCTAssertEqual(PipelineNames.agentID(area: "security", chunk: 1), "SEC-1")
        XCTAssertEqual(PipelineNames.agentID(area: "compat", chunk: 3), "CMP-3")
        XCTAssertEqual(PipelineNames.id(fromReviewer: "Security 2"), "SEC-2")
        XCTAssertEqual(PipelineNames.spot("src/payments/refund.service.ts", 2119), "refund.service.ts:2119")
        XCTAssertEqual(ReviewPipeline.clock(725), "12:05")
    }

    func testRunningPipeline() throws {
        let r = try read("pipeline")
        let p = ReviewPipeline.make(progress: r.progress, since: r.start)
        XCTAssertEqual(p.lanes.map(\.area), ["correctness", "security", "data", "compat"])
        XCTAssertEqual(p.agentsTotal, 10)
        XCTAssertEqual(p.agentsDone, 8)
        XCTAssertEqual(p.agents.filter { $0.state == .running }.map(\.id).sorted(), ["CMP-2", "SEC-3"])
        XCTAssertEqual(p.filesListed, r.run.paths.count)
        XCTAssertEqual(p.check.phase, .waiting)
        XCTAssertEqual(p.gate.phase, .waiting)
        XCTAssertNil(p.kept)
        XCTAssertFalse(p.finished)
        // Newest first; the run starts with "start" and "plan".
        XCTAssertEqual(p.events.last?.verb, .start)
        XCTAssertTrue(zip(p.events, p.events.dropFirst()).allSatisfy { $0.at >= $1.at })
        XCTAssertTrue(p.events.contains { $0.verb == .read && $0.isPath })
        // One bar per agent; running ones are open.
        XCTAssertEqual(p.bars.count, 10)
        XCTAssertEqual(p.bars.filter { $0.end == nil }.count, 2)
        // Each agent starts at its session's first line, not at the run's start.
        let starts = p.agents.compactMap(\.startedAt)
        XCTAssertEqual(starts.count, 10)
        XCTAssertGreaterThan(Set(starts.map { Int($0) }).count, 1)
    }

    func testFinishedPipeline() throws {
        let r = try read("pipeline-done")
        let p = ReviewPipeline.make(progress: r.progress, since: r.start, finishedAt: r.now, gate: .notReady)
        XCTAssertEqual(p.agentsDone, p.agentsTotal)
        XCTAssertEqual(p.check.phase, .done)
        XCTAssertEqual(p.kept?.kept, r.run.kept.count)
        XCTAssertEqual(r.progress.drops.count, r.run.drops.count)
        XCTAssertEqual(p.gate.phase, .failed)
        XCTAssertEqual(p.events.first?.verb, .gate)
        XCTAssertEqual(p.events.filter { $0.verb == .drop }.count, r.run.drops.count)
        XCTAssertEqual(p.events.filter { $0.verb == .keep }.count, r.run.kept.count)
        XCTAssertTrue(p.bars.contains { $0.isCheck && $0.end != nil })
        XCTAssertTrue(p.finished)
    }

    func testLargeRunHasEveryAgent() throws {
        let r = try read("pipeline-large")
        let p = ReviewPipeline.make(progress: r.progress, since: r.start)
        XCTAssertEqual(p.agentsTotal, 50)
        XCTAssertEqual(p.lanes.count, 6)
        XCTAssertEqual(p.agents.filter { $0.state == .failed }.count, 1)
    }

    func testDroppedParse() {
        let list = DroppedFinding.parse(Data(#"[{"reviewer":"Data 1","path":"src/a.ts","line":4,"title":"T","reason":"covered by a test"}]"#.utf8))
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.reason, "covered by a test")
        let wrapped = DroppedFinding.parse(Data(#"{"drops":[{"reviewer":"Security 2","finding":"F","why":"not in this change"}]}"#.utf8))
        XCTAssertEqual(wrapped.first?.title, "F")
        XCTAssertEqual(wrapped.first?.reason, "not in this change")
        XCTAssertTrue(DroppedFinding.parse(Data("nope".utf8)).isEmpty)
    }

    func testReportNote() {
        let report = """
        ## Findings
        - `src/payments/refund.service.ts:2119` — **Refund guard skips the refund.** It returns early.
          - The stored refund is never checked against the payment.
          - Fix: key the guard on the payment.
        - `src/other.ts:3` — **Other.**
        """
        let note = ReportNote.find(in: report, path: "src/payments/refund.service.ts", line: 2119)
        XCTAssertEqual(note?.title, "Refund guard skips the refund")
        XCTAssertEqual(note?.lines, ["It returns early.", "The stored refund is never checked against the payment."])
        XCTAssertEqual(note?.fix, "key the guard on the payment.")
        XCTAssertNil(ReportNote.find(in: report, path: "src/payments/refund.service.ts", line: 7))
    }

    func testLiveAgentFirstLineAndReads() throws {
        let r = try read("pipeline")
        let rows = r.progress.reviewers
        XCTAssertTrue(rows.allSatisfy { $0.startedAt != nil })
        XCTAssertTrue(rows.contains { !$0.reads.isEmpty })
        for row in rows { XCTAssertTrue(zip(row.reads, row.reads.dropFirst()).allSatisfy { $0.at <= $1.at }) }
    }
}
