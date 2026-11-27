import XCTest
@testable import ReviewCore

final class ReviewCoreDiagramTests: XCTestCase {
    private var dirs: [URL] = []
    override func tearDown() { dirs.forEach { try? FileManager.default.removeItem(at: $0) }; dirs = [] }

    private let now = 1_800_000_000.0

    private func tmp() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("core-test-\(UUID().uuidString)", isDirectory: true)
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

    private func diagram(_ s: ReviewLiveFixture.Scenario, stopped: Bool = false, later: Double = 0) -> (CoreDiagram, ReviewProgress) {
        let p = progress(s, later: later)
        return (CoreDiagram.make(progress: p, stopped: stopped), p)
    }

    // MARK: Layout of the rings

    func testEverySizeDrawsEveryFileAndReviewerInsideItsRing() {
        for (name, s) in [("small", ReviewLiveFixture.small([.waiting, .waiting, .waiting, .waiting, .waiting, .waiting])), ("medium", ReviewLiveFixture.medium()),
                          ("large", ReviewLiveFixture.large(working: 5, done: 6)), ("huge", ReviewLiveFixture.huge())] {
            let (d, p) = diagram(s)
            XCTAssertEqual(d.dots.count, p.reviewers.count, name)
            XCTAssertEqual(Set(d.dots.map(\.reviewer)).count, p.reviewers.count, name)
            XCTAssertEqual(d.ticks.map(\.files.count).reduce(0, +), p.fileMap.count, "\(name): every file is under a tick")
            for dot in d.dots {
                XCTAssertEqual(hypot(dot.at.x, dot.at.y), CoreDiagram.dotRadius, accuracy: dot.radius * 1.5 + 0.1, "\(name) dot on its ring")
                XCTAssertGreaterThan(dot.radius, 1.5)
                XCTAssertLessThanOrEqual(dot.radius, 7)
            }
            for t in d.ticks { XCTAssertGreaterThanOrEqual(hypot(t.inner.x, t.inner.y), 299); XCTAssertLessThanOrEqual(hypot(t.outer.x, t.outer.y), 317) }
        }
    }

    func testArcsFillTheCircleAndFollowReviewerCountWithAMinimum() {
        let (d, p) = diagram(ReviewLiveFixture.huge())
        XCTAssertEqual(d.arcs.map(\.name), ["Correctness", "Security", "Data", "Tests", "Compat", "Conventions"], "every kind of the run has its own labelled arc")
        XCTAssertEqual(d.arcs.map(\.total), [38, 4, 2, 3, 2, 1])
        for (a, b) in zip(d.arcs, d.arcs.dropFirst()) { XCTAssertEqual(a.end, b.start, accuracy: 0.001, "arcs follow each other, the gap is drawn between them") }
        for arc in d.arcs { XCTAssertGreaterThanOrEqual(arc.end - arc.start, 20, "\(arc.name) has room for its dot and its label") }
        XCTAssertEqual(d.arcs.reduce(0) { $0 + ($1.end - $1.start) }, 360, accuracy: 0.001)
        XCTAssertGreaterThan(d.arcs[0].end - d.arcs[0].start, d.arcs[1].end - d.arcs[1].start)
        XCTAssertTrue(d.arcs[0].labelInside)
        XCTAssertFalse(d.arcs[1].labelInside)
        let (m, _) = diagram(ReviewLiveFixture.small([.waiting, .waiting, .waiting, .waiting, .waiting, .waiting]))
        XCTAssertEqual(m.arcs.count, 6)
        for arc in m.arcs { XCTAssertGreaterThanOrEqual(arc.end - arc.start, CoreDiagram.minSpan - 0.001, "a one-reviewer kind keeps its minimum") }
        XCTAssertEqual(p.reviewers.count, 50)
    }

    func testFiftyReviewersInOneKindStillFit() {
        var s = ReviewLiveFixture.huge()
        s.reviewers = (1...50).map { ReviewLiveFixture.Reviewer(area: "correctness", chunk: min($0, 44), spec: .waiting) }
        let (d, p) = diagram(s)
        XCTAssertEqual(d.arcs.count, 1)
        XCTAssertGreaterThanOrEqual(d.dots.count, 40)
        XCTAssertEqual(d.dots.count, p.reviewers.count)
        // Neighbours along the ring never overlap.
        let sorted = d.dots.sorted { $0.angle < $1.angle }
        for (a, b) in zip(sorted, sorted.dropFirst()) {
            XCTAssertGreaterThan(hypot(a.at.x - b.at.x, a.at.y - b.at.y), (a.radius + b.radius) * 0.9)
        }
    }

    func testTicksGroupAboveTheLimitAndStayOneEachBelow() {
        let (few, _) = diagram(ReviewLiveFixture.medium())
        XCTAssertEqual(few.ticks.count, 24)
        XCTAssertTrue(few.ticks.allSatisfy { !$0.aggregate })
        var many = ReviewLiveFixture.huge()
        many.files = 600
        many.chunks = 44
        let (d, p) = diagram(many)
        XCTAssertEqual(p.fileMap.count, 600)
        XCTAssertLessThanOrEqual(d.ticks.count, CoreDiagram.maxTicks)
        XCTAssertTrue(d.ticks.allSatisfy(\.aggregate))
        XCTAssertEqual(d.ticks.map(\.files.count).reduce(0, +), 600)
        let (exact, _) = diagram({ var s = ReviewLiveFixture.huge(); s.files = CoreDiagram.maxTicks; return s }())
        XCTAssertEqual(exact.ticks.count, CoreDiagram.maxTicks, "up to the limit, one each")
    }

    func testAGroupTickShowsTheWorstOfItsFiles() {
        var p = progress(ReviewLiveFixture.huge())
        for i in p.fileMap.indices { p.fileMap[i].state = .reported }
        p.fileMap[1].severity = .blocking
        var big = p
        while big.fileMap.count < 500 { big.fileMap.append(ReviewFileCell(path: "x\(big.fileMap.count)")) }
        let d = CoreDiagram.make(progress: big)
        XCTAssertTrue(d.ticks.first!.aggregate)
        XCTAssertEqual(d.ticks.first!.flow, .blocking)
    }

    // MARK: States

    func testEveryDotShowsTheStateOfItsReviewer() {
        let (d, p) = diagram(ReviewLiveFixture.medium())
        for dot in d.dots {
            let row = p.reviewers[dot.reviewer]
            switch row.state {
            case .done:
                let f = row.findings
                XCTAssertEqual(dot.flow, (f?.blocking ?? 0) > 0 ? .blocking : (f?.shouldFix ?? 0) > 0 ? .warning : .done)
            case .running: XCTAssertEqual(dot.flow, .working)
            default: XCTAssertEqual(dot.flow, .waiting)
            }
        }
        XCTAssertTrue(d.dots.contains { $0.flow == .blocking })
        XCTAssertTrue(d.dots.contains { $0.flow == .warning })
        XCTAssertEqual(d.reportsIn, 4)
        XCTAssertEqual(d.coreFigure, "4 / 9")
        XCTAssertEqual(d.coreCaption, "reports in")
        XCTAssertEqual(d.stage, .reviewing)
        XCTAssertTrue(d.ticks.contains { $0.flow == .blocking })
    }

    func testEveryBeamLeadsFromTheFileBeingReadToItsReviewer() {
        let (d, p) = diagram(ReviewLiveFixture.medium())
        let working = p.reviewers.indices.filter { p.reviewers[$0].state == .running }
        XCTAssertEqual(Set(d.beams.map(\.reviewer)), Set(working))
        for beam in d.beams {
            let dot = d.dots.first { $0.reviewer == beam.reviewer }!
            XCTAssertEqual(beam.to, dot.at)
            let file = p.reviewers[beam.reviewer].currentFile!
            let index = p.fileMap.firstIndex { $0.path == file }!
            let tick = d.ticks.first { $0.files.contains(index) }!
            // Either it runs to the tick of the file, or it is a radial stub on the dot's own angle: never a long chord.
            let toTick = hypot(beam.from.x - tick.inner.x, beam.from.y - tick.inner.y) < 3
            let stub = abs(atan2(beam.from.y, beam.from.x) - atan2(dot.at.y, dot.at.x)) < 0.001
            XCTAssertTrue(toTick || stub)
            XCTAssertLessThan(hypot(beam.from.x - beam.to.x, beam.from.y - beam.to.y), 110, "a short line")
        }
        let (stopped, _) = diagram(ReviewLiveFixture.medium(), stopped: true)
        XCTAssertTrue(stopped.beams.isEmpty)
        XCTAssertFalse(stopped.dots.contains { $0.flow == .working })
    }

    func testNoBeamRunsAcrossTheDiagramOrNearTheCore() {
        for s in [ReviewLiveFixture.small([.working(reads: 2), .working(reads: 1), .done(findings: []), .waiting, .waiting, .working(reads: 3)]), ReviewLiveFixture.medium(),
                  ReviewLiveFixture.large(working: 5, done: 6), ReviewLiveFixture.huge()] {
            let (d, _) = diagram(s)
            XCTAssertFalse(d.beams.isEmpty)
            for beam in d.beams {
                XCTAssertLessThan(hypot(beam.from.x - beam.to.x, beam.from.y - beam.to.y), 110, "a beam is a short line")
                for i in 0...20 {
                    let q = beam.from.lerp(beam.to, Double(i) / 20)
                    XCTAssertGreaterThan(hypot(q.x, q.y), CoreDiagram.dotRadius - 8, "a beam never goes inside the reviewer ring")
                }
            }
        }
    }

    func testTheFileRingFollowsTheChunkOrder() {
        let (d, p) = diagram(ReviewLiveFixture.huge())
        var last = 0
        for t in d.ticks {
            let chunk = p.fileMap[t.files[0]].chunk
            XCTAssertGreaterThanOrEqual(chunk, last)
            last = chunk
        }
        XCTAssertEqual(last, 44)
    }

    func testTheStagesFollowTheRun() throws {
        let listing = diagram(try XCTUnwrap(ReviewLiveFixture.named("listing"))).0
        XCTAssertEqual(listing.dots.count, 0)
        XCTAssertEqual(listing.ticks.count, 24, "the files are known before the reviewers")
        if case .preparing = listing.stage {} else { XCTFail("listing: \(listing.stage)") }
        XCTAssertNil(listing.coreFigure)
        XCTAssertEqual(diagram(ReviewLiveFixture.finalCheck()).0.stage, .checking)
        XCTAssertEqual(diagram(ReviewLiveFixture.finalCheck()).0.coreCaption, "checking")
        var closing = try XCTUnwrap(ReviewLiveFixture.named("closing"))
        closing.quietFor = 40
        let done = diagram(closing).0
        XCTAssertEqual(done.stage, .decided(.notReady))
        XCTAssertEqual(done.coreTitle, "NOT READY")
        let p = progress(ReviewLiveFixture.medium())
        XCTAssertEqual(CoreDiagram.make(progress: p, stopped: true).stage, .failed)
        XCTAssertEqual(CoreDiagram.make(progress: p, cancelled: true).stage, .cancelled)
        XCTAssertEqual(CoreDiagram.make(progress: p, quiet: 130).stage, .stalled(130))
        XCTAssertEqual(CoreDiagram.make(progress: p, quiet: 130).coreCaption, "2m quiet")
        XCTAssertEqual(CoreDiagram.make(progress: ReviewProgress.read(folder: tmp(), kind: .full)).stage, .preparing("Reading the PR"))
    }

    func testAFailedReviewerMakesItsKindFailed() throws {
        let (d, _) = diagram(try XCTUnwrap(ReviewLiveFixture.named("tilefail")), later: 30)
        XCTAssertTrue(d.dots.contains { $0.flow == .blocking })
        XCTAssertTrue(d.arcs.contains { $0.state == .failed })
    }

    func testArcWordsSayDoneAndState() {
        let (d, _) = diagram(ReviewLiveFixture.medium())
        let security = d.arcs.first { $0.area == "security" }!
        XCTAssertEqual(security.total, 3)
        XCTAssertEqual(security.done, 2)
        XCTAssertEqual(security.detail, "2/3 · reading")
        XCTAssertEqual(d.arcs.first { $0.area == "tests" }?.detail, "0/1 · waiting")
    }

    // MARK: Pulses

    func testAPulseExistsOnlyForSomethingThatJustHappened() {
        let (d, p) = diagram(ReviewLiveFixture.medium())
        let newest = p.reviewers.map(\.lastAt).max()!
        let early = CorePulses.active(d, progress: p, now: newest + 0.4)
        let reading = early.filter { $0.kind == .reading }, reports = early.filter { $0.kind == .report }
        XCTAssertEqual(Set(reading.compactMap(\.reviewer)), Set(d.beams.map(\.reviewer)), "one for each reviewer at work")
        XCTAssertEqual(Set(reports.compactMap(\.reviewer)), Set(p.reviewers.indices.filter { p.reviewers[$0].state == .done }), "one for each report that just landed")
        XCTAssertTrue(early.filter { $0.kind == .verdict }.isEmpty, "no gate, no verdict pulse")
        for pulse in early { XCTAssertTrue((0...1).contains(pulse.progress)) }
        for pulse in reports {
            let dot = d.dots.first { $0.reviewer == pulse.reviewer }!
            XCTAssertEqual(pulse.from, dot.at, "a report starts at its reviewer")
            XCTAssertEqual(hypot(pulse.to.x, pulse.to.y), CoreDiagram.coreRadius + 8, accuracy: 0.01, "and ends at the core")
        }
        XCTAssertTrue(CorePulses.active(d, progress: p, now: newest + 10).isEmpty, "a few seconds later nothing is travelling")
        XCTAssertEqual(CorePulses.remaining(d, progress: p, now: newest + 10), 0)
        XCTAssertGreaterThan(CorePulses.remaining(d, progress: p, now: newest + 0.4), 1)
        XCTAssertTrue(CorePulses.active(d, progress: p, now: newest - 100).allSatisfy { $0.progress == 0 }, "never before the event")
    }

    func testNoPulseForAWaitingReviewerAStoppedRunOrANewRun() {
        let (d, p) = diagram(ReviewLiveFixture.medium())
        let waiting = Set(p.reviewers.indices.filter { p.reviewers[$0].state == .waiting })
        XCTAssertEqual(waiting.count, 2)
        let all = CorePulses.active(d, progress: p, now: p.reviewers.map(\.lastAt).max()! + 0.2)
        XCTAssertTrue(all.allSatisfy { !waiting.contains($0.reviewer ?? -1) })
        let (stopped, sp) = diagram(ReviewLiveFixture.medium(), stopped: true)
        XCTAssertTrue(CorePulses.active(stopped, progress: sp, now: sp.reviewers.map(\.lastAt).max()! + 0.2).isEmpty)
        var blind = p
        for i in blind.reviewers.indices { blind.reviewers[i].lastAt = 0 }
        XCTAssertTrue(CorePulses.active(d, progress: blind, now: 1).isEmpty, "no step time, no pulse")
    }

    func testTheVerdictPulseFollowsTheGateBeingWritten() throws {
        var closing = try XCTUnwrap(ReviewLiveFixture.named("closing"))
        closing.quietFor = 40
        let (d, p0) = diagram(closing)
        var p = p0
        p.gateAt = now
        XCTAssertNotNil(CorePulses.active(d, progress: p, now: now + 1).first { $0.kind == .verdict })
        XCTAssertTrue(CorePulses.active(d, progress: p, now: now + 60).filter { $0.kind == .verdict }.isEmpty)
    }

    // MARK: Fit

    func testEveryPaneShapeGetsAFittingDiagram() {
        // The user's two displays at full screen (sidebar and header taken off), and the sizes between.
        for (w, h, mode) in [(2200.0, 1280.0, CoreFit.Mode.wide), (1118.0, 700, .wide), (760.0, 1700, .tall), (1400.0, 2300, .tall), (600.0, 900, .tall), (300.0, 600, .compact), (900.0, 400, .tall)] {
            let fit = CoreFit.choose(width: w, height: h)
            XCTAssertEqual(fit.mode, mode, "\(w) x \(h)")
            if fit.mode == .compact { continue }
            XCTAssertGreaterThanOrEqual(fit.scale, CoreFit.minScale)
            XCTAssertLessThanOrEqual(fit.scale, CoreFit.maxScale)
            let side = fit.mode == .wide ? CoreFit.sideWidth + CoreFit.gap : 0
            XCTAssertLessThanOrEqual(fit.width + side, w + 0.5, "\(w) x \(h): nothing runs off the right edge")
            if fit.mode == .wide { XCTAssertLessThanOrEqual(fit.height, h + 0.5, "\(w) x \(h): the diagram fits the height") }
        }
    }

    func testTheScaleGrowsWithThePaneAndStopsAtTheMaximum() {
        let a = CoreFit.scale(width: 700, height: .infinity), b = CoreFit.scale(width: 1200, height: .infinity)
        XCTAssertGreaterThan(b, a)
        XCTAssertEqual(CoreFit.scale(width: 9000, height: .infinity), CoreFit.maxScale)
        XCTAssertEqual(CoreFit.scale(width: 2000, height: 500), (500 / 2 - 22) / 346, accuracy: 0.0001, "limited by the height")
    }

    // MARK: Cards

    func testTheFeedListsTheNewestEventsFirst() {
        let (_, p) = diagram(ReviewLiveFixture.medium())
        let items = CoreFeed.items(progress: p, now: p.reviewers.map(\.lastAt).max()! + 3, limit: 5)
        XCTAssertEqual(items.count, 5)
        let ago = items.compactMap(\.ago)
        XCTAssertEqual(ago, ago.sorted(), "newest first")
        let working = items.first { $0.flow == .working }
        XCTAssertTrue(working?.detail.hasPrefix("opened ") == true)
        XCTAssertTrue(items.contains { $0.detail.hasPrefix("reported · ") })
        XCTAssertEqual(CoreFeed.ago(0.5), "now")
        XCTAssertEqual(CoreFeed.ago(14), "14s")
        XCTAssertEqual(CoreFeed.ago(190), "3m")
        XCTAssertEqual(CoreFeed.findingsWords(ReportedFindings(shouldFix: 1)), "1 should fix")
        XCTAssertEqual(CoreFeed.findingsWords(nil), "no findings")
    }

    func testTheStatsSayWhatIsDoneSoFar() {
        let (_, p) = diagram(ReviewLiveFixture.medium())
        let stats = CoreStats(progress: p)
        XCTAssertEqual(stats.filesTotal, 24)
        XCTAssertEqual(stats.reading, 3)
        XCTAssertEqual(stats.findingsLine, "1 blocking · 1 should fix · 1 minor")
        XCTAssertEqual(CoreStats(progress: p, stopped: true).reading, 0)
        XCTAssertEqual(CoreStats(progress: progress(ReviewLiveFixture.finalCheck())).findingsLine, "1 should fix")
    }

    func testFindingsSoFarComeFromTheReportsAndSayWhoFoundThem() {
        let (_, p) = diagram(ReviewLiveFixture.medium())
        XCTAssertEqual(p.reported.count, p.liveFindings.total)
        let first = p.reported.first { $0.severity == .blocking }
        XCTAssertEqual(first?.title, "a finding")
        XCTAssertNotNil(first?.line)
        XCTAssertEqual(first?.reviewer, "Data 1")
        XCTAssertEqual(first?.detail, "fix: a fix", "the report's indented line under a finding")
        let shown = p.reportedFindings(limit: 1)
        XCTAssertEqual(shown.shown.first?.severity, .blocking, "worst first")
        XCTAssertEqual(shown.more, 1, "nits are not listed; the should-fix is the second")
    }

    func testTheSameRunGivesTheSameDiagram() {
        XCTAssertEqual(diagram(ReviewLiveFixture.huge()).0, diagram(ReviewLiveFixture.huge()).0)
    }

    func testSecondPassDotsSayB() throws {
        let (_, p) = diagram(try XCTUnwrap(ReviewLiveFixture.named("second")))
        XCTAssertTrue(p.reviewers.allSatisfy { $0.pass == 2 })
        XCTAssertEqual(p.reviewers[0].chipTitle, "Correctness b")
        XCTAssertEqual(ReviewerRowInfo(area: "security", chunk: 2, chunks: 3, state: .waiting, filesGiven: 1, pass: 1).chipTitle, "Security 2")
    }
}
