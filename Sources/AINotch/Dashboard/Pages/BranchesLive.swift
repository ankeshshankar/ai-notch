import Combine
import DashCore
import NotchCore
import SwiftUI

/// `AINotch --branches-live <chat id>[,<chat id>...] [--seconds 60] [--size WxH] [--light] [--frames <folder>] [--screen] [--time]`: the Branches view on one
/// of this Mac's chats while it works, or on several together, read only, and what it costs this process. `--frames` keeps a picture each time the
/// view changed (that costs time of its own); `--screen` shows the window in front without taking the keyboard; `--time` tells
/// how long each new step took from its line in the log to the first screen frame that has it.
@MainActor
enum BranchesLive {
    nonisolated static func runIfAsked(_ arguments: [String]) {
        guard let i = arguments.firstIndex(of: "--branches-live"), i + 1 < arguments.count else { return }
        // No prompt of a chat may come here instead of to the app.
        setenv("CLAUDE_NOTCH_SOCKET", NSTemporaryDirectory() + "branches-live-\(getpid()).sock", 1)
        exit(MainActor.assumeIsolated { run(arguments[i + 1], arguments) })
    }

    private static func used() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    private static func run(_ list: String, _ a: [String]) -> Int32 {
        let ids = list.split(separator: ",").map(String.init), id = ids.first ?? ""
        // For this process only: nothing of it is kept.
        UserDefaults.standard.setVolatileDomain([BranchesLanes.key: ids.count > 1 ? "all" : "one"], forName: UserDefaults.argumentDomain)
        let seconds = DashRender.option("--seconds", a).flatMap(Double.init) ?? 60, frames = DashRender.option("--frames", a)
        let parts = (DashRender.option("--size", a) ?? "1320x860").split(separator: "x").compactMap { Double($0) }, isShown = a.contains("--screen")
        guard parts.count == 2 else { return 2 }
        let size = CGSize(width: parts[0], height: parts[1])
        NSApplication.shared.setActivationPolicy(.accessory)

        // The store is not started: its states are read here, when their files change.
        let store = SessionStore(), page = AgentsPageModel(store), lanes = BranchesLanes(store)
        var seen: [String: Date] = [:], states: [String: SessionState] = [:]
        func load() {
            let files = (try? FileManager.default.contentsOfDirectory(at: NotchPaths.sessions, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            var isNew = false
            for file in files where file.pathExtension == "json" {
                guard let at = try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, at != seen[file.path], Date().timeIntervalSince(at) < 6 * 3600 else { continue }
                seen[file.path] = at
                if let data = try? Data(contentsOf: file), let state = try? JSONDecoder.notch.decode(SessionState.self, from: data) { if ids.count < 2 || ids.contains(state.id) { states[state.id] = state; isNew = true } }
            }
            if isNew { store.injectForCheck(states.values.sorted { $0.startedAt < $1.startedAt }) }
        }
        load()
        guard ids.allSatisfy({ states[$0] != nil }) else { print("no such chat, or its state is not known"); return 2 }
        page.setVisible(true); page.picked = id; lanes.setOn(true, picked: id)
        guard lanes.isMany == (ids.count > 1) else { print("these chats are not at work"); return 2 }
        let models = lanes.isMany ? Array(lanes.models.values) : [lanes.one]

        // Two points of it stand at the screen's side: a window that is nowhere is not drawn, and would cost nothing.
        let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1400, height: 900)
        let origin = isShown ? CGPoint(x: screen.midX - size.width / 2, y: 60) : CGPoint(x: screen.maxX - 2, y: screen.minY)
        let window = NSPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: a.contains("--light") ? .aqua : .darkAqua)
        let host = NSHostingView(rootView: AnyView(BranchesPicture(page: page, lanes: lanes).frame(width: size.width, height: size.height).background(DK.window)))
        window.contentView = host
        NSApp.finishLaunching(); window.level = .floating; window.ignoresMouseEvents = !isShown; window.orderFrontRegardless()
        // The app's own events too: they tell the window that it can be seen.
        func spin(_ s: Double) { let end = Date().addingTimeInterval(s); while let e = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(e) } }
        spin(3)

        // A step's own time is that of its log line. The frame after the one in which it was drawn surely has it.
        let frame = Frames(); var known = Set<String>(), taken: [Double] = [], waiting: [Double] = [], drawn: [Double] = []
        func seenSteps(_ run: BranchRun?) -> [String: Double] { Dictionary((run?.agents.values ?? [:].values).flatMap { a in a.steps.map { (a.id + $0.id, $0.at) } }) { a, _ in a } }
        for m in models { known.formUnion(seenSteps(m.run).keys) }
        let seenRuns = Publishers.MergeMany(models.map { $0.$run.dropFirst() }).sink { run in
            let new = seenSteps(run).filter { !known.contains($0.key) }
            known.formUnion(new.keys)
            // Published before it is set; the page draws at the end of this turn of the loop.
            DispatchQueue.main.async { MainActor.assumeIsolated { waiting += new.values } }
        }
        frame.told = { shown in taken += drawn.map { shown - $0 }; drawn = waiting; waiting = [] }
        if a.contains("--time") { frame.start(host) }
        defer { seenRuns.cancel(); frame.stop() }

        var count = 0, last = Data(), next = Date()
        func shoot() {
            guard let frames, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
            rep.size = size
            host.cacheDisplay(in: host.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) { last = data }
            try? last.write(to: URL(fileURLWithPath: frames + String(format: "/f%05d.png", count)))
            count += 1
        }
        if let frames { try? FileManager.default.createDirectory(atPath: frames, withIntermediateDirectories: true) }
        func steps() -> Int { models.reduce(0) { $0 + ($1.run?.agents.values.reduce(0) { $0 + $1.steps.count } ?? 0) } }
        func reads() -> Int { models.reduce(0) { $0 + $1.reads } }
        let began = Date(), cpu = used(), read = reads(), before = steps()
        var tick = 0
        while Date().timeIntervalSince(began) < seconds {
            spin(frames == nil ? 0.25 : 0.08)
            tick += 1
            if tick % 2 == 0 { load() }
            if frames != nil, Date() >= next { next = Date().addingTimeInterval(1.0 / 12); shoot() }
        }
        let time = Date().timeIntervalSince(began)
        if !window.occlusionState.contains(.visible) { print("the window was covered: the number is too low") }
        print(String(format: "%.1f%% of a core over %.0f s, %d reads, %d new steps, %d agents, %d frames", (used() - cpu) / time * 100, time, reads() - read, steps() - before, models.reduce(0) { $0 + ($1.run?.agents.count ?? 1) - 1 }, count))
        if !taken.isEmpty {
            let ms = taken.map { $0 * 1000 }.sorted()
            print(String(format: "from the log line to the screen: %.0f ms in the middle, %.0f ms at least, %.0f ms at most, %d steps", ms[ms.count / 2], ms[0], ms[ms.count - 1], ms.count))
        }
        lanes.setOn(false, picked: nil)
        let still = used(), from = Date()
        while Date().timeIntervalSince(from) < 10 { spin(0.25); load() }
        print(String(format: "hidden: %.1f%%", (used() - still) / Date().timeIntervalSince(from) * 100))
        window.orderOut(nil)
        return 0
    }

    /// The screen's frames: when the next one shows.
    @MainActor private final class Frames: NSObject {
        var told: (Double) -> Void = { _ in }
        private var link: CADisplayLink?
        func start(_ view: NSView) { link = view.displayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common) }
        func stop() { link?.invalidate(); link = nil }
        @objc private func tick(_ link: CADisplayLink) { told(Date().timeIntervalSince1970 + link.targetTimestamp - CACurrentMediaTime()) }
    }
}
