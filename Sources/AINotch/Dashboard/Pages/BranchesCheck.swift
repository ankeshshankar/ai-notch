import DashCore
import NotchCore
import SwiftUI

/// `AINotch --branches-page-check`: the Branches view on made-up runs, its reader on logs written for this, and the live
/// view on a store of its own. No window is shown and none of the Mac's own chats are read.
@MainActor
enum BranchesPageCheck {
    nonisolated static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--branches-page-check") else { return }
        // Set before anything asks for a path: this check never reads or writes the app's own files.
        let own = NSTemporaryDirectory() + "branches-page-\(getpid())"
        setenv("CLAUDE_NOTCH_SESSIONS", own, 1); setenv("CLAUDE_NOTCH_SOCKET", own + ".sock", 1)
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var a = (0, 0)
        Task.detached { a = await reader(in: own + "/logs"); done.signal() }
        done.wait()
        let b = MainActor.assumeIsolated { pages() }, e = MainActor.assumeIsolated { labels() }, c = MainActor.assumeIsolated { live(in: own + "/live", socket: own + ".sock") }, d = MainActor.assumeIsolated { prices(in: own + "/prices") }
        try? FileManager.default.removeItem(atPath: own)
        let all = a.0 + b.0 + c.0 + d.0 + e.0, failed = a.1 + b.1 + c.1 + d.1 + e.1
        print("branches-page-check: \(all - failed)/\(all) passed")
        exit(failed == 0 ? 0 : 1)
    }

    // MARK: The view

    static func pages() -> (Int, Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let zero = BranchesSample.zero, now = zero + 900, chat = BranchRun.chat

        for n in [0, 1, 17, 40] {
            let run = BranchesSample.run(n)
            expect(run.agents.count == n + 1, "\(n) agents: \(run.agents.count - 1)")
            expect(run.counts(at: now).values.reduce(0, +) == n, "\(n) agents: every one is in one count")
            var sides = BranchLayout.Sides(); sides.give(run, at: now)
            for (width, room) in [(1272.0, 560.0), (940, 380)] {
                for all in [false, true] {
                    let scale = BranchLayout.Scale(start: run.start, now: now, left: 34, edge: width - 330)
                    let l = BranchLayout(run, scale: scale, sides: sides, all: all, top: 34, bottom: 30, room: room, words: BranchMap.words)
                    let d = BranchDrawing(run: run, layout: l, scale: scale, at: now, y: l.y, lit: nil, sides: sides), what = "\(n) agents, \(Int(width)) wide\(all ? ", all shown" : "")"
                    // A helper of a folded agent is reached through that one.
                    let there = Set(l.y.keys).union(l.ticks.flatMap(\.agents))
                    expect(run.agents.values.allSatisfy { a in there.contains(a.id) || a.parent.map { l.y[$0] == nil && !run.isLive(a.id, at: now) } ?? false }, "\(what): every agent has a line, is in a tick, or belongs to a folded one")
                    expect(l.y.values.allSatisfy { $0 > 20 && $0 < l.height - 20 } && l.height >= room, "\(what): every line is on the map")
                    let live = l.y.filter { run.isLive($0.key, at: now) || $0.key == chat }.values.sorted()
                    expect(zip(live, live.dropFirst()).allSatisfy { $1 - $0 >= 40 }, "\(what): no two names at the right overlap")
                    let spots = l.labels.compactMap { id, p in l.y[id].map { CGRect(x: p.x, y: (d.isUp(id) ? $0 - 27 : $0 + 14) - 9, width: p.width, height: 18) } }
                    expect(spots.indices.allSatisfy { i in spots[..<i].allSatisfy { !$0.insetBy(dx: 0, dy: 1).intersects(spots[i]) } }, "\(what): no two names along the lines overlap")
                    expect(spots.allSatisfy { $0.maxX <= scale.edge }, "\(what): no name runs into those at the right")
                }
            }
            for look in ["", "side", "costs", "all"] {
                let model = BranchesModel(sample: run, chat: BranchesSample.chat, now: now)
                if look == "costs" { model.selected = chat } else if look == "side" { model.selected = n > 0 ? "screen" : chat } else if look == "all" { model.all = true; model.near = true }
                let over = DashShrink.over(AgentsContent(page: AgentsPageModel(BranchesSample.page(run, now: now)), branches: BranchesLanes(sample: model), look: .branches), [1512, 1232, 1183, 1112, 1032, 904])
                expect(over.allSatisfy { $0 < 1 }, "\(n) agents \(look): the page is wider than its window by \(over.map { Int($0) }) at 1512, 1232, 1183, 1112, 1032 and 904")
            }
        }
        let none = DashShrink.over(AgentsContent(page: AgentsPageModel(AgentsSample(now: now)), branches: BranchesLanes(sample: BranchesModel(sample: nil, chat: nil, now: now)), look: .branches), [1112, 904])
        expect(none.allSatisfy { $0 < 1 }, "no chat: the page fits")

        // The map gives way when its window gets smaller: it once kept the width it first had.
        let shrinking = NSHostingView(rootView: BranchMap(model: BranchesModel(sample: BranchesSample.run(17), chat: BranchesSample.chat, now: now), ask: { _ in nil }, actions: AgentsActions(), canOpen: true))
        let window = NSPanel(contentRect: NSRect(x: -30000, y: -30000, width: 1272, height: 400), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = shrinking; window.orderBack(nil)
        func scroller(_ v: NSView) -> NSScrollView? { v as? NSScrollView ?? v.subviews.lazy.compactMap(scroller).first }
        for width in [1272, 936, 1100] as [CGFloat] {
            window.setContentSize(NSSize(width: width, height: 400))
            RunLoop.main.run(until: Date().addingTimeInterval(0.1)); shrinking.layoutSubtreeIfNeeded()
            let s = scroller(shrinking)
            expect(s?.frame.width == width && s?.documentView?.frame.width == width, "the map is \(s?.documentView?.frame.width ?? -1) wide in \(width)")
        }
        window.orderOut(nil)

        // What VoiceOver says: each agent by name and state, the folded ones and their helpers too.
        do {
            let run = BranchesSample.run(17)
            func state(_ id: String) -> String { BranchMap.spoken(run.state(of: id, at: now)) }
            expect(state("phone") == "Looks stuck, quiet for 13 min, last step 4:02\u{00A0}PM" && state("screen") == "Waiting for 2 agents" && state("stage") == "Needs you for 8 min, May I add 20 test bookings?", "a state is said once: \(state("phone"))")
            expect(BranchMap.spoken(folded: "rules", run, at: now) == "Booking rules, Finished, 2 commits, 41 tests pass; its helper Rules reviewer, Finished, 1 fix asked", "a folded agent's helpers are told with it")
        }

        // What an edge hides is gone as a whole and said in words; whoever needs you is never among it on opening.
        do {
            let rows = BranchRows(all: [54, 96, 138, 180, 222, 264, 306], you: [264], stuck: [54], height: 336, room: 270)
            func open(_ main: Double, _ asking: [Double], _ stuck: [Double], _ lines: [Double], _ height: Double) -> Double { BranchLayout.opening(main: main, asking: asking, stuck: stuck, lines: lines, height: height, room: 270) }
            func sees(_ y: Double, _ at: Double) -> Bool { y - 20 >= at && y + 20 <= at + 270 }
            let y = open(180, rows.you, rows.stuck, rows.all, 336), seen = rows.all.map { BranchRows.shown($0, from: y, room: 270) }
            expect(sees(264, y) && sees(54, y) && seen == [1, 1, 1, 1, 1, 1, 0], "a low map opens with who waits and who looks stuck, and cuts no row: at \(y), \(seen)")
            let below = rows.beyond(isAbove: false, from: y), far = below.map { rows.way(to: $0, from: y) } ?? -1, above = rows.beyond(isAbove: true, from: far)
            expect(below?.words == "1 more below" && rows.beyond(isAbove: true, from: y) == nil && sees(306, far), "what is hidden is said, and the words lead there: \(below?.words ?? "nothing"), to \(far)")
            let back = above.map { rows.way(to: $0, from: far) } ?? -1
            expect(above?.words == "1 stuck above" && sees(54, back) && back >= 0, "and back: \(above?.words ?? "nothing"), to \(back)")
            let many = Array(stride(from: 54.0, to: 1000, by: 42))
            expect(sees(894, open(516, [894], [54], many, 1030)) && !sees(54, open(516, [894], [54], many, 1030)), "too far from each other: the one that needs you comes first")
            expect(sees(474, open(516, [96, 474], [54], many, 1030)) && sees(516, open(516, [], [], many, 1030)), "of several the nearest to the chat, and the chat where nobody needs you")
            let told = BranchRows(all: many, you: [894, 936], stuck: [54, 96, 138], height: 1030, room: 270)
            expect(told.beyond(isAbove: false, from: 380)?.words == "2 need you below" && told.beyond(isAbove: true, from: 380)?.words == "3 stuck above" && told.beyond(isAbove: false, from: 760)?.words == nil, "the most telling comes first")
            expect(BranchRows.Beyond(sort: .you, count: 1, isAbove: false).words == "1 needs you below" && BranchRows.Beyond(sort: .any, count: 3, isAbove: false).words == "3 more below", "in plain words")
            expect([20, 17, 12.5, 8, 0].map { BranchRows.shown($0, from: 0, room: 270) } == [1, 1, 0.5, 0, 0] && [250, 253, 257.5, 262].map { BranchRows.shown($0, from: 0, room: 270) } == [1, 1, 0.5, 0], "a row goes before half of its words is cut")
            // The low map of a small window: who works keeps the room of a name.
            for n in [3, 8, 17, 40] {
                let run = BranchesSample.run(n), model = BranchesModel(sample: run, chat: BranchesSample.chat, now: now), scale = BranchLayout.Scale(start: model.start, now: now, left: 24, edge: 660)
                let l = BranchLayout(run, scale: scale, sides: model.sides, top: 34, bottom: 30, room: 270, tightest: BranchLayout.tightestShort, words: BranchMap.words)
                let names = l.y.filter { $0.key == chat || run.isLive($0.key, at: now) }.values.sorted()
                expect(zip(names, names.dropFirst()).allSatisfy { $1 - $0 >= 40 } && names.allSatisfy { $0 >= 34 && $0 <= l.height - 30 }, "\(n) agents in a low map: no name runs into the next")
            }
        }

        // A map taller than its room opens on who needs you, stays there while things happen, and goes where a count sends it.
        do {
            let model = BranchesModel(sample: BranchesSample.run(40), chat: BranchesSample.chat, now: now)
            let host = NSHostingView(rootView: BranchMap(model: model, ask: { _ in nil }, actions: AgentsActions(), canOpen: true))
            let window = NSPanel(contentRect: NSRect(x: -30000, y: -30000, width: 1272, height: 460), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.contentView = host; window.orderBack(nil)
            func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)); host.layoutSubtreeIfNeeded() }
            func top() -> Double { scroller(host).map { Double($0.contentView.bounds.minY) } ?? -1 }
            let scale = BranchLayout.Scale(start: model.start, now: now, left: 34, edge: 1272 - 392)
            let l = BranchLayout(BranchesSample.run(40), scale: scale, sides: model.sides, top: 34, bottom: 30, room: 460 - 36, words: BranchMap.words)
            func sees(_ id: String) -> Bool { l.y[id].map { $0 - 20 >= top() && $0 + 20 <= top() + 424 } ?? false }
            wait(0.3)
            let opened = top()
            expect(sees("stage") && opened > 0 && l.height > 900, "40 agents: it opens with the one that needs you in view, at \(Int(opened)) of \(Int(l.height))")
            model.seek(now - 1); wait(0.1); model.goLive(); wait(0.1)
            expect(top() == opened, "nothing moves it but you")
            for (kind, who) in [(BranchState.Kind.stuck, "x17"), (.you, "stage")] {
                scroller(host)?.contentView.scroll(to: NSPoint(x: 0, y: kind == .you ? 0 : l.height - 424)); wait(0.1)
                let before = sees(who)
                model.filter = kind; wait(0.6)
                let some = BranchesSample.run(40).agents.keys.contains { model.run?.state(of: $0, at: now).kind == kind && sees($0) }
                expect(!before && some, "a count goes to one of its agents: \(who) at \(Int(l.y[who] ?? -1)), from \(Int(top()))")
                model.filter = nil; wait(0.05)
            }
            scroller(host)?.contentView.scroll(to: .zero); wait(0.1)
            model.selected = "review"; wait(0.6)
            expect(sees("review"), "an agent chosen elsewhere comes into view")
            window.orderOut(nil)
        }

        // What it cost, in words.
        do {
            let all = BranchesSample.run(17), part = BranchesSample.run(17, cost: .part), none = BranchesSample.run(17, cost: .none)
            expect(all.money(at: now).words == "$20.43" && part.money(at: now).words == "at least $20.05" && part.money(at: now).missing == 2, "the whole run: \(all.money(at: now).words ?? ""), \(part.money(at: now).words ?? "")")
            expect(none.money(at: now).words == nil && [BranchMoney.dollars(0.0004), BranchMoney.dollars(2.4), BranchMoney.dollars(1240.4)] == ["$0.01", "$2.40", "$1,240"], "nothing known is no $0")
            expect(all.helpers(of: "screen", at: now) == ["a11y", "phone", "test", "icon"] && (["screen"] + all.helpers(of: "screen", at: now)).map { all.money(of: $0, at: now) }.reduce(BranchMoney(), +).words == "$2.85", "an agent with its helpers")
            expect(all.money(at: zero - 480).sum < 15 && all.money(at: zero - 480).sum > 5, "a replay has what was spent by then: \(all.money(at: zero - 480).words ?? "")")
        }

        // Questions: what the marks, the words over a wait and the bar say.
        do {
            let run = BranchesSample.run(17), model = BranchesModel(sample: run, chat: BranchesSample.chat, now: now)
            let scale = BranchLayout.Scale(start: run.start, now: now, left: 34, edge: 880)
            let l = BranchLayout(run, scale: scale, sides: model.sides, top: 34, bottom: 30, room: 560, words: BranchMap.words)
            let d = BranchDrawing(run: run, layout: l, scale: scale, at: now, y: l.y, lit: nil, sides: model.sides)
            expect(d.answered.map(\.agent).sorted() == ["chat", "pay", "price", "screen"] && d.answered.allSatisfy { m in abs(m.x - scale.x(m.ask.to ?? 0)) < 0.01 }, "a mark where each question was answered: \(d.answered.map(\.agent))")
            expect(d.gaps(chat).count == 1 && d.gaps("pay").count == 1 && d.gaps("price").isEmpty && d.gaps("stage").first?.isOpen == true && d.gaps("stage").first?.to == scale.edge, "a wait too short to see is only its mark; an open one goes up to now")
            func over(_ id: String) -> String? { d.gaps(id).first.flatMap { d.words(over: $0, of: id)?.words } }
            expect(over(chat) == "Answered, 5 min" && over("pay") == "Yes, 5 min" && over("stage") == nil, "the words over a wait: \(over(chat) ?? "none"), \(over("pay") ?? "none")")
            for id in [chat, "pay"] {
                guard let gap = d.gaps(id).first, let w = d.words(over: gap, of: id) else { continue }
                let half = Double(DKFit.width(w.words, 12, .medium)) / 2
                expect(!run.steps(of: id, at: now).contains { abs(scale.x($0.at) - w.x) < half + 2 }, "\(id): no bar runs into them")
            }
            let asks = run.agents.values.flatMap(\.asks).filter { $0.to != nil }.sorted { $0.from < $1.from }
            expect(asks.map(\.said) == ["You said \u{201C}Card payment\u{201D} after 5 min", "You said \u{201C}No, keep it\u{201D} after 1 min", "You said \u{201C}Yes, change them\u{201D} after 5 min", "You said \u{201C}Yes\u{201D} in under a minute"], "what you said: \(asks.map(\.said))")
            expect(run.waits(until: now).count == 5 && run.waits(until: now).filter { $0.upperBound == now }.count == 1, "the time line has every wait, the open one up to now")
            // Replayed over an answer: it flies by once, in your words.
            model.seek(zero - 6.5 * 60); model.play(byHand: true); model.advance(0.2)
            expect(model.pills.map(\.words) == ["Yes, change them"] && model.pills.first?.said == zero - 6.4 * 60, "an answer flies by as it was given: \(model.pills.map(\.words))")
            model.pause(); model.goLive()
            let marks = BranchesSample.marks()
            expect(["m1", "m2", "m3", "m5", "m6"].map { marks.agents[$0]?.asks.first?.mark } == [.tick, .cross, .tick, .dot, .cross], "a tick, a cross, or a dot when it is not known")
            for look in ["", "side"] {
                let model = BranchesModel(sample: marks, chat: BranchesSample.chat, now: now); if look == "side" { model.selected = "m5" }
                let over = DashShrink.over(AgentsContent(page: AgentsPageModel(BranchesSample.page(marks, now: now)), branches: BranchesLanes(sample: model), look: .branches), [1112, 904])
                expect(over.allSatisfy { $0 < 1 }, "marks \(look): the page fits")
            }
        }

        // Several chats together.
        for (n, counts, agents, cost) in [(2, [1, 2, 6, 12], 21, "$25.61"), (4, [1, 2, 10, 13], 25, "$29.39"), (6, [2, 2, 12, 14], 28, "$31.32")] {
            let lanes = BranchesSample.lanes(17, chats: n, isMany: true), s = lanes.shown
            let sums = lanes.models.values.compactMap { $0.run?.laneCounts(at: now) }.reduce(into: [BranchState.Kind: Int]()) { sum, c in for (k, v) in c { sum[k, default: 0] += v } }
            expect([.you, .stuck, .working, .done].map { s.counts[$0] ?? 0 } == counts && s.counts == sums, "\(n) chats: the header is the sum of the lanes: \(s.counts)")
            expect(s.agents == agents && s.money.words == cost && lanes.atWork == n, "\(n) chats: \(s.agents) agents, \(s.money.words ?? "no cost")")
            expect(s.order == ["s-booking", "s-clean", "s-two", "s-search", "s-notes", "s-old"].filter { lanes.models[$0] != nil }, "\(n) chats: needs you, stuck, working by age: \(s.order)")
            let over = DashShrink.over(AgentsContent(page: AgentsPageModel(BranchesSample.page(BranchesSample.run(17), now: now, chats: n)), branches: lanes, look: .branches), [1512, 1232, 1183, 1112, 1032, 904])
            expect(over.allSatisfy { $0 < 1 }, "\(n) chats: the page fits at every width \(over)")
            // Every open lane holds all it draws, at both sizes, however many are at work.
            for (width, room) in [(1284.0, 574.0), (952, 362)] {
                let fit = BranchLanes(n, room: room), scale = BranchLayout.Scale(start: s.start, now: now, left: 34, edge: width - BranchClock.names(width, width < 1000))
                expect(fit.open == (room > 500 ? min(4, n) : n == 6 ? 1 : 2) && abs(fit.total - room) < 1, "\(n) chats in \(Int(room)) px: \(fit.open) are open")
                for (i, id) in s.order.enumerated() where i < fit.open {
                    guard let m = lanes.models[id], let run = m.run else { continue }
                    let (l, pitch) = BranchLayout.lane(run, scale: scale, sides: m.sides, at: now, top: 0, height: fit.height), ys = l.y.values.sorted()
                    expect(l.y.count == run.on(at: now).filter { run.isLive($0, at: now) }.count + 1 && ys.first ?? 0 >= 12 && ys.last ?? 0 <= fit.height - 6, "\(id): every line is inside its lane")
                    expect(zip(ys, ys.dropFirst()).allSatisfy { $1 - $0 > 9 } && pitch.isWide == (n == 2 && room > 500), "\(id): the lines stand apart")
                }
            }
        }
        do {
            let lanes = BranchesSample.lanes(17, chats: 4, isMany: true), page = AgentsPageModel(BranchesSample.page(BranchesSample.run(17), now: now))
            expect(lanes.board == nil && BranchesSample.lanes(17).board?.chat == BranchesSample.chat, "one chat, or all of them")
            expect(page.snapshot.rows.map { BranchesHeader.words($0, lanes.run(of: $0.id), at: now) } == ["waits for you", "1 looks stuck", "3 agents at work", "working"], "the menu says what each is about: \(page.snapshot.rows.map { BranchesHeader.words($0, lanes.run(of: $0.id), at: now) ?? "nothing" })")
            let two = lanes.models["s-two"], sides = two?.sides
            lanes.open("s-two", agent: "pic")
            expect(lanes.board === two && two?.isLane == false && two?.selected == "pic" && two?.sides == sides, "a lane opens as it is, on the agent that is stuck")
            lanes.back()
            expect(lanes.board == nil && two?.isLane == true && two?.selected == nil && lanes.shown.order.count == 4, "and closes")
            let order = lanes.shown.order
            lanes.seek(zero - 25 * 60)
            expect(lanes.shown.order == order && lanes.shown.agents < 21 && lanes.shown.counts[.you] == 1, "in the past the lanes keep their places: \(lanes.shown.agents) agents")
            expect(lanes.shown.money.sum < 29 && lanes.shown.money.sum > 1, "with what was spent by then")
            lanes.play(byHand: true); lanes.advance(BranchesModel.playTime)
            expect(!lanes.isPlaying && lanes.at == lanes.shown.end && !lanes.isLive, "a replay of all of them stops at now")
            lanes.goLive(); lanes.near = true
            expect(lanes.isLive && lanes.from == now - 1200, "the last 20 minutes of all of them")
            lanes.show("s-search")
            expect(!lanes.isMany && lanes.board?.chat == "s-search" && lanes.board?.isLane == false, "the menu leads to one chat")
            lanes.showAll()
            expect(lanes.isMany && lanes.board == nil, "and to all of them")
            let ids = lanes.shown.marks.map { $0.chat + $0.moment.id }
            expect(Set(ids).count == ids.count, "each mark of the time line is its own")
        }

        // The moment shown.
        let run = BranchesSample.run(17), model = BranchesModel(sample: run, chat: BranchesSample.chat, now: now)
        expect(AgentsLook(rawValue: "") == nil && model.isLive && model.isGoing && model.at == now && model.start == run.start, "it opens live, on the whole run")
        model.near = true
        expect(model.start == now - 1200, "the last 20 minutes")
        model.near = false
        model.seek(zero - 60 * 60)
        expect(model.at == run.start && !model.isLive, "a replay does not go before the start")
        expect(run.on(at: model.at).isEmpty && run.state(of: chat, at: model.at).kind != .waiting, "nobody is there at the start")
        model.seek(zero + 420 + 30)
        expect(run.state(of: "stage", at: model.at).kind == .you && run.state(of: "price", at: model.at).kind != .done, "the past is shown as it was")
        model.play()
        model.seek(zero + 299)
        model.advance(2)
        expect(model.pills.contains { $0.agent == "sheet" && $0.isBack } && model.at >= run.agents["sheet"]?.to ?? .infinity, "a result comes back when it did")
        for _ in 0..<200 where model.isPlaying { model.advance(1) }
        expect(!model.isPlaying && model.at == now && !model.isLive, "it stops at now")
        model.goLive()
        expect(model.isLive && model.pills.isEmpty, "back to live")

        // Who is shown when several chats are open.
        func state(_ id: String, _ phase: Phase, agents: Int = 0, at: Double) -> SessionState {
            var s = SessionState(id: id, cwd: "/work/app", now: at); s.phase = phase; s.updatedAt = at
            s.agents = (0..<agents).map { AgentNow(id: "\(id)-\($0)", type: "Explore", startedAt: at) }
            return s
        }
        let chats = [state("a", .idle, at: 90), state("b", .working, agents: 2, at: 50), state("c", .working, at: 80), state("d", .working, agents: 1, at: 40)]
        expect(BranchesModel.pick(chats, asking: []) == "b", "the chat with agents that was at work last")
        expect(BranchesModel.pick(chats, asking: ["d"]) == "d" && BranchesModel.pick(chats + [state("e", .waiting, at: 1)], asking: []) == "e", "one that needs you comes first")
        expect(BranchesModel.pick([], asking: []) == nil, "no chat")

        // Pointing at a line, and at a bar.
        let scale = BranchLayout.Scale(start: run.start, now: now, left: 34, edge: 880)
        let l = BranchLayout(run, scale: scale, sides: model.sides, top: 34, bottom: 30, room: 560, words: BranchMap.words)
        let d = BranchDrawing(run: run, layout: l, scale: scale, at: now, y: l.y, lit: nil, sides: model.sides)
        if let y = l.y["screen"], let step = run.steps(of: "screen", at: now).last {
            expect(d.agent(at: CGPoint(x: scale.x(step.at), y: y - 6)) == "screen", "a click on a line")
            let tip = d.tip(at: CGPoint(x: scale.x(step.at), y: y - 6))
            expect(tip?.words.contains("Screen builder: ") == true && tip?.words.contains("npx") == false, "a bar says its step: \(tip?.words ?? "nothing")")
        } else { expect(false, "the screen builder has a line") }
        expect(d.agent(at: CGPoint(x: 1000, y: 100)) == nil, "the names' side is no line")
        expect(d.halos.contains { $0.id == "screen" } && !d.halos.contains { $0.id == "test" }, "only those at work can glow")
        return (checks, failures)
    }

    // MARK: Words along the lines

    /// The words of those that are over, at the window's usual size and at its smallest, with many agents and with long names:
    /// they stand on nothing and nothing stands on them. Where they are comes from a real window.
    static func labels() -> (Int, Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let now = BranchesSample.zero + 900
        PagesLiveCheck.begin()
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: "AXEnhancedUserInterface")
        for size in [CGSize(width: 1658, height: 935), CGSize(width: 980, height: 620)] {
            var map = CGSize.zero
            let small = size.width < DK.smallWidth
            func drawing(_ model: BranchesModel, _ run: BranchRun) -> BranchDrawing { laid(run, model.sides, start: model.start, at: now, on: map, small: small, all: model.all) }
            for (n, isLong, all) in [(17, false, false), (17, true, true), (40, false, true), (40, true, true)] {
                let run = BranchesSample.run(n, long: isLong), model = BranchesModel(sample: run, chat: BranchesSample.chat, now: now), what = "\(Int(size.width))x\(Int(size.height)), \(n) agents\(isLong ? " with long names" : "")\(all ? ", all shown" : "")"
                model.all = all
                let page = AgentsPageModel(BranchesSample.page(run, now: now))
                let stage = PagesLiveCheck.Stage(AgentsContent(page: page, branches: BranchesLanes(sample: model), look: .branches).padding(.top, DK.bar).environment(\.dkSmall, small), size)
                defer { stage.close() }
                stage.settle(); PagesLiveCheck.Stage.spin(BranchEase.time + 0.2)
                guard let list = stage.lists.max(by: { $0.frame.height * $0.frame.width < $1.frame.height * $1.frame.width }) else { expect(false, "\(what): the map is there"); continue }
                map = list.frame.size
                let d = drawing(model, run), up = Double(list.view.contentView.bounds.minY), tree = stage.tree().filter { $0.role == "AXButton" && $0.frame.minX >= list.frame.minX }
                var seen: [CGRect] = [], wrong: [String] = []
                for id in d.layout.labels.keys.sorted() {
                    guard let mine = box(id, d), let name = run.agents[id]?.name else { continue }
                    guard let there = tree.first(where: { $0.label.hasPrefix(name + ", ") && abs($0.frame.height - 18) < 1 })?.frame else { wrong.append("\(id) is not there"); continue }
                    let own = there.offsetBy(dx: -list.frame.minX, dy: up - list.frame.minY)
                    if abs(own.minX - mine.minX) > 1 || abs(own.midY - mine.midY) > 1 || abs(own.width - mine.width) > 1 { wrong.append("\(id) at \(own), not \(mine)") }
                    seen.append(there)
                }
                expect(wrong.isEmpty && (!all || seen.count > 7), "\(what): the page has every one's words where they were laid out (\(seen.count)): \(wrong.prefix(3))")
                let rows = tree.filter { abs($0.frame.height - 40) < 1 }.map(\.frame)
                expect(!rows.isEmpty && seen.indices.allSatisfy { i in seen[..<i].allSatisfy { !$0.insetBy(dx: 0, dy: 1).intersects(seen[i]) } && rows.allSatisfy { !$0.insetBy(dx: 0, dy: 3).intersects(seen[i]) } }, "\(what): no two names on the page overlap (\(seen.count) along the lines, \(rows.count) at the right)")
            }
            for n in [3, 8, 17, 40] {
                for (isLong, all, near) in [(false, false, false), (true, false, false), (false, true, false), (true, true, false), (false, true, true), (true, true, true)] {
                    let run = BranchesSample.run(n, long: isLong), model = BranchesModel(sample: run, chat: BranchesSample.chat, now: now)
                    model.all = all; model.near = near
                    let d = drawing(model, run), l = d.layout, what = "\(Int(size.width))x\(Int(size.height)), \(n) agents\(isLong ? " with long names" : "")\(all ? ", all shown" : "")\(near ? ", 20 minutes" : "")"
                    var bad: [String] = [], away: [String] = [], over = 0, count = 0
                    for id in l.labels.keys.sorted() {
                        guard let mine = box(id, d), let place = l.labels[id] else { continue }
                        count += 1
                        let on = lying(on: mine, of: id, d), own = d.path(id)
                        if own.end > d.scale.left, mine.minX > own.end + 12 || mine.maxX < own.flat { away.append("\(id) at \(Int(mine.minX)), its line ends at \(Int(own.end))") }
                        if place.isFree { if !on.isEmpty { bad.append("\(id) under \(on.joined(separator: " and "))") }; continue }
                        over += 1
                        // Their own line is nowhere free for a word: only what crosses it may be there, never a line that runs along.
                        if on.contains(where: { $0.hasPrefix("the line") || $0.hasPrefix("the words") }) { bad.append("\(id) along \(on.joined(separator: " and "))") }
                        let r = d.path(id), least = BranchLayout.leastWords + 24
                        for x in stride(from: max(r.from + 20, d.scale.left + 4), to: min(r.end, d.scale.edge - 24) - least, by: 3) where lying(on: CGRect(x: x, y: mine.minY, width: least, height: 18), of: id, d).isEmpty { bad.append("\(id) has room at \(Int(x))"); break }
                    }
                    expect(bad.isEmpty, "\(what): nothing stands on the \(count) names along the lines: \(bad.count) wrong, \(bad.prefix(4))")
                    expect(away.isEmpty, "\(what): every name stands at its own line: \(away.count) away from it, \(away.prefix(4))")
                    expect(over * 4 <= count, "\(what): \(over) of \(count) names have no free place")
                }
            }
            // Every other agent that comes once sent names to and fro, one by 642 points.
            var kept = 0, anew = 0
            for n in [17, 40] {
                for (isLong, all) in [(false, false), (false, true), (true, false), (true, true)] {
                    let m = moves(BranchesSample.run(n, now: 34, long: isLong), on: map, small: small, all: all), what = "\(Int(size.width))x\(Int(size.height)), \(n) agents\(isLong ? " with long names" : "")\(all ? ", all shown" : "")"
                    expect(m.needless.isEmpty, "\(what): a name moves only when something comes to stand where it was: \(m.needless.count) moved all the same, \(m.needless.prefix(4))")
                    expect(m.restless == 0, "\(what): a map drawn again moves nothing: \(m.restless) did")
                    expect(m.kept <= m.anew, "\(what): \(m.kept) moves, \(m.anew) if each map began anew")
                    kept += m.kept; anew += m.anew
                }
            }
            expect(kept < anew, "\(Int(size.width))x\(Int(size.height)): names move less often: \(kept) times, \(anew) if each map began anew")
            print("names along the lines, \(Int(size.width))x\(Int(size.height)): \(kept) moves over the whole run, \(anew) if each map began anew")
            let g = glide(size, map, small: small), still = glide(size, map, small: small, still: true)
            expect(g == nil, "\(Int(size.width))x\(Int(size.height)): a name glides to its new place: \(g ?? "")")
            expect(still?.hasSuffix(" at once") == true, "\(Int(size.width))x\(Int(size.height)): and is there at once for who wants less motion: \(still ?? "it glides")")
        }
        return (checks, failures)
    }

    /// What the page draws of a run at a moment, on a map of this size without its clock. `last`: the places on the map before.
    private static func laid(_ run: BranchRun, _ sides: BranchLayout.Sides, start: Double, at t: Double, on map: CGSize, small: Bool, all: Bool, last: [String: BranchLayout.Label] = [:]) -> BranchDrawing {
        let scale = BranchLayout.Scale(start: start, now: max(t, start + 60), left: BranchClock.left(small), edge: map.width - BranchClock.names(map.width, small))
        let l = BranchLayout(run, scale: scale, sides: sides, all: all, top: 34, bottom: 30, room: map.height, tightest: map.height + 26 < 340 && !all ? BranchLayout.tightestShort : BranchLayout.tightest, last: last, words: BranchMap.words)
        return BranchDrawing(run: run, layout: l, scale: scale, at: t, y: l.y, lit: nil, sides: sides)
    }
    private static func box(_ id: String, _ d: BranchDrawing) -> CGRect? {
        guard let p = d.layout.labels[id], let y = d.y[id], d.scale.x(d.run.agents[id]?.to ?? 0) + 40 > d.scale.left else { return nil }
        return CGRect(x: p.x, y: BranchLayout.words(y, isUp: d.isUp(id)) - 9, width: p.width, height: 18)
    }

    /// The whole made-up run, looked at every few seconds as the page does, each map after the one before: how often a name
    /// moves, and how often it would if each map began anew; the names that moved although nothing came to stand where they
    /// were; and how many maps moved a name when they were only drawn again.
    private static func moves(_ run: BranchRun, on map: CGSize, small: Bool, all: Bool) -> (kept: Int, anew: Int, needless: [String], restless: Int) {
        var sides = BranchLayout.Sides(), last: [String: BranchLayout.Label] = [:], fresh = last, out = (kept: 0, anew: 0, needless: [String](), restless: 0)
        for t in stride(from: run.start + 60, through: run.start + 82 * 60, by: 5) {
            sides.give(run, at: t)
            func lay(_ last: [String: BranchLayout.Label]) -> BranchDrawing { laid(run, sides, start: run.start, at: t, on: map, small: small, all: all, last: last) }
            let d = lay(last), new = lay([:]).layout.labels
            if lay(d.layout.labels).layout != d.layout { out.restless += 1 }
            out.anew += new.filter { id, p in fresh[id].map { abs($0.along - p.along) > BranchEase.least } ?? false }.count
            for (id, place) in d.layout.labels {
                guard let was = last[id], abs(place.along - was.along) > BranchEase.least else { continue }
                out.kept += 1
                guard let now = box(id, d) else { continue }
                // Where it was, with the room a name keeps around it; or its own line is no longer there.
                let old = CGRect(x: place.home + was.along, y: now.minY, width: was.width, height: 18), own = d.path(id)
                if lying(on: old.insetBy(dx: -9, dy: -2), of: id, d).isEmpty, old.minX < own.end - 7, old.maxX > own.flat + 7 { out.needless.append("\(id) \(Int((t - run.start) / 60)) minutes in, from \(Int(was.along)) to \(Int(place.along))") }
            }
            last = d.layout.labels; fresh = new
        }
        return out
    }

    /// A real page taken to just before a name has to move, and then to just after: nil when the name is on its way for a
    /// moment and then stands where it was laid out. `still`: as for who wants less motion.
    private static func glide(_ size: CGSize, _ map: CGSize, small: Bool, still: Bool = false) -> String? {
        let now = BranchesSample.zero + 900, run = BranchesSample.run(40, now: 15), model = BranchesModel(sample: run, chat: BranchesSample.chat, now: now)
        model.all = true
        // The page lays out its first map at the newest moment, and each after the one before.
        func lay(_ t: Double, _ last: BranchDrawing?) -> BranchDrawing { laid(run, model.sides, start: run.start, at: t, on: map, small: small, all: true, last: last?.layout.labels ?? [:]) }
        let first = lay(now, nil)
        var best: (t: Double, id: String, from: CGRect, to: CGRect)?
        for t in stride(from: run.start + 20 * 60, to: now - 10, by: 5) {
            let a = lay(t, first), b = lay(t + 5, a)
            for (id, p) in b.layout.labels {
                guard let was = a.layout.labels[id], let from = box(id, a), let to = box(id, b) else { continue }
                if abs(p.along - was.along) > abs((best?.to.minX ?? 0) - (best?.from.minX ?? 0)) { best = (t, id, from, to) }
            }
        }
        guard let best, abs(best.to.minX - best.from.minX) > 30, let name = run.agents[best.id]?.name else { return "no name moves far in this run" }
        let stage = PagesLiveCheck.Stage(AgentsContent(page: AgentsPageModel(BranchesSample.page(run, now: now)), branches: BranchesLanes(sample: model), look: .branches).padding(.top, DK.bar).environment(\.dkSmall, small).environment(\._accessibilityReduceMotion, still), size)
        defer { stage.close() }
        func rest() { stage.settle(); PagesLiveCheck.Stage.spin(BranchEase.time + 0.2) }
        rest()
        func x() -> Double? {
            guard let list = stage.lists.max(by: { $0.frame.height * $0.frame.width < $1.frame.height * $1.frame.width }) else { return nil }
            return stage.tree().first { $0.role == "AXButton" && $0.label.hasPrefix(name + ", ") && abs($0.frame.height - 18) < 1 && $0.frame.minX >= list.frame.minX }.map { Double($0.frame.minX - list.frame.minX) }
        }
        model.seek(best.t); rest()
        guard let before = x(), abs(before - best.from.minX) < 1 else { return "\(best.id) stands at \(x() ?? -1) before, not at \(best.from.minX)" }
        model.seek(best.t + 5)
        var seen: [Double] = []
        let end = Date().addingTimeInterval(BranchEase.time + 0.4)
        while Date() < end { PagesLiveCheck.Stage.spin(0.02); if let at = x() { seen.append(at) } }
        let low = min(before, best.to.minX) + 3, high = max(before, best.to.minX) - 3
        guard let after = seen.last, abs(after - best.to.minX) < 1 else { return "\(best.id) ends at \(seen.last ?? -1), not at \(best.to.minX)" }
        guard seen.contains(where: { $0 > low && $0 < high }) else { return "\(best.id) goes from \(Int(before)) to \(Int(after)) at once" }
        return nil
    }

    /// What is on a finished one's words, followed along everything that is drawn and not by the layout's own sums.
    private static func lying(on box: CGRect, of id: String, _ d: BranchDrawing) -> [String] {
        var out: [String] = []
        func curve(_ a: CGPoint, _ b: CGPoint, _ what: String) {
            let m = (a.x + b.x) / 2
            for i in 0...80 {
                let s = Double(i) / 80, r = 1 - s
                if box.contains(CGPoint(x: a.x * r * r * r + 3 * m * s * r * r + 3 * m * s * s * r + b.x * s * s * s, y: a.y * r * r * (1 + 2 * s) + b.y * s * s * (3 - 2 * s))) { out.append(what); return }
            }
        }
        func mark(_ x: Double, _ y: Double, _ r: Double, _ what: String) {
            let dx = max(box.minX - x, 0, x - box.maxX), dy = max(box.minY + 2 - y, 0, y - box.maxY + 2)
            if dx * dx + dy * dy < r * r { out.append(what) }
        }
        for (other, y) in d.y {
            let isChat = other == BranchRun.chat, isLive = isChat || d.run.isLive(other, at: d.at), p = isChat ? .init(from: d.scale.left, flat: d.scale.left, end: d.scale.edge, back: d.scale.edge) : d.path(other), up = d.parent(other).flatMap { d.y[$0] } ?? y
            if other != id {
                // With the bars over it.
                let tall = isLive ? 24.5 : 19.25
                if p.end > p.flat, CGRect(x: p.flat, y: y - tall, width: p.end - p.flat, height: tall + 2).insetBy(dx: 0, dy: 0.5).intersects(box.insetBy(dx: 0, dy: 0.5)) { out.append("the line of \(other)") }
                if !isChat { curve(CGPoint(x: p.from, y: up), CGPoint(x: p.flat, y: y), "\(other) on its way out") }
                if !isLive { curve(CGPoint(x: p.end, y: y), CGPoint(x: p.back, y: up), "\(other) on its way back") }
                if let w = d.layout.labels[other], CGRect(x: w.x, y: BranchLayout.words(y, isUp: d.isUp(other)) - 9, width: w.width, height: 18).insetBy(dx: 0, dy: 1).intersects(box.insetBy(dx: 0, dy: 1)) { out.append("the words of \(other)") }
            }
            if !isLive, p.back > d.scale.left { mark(p.back + 2, up, 9, "the mark of \(other)") }
            for gap in d.gaps(other) { if let w = d.words(over: gap, of: other) { let half = Double(DKFit.width(w.words, 12, .medium)) / 2; if CGRect(x: w.x - half, y: y - 21, width: 2 * half, height: 12).intersects(box.insetBy(dx: 0, dy: 3)) { out.append("the words over \(other)'s wait") } } }
        }
        for tick in d.layout.ticks { if let y = d.y[tick.parent] { mark(tick.x, y, tick.agents.count == 1 ? 6 : 8, "a mark of \(tick.agents.count)") } }
        for m in d.answered { if let y = d.y[m.agent] { mark(m.x, y, 7, "an answer to \(m.agent)") } }
        return out
    }

    // MARK: Logs written for this

    /// Plays Claude Code: a chat's log, its agents' logs and their notes.
    private struct Writer {
        let folder: String, chat: String
        init(_ folder: String) {
            try? FileManager.default.createDirectory(atPath: folder + "/t-chat/subagents/model-calls", withIntermediateDirectories: true)
            self.folder = BranchReader.real(folder); chat = folder + "/t-chat.jsonl"
        }
        func agent(_ id: String) -> String { folder + "/t-chat/subagents/agent-\(id).jsonl" }
        private func line(_ value: [String: Any]) -> String { (try? JSONSerialization.data(withJSONObject: value)).map { String(decoding: $0, as: UTF8.self) + "\n" } ?? "" }
        private func time(_ t: Double) -> String { Date(timeIntervalSince1970: t).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
        func told(_ text: String, _ t: Double) -> String { line(["type": "user", "timestamp": time(t), "message": ["content": text]]) }
        func call(_ id: String, _ tool: String, _ input: [String: Any], _ t: Double, reply: String? = nil) -> String { line(["type": "assistant", "timestamp": time(t), "message": ["id": reply ?? "m" + id, "model": "claude-opus-5-6", "content": [["type": "tool_use", "id": id, "name": tool, "input": input]]]]) }
        func spends(_ id: String, _ model: String, _ usage: [String: Any], _ t: Double) -> String { line(["type": "assistant", "timestamp": time(t), "requestId": "q" + id, "message": ["id": id, "model": model, "usage": usage, "content": [["type": "text", "text": "."]]]]) }
        func answer(_ id: String, _ t: Double) -> String { line(["type": "user", "timestamp": time(t), "message": ["content": [["type": "tool_result", "tool_use_id": id, "content": "ok"]]]]) }
        /// The call's result as Claude Code writes it with your answer to its prompt.
        func answer(_ id: String, _ t: Double, _ more: [String: Any], error: String? = nil) -> String {
            var item: [String: Any] = ["type": "tool_result", "tool_use_id": id, "content": error ?? "ok"]; if error != nil { item["is_error"] = true }
            return line(["type": "user", "timestamp": time(t), "message": ["content": [item]]].merging(more) { $1 })
        }
        func began(_ id: String, _ t: Double) -> String { "{\"type\":\"call-started\",\"toolUseId\":\"\(id)\",\"timestamp\":\"\(time(t))\"}\n" }
        func says(_ text: String, _ t: Double) -> String { line(["type": "assistant", "timestamp": time(t), "message": ["id": "e\(t)", "model": "claude-opus-5-6", "stop_reason": "end_turn", "content": [["type": "text", "text": text]]]]) }
        func write(_ text: String, to path: String) {
            if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close() } else { try? Data(text.utf8).write(to: URL(fileURLWithPath: path)) }
        }
        func notes(_ id: String, _ name: String, parent: String? = nil, finished: Bool = false) {
            var meta: [String: Any] = ["description": name, "agentType": "builder"]
            if let parent { meta["parentAgentId"] = parent }
            if finished { meta["finished"] = true }
            try? JSONSerialization.data(withJSONObject: meta).write(to: URL(fileURLWithPath: agent(id).dropLast(6) + ".meta.json"))
        }
        func age(_ path: String, _ t: Double) { try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: t)], ofItemAtPath: path) }
    }

    nonisolated static func reader(in folder: String) async -> (Int, Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let w = Writer(folder), now = Date().timeIntervalSince1970
        w.write(w.told("An old question", now - 90_000) + w.told("Build the booking page", now - 1500), to: w.chat)
        w.write(w.call("c1", "Read", ["file_path": "/w/plan.md"], now - 1490) + w.answer("c1", now - 1489), to: w.chat)
        w.write(w.told("Build the screen.", now - 1200) + w.call("a1", "Edit", ["file_path": "/w/Screen.tsx"], now - 1100) + w.answer("a1", now - 1099), to: w.agent("one"))
        w.notes("one", "Screen builder")
        w.write(w.told("Write the tests.", now - 900) + w.call("b1", "Bash", ["command": "npm test -- --token=abc"], now - 800) + w.answer("b1", now - 790) + w.says("5 tests, all pass. More below.", now - 700), to: w.agent("two"))
        w.notes("two", "Test writer", parent: "one", finished: true)
        w.write(w.told("Yesterday's work.", now - 90_000), to: w.agent("old")); w.notes("old", "Old one", finished: true); w.age(w.agent("old"), now - 90_000)
        w.write(w.told("Not an agent.", now - 60), to: folder + "/t-chat/subagents/model-calls/agent-x.jsonl")
        let reader = BranchReader()
        var source = BranchSource(id: "t-chat", transcript: w.chat, isWorking: true, startedAt: now - 90_000, turnStartedAt: now - 1500)
        source.agents = [AgentNow(id: "one", type: "builder", startedAt: now - 1200)]
        var run = await reader.run(source, changed: nil, now: now)
        expect(Set(run.agents.keys) == [BranchRun.chat, "one", "two"], "this run's agents, no older one and no call to a model: \(run.agents.keys.sorted())")
        expect(run.agents["two"]?.parent == "one" && run.agents["one"]?.parent == BranchRun.chat, "who started whom")
        expect(run.agents["two"]?.resultWords == "5 tests, all pass" && run.state(of: "two", at: now).kind == .done, "what it brought back: \(run.agents["two"]?.resultWords ?? "")")
        expect(abs(run.start - (now - 1500)) < 1 && run.agents[BranchRun.chat]?.task == "Build the booking page", "the run begins with what you asked")
        expect(run.agents["one"]?.name == "Screen builder" && run.agents["one"]?.steps.map(\.did) == ["Edited Screen.tsx"] && run.agents["one"]?.to == nil, "the history is there at once")
        expect(run.agents["two"]?.steps.first.map { !$0.did.contains("token") && !$0.doing.contains("npm") } == true, "no command line")

        // Taken up again a day later: your last words before the run, never the chat's first; none is no quote.
        do {
            let r = Writer(folder + "/again"), t = now - 1200
            r.write(r.told("The chat's first words", now - 100_000), to: r.chat)
            var s = BranchSource(id: "t-again", transcript: r.chat, isWorking: true, startedAt: now - 100_000, turnStartedAt: t, firstPrompt: "The chat's first words")
            s.agents = [AgentNow(id: "late", type: "builder", startedAt: t)]
            r.write(r.told("Go.", t) + r.call("l1", "Read", ["file_path": "/w/plan.md"], t + 5), to: r.agent("late")); r.notes("late", "Late one")
            let first = await BranchReader().run(s, changed: nil, now: now)
            r.write(r.told("Fix the two bugs", now - 80_000) + r.told("<task-notification>x</task-notification>", now - 70_000) + r.told("Later words", now - 300), to: r.chat)
            let second = await BranchReader().run(s, changed: nil, now: now)
            expect(first.agents[BranchRun.chat]?.task == "The chat's first words" && second.agents[BranchRun.chat]?.task == "Fix the two bugs" && abs(second.start - t) < 1,
                   "a chat taken up again quotes your last words before the run: \(second.agents[BranchRun.chat]?.task ?? "none")")
            s.transcript = nil
            let blind = await BranchReader().run(s, changed: nil, now: now)
            expect(blind.agents[BranchRun.chat]?.task == nil, "words of another run are left out")
        }

        // Only the new part.
        let before = await reader.bytesRead
        let line = w.call("a2", "Bash", ["command": "xcodebuild", "description": "Build the app"], now - 700), more = line.utf8.count
        w.write(line, to: w.agent("one"))
        run = await reader.run(source, changed: [w.agent("one")], now: now)
        let after = await reader.bytesRead
        expect(after - before == more, "one new step reads \(after - before) bytes, \(more) were added")
        let state = run.state(of: "one", at: now)
        expect(state.kind == .working && state.line.hasSuffix("for 11 min"), "a build of 11 minutes is not stuck, and says how long: \(state.line)")
        _ = await reader.run(source, changed: [], now: now)
        let still = await reader.bytesRead
        expect(still == after, "nothing new, nothing read")
        w.write(w.answer("a2", now - 660), to: w.agent("one"))
        run = await reader.run(source, changed: [w.agent("one")], now: now)
        expect(run.state(of: "one", at: now).kind == .stuck, "the build is over and nothing came for 11 minutes: it looks stuck")
        source.works = [.init(agent: "one", what: "Running a command: Test the app", from: now - 650, to: nil)]
        run = await reader.run(source, changed: [], now: now)
        expect(run.state(of: "one", at: now).kind == .working, "not while a command runs behind it")

        // A question opens and closes; the replay keeps it.
        source.asks = [.init(agent: "one", text: "May I add test data?", since: now - 30)]
        run = await reader.run(source, changed: [], now: now)
        expect(run.state(of: "one", at: now).kind == .you, "it needs you")
        source.asks = []
        run = await reader.run(source, changed: [], now: now + 5)
        expect(run.state(of: "one", at: now + 5).kind != .you && run.state(of: "one", at: now - 10).kind == .you, "answered now, asked then")

        // Answered before anyone looked: when from the hooks' day log, what from the chat's own log, and no guess.
        do {
            let q = Writer(folder + "/asked"), t = now - 1500, asker = "t-asked"
            func wait(_ tool: String, _ from: Double, _ to: Double?, agent: String? = nil, told: Double? = nil) {
                let words = tool == "AskUserQuestion" ? "your answer" : "permission: \(tool)"
                DayLog.append([from, told].compactMap { $0 }.map { DayEvent(.wait, $0, id: "w", text: words, tool: tool, agent: agent) } + (to.map { [DayEvent(.waitEnd, $0, text: words, tool: tool, agent: agent)] } ?? []), chat: asker, source: "cli")
            }
            let yes: [String: Any] = ["permissionDecision": ["decision": "accept", "source": "user_temporary"]], no: [String: Any] = ["permissionDecision": ["decision": "reject", "source": "user_reject"], "toolDenialKind": "user-rejected"]
            q.write(q.told("Build it", t), to: q.chat)
            // Allowed: it began to run at once, and took a minute.
            q.write(q.call("p1", "Bash", ["command": "npm test -- --token=abc"], t + 10) + q.began("p1", t + 100) + q.answer("p1", t + 160, yes), to: q.chat); wait("Bash", t + 11, t + 160)
            q.write(q.call("p2", "Edit", ["file_path": "/w/rules.ts"], t + 200) + q.answer("p2", t + 260, no, error: "x"), to: q.chat); wait("Edit", t + 201, t + 260, told: t + 204)
            // Two calls to one tool at once: nobody can say which of them asked.
            q.write(q.call("p3", "Bash", ["command": "ls a"], t + 300, reply: "two") + q.call("p4", "Bash", ["command": "ls b"], t + 300, reply: "two") + q.answer("p3", t + 340, yes) + q.answer("p4", t + 341, no), to: q.chat); wait("Bash", t + 301, t + 330)
            let ask: [String: Any] = ["questions": [["question": "Which page comes first?", "options": [["label": "Card"]]]]]
            q.write(q.call("p5", "AskUserQuestion", ask, t + 400) + q.answer("p5", t + 520, ["toolUseResult": ["questions": ask["questions"]!, "answers": ["Which page comes first?": "Card payment"]]]), to: q.chat); wait("AskUserQuestion", t + 401, t + 520)
            q.write(q.call("p6", "AskUserQuestion", ask, t + 600) + q.answer("p6", t + 640, ["toolDenialKind": "user-rejected"], error: "x"), to: q.chat); wait("AskUserQuestion", t + 601, t + 640)
            // Allowed by a rule while nobody waited: no question. Still running after your yes, in the background agent.
            q.write(q.call("p7", "Read", ["file_path": "/w/a.md"], t + 700) + q.answer("p7", t + 701, ["permissionDecision": ["decision": "accept", "source": "config"]]), to: q.chat)
            // It waited, and then a change of the settings let it through: that was not your answer.
            q.write(q.call("p8", "WebFetch", ["url": "https://example.com"], t + 720) + q.began("p8", t + 740) + q.answer("p8", t + 745, ["permissionDecision": ["decision": "accept", "source": "config"]]), to: q.chat); wait("WebFetch", t + 721, t + 745)
            q.write(q.told("Look.", t + 50) + q.call("k1", "Bash", ["command": "xcodebuild", "description": "Build the app"], t + 800), to: q.agent("kid")); q.notes("kid", "Kid"); wait("Bash", t + 801, t + 830, agent: "kid")
            // A wait nobody knows the end of.
            wait("Write", t + 900, nil)
            let source = BranchSource(id: asker, transcript: q.chat, isWorking: true, startedAt: t, turnStartedAt: t), reader = BranchReader()
            var run = await reader.run(source, changed: nil, now: now)
            let all = run.agents[BranchRun.chat]?.asks ?? [], mine = all.filter { $0.from < t + 710 }, kid = run.agents["kid"]?.asks ?? []
            func brief(_ a: BranchAgent.Ask) -> String { "\(a.text) \(Int((a.from - t).rounded()))-\(Int(((a.to ?? 0) - t).rounded())) \(a.words)" }
            expect(mine.map(brief) == ["Run the tests? 11-100 Yes", "Change rules.ts? 201-260 No", "Run a command? 301-330 Answered", "Which page comes first 400-520 Card payment", "Which page comes first 600-640 Closed"], "questions answered before it was opened: \(mine.map(brief))")
            expect(all.count == 6 && all.last.map { $0.words == "Answered" && $0.mark == .dot } == true, "let through by the settings: not said to be your yes: \(all.last.map(brief) ?? "none")")
            expect(kid.map(brief) == ["Run a build? 801-830 Answered"] && kid.first?.mark == .dot, "let through but not back yet: not known, no guess: \(kid.map(brief))")
            q.write(q.answer("k1", t + 1000, yes), to: q.agent("kid"))
            run = await reader.run(source, changed: [q.agent("kid")], now: now)
            expect(run.agents["kid"]?.asks.map(brief) == ["Run a build? 801-830 Yes"], "the tick comes with its log's own word")
            expect(!mine.contains { $0.text.contains("token") || $0.text.contains("npm") }, "no command line in a question")
            // Another tool's chat, with neither.
            let bare = await BranchReader().run(BranchSource(id: "t-none", isWorking: true, startedAt: t), changed: nil, now: now)
            expect(bare.agents.values.allSatisfy(\.asks.isEmpty), "a tool that records no waits shows no questions")
        }

        // A new agent, and one that ends.
        w.write(w.told("Check it.", now), to: w.agent("three")); w.notes("three", "Checker")
        w.write(w.says("Three screens are built. Done.", now + 1), to: w.agent("one")); w.notes("one", "Screen builder", finished: true)
        source.agents = []
        run = await reader.run(source, changed: [w.agent("three"), w.agent("one"), String(w.agent("one").dropLast(6)) + ".meta.json"], now: now + 6)
        expect(run.agents["three"]?.name == "Checker" && run.isLive("three", at: now + 6), "a new agent stands on the map")
        expect(run.agents["one"]?.to != nil && run.agents["one"]?.resultWords == "Three screens are built", "one that ended goes back: \(run.agents["one"]?.resultWords ?? "")")

        // A tool without logs shows only what its hooks tell.
        var bare = BranchSource(id: "t-other", isWorking: true, startedAt: now - 100)
        var a = AgentNow(id: "k", type: "code-finder", startedAt: now - 50); a.current = ToolNow(id: "x", name: "Read", server: nil, since: now - 2); bare.agents = [a]
        run = await reader.run(bare, changed: nil, now: now)
        expect(run.agents["k"]?.isPartial == true && run.agents["k"]?.name == "Code finder" && run.agents["k"]?.steps.count == 1, "no log: the step it takes now, and it says so")
        return (checks, failures)
    }

    // MARK: Cost

    /// The same replies cost the same here and on the Usage page: both read these logs, with every kind of price there is.
    static func prices(in folder: String) -> (Int, Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let w = Writer(folder + "/.claude/projects/p"), now = Date().timeIntervalSince1970
        var usage: [String: Any] = ["input_tokens": 1200, "output_tokens": 30, "cache_read_input_tokens": 80_000, "cache_creation_input_tokens": 9000, "cache_creation": ["ephemeral_1h_input_tokens": 6000, "ephemeral_5m_input_tokens": 3000]]
        w.write(w.told("Build it", now - 1500), to: w.chat)
        // One reply of three parts, its usage growing: it counts once, as it was last.
        for output in [30, 400, 2100] { usage["output_tokens"] = output; w.write(w.spends("r1", "claude-opus-5-6", usage, now - 1490 + Double(output) / 1000), to: w.chat) }
        usage["speed"] = "fast"; w.write(w.spends("r2", "claude-opus-5-6", usage, now - 1000), to: w.chat); usage["speed"] = nil
        w.write(w.spends("r3", "<synthetic>", usage, now - 990) + w.spends("r4", "claude-sonnet-5-6", ["output_tokens": 5000], now - 980), to: w.chat)
        w.write(w.told("Look.", now - 1200) + w.spends("a1", "claude-haiku-5-5", ["input_tokens": 4000, "output_tokens": 900], now - 1190)
                + w.spends("a2", "claude-haiku-5-5", ["input_tokens": 4000, "cache_read_input_tokens": 140_000, "output_tokens": 900], now - 1100), to: w.agent("one"))
        w.notes("one", "Looker")
        w.write(w.told("Try.", now - 800) + w.spends("b1", "some-new-model", ["output_tokens": 900], now - 790), to: w.agent("two")); w.notes("two", "Tryer")
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var read: BranchRun?
        let source = BranchSource(id: "t-chat", transcript: w.chat, isWorking: true, startedAt: now - 1500, turnStartedAt: now - 1500)
        Task.detached { read = await BranchReader().run(source, changed: nil, now: now); done.signal() }
        done.wait()
        guard let run = read else { return (1, 1) }
        let page = UsageScanner(ledger: URL(fileURLWithPath: folder + "/ledger.json"), home: URL(fileURLWithPath: folder), folders: [], prices: PriceBook(rates: [:])) { _ in }.scanForCheck()
        let whole = page.chats["t-chat"]?.cost.values.reduce(0, +) ?? -1, agents = page.agentShare["t-chat"]?.cost ?? -1
        let mine = run.money(at: now), helpers = run.money(of: "one", at: now).sum + run.money(of: "two", at: now).sum
        func same(_ a: Double, _ b: Double) -> Bool { a > 0 && abs(a - b) < 1e-9 }
        expect(same(mine.sum, whole), "the run's cost is the usage page's: \(mine.sum) and \(whole)")
        expect(same(helpers, agents), "so is its agents' part: \(helpers) and \(agents)")
        expect(mine.missing == 1 && mine.words?.hasPrefix("at least $") == true && run.hasNoPrice("two", at: now) && !run.money(of: "two", at: now).isKnown, "a model without a price is not free: \(mine.words ?? "nothing")")
        expect(run.money(of: BranchRun.chat, at: now - 1200).sum < run.money(of: BranchRun.chat, at: now).sum && !run.money(at: now - 1499).isKnown, "in the past it is what was spent by then")

        // A run in the middle of a long chat: what the chat spent before is not this run's.
        w.write(w.told("Now the next page", now - 10) + w.spends("late", "claude-opus-5-6", ["output_tokens": 1000], now - 5), to: w.chat)
        var later = source; later.turnStartedAt = now - 10
        for id in ["one", "two"] { w.notes(id, id, finished: true); w.age(w.agent(id), now - 90_000) }
        let ask = later
        Task.detached { read = await BranchReader().run(ask, changed: nil, now: now); done.signal() }
        done.wait()
        let one = Pricing.tally(model: "claude-opus-5-6", usage: ["output_tokens": 1000]).cost
        expect(read.map { $0.agents.count == 1 && same($0.money(at: now).sum, one) } == true, "only what was spent since the run began: \(read?.money(at: now).sum ?? -1) of \(one)")
        return (checks, failures)
    }

    // MARK: Live

    /// A step shows within a second, a hidden view reads nothing, and an answer goes the one way there is.
    static func live(in folder: String, socket: String) -> (Int, Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        func spin(_ seconds: Double, until done: () -> Bool = { false }) { let end = Date().addingTimeInterval(seconds); while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        let w = Writer(folder), now = Date().timeIntervalSince1970
        w.write(w.told("Build the booking page", now - 300), to: w.chat)
        w.write(w.told("Build the screen.", now - 200) + w.call("a1", "Read", ["file_path": "/w/Screen.tsx"], now - 190) + w.answer("a1", now - 189), to: w.agent("one"))
        w.notes("one", "Screen builder")
        // The store is not started: no scan, no list of processes, only its approval centre on a socket of its own.
        let store = SessionStore(), page = AgentsPageModel(store), model = BranchesModel(store)
        store.approvals.start()
        defer { store.approvals.stop() }
        var s = SessionState(id: "t-chat", cwd: "/work/app", now: now - 300)
        s.phase = .working; s.turnStartedAt = now - 300; s.updatedAt = now; s.transcriptPath = w.chat;
        s.agents = [AgentNow(id: "one", type: "builder", startedAt: now - 200)]
        store.injectForCheck([s])
        spin(0.3)
        expect(model.reads == 0 && model.run == nil, "a view that was never seen reads nothing")
        page.setVisible(true); model.setOn(true, picked: nil)
        spin(3) { model.run != nil }
        expect(model.chat == "t-chat" && model.run?.agents["one"]?.steps.count == 1, "it opens with the history")
        // The watch begins with the first look; give it a moment as a person would.
        spin(1)
        let began = Date()
        w.write(w.call("a2", "Edit", ["file_path": "/w/Screen.tsx"], Date().timeIntervalSince1970), to: w.agent("one"))
        spin(4) { model.run?.agents["one"]?.steps.count == 2 }
        let took = Date().timeIntervalSince(began)
        expect(model.run?.agents["one"]?.steps.count == 2 && took < 1, "a step showed after \(Int(took * 1000)) ms")
        spin(1)
        let quiet = model.reads
        s.updatedAt += 1; s.toolCount += 1; store.injectForCheck([s])
        spin(1)
        expect(model.reads == quiet, "an event that tells the map nothing makes it read nothing")

        // A prompt from a hook, answered from the map with the page's own card.
        let request = ApprovalRequest(id: "p1", session: "t-chat", agent: "one", agentType: nil, tool: "Bash", server: nil, detail: "ls", sessionRules: [], since: Date().timeIntervalSince1970)
        if let fd = ApprovalSocket.connect(to: socket), ApprovalSocket.send(request, to: fd) {
            spin(3) { model.run.map { $0.state(of: "one", at: model.at).kind == .you } ?? false && !page.asks.isEmpty }
            expect(model.run?.state(of: "one", at: model.at).kind == .you && page.asks.first?.pending?.request.agent == "one", "an agent that asks needs you, and its card is there")
            spin(0.7)
            page.actions.answer("p1", .deny, nil)
            var poller = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let reply = poll(&poller, 1, 3000) > 0 ? ApprovalSocket.readLine(from: fd).flatMap { try? JSONDecoder().decode(ApprovalReply.self, from: $0) } : nil
            expect(reply?.id == "p1" && reply?.decision == .deny, "the answer goes back through the approval centre")
            spin(2) { model.run?.state(of: "one", at: model.at).kind != .you }
            expect(model.run?.state(of: "one", at: model.at).kind != .you, "answered, it works on")
            close(fd)
        } else { expect(false, "the approval socket") }

        spin(0.6)
        model.setOn(false, picked: nil)
        let hidden = model.reads
        w.write(w.answer("a2", Date().timeIntervalSince1970) + w.call("a3", "Read", ["file_path": "/w/b.ts"], Date().timeIntervalSince1970), to: w.agent("one"))
        s.agents[0].current = ToolNow(id: "a3", name: "Read", server: nil, since: Date().timeIntervalSince1970); store.injectForCheck([s])
        spin(1.2)
        expect(model.reads == hidden, "hidden, it reads nothing")
        model.setOn(true, picked: nil)
        spin(3) { model.run?.agents["one"]?.steps.count == 3 }
        expect(model.run?.agents["one"]?.steps.count == 3, "seen again, it has what happened meanwhile")
        store.injectForCheck([])
        spin(1) { model.run == nil }
        expect(model.chat == nil && model.run == nil, "a chat that is gone leaves the map")
        model.setOn(false, picked: nil); page.setVisible(false)

        // Two chats together: each reads its own files, and only those that changed.
        let kept = UserDefaults.standard.string(forKey: BranchesLanes.key)
        defer { UserDefaults.standard.set(kept, forKey: BranchesLanes.key) }
        UserDefaults.standard.removeObject(forKey: BranchesLanes.key)
        let other = Writer(folder + "/second")
        other.write(other.told("Make the search faster", now - 600) + other.call("b1", "Read", ["file_path": "/w/find.ts"], now - 20), to: other.chat)
        var t = SessionState(id: "t-second", cwd: "/work/app", now: now - 600)
        t.phase = .working; t.turnStartedAt = now - 600; t.updatedAt = now; t.transcriptPath = other.chat
        s.agents[0].current = nil
        store.injectForCheck([s, t])
        var lanes = BranchesLanes(store)
        lanes.setOn(true, picked: "t-chat")
        spin(3) { lanes.board?.run != nil }
        expect(!lanes.isMany && lanes.board?.chat == "t-chat" && lanes.atWork == 2, "the view opens on one chat")
        lanes.showAll()
        spin(4) { lanes.shown.order.count == 2 }
        expect(lanes.shown.order == ["t-second", "t-chat"] && lanes.board == nil && lanes.shown.agents == 1, "both chats have a lane, the older first: \(lanes.shown.order)")
        spin(1.5)
        if let a = lanes.models["t-chat"], let b = lanes.models["t-second"] {
            let before = (a.reads, b.reads)
            w.write(w.call("a4", "Edit", ["file_path": "/w/Screen.tsx"], Date().timeIntervalSince1970), to: w.agent("one"))
            spin(4) { a.run?.agents["one"]?.steps.count == 4 }
            expect(a.run?.agents["one"]?.steps.count == 4 && a.reads > before.0 && b.reads == before.1, "a step in one chat makes only that chat read: \(a.reads - before.0) and \(b.reads - before.1)")
            for _ in 0..<10 { w.write(w.answer("a4", Date().timeIntervalSince1970), to: w.agent("one")); spin(0.2) }
            expect(a.reads - before.0 <= 5, "a busy chat is read once a second: \(a.reads - before.0) reads")
            lanes.open("t-chat")
            spin(1.3)
            let still = b.reads
            other.write(other.answer("b1", Date().timeIntervalSince1970), to: other.chat)
            spin(1.3)
            expect(lanes.board === a && b.reads == still, "one opened, the others are not read")
            lanes.back()
            spin(3) { b.reads > still }
            expect(b.reads > still && lanes.board == nil, "back, they are read again")
            lanes.setOn(false, picked: nil)
            let hidden = a.reads + b.reads
            w.write(w.call("a5", "Read", ["file_path": "/w/c.ts"], Date().timeIntervalSince1970), to: w.agent("one"))
            t.toolCount += 1; t.turnStartedAt = now - 500; store.injectForCheck([s, t])
            spin(1.5)
            expect(a.reads + b.reads == hidden, "hidden, none of them reads")
        } else { expect(false, "a model for each lane") }
        lanes = BranchesLanes(store); lanes.setOn(true, picked: nil)
        expect(lanes.isMany, "chosen once, all chats come back")
        t.phase = .idle; t.finishedAt = Date().timeIntervalSince1970 - 60; store.injectForCheck([s, t])
        spin(5) { lanes.shown.order == ["t-chat", "t-second"] }
        expect(lanes.shown.order == ["t-chat", "t-second"] && lanes.shown.finished == 1 && lanes.atWork == 1, "a chat that finished goes last and is no longer counted: \(lanes.shown.order)")
        t.finishedAt = Date().timeIntervalSince1970 - 500; store.injectForCheck([s, t])
        spin(3) { lanes.shown.order == ["t-chat"] }
        expect(lanes.shown.order == ["t-chat"], "after eight minutes its lane goes")
        lanes.show("t-chat"); lanes.setOn(false, picked: nil)
        t.phase = .working; t.finishedAt = nil; store.injectForCheck([s, t])
        lanes = BranchesLanes(store); lanes.setOn(true, picked: nil)
        expect(!lanes.isMany, "so does one chat, once chosen")
        lanes.setOn(false, picked: nil)
        return (checks, failures)
    }
}
