import XCTest
import NotchCore
@testable import DashCore

/// When to tell that an agent stands still, on made-up stops. Times are minutes from zero.
final class AgentWatchTests: XCTestCase {
    private func m(_ v: Double) -> Double { 1_800_000_000 + v * 60 }
    private func stuck(_ who: String, _ since: Double) -> AgentStop { AgentStop(kind: .stuck, session: "s", agent: who, name: who, chat: "Chat", since: m(since)) }
    private func waits(_ who: String, _ since: Double, _ question: String? = nil) -> AgentStop { AgentStop(kind: .waits, session: "s", agent: who, name: who, chat: "Chat", since: m(since), question: question) }

    func testOneAlertForEachStop() {
        var watch = AgentWatch()
        XCTAssertEqual(watch.step([], next: [m(10)], now: m(5)), [])
        XCTAssertEqual(watch.step([stuck("a", 0)], now: m(10)).map(\.name), ["a"])
        for t in stride(from: 10.02, to: 400, by: 7) { XCTAssertEqual(watch.step([stuck("a", 0)], now: m(t)), [], "never again at \(t)") }
        // It moves, then stops again: another stop.
        XCTAssertEqual(watch.step([], now: m(401)), [])
        XCTAssertEqual(watch.step([stuck("a", 402)], now: m(412)).map(\.name), ["a"])
    }

    func testARestartTellsNothingTwice() {
        var watch = AgentWatch()
        _ = watch.step([stuck("a", 0), waits("b", 2)], now: m(12))
        var again = AgentWatch(told: watch.told, muted: watch.muted)
        XCTAssertEqual(again.step([stuck("a", 0), waits("b", 2)], now: m(13)), [])
        // The same last sign read again, a moment earlier.
        XCTAssertEqual(again.step([stuck("a", -0.01)], now: m(14)), [])
    }

    func testThoseThatStopWithinAMinuteAreOneLine() {
        var watch = AgentWatch()
        XCTAssertEqual(watch.step([stuck("a", 0)], next: [m(10.5), m(10.9)], now: m(10)), [], "two more are about to")
        XCTAssertEqual(watch.step([stuck("a", 0), stuck("b", 0.5)], next: [m(10.9)], now: m(10.5)), [])
        XCTAssertEqual(watch.step([stuck("a", 0), stuck("b", 0.5), stuck("c", 0.9)], now: m(10.9)).map(\.name), ["a", "b", "c"])
        XCTAssertEqual(watch.step([stuck("a", 0), stuck("b", 0.5), stuck("c", 0.9)], now: m(11)), [])
    }

    func testTheWaitForOthersEnds() {
        var watch = AgentWatch()
        // One that is due soon again and again never holds the first back for more than a minute.
        XCTAssertEqual(watch.step([stuck("a", 0)], next: [m(10.9)], now: m(10)), [])
        XCTAssertEqual(watch.step([stuck("a", 0)], next: [m(10.95)], now: m(10.9)), [])
        XCTAssertEqual(watch.step([stuck("a", 0)], next: [m(11.5)], now: m(11)).count, 1)
        // The other moved on: told at once, alone.
        var second = AgentWatch()
        XCTAssertEqual(second.step([stuck("a", 0)], next: [m(10.5)], now: m(10)), [])
        XCTAssertEqual(second.step([stuck("a", 0)], next: [m(19)], now: m(10.3)).count, 1)
    }

    func testAQuestionComesFirst() {
        var watch = AgentWatch()
        XCTAssertEqual(watch.step([stuck("a", 0), waits("b", 0.2), waits("c", 0.1)], now: m(11)).map(\.name), ["c", "b", "a"])
    }

    func testNotNowHoldsUntilItMoves() {
        var watch = AgentWatch()
        _ = watch.step([stuck("a", 0)], now: m(10))
        watch.mute([stuck("a", 0)])
        XCTAssertTrue(watch.isMuted(stuck("a", 0)))
        XCTAssertFalse(watch.isMuted(stuck("a", 30)))
        XCTAssertFalse(watch.isMuted(waits("a", 0)))
        XCTAssertEqual(watch.step([stuck("a", 30)], now: m(40)).count, 1)
    }

    func testOldNotesGoButNotThoseOfAStopThatLasts() {
        var watch = AgentWatch()
        _ = watch.step([stuck("a", 0), stuck("b", 0)], now: m(10))
        XCTAssertEqual(watch.step([stuck("a", 0)], now: m(3 * 1440)), [], "still the same stop")
        XCTAssertEqual(Array(watch.told.keys), [stuck("a", 0).who])
    }

    func testTheWords() {
        XCTAssertEqual(StopWords.stuck([stuck("Phone checker", 0)]), "Phone checker looks stuck")
        XCTAssertEqual(StopWords.stuckLine([stuck("Phone checker", 0)], now: m(12)), "No step for 12 min, and nothing is running.")
        let three = [stuck("Phone checker", 0), stuck("Price checker", 0), stuck("Parcel search", 0)]
        XCTAssertEqual(StopWords.stuck(three), "3 agents look stuck")
        XCTAssertEqual(StopWords.stuckLine(three, now: m(12)), "Phone checker, Price checker and Parcel search.")
        XCTAssertEqual(StopWords.names(["A", "B", "C", "D", "E"]), "A, B, C and 2 more")
        XCTAssertEqual(StopWords.asks(waits("Stage data", 0)), "Stage data waits for you")
        XCTAssertEqual(StopWords.asks(waits("Stage data", 0, "Which one?")), "Which one?")
        XCTAssertEqual(StopWords.asksLine(waits("Stage data", 0), now: m(4)), "Stage data has waited 4 min for your answer.")
    }

    func testTheNotification() {
        func said(_ s: [AgentStop]) -> [String] { StopWords.notice(s, now: m(12)).map { [$0.title, $0.body, "\($0.asks)"] } ?? [] }
        XCTAssertEqual(said([]), [])
        XCTAssertEqual(said([stuck("Phone checker", 0)]), ["Phone checker looks stuck", "No step for 12 min, and nothing is running.", "false"])
        XCTAssertEqual(said([stuck("A", 0), stuck("B", 0)]), ["2 agents look stuck", "A and B.", "false"])
        XCTAssertEqual(said([waits("Stage data", 0, "May I?")]), ["Stage data has a question", "May I?", "true"])
        XCTAssertEqual(said([waits("Stage data", 0)]), ["Stage data waits for you", "Stage data has waited 12 min for your answer.", "true"])
        XCTAssertEqual(said([waits("Stage data", 0, "May I?"), waits("Other", 1), stuck("A", 0)]), ["Stage data has a question", "May I? Other waits for you too. A looks stuck.", "true"])
    }

    // MARK: Quiet, with nothing that explains it

    private func step(_ at: Double, _ end: Double?, _ sort: AgentStepSort = .read) -> AgentStep { AgentStep(id: "s\(at)", at: m(at), end: end.map(m), sort: sort, doing: "Doing", did: "Did") }
    private func run(_ edit: (inout BranchAgent) -> Void = { _ in }, kids: [BranchAgent] = [], chatOver: Bool = false) -> BranchRun {
        var a = BranchAgent(id: "a", parent: "chat", name: "a", from: m(0), steps: [step(1, 1.1), step(4, 4.2)])
        edit(&a)
        return BranchRun([BranchAgent(id: "chat", parent: nil, name: "Main chat", from: m(0), to: chatOver ? m(5) : nil), a] + kids)
    }

    func testQuietSince() {
        XCTAssertEqual(run().quietSince("a", at: m(14.2)), m(4.2))
        XCTAssertNil(run { $0.steps.append(step(5, nil, .run)) }.quietSince("a", at: m(60)), "a command runs, however long")
        XCTAssertNil(run { $0.works = [.init(what: "x", from: m(3))] }.quietSince("a", at: m(60)), "a command runs behind it")
        XCTAssertEqual(run { $0.works = [.init(what: "x", from: m(3), to: m(9))] }.quietSince("a", at: m(60)), m(9), "quiet since it ended")
        XCTAssertNil(run { $0.asks = [.init(text: "?", from: m(5))] }.quietSince("a", at: m(60)), "it waits for you")
        XCTAssertNil(run(kids: [BranchAgent(id: "b", parent: "a", name: "b", from: m(4))]).quietSince("a", at: m(60)), "its helper is at work")
        XCTAssertNil(run { $0.to = m(6) }.quietSince("a", at: m(60)), "it is over")
        XCTAssertNil(run().quietSince("chat", at: m(60)), "the chat has a helper at work")
        XCTAssertNil(run { $0.to = m(6) }.quietSince("gone", at: m(60)))
        XCTAssertEqual(run { $0.steps.append(step(5, nil)) }.quietSince("a", at: m(60)), m(5), "a call that never came back")
    }

    /// The same rule as the Branches page at its ten minutes.
    func testItAgreesWithTheBranchesPage() {
        for t in stride(from: 5.0, to: 40, by: 0.5) {
            for r in [run(), run { $0.steps.append(step(5, nil, .run)) }, run { $0.steps.append(step(5, nil)) }, run(kids: [BranchAgent(id: "b", parent: "a", name: "b", from: m(4))])] {
                let looks = r.state(of: "a", at: m(t)).kind == .stuck
                XCTAssertEqual(r.quietSince("a", at: m(t)).map { m(t) - $0 >= BranchRun.stuckAfter } ?? false, looks, "at \(t)")
            }
        }
    }
}
