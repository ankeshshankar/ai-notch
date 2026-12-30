import Foundation
import NotchCore

// `AINotch --commands-selfcheck`: what the Commands list shows of a process never carries a secret.
// The raw command text goes through `Redact.mask` (the row, its tooltip and the Stop label read that one
// string), and the plain-English line comes only from the call's cleaned description or a known-tool
// rule. Made-up values only. No UI. Exits 1 on any failure.

enum CommandsSelfCheck {
    static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--commands-selfcheck") else { return }
        var failures = 0, checks = 0
        func expect(_ condition: Bool, _ what: String) {
            checks += 1
            if !condition { failures += 1; print("FAIL \(what)") } else { print("ok   \(what)") }
        }
        let token = "ghp_" + String(repeating: "a1B2", count: 6)
        let cases: [(String, String)] = [
            ("curl -H 'Authorization: Bearer abcdefghijklmnop12345' https://api.example.com", "abcdefghijklmnop12345"),
            ("git clone https://user:hunter2pass@host.example/repo.git", "hunter2pass"),
            ("API_TOKEN=s3cr3tvalue123 node server.js", "s3cr3tvalue123"),
            ("gh auth login --with-token \(token)", token),
            ("psql 'postgres://admin:topsecretpw@db.local/app'", "topsecretpw"),
            ("npx eas build --token=\(String(repeating: "Zy9x", count: 9))", String(repeating: "Zy9x", count: 9)),
        ]
        for (command, secret) in cases {
            let shown = Redact.mask(command)
            expect(!shown.contains(secret), "masked: \(shown)")
        }
        // The plain line, from a description that holds a secret, still holds none.
        let described = CommandPlain.clean("Deploy with TOKEN=\(token) to https://u:p4ssw0rd@host.example")
        expect(described.map { !$0.contains(token) && !$0.contains("p4ssw0rd") && !$0.contains("host.example") } ?? true, "a cleaned description holds no secret: \(described ?? "nil")")
        let known = CommandPlain.known(argv: ["ssh", "-L", "27018:db:27017", "--password=hunter2", "me@host"], folder: nil) ?? ""
        expect(!known.contains("hunter2") && !known.contains("me@host"), "a known-tool line holds no argument value: \(known)")
        // A background task's command and plain line come through the same masking and cleaning.
        let tail = [
            #"{"type":"assistant","timestamp":"2026-12-13T10:00:00.000Z","message":{"content":[{"type":"tool_use","id":"u1","name":"Monitor","input":{"command":"./watch.sh --token=\#(token) API_TOKEN=s3cr3tvalue123","description":"Watch with TOKEN=\#(token) at https://u:p4ssw0rd@host.example","timeout_ms":60000}}]}}"#,
            #"{"type":"user","timestamp":"2026-12-13T10:00:01.000Z","toolUseResult":{"taskId":"m1","timeoutMs":60000,"persistent":false},"message":{"content":[{"type":"tool_result","tool_use_id":"u1","content":"x"}]}}"#,
        ].joined(separator: "\n")
        let parsed = BackgroundTasks.parse(tail: tail)
        expect(parsed.count == 1 && parsed[0].kind == .monitor, "a monitor is read from the transcript")
        let shownCommand = parsed.first?.command.map(CommandScanner.maskedCommand) ?? ""
        expect(!shownCommand.contains(token) && !shownCommand.contains("s3cr3tvalue123") && !shownCommand.isEmpty, "a task's command is masked: \(shownCommand)")
        let shownPlain = parsed.first?.plain ?? ""
        expect(!shownPlain.contains(token) && !shownPlain.contains("p4ssw0rd") && !shownPlain.contains("host.example"), "a task's plain line holds no secret: \(shownPlain)")
        print(failures == 0 ? "commands self-check: all \(checks) passed" : "commands self-check: \(failures) of \(checks) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}

/// `AINotch --commands-tasks [session-id-prefix]`: one scan of the live sessions' background tasks, as the
/// Commands panel would list them (kind, state, plain line, masked command, process, ports), printed. No UI.
enum CommandsTasksDump {
    /// `--commands-bench <chat.jsonl> | --recent [hours]`: reads real logs the way the scan does and prints sizes, times,
    /// memory and counts, never a name or a line of them.
    private static func bench(_ rest: [String]) {
        @Sendable func footprint() -> Double {
            var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
            return Double(info.phys_footprint) / 1_048_576
        }
        let now = Date().timeIntervalSince1970
        var files = Array(rest.prefix(1).filter { !$0.hasPrefix("--") })
        if files.isEmpty {
            let hours = rest.dropFirst().first.flatMap(Double.init) ?? 6, root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
            let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey])?.compactMap { $0 as? URL } ?? []
            files = all.filter { $0.pathExtension == "jsonl" && now - ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0) < hours * 3600 }.map(\.path)
        }
        let start = footprint(), peak = Peak(start) { footprint() }
        var megabytes = 0.0, known = 0, open = 0, lost = 0, slowest = 0.0, logs: [BackgroundTaskLog] = []
        let clock = ContinuousClock(), cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
        let took = clock.measure {
            for file in files {
                let log = BackgroundTaskLog(path: file)
                let one = clock.measure { log.refresh() }
                slowest = max(slowest, Double(one.components.seconds) + Double(one.components.attoseconds) / 1e18)
                logs.append(log); megabytes += Double(log.bytesRead) / 1_048_576; known += log.tasks.count
            }
        }
        let used = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpu) / 1e9
        let top = peak.stop(), after = footprint()
        let again = clock.measure { for log in logs { log.refresh() } }
        for (file, log) in zip(files, logs) {
            guard let h = FileHandle(forReadingAtPath: file) else { continue }
            let size = (try? h.seekToEnd()) ?? 0
            try? h.seek(toOffset: size > 524_288 ? size - 524_288 : 0)
            let seen = Set(BackgroundTasks.parse(tail: String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)).map(\.id))
            lost += log.tasks.filter { !seen.contains($0.id) }.count
            open += BackgroundTasks.resolved(log.tasks, now: now).filter(\.isRunning).count
        }
        func f(_ v: Double, _ n: Int = 1) -> String { String(format: "%.\(n)f", v) }
        let kinds = Dictionary(grouping: logs.flatMap { BackgroundTasks.resolved($0.tasks, now: now).filter(\.isRunning) }, by: \.kind).map { "\($0.value.count) \($0.key.rawValue)" }.sorted()
        print("\(files.count) logs, \(f(megabytes)) MB: first read \(took) (\(f(used, 2)) s of processor), slowest log \(f(slowest, 3)) s")
        print("memory: \(f(start)) MB before, \(f(top)) MB at the most, \(f(after)) MB after; read again with little new: \(again)")
        print("\(known) background tasks known; \(lost) of them start before the last 512 KB; \(open) without an end \(kinds)")
    }

    private final class Peak: @unchecked Sendable {
        private let lock = NSLock(); private var top: Double; private var on = true
        init(_ start: Double, _ read: @escaping @Sendable () -> Double) {
            top = start
            Thread.detachNewThread { [self] in while lock.withLock({ on }) { let v = read(); lock.withLock { top = max(top, v) }; usleep(3000) } }
        }
        func stop() -> Double { lock.withLock { on = false; return top } }
    }

    static func runIfAsked(_ arguments: [String]) {
        if let at = arguments.firstIndex(of: "--commands-bench") { bench(Array(arguments[(at + 1)...])); exit(0) }
        guard let at = arguments.firstIndex(of: "--commands-tasks") else { return }
        let prefix = at + 1 < arguments.count && !arguments[at + 1].hasPrefix("--") ? arguments[at + 1] : ""
        let files = (try? FileManager.default.contentsOfDirectory(at: NotchPaths.sessions, includingPropertiesForKeys: nil)) ?? []
        var agents: [CommandScanner.Agent] = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(SessionState.self, from: data),
                  s.id.hasPrefix(prefix), let pid = s.pid, ProcessList.entry(pid) != nil else { continue }
            agents.append(.init(pid: pid, sessionId: s.id, title: s.project, notes: s.commandNotes ?? [], transcriptPath: s.transcriptPath))
        }
        let now = Date().timeIntervalSince1970
        let scan = CommandScanner().scan(agents: agents)
        print("\(agents.count) sessions, \(scan.tasks.count) tasks")
        for t in scan.tasks {
            let state = t.end.map { "\($0.rawValue) \(Int(now - (t.endedAt ?? now))) s ago" } ?? "running \(Int(now - t.start)) s"
            print("\(t.sessionId.prefix(8)) \(t.kind.rawValue) [\(state)] plain=\(t.plain ?? "-") command=\(t.command ?? "-") pid=\(t.pid.map(String.init) ?? "-") ports=\(t.ports)")
        }
        exit(0)
    }
}
