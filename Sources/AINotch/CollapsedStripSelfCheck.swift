import Foundation
import NotchCore

// `AINotch --strip-selfcheck`: the collapsed strip's pure parts on made-up inputs: the dots by
// session state (stable order, more than five), the words per slot, the wing width and its cap,
// the pet's priority, calm and attention gating of the edge effect, Reduce Motion, the labels, and
// that the one-second clock alone changes nothing. No UI. Exits 1 on any failure.

enum CollapsedStripSelfCheck {
    static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--strip-selfcheck") else { return }
        exit(run())
    }

    static func session(_ id: String, _ phase: Phase, started: Double = 100, finished: Double? = nil, failedAgent: Bool = false) -> SessionState {
        var s = SessionState(id: id, cwd: "/tmp/x", now: started)
        s.phase = phase
        s.turnStartedAt = started + 1
        s.finishedAt = finished
        if failedAgent {
            var agent = AgentNow(id: "a-\(id)", type: "general", startedAt: started + 2)
            agent.end(.failed, at: started + 5)
            s.agents = [agent]
        }
        return s
    }

    static func run() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ condition: Bool, _ what: String) {
            checks += 1
            if !condition { failures += 1; print("FAIL \(what)") }
        }

        // Dots: each state, and the order is stable (by start, then id), not by state.
        let now = 1_000.0
        expect(StripDots.state(of: session("a", .working), now: now) == .working, "working dot")
        expect(StripDots.state(of: session("a", .waiting), now: now) == .waiting, "waiting dot")
        expect(StripDots.state(of: session("a", .idle), now: now) == .idle, "idle dot")
        expect(StripDots.state(of: session("a", .idle, finished: now - 5), now: now) == .done, "just finished is done")
        expect(StripDots.state(of: session("a", .idle, finished: now - 31), now: now) == .idle, "done turns idle after 30 s")
        expect(StripDots.state(of: session("a", .idle, finished: now - 5, failedAgent: true), now: now) == .failed, "a failed subagent is failed, over done")
        expect(StripDots.state(of: session("a", .working, failedAgent: true), now: now) == .working, "working beats an old failure")
        let mixed = [session("c", .idle, started: 300), session("b", .working, started: 200), session("a", .waiting, started: 200), session("d", .working, started: 100)]
        expect(StripDots.list(mixed, now: now) == [.working, .waiting, .working, .idle], "stable order by start then id")
        var flipped = mixed
        flipped[1].phase = .waiting
        expect(StripDots.list(flipped, now: now).count == 4 && StripDots.list(flipped, now: now)[0] == .working, "a state change moves no dot")

        // The slot order is unchanged.
        expect(WingSlot.pick(waiting: 1, vpnDropped: true, memoryCritical: true, justDone: true, prodAlert: true, buildFailure: true, pullRequestNews: 2, deployWorse: true, watchdog: true, subagents: 1) == .waiting(1), "waiting first")
        expect(WingSlot.pick(waiting: 0, justDone: false, prodAlert: false, buildFailure: true, pullRequestNews: 2, subagents: 1) == .buildFailure, "failure before PR news")
        expect(WingSlot.pick(waiting: 0, justDone: false, prodAlert: false, buildFailure: false, subagents: 0) == WingSlot.none, "builds never take the right wing: the left shows them")

        // Part C: builds show on the left only. A running build never fills the right wing, and
        // with a subagent running the right wing says that (the next slot), not the build.
        expect(WingSlot.pick(waiting: 0, justDone: false, prodAlert: false, buildFailure: false, subagents: 2) == .subagents(2), "right wing falls through to subagents")
        expect(WingSlot.pick(waiting: 0, justDone: false, prodAlert: false, buildFailure: true, subagents: 0) == .buildFailure, "a failed build still takes the right wing")

        // The closed notch: left words, the one status on the right, the wing width.
        func strip(_ dots: [DotState], builds: Int = 0, slot: WingSlot = .none, corner: StripState.Corner? = nil) -> StripState {
            var st = StripState(); st.dots = dots; st.builds = builds; st.slot = slot; st.corner = corner; return st
        }
        expect(ClosedStrip.leftText(strip([.working, .waiting, .idle])) == "2 running", "left: 2 running")
        expect(ClosedStrip.leftText(strip([.idle], slot: .done)) == "Done", "left: Done")
        expect(ClosedStrip.leftText(strip([.idle], builds: 3)) == "3 builds" && ClosedStrip.leftText(strip([], builds: 1)) == "1 build", "left: builds")
        expect(ClosedStrip.leftText(strip([])) == "Idle", "left: Idle")
        func agents(_ st: StripState, _ n: Int) -> StripState { var c = st; c.agents = n; return c }
        expect(ClosedStrip.leftText(agents(strip([.working, .working]), 5)) == "2 running \u{00B7} 5 agents", "left: running and agents")
        expect(ClosedStrip.leftText(agents(strip([.working]), 1)) == "1 running \u{00B7} 1 agent", "left: one agent is singular")
        expect(ClosedStrip.leftText(agents(strip([.working]), 0)) == "1 running", "left: no agents, unchanged")
        expect(ClosedStrip.leftText(agents(strip([.idle]), 2)) == "2 agents", "left: agents alone")
        let wide = agents(strip([.working, .working]), 12)
        expect(ClosedStrip.leftText(wide) == "2 running \u{00B7} 12 agents", "left: two-digit agents")
        let sub = liveSub(AgentNow(id: "a", type: "code-finder", startedAt: 0), activity: 100, now: 400)
        expect(sub.quiet && sub.tool == "quiet", "inline agent: quiet after 90 s without a tool")
        // A silent review's chip: amber, still, and wide enough for its words (also beside "2 running \u{00B7} 12 agents").
        var quietReview = strip([.working])
        quietReview.review = "Review quiet 125m"
        let quietChip = ClosedStrip.status(quietReview)
        expect(quietChip?.quiet == true && quietChip?.spinning == true, "right: a silent review is the quiet chip")
        var normalReview = strip([.working])
        normalReview.review = "Review 6/18"
        expect(ClosedStrip.status(normalReview)?.quiet == false, "right: a review at work is not quiet")
        expect(ClosedStrip.wing(quietReview, petOn: true) >= ClosedStrip.statusWidth(quietChip) && ClosedStrip.wing(quietReview, petOn: true) <= ClosedStrip.capWithAgents, "wing: the quiet chip fits, within the 200 cap")
        var quietWithAgents = agents(wide, 12)
        quietWithAgents.review = "Review quiet 12m"
        expect(ClosedStrip.wing(quietWithAgents, petOn: true) <= ClosedStrip.capWithAgents && ClosedStrip.statusWidth(ClosedStrip.status(quietWithAgents)) <= ClosedStrip.capWithAgents, "wing: quiet chip beside the agents text stays within 200")
        expect(ClosedStrip.status(strip([.working])) == nil, "right: nothing when nothing needs you")
        expect(ClosedStrip.status(strip([.waiting], slot: .waiting(1)))?.tone == .amber, "right: waiting is amber")
        expect(ClosedStrip.status(strip([], slot: .prodAlert))?.text == "Prod alert", "right: prod alert")
        expect(ClosedStrip.status(strip([], slot: .done))?.tone == .green, "right: done is green")
        expect(ClosedStrip.status(strip([], slot: .vpnDropped))?.tone == .yellow && ClosedStrip.status(strip([], slot: .memoryCritical))?.tone == .yellow, "right: machine and VPN only when wrong")
        expect(ClosedStrip.status(strip([], slot: .pullRequestNews(2))) == nil && ClosedStrip.status(strip([], slot: .subagents(2))) == nil, "right: PR news and subagents stay quiet")
        expect(ClosedStrip.status(strip([], corner: .prod))?.text == "Prod alert", "right: a seen but open prod alert still shows")
        for slot in [WingSlot.waiting(2), .vpnDropped, .memoryCritical, .done, .prodAlert, .deployWorse, .watchdog, .buildFailure] {
            let st = strip(Array(repeating: .working, count: 9), builds: 12, slot: slot)
            expect(ClosedStrip.wing(st, petOn: true) <= ClosedStrip.cap && ClosedStrip.wing(st, petOn: true) >= ClosedStrip.floor, "wing within floor and cap for \(slot)")
        }
        expect(ClosedStrip.wing(strip([]), petOn: true) == ClosedStrip.floor, "idle wing is the floor")

        // The pet: highest first.
        expect(PetPose.resolve(waiting: true, alarm: true, celebrating: true, working: true) == .waving, "pet: waiting first")
        expect(PetPose.resolve(waiting: false, alarm: true, celebrating: true, working: true) == .alarmed, "pet: alarm over celebrate")
        expect(PetPose.resolve(waiting: false, alarm: false, celebrating: true, working: true) == .celebrate, "pet: celebrate over working")
        expect(PetPose.resolve(waiting: false, alarm: false, celebrating: false, working: true) == .focused, "pet: working")
        expect(PetPose.resolve(waiting: false, alarm: false, celebrating: false, working: false) == .asleep, "pet: asleep")
        // Calm and attention gating of the edge effect, and Reduce Motion.
        func mode(_ style: EffectsPrefs.Style = .lights, calm: Bool = true, reduce: Bool = false, _ attention: Attention = .none, busy: Bool = false, only: Bool = true) -> EffectMode {
            EffectGate.mode(style: style, calm: calm, reduceMotion: reduce, attention: attention, busy: busy, onlyWhileWorking: only)
        }
        expect(mode(.off, .alarm) == .hidden, "style off draws nothing")
        expect(mode(.lights, .waiting) == .hidden && mode(.scanner, calm: false, .waiting, busy: true) == .hidden, "waiting: the amber glow has it alone")
        expect(mode(.scanner, busy: true) == .hidden && mode(.aurora, busy: true, only: false) == .hidden, "calm: scanner and aurora rest hidden, even while working")
        expect(mode(.lights, busy: true) == .resting && mode(.neon, busy: true) == .resting, "calm: lights and neon rest still while working")
        expect(mode(.lights, busy: false, only: true) == .hidden && mode(.lights, busy: false, only: false) == .resting, "calm: resting follows Only while working")
        expect(mode(.scanner, .alarm) == .animated && mode(.lights, .alarm) == .animated, "calm: a failure animates the style")
        expect(mode(.scanner, reduce: true, .alarm) == .still && mode(.neon, reduce: true, .alarm) == .still, "Reduce Motion: a failure is still, at full strength")
        expect(mode(.lights, calm: false, busy: true) == .animated && mode(.scanner, calm: false, busy: false, only: true) == .hidden && mode(.scanner, calm: false, busy: false, only: false) == .animated, "calm off: the old behaviour")
        expect(mode(.lights, calm: false, reduce: true, busy: true) == .still, "calm off under Reduce Motion: still")
        expect(EffectGate.glow(attention: .waiting, calm: true, style: .lights) == .amber && EffectGate.glow(attention: .waiting, calm: false, style: .off) == .amber, "waiting: amber glow")
        expect(EffectGate.glow(attention: .alarm, calm: true, style: .off) == .red && EffectGate.glow(attention: .alarm, calm: true, style: .neon) == nil && EffectGate.glow(attention: .alarm, calm: false, style: .off) == nil, "alarm: red glow only when the style is off and calm is on")
        expect(EffectGate.glow(attention: .none, calm: true, style: .off) == nil, "no attention, no glow")

        // Attention from the slot and sessions.
        expect(Attention.of(waiting: 1, slot: .none, sessionFailed: false) == .waiting, "attention: waiting")
        expect(Attention.of(waiting: 0, slot: .buildFailure, sessionFailed: false) == .alarm && Attention.of(waiting: 0, slot: .prodAlert, sessionFailed: false) == .alarm && Attention.of(waiting: 0, slot: .none, sessionFailed: true) == .alarm, "attention: failure and alert")
        expect(Attention.of(waiting: 0, slot: .done, sessionFailed: false) == .none && Attention.of(waiting: 0, slot: .pullRequestNews(2), sessionFailed: false) == .none, "attention: done and PR news are not")

        // The state: derived from plain inputs, and the clock alone changes nothing.
        var input = StripInputs()
        input.sessions = [session("a", .working, started: 100), session("b", .idle, started: 101)]
        input.now = 500
        input.lastDoneAt = 10
        let a = StripState.make(input)
        input.now = 501
        expect(a == StripState.make(input), "one second later, the same state")
        expect(a.dots == [.working, .idle] && a.pose == .focused && a.attention == .none && a.hasSessions, "state from two sessions")
        input.lastDoneAt = 499
        expect(StripState.make(input).slot == .done && StripState.make(input).pose == .celebrate, "just done: the word and the pet celebrate")
        input.now = 504
        expect(StripState.make(input).slot == .none, "done fades after 4 s")
        input.sessions[0].phase = .waiting
        let waiting = StripState.make(input)
        expect(waiting.attention == .waiting && waiting.pose == .waving && waiting.slot == .waiting(1) && waiting.waiting == 1, "a waiting session: attention, pet waves, slot")
        input.sessions = []
        input.prodOpenAlert = true
        let alert = StripState.make(input)
        expect(alert.pose == .alarmed && alert.corner == .prod, "an open prod alert: pet alarmed, corner dot")
        var machine = StripInputs(); machine.sessions = [session("m", .working)]; machine.vpnSlot = true
        expect(StripState.make(machine).pose == .alarmed, "a dropped VPN: the pet is alarmed, even over working")
        var empty = StripInputs(); empty.now = 1_000
        expect(StripState.make(empty).pose == .asleep && ClosedStrip.status(StripState.make(empty)) == nil, "nothing at all: pet asleep, no status")

        // Labels.
        expect(WingLabels.left(dots: [.waiting, .working, .working], builds: 0) == "3 sessions: 1 waiting, 2 working.", "left label: \(WingLabels.left(dots: [.waiting, .working, .working], builds: 0))")
        expect(WingLabels.left(dots: [.idle], builds: 2) == "1 session: 1 idle. 2 builds running.", "left label with builds: \(WingLabels.left(dots: [.idle], builds: 2))")
        expect(WingLabels.left(dots: [], builds: 0) == "No sessions.", "left label, none")
        // Strip motion: only with calm off and Reduce Motion off; layers run only when not suspended and visible.
        expect(StripMotion.animated(calm: false, reduceMotion: false), "calm off: the strip moves")
        expect(!StripMotion.animated(calm: true, reduceMotion: false), "calm on: the strip is as built before")
        expect(!StripMotion.animated(calm: false, reduceMotion: true), "Reduce Motion: static poses")
        expect(StripMotion.runs(animated: true, suspended: false, visible: true), "layers run when awake and visible")
        expect(!StripMotion.runs(animated: true, suspended: true, visible: true), "locked screen or sleeping display removes the animations")
        expect(!StripMotion.runs(animated: true, suspended: false, visible: false), "a strip not visible removes the animations")
        expect(!StripMotion.runs(animated: false, suspended: false, visible: true), "not animated never runs")
        for pose in [PetPose.asleep, .focused, .waving, .alarmed, .celebrate] {
            let swing = PetMotionSpec.swing(pose)
            expect(swing == nil || (swing!.cycle > 0.3 && swing!.degrees > 0), "pet swing for \(pose) is well-formed")
        }
        expect(PetMotionSpec.maxFPS <= 30 && PetMotionSpec.blinks(.focused) && !PetMotionSpec.blinks(.asleep), "pet motion: 30 fps cap, blinks only when awake")

        print(failures == 0 ? "strip selfcheck: \(checks)/\(checks) ok" : "strip selfcheck: \(failures) of \(checks) FAILED")
        return failures == 0 ? 0 : 1
    }
}
