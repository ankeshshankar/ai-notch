import XCTest
@testable import NotchCore

final class AutomaticRunsTests: XCTestCase {
    private func lane(_ id: String, at start: Double = 100, automatic: Bool = true, by parent: String? = nil) -> DayLane {
        DayLane(id: id, title: id, requests: [DayRequest(id: "r", title: "x", start: start, end: start + 5, outcome: .finished)], isAutomatic: automatic, parent: parent)
    }
    private func state(_ id: String, by starter: Starter = .script, parent: String? = nil) -> SessionState {
        var s = SessionState(id: id, cwd: "/w", now: 100)
        s.startedBy = starter.rawValue; s.parentId = parent
        return s
    }

    func testARunCountsForTheChatThatStartedIt() {
        let runs = AutomaticRuns(day: [lane("mine", automatic: false), lane("old", at: 10), lane("new", at: 50, by: "mine"), lane("newer", at: 70, by: "mine")],
                                 folded: [state("live", by: .chat, parent: "mine"), state("script")], shown: [state("mine", by: .person)])
        XCTAssertEqual(runs.under, ["mine": ["live", "newer", "new"]], "the live one first, then the newest")
        XCTAssertEqual(runs.others, ["script", "old"])
        XCTAssertEqual(runs.count, 5)
    }

    func testARunOfARunCountsForYourChat() {
        let day = [lane("mine", automatic: false), lane("a", by: "mine"), lane("b", by: "a"), lane("lost", by: "gone"), lane("x", by: "y"), lane("y", by: "x")]
        let runs = AutomaticRuns(day: day, folded: [], shown: [])
        XCTAssertEqual(runs.under["mine"]?.sorted(), ["a", "b"])
        XCTAssertEqual(Set(runs.others), ["lost", "x", "y"], "a chat nobody knows, and a circle, have no chat of yours")
    }

    func testARunThatAsksIsNotCountedWhileItStandsAmongYourChats() {
        let day = [lane("mine", automatic: false), lane("asks", by: "mine"), lane("below", by: "asks")]
        let runs = AutomaticRuns(day: day, folded: [], shown: [state("mine", by: .person), state("asks", by: .chat, parent: "mine")])
        XCTAssertEqual(runs.under, ["mine": ["below"]], "and a run below it still finds your chat")
        XCTAssertEqual(AutomaticRuns(day: day, folded: [], shown: []).under["mine"]?.count, 2)
    }

    func testWhatIsKnownNowWinsOverTheLog() {
        let runs = AutomaticRuns(day: [lane("mine", automatic: false), lane("other", automatic: false), lane("r", by: "other"), lane("turned", automatic: false)],
                                 folded: [state("r", by: .chat, parent: "mine"), state("turned")], shown: [])
        XCTAssertEqual(runs.under, ["mine": ["r"]])
        XCTAssertEqual(runs.others, ["turned"], "known as automatic by now, whatever its log said")
    }

    func testWords() {
        XCTAssertEqual(AutomaticRuns.words(1), "1 automatic run")
        XCTAssertEqual(AutomaticRuns.words(28), "28 automatic runs")
    }
}
