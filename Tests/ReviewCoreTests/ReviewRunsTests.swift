import XCTest
@testable import ReviewCore

final class ReviewRunsTests: XCTestCase {
    private func temp() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("runs-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ text: String, _ name: String, in folder: URL) { try? text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
    private func read(_ name: String, in folder: URL) -> String? { try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) }

    func testEachRunIsKeptAndTheTopLevelHoldsTheLatest() {
        let folder = temp(); defer { try? FileManager.default.removeItem(at: folder) }
        write("{\"result\":\"one\"}", "out.json", in: folder); write("review one", "review.md", in: folder); write("{}", "chat.json", in: folder)
        XCTAssertEqual(ReviewRuns.finish(folder), 1)
        // A second run on the same head: the first stays, the top level is cleared, then written again.
        ReviewRuns.begin(folder)
        XCTAssertNil(read("review.md", in: folder), "the old report is not read as the new run's")
        XCTAssertEqual(read("chat.json", in: folder), "{}", "the chat file stays")
        write("{\"result\":\"two\"}", "out.json", in: folder); write("review two", "review.md", in: folder)
        XCTAssertEqual(ReviewRuns.finish(folder), 2)
        XCTAssertEqual(ReviewRuns.numbers(folder), [1, 2])
        XCTAssertEqual(read("review.md", in: folder.appendingPathComponent("runs/1")), "review one")
        XCTAssertEqual(read("review.md", in: folder.appendingPathComponent("runs/2")), "review two")
        XCTAssertEqual(read("review.md", in: folder), "review two")
    }

    func testAFolderFromBeforeRunsIsSavedWhenTheNextRunStarts() {
        let folder = temp(); defer { try? FileManager.default.removeItem(at: folder) }
        write("{\"result\":\"old\"}", "out.json", in: folder); write("old report", "report.md", in: folder)
        ReviewRuns.begin(folder)
        XCTAssertEqual(ReviewRuns.numbers(folder), [1])
        XCTAssertEqual(read("report.md", in: folder.appendingPathComponent("runs/1")), "old report")
        // Begin on a folder already saved does not save it twice.
        write("{\"result\":\"old\"}", "out.json", in: folder)
        ReviewRuns.begin(folder)
        XCTAssertEqual(ReviewRuns.numbers(folder), [1])
    }

    private func card(_ id: String, _ finding: String?, _ path: String?, _ line: Int?, _ severity: CommentSeverity = .shouldFix, body: String = "text") -> SuggestedComment {
        var c = SuggestedComment(id: id, severity: severity, path: path, line: line, body: body)
        c.finding = finding
        return c
    }

    func testRebuildKeepsPostedEditedAndSwitchedCards() {
        var posted = card("c1", "F1", "a.ts", 3, .blocking, body: "posted text"); posted.postedID = 900; posted.taskID = 5
        var edited = card("c2", "F2", "b.ts", 4, body: "my words"); edited.bodyEdited = true
        var off = card("c3", "F3", "c.ts", 5); off.include = false; off.includeTouched = true
        var moved = card("c4", nil, "d.ts", 9, body: "old finding without id")  // matched by path and line
        moved.includeTouched = true; moved.include = false
        var gone = card("c5", "F9", "z.ts", 1); gone.postedID = 901  // posted, no longer in the new run
        let stale = card("c6", "F8", "y.ts", 2)  // unposted, not in the new run: dropped
        let fresh = [card("k1", "F1", "a.ts", 3, .blocking, body: "new wording"), card("k2", "F2", "b.ts", 4, body: "newer"), card("k3", "F3", "c.ts", 5),
                     card("k4", "F4", "d.ts", 9, body: "same place"), card("k5", "F5", "e.ts", 7, .nit)]
        let rebuilt = CardRebuild.merge(old: [posted, edited, off, moved, gone, stale], new: fresh)
        XCTAssertEqual(rebuilt.map(\.finding), ["F1", "F2", "F3", "F4", "F5", "F9"])
        XCTAssertEqual(rebuilt[0].postedID, 900); XCTAssertEqual(rebuilt[0].body, "posted text"); XCTAssertEqual(rebuilt[0].taskID, 5); XCTAssertEqual(rebuilt[0].id, "c1")
        XCTAssertEqual(rebuilt[1].body, "my words")
        XCTAssertFalse(rebuilt[2].include, "a card switched off stays off")
        XCTAssertFalse(rebuilt[3].include, "matched by path and line, switched off by hand")
        XCTAssertEqual(rebuilt[3].finding, "F4", "the finding id comes from the new run")
        XCTAssertEqual(rebuilt[4].badge, "new")
        XCTAssertEqual(rebuilt[5].postedID, 901); XCTAssertEqual(rebuilt[5].badge, "not in latest run")
        XCTAssertFalse(rebuilt.contains { $0.id == "c6" })
    }

    func testNotCheckedCardIsOffAndOldCardsStillOpen() {
        let report = "## F1 blocking a.ts:3\nGATE: READY\nVERDICT: APPROVE"
        let cards = [card("c1", "F1", "a.ts", 3, .blocking), card("c2", "F7", "b.ts", 4, .blocking), card("c3", nil, "c.ts", 1)]
        let marked = CardCheck.mark(cards, report: report)
        XCTAssertNil(marked[0].unchecked); XCTAssertTrue(marked[0].include)
        XCTAssertEqual(marked[1].unchecked, true); XCTAssertFalse(marked[1].include)
        XCTAssertNil(marked[2].unchecked, "a card with no finding id (an older folder) is left alone")
        XCTAssertEqual(CardCheck.mark(cards, report: nil), cards, "no report, nothing to check against")
        var log = ChatLog()
        log.seed(CommentParse.file(Data(#"[{"id":"c1","finding":"F7","severity":"blocking","path":"a.ts","line":1,"body":"x"}]"#.utf8)), report: report)
        XCTAssertEqual(log.cards.first?.unchecked, true)
        XCTAssertEqual(CommentParse.file(Data(#"[{"id":"c1","severity":"nit","body":"x"}]"#.utf8)).first?.finding, nil)
    }

    func testTheAppTextMatchesTheContract() {
        let text = ReviewChat.commentsInstruction(scratch: "/s/r1")
        for needed in ["/s/r1/comments.json", "/s/r1/review.md", "/s/r1/gate.json", "/s/r1/drops.json", "\"finding\"", "GATE: READY | NOT_READY | NEEDS_LOOK", "nitsNotShown"] {
            XCTAssertTrue(text.contains(needed), needed)
        }
        XCTAssertTrue(text.contains("do not rewrite or replace the file"))
        XCTAssertFalse(text.contains("Besides the report"), "no card is drafted on the orchestrator's own")
        XCTAssertTrue(ReviewChat.draftPrompt(scratch: "/s/r1").contains("review.md"))
        XCTAssertTrue(ReviewCommand.prompt(prNumber: 3, scratch: "/s/r1", skill: "body").contains("do not draft cards yourself"))
    }
}

/// A re-review of a commit that ends without a result (the shape of a real run: the first run finished, the second
/// hit "Can't reach the API server") keeps the first result on screen and in the folder.
final class FailedReReviewTests: XCTestCase {
    private func done(_ head: String = "aaaaaaaaaaaa") -> ReviewRecord {
        var r = ReviewRecord(key: "acme/web-app#7", head: head, phase: .done, auto: false, queuedAt: 1)
        r.verdict = .requestChanges; r.finishedAt = 10
        r.findings = ReviewFindings(blocking: 0, shouldFix: 2, nits: 1)
        return r
    }

    func testAFailedReReviewLeavesTheEarlierResultShown() throws {
        var ledger = ReviewLedger()
        let good = done()
        ledger.set(good)
        var again = ReviewRecord(key: good.key, head: good.head, phase: .queued, auto: false, queuedAt: 20)
        ledger.set(again)
        XCTAssertEqual(ledger.shown(good.key, head: good.head)?.record.phase, .queued, "a queued or running re-review is what is shown")
        again.phase = .reviewing; ledger.set(again)
        again.phase = .failed; again.error = "API Error: Can't reach the API server (ENOTFOUND)"; ledger.set(again)
        let shown = try XCTUnwrap(ledger.shown(good.key, head: good.head))
        XCTAssertEqual(shown.record, good, "the earlier result stands")
        XCTAssertEqual(shown.attempt?.error, again.error, "the failed run is there for its reason")
        // It survives a save and a restart, and goes once a run of the commit finishes.
        let decoded = try JSONDecoder().decode(ReviewLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(decoded.shown(good.key, head: good.head)?.record, good)
        var next = again; next.phase = .done; next.verdict = .approve; next.error = nil; ledger.set(next)
        XCTAssertNil(ledger.shown(good.key, head: good.head)?.attempt)
        XCTAssertNil(ledger.lastDone)
        // An older ledger with no lastDone key still decodes.
        XCTAssertNoThrow(try JSONDecoder().decode(ReviewLedger.self, from: Data(#"{"version":1,"records":{}}"#.utf8)))
    }

    func testADroppedReReviewBringsTheResultBack() {
        var ledger = ReviewLedger()
        let good = done()
        ledger.set(good)
        ledger.set(ReviewRecord(key: good.key, head: good.head, phase: .queued, auto: true, queuedAt: 20))
        ledger.settleAfterRestart(now: 30)
        XCTAssertEqual(ledger.record(good.key, head: good.head), good, "queued when the notch quit: the result comes back")
        ledger.set(ReviewRecord(key: good.key, head: good.head, phase: .queued, auto: true, queuedAt: 40))
        ledger.drop(good.key, head: good.head)
        XCTAssertEqual(ledger.record(good.key, head: good.head), good)
        XCTAssertNil(ledger.lastDone)
    }

    func testTheGoodRunsFilesGoBackToTheTop() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("restore-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        func put(_ text: String, _ name: String) { try? text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        func read(_ name: String) -> String? { try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) }
        put(#"{"result":"…VERDICT: REQUEST CHANGES","is_error":false}"#, "out.json")
        put("Two should-fix findings.\nVERDICT: REQUEST CHANGES", "report.md")
        put(#"{"gate":"NOT_READY"}"#, "gate.json")
        ReviewRuns.finish(folder)
        ReviewRuns.begin(folder)
        // The second run: an API error, written the way a run before this fix wrote it (report.md = the error).
        put(#"{"result":"API Error: Can't reach the API server","is_error":true}"#, "out.json")
        put("API Error: Can't reach the API server", "report.md")
        XCTAssertEqual(ReviewRuns.restoreLastGood(folder), 1)
        XCTAssertEqual(ReviewRuns.numbers(folder), [1, 2], "the failed run is kept too")
        XCTAssertEqual(read("report.md"), "Two should-fix findings.\nVERDICT: REQUEST CHANGES")
        XCTAssertEqual(read("gate.json"), #"{"gate":"NOT_READY"}"#)
        XCTAssertFalse(ReviewRuns.isGood(folder.appendingPathComponent("runs/2")))
        // A folder with no good run is left as it is.
        let lone = fm.temporaryDirectory.appendingPathComponent("restore-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: lone, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: lone) }
        try Data(#"{"is_error":true}"#.utf8).write(to: lone.appendingPathComponent("out.json"))
        XCTAssertNil(ReviewRuns.restoreLastGood(lone))
        XCTAssertTrue(fm.fileExists(atPath: lone.appendingPathComponent("out.json").path))
    }
}

/// A pass whose app quit (the shape of a real run: marked "interrupted" while the process went on for half an hour).
final class RunMarkerTests: XCTestCase {
    func testAnUntrackedPassIsStoppedAndNothingElseIsTouched() throws {
        let mark = RunMarker(pid: 4242, started: 1_000, path: "/opt/tools/claude", owner: 100)
        XCTAssertEqual(mark.verdict(live: (1_000.2, "/opt/tools/claude"), ownerRuns: false), .stop, "the app is gone, the pass runs: stop it")
        XCTAssertEqual(mark.verdict(live: (1_000, "/opt/tools/claude"), ownerRuns: true), .tracked, "its app still runs it")
        XCTAssertEqual(mark.verdict(live: nil, ownerRuns: false), .gone)
        XCTAssertEqual(mark.verdict(live: (2_000, "/opt/tools/claude"), ownerRuns: false), .notOurs, "a reused pid is never signalled")
        XCTAssertEqual(mark.verdict(live: (1_000, "/usr/bin/other"), ownerRuns: false), .notOurs)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mark-\(UUID().uuidString).pid")
        defer { try? FileManager.default.removeItem(at: url) }
        mark.write(to: url)
        XCTAssertEqual(RunMarker.read(url), mark)
        XCTAssertEqual(RunMarker.fileName(reply: true), "reply-run.pid")
    }

    // MARK: restart cleanup scope

    func testRestartRemovesOnlyThisRunsReviewerReports() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("restart-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let folder = root.appendingPathComponent("web-app-118-a1b2c3d4e5f6", isDirectory: true)
        let other = root.appendingPathComponent("web-app-119-ffffffffffff", isDirectory: true)
        for dir in [folder, other, folder.appendingPathComponent("runs/1"), folder.appendingPathComponent("lens-fake-1.md.d")] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        for name in ["lens-security-1.md", "lens-tests-2b.md", "report.md", "brief.md", "chat.json", "notes-lens-data-1.md", "lens-data-x.md"] {
            try "x".write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try "x".write(to: folder.appendingPathComponent("runs/1/lens-security-1.md"), atomically: true, encoding: .utf8)
        try "keep".write(to: other.appendingPathComponent("lens-security-1.md"), atomically: true, encoding: .utf8)
        // A link named like a report, pointing outside, is not followed or removed through.
        let target = root.appendingPathComponent("outside.md")
        try "outside".write(to: target, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: folder.appendingPathComponent("lens-link-1.md"), withDestinationURL: target)

        XCTAssertEqual(ReviewRuns.lensReports(in: folder).map(\.lastPathComponent), ["lens-security-1.md", "lens-tests-2b.md"])
        XCTAssertEqual(ReviewRuns.clearForRestart(folder), 2)

        func has(_ dir: URL, _ name: String) -> Bool { fm.fileExists(atPath: dir.appendingPathComponent(name).path) }
        XCTAssertFalse(has(folder, "lens-security-1.md"))
        XCTAssertFalse(has(folder, "lens-tests-2b.md"))
        for kept in ["report.md", "brief.md", "chat.json", "notes-lens-data-1.md", "lens-data-x.md", "runs/1/lens-security-1.md"] { XCTAssertTrue(has(folder, kept), kept) }
        XCTAssertTrue(has(other, "lens-security-1.md"), "another review's folder is never touched")
        XCTAssertTrue(fm.fileExists(atPath: target.path), "a link is never followed")
        XCTAssertNotNil((try? fm.destinationOfSymbolicLink(atPath: folder.appendingPathComponent("lens-link-1.md").path)))
        XCTAssertTrue(has(folder, "runs/2/report.md"), "the stopped run's result files are saved before its reviewer reports go")
        XCTAssertEqual(ReviewRuns.clearForRestart(folder), 0, "a second restart finds no reviewer report")
    }
}
