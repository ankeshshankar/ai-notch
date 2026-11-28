import XCTest
@testable import ReviewCore

final class ReviewModelPickerTests: XCTestCase {
    private func value(after flag: String, in args: [String]) -> String? {
        args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    }

    func testArgumentsCarryEachModel() {
        let ids = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-fable-5-2"]
        XCTAssertEqual(ReviewModel.allCases.map(\.rawValue), ids)
        for model in ReviewModel.allCases {
            let full = ReviewCommand.arguments(prNumber: 5, scratch: "/tmp/s", skill: "x", agentsJSON: "{}", model: model)
            XCTAssertEqual(value(after: "--model", in: full), model.rawValue)
            let follow = FollowUp.arguments(scratch: "/tmp/s", hookCommand: nil, prompt: "p", model: model.rawValue)
            XCTAssertEqual(value(after: "--model", in: follow), model.rawValue)
        }
        // Unchanged default: Opus.
        let plain = ReviewCommand.arguments(prNumber: 5, scratch: "/tmp/s", skill: "x", agentsJSON: "{}")
        XCTAssertEqual(value(after: "--model", in: plain), "claude-opus-5-5")
    }

    func testSubagentsAreForcedOnlyForSonnetAndFable() {
        var env = ["CLAUDE_CODE_SUBAGENT_MODEL": "claude-haiku-5-5", "KEEP": "1"]
        ReviewModel.apply(.opus, to: &env)
        XCTAssertNil(env["CLAUDE_CODE_SUBAGENT_MODEL"])
        XCTAssertNil(env["CLAUDE_CODE_SUBAGENT_MODEL_FORCE"])
        XCTAssertEqual(env["KEEP"], "1")
        ReviewModel.apply(.sonnet, to: &env)
        XCTAssertEqual(env["CLAUDE_CODE_SUBAGENT_MODEL"], "claude-sonnet-5-5")
        XCTAssertEqual(env["CLAUDE_CODE_SUBAGENT_MODEL_FORCE"], "1")
        ReviewModel.apply(.fable, to: &env)
        XCTAssertEqual(env["CLAUDE_CODE_SUBAGENT_MODEL"], "claude-fable-5-2")
        ReviewModel.apply(nil, to: &env)
        XCTAssertNil(env["CLAUDE_CODE_SUBAGENT_MODEL"])
        XCTAssertNil(env["CLAUDE_CODE_SUBAGENT_MODEL_FORCE"])
    }

    func testLedgerRoundTripKeepsTheModel() throws {
        var ledger = ReviewLedger()
        var record = ReviewRecord(key: "acme/web#5", head: "a1b2c3d4e5f6", phase: .done, auto: false, queuedAt: 1)
        record.model = ReviewModel.fable.rawValue
        ledger.set(record)
        let back = try JSONDecoder().decode(ReviewLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(back.record("acme/web#5", head: "a1b2c3d4e5f6")?.reviewModel, .fable)
        XCTAssertEqual(back.lastModel("acme/web#5"), .fable)
    }

    func testOldRecordWithNoModelReadsAsOpus() throws {
        let old = #"{"version":1,"records":{"acme/web#5@a1b2c3d4e5f6":{"key":"acme/web#5","head":"a1b2c3d4e5f6","phase":"done","auto":true,"queuedAt":1}}}"#
        let ledger = try JSONDecoder().decode(ReviewLedger.self, from: Data(old.utf8))
        let record = try XCTUnwrap(ledger.record("acme/web#5", head: "a1b2c3d4e5f6"))
        XCTAssertNil(record.model)
        XCTAssertEqual(record.reviewModel, .opus)
        XCTAssertEqual(ReviewModel.of(id: "claude-unknown"), .opus)
    }

    func testFollowUpAndReReviewReuseTheLastModelUnlessPicked() {
        var ledger = ReviewLedger()
        var first = ReviewRecord(key: "acme/web#5", head: "a1b2c3d4e5f6", phase: .done, auto: false, queuedAt: 1)
        first.model = ReviewModel.sonnet.rawValue
        first.finishedAt = 2
        ledger.set(first)
        let last = ledger.lastModel("acme/web#5")
        XCTAssertEqual(ReviewModel.resolve(picked: nil, last: last, fallback: .fable), .sonnet)
        XCTAssertEqual(ReviewModel.resolve(picked: .opus, last: last, fallback: .fable), .opus)
        // A pull request with no review yet takes the default from Setup.
        XCTAssertEqual(ReviewModel.resolve(picked: nil, last: ledger.lastModel("acme/web#9"), fallback: .fable), .fable)
        // A newer record without a model (from before the picker) reads as Opus: the pull request's last model.
        var newer = ReviewRecord(key: "acme/web#5", head: "b2c3d4e5f6a7", phase: .done, auto: false, queuedAt: 3)
        newer.finishedAt = 4
        ledger.set(newer)
        XCTAssertEqual(ledger.lastModel("acme/web#5"), .opus)
    }

    func testDefaultIsStoredAndOldValueReadsAsOpus() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "review-model-test-\(UUID().uuidString)"))
        XCTAssertEqual(ReviewModel.loadDefault(defaults), .opus)
        ReviewModel.saveDefault(.fable, defaults)
        XCTAssertEqual(ReviewModel.loadDefault(defaults), .fable)
    }
}
