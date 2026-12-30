import AppKit
import SwiftUI

// `AINotch --street-bench [--shots <folder>] [--case crowded] [--light]`: Today with made-up agents in a window of its own on the
// real screen for about 25 seconds. It opens a house, changes the time, goes to another page and back, turns round half way and
// answers, and prints how long each frame took. With `--shots` it takes pictures of its own window half way instead.
// `--loop open|hour|search|pages`: one movement again and again for 20 seconds, for `sample`.
// `--rest 6`: only what it costs while nothing happens, so many times, with the threads that worked, covered and behind another page.
@MainActor enum StreetBench {
    private final class Way: ObservableObject { @Published var toward = DashPane.today; @Published var query = "" }
    private struct Root: View {
        @ObservedObject var model: TodayModel
        @ObservedObject var way: Way
        var body: some View {
            DashShell {
                TodayStreet(model: model, actions: TodayActions(), query: way.query, toward: way.toward)
            } bar: {
                DashBar(pane: way.toward, counts: .sample, week: .sample, isBig: $0, prompt: "", query: .constant(way.query), pick: { _ in }) { EmptyView() }
            } page: { EmptyView() }
        }
    }
    private struct Take { var gaps: [Double] = [], work: [Double] = [], gpu: [Double] = [], whole: [Double] = [], worked: [Work] = [], shown: [Double] = [], streets = 0 }

    static func run(_ arguments: [String]) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let shots = arguments.firstIndex(of: "--shots").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        let kind = DashRender.option("--case", arguments).flatMap(TodayFixture.Case.init(rawValue:)) ?? .today
        let sample = TodayFixture.today(kind, span: .hour), model = TodayModel(sample.snapshot, now: sample.now, span: .hour, open: nil), way = Way()
        let size = DashRender.option("--size", arguments).map { $0.split(separator: "x").compactMap { Double($0) } } ?? [1440, 900]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: size[0], height: size[1]), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: arguments.contains("--light") ? .aqua : .darkAqua)
        let view = NSHostingView(rootView: Root(model: model, way: way))
        view.safeAreaRegions = []
        window.contentView = view
        window.center()
        window.orderFrontRegardless()
        func wait(_ s: Double) { let end = Date().addingTimeInterval(s); while Date() < end { RunLoop.main.run(mode: .default, before: min(end, Date().addingTimeInterval(0.05))); while let e = app.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) { app.sendEvent(e) } } }
        func find(_ v: NSView) -> StreetHost? { v as? StreetHost ?? v.subviews.lazy.compactMap(find).first }
        wait(0.3)
        guard let host = find(window.contentView!) else { print("street-bench: no street"); return 2 }
        var t = Take(), last = 0.0, kept: [(String, Take)] = [], shot = 0
        host.onFrame = { work, isNew in
            let now = CACurrentMediaTime()
            if last > 0, host.isQuick { t.gaps.append(now - last) }
            last = now; t.work.append(work); if isNew { t.streets += 1 }
        }
        // All the main thread does between two waits: the frame, SwiftUI and what AppKit draws after it.
        // A slow core does not rest between two frames: one turn then holds the work of more than one, so they are counted.
        var woke = 0.0, wokeWork = Work.now(), wokeFrames = 0
        let watch = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 1 << 30) { _, a in
            MainActor.assumeIsolated {
                let now = CACurrentMediaTime()
                let work = Work.now()
                if a == .afterWaiting { woke = now; wokeWork = work; wokeFrames = t.work.count } else if woke > 0 {
                    var did = work - wokeWork
                    did.frames = max(1, t.work.count - wokeFrames)
                    t.whole.append(now - woke); t.worked.append(did); woke = 0
                }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes)
        func clear() { t = Take(); last = 0; _ = host.gauge.gpu.take(); _ = host.gauge.shown.take() }
        func keep(_ name: String) {
            t.gpu = host.gauge.gpu.take(); t.shown = host.gauge.shown.take().filter { $0 > 0 }.sorted()
            if let i = kept.firstIndex(where: { $0.0 == name }) { kept[i].1.gaps += t.gaps; kept[i].1.work += t.work; kept[i].1.whole += t.whole; kept[i].1.worked += t.worked; kept[i].1.gpu += t.gpu; kept[i].1.shown += t.shown; kept[i].1.streets += t.streets } else { kept.append((name, t)) }
            clear()
        }
        /// One movement: begun, run to its end, and noted. Pictures are taken at some moments of it.
        func go(_ name: String, _ seconds: Double = 0.75, at moments: [Double] = [0.12, 0.3], _ begin: () -> Void) {
            clear()
            begin()
            guard let shots else { wait(seconds); keep(name); wait(0.35); return }
            var spent = 0.0
            for m in moments {
                wait(m - spent); spent = m
                shot += 1
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l\(window.windowNumber)", "\(shots)/\(String(format: "%02d", shot))-\(name.replacingOccurrences(of: " ", with: "-"))-\(Int(m * 1000)).png"]
                try? p.run(); p.waitUntilExit()
            }
            wait(seconds + 0.4)
        }
        wait(2)
        print("street-bench: \(window.screen.map { "\($0.maximumFramesPerSecond) Hz" } ?? "no screen"), \(Int(size[0]))x\(Int(size[1])) pt at \(window.backingScaleFactor)x, \(sample.snapshot.lanes.count) agents, seen \(window.occlusionState.contains(.visible))")
        /// What it costs while nothing happens. The threads are named when it was more than a little.
        func rest(_ name: String) {
            clear()
            let before = Threads.now(), work = Work.now()
            var seconds: [Double] = []
            for _ in 0..<4 { let c = StudioBench.cpuSeconds(); wait(1); seconds.append((StudioBench.cpuSeconds() - c) * 100) }
            let all = seconds.reduce(0, +) / 4
            let did = Work.now() - work
            print(String(format: "%@: %d frames in 4 s, %.0f million instructions at %.2f GHz, processor %.2f%% of one core (each second %@), main thread %d turns, longest %.1f ms", name, t.work.count, did.instructions / 1e6, did.speed, all,
                         seconds.map { String(format: "%.1f", $0) }.joined(separator: " "), t.whole.count, (t.whole.max() ?? 0) * 1000))
            guard all > 3 else { return }
            for (id, now) in Threads.now().map({ ($0.key, (name: $0.value.name, used: $0.value.used - (before[$0.key]?.used ?? 0))) }).sorted(by: { $0.1.used > $1.1.used }).prefix(5) {
                print(String(format: "    thread %llu %@: %.1f%%", id, now.name.isEmpty ? "without a name" : now.name, now.used * 25))
            }
        }
        if let what = DashRender.option("--loop", arguments) {
            let ids = sample.snapshot.lanes.map(\.id), end = Date().addingTimeInterval(20)
            func hour(_ s: TodaySpan) { model.span = s; model.show(TodayFixture.today(kind, span: s).snapshot, now: sample.now) }
            while Date() < end {
                switch what {
                case "hour": hour(.day); wait(0.6); hour(.hour); wait(0.6)
                case "pages": way.toward = .pullRequests; wait(0.7); way.toward = .today; wait(0.7)
                case "search": way.query = "tests"; wait(0.6); way.query = ""; wait(0.6)
                default: host.select(ids[0]); wait(0.5); host.select(ids[3]); wait(0.5); host.select(nil); wait(0.5)
                }
            }
            return 0
        }
        if let at = arguments.firstIndex(of: "--rest") {
            let times = at + 1 < arguments.count ? Int(arguments[at + 1]) ?? 5 : 5
            for n in 1...max(1, times) { rest("at rest \(n)") }
            host.select(sample.snapshot.lanes.first?.id); wait(2); rest("at rest, a house open"); host.select(nil)
            way.toward = .pullRequests; wait(2); rest("behind another page"); way.toward = .today; wait(1.5)
            let cover = NSWindow(contentRect: window.frame.insetBy(dx: -30, dy: -30), styleMask: [.borderless], backing: .buffered, defer: false)
            cover.isReleasedWhenClosed = false; cover.backgroundColor = .black; cover.isOpaque = true; cover.ignoresMouseEvents = true
            cover.orderFrontRegardless(); wait(1)
            rest("covered (\(window.occlusionState.contains(.visible) ? "but still visible" : "not visible"))")
            cover.orderOut(nil); wait(1); rest("uncovered again")
            window.orderOut(nil); wait(0.5); rest("window closed")
            return 0
        }
        let ids = sample.snapshot.lanes.map(\.id), rounds = shots == nil ? 3 : 1
        func span(_ s: TodaySpan) { model.span = s; model.show(TodayFixture.today(kind, span: s).snapshot, now: sample.now) }
        for _ in 0..<rounds {
            go("open a house") { host.select(ids.first) }
            go("the next house") { host.select(ids.dropFirst(3).first) }
            go("close it") { host.select(nil) }
            go("open and turn back") { host.select(ids.first); wait(0.15); host.select(nil) }
            go("four hours") { span(.four) }
            go("all day") { span(.day) }
            go("one hour") { span(.hour) }
            go("to Pull requests") { way.toward = .pullRequests }
            go("back to Today") { way.toward = .today }
            go("leave and turn back") { way.toward = .agents; wait(0.2); way.toward = .today }
            go("the pointer moves", 0.6, at: []) { for i in 0..<40 { host.aim(CGPoint(x: 120 + Double(i) * 26, y: 560 - Double(i) * 6)); wait(0.012) }; host.aim(nil) }
            go("open the search field") { NotificationCenter.default.post(name: .boardFocusSearch, object: nil) }
            go("search") { way.query = "tests" }
            go("search ends") { way.query = "" }
        }
        go("answer", 1.4, at: [0.15, 0.4, 0.8]) {
            var next = sample.snapshot
            host.bench(answer: next.needs[0].id)
            next.needs.removeFirst()
            model.show(next, now: sample.now)
        }
        guard shots == nil else { print("street-bench: \(shot) pictures"); return 0 }
        wait(1.5); clear()
        let cpu = StudioBench.cpuSeconds()
        wait(4)
        print(String(format: "at rest: %d frames in 4 s, processor %.2f%% of one core", t.work.count, (StudioBench.cpuSeconds() - cpu) * 25))
        window.orderOut(nil); wait(0.2); clear(); wait(1)
        print("window closed: \(t.work.count) frames in 1 s")
        let period = 1 / Double(window.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 120)
        func three(_ l: [Double]) -> String { l.isEmpty ? "-" : [0.5, 0.95, 1].map { q in String(format: "%.1f", l.sorted()[min(l.count - 1, Int(Double(l.count) * q))] * 1000) }.joined(separator: " / ") }
        print("ms as median / 95th / worst; missed counts frames of \(String(format: "%.1f", period * 1000)) ms")
        for (name, k) in kept {
            let missed = k.gaps.reduce(0) { $0 + ($1 < 0.2 ? max(0, Int(($1 / period).rounded()) - 1) : 0) }
            print("\(name): \(k.work.count) frames, street drawn \(k.streets), main \(three(k.work)), all of main worst \(String(format: "%.1f", (k.whole.max() ?? 0) * 1000)) over \(k.whole.count { $0 > 0.0083 }) (\(k.worked.max { $0.instructions < $1.instructions }.map { String(format: "most work %.1f million instructions in %d frames, %.1f ms at %.2f GHz", $0.instructions / 1e6, $0.frames, $0.seconds * 1000, $0.speed) } ?? "-"), most for one frame \(String(format: "%.1f", (k.worked.map { $0.instructions / Double($0.frames) }.max() ?? 0) / 1e6))), graphics \(three(k.gpu)), between \(three(k.gaps.filter { $0 < 0.2 })), missed \(missed), over 8.3 ms \(k.work.count { $0 > 0.0083 })")
        }
        return 0
    }
}

/// What the app has worked so far. The number of instructions is the same on a quiet Mac and on a busy one; the time is not,
/// for a busy Mac gives us a slower core.
private struct Work {
    var seconds = 0.0, instructions = 0.0, cycles = 0.0, frames = 1
    var speed: Double { seconds > 0 ? cycles / seconds / 1e9 : 0 }
    static func - (a: Work, b: Work) -> Work { Work(seconds: a.seconds - b.seconds, instructions: a.instructions - b.instructions, cycles: a.cycles - b.cycles) }
    private static let tick: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()
    static func now() -> Work {
        var r = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        return Work(seconds: Double(r.ri_user_time + r.ri_system_time) * tick, instructions: Double(r.ri_instructions), cycles: Double(r.ri_cycles))
    }
}

/// The app's threads and how long each has worked, for `--rest`.
private enum Threads {
    static func now() -> [UInt64: (name: String, used: Double)] {
        var list: thread_act_array_t?, count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return [:] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(count) * MemoryLayout<thread_t>.stride)) }
        var all: [UInt64: (name: String, used: Double)] = [:]
        for i in 0..<Int(count) {
            defer { mach_port_deallocate(mach_task_self_, list[i]) }
            var id = thread_identifier_info(), n = mach_msg_type_number_t(MemoryLayout<thread_identifier_info>.size / 4)
            let a = withUnsafeMutablePointer(to: &id) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { thread_info(list[i], thread_flavor_t(THREAD_IDENTIFIER_INFO), $0, &n) } }
            var more = thread_extended_info(), m = mach_msg_type_number_t(MemoryLayout<thread_extended_info>.size / 4)
            let b = withUnsafeMutablePointer(to: &more) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(m)) { thread_info(list[i], thread_flavor_t(THREAD_EXTENDED_INFO), $0, &m) } }
            guard a == KERN_SUCCESS, b == KERN_SUCCESS else { continue }
            let name = withUnsafeBytes(of: more.pth_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            all[id.thread_id] = (name, Double(more.pth_user_time + more.pth_system_time) / 1e9)
        }
        return all
    }
}
