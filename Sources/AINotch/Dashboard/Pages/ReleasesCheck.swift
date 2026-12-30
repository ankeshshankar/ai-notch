import AppKit
import BoardCore
import DashCore
import SwiftUI

// The second half of `AINotch --releases-page-check`: what the picture says, where everything stands and what a click
// opens, in every state and at six window sizes, on made-up data. Nothing on the screen.
extension ReleasesPageCheck {
    static let states = ["next", "sending", "arriving", "sent", "old", "waiting", "failed", "outage", "long", "none", "reading", "broken", "off"]
    /// The page of windows of 1440x900, 1240x800, 1239x800, 1100x700, 1030x700 and 980x620.
    static let sizes = [CGSize(width: 1440, height: 822), CGSize(width: 1240, height: 722), CGSize(width: 1239, height: 722), CGSize(width: 1100, height: 622), CGSize(width: 1030, height: 622), CGSize(width: 980, height: 542)]

    static func layout() -> (checks: Int, failures: Int) {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        light(expect)
        clicks(expect)
        for size in sizes { for state in states { places(expect, state, size) } }
        return (checks, failures)
    }

    /// The lamp and the windows never say more than is known.
    private static func light(_ expect: (Bool, String) -> Void) {
        // The lamp follows the page's own sentence: this holds the two together.
        for kind in ["next", "sent"] {
            for (hue, says) in [(LHue.ok, ReleasesHealth.well), (.warn, .look), (.bad, .bad)] {
                var i = ReleasesSample.make(kind); i.health = hue
                expect(i.snapshot().health == says, "\(kind), \(hue): the lamp says what the sentence says, got \(i.snapshot().health)")
            }
            var i = ReleasesSample.make(kind); i.health = nil
            expect(i.snapshot().health == .unknown, "\(kind), no health known: the lamp is dark")
        }
        for kind in ["reading", "none", "broken", "off"] { expect(ReleasesSample.make(kind).snapshot().health == .unknown, "\(kind): the lamp is dark") }
        for kind in states {
            let s = ReleasesSample.make(kind).snapshot()
            for panel in s.panels {
                expect(panel.rows.map(\.name) == ReleasesReach.names, "\(kind), \(panel.place.title): Backend, iPhone app, Android app")
                for row in panel.rows {
                    let l = s.light(row), at = "\(kind), \(panel.place.title), \(row.name)"
                    expect(l.isThere == (row.version != nil), "\(at): a parcel in the window only for a version that is there")
                    expect((l.lamp == .red) == (row.tone == .failed) && (l.lamp == .amber) == (row.tone == .waiting) && (l.lamp == .warm) == (row.tone == .working), "\(at): the light is the row's own state")
                    let isKnown = row.version != nil || row.tone != .idle || row.detail == ReleasesSnapshot.nothingSent
                    expect(isKnown || l.fog == 1, "\(at): not known lies in fog")
                    expect((row.name == "Backend" ? s.runsSource : s.appSource).isFresh || l.fog > 0, "\(at): an old answer is not shown as a new one")
                }
            }
        }
        expect(ReleasesSample.make("next").snapshot().light(ReleasesSample.make("next").snapshot().panels[1].rows[0]).lamp == .warm, "a deploy that runs is lit warm")
    }

    /// Everything that could be opened or pressed still can be, and leads where it led.
    private static func clicks(_ expect: (Bool, String) -> Void) {
        for kind in states {
            let s = ReleasesSample.make(kind).snapshot(), first = s.steps.first?.id
            for step in s.steps {
                let o = ReleasesOpened(.step(step.id), in: s, isFirst: step.id == first)
                expect(o?.title == step.title && o?.line == step.detail + step.more && o?.note == step.note && o?.over == step.state && o?.isOverBad == (step.tone == .failed), "\(kind), \(step.id): opened with all its words")
                expect(o?.url == (step.button == nil ? nil : step.url) && (o?.button != nil) == (step.button != nil && step.url != nil), "\(kind), \(step.id): its button has its own address")
                expect(o?.isMain == (step.id == first && step.button != nil && step.url != nil && (step.tone == .failed || step.tone == .waiting)), "\(kind), \(step.id): the bright button is the one thing to do now")
                expect(s.parts(of: step.id).allSatisfy { ReleasesOpened($0, in: s, isFirst: false) != nil }, "\(kind), \(step.id): it marks windows that are there")
            }
            expect(kind == "none" || s.steps.isEmpty || s.steps.contains { !s.parts(of: $0.id).isEmpty }, "\(kind): steps point into the picture")
            for panel in s.panels { for row in panel.rows {
                let o = ReleasesOpened(.part(panel.place, row.name), in: s, isFirst: false)
                expect(o?.url == row.url && (o?.button == "Open in browser") == (row.url != nil) && o?.note == row.help, "\(kind), \(panel.place.title), \(row.name): opens, and leads to the browser")
            } }
            for c in s.changes {
                let o = ReleasesOpened(.change(c.id), in: s, isFirst: false)
                expect(o?.title == c.full, "\(kind), \(c.id): the change opens with its whole title")
                expect(o?.url == c.url && o?.button == (c.url == nil ? nil : c.hasFailed ? "Open the log" : "Open"), "\(kind), \(c.id): a button only for a pipeline that was read")
                expect(!c.hasFailed || c.url != nil, "\(kind), \(c.id): a failed one has its log")
            }
            expect(ReleasesOpened(.step("gone"), in: s, isFirst: true) == nil && ReleasesOpened(.change("gone"), in: s, isFirst: false) == nil, "\(kind): what is gone is not opened")
        }
        let s = ReleasesSample.make().snapshot()
        expect(Set(s.changes("").map(\.id)) == Set(s.changes.map(\.id)) && s.changes(" ").count == s.changes.count, "no search: all of them")
        expect(s.changes("GATE").count == 1 && s.changes("backend").count == 6 && s.changes("zzzz").isEmpty, "a search goes over title and repository")
        expect(s.today("stage").allSatisfy { $0.place == "Stage" } && !s.today("stage").isEmpty, "a search goes over today too")
    }

    /// One parcel for one change, nothing on top of something else, and every state can be laid out.
    private static func places(_ expect: (Bool, String) -> Void, _ kind: String, _ size: CGSize) {
        let s = ReleasesSample.make(kind).snapshot(), plan = ReleasesPlan(width: size.width, height: size.height), at = "\(kind) at \(Int(size.width))"
        let changes = s.changes(""), stand = plan.parcels(changes), all = stand.all, wide = 6.6 * plan.parcel
        expect(all.count + stand.more == changes.count && Set(all.map(\.id)).count == all.count && all.allSatisfy { p in changes.contains { $0.id == p.id } }, "\(at): a parcel for each change, or how many more")
        expect(changes.filter(\.hasFailed).allSatisfy { c in all.contains { $0.id == c.id && $0.isBad } } && all.filter(\.isBad).count == changes.filter(\.hasFailed).count, "\(at): each failed one is a red parcel")
        expect(all.allSatisfy { $0.x - wide / 2 >= plan.pad - 1 && $0.x + wide / 2 <= plan.parcelsEnd - (stand.more > 0 ? 24 : 0) }, "\(at): the parcels are in their room, and the number has its own")
        for (i, a) in all.enumerated() { for b in all[(i + 1)...] where abs(a.x - b.x) < wide && abs(a.y - b.y) < 5.6 * plan.parcel { expect(false, "\(at): \(a.id) and \(b.id) are on top of each other") } }
        for (i, a) in all.enumerated() where a.y < plan.quay - plan.layer / 2 { expect(all[..<i].contains { $0.y > a.y && abs($0.x - a.x) < wide * 0.8 }, "\(at): \(a.id) stands on another one") }

        for place in 0..<3 {
            let next = place == 2 ? plan.width - plan.pad : plan.spot(place + 1, 0).x
            expect(plan.labelLeft(place) + plan.labelWide(place) <= next && plan.labelWide(place) > 100, "\(at): names \(place) have their room, \(Int(plan.labelWide(place))) points")
            expect(plan.headLeft(place) + plan.headWide(place) <= (place == 2 ? next : place == 1 ? plan.quayEnd : next), "\(at): heading \(place) ends before the next")
            for row in 0..<3 {
                let w = plan.window(place, row), box = plan.spot(place, row)
                expect(w.x >= box.x && w.x + w.wide < plan.labelLeft(place) && w.y > box.y && w.y + w.high < box.y + box.high, "\(at): window \(place).\(row) is in its storey, beside its name")
            }
            expect(plan.spot(place, 2).y + plan.storey <= plan.quay + 1, "\(at): the storeys end on the quay")
        }
        expect(plan.lampY - plan.pick(40, 28) > 0 && plan.listsHigh > plan.pick(300, 240), "\(at): the lamp is under the bar, the lists have \(Int(plan.listsHigh)) points")

        // In a window that is never shown: without one the lists have no content to measure.
        let host = NSHostingView(rootView: ReleasesContent(snapshot: s) { Color.clear.frame(width: 26, height: 22) })
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false; window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)); host.layoutSubtreeIfNeeded()
        func scrolls(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrolls) }
        let lists = scrolls(host)
        expect(lists.count == 3, "\(at): what is in it, its steps and today, got \(lists.count)")
        expect(lists.allSatisfy { (1...$0.frame.width + 1).contains($0.documentView?.frame.width ?? 0) }, "\(at): nothing wider than its column")
        let bottom = lists.map { host.convert($0.bounds, from: $0) }.map { host.isFlipped ? $0.maxY : host.bounds.height - $0.minY }.max() ?? 0
        expect(bottom <= size.height + 0.5, "\(at): the lists end in the window, \(Int(bottom))")
        // The five steps are the page's work: in a window of the usual size all of them are in view.
        if let steps = lists.min(by: { abs(host.convert($0.bounds, from: $0).minX - plan.left(1) + 10) < abs(host.convert($1.bounds, from: $1).minX - plan.left(1) + 10) }), s.steps.count <= 5 {
            expect(Double(s.steps.count) * plan.pick(48, 38) <= steps.frame.height, "\(at): every step is in view")
        }
    }
}

// `AINotch --releases-bench [--small]`: the page on made-up data in a window in front that takes no click and no focus,
// for about ten seconds. Prints how long the main thread was busy for each kind of change, and what it does at rest.
@MainActor
enum ReleasesBench {
    private final class Script: ObservableObject { @Published var picked: ReleasesPick?; @Published var over: ReleasesPick?; @Published var kind = "next" }
    private struct Stage: View {
        @ObservedObject var script: Script
        let states: [String: ReleasesSnapshot]
        var body: some View { ReleasesContent(snapshot: states[script.kind]!, picked: script.picked, over: script.over) { Color.clear.frame(width: 26, height: 22) }.background(DK.window) }
    }
    private static var held: [Any] = []

    static func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let size = CommandLine.arguments.contains("--small") ? CGSize(width: 980, height: 542) : CGSize(width: 1440, height: 822)
        let states = Dictionary(uniqueKeysWithValues: ["next", "sending"].map { ($0, ReleasesSample.make($0).snapshot()) }), s = states["next"]!
        let script = Script(), window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: Stage(script: script, states: states))
        window.appearance = NSAppearance(named: .darkAqua)
        window.ignoresMouseEvents = true; window.level = .floating
        if let screen = NSScreen.main { window.setFrameOrigin(CGPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2)) }
        window.orderFrontRegardless()
        let turns = DashTurns()
        held = [window, script, turns]
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            await wait(2.5)
            let all = s.changes(""), over: [ReleasesPick] = all.prefix(4).map { .change($0.id) } + [.part(.dev, "Backend"), .part(.stage, "iPhone app"), .part(.production, "Android app"), .step("deploy-stage")]
            for p in over { script.over = p; await wait(0.2) }
            script.over = nil; await wait(0.5); turns.clear()
            for p in over + over { script.over = p; await wait(0.12) }
            script.over = nil; await wait(0.4); turns.line("pointer over sixteen things")
            for p in over { script.picked = p; await wait(0.25) }
            turns.clear()
            var opened: [DashTurns.Turn] = [], slow = (0.0, "")
            for p in over + over {
                script.picked = p; await wait(0.3)
                let these = turns.take(), longest = these.max { $0.own < $1.own } ?? .init()
                if longest.own > slow.0 { slow = (longest.own, "\(p)") }
                if CommandLine.arguments.contains("--each") { print(String(format: "    %.1f ms our own (", longest.own) + DashTurns.say(longest) + ") \(p)") }
                opened += these
            }
            DashTurns.line("sixteen opened", opened); print(String(format: "  the longest, %.1f ms, was %@", slow.0, slow.1))
            script.picked = nil; await wait(0.8); turns.clear()
            for k in ["sending", "next", "sending", "next"] { script.kind = k; await wait(0.6) }
            turns.line("four times new data, the picture made anew")
            let used = DashTurns.used(); await wait(6)
            turns.line("six seconds at rest"); print(String(format: "processor at rest: %.2f%% of one core", (DashTurns.used() - used) / 6 * 100))
            exit(0)
        }
        app.run()
        exit(0)
    }
}
