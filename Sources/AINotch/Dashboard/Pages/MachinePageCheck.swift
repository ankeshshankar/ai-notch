import AppKit
import NotchCore
import SwiftUI

// `AINotch --machine-page-check`: the Machine page. The memory since the start on times worked out by hand, the house for
// every size of Mac and window, the same warnings as the store the notch reads, and in a real window nobody sees: the pointer,
// the buttons and the keys. No process is closed and no setting changed: the store in here has no scanner, the buttons of the
// window only write down what was asked.
@MainActor
enum MachinePageCheck {
    typealias F = MachinePageFixture
    typealias S = MachinePageState
    typealias Say = (Bool, String) -> Void

    static func run() -> Int32 {
        var checks = 0, failures = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        history(expect); line(expect); house(expect); rows(expect); words(expect); same(expect); feed(expect); live(expect)
        print("machine-page-check: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }

    // MARK: Since the start

    private static func history(_ expect: Say) {
        func m(_ used: Double, _ compressed: Double = 1) -> MachineMemory { F.memory(used, compressed) }
        var h = MachineHistory()
        for (t, used) in [(0.0, 10.0), (2, 12), (4, 11)] { h.add(m(used), level: t == 2 ? .warning : .normal, at: t) }
        expect(h.samples.count == 1 && h.samples[0].used == 120 && h.samples[0].level == .warning && h.samples[0].until == 4, "scans in the same ten seconds are one point, the highest of them: \(h.samples)")
        h.add(m(9), level: .normal, at: 10)
        expect(h.samples.map(\.used) == [120, 90] && !h.samples[1].isAfterGap && h.peak == .init(used: 120, at: 2), "ten seconds on it is the next; the highest is known with its time")
        h.add(m(9), level: .normal, at: 70)
        h.add(m(9), level: .normal, at: 131)
        expect(h.samples.map(\.isAfterGap) == [false, false, false, true], "60 seconds without a scan are no gap, 61 are")
        h.add(m(8), level: .normal, at: 111)
        expect(h.samples.last?.until == 131 && h.samples.count == 4, "a clock put back a little does not turn the line round")
        h.add(m(8), level: .normal, at: 40)
        expect(h.samples.count == 1 && h.start == 40 && h.peak == .init(used: 80, at: 40), "put back further, the line starts again")
        // Four days of a scan every two seconds, with one of them high.
        var long = MachineHistory()
        let spike = 2 * 60_001.0
        for i in 0..<172_800 { let t = Double(i) * 2; long.add(m(t == spike ? 47 : 20 + sin(t / 9000)), level: .normal, at: t) }
        expect(long.samples.count <= MachineHistory.most && long.samples.count > 200, "four days are \(long.samples.count) points")
        expect(long.start == 0 && long.samples.last?.until == 345_598, "from the first scan to the last")
        expect(long.samples.filter { $0.used == 470 }.count == 1 && long.samples.contains { $0.used == 470 && $0.at <= spike && $0.until >= spike } && long.peak == .init(used: 470, at: spike), "a single high scan is still in them")
        expect(zip(long.samples, long.samples.dropFirst()).allSatisfy { $0.until < $1.at && $1.at - $0.at <= long.step * 2 } && !long.samples.contains(where: \.isAfterGap), "in order, without a hole")
        // Nothing but short looks with sleep between them.
        var naps = MachineHistory()
        for i in 0..<1200 { naps.add(m(20), level: .normal, at: Double(i) * 4000) }
        expect(naps.samples.count <= MachineHistory.most && naps.samples.last?.at == 1199 * 4000 && naps.samples.dropFirst().allSatisfy(\.isAfterGap), "with nothing but gaps the oldest goes: \(naps.samples.count)")
        // The object the store keeps.
        let trail = MachineTrail()
        expect(!trail.hasScanned, "not scanned at first")
        trail.took(nil, level: .normal, at: 5)
        expect(trail.hasScanned && trail.history.samples.isEmpty, "a scan that failed is a scan, but no point")
        trail.took(m(20), level: .normal, at: 7); trail.clear()
        expect(!trail.hasScanned && trail.history == MachineHistory(), "turned off, it is forgotten")
    }

    private static func line(_ expect: Say) {
        for name in ["normal", "full", "first", "small"] {
            let t = F.state(name).trail, p = t.points
            expect(p.first!.x >= 0 && p.last!.to == 1 && p.allSatisfy { $0.x <= 1 && $0.to >= $0.x } && zip(p, p.dropFirst()).allSatisfy { $0.x < $1.x }, "\(name): the points run from the start to now")
            expect(t.now - t.start >= MachineTrailLine.least, "\(name): at least five minutes are shown")
        }
        expect(F.state("first").trail.points[0].x > 0.6, "the first scans are not stretched over the whole line")
        let t = F.state("normal").trail, gap = t.points.firstIndex(where: \.isAfterGap)!
        expect(t.points.filter(\.isAfterGap).count == 1 && abs((t.points[gap].at - t.points[gap - 1].at) / 3600 - 0.9) < 0.05, "the hour asleep is one gap")
        expect(t.point(at: 0) == 0 && t.point(at: 1) == t.points.count - 1 && t.point(at: -0.1) == nil && t.point(at: t.points[gap].x) == gap, "a place on the line is its point")
        // A scan that finds the same a moment later changes nothing on the page.
        var i = F.input("normal")
        i.now = F.clock.rounded() - F.clock.rounded().truncatingRemainder(dividingBy: 10) + 20
        let a = S.make(i); i.now += 4; i.snapshot.scannedAt += 4
        expect(a == S.make(i), "nothing new is nothing to draw")
        // The hours under it.
        for (hours, width, least) in [(0.09, 436.0, 78.0), (0.5, 436, 78), (3, 436, 78), (7.2, 860, 92), (30, 860, 92), (100, 1240, 92), (900, 1240, 92)] {
            let ticks = MachineTicks.make(from: F.clock - hours * 3600, to: F.clock, width: width, least: least), per = width / (hours * 3600)
            expect(ticks.count >= 2 && ticks.allSatisfy { $0.at >= F.clock - hours * 3600 && $0.at <= F.clock && !$0.name.isEmpty } && zip(ticks, ticks.dropFirst()).allSatisfy { ($1.at - $0.at) * per >= least - 0.01 }, "\(hours) hours: \(ticks.map(\.name))")
        }
        expect(MachineTicks.make(from: F.clock - 100 * 3600, to: F.clock, width: 1240, least: 92).contains { Calendar.current.shortWeekdaySymbols.contains($0.name) } && MachineTicks.make(from: 0, to: 0, width: 400, least: 80).isEmpty, "over days midnight is the day's name; no time, no hours")
    }

    // MARK: The house

    private static func house(_ expect: Say) {
        for (total, unit, count) in [(8, 2.5, 32), (16, 5, 32), (18, 5, 36), (24, 5, 48), (32, 10, 32), (36, 10, 36), (48, 10, 48), (64, 10, 64), (96, 20, 48), (128, 20, 64), (192, 40, 48), (256, 40, 64), (512, 80, 64)] as [(Int, Double, Int)] {
            let u = MachineHouse.unit(total: total * 10)
            expect(u == unit && Int((Double(total * 10) / u).rounded()) == count, "\(total) GB: a window is \(u / 10) GB")
        }
        for (w, h) in [(980.0, 620.0), (980, 700), (1100, 760), (1240, 800), (1440, 900), (1920, 1080), (2560, 1440)] {
            let room = PageRoom(CGSize(width: w, height: h)), at = MachinePlace(room), size = "\(Int(w))x\(Int(h))"
            expect(room.h - at.ground > 200, "\(size): the lists have room: \(room.h - at.ground)")
            expect(at.y(0, of: 480) == at.none && at.y(480, of: 480) == at.all && at.y(999, of: 480) == at.all, "\(size): the scale goes from none to all")
            for total in [8, 16, 18, 24, 32, 36, 48, 64, 96, 128, 192, 512] {
                let used = total * 7, packed = total * 2, house = MachineHouse(.init(used: used, compressed: packed, total: total * 10), place: at), all = (0..<house.count).map(house.frame), what = "\(size), \(total) GB"
                expect(house.rows * house.columns == house.count && (32...64).contains(house.count), "\(what): full floors, \(house.rows) of \(house.columns)")
                expect(all.allSatisfy { $0.minX >= house.left + 3 && $0.maxX <= house.right - 3 && $0.minY >= house.eaves && $0.maxY <= at.floor - 4 && $0.width >= 12 && $0.height >= 11 }, "\(what): every window in the house, and large enough to see")
                expect(all.indices.allSatisfy { i in all.indices.allSatisfy { i == $0 || !all[i].intersects(all[$0]) } } && all.indices.allSatisfy { house.window(at: CGPoint(x: all[$0].midX, y: all[$0].midY)) == $0 }, "\(what): none on another, and a point in one is it")
                expect(house.right + room.pick(30, 20) + 12 <= w && house.shore - at.x0 > w * 0.38, "\(what): room for the water and for who lives there: \(house.shore - at.x0)")
                // What is lit, and the water beside it.
                let lit = house.lit.reduce(0, +) * house.unit
                expect(abs(lit - Double(used)) <= house.unit / 8 + 0.001, "\(what): lit for what is in use: \(lit) of \(used)")
                let top = all[house.inUse - 1]
                expect(at.y(Double(used), of: total * 10) > top.minY - 8 && at.y(Double(used), of: total * 10) < top.maxY + 8, "\(what): the water stands at the lights' floor")
                let parts = (0..<house.count).map(house.part)
                expect(parts.filter { $0 == .compressed }.count == Int((Double(packed) / house.unit).rounded()) && parts.filter { $0 == .free }.count == house.count - house.inUse, "\(what): the shutters and the dark ones")
                for mb in [1, 900, 5400, 400_000] { let r = house.windows(mb: mb); expect(r.lowerBound >= 0 && r.upperBound <= house.inUse && !r.isEmpty, "\(what): \(mb) MB are windows in use") }
            }
        }
        let h = MachineHouse(.init(used: 314, compressed: 42, total: 480), place: MachinePlace(PageRoom(CGSize(width: 1440, height: 900))))
        expect(h.windows(mb: 5400) == 4..<9 && h.inUse == 32 && h.compressed == 4 && h.unitName == "1 GB", "5.3 GB are five windows, over the four shutters")
        expect(MachineHouse(.init(used: 40, compressed: 0, total: 80), place: h.place).unitName == "256 MB" && MachineHouse(.init(used: 40, compressed: 0, total: 160), place: h.place).unitName == "512 MB", "a small Mac's window is less than a GB")
    }

    // MARK: The list

    private static func rows(_ expect: Say) {
        let s = F.state("normal"), i = F.input("normal")
        expect(s.rows.map(\.id) == i.snapshot.rows.map(\.id) && s.found == s.rows.count && s.foundMB == i.snapshot.rows.reduce(0) { $0 + $1.footprintMB } && s.largestMB == 5400, "every row of the scan, in its order")
        expect(s.rows.map(\.kind) == [.running, .idle, .inUse, .running, .idle, .idle, .running, .running], "\(s.rows.map(\.kind))")
        expect(s.rows[0].use == "3 processes, 34% CPU" && s.rows[1].cpu.isEmpty && s.rows[4].use == "1 process", "under one percent nothing is said of the CPU")
        func button(_ id: String, _ action: MachineStore.RowAction?) -> S.Row { F.state("normal", actions: action.map { [id: $0] } ?? [:]).rows.first { $0.id == id }! }
        expect(button("metro", nil).button == "Close" && button("metro", .confirm).button == "Confirm close" && button("metro", .closing).button == "Closing\u{2026}" && button("metro", .forceQuit).button == "Force quit" && button("metro", .confirmForce).button == "Confirm force quit" && button("metro", .failed("It is gone.")).button == "Not closed", "the words of a button")
        expect(button("simulator", nil).button == "Shut down" && button("simulator", .confirm).button == "Confirm shut down" && button("simulator", .closing).button == "Shutting down\u{2026}", "a simulator is shut down")
        expect(!button("metro", nil).isUrgent && button("metro", .confirm).isUrgent && button("metro", .forceQuit).isUrgent && button("metro", .confirmForce).isUrgent && button("metro", .closing).isClosing && button("metro", .failed("It is gone.")).help == "It is gone.", "which wait for a second click")
        expect(button("watchman", nil).button == nil && button("adb", nil).button == nil, "what is only shown has no button")
        // Close idle.
        expect(s.bulk == .init(text: "Close idle \u{00B7} 3 \u{00B7} 4.9 GB", count: 3, isArmed: false), "\(s.bulk?.text ?? "-")")
        expect(F.state("normal", actions: ["gradle": .closing, "jest": .forceQuit]).bulk?.count == 1 && F.state("empty").bulk == nil && F.state("first").bulk == nil, "not what is closing already; without an idle one it is not there")
        var armed = i; armed.isBulkArmed = true
        expect(S.make(armed).bulk?.text == "Confirm close 3", "its second click")
        // Search.
        let metro = F.state("long", query: "metro"), all = F.state("long")
        expect(!metro.rows.isEmpty && metro.rows.allSatisfy { $0.title.contains("Metro") } && metro.rows.count < all.rows.count && metro.found == all.found && metro.memory == all.memory && metro.largestMB == all.largestMB, "a search shows fewer rows of the same Mac")
        expect(metro.bulk == nil && all.bulk != nil && F.state("long", query: "  ") == all, "Close idle closes all of them, so it is not beside a part; a search of spaces is none")
        expect(MachinePageWords(state: F.state("normal", query: "zzz")).nothing.contains("zzz"), "a search without a match says so")
        // Held still under the pointer.
        var next = i
        next.snapshot.rows = [F.row("new", .metro, "Metro :9000", 9000, .inUse)] + i.snapshot.rows.reversed().filter { $0.id != "gradle" }
        next.snapshot.rows[next.snapshot.rows.firstIndex { $0.id == "metro" }!].footprintMB = 7777
        let held = s.held(S.make(next))
        expect(held.rows.map(\.id) == s.rows.map(\.id) + ["new"], "held: the order stays and what is new comes last: \(held.rows.map(\.id))")
        let gone = held.rows.first { $0.id == "gradle" }!
        expect(gone.kind == .gone && gone.button == nil && gone.state == "ended" && held.rows.first { $0.id == "metro" }!.mb == 7777, "what ended says so and has no button, the others say what they are now")
        expect(held.held(S.make(next)) == held, "and again it is the same")
        expect(s.held(F.state("off")).source == .off && s.held(F.state("normal", query: "metro")).rows.count == 1, "a search, and a guard turned off, are not held back")
    }

    private static func words(_ expect: Say) {
        func w(_ name: String) -> MachinePageWords { MachinePageWords(state: F.state(name)) }
        expect(w("normal").headline == "31.4 of 48 GB in use" && w("normal").line == "4.2 GB of it is compressed. Memory pressure is normal.", "\(w("normal").headline) / \(w("normal").line)")
        expect(w("full").line.hasSuffix("critical.") && w("warning").line.hasSuffix("warning."), "the pressure in a word")
        expect(w("off").headline == "The machine guard is off" && w("reading").headline == "Looking at the memory" && w("failed").headline == "The memory could not be read" && w("failed").line.hasPrefix("It is tried again"), "off, reading and failed are three things")
        for name in ["off", "reading", "failed"] { let s = F.state(name); expect(s.rows.isEmpty && s.trail.isEmpty && s.bulk == nil && s.memory == .init(), "\(name): no number") }
        let full = F.state("full"), warning = F.state("warning"), normal = F.state("normal")
        expect(full.level == .critical && full.warnings.map(\.text) == ["Memory nearly full", "2 verifies in parallel", "Critical pressure"] && full.warnings.map(\.isBad) == [false, false, true], "full: \(full.warnings.map(\.text))")
        expect(warning.level == .warning && warning.warnings.map(\.text) == ["Memory nearly full", "2 verifies in parallel"] && normal.level == .normal && normal.warnings.isEmpty, "nearly full, and nothing to say")
        expect(normal.nearlyFull == 440 && F.state("small").nearlyFull == 120, "nearly full starts where the notch turns amber: \(normal.nearlyFull)")
        expect(normal.memory.free == 166 && normal.trail.peak!.used > 314, "free is the rest, and the highest was more")
        expect(!normal.isIdle && F.state("idle").isIdle && F.state("empty").isIdle, "who lives there sleeps when nothing works")
        expect(MachinePageWords.whole(480) == "48 GB" && MachinePageWords.whole(183) == "18.3 GB", "whole numbers stay whole")
    }

    // MARK: The same as the store

    /// The notch's "Memory nearly full", Setup and the page all read one store.
    private static func same(_ expect: Say) {
        for name in ["normal", "warning", "small", "empty"] {
            // A store without a scanner: it is handed the scan, and its buttons reach no process.
            let store = MachineStore(), i = F.input(name)
            store.take(i.snapshot)
            var input = i
            input.config = store.config
            let s = S.make(input)
            expect(store.warnings == s.warnings.map(\.text) && store.level == s.level, "\(name): the store's warnings")
            expect(store.idleRows.count == s.bulk?.count ?? 0, "\(name): its idle ones")
            expect(store.trail.hasScanned && store.trail.history.samples.last?.used == s.memory.used, "\(name): the scan is on the line")
        }
    }

    // MARK: Behind the page

    private static func feed(_ expect: Say) {
        PagesLiveCheck.begin()
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: "AXEnhancedUserInterface")
        let store = MachineStore(), feed = MachinePageFeed()
        func wait() { PagesLiveCheck.Stage.spin(0.12) }
        func row(_ id: String) -> S.Row? { feed.state.rows.first { $0.id == id } }
        var scan = F.input("normal").snapshot
        feed.set(store)
        expect(store.isOn && feed.state.source == .reading, "before the first scan it says it is looking")
        store.take(scan); wait()
        expect(feed.state.source == .ready && feed.state.rows.count == scan.rows.count, "then it shows the scan")
        feed.actions.press("metro"); wait()
        expect(store.actions == ["metro": .confirm] && row("metro")?.button == "Confirm close", "a click on one in use asks for a second")
        // The row moved and changed its state since: the click is still for it, and for what it is now.
        scan.rows.reverse(); store.take(scan)
        feed.actions.press("emulator"); wait()
        expect(store.actions["emulator"] == .confirm && store.actions["metro"] == .confirm, "a click goes to the row that was clicked")
        feed.actions.press("nobody"); feed.actions.press("watchman"); wait()
        expect(store.actions.count == 2, "one that ended, or is only shown, is left alone")
        store.look(true); feed.actions.bulk(); wait()
        expect(store.bulkArmed && feed.state.bulk?.text == "Confirm close 3", "Close idle asks for a second click")
        store.look(false); wait()
        expect(!store.bulkArmed && feed.state.bulk?.isArmed == false, "looking away lets it go")
        // Held still.
        feed.actions.hold(true)
        let order = feed.state.rows.map(\.id)
        scan.rows.removeAll { $0.id == "jest" }; scan.rows.reverse(); store.take(scan); wait()
        expect(feed.state.rows.map(\.id) == order && row("jest")?.kind == .gone, "while it is pointed at nothing in the list moves")
        feed.actions.hold(false)
        expect(feed.state.rows.map(\.id) == scan.rows.map(\.id), "and after that it is the scan again")
        feed.show(query: "gradle")
        expect(feed.state.rows.map(\.id) == ["gradle"], "a search at once")
        feed.show(query: ""); feed.set(nil)
        let last = feed.state
        scan.rows.removeAll(); store.take(scan); wait()
        expect(feed.state == last, "out of sight it reads nothing")
        feed.set(store)
        expect(feed.state.rows.isEmpty && feed.state.source == .ready, "and back in sight it is up to date")
        scan.ok = false; store.take(scan); wait()
        expect(feed.state.source == .failed, "a scan that failed is said")
        feed.set(nil)
    }

    // MARK: In a window

    private static func live(_ expect: Say) {
        for size in [CGSize(width: 1440, height: 900), CGSize(width: 980, height: 620)] { board(size, expect) }
        // Nothing waits: the list is held while the pointer is on it, and no longer.
        do {
            var holds: [Bool] = []
            let stage = PagesLiveCheck.Stage(MachineBoard(state: F.state("normal"), actions: MachineActions(hold: { holds.append($0) })).padding(.top, DK.bar), CGSize(width: 1440, height: 900))
            defer { stage.close() }
            let away = CGPoint(x: 800, y: 140)
            stage.settle()
            stage.move(away); stage.click(away)
            holds = []
            stage.move(CGPoint(x: 300, y: 620)) { holds.last == true }
            expect(holds.last == true, "over the list it is held: \(holds)")
            stage.move(away) { holds.last == false }
            expect(holds.last == false, "beside it no longer: \(holds)")
        }
        // Turned off: a button to Setup, and nothing else to press.
        var opened = 0
        let stage = PagesLiveCheck.Stage(MachineBoard(state: F.state("off"), actions: MachineActions(setup: { opened += 1 })).padding(.top, DK.bar), CGSize(width: 1440, height: 900))
        defer { stage.close() }
        stage.settle()
        stage.move(CGPoint(x: 800, y: 140)); stage.click(CGPoint(x: 800, y: 140))
        if let b = stage.find("AXButton", "Open Setup") { stage.click(CGPoint(x: b.frame.midX, y: b.frame.midY)) }
        expect(opened == 1 && stage.find("AXButton", "Close") == nil, "off: Open Setup opens it: \(opened)")
    }

    private static func board(_ size: CGSize, _ expect: Say) {
        let what = "\(Int(size.width))", s = F.state("normal", actions: ["metro": .confirm])
        var pressed: [String] = [], bulk = 0, lid: [Bool] = [], holds: [Bool] = []
        let actions = MachineActions(press: { pressed.append($0) }, bulk: { bulk += 1 }, lid: { lid.append($0) }, hold: { holds.append($0) })
        let stage = PagesLiveCheck.Stage(MachineBoard(state: s, actions: actions).padding(.top, DK.bar), size)
        defer { stage.close() }
        stage.settle()
        let room = PageRoom(size), at = MachinePlace(room), house = MachineHouse(s.memory, place: at), away = CGPoint(x: house.shore - 60, y: DK.bar + 22)
        func says(_ text: String) -> Bool { stage.tree().contains { ($0.label + " " + $0.value).contains(text) } }
        func reads(_ text: String) -> Bool { stage.tree().contains { $0.label.hasPrefix("Memory in use since") && $0.value.contains(text) } }
        func middle(_ i: PagesLiveCheck.Item) -> CGPoint { CGPoint(x: i.frame.midX, y: i.frame.midY) }
        func x(_ share: Double) -> CGFloat { at.x0 + (house.shore - at.x0) * share }
        stage.move(away); stage.click(away)
        expect(says(MachinePageWords(state: s).headline) && !says("Nothing was read then"), "\(what): the headline")
        // Over the water.
        let t = s.trail, point = t.points[t.point(at: 0.25)!], gap = t.points.firstIndex(where: \.isAfterGap)!
        stage.move(CGPoint(x: x(0.25), y: at.floor - 60)) { reads(MachinePageWords(state: s).point(point)) }
        expect(reads(MachinePageWords(state: s).point(point)) && reads(MachinePageWords.clock(point.at, now: t.now)), "\(what): a time under the pointer, with what was in use")
        stage.move(CGPoint(x: x((t.points[gap].x + t.points[gap - 1].to) / 2), y: at.floor - 60)) { reads("Nothing was read then") }
        expect(reads("Nothing was read then"), "\(what): asleep nothing was read")
        // Over the house.
        for (part, title) in [(MachineHouse.Part.compressed, "packed together"), (.used, "of it compressed"), (.free, "take back at once")] {
            let f = house.frame((0..<house.count).first { house.part($0) == part }!)
            stage.move(CGPoint(x: f.midX, y: f.midY)) { reads(title) }
            expect(reads(title), "\(what): a window says what it is: \(title)")
        }
        stage.move(away) { !reads("take back at once") }
        expect(!reads("take back at once"), "\(what): without the pointer nothing is said")
        // The list: pointed at it is held, and the buttons are those of the rows.
        let close = stage.find("AXButton", "Close Gradle")
        if let close { stage.move(middle(close)) { holds.last == true }; stage.click(middle(close)) }
        stage.move(away)
        expect(close != nil && holds.last == true, "\(what): a row waits for its second click, so the list stays held without the pointer: \(holds)")
        if let b = stage.find("AXButton", "Confirm close Metro") { stage.click(middle(b)) }
        if let b = stage.find("AXButton", "Shut down iPhone") { stage.click(middle(b)) }
        expect(pressed == ["gradle", "metro", "simulator"], "\(what): each button is its row's: \(pressed)")
        expect(stage.find("AXButton", "watchman") == nil && stage.find("AXButton", "adb") == nil, "\(what): none for what is only shown")
        if let b = stage.find("AXButton", "Close idle processes") { stage.click(middle(b)) }
        expect(bulk == 1, "\(what): Close idle")
        if let b = stage.tree().first(where: { $0.label == "Stay awake with the lid closed" && $0.role != "AXStaticText" }) { stage.click(middle(b)) }
        expect(lid == [false], "\(what): the switch for the lid: \(lid)")
        // VoiceOver: every row by name, nothing without a role.
        expect(s.rows.allSatisfy { r in stage.tree().contains { $0.label == r.title && $0.value.contains(r.size) && $0.value.contains(r.state) } }, "\(what): VoiceOver has every row with its size and state")
        expect(!stage.tree().contains { $0.role == "AXUnknown" }, "\(what): nothing without a role: \(stage.tree().filter { $0.role == "AXUnknown" }.map(\.label))")
        expect(says("Highest \(MachinePageWords.size(t.peak!.used))"), "\(what): and the line in a sentence")
        // The keys: the water first, then the list.
        stage.move(away); stage.click(away)
        let before = MachinePageWords(state: s).point(t.points[t.points.count - 2])
        for _ in 0..<8 where !reads(before) { stage.tab(); stage.press(123, "\u{F702}", [.numericPad, .function]) }
        expect(reads(before), "\(what): the left arrow goes back along the line")
        for _ in 0..<3 { stage.press(123, "\u{F702}", [.numericPad, .function, .option]) }
        let far = t.points[t.points.count - 2 - 3 * max((t.points.count - 1) / 10, 1)]
        expect(reads(MachinePageWords(state: s).point(far)), "\(what): with Option a tenth of it")
        pressed = []
        stage.tab(); stage.down(); stage.down(); stage.hold(51, "\u{7F}")
        expect(pressed == ["gradle"], "\(what): Tab goes to the list, down to the second row, Delete presses its button once, however long it is held: \(pressed)")
        stage.up(); stage.press(51, "\u{7F}")
        expect(pressed == ["gradle", "emulator"], "\(what): up to the first: \(pressed)")
    }
}
