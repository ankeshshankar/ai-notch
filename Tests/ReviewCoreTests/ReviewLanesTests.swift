import XCTest
@testable import ReviewCore

final class ReviewLanesTests: XCTestCase {
    private var dirs: [URL] = []
    override func tearDown() { dirs.forEach { try? FileManager.default.removeItem(at: $0) }; dirs = [] }

    private let now: Double = 1_800_000_000

    private func tmp() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lanes-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        dirs.append(url)
        return url
    }

    private func read(_ s: ReviewLiveFixture.Scenario) -> ReviewProgress {
        let folder = tmp().appendingPathComponent("review"), dir = tmp()
        let transcript = ReviewLiveFixture.write(s, folder: folder, transcriptDir: dir, now: now)
        let live = ReviewLiveTracker().update(transcript: transcript, now: now)
        return ReviewProgress.read(folder: folder, kind: .full, activity: nil, live: live, now: now)
    }

    // MARK: buckets

    func testBucketsAreFixedToTheClock() {
        let b = LaneBuckets.make([100, 99, 96, 94, 10, 0, 101], now: 100, bucket: 5)
        XCTAssertEqual(b.counts.count, 60)
        XCTAssertEqual(b.counts.last, 1, "100 is in the slice 100–105 that now is in")
        XCTAssertEqual(b.counts[58], 2, "95–100 holds 99 and 96")
        XCTAssertEqual(b.counts[57], 1, "94 is in 90–95")
        XCTAssertEqual(b.total, 6, "a step after now is left out")
        XCTAssertEqual(b.phase, 0)
        let later = LaneBuckets.make([100, 99, 96, 94], now: 103, bucket: 5)
        XCTAssertEqual(Array(later.counts.suffix(3)), [1, 2, 1], "the same slices three seconds on")
        XCTAssertEqual(later.phase, 0.6, accuracy: 1e-9)
        XCTAssertEqual(LaneBuckets.make([100, -300], now: 100, bucket: 5).total, 1, "older than five minutes is left out")
        XCTAssertEqual(LaneBuckets.make([], now: 100).counts.count, 30, "ten-second slices by default")
    }

    func testBarsScrollLeftAndTheNewestSlidesIn() {
        let w = 590.0
        XCTAssertEqual(LaneBuckets.x(index: 59, count: 60, width: w, phase: 0), w, "a fresh slice starts at the right edge")
        XCTAssertEqual(LaneBuckets.x(index: 59, count: 60, width: w, phase: 1), w - 10, accuracy: 1e-9)
        XCTAssertLessThan(LaneBuckets.x(index: 0, count: 60, width: w, phase: 0.5), 0, "the oldest is clipped on the left")
    }

    func testTheBarCountFollowsTheWidthAndAlwaysCoversFiveMinutes() {
        XCTAssertEqual(LaneBuckets.slices(width: 1100), 40, "a wide strip is capped")
        XCTAssertEqual(LaneBuckets.slices(width: 470), 33)
        XCTAssertEqual(LaneBuckets.slices(width: 120), 20, "a narrow strip keeps a floor")
        XCTAssertEqual(LaneBuckets.slices(width: 0), 20)
        let wide = LaneBuckets.make([300, 299, 6, 1], now: 300, slices: 60)
        XCTAssertEqual(wide.counts.count, 60)
        XCTAssertEqual(wide.total, 3, "five-second slices reach back five minutes and no further")
        let young = LaneBuckets.make([295, 299], now: 300, slices: 40)
        XCTAssertEqual(young.counts.count, 40, "a young lane still spans the strip")
        XCTAssertEqual(young.counts.dropLast(2).allSatisfy { $0 == 0 }, true, "empty slices on the left")
    }

    func testBarsScaleToTheirOwnLaneOnASquareRootCurve() {
        XCTAssertEqual(LaneBuckets.level(0, top: 3), 0)
        XCTAssertEqual(LaneBuckets.level(3, top: 3), 1)
        XCTAssertEqual(LaneBuckets.level(9, top: 3), 1, "never above full height")
        XCTAssertGreaterThan(LaneBuckets.level(1, top: 9), 0.3, "one step stays clearly visible next to a busy slice")
        XCTAssertEqual(LaneBuckets.level(1, top: 4), 0.5, accuracy: 1e-9)
        let lone = LaneBuckets.make([299], now: 300, slices: 30)
        XCTAssertEqual(lone.scaleTop, LaneBuckets.scaleFloor, "a lone step is not scaled to a spike")
        XCTAssertLessThan(LaneBuckets.level(1, top: lone.scaleTop), 0.6)
        let busy = LaneBuckets.make([Double](repeating: 299, count: 8), now: 300, slices: 30)
        XCTAssertEqual(busy.scaleTop, 8, "the busiest slice in view sets full height")
    }

    // MARK: text

    func testMiddleTruncation() {
        XCTAssertEqual(LaneText.middle("short", max: 10), "short")
        XCTAssertEqual(LaneText.middle("abcdefghij", max: 5), "ab…ij")
        XCTAssertEqual(LaneText.middle("abcdefghij", max: 6).count, 6)
        XCTAssertEqual(LaneText.middle("abc", max: 1), "…")
        XCTAssertEqual(LaneText.path("src/api/media/delete.ts", max: 40), "src/api/media/delete.ts")
        XCTAssertEqual(LaneText.path("src/api/media/delete.ts", max: 21), "src/…/media/delete.ts")
        XCTAssertEqual(LaneText.path("src/api/media/delete.ts", max: 16), "src/…/delete.ts")
        XCTAssertEqual(LaneText.path("src/api/media/a-very-long-file-name.ts", max: 12).count, 12, "the file name is cut last")
    }

    func testActionLines() {
        let paths: Set = ["src/api/media/delete.ts"]
        XCTAssertEqual(LaneText.line(LiveAction(.read, "/x/wt/src/api/media/delete.ts"), budget: 60, paths: paths), "Reading src/api/media/delete.ts")
        XCTAssertEqual(LaneText.line(LiveAction(.read, "/x/wt/src/api/media/delete.ts"), budget: 24, paths: paths), "Reading src/…/delete.ts")
        XCTAssertEqual(LaneText.line(LiveAction(.search, "removeProfilePhoto"), budget: 60, paths: paths), "Searching for \"removeProfilePhoto\"")
        XCTAssertEqual(LaneText.line(LiveAction(.run, "git diff"), budget: 60, paths: paths), "Running git diff")
        XCTAssertEqual(LaneText.line(LiveAction(.write, "/r/lens-data-2.md"), budget: 60, paths: paths), "Writing the report")
        XCTAssertEqual(LaneText.line(nil, budget: 60, paths: paths), "Working")
        XCTAssertLessThanOrEqual(LaneText.line(LiveAction(.search, String(repeating: "x", count: 200)), budget: 30, paths: paths).count, 30)
        XCTAssertEqual(LaneText.quiet(185), "quiet for 3m")
        XCTAssertEqual(LaneText.quiet(3720), "quiet for 1h 2m")
    }

    func testOnlyTheProgramOfACommandIsKept() {
        XCTAssertEqual(LiveWords.program("git -C /some/wt diff --stat main"), "git diff")
        XCTAssertEqual(LiveWords.program("/usr/bin/grep -n secret file"), "grep")
        XCTAssertEqual(LiveWords.program("git"), "git")
        XCTAssertNil(LiveWords.program(""))
        XCTAssertEqual(LiveWords.action(tool: "Grep", input: ["pattern": "a\nb", "path": "/x"]), LiveAction(.search, "a"))
        XCTAssertEqual(LiveWords.action(tool: "Bash", input: ["command": "curl -H token"]), LiveAction(.run, "curl"))
    }

    // MARK: lanes from a run

    func testLeadFirstThenWorkingReviewersInTileOrder() throws {
        let p = read(ReviewLiveFixture.named("small")!)
        let board = try XCTUnwrap(ReviewLaneBoard.make(p, now: now))
        XCTAssertEqual(board.lanes.map(\.title), ["Lead", "Data", "Tests"])
        XCTAssertEqual(board.lanes.map(\.kind), [.lead, .data, .tests])
        XCTAssertEqual(board.phase, .reviewers)
        XCTAssertEqual(board.headline, "2 reviewers and the lead are working")
        XCTAssertEqual(board.done.map(\.result), ["clean", "1 finding"])
        XCTAssertEqual(board.waiting, ["Compat", "Conventions"])
        XCTAssertTrue(board.lanes.allSatisfy { $0.steps > 0 && !$0.times.isEmpty }, "each lane has its own steps")
        XCTAssertEqual(board.lanes[0].line(budget: 60, paths: board.paths), "Running git log")
        XCTAssertTrue(board.lanes[1].line(budget: 60, paths: board.paths).hasPrefix("Reading src/module-1/unit-"), "a ledger path, not the full one")
        XCTAssertGreaterThan(board.stepsInWindow, 30)
        XCTAssertTrue(board.lanes.allSatisfy { $0.pulses(now: now) })
        XCTAssertNotEqual(LaneBuckets.make(board.lanes[1].times, now: now).counts, LaneBuckets.make(board.lanes[2].times, now: now).counts, "lanes differ")
    }

    func testEveryWorkingAgentGetsALane() throws {
        let p = read(ReviewLiveFixture.named("many")!)
        let board = try XCTUnwrap(ReviewLaneBoard.make(p, now: now))
        XCTAssertEqual(board.lanes.count, 9, "the lead and 8 reviewers")
        XCTAssertEqual(board.reviewersWorking, 8)
        XCTAssertFalse(board.compact)
    }

    func testTwentyWorkingAgentsGiveTwentyLanesInStableOrder() throws {
        let s = try XCTUnwrap(ReviewLiveFixture.named("manylanes"))
        let p = read(s)
        let board = try XCTUnwrap(ReviewLaneBoard.make(p, now: now))
        XCTAssertEqual(board.lanes.count, 16, "the lead, 14 reviewers and the final check")
        XCTAssertEqual(board.lanes.first?.kind, .lead)
        XCTAssertEqual(board.lanes.last?.kind, .finalCheck)
        let ids = board.lanes.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        // Areas in tile order, chunks ascending inside an area.
        let reviewers = board.lanes.dropFirst().dropLast()
        XCTAssertEqual(reviewers.map(\.id), p.tiles.filter { $0.state == .running }.map { "r-\($0.area)-\($0.chunk)" })
        XCTAssertEqual(ReviewLaneBoard.make(p, now: now + 7)?.lanes.map(\.id), ids, "the order does not move with the clock")
        XCTAssertTrue(board.compact)
        // 20 agents: the generic board shape.
        let twenty = (0..<20).map { ReviewLane(id: "r\($0)", kind: .tests, title: "T\($0)") }
        XCTAssertEqual(ReviewLaneBoard(phase: .reviewers, lanes: twenty, done: [], waiting: [], stepsInWindow: 0, reviewersWorking: 19, finalWorking: false, paths: []).lanes.count, 20)
    }

    func testTheCompactHeightStartsAboveTwelveLanes() {
        func lanes(_ n: Int) -> ReviewLaneBoard {
            ReviewLaneBoard(phase: .reviewers, lanes: (0..<n).map { ReviewLane(id: "r\($0)", kind: .tests, title: "T") }, done: [], waiting: [], stepsInWindow: 0, reviewersWorking: n, finalWorking: false, paths: [])
        }
        XCTAssertFalse(lanes(12).compact)
        XCTAssertTrue(lanes(13).compact)
        XCTAssertFalse(lanes(1).compact)
    }

    func testAQuietLaneStopsPulsing() throws {
        let p = read(ReviewLiveFixture.named("stalled")!)
        let board = try XCTUnwrap(ReviewLaneBoard.make(p, now: now))
        let reviewer = try XCTUnwrap(board.lanes.first { $0.kind == .correctness })
        XCTAssertNotNil(reviewer.quietFor(now: now))
        XCTAssertFalse(reviewer.pulses(now: now))
        XCTAssertEqual(reviewer.quietFor(now: now).map(LaneText.quiet), "quiet for 2m")
        var lane = ReviewLane(id: "x", kind: .tests, title: "Tests", lastAt: 100)
        XCTAssertNil(lane.quietFor(now: 159))
        XCTAssertEqual(lane.quietFor(now: 160), 60)
        lane.waitingOnOthers = true
        XCTAssertNil(lane.quietFor(now: 400), "waiting on others is not quiet")
        lane.waitingOnOthers = false; lane.working = false
        XCTAssertNil(lane.quietFor(now: 400), "an ended lane is not quiet")
    }

    func testTheStates() throws {
        let gather = try XCTUnwrap(ReviewLaneBoard.make(read(ReviewLiveFixture.named("gather")!), now: now))
        XCTAssertEqual(gather.phase, .gather)
        XCTAssertEqual(gather.lanes.map(\.kind), [.lead])
        XCTAssertEqual(gather.headline, "The lead is reading the PR")

        let final = try XCTUnwrap(ReviewLaneBoard.make(read(ReviewLiveFixture.named("final")!), now: now))
        XCTAssertEqual(final.phase, .finalCheck)
        XCTAssertEqual(final.lanes.map(\.kind), [.lead, .finalCheck])
        XCTAssertEqual(final.lanes[0].note, "Waiting for the final check")
        XCTAssertTrue(final.lanes[0].pulses(now: now), "the lead waiting on the final check is not quiet")
        XCTAssertEqual(final.done.count, 6)
        XCTAssertEqual(final.headline, "The final check and the lead are working")

        let closing = try XCTUnwrap(ReviewLaneBoard.make(read(ReviewLiveFixture.named("closing")!), now: now))
        XCTAssertEqual(closing.phase, .closing)
        XCTAssertEqual(closing.lanes.map(\.kind), [.lead])
        XCTAssertFalse(closing.lanes[0].working)
        XCTAssertEqual(closing.lanes[0].note, "Finished, closing")

        let stopped = try XCTUnwrap(ReviewLaneBoard.make(read(ReviewLiveFixture.named("failed")!), now: now, stopped: true))
        XCTAssertEqual(stopped.phase, .stopped)
        XCTAssertEqual(stopped.headline, "Stopped")

        // A follow-up: the main session alone.
        let dir = tmp(), folder = tmp()
        ReviewProgressFixture.writeFollowUp(started: true, to: folder)
        let live = ReviewLiveTracker().update(transcript: ReviewLiveFixture.writeLead(transcriptDir: dir, now: now), now: now)
        let follow = try XCTUnwrap(ReviewLaneBoard.make(ReviewProgress.read(folder: folder, kind: .followUp, live: live, now: now), now: now))
        XCTAssertEqual(follow.phase, .followUp)
        XCTAssertEqual(follow.lanes.map(\.kind), [.lead])
        XCTAssertTrue(follow.done.isEmpty && follow.waiting.isEmpty)
    }

    func testNoSessionFileNoLanes() {
        let url = tmp()
        ReviewProgressFixture.writeFull(.halfDone, to: url)
        XCTAssertNil(ReviewLaneBoard.make(ReviewProgress.read(folder: url, kind: .full), now: now))
    }

    func testKindsFromAreas() {
        XCTAssertEqual(LaneKind(area: "security"), .security)
        XCTAssertEqual(LaneKind(area: "lead"), .other, "an area never becomes the lead")
        XCTAssertEqual(LaneKind(area: "performance"), .other)
    }

    // MARK: final check, skipped reviewers, header

    func testTheStepBarFollowsTheFinalCheckEvenWithAReviewerNeverStarted() {
        let p = read(try! XCTUnwrap(ReviewLiveFixture.named("skipped")))
        XCTAssertEqual(p.current?.id, "final", "the final check agent runs: Final check is the current step")
        XCTAssertEqual(p.steps.first { $0.id == "reviewers" }?.state, .done)
        XCTAssertEqual(p.steps.first { $0.id == "final" }?.state, .current)
        XCTAssertEqual(ReviewLaneBoard.make(p, now: now)?.phase, .finalCheck)
    }

    func testAReviewerThatNeverStartedIsSkippedOnceTheFinalCheckBegins() {
        let p = read(try! XCTUnwrap(ReviewLiveFixture.named("skipped")))
        XCTAssertEqual(p.reviewers.filter { $0.state == .skipped }.map(\.shortTitle), ["Compat"])
        XCTAssertEqual(p.reviewers.filter { $0.state == .waiting }.count, 0)
        XCTAssertEqual(p.reviewersDone, 5)
        XCTAssertEqual(p.reviewersTotal, 5, "a skipped reviewer is not counted")
        XCTAssertEqual(p.steps.first { $0.id == "reviewers" }?.fact?.hasPrefix("5 of 6 ran"), true)
        let board = try! XCTUnwrap(ReviewLaneBoard.make(p, now: now))
        XCTAssertEqual(board.skipped, ["Compat"])
        XCTAssertEqual(board.waiting, [])
        XCTAssertEqual(board.done.count, 5)
        XCTAssertEqual(board.ran, 5)
        XCTAssertEqual(board.total, 6)
    }

    func testAWaitingReviewerStaysWaitingBeforeTheFinalCheck() {
        var s = try! XCTUnwrap(ReviewLiveFixture.named("skipped"))
        s.finalAgent = false
        let p = read(s)
        XCTAssertEqual(p.reviewers.filter { $0.state == .waiting }.map(\.shortTitle), ["Compat"])
        XCTAssertEqual(p.current?.id, "reviewers")
    }

    func testASpecialistChunkedByItsOwnFilesIsNotAMissingReviewer() throws {
        // Ledger chunks 1, 2 and 3 all name data; the lead sent "data 1 of 2" (chunks 1 and 2 together) and "data 2 of 2".
        let folder = tmp().appendingPathComponent("review")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func row(_ path: String, _ chunk: Int) -> String { #"{"path":"\#(path)","chunk":\#(chunk),"tags":[],"reviewers":["correctness","data"]}"# }
        let files = [row("a.ts", 1), row("b.ts", 2), row("c.ts", 3)]
        try #"{"files":[\#(files.joined(separator: ","))]}"#.write(to: folder.appendingPathComponent("ledger.json"), atomically: true, encoding: .utf8)
        for chunk in 1...3 { try "FILES:\n- \(["a", "b", "c"][chunk - 1]).ts — ok\nFINDINGS:\n".write(to: folder.appendingPathComponent("lens-correctness-\(chunk).md"), atomically: true, encoding: .utf8) }
        try "FILES:\n- a.ts — ok\n- b.ts — ok\nFINDINGS:\n".write(to: folder.appendingPathComponent("lens-data-1.md"), atomically: true, encoding: .utf8)
        try "FILES:\n- c.ts — ok\nFINDINGS:\n".write(to: folder.appendingPathComponent("lens-data-2.md"), atomically: true, encoding: .utf8)
        try "brief".write(to: folder.appendingPathComponent("brief.md"), atomically: true, encoding: .utf8)
        try "x".write(to: folder.appendingPathComponent("review.md"), atomically: true, encoding: .utf8)
        let p = ReviewProgress.read(folder: folder, kind: .full)
        XCTAssertEqual(p.reviewers.filter { $0.area == "data" }.map(\.chunk), [1, 2], "data 3 was never a dispatch: its file was in data 2's report")
        XCTAssertEqual(p.reviewers.filter { $0.state == .skipped }.count, 0)
        XCTAssertEqual(p.reviewersDone, 5)
    }

    private func board(_ phase: ReviewLaneBoard.Phase, reviewers: Int, final: Bool, lead: Bool = true) -> ReviewLaneBoard {
        let lanes = lead ? [ReviewLane(id: "lead", kind: .lead, title: "Lead")] : []
        return ReviewLaneBoard(phase: phase, lanes: lanes, done: [], waiting: [], stepsInWindow: 0, reviewersWorking: reviewers, finalWorking: final, paths: [])
    }

    func testTheHeaderNamesEveryAgentAtWork() {
        XCTAssertEqual(board(.reviewers, reviewers: 0, final: false).headline, "The lead is working")
        XCTAssertEqual(board(.finalCheck, reviewers: 0, final: true).headline, "The final check and the lead are working")
        XCTAssertEqual(board(.finalCheck, reviewers: 0, final: true, lead: false).headline, "The final check is working")
        XCTAssertEqual(board(.reviewers, reviewers: 3, final: false).headline, "3 reviewers and the lead are working")
        XCTAssertEqual(board(.reviewers, reviewers: 1, final: false).headline, "1 reviewer and the lead are working")
        XCTAssertEqual(board(.reviewers, reviewers: 1, final: false, lead: false).headline, "1 reviewer is working")
        XCTAssertEqual(board(.reviewers, reviewers: 2, final: true).headline, "2 reviewers, the final check and the lead are working")
        XCTAssertEqual(board(.finalCheck, reviewers: 0, final: false).headline, "The lead is running the final check")
        XCTAssertEqual(board(.reviewers, reviewers: 0, final: false, lead: false).headline, "Waiting for the next step")
    }

    func testTheHeaderAgreesWithTheLanesOfARealBoard() throws {
        let p = read(try XCTUnwrap(ReviewLiveFixture.named("skipped")))
        let b = try XCTUnwrap(ReviewLaneBoard.make(p, now: now))
        XCTAssertEqual(b.lanes.map(\.kind), [.lead, .finalCheck])
        XCTAssertEqual(b.headline, "The final check and the lead are working")
        let q = try XCTUnwrap(ReviewLaneBoard.make(read(try XCTUnwrap(ReviewLiveFixture.named("small"))), now: now))
        XCTAssertEqual(q.lanes.filter { $0.kind != .lead }.count, q.reviewersWorking)
        XCTAssertEqual(q.headline, "2 reviewers and the lead are working")
    }
}
