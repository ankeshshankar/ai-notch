import AppKit

/// What the main thread did in every turn of its loop, for the page benches. Times of one turn, in milliseconds:
///
/// - `wall`: from waking to sleeping again;
/// - `cpu`: how long this thread was really worked on (`CLOCK_THREAD_CPUTIME_ID`);
/// - `crowd`: how long it was ready and had no core: the busy Mac, not us (the app's runnable time less its processor time);
/// - `waited`: how long it stood waiting for the graphics chip to finish a picture we asked for;
/// - `held`: what is left. It stood waiting for somebody else, nearly always the window server, which has to be done with
///   a layer before we may draw into it again (`CABackingStoreSynchronize` in a `sample`). That comes from words that are
///   drawn anew in frame after frame, so it is ours to avoid.
///
/// Our own work is all but `crowd`.
///
///     let turns = DashTurns()
///     … change something, wait …
///     turns.line("twelve opened")
@MainActor
final class DashTurns {
    struct Turn { var wall = 0.0, cpu = 0.0, waited = 0.0, crowd = 0.0; var own: Double { max(cpu, wall - crowd) }; var held: Double { max(0, wall - cpu - waited - crowd) } }
    private(set) var all: [Turn] = []
    /// Seconds the main thread stood waiting for pictures, since the start. The renderers add to it.
    static var waited = 0.0

    private var began: (wall: Double, cpu: UInt64, waited: Double, crowd: Double)?

    init() {
        let watch = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.afterWaiting, .beforeWaiting]).rawValue, true, 9_999_999) { [weak self] _, what in
            MainActor.assumeIsolated { self?.turn(what) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes)
        DashDrawn.start()
    }
    private func turn(_ what: CFRunLoopActivity) {
        let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID), wall = CACurrentMediaTime()
        if what == .afterWaiting { began = (wall, cpu, Self.waited, Self.crowded()) } else if let b = began {
            let whole = (wall - b.wall) * 1000, own = Double(cpu - b.cpu) / 1e6
            all.append(Turn(wall: whole, cpu: own, waited: (Self.waited - b.waited) * 1000, crowd: min(max(Self.crowded() - b.crowd, 0), max(whole - own, 0))))
            began = nil
            if let s = Self.step { seen.append(s.at + max(1, ((wall - s.at) / s.frame).rounded(.up)) * s.frame); Self.step = nil }
        }
    }

    /// When each step of `DashPulse` was to be seen: the first frame after the turn that painted it.
    private var seen: [Double] = []
    private static var step: (at: Double, frame: Double)?
    static func stepped(at: Double, frame: Double) { step = (at, frame) }
    /// Whether the steps came evenly. Late is over one step and half a frame of a 120 Hz screen.
    private func steps() {
        defer { seen = [] }
        guard seen.count > 9 else { return }
        let apart = zip(seen.dropFirst(), seen).map { ($0 - $1) * 1000 }.sorted(), late = 1000 / 60 + 1000 / 240.0
        func at(_ part: Double) -> Double { apart[min(apart.count - 1, Int(Double(apart.count) * part))] }
        print(String(format: "    steps: %d in %.1f s. Between two shown: half under %.1f ms, 95%% under %.1f, longest %.1f; late (over %.1f ms) %d",
                     seen.count, seen.last! - seen[0], at(0.5), at(0.95), apart.last!, late, apart.filter { $0 > late }.count))
    }

    /// Milliseconds the app's threads were ready and had no core, since its start.
    private static func crowded() -> Double {
        var r = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        return (Double(r.ri_runnable_time) - Double(r.ri_user_time + r.ri_system_time)) * tick
    }
    private static let tick: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e6 }()

    /// The turns since the last call.
    func take() -> [Turn] { defer { all = [] }; return all }
    /// Forgets what came before.
    func clear() { all = []; seen = []; DashDrawn.clear() }

    /// One frame of a 120 Hz screen: no turn of ours may be longer.
    nonisolated static let limit = 8.3
    /// Prints the turns since the last call, and says whose a long one was.
    func line(_ name: String) { Self.line(name, take()); steps(); DashDrawn.line() }
    static func line(_ name: String, _ turns: [Turn]) {
        guard !turns.isEmpty else { return print("\(name): no turn") }
        func at(_ part: Double, _ of: (Turn) -> Double) -> Double { let s = turns.map(of).sorted(); return s[min(s.count - 1, Int(Double(s.count) * part))] }
        let ours = turns.filter { $0.own > limit }.count, long = turns.filter { $0.wall > limit }.count, most = turns.max { $0.own < $1.own }!
        print(String(format: "%@: %d turns. Our own work: half under %.2f ms, 95%% under %.2f, longest %.2f, over 8.3 ms %d. On the clock: longest %.1f, over 8.3 ms %d, of them %d only from a busy Mac",
                     name, turns.count, at(0.5, \.own), at(0.95, \.own), most.own, ours, at(1, \.wall), long, long - ours))
        // Which turns they were: a long one is fine as the first, before anything has moved.
        let places = turns.indices.filter { turns[$0].own > limit }.prefix(8).map { "\($0 + 1)" }.joined(separator: ", ")
        print("    the longest: \(say(most))" + (places.isEmpty ? "" : "; over 8.3 ms: turn \(places) of \(turns.count)"))
    }
    static func say(_ t: Turn) -> String { String(format: "%.1f ms processor, %.1f graphics chip, %.1f window server, %.1f no core free", t.cpu, t.waited, t.held, t.crowd) }
    /// What the whole app used of the processor, in seconds.
    static func used() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
}

/// Which layers are drawn anew, and where they lie: `--drawn` on a bench. A layer that shows up again and again while
/// something moves is the one the window server makes us wait for. Its place is from the top left of the window.
@MainActor
enum DashDrawn {
    private static var counts: [String: Int] = [:]
    static let isAsked = CommandLine.arguments.contains("--drawn")

    static func start() {
        guard isAsked else { return }
        for name in ["CALayer", "RBLayer"] {
            guard let c = NSClassFromString(name), let m = class_getInstanceMethod(c, #selector(CALayer.display)) else { continue }
            typealias Display = @convention(c) (CALayer, Selector) -> Void
            let was = unsafeBitCast(method_getImplementation(m), to: Display.self)
            let new: @convention(block) (CALayer) -> Void = { layer in MainActor.assumeIsolated { note(layer) }; was(layer, #selector(CALayer.display)) }
            method_setImplementation(m, imp_implementationWithBlock(new))
        }
    }
    private static func note(_ layer: CALayer) {
        var top = layer; while let up = top.superlayer { top = up }
        let r = layer.convert(layer.bounds, to: top), y = top.isGeometryFlipped || layer.contentsAreFlipped() ? r.minY : top.bounds.height - r.maxY
        counts[String(format: "%@ at %.0f, %.0f, %.0f by %.0f", String(describing: type(of: layer)), (r.minX / 20).rounded() * 20, (y / 20).rounded() * 20, r.width, r.height), default: 0] += 1
    }
    static func clear() { counts = [:] }
    /// Prints the ones drawn most since the last call.
    static func line(_ most: Int = 14) {
        guard isAsked else { return }
        for (what, n) in counts.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }).prefix(most) { print("    drawn \(n) times: \(what)") }
        counts = [:]
    }
}
