import XCTest
import NotchCore
@testable import DashCore

/// The Branches map: folding, packing, the stuck rule and the words, on made-up runs. Times are minutes from zero.
final class BranchesTests: XCTestCase {
    private func m(_ v: Double) -> Double { 1_800_000_000 + v * 60 }
    private func step(_ at: Double, _ end: Double? = nil, _ sort: AgentStepSort = .read, open: Bool = false) -> AgentStep {
        AgentStep(id: "s\(at)", at: m(at), end: open ? nil : m(end ?? at + 0.1), sort: sort, doing: "Doing \(Int(at))", did: "Did \(Int(at))")
    }
    private func agent(_ id: String, _ parent: String? = "chat", _ from: Double, _ to: Double? = nil, steps: [AgentStep] = []) -> BranchAgent {
        BranchAgent(id: id, parent: parent, name: id, from: m(from), to: to.map(m), result: to == nil ? nil : "ok", steps: steps)
    }
    private func chat(_ to: Double? = nil) -> BranchAgent { BranchAgent(id: "chat", parent: nil, name: "Main chat", from: m(0), to: to.map(m)) }
    private func layout(_ run: BranchRun, at t: Double, all: Bool = false, room: Double = 600, selected: String? = nil, from: Double = 0) -> BranchLayout {
        var sides = BranchLayout.Sides(); sides.give(run, at: m(t))
        return BranchLayout(run, scale: .init(start: m(from), now: m(t), left: 34, edge: 880), sides: sides, all: all, selected: selected, top: 46, bottom: 12, room: room) { Double($0.name.count + $0.resultWords.count) * 7 + 10 }
    }

    // MARK: Several chats

    func testAChatCountsItselfOnlyWhenItWorksAlone() {
        XCTAssertEqual(BranchRun([chat()]).laneCounts(at: m(5)), [.working: 1])
        let two = BranchRun([chat(), agent("a", "chat", 1), agent("b", "chat", 1, 3)])
        XCTAssertEqual(two.laneCounts(at: m(5)), [.working: 1, .done: 1], "its agent works for it")
        var asks = chat(); asks.asks = [.init(text: "Which?", from: m(4))]
        XCTAssertEqual(BranchRun([asks, agent("a", "chat", 1)]).laneCounts(at: m(5)), [.you: 1, .working: 1])
        XCTAssertEqual(BranchRun([chat(6), agent("b", "chat", 1, 3)]).laneCounts(at: m(9))[.working], nil)
    }

    func testTheMostUrgentComesFirst() {
        var a = agent("a", "chat", 1), b = agent("b", "chat", 1)
        a.asks = [.init(text: "New?", from: m(9))]; b.asks = [.init(text: "Old?", from: m(7))]
        let stuck = agent("c", "chat", 1, steps: [step(2)]), run = BranchRun([chat(), a, b, stuck])
        XCTAssertEqual(run.urgent(at: m(20)).map(\.id), ["b", "a", "c"])
        XCTAssertTrue(run.urgent(at: m(3)).isEmpty)
        // Needs you, stuck, at work with the oldest first, finished with the newest first.
        let old = BranchRun([chat(), agent("x", "chat", 1, steps: [step(19)])], start: m(0)), over = BranchRun([chat(5)]), later = BranchRun([chat(8)])
        let ranks = [run, BranchRun([chat(), stuck]), old, later, over].map { $0.laneRank(at: m(20)) }
        XCTAssertEqual(ranks.map(\.kind), [0, 1, 2, 3, 3])
        XCTAssertLessThan(ranks[3].at, ranks[4].at)
    }

    func testAtMostFourLanesAreOpen() {
        XCTAssertEqual([1, 2, 4, 6, 9].map { BranchLanes($0, room: 574).open }, [1, 2, 4, 4, 2])
        XCTAssertEqual([1, 2, 4, 6].map { BranchLanes($0, room: 362).open }, [1, 2, 2, 1])
        for n in 0...20 {
            for room in stride(from: 100.0, to: 900, by: 50) {
                let l = BranchLanes(n, room: room)
                XCTAssertLessThanOrEqual(l.open, 4)
                if n > 0 { XCTAssertGreaterThanOrEqual(l.height, BranchLanes.least); XCTAssertEqual(l.top(n - 1) + l.height(n - 1), l.total, accuracy: 0.01) }
            }
        }
        // Those that are over fold first, whatever room there is.
        XCTAssertEqual(BranchLanes(3, finished: 2, room: 574).open, 1)
        XCTAssertEqual(BranchLanes(2, finished: 2, room: 574).open, 2)
    }

    func testALaneHoldsEverybodyAtWork() {
        // A finished one's helper that still works hangs on the line before it.
        let run = BranchRun([chat(), agent("a", "chat", 1, 5), agent("b", "a", 2), agent("c", "b", 3)] + (0..<30).map { agent("x\($0)", "chat", 4) })
        var sides = BranchLayout.Sides(); sides.give(run, at: m(10))
        let scale = BranchLayout.Scale(start: m(0), now: m(10), left: 34, edge: 880)
        for height in [112.0, 144, 287, 574] {
            let (l, _) = BranchLayout.lane(run, scale: scale, sides: sides, at: m(10), top: 0, height: height)
            XCTAssertEqual(l.y.count, 33); XCTAssertNil(l.y["a"]); XCTAssertEqual(l.hang["b"], "chat")
            XCTAssertGreaterThan(l.y.values.min()!, 8); XCTAssertLessThan(l.y.values.max()!, height)
            XCTAssertEqual(l.ticks.flatMap(\.agents), ["a"])
        }
        let f = BranchLayout.folded(run.folded(at: m(10)), scale: scale, at: m(10), y: 20)
        XCTAssertEqual(f.y, ["chat": 20]); XCTAssertEqual(f.ticks.count, 1)
    }

    func testAFoldedLaneHasEveryonesSteps() {
        let run = BranchRun([chat(), agent("a", "chat", 1, steps: [step(2), step(3)]), agent("b", "chat", 1, steps: [step(2.5)])])
        XCTAssertEqual(run.folded(at: m(9)).agents["chat"]?.steps.map(\.at), [m(2), m(2.5), m(3)])
    }

    func testNothingStandsRightOfNow() { XCTAssertEqual(BranchLayout.Scale(start: m(0), now: m(10), left: 34, edge: 880).x(m(11)), 880) }

    // MARK: Folding

    func testAFinishedAgentFoldsAfterEightMinutes() {
        let run = BranchRun([chat(), agent("a", "chat", 1, 10)])
        XCTAssertTrue(run.isShown("a", at: m(5)))
        XCTAssertTrue(run.isShown("a", at: m(17.9)))
        XCTAssertFalse(run.isShown("a", at: m(18.1)))
        XCTAssertTrue(run.isShown("a", at: m(40), all: true))
        XCTAssertTrue(run.isShown("a", at: m(40), selected: "a"))
        XCTAssertFalse(run.isShown("a", at: m(0.5)), "not started yet")
        XCTAssertEqual(layout(run, at: 40).ticks.map(\.agents), [["a"]])
        XCTAssertTrue(layout(run, at: 12).ticks.isEmpty)
    }

    func testAFinishedAgentStaysWhileSomeoneBelowItWorks() {
        let run = BranchRun([chat(), agent("a", "chat", 1, 5), agent("b", "a", 2, 6), agent("c", "b", 3)])
        for id in ["a", "b", "c"] { XCTAssertTrue(run.isShown(id, at: m(60)), id) }
        // Every shown line's starter is shown too, at any time, folded or not.
        for t in stride(from: 1.0, to: 80, by: 1) {
            let l = layout(run, at: t)
            for id in l.y.keys where id != "chat" { XCTAssertNotNil(l.y[run.agents[id]?.parent ?? ""], "\(id) at \(t)") }
        }
    }

    func testTicksCloseTogetherAreOne() {
        let run = BranchRun([chat()] + (0..<5).map { agent("a\($0)", "chat", 1, 10 + Double($0) * 0.2) } + [agent("z", "chat", 1, 60)])
        let ticks = layout(run, at: 100).ticks
        XCTAssertEqual(ticks.map(\.agents.count), [5, 1])
    }

    func testAnUnknownStarterOrACircleHangsOnTheChat() {
        let run = BranchRun([chat(), agent("a", "gone", 1), agent("b", "c", 1), agent("c", "b", 1)])
        XCTAssertEqual(run.agents["a"]?.parent, "chat")
        XCTAssertEqual(run.family(of: "chat").count, 4)
        XCTAssertEqual(layout(run, at: 5).y.count, 4)
    }

    // MARK: Packing

    /// No two lines share a place: their spans or their heights are apart. Heads at the edge keep the tightest distance.
    private func check(_ run: BranchRun, at t: Double, all: Bool = false, room: Double = 600, file: StaticString = #filePath, line: UInt = #line) {
        let l = layout(run, at: t, all: all, room: room), scale = BranchLayout.Scale(start: m(0), now: m(t), left: 34, edge: 880)
        let ids = l.y.keys.sorted()
        func span(_ id: String) -> ClosedRange<Double> {
            guard let a = run.agents[id], id != "chat", !run.isLive(id, at: m(t)), let label = l.labels[id] else { return min(880, scale.x(run.agents[id]?.from ?? 0))...2000 }
            return min(scale.x(a.from), label.x)...max(scale.x(a.to ?? 0), label.x + label.width)
        }
        for (i, a) in ids.enumerated() {
            for b in ids[(i + 1)...] where span(a).overlaps(span(b)) {
                let live = run.isLive(a, at: m(t)) && run.isLive(b, at: m(t))
                XCTAssertGreaterThanOrEqual(abs(l.y[a]! - l.y[b]!) + 0.01, (live ? BranchLayout.live : BranchLayout.done) * BranchLayout.tightest, "\(a) and \(b) at \(t)", file: file, line: line)
            }
            XCTAssertTrue((20...(l.height - 8)).contains(l.y[a]!), "\(a) inside", file: file, line: line)
        }
    }

    func testLinesNeverShareAPlace() {
        for count in [0, 1, 17, 40] {
            var all = [chat()]
            for i in 0..<count {
                let parent = i % 4 == 3 ? "a\(i - 1)" : i % 9 == 5 ? "a\(i - 2)" : "chat", from = 1 + Double(i) * 1.3
                all.append(agent("a\(i)", parent, from, i % 3 == 0 ? nil : from + 6 + Double(i % 5) * 4))
            }
            let run = BranchRun(all)
            for t in [2.0, 20, 45, 70, 200] { check(run, at: t); check(run, at: t, all: true); check(run, at: t, all: true, room: 300) }
        }
    }

    func testTheMapGrowsOnlyWhenItMust() {
        XCTAssertEqual(layout(BranchRun([chat()]), at: 5).height, 600)
        XCTAssertEqual(layout(BranchRun([chat()] + (0..<9).map { agent("a\($0)", "chat", 1) }), at: 5).height, 600)
        XCTAssertGreaterThan(layout(BranchRun([chat()] + (0..<40).map { agent("a\($0)", "chat", 1) }), at: 5).height, 1700)
    }

    func testAnAgentKeepsItsSideWhenOthersCome() {
        var sides = BranchLayout.Sides()
        let some = [chat(), agent("a", "chat", 1), agent("b", "chat", 2), agent("c", "chat", 3)]
        sides.give(BranchRun(some), at: m(4))
        let before = sides.up
        sides.give(BranchRun(some + [agent("h", "a", 4), agent("i", "a", 5), agent("d", "chat", 6)]), at: m(7))
        for (id, up) in before { XCTAssertEqual(sides.up[id], up) }
        XCTAssertEqual(before, ["a": true, "b": false, "c": true])
    }

    // MARK: Cost

    func testCostAddsUpAtAnyMoment() {
        var main = chat(), a = agent("a", "chat", 1, 5), b = agent("b", "a", 2), c = agent("c", "chat", 6)
        main.spends = [AgentSpend(at: m(0), cost: 1), AgentSpend(at: m(8), cost: 2)]
        a.spends = [AgentSpend(at: m(2), cost: 0.5)]; b.spends = [AgentSpend(at: m(3), cost: 0.25), AgentSpend(at: m(9), cost: nil)]; c.spends = []
        let run = BranchRun([main, a, b, c])
        XCTAssertEqual(run.money(at: m(0.5)), BranchMoney(sum: 1))
        XCTAssertEqual(run.money(at: m(4)), BranchMoney(sum: 1.75))
        XCTAssertEqual(run.money(at: m(7)), BranchMoney(sum: 1.75, missing: 1), "one that has not told its cost yet")
        XCTAssertEqual(run.money(at: m(10)).words, "at least $3.75")
        XCTAssertEqual(run.money(of: "b", at: m(10)), BranchMoney(sum: 0.25, missing: 1))
        XCTAssertTrue(run.hasNoPrice("b", at: m(10))); XCTAssertFalse(run.hasNoPrice("b", at: m(8))); XCTAssertFalse(run.hasNoPrice("c", at: m(10)))
        XCTAssertNil(run.money(of: "c", at: m(10)).words)
        XCTAssertEqual(run.helpers(of: "chat", at: m(10)), ["c", "b", "a"])
        XCTAssertEqual(run.helpers(of: "a", at: m(1.5)), [])
    }

    // MARK: The stuck rule

    func testTenQuietMinutesLookStuck() {
        let run = BranchRun([chat(), agent("a", "chat", 0, steps: [step(1), step(2)])])
        XCTAssertEqual(run.state(of: "a", at: m(11)).kind, .working)
        let state = run.state(of: "a", at: m(12.2))
        XCTAssertEqual(state.kind, .stuck)
        XCTAssertEqual(state.word, "Looks stuck, quiet for 10 min")
        XCTAssertTrue(state.line.contains("last step"), state.line)
    }

    func testALongCommandIsNotStuck() {
        let run = BranchRun([chat(), agent("a", "chat", 0, steps: [step(1, nil, .run, open: true)])])
        XCTAssertEqual(run.state(of: "a", at: m(1.5)).line, "Doing 1")
        XCTAssertEqual(run.state(of: "a", at: m(26)), BranchState(kind: .working, word: "Working", line: "Doing 1 for 25 min"))
        // The same with a command that goes on behind its call, until it is over.
        var b = agent("b", "chat", 0, steps: [step(1)])
        b.works = [.init(what: "Building the app", from: m(1), to: m(30))]
        let behind = BranchRun([chat(), b])
        XCTAssertEqual(behind.state(of: "b", at: m(20)).line, "Building the app for 19 min")
        XCTAssertEqual(behind.state(of: "b", at: m(35)).kind, .working)
        XCTAssertEqual(behind.state(of: "b", at: m(41)).kind, .stuck)
    }

    func testAReadThatNeverCameBackIsStuck() {
        let run = BranchRun([chat(), agent("a", "chat", 0, steps: [step(1, nil, .read, open: true)])])
        XCTAssertEqual(run.state(of: "a", at: m(5)).line, "Doing 1")
        XCTAssertEqual(run.state(of: "a", at: m(12)).kind, .stuck)
        XCTAssertTrue(run.whyStuck("a", at: m(12)).contains("never came back"))
    }

    func testAnAgentWaitingForItsHelperIsNotStuck() {
        let run = BranchRun([chat(), agent("a", "chat", 0, steps: [step(1)]), agent("b", "a", 1.5, steps: [step(29)])])
        XCTAssertEqual(run.state(of: "a", at: m(30)), BranchState(kind: .waiting, word: "Waiting", line: "Waiting for b"))
        XCTAssertEqual(run.counts(at: m(30)), [.working: 2])
    }

    func testAQuestionComesFirst() {
        var a = agent("a", "chat", 0, steps: [step(1)])
        a.asks = [.init(text: "May I?", from: m(2), to: m(30))]
        let run = BranchRun([chat(), a])
        XCTAssertEqual(run.state(of: "a", at: m(20)), BranchState(kind: .you, word: "Needs you for 18 min", line: "May I?"))
        XCTAssertEqual(run.state(of: "a", at: m(31)).kind, .working)
    }

    func testAnAnswerIsNeverAGuess() {
        func ask(_ a: BranchAgent.Ask.Answer, _ to: Double? = 7) -> BranchAgent.Ask { .init(text: "May I?", from: m(2), to: to.map(m), answer: a) }
        XCTAssertEqual([ask(.yes(nil)), ask(.no(nil)), ask(.pick("Red")), ask(.closed), ask(.unknown)].map(\.mark), [.tick, .cross, .tick, .cross, .dot])
        XCTAssertEqual([ask(.yes(nil)), ask(.no(nil)), ask(.pick("Red")), ask(.closed), ask(.unknown)].map(\.brief), ["Yes, 5 min", "No, 5 min", "Answered, 5 min", "Closed, 5 min", "Answered, 5 min"])
        XCTAssertEqual(ask(.unknown).said, "Answered after 5 min. What you said is not known.")
        XCTAssertEqual(ask(.yes(nil), 2.3).said, "You said yes in under a minute")
        XCTAssertEqual(ask(.yes("Yes, go on")).said, "You said \u{201C}Yes, go on\u{201D} after 5 min")
        XCTAssertEqual(BranchAgent.Ask.answer(nil), .unknown)
        XCTAssertTrue(ask(.unknown, nil).isOpen(at: m(50)))
        XCTAssertFalse(ask(.yes(nil)).isAnswered(at: m(6.9))); XCTAssertTrue(ask(.yes(nil)).isAnswered(at: m(7)))
    }

    func testTheTimeLineKnowsEveryWait() {
        var a = agent("a", "chat", 1); a.asks = [.init(text: "May I?", from: m(2), to: m(5), answer: .yes(nil)), .init(text: "And this?", from: m(8))]
        var c = chat(); c.asks = [.init(text: "Which one?", from: m(3), to: m(4), answer: .pick("Red"))]
        let run = BranchRun([c, a])
        XCTAssertEqual(run.waits(until: m(10)), [m(2)...m(5), m(3)...m(4), m(8)...m(10)])
        XCTAssertEqual(run.waits(until: m(2.5)), [m(2)...m(2.5)])
        XCTAssertEqual(run.answered("a", at: m(6)).map(\.text), ["May I?"])
        XCTAssertEqual(run.answered("a", at: m(3)).count, 0)
        XCTAssertTrue(run.moments(until: m(10)).contains { $0.words == "Main chat asks you" })
    }

    func testTheChatWaitsReadsAndRests() {
        let run = BranchRun([chat(3), agent("a", "chat", 1, 10), agent("b", "chat", 1, 20)])
        XCTAssertEqual(run.state(of: "chat", at: m(5)).line, "Waiting for 2 agents")
        XCTAssertEqual(run.state(of: "chat", at: m(15)).line, "Waiting for b")
        XCTAssertEqual(run.state(of: "chat", at: m(25)).kind, .done)
        XCTAssertEqual(BranchRun([chat(), agent("a", "chat", 1, 10), agent("b", "chat", 1)]).state(of: "chat", at: m(10.5)).line, "Reading what a did")
    }

    func testNothingIsMadeUpAboutAFinishedAgent() {
        var a = agent("a", "chat", 0, 5); a.result = nil
        XCTAssertEqual(BranchRun([chat(), a]).state(of: "a", at: m(6)).line, "Finished")
        a.outcome = .stopped
        XCTAssertEqual(BranchRun([chat(), a]).state(of: "a", at: m(6)).line, "Stopped")
    }

    // MARK: Bars, grid, marks

    func testManyStepsInOnePlaceAreOneBar() {
        let steps = (0..<3000).map { step(Double($0) / 60, nil, $0 % 5 == 0 ? .run : .edit) }
        let scale = BranchLayout.Scale(start: m(0), now: m(50), left: 0, edge: 800)
        let bars = BranchLayout.bars(steps[...], scale: scale, from: 0)
        XCTAssertLessThanOrEqual(bars.count, 201)
        XCTAssertGreaterThan(bars.filter { $0.sort == .edit }.count, 180)
        XCTAssertEqual(BranchLayout.bars([step(1, nil, .other)][...], scale: scale, from: 0).count, 0)
    }

    func testPastBarsKeepTheirSortWhileTheLineGrows() {
        let sorts: [AgentStepSort] = [.read, .run, .edit, .read, .edit, .run, .run]
        let steps = (0..<400).map { step(Double($0 * 7 % 400) / 10, nil, sorts[$0 % 7]) }.sorted { $0.at < $1.at }
        let looks = stride(from: 41.0, to: 44, by: 0.05).map { now in
            BranchLayout.bars(steps[...], scale: .init(start: m(0), now: m(now), left: 0, edge: 800), from: 0)
        }
        XCTAssertGreaterThan(looks[0].count, 80)
        for look in looks {
            XCTAssertEqual(look.map(\.sort), looks[0].map(\.sort))
            XCTAssertTrue(zip(look, look.dropFirst()).allSatisfy { $1.x - $0.x >= 3.99 })
        }
    }

    func testAMapOpensWithTheChatInView() {
        // It fits: nothing to move.
        XCTAssertEqual(BranchLayout.opening(main: 200, asking: [380], height: 500, room: 500), 0)
        // The one that needs you fits with it, the far one does not.
        let y = BranchLayout.opening(main: 900, asking: [1150, 100], height: 2000, room: 600)
        XCTAssertTrue((y...(y + 600)).contains(870) && (y...(y + 600)).contains(1180) && y > 130, "\(y)")
        XCTAssertEqual(BranchLayout.opening(main: 900, asking: [], height: 2000, room: 600), 600)
        XCTAssertEqual(BranchLayout.opening(main: 1950, asking: [], height: 2000, room: 600), 1400)
        // A count goes to the nearest one, and only when none is in view.
        XCTAssertNil(BranchLayout.bringing([700, 1500], height: 2000, room: 600, from: 600))
        XCTAssertNil(BranchLayout.bringing([], height: 2000, room: 600, from: 600))
        XCTAssertEqual(BranchLayout.bringing([100, 1500], height: 2000, room: 600, from: 600), 1200)
        XCTAssertEqual(BranchLayout.bringing([100], height: 2000, room: 600, from: 600), 0)
    }

    func testTheGridKeepsItsClocksApart() {
        for minutes in [1.0, 20, 74, 300, 900] {
            let scale = BranchLayout.Scale(start: m(0), now: m(minutes), left: 34, edge: 500)
            XCTAssertGreaterThanOrEqual(BranchLayout.gridStep(scale) * 466 / minutes, 86)
        }
    }

    func testMarksNeverOverlap() {
        let run = BranchRun([chat()] + (0..<17).map { agent("agent \($0)", "chat", Double($0), Double($0) + 20) })
        let kept = BranchRun.fitting(run.moments(until: m(60)), x: { ($0 - self.m(0)) / 3600 * 900 }, width: { Double($0.count) * 7 }, within: 0...900)
        XCTAssertGreaterThan(kept.count, 3)
        for (a, b) in zip(kept, kept.dropFirst()) { XCTAssertGreaterThan(b.x - a.x, Double(a.moment.words.count + b.moment.words.count) * 3.5) }
        XCTAssertTrue(BranchRun.fitting([], x: { $0 }, width: { _ in 1 }, within: 0...1).isEmpty)
    }
}
