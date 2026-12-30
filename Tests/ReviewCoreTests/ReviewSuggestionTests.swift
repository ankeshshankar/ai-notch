import XCTest
@testable import ReviewCore

final class ReviewSuggestionTests: XCTestCase {
    let head = "abcdef123456"

    func record(_ gate: String? = nil, verdict: ReviewVerdict = .approve, blocking: Int = 0, head: String = "abcdef123456") -> ReviewRecord {
        var r = ReviewRecord(key: "w/r#1", head: head, phase: .done, auto: false, queuedAt: 0)
        r.verdict = verdict
        r.findings = ReviewFindings(blocking: blocking)
        r.mergeGate = gate.flatMap { GateFile.parse(Data($0.utf8)) }
        return r
    }
    func pipe(_ state: PipelineFacts.State, failed: [String] = [], notRun: [String] = [], number: Int? = 7) -> PipelineFacts {
        var steps = [PipelineFacts.Step(id: 0, name: "Lint", state: .passed)]
        for f in failed { steps.append(.init(id: steps.count, name: f, state: .failed, tests: ["a", "b"])) }
        for n in notRun { steps.append(.init(id: steps.count, name: n, state: .notRun)) }
        return PipelineFacts(state: state, steps: steps, number: number)
    }
    func make(_ r: ReviewRecord?, _ p: PipelineFacts, head: String? = "abcdef123456") -> ReviewSuggestion? { ReviewSuggestion.make(record: r, currentHead: head, pipeline: p, cards: []) }
    func red(_ cause: String, gate: String) -> String { "{\"gate\":\"\(gate)\",\"ci\":{\"state\":\"red\",\"run\":7,\"failed\":[{\"step\":\"Unit tests\",\"lines\":[\"x\"]}]\(cause)}}" }

    func testNoFinishedReviewNoSuggestion() {
        XCTAssertNil(make(nil, pipe(.passed)))
        for phase in [ReviewPhase.queued, .reviewing, .failed, .cancelled] { var r = record(); r.phase = phase; XCTAssertNil(make(r, pipe(.passed))) }
    }

    func testTheGateDecidesTheSuggestion() {
        XCTAssertEqual(make(record(#"{"gate":"READY","ci":{"state":"green"}}"#), pipe(.passed))?.title, "Suggests: approve")
        XCTAssertEqual(make(record(red(#","cause":"this_pr","causeReason":"The search returns nothing""#, gate: "NOT_READY")), pipe(.failed, failed: ["Unit tests"]))?.title, "Suggests: don\u{2019}t approve yet")
        XCTAssertEqual(make(record(red(#","cause":"unknown""#, gate: "NEEDS_LOOK")), pipe(.failed, failed: ["Unit tests"]))?.title, "Needs your look")
    }

    func testAnOlderReviewSaysTheCauseWasNotChecked() {
        let s = make(record(red("", gate: "NOT_READY")), pipe(.failed, failed: ["Unit tests"]))
        XCTAssertEqual(s?.kind, .notYet)
        XCTAssertTrue(s?.reasons.contains { $0.text == "Unit tests failed. The check did not judge the cause" } == true, "\(s?.reasons ?? [])")
        // No gate file at all, a red pipeline: the call stays with me.
        XCTAssertEqual(make(record(), pipe(.failed, failed: ["Unit tests"]))?.kind, .look)
    }

    func testAJudgedCauseIsShownOnlyForTheSameRun() {
        let r = record(red(#","cause":"not_this_pr","causeReason":"It failed in payments""#, gate: "READY"))
        XCTAssertTrue(make(r, pipe(.failed, failed: ["Unit tests"]))!.reasons.contains { $0.tone == .minor && $0.text == "Unit tests failed, looks unrelated: it failed in payments" })
        XCTAssertFalse(make(r, pipe(.failed, failed: ["Unit tests"], number: 8))!.reasons.contains { $0.text.contains("payments") })
    }

    func testOutOfDate() {
        let green = #"{"gate":"READY","ci":{"state":"green"}}"#
        XCTAssertEqual(make(record(green), pipe(.passed))?.outOfDate, [])
        XCTAssertEqual(make(record(green), pipe(.passed), head: "ffffffffffff")?.outOfDate, ["New commits since this review"])
        XCTAssertEqual(make(record(green), pipe(.failed, failed: ["Unit tests"]))?.outOfDate, ["The pipeline failed after this check"])
        XCTAssertEqual(make(record(red("", gate: "NOT_READY")), pipe(.passed))?.outOfDate, ["The pipeline passed after this check"])
        XCTAssertEqual(make(record(red("", gate: "NOT_READY")), pipe(.failed, failed: ["Lint"]))?.outOfDate, ["The pipeline now fails at another step"])
        XCTAssertNil(make(record(green), pipe(.running))?.main, "out of date: no button is the main one")
        XCTAssertEqual(make(record(green), pipe(.passed))?.main, .approve)
        XCTAssertEqual(make(record(red("", gate: "NOT_READY")), pipe(.failed, failed: ["Unit tests"]))?.main, .requestChanges)
    }

    func testReasonsAreAtMostThree() {
        for state in PipelineFacts.State.allCases { XCTAssertTrue((1...3).contains(make(record(blocking: 2), pipe(state))!.reasons.count), "\(state)") }
    }

    // MARK: The confirm

    func confirm(_ action: ReviewAction, _ r: ReviewRecord, _ p: PipelineFacts, cards: [SuggestedComment] = [], open: Int? = 0) -> [ReviewCaution] {
        ConfirmFacts(action: action, record: r, currentHead: head, pipeline: p, cards: cards, myOpen: open).cautions
    }

    func testTheConfirmNamesEveryFailingStep() {
        let c = confirm(.approve, record(), pipe(.failed, failed: ["Unit tests", "Lint 2"], notRun: ["Build", "Bundle"]))
        XCTAssertEqual(c.filter { $0.kind == .failedStep }.map(\.text), ["Unit tests failed", "Lint 2 failed"])
        XCTAssertEqual(c.first { $0.kind == .failedStep }?.value, "2 tests")
        XCTAssertEqual(c.first { $0.kind == .notRun }?.text, "Build, Bundle")
        XCTAssertEqual(pipe(.failed, failed: ["a"]).failingWords, "with 1 failing step")
        XCTAssertEqual(pipe(.failed).failingWords, "with a failed pipeline")
        XCTAssertNil(pipe(.passed).failingWords)
    }

    /// Whatever is wrong is a warning, for both actions and every state of the pipeline.
    func testAnythingButAPassedPipelineIsNamed() {
        for action in [ReviewAction.approve, .requestChanges] { for state in PipelineFacts.State.allCases {
            let c = confirm(action, record(#"{"gate":"READY","ci":{"state":"green"}}"#), pipe(state, failed: state == .failed ? ["Unit tests"] : []))
            XCTAssertEqual(c.contains { [.pipeline, .failedStep].contains($0.kind) }, state != .passed, "\(state)")
        } }
    }

    func testMustChangeOpenCommentsAndTheOldSuggestion() {
        let cards = [SuggestedComment(id: "1", severity: .blocking, title: "Search ignores the filter", body: "b"), SuggestedComment(id: "2", severity: .nit, title: "n", body: "b")]
        let c = confirm(.approve, record(#"{"gate":"NOT_READY","ci":{"state":"green"},"othersOpen":[{"id":1,"author":"Sam Poe","asks":true,"severity":"major"}]}"#, blocking: 1), pipe(.failed, failed: ["Unit tests"]), cards: cards, open: 2)
        XCTAssertTrue(c.contains { $0.kind == .mustChange && $0.text == "Must change: Search ignores the filter" })
        XCTAssertTrue(c.contains { $0.kind == .openComments && $0.text == "2 comments of yours still open" })
        XCTAssertTrue(c.contains { $0.kind == .openComments && $0.text.hasPrefix("Sam Poe") })
        XCTAssertTrue(c.contains { $0.kind == .outOfDate && $0.value == "The pipeline failed after this check" })
        XCTAssertTrue(c.contains { $0.kind == .against })
        XCTAssertTrue(confirm(.approve, record(blocking: 2), pipe(.passed)).contains { $0.text == "2 things must change" }, "counted in the report, not on a card")
        XCTAssertTrue(confirm(.approve, record(), pipe(.passed), open: nil).contains { $0.text.contains("couldn\u{2019}t be read") })
    }

    func testNothingWrongIsNoWarning() {
        let facts = ConfirmFacts(action: .approve, record: record(#"{"gate":"READY","ci":{"state":"green"}}"#), currentHead: head, pipeline: pipe(.passed))
        XCTAssertFalse(facts.hasWarnings, "\(facts.cautions)")
        XCTAssertFalse(facts.cautions.isEmpty)
        XCTAssertTrue(confirm(.requestChanges, facts.record, pipe(.passed)).contains { $0.text == "The review suggests: approve" })
    }

    // MARK: Log lines

    func testLogLines() {
        let log = ["2026-12-23T10:00:00.123Z  \u{25CF} Visitor list finds a guest", "   Expected 1 guest,   received 0", "0 failed", "npm ERR! code ELIFECYCLE", "done"]
        XCTAssertEqual(LogErrorLines.pick(log), ["\u{25CF} Visitor list finds a guest", "Expected 1 guest, received 0"])
        XCTAssertEqual(LogErrorLines.pick(["one", "two", "three", "four"]), ["two", "three", "four"], "nothing named: the end of the log")
        XCTAssertEqual(LogErrorLines.pick([]), [])
        let long = LogErrorLines.pick(["error " + String(repeating: "word ", count: 60)])[0]
        XCTAssertTrue(long.count <= LogErrorLines.length && long.hasSuffix("word\u{2026}"), "cut at a space: \(long)")
    }
}
