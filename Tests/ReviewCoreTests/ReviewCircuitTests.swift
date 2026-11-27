import XCTest
@testable import ReviewCore

final class ReviewCircuitTests: XCTestCase {
    private var dirs: [URL] = []
    override func tearDown() { dirs.forEach { try? FileManager.default.removeItem(at: $0) }; dirs = [] }

    private let now = 1_800_000_000.0

    private func tmp() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("circuit-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        dirs.append(url)
        return url
    }

    private func progress(_ s: ReviewLiveFixture.Scenario, later: Double = 0) -> ReviewProgress {
        let folder = tmp().appendingPathComponent("review"), dir = tmp()
        let transcript = ReviewLiveFixture.write(s, folder: folder, transcriptDir: dir, now: now)
        let live = ReviewLiveTracker().update(transcript: transcript, now: now + later)
        return ReviewProgress.read(folder: folder, kind: .full, activity: nil, live: live, now: now + later)
    }

    private func circuit(_ s: ReviewLiveFixture.Scenario, width: Double = 590, stopped: Bool = false, later: Double = 0) throws -> (ReviewCircuit, ReviewProgress) {
        let p = progress(s, later: later)
        return (try XCTUnwrap(ReviewCircuit.make(progress: p, width: width, stopped: stopped)), p)
    }

    // MARK: Layout

    func testEverySizeDrawsEveryFileAndReviewerInsideItsBox() throws {
        for (name, s) in [("small", ReviewLiveFixture.small([.waiting, .waiting, .waiting, .waiting, .waiting, .waiting])), ("medium", ReviewLiveFixture.medium()),
                          ("large", ReviewLiveFixture.large(working: 5, done: 6)), ("huge", ReviewLiveFixture.huge())] {
            let (c, p) = try circuit(s)
            XCTAssertEqual(c.pads.count, p.fileMap.count, name)
            XCTAssertEqual(c.chips.count, p.reviewers.count, name)
            for pad in c.pads { XCTAssertTrue(pad.rect.x >= 0 && pad.rect.maxX <= c.width && pad.rect.y >= 0 && pad.rect.maxY <= c.height, "\(name) pad") }
            for chip in c.chips { XCTAssertTrue(chip.rect.x >= 0 && chip.rect.maxX <= c.processor.x && chip.rect.y >= 0 && chip.rect.maxY <= c.height, "\(name) chip") }
            for t in c.traces { for pt in t.points { XCTAssertTrue(pt.x >= -0.5 && pt.x <= c.width + 0.5 && pt.y >= -0.5 && pt.y <= c.height + 0.5, "\(name) trace \(t.id) at \(pt)") } }
            XCTAssertTrue(c.gate.maxX <= c.width, "\(name) gate inside the width")
            XCTAssertTrue(c.processor.maxX < c.gate.x)
            for (i, a) in c.chips.enumerated() { for b in c.chips[(i + 1)...] { XCTAssertFalse(a.rect.x < b.rect.maxX && b.rect.x < a.rect.maxX && a.rect.y < b.rect.maxY && b.rect.y < a.rect.maxY, "\(name) chips overlap") } }
        }
    }

    func testRoomyAndCompactSplitAtTheLimit() throws {
        let (medium, _) = try circuit(ReviewLiveFixture.medium())
        XCTAssertFalse(medium.compact)
        XCTAssertFalse(medium.sticky)
        XCTAssertEqual(medium.pins.count, 9, "a pin for each reviewer")
        XCTAssertEqual(medium.chips.first?.rect.height, 44)
        let (huge, p) = try circuit(ReviewLiveFixture.huge())
        XCTAssertTrue(huge.compact)
        XCTAssertTrue(huge.sticky)
        XCTAssertEqual(huge.chunks.count, 44)
        XCTAssertEqual(huge.pins.count, 44, "a pin for each chunk, not each of the \(p.reviewers.count) reviewers")
        XCTAssertEqual(huge.chips.first?.rect.height, 24)
        XCTAssertEqual(huge.processor.y, 0)
        XCTAssertEqual(huge.processor.height, huge.height, "the final check runs the whole height; its text follows the visible part")
    }

    func testTheReportTracesNeverCrossOrOverlapInARoomyLayout() throws {
        for count in [3, 6, 9, 12] {
            let areas = ["correctness", "security", "data", "tests", "compat", "conventions"]
            var rows: [ReviewLiveFixture.Reviewer] = []
            var chunk = 1
            while rows.count < count { for a in areas where rows.count < count { rows.append(.init(area: a, chunk: chunk, spec: .waiting)) }; chunk += 1 }
            let s = ReviewLiveFixture.Scenario(files: 8 * (chunk - 1), chunks: chunk - 1, reviewers: rows)
            for width in [480.0, 520, 590, 700] {
                guard let c = ReviewCircuit.make(progress: progress(s), width: width) else { XCTFail("\(count) reviewers at \(width) should fit"); continue }
                let traces = c.traces.filter { $0.kind == .chipToCheck }
                XCTAssertEqual(traces.count, count)
                for (i, a) in traces.enumerated() { for b in traces[(i + 1)...] { XCTAssertFalse(Self.tangled(a.points, b.points), "\(count) reviewers, \(width) pt: \(a.id) and \(b.id) touch") } }
            }
        }
    }

    /// Two orthogonal polylines that cross, or run along each other.
    private static func tangled(_ a: [CircuitPoint], _ b: [CircuitPoint]) -> Bool {
        let e = 0.01
        for (p, q) in zip(a, a.dropFirst()) { for (r, s) in zip(b, b.dropFirst()) {
            let ph = abs(p.y - q.y) < e, rh = abs(r.y - s.y) < e
            if ph && !rh {
                if r.x > min(p.x, q.x) + e && r.x < max(p.x, q.x) - e && p.y > min(r.y, s.y) + e && p.y < max(r.y, s.y) - e { return true }
            } else if !ph && rh {
                if p.x > min(r.x, s.x) + e && p.x < max(r.x, s.x) - e && r.y > min(p.y, q.y) + e && r.y < max(p.y, q.y) - e { return true }
            } else if ph && rh {
                if abs(p.y - r.y) < e && min(max(p.x, q.x), max(r.x, s.x)) - max(min(p.x, q.x), min(r.x, s.x)) > e { return true }
            } else if abs(p.x - r.x) < e && min(max(p.y, q.y), max(r.y, s.y)) - max(min(p.y, q.y), min(r.y, s.y)) > e { return true }
        } }
        return false
    }

    func testTooNarrowGivesNothingAndTheMinimumHoldsTwelveReviewers() throws {
        let p = progress(ReviewLiveFixture.medium())
        XCTAssertNil(ReviewCircuit.make(progress: p, width: ReviewCircuit.minWidth - 1))
        XCTAssertNotNil(ReviewCircuit.make(progress: p, width: ReviewCircuit.minWidth))
        XCTAssertNotNil(ReviewCircuit.make(progress: progress(ReviewLiveFixture.huge()), width: ReviewCircuit.minWidth), "compact layout fits the minimum too")
        XCTAssertNil(ReviewCircuit.make(progress: ReviewProgress.read(folder: tmp(), kind: .full), width: 600), "nothing listed yet: nothing to draw")
    }

    func testBeforeTheReviewersStartOnlyPadsShow() throws {
        let (c, p) = try circuit(try XCTUnwrap(ReviewLiveFixture.named("listing")))
        XCTAssertEqual(p.reviewers.count, 0)
        XCTAssertEqual(c.pads.count, 24)
        XCTAssertEqual(c.chips.count, 0)
        XCTAssertEqual(c.chunks.map(\.files), [8, 8, 8])
        XCTAssertEqual(c.check, .idle)
        XCTAssertEqual(c.checkDetail, "0 of 0 reports in")
    }

    func testAFewFilesStillMakeABoard() throws {
        let (c, _) = try circuit(try XCTUnwrap(ReviewLiveFixture.named("few")))
        XCTAssertEqual(c.pads.count, 2)
        XCTAssertEqual(c.chips.count, 3)
        XCTAssertGreaterThanOrEqual(c.height, c.processor.height)
    }

    // MARK: Hit testing

    func testAPointOnAPadOrChipFindsIt() throws {
        let (c, _) = try circuit(ReviewLiveFixture.medium())
        for pad in c.pads { XCTAssertEqual(c.pad(at: CircuitPoint(pad.rect.midX, pad.rect.midY)), pad.file) }
        for chip in c.chips { XCTAssertEqual(c.chip(at: CircuitPoint(chip.rect.midX, chip.rect.midY)), chip.reviewer) }
        XCTAssertNil(c.pad(at: CircuitPoint(c.width - 2, 2)))
        XCTAssertNil(c.chip(at: CircuitPoint(c.width - 2, 2)))
    }

    // MARK: States

    func testEveryTraceShowsTheStateOfWhatItBelongsTo() throws {
        let (c, p) = try circuit(ReviewLiveFixture.medium())
        for chip in c.chips {
            let row = p.reviewers[chip.reviewer]
            let want: CircuitFlow = row.state == .done ? .done : row.state == .running ? .working : .waiting
            XCTAssertEqual(chip.flow, want)
            XCTAssertEqual(c.traces.first { $0.kind == .busToChip && $0.reviewer == chip.reviewer }?.flow, want)
            XCTAssertEqual(c.traces.first { $0.kind == .chipToCheck && $0.reviewer == chip.reviewer }?.flow, want)
        }
        XCTAssertEqual(c.traces.first { $0.kind == .checkToGate }?.flow, .waiting, "no gate yet")
        XCTAssertNil(c.decided)
        XCTAssertEqual(c.gateDetail, "not decided yet")
        XCTAssertEqual(c.check, .idle)
        XCTAssertEqual(c.checkDetail, "4 of 9 reports in")
        XCTAssertTrue(c.pads.contains { $0.flow == .blocking }, "the file with a blocking finding")
        XCTAssertTrue(c.pads.contains { $0.flow == .working }, "files being read")
    }

    func testAFailedReviewerIsRedAndAStoppedRunHasNoWorkingTrace() throws {
        let (failed, _) = try circuit(try XCTUnwrap(ReviewLiveFixture.named("tilefail")), later: 30)
        XCTAssertTrue(failed.chips.contains { $0.flow == .blocking })
        let (stopped, _) = try circuit(ReviewLiveFixture.medium(), stopped: true)
        XCTAssertFalse(stopped.traces.contains { $0.flow == .working })
        XCTAssertFalse(stopped.chips.contains { $0.flow == .working })
        XCTAssertEqual(stopped.gateDetail, "no result")
    }

    func testTheFinalCheckLightsWhenItRunsAndTheGateAppearsWhenWritten() throws {
        let (running, p) = try circuit(ReviewLiveFixture.finalCheck())
        XCTAssertEqual(p.current?.id, "final")
        XCTAssertEqual(running.check, .running)
        XCTAssertEqual(running.checkDetail, "Checking now")
        XCTAssertNil(running.decided)
        var closing = try XCTUnwrap(ReviewLiveFixture.named("closing"))
        closing.quietFor = 40
        let (done, q) = try circuit(closing)
        XCTAssertEqual(q.gate, .notReady)
        XCTAssertEqual(done.decided, .notReady)
        XCTAssertEqual(done.gateTitle, "Not ready")
        XCTAssertEqual(done.check, .done)
        XCTAssertEqual(done.traces.first { $0.kind == .checkToGate }?.flow, .done)
    }

    func testSecondPassChipsSayB() throws {
        let (_, p) = try circuit(try XCTUnwrap(ReviewLiveFixture.named("second")))
        XCTAssertTrue(p.reviewers.allSatisfy { $0.pass == 2 })
        XCTAssertEqual(p.reviewers[0].chipTitle, "Correctness b")
        XCTAssertEqual(ReviewerRowInfo(area: "security", chunk: 2, chunks: 3, state: .waiting, filesGiven: 1, pass: 1).chipTitle, "Security 2")
    }

    func testAChipNamesTheFileItsReviewerIsOn() throws {
        let (_, p) = try circuit(ReviewLiveFixture.medium())
        let working = p.reviewers.filter { $0.state == .running }
        XCTAssertEqual(working.count, 3)
        for row in working {
            let file = try XCTUnwrap(row.currentFile, "a Read in its session names a file of the ledger")
            XCTAssertTrue(p.fileMap.contains { $0.path == file })
            XCTAssertEqual(row.chipDetail(stopped: false), file)
        }
        XCTAssertEqual(p.reviewers.first { $0.state == .done }?.chipDetail(stopped: false), "No findings")
        XCTAssertEqual(p.reviewers.first { $0.state == .waiting }?.chipDetail(stopped: false), "Waiting")
        var blind = working[0]
        blind.currentFile = nil
        XCTAssertEqual(blind.chipDetail(stopped: false), blind.doing.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Working", "without a known file it says what it does, not a made-up file")
    }

    // MARK: Pulses

    func testAPulseExistsOnlyForSomethingThatJustHappened() throws {
        let (c, p) = try circuit(ReviewLiveFixture.medium())
        let newest = p.reviewers.map(\.lastAt).max()!
        let early = CircuitPulses.active(c, progress: p, now: newest + 0.4)
        let reading = early.filter { $0.kind == .reading }, reports = early.filter { $0.kind == .report }
        XCTAssertEqual(Set(reading.compactMap(\.reviewer)), Set(p.reviewers.indices.filter { p.reviewers[$0].state == .running }), "one for each reviewer at work")
        XCTAssertEqual(Set(reports.compactMap(\.reviewer)), Set(p.reviewers.indices.filter { p.reviewers[$0].state == .done }), "one for each report that just landed")
        XCTAssertTrue(early.filter { $0.kind == .verdict }.isEmpty, "no gate, no verdict pulse")
        for pulse in early { XCTAssertTrue((0...1).contains(pulse.progress)); XCTAssertGreaterThanOrEqual(pulse.path.count, 2) }
        XCTAssertTrue(CircuitPulses.active(c, progress: p, now: newest + 10).isEmpty, "a few seconds later nothing is travelling")
        XCTAssertEqual(CircuitPulses.remaining(c, progress: p, now: newest + 10), 0)
        XCTAssertGreaterThan(CircuitPulses.remaining(c, progress: p, now: newest + 0.4), 1)
        XCTAssertTrue(CircuitPulses.active(c, progress: p, now: newest - 100).allSatisfy { $0.progress == 0 }, "never before the event")
    }

    func testNoPulseForAWaitingReviewerAStoppedRunOrANewRun() throws {
        let (c, p) = try circuit(ReviewLiveFixture.medium())
        let waiting = Set(p.reviewers.indices.filter { p.reviewers[$0].state == .waiting })
        XCTAssertEqual(waiting.count, 2)
        let all = CircuitPulses.active(c, progress: p, now: p.reviewers.map(\.lastAt).max()! + 0.2)
        XCTAssertTrue(all.allSatisfy { !waiting.contains($0.reviewer ?? -1) })
        let (stopped, sp) = try circuit(ReviewLiveFixture.medium(), stopped: true)
        XCTAssertTrue(CircuitPulses.active(stopped, progress: sp, now: sp.reviewers.map(\.lastAt).max()! + 0.2).isEmpty)
        var blind = p
        for i in blind.reviewers.indices { blind.reviewers[i].lastAt = 0 }
        XCTAssertTrue(CircuitPulses.active(c, progress: blind, now: 1).isEmpty, "no step time, no pulse")
    }

    func testTheVerdictPulseFollowsTheGateBeingWritten() throws {
        var closing = try XCTUnwrap(ReviewLiveFixture.named("closing"))
        closing.quietFor = 40
        let (c, p0) = try circuit(closing)
        var p = p0
        p.gateAt = now
        let pulses = CircuitPulses.active(c, progress: p, now: now + 1)
        let verdict = try XCTUnwrap(pulses.first { $0.kind == .verdict })
        XCTAssertEqual(verdict.path.first?.x, c.processor.maxX)
        XCTAssertEqual(verdict.path.last?.x, c.gate.x)
        XCTAssertTrue(CircuitPulses.active(c, progress: p, now: now + 60).filter { $0.kind == .verdict }.isEmpty)
    }

    func testTheReadPulseStartsAtTheBusAndTheReportPulseEndsAtTheFinalCheck() throws {
        for s in [ReviewLiveFixture.medium(), ReviewLiveFixture.huge()] {
            let (c, p) = try circuit(s)
            for (i, row) in p.reviewers.enumerated() {
                let read = try XCTUnwrap(c.readPath(reviewer: i))
                XCTAssertEqual(read.first?.x, c.busX)
                let chip = try XCTUnwrap(c.chips.first { $0.reviewer == i })
                XCTAssertEqual(read.last?.x ?? 0, chip.rect.x - 6, accuracy: 0.01)
                XCTAssertEqual(read.last?.y ?? 0, chip.rect.midY, accuracy: 0.01)
                let report = try XCTUnwrap(c.reportPath(reviewer: i))
                XCTAssertEqual(report.first?.x ?? 0, chip.rect.maxX + 6, accuracy: 0.01, row.title)
                XCTAssertTrue((report.last?.x ?? 0) < c.processor.x && (report.last?.x ?? 0) > chip.rect.maxX, "ends at a pin of the final check")
            }
        }
    }

    func testPathPointsRunAlongTheLines() {
        let line = [CircuitPoint(0, 0), CircuitPoint(10, 0), CircuitPoint(10, 10)]
        XCTAssertEqual(CircuitPath.length(line), 20)
        XCTAssertEqual(CircuitPath.point(line, at: 0), CircuitPoint(0, 0))
        XCTAssertEqual(CircuitPath.point(line, at: 0.25), CircuitPoint(5, 0))
        XCTAssertEqual(CircuitPath.point(line, at: 0.75), CircuitPoint(10, 5))
        XCTAssertEqual(CircuitPath.point(line, at: 2), CircuitPoint(10, 10))
        XCTAssertEqual(CircuitPath.point([], at: 0.5), CircuitPoint(0, 0))
    }

    // MARK: Sticky block

    func testTheStickyBlockStaysInsideTheVisiblePart() throws {
        let (huge, _) = try circuit(ReviewLiveFixture.huge())
        XCTAssertEqual(huge.stickyMid(offset: 0, visible: 620), 310)
        XCTAssertEqual(huge.stickyMid(offset: 400, visible: 620), 710)
        XCTAssertEqual(huge.stickyMid(offset: huge.height, visible: 620), huge.processor.maxY - 40, "never below the block")
        let (medium, _) = try circuit(ReviewLiveFixture.medium())
        XCTAssertEqual(medium.stickyMid(offset: 99, visible: 99), medium.processor.midY, "a layout that fits is not sticky")
    }

    // MARK: What the folder says

    func testTheLayoutIsTheSameForTheSameRun() throws {
        let (a, _) = try circuit(ReviewLiveFixture.huge())
        let (b, _) = try circuit(ReviewLiveFixture.huge())
        XCTAssertEqual(a, b)
    }
}
