import DashCore
import Foundation
import NotchCore

/// `AINotch --stop-watch-check`: the watcher of agents that stand still, on made-up logs in a folder of its own.
/// `--stop-watch-bench`: what watching costs with this Mac's real chats: times and counts only, nothing is told or kept.
@MainActor
enum StopWatcherCheck {
    nonisolated static func runIfAsked(_ arguments: [String]) {
        if arguments.contains("--stop-watch-bench") { MainActor.assumeIsolated { bench() }; exit(0) }
        guard arguments.contains("--stop-watch-check") else { return }
        exit(MainActor.assumeIsolated { check() })
    }

    private static func spin(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    // MARK: Made-up logs

    private static func line(_ object: [String: Any]) -> String { String(decoding: (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), as: UTF8.self) + "\n" }
    private static func time(_ t: Double) -> String { Date(timeIntervalSince1970: t).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
    private static func told(_ text: String, _ t: Double) -> String { line(["type": "user", "timestamp": time(t), "message": ["content": text]]) }
    private static func call(_ id: String, _ tool: String, _ input: [String: Any], _ t: Double) -> String {
        line(["type": "assistant", "timestamp": time(t), "message": ["id": "m" + id, "model": "claude-opus-5-6", "content": [["type": "tool_use", "id": id, "name": tool, "input": input]]]])
    }
    private static func answer(_ id: String, _ t: Double) -> String { line(["type": "user", "timestamp": time(t), "message": ["content": [["type": "tool_result", "tool_use_id": id, "content": "ok"]]]]) }

    private static func check() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stop-watch-\(UUID().uuidString)").path, suite = "stop-watch-\(UUID().uuidString)"
        let logs = folder + "/t-chat/subagents", transcript = folder + "/t-chat.jsonl"
        try? FileManager.default.createDirectory(atPath: logs, withIntermediateDirectories: true)
        guard let defaults = UserDefaults(suiteName: suite) else { return 1 }
        defer { try? FileManager.default.removeItem(atPath: folder); defaults.removePersistentDomain(forName: suite) }
        // As in a new install, whatever this copy's settings say; for this process only.
        UserDefaults.standard.setVolatileDomain([StopAlerts.onKey: true, StopAlerts.minutesKey: 10], forName: UserDefaults.argumentDomain)

        let zero = Date().timeIntervalSince1970
        func write(_ text: String, _ path: String) { try? Data(text.utf8).write(to: URL(fileURLWithPath: path)) }
        write(told("Build the booking page", zero - 1500) + call("c1", "Read", ["file_path": "/w/plan.md"], zero - 1490) + answer("c1", zero - 1489), transcript)
        write(told("Check the phones.", zero - 1000) + call("a1", "Read", ["file_path": "/w/a.ts"], zero - 700) + answer("a1", zero - 690), logs + "/agent-one.jsonl")
        write(told("Run the tests.", zero - 1000) + call("b1", "Bash", ["command": "npm test"], zero - 800), logs + "/agent-two.jsonl")
        write(told("Build it.", zero - 1000) + call("d1", "Edit", ["file_path": "/w/b.ts"], zero - 2) + answer("d1", zero - 1), logs + "/agent-three.jsonl")
        var s = SessionState(id: "t-chat", cwd: "/work/app", now: zero - 1500)
        s.phase = .working; s.turnStartedAt = zero - 1500; s.transcriptPath = transcript
        s.agents = [("one", "Phone checker"), ("two", "Test runner"), ("three", "Screen builder")].map { var a = AgentNow(id: $0.0, type: "builder", startedAt: zero - 1000); a.description = $0.1; return a }
        var changed = ["t-chat": zero - 1489, "one": zero - 690, "two": zero - 800, "three": zero - 1]

        var watcher = StopWatcher(defaults: defaults), alerts: [[AgentStop]] = []
        func listen() { watcher.onTell = { alerts.append($0) } }
        listen()
        func tick(_ now: Double, pending: [ApprovalCenter.Pending] = []) { watcher.update([s], pending: pending, tasks: [], changed: changed, name: { _ in "New booking flow" }, now: now) }
        /// Three looks a moment apart, with time to read between them.
        func look(_ now: Double) { for i in 0..<3 { tick(now + Double(i) * 0.3); spin(5) { watcher.isIdleForCheck } } }

        look(zero)
        expect(watcher.stuck.map(\.name) == ["Phone checker"] && abs((watcher.stuck.first?.since ?? 0) - (zero - 690)) < 1, "only the one with nothing running looks stuck: \(watcher.stuck.map(\.name))")
        expect(alerts.count == 1 && alerts.first?.map(\.agent) == ["one"] && watcher.counted.count == 1, "it is told once")
        let reads = watcher.reads
        for i in 2..<200 { tick(zero + Double(i)) }
        spin(0.1)
        expect(alerts.count == 1 && watcher.reads == reads, "three quiet minutes: no second alert and no log read again")

        // Not now, and a restart.
        watcher.notNow(watcher.stuck)
        expect(watcher.counted.isEmpty && watcher.stuck.count == 1 && watcher.muted.count == 1, "Not now: still known, no longer counted")
        watcher = StopWatcher(defaults: defaults); listen()
        look(zero + 200)
        expect(watcher.stuck.count == 1 && watcher.counted.isEmpty && alerts.count == 1, "after a restart it stays quiet")

        // It moves, and stops again with a second one that did so 40 s later.
        changed["one"] = zero + 260
        tick(zero + 261)
        expect(watcher.stuck.isEmpty && watcher.muted.isEmpty, "one that moves leaves at once")
        let first = zero + 300
        write(told("Check the phones.", zero - 1000) + call("a2", "Read", ["file_path": "/w/a.ts"], first - 5) + answer("a2", first), logs + "/agent-one.jsonl")
        write(told("Build it.", zero - 1000) + call("d2", "Edit", ["file_path": "/w/b.ts"], first + 35) + answer("d2", first + 40), logs + "/agent-three.jsonl")
        changed["one"] = first; changed["three"] = first + 40
        for t in stride(from: 262.0, to: 900, by: 20) { tick(zero + t) }
        look(first + 601)
        expect(alerts.count == 1 && watcher.stuck.map(\.agent) == ["one"], "the second is about to stop too: it waits for it")
        tick(first + 625)
        look(first + 642)
        tick(first + 670)
        expect(alerts.count == 2 && alerts.last?.map(\.agent) == ["one", "three"], "both in one line: \(alerts.last?.map(\.name) ?? [])")

        // The chat asks for ten minutes: after the limit, before anything stuck, once.
        let asked = first + 700
        s.phase = .waiting; s.waitingSince = asked; s.waits = nil
        for t in stride(from: 700.0, to: 1290, by: 20) { tick(first + t) }
        expect(alerts.count == 2 && watcher.waits.isEmpty, "a question is not told of before its time")
        tick(asked + 601); tick(asked + 640)
        expect(alerts.count == 3 && alerts.last?.map(\.kind) == [.waits] && alerts.last?.first?.name == "New booking flow" && watcher.waits.count == 1, "then once: \(alerts.count)")
        watcher.show(watcher.waits.first)
        expect(watcher.asking != nil, "the notch opens on it")
        watcher.notNow(watcher.waits)
        expect(watcher.asking == nil && watcher.waits.isEmpty, "Not now ends its alert")
        s.phase = .working; s.waitingSince = nil

        // The Mac slept: the agents did too.
        let woke = asked + 8000
        changed = ["t-chat": woke - 7000, "one": woke - 7000, "two": woke - 7100, "three": woke - 7000]
        write(told("Build it.", zero - 1000) + call("d3", "Edit", ["file_path": "/w/b.ts"], woke - 7001) + answer("d3", woke - 7000), logs + "/agent-three.jsonl")
        s.agents = s.agents.filter { $0.id == "three" }
        for t in stride(from: 660.0, to: 1000, by: 20) { tick(asked + t) }
        let asleep = alerts.count
        look(woke)
        expect(alerts.count == asleep && watcher.stuck.isEmpty, "asleep for two hours is not stuck")
        for t in stride(from: 20.0, to: 600, by: 20) { tick(woke + t) }
        look(woke + 601)
        expect(alerts.count == asleep + 1 && watcher.stuck.count == 1, "ten minutes after it woke, it is")

        // Off in Setup, and a tool without logs.
        UserDefaults.standard.setVolatileDomain([StopAlerts.onKey: false], forName: UserDefaults.argumentDomain)
        tick(woke + 620)
        expect(watcher.stuck.isEmpty && watcher.waits.isEmpty, "off, it watches nothing")
        UserDefaults.standard.setVolatileDomain([StopAlerts.onKey: true, StopAlerts.minutesKey: 30], forName: UserDefaults.argumentDomain)
        look(woke + 640)
        expect(StopAlerts.minutes == 30 && watcher.stuck.isEmpty, "with 30 minutes it waits longer")
        // Automatic runs: known, so that their rows can say it, and told to nobody.
        s.transcriptPath = transcript; s.phase = .working; s.startedBy = Starter.script.rawValue
        let told = alerts.count
        for t in stride(from: 660.0, to: 4000, by: 20) { tick(woke + t) }
        look(woke + 4000)
        expect(watcher.hanging.map(\.session) == ["t-chat"] && watcher.stuck.isEmpty && watcher.counted.isEmpty && alerts.count == told, "an automatic run that hangs is marked, and no alarm: \(watcher.hanging.count), \(watcher.stuck.count)")
        s.transcriptPath = nil; s.agents = []; s.updatedAt = woke + 4000
        tick(woke + 4020)
        expect(watcher.hanging.isEmpty, "one without a log that reported a moment ago does not")
        for t in stride(from: 4040.0, to: 5840, by: 20) { tick(woke + t) }
        expect(watcher.hanging.count == 1 && watcher.stuck.isEmpty && alerts.count == told, "after the chosen time it does")
        s.startedBy = Starter.person.rawValue
        tick(woke + 5860)
        expect(watcher.hanging.isEmpty && watcher.stuck.isEmpty, "a chat of yours is no run")
        s.transcriptPath = nil
        look(woke + 8000)
        expect(watcher.stuck.isEmpty, "a chat without a log never looks stuck")
        print("stop-watch check: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }

    // MARK: What it costs

    private static func bench() {
        func cpu() -> Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9 }
        func f(_ v: Double, _ n: Int = 2) -> String { String(format: "%.\(n)f", v) }
        let now = Date().timeIntervalSince1970, suite = "stop-watch-bench-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return }
        defer { defaults.removePersistentDomain(forName: suite) }
        let files = (try? FileManager.default.contentsOfDirectory(at: NotchPaths.sessions, includingPropertiesForKeys: nil)) ?? []
        let live = files.filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder().decode(SessionState.self, from: Data(contentsOf: $0)) }
        var changed: [String: Double] = [:]
        func mtime(_ path: String) -> Double? { ((try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date)?.timeIntervalSince1970 }
        for s in live { if let path = s.transcriptPath { changed[s.id] = mtime(path); for a in s.runningAgents { changed[a.id] = mtime("\(BranchReader.folder(of: path))/agent-\(a.id).jsonl") } } }
        print("\(live.count) chats, \(live.filter { $0.phase == .working }.count) at work, \(live.map(\.runningAgents.count).reduce(0, +)) agents at work")
        let watcher = StopWatcher(defaults: defaults)
        func run(_ ticks: Int, _ changed: [String: Double]) -> Double { let from = cpu(); for i in 0..<ticks { watcher.update(live, pending: [], tasks: [], changed: changed, name: { $0.project }, now: now + Double(i) * 0.001) }; return (cpu() - from) / Double(ticks) }
        _ = run(20, changed); spin(3) { watcher.isIdleForCheck }
        print("one look a second: \(f(run(2000, changed) * 1e6, 1)) microseconds of processor (\(f(run(2000, changed) * 100, 4))% of one core), \(watcher.reads) logs read")
        // The dearest thing it does: reading a chat of which an agent went quiet, once for as long as it stays so.
        for s in live where s.kind == .claude && s.transcriptPath != nil {
            let source = BranchesModel.source(s, pending: [], tasks: []), from = cpu(), done = Flag()
            Task.detached { let r = BranchReader(); _ = await r.run(source, changed: nil, now: now); done.bytes = await r.bytesRead; done.isSet = true }
            spin(60) { done.isSet }
            print("reading one chat: \(f(Double(done.bytes) / 1_048_576, 1)) MB, \(f(cpu() - from, 3)) s of processor")
        }
    }
    private final class Flag: @unchecked Sendable { var isSet = false, bytes = 0 }
}
