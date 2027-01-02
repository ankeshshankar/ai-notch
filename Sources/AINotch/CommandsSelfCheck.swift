import Foundation
import NotchCore
import os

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
        // Quick while the dashboard's page is looked at, slow when it is not; telling it twice changes nothing.
        MainActor.assumeIsolated {
            let commands = CommandsStore(), machine = MachineStore()
            for on in [false, true, true, false, false, true, false] {
                commands.look(on); machine.look(on)
                expect(commands.pace == (on ? 3 : 10) && machine.pace == (on ? 2 : 10), "scans are \(on ? "quick while the dashboard looks" : "slow while nobody does"): every \(commands.pace) and \(machine.pace) s")
            }
        }
        MainActor.assumeIsolated { writers(expect); listed(expect); crowd(expect); counting(expect); moved(expect); twins(expect); reading(expect); woken(expect); stopping(expect); queued(expect) }
        print(failures == 0 ? "commands self-check: all \(checks) passed" : "commands self-check: \(failures) of \(checks) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    private typealias Say = (Bool, String) -> Void
    /// A folder of the check's own, gone when `run` is over.
    private static func inFolder(_ run: (URL) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ai-notch-commands-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        run(folder)
    }
    /// Something harmless that runs until it is killed; `output`: the file it holds open for writing, and with `isRead` for
    /// reading as well; `input`: what it waits for.
    private static func start(_ path: String, _ arguments: [String], output: URL? = nil, isRead: Bool = false, input: Pipe? = nil, environment: [String: String] = [:]) -> Process? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = arguments
        p.standardInput = input ?? FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        if !environment.isEmpty { p.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 } }
        if let output {
            try? FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.fileExists(atPath: output.path) || FileManager.default.createFile(atPath: output.path, contents: nil),
                  let file = try? isRead ? FileHandle(forUpdating: output) : FileHandle(forWritingTo: output) else { return nil }
            p.standardOutput = file
        }
        return (try? p.run()) == nil ? nil : p
    }
    private static func stamp(_ at: Double) -> String {
        let time = ISO8601DateFormatter(); time.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return time.string(from: Date(timeIntervalSince1970: at))
    }
    private static func line(_ record: [String: Any]) -> String { String(decoding: (try? JSONSerialization.data(withJSONObject: record)) ?? Data(), as: UTF8.self) }
    /// A Bash call as a transcript keeps it, and its answer: a chat's own log has the ids in a field, a helper's only in the text.
    private static func call(_ id: String, _ command: String, _ plain: String, at: Double, background: Bool = false) -> String {
        line(["type": "assistant", "timestamp": stamp(at), "message": ["content": [["type": "tool_use", "id": "u" + id, "name": "Bash", "input": ["command": command, "description": plain].merging(background ? ["run_in_background": true] : [:] as [String: Any]) { a, _ in a }]]]])
    }
    private static func answer(_ id: String, _ text: String, at: Double, isHelper: Bool = false) -> String {
        line(["type": "user", "timestamp": stamp(at), "message": ["content": [["type": "tool_result", "tool_use_id": "u" + id, "content": text]]]].merging(isHelper ? [:] : ["toolUseResult": ["backgroundTaskId": id]]) { a, _ in a })
    }
    private static func end(_ id: String, at: Double) -> String {
        line(["type": "user", "timestamp": stamp(at), "origin": ["kind": "task-notification"], "message": ["content": "<task-notification>\n<task-id>\(id)</task-id>\n<status>completed</status>\n</task-notification>"]])
    }
    @discardableResult private static func write(_ lines: [String], _ url: URL) -> String {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(lines.map { $0 + "\n" }.joined().utf8).write(to: url)
        return url.path
    }
    private static func chat(_ id: String, said: Int) -> SessionState { var s = SessionState(id: id, cwd: "/tmp/" + id, now: 0); s.backgroundTasks = said; return s }
    private static func agent(_ id: String, _ log: String) -> CommandScanner.Agent { .init(pid: getpid(), sessionId: id, title: id, transcriptPath: log) }
    private static func wait(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    /// Stop ends who writes a task's log, never who reads it: the readers here began first, and one is left when the writer is gone.
    @MainActor private static func writers(_ expect: Say) {
        inFolder { folder in
            func path(_ id: String) -> URL { folder.appendingPathComponent("tasks/\(id).output") }
            var running: [Process] = []
            // Each leads a group of its own: with it goes what it runs.
            defer { for p in running { kill(-p.processIdentifier, SIGKILL); if p.isRunning { kill(p.processIdentifier, SIGKILL) }; p.waitUntilExit() } }
            func run(_ p: Process?) -> ProcEntry? { if let p { running.append(p) }; return p.flatMap { ProcessList.entry($0.processIdentifier) } }
            /// Writes nothing, holds the file open.
            func writer(_ id: String, isRead: Bool = false) -> ProcEntry? { run(start("/bin/sleep", ["600"], output: path(id), isRead: isRead)) }
            /// A shell as Claude Code starts one: it writes, and what it runs does too.
            func shell(_ id: String) -> ProcEntry? { run(start("/bin/sh", ["-c", "/bin/sleep 600 & wait"], output: path(id))) }
            func reader(_ id: String, into other: String? = nil) -> ProcEntry? {
                if !FileManager.default.fileExists(atPath: path(id).path) { write([], path(id)) }
                return run(start("/usr/bin/tail", ["-f", path(id).path], output: other.map(path)))
            }
            let ids = ["plain", "both", "read", "tail", "two", "under", "late"], began = ProcessList.entry(getpid())?.start ?? 0
            wait(3) { Date().timeIntervalSince1970 > began + 2 }
            guard let r1 = reader("plain"), let w1 = writer("plain"), let r2 = reader("both"), let w2 = writer("both", isRead: true), let r3 = reader("read"),
                  let r4 = reader("plain", into: "tail"), let a5 = writer("two"), let b5 = shell("two"), let w6 = shell("under"), let w7 = shell("late") else { return expect(false, "writers and readers to look for") }
            // A `tail` opens its file a moment after it began.
            func holds(_ e: ProcEntry, _ id: String) -> Bool? { ProcessList.openFiles(of: e.pid).first { $0.path.hasSuffix("/tasks/\(id).output") }?.isWritten }
            wait(5) { holds(r1, "plain") != nil && holds(r2, "both") != nil && holds(r3, "read") != nil && holds(r4, "plain") != nil && Set([b5, w6, w7].map(\.pid)).isSubset(of: (ProcessList.table() ?? []).map(\.ppid)) }
            expect([holds(r1, "plain"), holds(w1, "plain"), holds(w2, "both"), holds(r4, "plain"), holds(r4, "tail")] == [false, true, true, false, true], "who reads a file and who writes it are told apart")
            let first = r1.start, last = w7.start
            // All were called before the first of them began. Of "late" the chat was told well before its only writer came.
            let log = write(ids.flatMap { id in [call(id, "./\(id).sh", "Run \(id)", at: id == "late" ? began - 4 : first - 0.2, background: true), answer(id, "x", at: id == "late" ? began - 3.9 : last + 0.2)] }, folder.appendingPathComponent("w.jsonl"))
            let store = CommandsStore(), scanner = CommandScanner()
            @MainActor func scan(_ after: Double) { ProcessList.resetShared(); store.apply(scanner.scan(agents: [agent("w", log)], now: last + after)) }
            @MainActor func row(_ id: String) -> CommandsStore.TaskRow? { store.tasks.first { $0.taskId == id } }
            @MainActor func says(_ id: String) -> String { row(id).map { r in "\(r.isRunning ? "runs" : "is over"), \(r.pid == nil ? "no process" : "process of \([r1, r2, r3, r4].contains { $0.pid == r.pid } ? "a reader" : "a writer")")" } ?? "not in the list" }
            @MainActor func has(_ id: String, _ e: ProcEntry) -> Bool { row(id)?.pid == e.pid && row(id)?.canStop == true }
            scan(3)
            expect(has("plain", w1), "a log that a tail reads too: Stop is for who writes it: \(says("plain"))")
            expect(has("both", w2), "who holds it open for both writes it: \(says("both"))")
            expect(row("read")?.canStop != true && row("read")?.pid == nil, "only a reader: no Stop: \(says("read"))")
            expect(has("tail", r4), "a tail that is a task itself has its own log: \(says("tail"))")
            expect(has("under", w6), "a command and what it runs write the same log: Stop is for the command: \(says("under"))")
            for id in ["two", "late"] { expect(row(id).map { $0.isRunning && !$0.canStop } == true, "\(id == "two" ? "two that have nothing to do with each other write it" : "its only writer came long after it began"): it runs, without a Stop: \(says(id))") }
            let page = TasksBook(.init(tasks: store.tasks, now: last + 3, hasScanned: true)).rows
            expect(ids.filter { page["w|" + $0]?.noStop.isEmpty == false }.sorted() == ["late", "read", "two"] && page["w|two"]?.noStop.contains("not certain") == true, "and the page says that it is not certain")
            kill(a5.pid, SIGKILL); wait(2) { ProcessList.entry(a5.pid)?.start != a5.start }
            scan(60)
            expect(row("two").map { $0.isRunning && !$0.canStop } == true && ProcessList.entry(b5.pid)?.start == b5.start, "one of the two alone is not certain either: \(says("two"))")
            expect(row("read")?.isRunning != true, "nobody writes it a minute later: it does not run: \(says("read"))")
            // What runs in this Mac's terminals meanwhile is in the list too, and no business of the check.
            let twice = store.commands.filter(\.fromAgent).map { [b5.pid: "one of two", w6.pid: "under", w7.pid: "late"][$0.pid] ?? "another" }
            expect(twice.isEmpty, "who writes a task's log is not in the list a second time, as a command with a Stop: \(twice)")
            // The button itself: the writer ends, the reader goes on, and is not the next one to be stopped.
            if let task = row("plain") { store.stop(task) }
            wait(3) { ProcessList.entry(w1.pid)?.start != w1.start }
            scan(63)
            expect(ProcessList.entry(w1.pid)?.start != w1.start && ProcessList.entry(r1.pid)?.start == r1.start, "Stop ended who writes, and not who reads")
            expect(row("plain")?.isRunning == false, "then the task is over, although it is still read: \(says("plain"))")
        }
    }

    /// What runs a task is in the list once: as the task, and not as a long command as well, where it would have a Stop after all.
    @MainActor private static func listed(_ expect: Say) {
        inFolder { folder in
            func path(_ id: String) -> URL { folder.appendingPathComponent("tasks/\(id).output") }
            var running: [Process] = []
            defer { for p in running { kill(-p.processIdentifier, SIGKILL); if p.isRunning { kill(p.processIdentifier, SIGKILL) }; p.waitUntilExit() } }
            /// A shell as Claude Code starts one, with what it runs under it.
            func text(_ seconds: Int) -> String { "/bin/sleep \(seconds) & wait" }
            func shell(_ seconds: Int, _ output: String? = nil) -> ProcEntry? {
                guard let p = start("/bin/sh", ["-c", text(seconds)], output: output.map(path)) else { return nil }
                running.append(p); wait(0.1)
                return ProcessList.entry(p.processIdentifier)
            }
            let began = ProcessList.entry(getpid())?.start ?? 0
            wait(9) { Date().timeIntervalSince1970 > began + 8 }
            // The last three hold no task's file: known by when they began, with the task's own words, or with others.
            guard let sure = shell(601, "sure"), let a = shell(602, "two"), let b = shell(603, "two"), let late = shell(604, "late"),
                  let own = shell(605), let watch = shell(606), let guess = shell(607), let plain = shell(608) else { return expect(false, "commands to look for") }
            func told(_ id: String, _ seconds: Int, _ e: ProcEntry, command: String? = nil, before: Double = 0) -> [String] {
                let at = e.start + 0.02 - before
                return [call(id, command ?? text(seconds), "Run \(id)", at: at - 0.2, background: true), answer(id, "x", at: at)]
            }
            func monitor(_ id: String, _ seconds: Int, _ e: ProcEntry) -> [String] {
                [line(["type": "assistant", "timestamp": stamp(e.start - 0.2), "message": ["content": [["type": "tool_use", "id": "u" + id, "name": "Monitor", "input": ["command": text(seconds), "description": "Watch it", "timeout_ms": 3_600_000]]]]]),
                 line(["type": "user", "timestamp": stamp(e.start + 0.02), "toolUseResult": ["taskId": id, "timeoutMs": 3_600_000, "persistent": false], "message": ["content": [["type": "tool_result", "tool_use_id": "u" + id, "content": "x"]]]])]
            }
            // "two" was told when both ran, "late" six seconds before its only writer came.
            let log = write(told("sure", 601, sure) + told("two", 602, b) + told("late", 604, late, before: 6) + told("own", 605, own) + monitor("watch", 606, watch) + told("guess", 607, guess, command: "./other.sh"), folder.appendingPathComponent("l.jsonl"))
            let store = CommandsStore()
            ProcessList.resetShared(); store.apply(CommandScanner().scan(agents: [agent("l", log)], now: plain.start + 30))
            let names = [sure.pid: "sure", a.pid: "two", b.pid: "two, too", late.pid: "late", own.pid: "own", watch.pid: "watch", guess.pid: "guess", plain.pid: "plain"]
            let commands = store.commands.compactMap { names[$0.pid] }.sorted(), stops = store.tasks.filter(\.canStop).map(\.taskId)
            expect(store.tasks.filter(\.isRunning).map(\.taskId).sorted() == ["guess", "late", "own", "sure", "two", "watch"] && stops == ["sure"], "six tasks run, and only the one with a certain process has a Stop: \(store.tasks.map(\.taskId).sorted()), \(stops)")
            for (ids, what) in [(["two", "two, too"], "two that may run one task are no commands of their own"), (["late"], "nor is one that came long after its task"), (["sure"], "nor the one that runs its task for certain"),
                                (["own"], "nor one that writes to a file of its own"), (["watch"], "nor a monitor's")] {
                expect(!commands.contains(where: ids.contains), "\(what): \(commands)")
            }
            expect(commands == ["guess", "plain"], "a command that is no task's stays, and one that only began with a task: \(commands)")
            let count = CommandsCount(tasks: store.tasks, commands: store.commands)
            expect(count.running == 6 && count.long == 2, "each is counted once: \(count.words)")
        }
    }

    /// A chat with more under it than is looked at: nothing is certain then, neither who writes a log nor that nobody does.
    @MainActor private static func crowd(_ expect: Say) {
        inFolder { folder in
            guard let p = start("/bin/sleep", ["600"], output: folder.appendingPathComponent("tasks/c1.output")), let writer = ProcessList.entry(p.processIdentifier) else { return expect(false, "a writer to look for") }
            defer { kill(p.processIdentifier, SIGKILL); p.waitUntilExit() }
            let log = write(["c1", "c2"].flatMap { [call($0, "./\($0).sh", "Run \($0)", at: writer.start - 0.2, background: true), answer($0, "x", at: writer.start + 0.2)] }, folder.appendingPathComponent("c.jsonl"))
            /// Real processes, and so many made-up ones of this chat from before its tasks. Those are looked at last.
            func tasks(among n: Int) -> [CommandsStore.TaskRow] {
                let more = (0..<n).map { ProcEntry(pid: 2_000_000 + Int32($0), ppid: getpid(), pgid: 2_000_000, uid: getuid(), tty: nil, start: writer.start - 1000, comm: "made-up", path: "") }
                return CommandScanner().scan(agents: [agent("c", log)], now: writer.start + 60, processes: { more + (ProcessList.table() ?? []) }).tasks
            }
            let few = tasks(among: 200), many = tasks(among: 400)
            expect(few.map(\.taskId) == ["c1"] && few[0].pid == writer.pid, "among 200 processes the writer is found, and a task without one is over: \(few.map(\.taskId))")
            expect(many.map(\.taskId).sorted() == ["c1", "c2"] && many.allSatisfy { $0.isRunning && $0.pid == nil }, "among 400 not all were looked at: both may run, without a Stop: \(many.map { "\($0.taskId)\($0.pid == nil ? "" : " with a process")" })")
        }
    }

    /// The page's headline, the Tasks tab and the notch's footer are one number, whatever a chat's last Stop event said.
    @MainActor private static func counting(_ expect: Say) {
        inFolder { folder in
            let time = ISO8601DateFormatter(); time.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            func log(_ name: String, _ lines: [String]) -> String {
                let url = folder.appendingPathComponent(name + ".jsonl")
                try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
                return url.path
            }
            func chat(_ id: String, said: Int) -> SessionState { var s = SessionState(id: id, cwd: "/tmp/\(id)", now: 0); s.backgroundTasks = said; return s }
            // A command that writes to a file of its own: nothing holds the task's output file, only the time ties the two together.
            guard let server = start("/bin/sleep", ["600"]), let entry = ProcessList.entry(server.processIdentifier) else { return expect(false, "a process to look for") }
            defer { kill(server.processIdentifier, SIGKILL); server.waitUntilExit() }
            func call(_ id: String, at: Double) -> [String] {
                let t = time.string(from: Date(timeIntervalSince1970: at))
                return [#"{"type":"assistant","timestamp":"\#(t)","message":{"content":[{"type":"tool_use","id":"u\#(id)","name":"Bash","input":{"command":"node server.js > server.log 2>&1","description":"Start the server","run_in_background":true}}]}}"#,
                        #"{"type":"user","timestamp":"\#(t)","toolUseResult":{"backgroundTaskId":"\#(id)"},"message":{"content":[{"type":"tool_result","tool_use_id":"u\#(id)","content":"x"}]}}"#]
            }
            let quiet = log("quiet", [#"{"type":"user","timestamp":"2027-01-01T10:00:00.000Z","message":{"content":"Hello"}}"#])
            let serving = log("serving", call("s1", at: entry.start + 0.03)), over = log("over", call("s2", at: entry.start + 9))
            let agents: [CommandScanner.Agent] = [("quiet", quiet), ("serving", serving), ("over", over), ("gone", folder.path + "/none.jsonl"), ("other", nil)].map {
                .init(pid: getpid(), sessionId: $0.0, title: $0.0, transcriptPath: $0.1)
            }
            let chats = [chat("quiet", said: 2), chat("serving", said: 1), chat("over", said: 1), chat("gone", said: 2), chat("other", said: 3)]
            let store = CommandsStore()
            expect(chats.map(store.runningCount) == [2, 1, 1, 2, 3], "before the first scan the last Stop event counts: \(chats.map(store.runningCount))")
            ProcessList.resetShared()
            // A minute on, when a task without a process is no longer taken for one that is about to begin.
            store.apply(CommandScanner().scan(agents: agents, now: entry.start + 60))
            let counts = chats.map(store.runningCount)
            expect(counts[0] == 0, "a chat whose log names no task has none, whatever its last Stop event said: \(counts[0])")
            expect(counts[1] == 1 && store.tasks.first { $0.sessionId == "serving" }.map { $0.isRunning && !$0.canStop } == true, "a command that writes to its own file runs as long as the process that began with it; the time alone is not enough to stop it: \(counts[1])")
            expect(counts[2] == 0, "one without a process is over: \(counts[2])")
            expect(counts[3] == 2 && counts[4] == 3, "a chat whose log could not be read keeps what it said: \(counts)")
            let page = CommandsCount(tasks: store.tasks, commands: store.commands).running
            expect(store.runningTotal(sessions: Array(chats.prefix(3))) == page, "the tab and the notch say \(store.runningTotal(sessions: Array(chats.prefix(3)))), the page says \(page)")
            let said = AgentsKids.running(Array(chats.prefix(3)), tasks: store.agentTasks).background
            expect(said == page, "and so does Agents: \(said)")
        }
    }

    /// A command the chat waited for, moved to the background minutes after it began: it took too long, or a message came.
    @MainActor private static func moved(_ expect: Say) {
        inFolder { folder in
            func path(_ id: String) -> URL { folder.appendingPathComponent("tasks/\(id).output") }
            func says(_ id: String, _ how: String) -> String { "half a line of output\n\nCommand \(how) moved to the background (ID: \(id)). Output is being written to: \(path(id).path). You will be notified when it completes.\nmore output" }
            var running: [Process] = []
            defer { for p in running { kill(p.processIdentifier, SIGKILL); p.waitUntilExit() } }
            func run(_ id: String?) -> ProcEntry? {
                guard let p = start("/bin/sleep", ["600"], output: id.map(path)) else { return nil }
                running.append(p)
                return ProcessList.entry(p.processIdentifier)
            }
            guard let chats = run("m1"), let cut = run("m2"), let helpers = run("m3"), let own = run(nil) else { return expect(false, "processes to look for") }
            let long = 120.0, now = own.start + long + 60
            let server = "API_TOKEN=s3cr3tvalue123 node server.js"
            // This app's own hook, as it was built: it waits for its event, which never comes. It too is right under the chat and holds
            // no task's file. (A copy of one of macOS's programs under its name is killed at once, for its signature.)
            let hook = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("ai-notch-hook").path ?? "", event = Pipe()
            if let p = start(hook, [], input: event, environment: ["CLAUDE_NOTCH_SESSIONS": folder.path + "/sessions", "CLAUDE_NOTCH_SOCKET": folder.path + "/none.sock"]) { running.append(p) }
            guard let waiting = running.last.flatMap({ ProcessList.entry($0.processIdentifier) }), waiting.comm == "ai-notch-hook" else { return expect(false, "a hook that waits, beside this program") }
            let logs = [
                write([call("m1", server, "Start the server", at: chats.start - 0.2), answer("m1", says("m1", "was"), at: chats.start + long)], folder.appendingPathComponent("chat.jsonl")),
                // The log's beginning is gone, and the call with it: only the move is known.
                write([answer("m2", says("m2", "was"), at: cut.start + long)], folder.appendingPathComponent("cut.jsonl")),
                write([], folder.appendingPathComponent("helper.jsonl")),
                // All its output goes to a file of its own.
                write([call("m4", server + " > server.log", "Start the server", at: own.start - 0.2), answer("m4", says("m4", "was"), at: own.start + long)], folder.appendingPathComponent("own.jsonl")),
                write([call("m5", server + " > server.log", "Start the server", at: waiting.start - 0.2), answer("m5", says("m5", "was"), at: waiting.start + long)], folder.appendingPathComponent("hook.jsonl")),
            ]
            write([call("m3", server, "Start the server", at: helpers.start - 0.2), answer("m3", says("m3", "did not complete within its 120s timeout and was"), at: helpers.start + long, isHelper: true)],
                  folder.appendingPathComponent("helper/subagents/agent-h1.jsonl"))
            let ids = ["chat", "cut", "helper", "own", "hook"], store = CommandsStore(), scanner = CommandScanner()
            ProcessList.resetShared()
            store.apply(scanner.scan(agents: zip(ids, logs).map { agent($0, $1) }, now: now))
            @MainActor func row(_ id: String) -> CommandsStore.TaskRow? { store.tasks.first { $0.sessionId == id } }
            let counts = ids.map { store.runningCount(for: chat($0, said: 0)) }
            expect(counts[0] == 1 && row("chat")?.pid == chats.pid && row("chat")?.canStop == true, "a chat's command that was moved to the background runs, and can be stopped: \(counts[0])")
            expect(row("chat").map { abs($0.start - chats.start) < 1 && $0.plain == "Start the server" && $0.command?.contains("node server.js") == true && $0.command?.contains("s3cr3t") == false } == true,
                   "it has the time, the line and the masked command of its call")
            expect(counts[1] == 1 && row("cut")?.pid == cut.pid, "and it is found without its call: \(counts[1])")
            expect(counts[2] == 1 && row("helper")?.pid == helpers.pid && row("helper")?.agent == "h1", "a helper's that was moved runs too: \(counts[2])")
            expect(counts[3] == 1 && row("own").map { $0.isRunning && $0.pid == nil } == true, "one that writes to its own file is known by when its process began: \(counts[3])")
            expect(counts[4] == 0, "a hook that waits for an answer is not its process: \(counts[4])")
            kill(chats.pid, SIGKILL); kill(own.pid, SIGKILL)
            wait(2) { !running[0].isRunning && !running[3].isRunning }
            ProcessList.resetShared()
            store.apply(scanner.scan(agents: zip(ids, logs).map { agent($0, $1) }, now: now + 3))
            expect(ids.map { store.runningCount(for: chat($0, said: 0)) } == [0, 1, 1, 0, 0], "each is over when its process is gone: \(ids.map { store.runningCount(for: chat($0, said: 0)) })")
            expect(ProcessList.entry(waiting.pid)?.start == waiting.start, "and the hook waited all that time")
            withExtendedLifetime(event) {}
            expect(CommandScanner.mayRun(helperLog: 1000, since: 900, now: 1000 + 30 * 3600) && !CommandScanner.mayRun(helperLog: 800, since: 900, now: 1000), "a helper's log counts however quiet, unless it is from before the chat's process")
        }
    }

    /// Two commands that write to files of their own and begin within half a second.
    @MainActor private static func twins(_ expect: Say) {
        inFolder { folder in
            func one() -> (Process, ProcEntry)? { start("/bin/sleep", ["600"]).flatMap { p in ProcessList.entry(p.processIdentifier).map { (p, $0) } } }
            for isTogether in [false, true] {
                guard let (first, a) = one() else { return expect(false, "a process to look for") }
                wait(0.1)
                guard let (second, b) = one() else { kill(a.pid, SIGKILL); return expect(false, "a second one") }
                defer { for p in [first, second] where p.isRunning { kill(p.processIdentifier, SIGKILL); p.waitUntilExit() } }
                // Each told as it began, or both told when both ran: then only who is left tells them apart.
                let told = isTogether ? [b.start + 0.05, b.start + 0.06] : [a.start + 0.05, b.start + 0.05]
                let url = folder.appendingPathComponent("twins-\(isTogether).jsonl"), now = b.start + 60
                var lines = [call("a", "node a.js > a.log", "Start a", at: a.start - 0.1, background: true), answer("a", "x", at: told[0]), call("b", "node b.js > b.log", "Start b", at: a.start - 0.09, background: true), answer("b", "x", at: told[1])]
                let agents = [agent("twins", write(lines, url))], store = CommandsStore(), scanner = CommandScanner()
                @MainActor func scan(_ at: Double) -> [String] { ProcessList.resetShared(); store.apply(scanner.scan(agents: agents, now: at)); return store.tasks.filter(\.isRunning).map(\.taskId).sorted() }
                let both = scan(now)
                expect(both == ["a", "b"] && b.start - a.start < 0.5, "two that began \(String(format: "%.2f", b.start - a.start)) s apart both run: \(both)")
                let gone = isTogether ? second : first
                if isTogether { lines.append(end("b", at: now + 1)); write(lines, url) }
                kill(gone.processIdentifier, SIGKILL)
                wait(2) { !gone.isRunning }
                let left = scan(now + 3)
                expect(left == [isTogether ? "a" : "b"], isTogether ? "told at the same moment: when one ends, the other still runs: \(left)" : "the one whose process is gone is over, the other runs: \(left)")
            }
        }
    }

    /// Zero is said only of what was seen: a log that is there but cannot be read says nothing.
    @MainActor private static func reading(_ expect: Say) {
        inFolder { folder in
            let hello = line(["type": "user", "timestamp": stamp(1_800_000_000), "message": ["content": "Hello"]])
            func url(_ name: String) -> URL { folder.appendingPathComponent(name + ".jsonl") }
            let ids = ["shut", "empty", "half"], agents = ids.map { agent($0, write($0 == "empty" ? [] : [hello], url($0))) }
            let helper = url("half/subagents/agent-h1")
            write([hello], helper)
            func set(_ mode: Int) { for u in [url("shut"), helper] { try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: u.path) } }
            set(0)
            let store = CommandsStore(), scanner = CommandScanner()
            /// The chats, each asked something a while ago.
            func asked(_ said: Int) -> [SessionState] { ids.map { var s = chat($0, said: said); s.pid = getpid(); s.turnStartedAt = Date().timeIntervalSince1970 - 60; return s } }
            @MainActor func counts() -> [Int] { ProcessList.resetShared(); store.apply(scanner.scan(agents: agents)); return ids.map { store.runningCount(for: chat($0, said: 2)) } }
            let shut = counts()
            expect(shut[0] == 2, "a log that cannot be opened is not taken for one without tasks: \(shut[0])")
            expect(shut[1] == 0, "an empty log that can be read has none: \(shut[1])")
            expect(shut[2] == 2, "a helper's log that cannot be opened counts too: \(shut[2])")
            set(0o644)
            let open = counts()
            expect(open == [0, 0, 0], "and it is read as soon as it can be: \(open)")
            expect(store.unread(sessions: asked(2)) == (0, 0), "then nothing is unknown")
            // A task of the unread chat that is over is no proof that nothing else runs.
            func over(_ id: String) -> [String] { let now = Date().timeIntervalSince1970; return [call(id, "make", "Build it", at: now - 9, background: true), answer(id, "x", at: now - 8), end(id, at: now - 5)] }
            write(over("o1"), url("half")); set(0)
            let blind = CommandsStore(), eyes = CommandScanner()
            ProcessList.resetShared(); blind.apply(eyes.scan(agents: agents))
            expect(blind.tasks.map(\.taskId) == ["o1"] && blind.counts(for: "half") == nil && blind.runningCount(for: chat("half", said: 2)) == 2, "a task that ended, in a chat that could not all be read: what runs is not known: \(blind.counts(for: "half").map { "\($0.total)" } ?? "not known")")
            expect(blind.counts(for: "empty") == .init() && blind.agentTasks["empty"] == [] && blind.agentTasks["half"] == nil && blind.agentTasks["shut"] == nil, "none is said of a chat that was read, and nothing of the others")
            let all = asked(2), total = blind.runningTotal(sessions: all), unread = blind.unread(sessions: all)
            expect(unread == (2, 4) && total == 4 && AgentsKids.running(all, tasks: blind.agentTasks).background == 4, "the tab, Agents and the page have one number: \(total), \(AgentsKids.running(all, tasks: blind.agentTasks).background), \(unread)")
            @MainActor func page(_ s: CommandsStore, _ chats: [SessionState]) -> String { let u = s.unread(sessions: chats); return TasksWords(state: TasksBook(.init(tasks: s.tasks, now: Date().timeIntervalSince1970, hasScanned: s.hasScanned, unread: u.chats, said: u.said)).state(filter: .all, sort: .active, query: "")).headline }
            expect(page(blind, all) == "4 tasks are running" && page(blind, asked(0)) == "No task is known to run", "the page never says none of what it could not read: \(page(blind, asked(0)))")
            var fresh = asked(0); for k in fresh.indices { fresh[k].turnStartedAt = nil }
            expect(blind.unread(sessions: fresh) == (0, 0) && page(blind, fresh) == "No task is running", "a chat that was asked nothing yet has no log, and runs nothing")
            // macOS did not say which processes there are.
            let lost = eyes.scan(agents: agents, processes: { nil }), late = CommandsStore()
            blind.apply(lost); late.apply(lost)
            expect(blind.tasks.map(\.taskId) == ["o1"] && blind.scanned == ["empty"] && !late.hasScanned && page(late, []) == "Looking at what runs", "without the processes what was known stays, and before that nothing is said")
            set(0o644)
            // Stop was pressed and the task ended: its row stays for three minutes, and says how it ended.
            guard let p = start("/bin/sleep", ["600"]), let e = ProcessList.entry(p.processIdentifier) else { return expect(false, "a process to stop") }
            defer { if p.isRunning { kill(p.processIdentifier, SIGKILL) }; p.waitUntilExit() }
            var task = CommandsStore.TaskRow(id: "shut|t", taskId: "t", sessionId: "shut", owner: "", kind: .shell, start: e.start, pid: e.pid, pidStart: e.start)
            store.apply(.init(tasks: [task]))
            store.stop(task)
            let before = store.isStopping(task)
            task.end = .stopped; task.endedAt = e.start + 1
            store.apply(.init(tasks: [task]))
            expect(before && store.stopping.contains(task.id) && !store.isStopping(task), "a task that is being stopped says so, and no longer once it ended")
            @MainActor func row(_ kind: TasksPageState.Kind, _ canStop: Bool) -> String { TasksPageState.Row(id: "r", kind: kind, title: "", state: "", canStop: canStop).noStop }
            expect(!row(.shell, false).isEmpty && !row(.monitor, false).isEmpty && row(.shell, true).isEmpty && row(.agent, false).isEmpty, "a running command without a Stop says why")
            wait(1) { !p.isRunning }
        }
    }

    /// A helper that had finished runs again: a message resumed it, or its own background command woke it.
    @MainActor private static func woken(_ expect: Say) {
        inFolder { folder in
            let now = Date().timeIntervalSince1970
            func start(_ id: String) -> [String] { [
                line(["type": "assistant", "timestamp": stamp(now - 3), "message": ["content": [["type": "tool_use", "id": "u" + id, "name": "Agent", "input": ["description": "Helper " + id, "run_in_background": true]]]]]),
                line(["type": "user", "timestamp": stamp(now - 3), "message": ["content": [["type": "tool_result", "tool_use_id": "u" + id, "content": "Async agent launched"]]], "toolUseResult": ["agentId": id, "isAsync": true]]),
            ] }
            func resume(_ id: String, at: Double) -> String {
                line(["type": "user", "timestamp": stamp(at), "message": ["content": [["type": "tool_result", "tool_use_id": "m" + id, "content": "{\"success\":true}"]]], "toolUseResult": ["success": true, "resumedAgentId": id]])
            }
            let chatLog = folder.appendingPathComponent("w.jsonl"), helpers = ["done", "woke", "sent"]
            write(helpers.flatMap(start) + helpers.map { end($0, at: now - 2) } + [resume("sent", at: now - 1)], chatLog)
            for id in helpers {
                let url = folder.appendingPathComponent("w/subagents/agent-\(id).jsonl")
                write([line(["type": "user", "timestamp": stamp(now), "message": ["content": "Go on"]])], url)
                // The one that woke wrote again well after its end; the others' last words came just before theirs.
                try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: id == "woke" ? now + 30 : now - 2)], ofItemAtPath: url.path)
            }
            let store = CommandsStore(), scanner = CommandScanner()
            ProcessList.resetShared(); store.apply(scanner.scan(agents: [agent("w", chatLog.path)]))
            let running = store.tasks.filter(\.isRunning).compactMap(\.plain).sorted()
            expect(running == ["Helper sent", "Helper woke"], "a helper that was resumed or woke again runs, one that finished does not: \(running)")
            expect(store.runningCount(for: chat("w", said: 0)) == 2, "and both are counted")
        }
    }

    /// A scan that takes longer than the pace is waited for, not joined; many logs read side by side say what they say one by one.
    @MainActor private static func queued(_ expect: Say) {
        let begun = OSAllocatedUnfairLock(initialState: [DispatchQoS.QoSClass]()), gate = DispatchSemaphore(value: 0)
        let store = CommandsStore(scan: { _ in begun.withLock { $0.append(DispatchQoS.QoSClass(rawValue: qos_class_self()) ?? .unspecified) }; gate.wait(); return .init() })
        func count() -> Int { begun.withLock { $0.count } }
        guard CommandsStore.isEnabled else { return expect(false, "the list is on in the check's own settings") }
        for second in 0..<40 { store.tick(now: 1000 + Double(second), isLocked: false) }
        wait(2) { count() > 0 }; wait(0.2)
        expect(count() == 1 && !store.hasScanned, "one scan at a time, however long it takes: \(count())")
        gate.signal(); wait(3) { store.hasScanned }
        store.tick(now: 1040, isLocked: false); wait(2) { count() > 1 }
        expect(store.hasScanned && count() == 2, "the next one comes when the first is over: \(count())")
        gate.signal(); wait(0.3)
        store.look(true); store.tick(now: 1041, isLocked: false); wait(2) { count() > 2 }
        gate.signal(); wait(0.3)
        store.tick(now: 1045, isLocked: true); wait(0.2)
        let asked = begun.withLock { $0 }
        expect(asked == [.userInitiated, .utility, .userInitiated], "the first and those of the page are not put off, and none while the screen is locked: \(asked.count)")
        inFolder { folder in
            let logs = (0..<30).map { n in
                write((0...n).flatMap { i in [call("c\(n)-\(i)", "./run.sh \(i)", "Run \(i) of \(n)", at: 1000, background: true), answer("c\(n)-\(i)", "started", at: 1001)] }, folder.appendingPathComponent("log-\(n).jsonl"))
            }
            let one = logs.map { BackgroundTaskLog(path: $0) }, many = logs.map { BackgroundTaskLog(path: $0) }
            for log in one { log.refresh() }
            CommandScanner.refresh(many); CommandScanner.refresh([])
            expect(many.map(\.tasks) == one.map(\.tasks) && many.allSatisfy(\.isRead) && many.map(\.tasks.count) == (1...30).map { $0 }, "thirty logs read side by side say what they say one by one")
        }
    }

    /// A real Stop, on processes the check starts itself: a command in a terminal with an agent under it.
    @MainActor private static func stopping(_ expect: Say) {
        inFolder { folder in
            func script(_ name: String, _ text: String) -> String {
                let path = folder.appendingPathComponent(name).path
                try? Data(("#!/bin/sh\n" + text + "\n").utf8).write(to: URL(fileURLWithPath: path))
                return path
            }
            // Agents run by a program go by the script they run: this one is called claude, and does nothing.
            let agent = script("claude", "/bin/sleep 600 &\nwait")
            let command = script("serve", "/bin/sleep 600 &\n/bin/sh '\(agent)' &\nwait")
            func under(_ pid: Int32) -> [ProcEntry] { (ProcessList.table() ?? []).filter { $0.ppid == pid } }
            func isAlive(_ e: ProcEntry) -> Bool { ProcessList.entry(e.pid)?.start == e.start }
            // The number of a process that ended may belong to another by the time of the second signal.
            if let other = start("/bin/sleep", ["600"]), var seen = ProcessList.entry(other.processIdentifier) {
                let began = seen.start
                seen.start -= 60
                CommandScanner.signal([seen], SIGKILL)
                wait(0.5) { !other.isRunning }
                expect(other.isRunning, "a signal never reaches a process that only has the same number")
                seen.start = began
                CommandScanner.signal([seen], SIGKILL)
                wait(2) { !other.isRunning }
                expect(!other.isRunning, "and reaches the one that was seen")
            } else { expect(false, "a process to signal") }
            for fromAgent in [false, true] {
                guard let root = start("/bin/sh", [command]), let top = ProcessList.entry(root.processIdentifier) else { return expect(false, "a command to stop") }
                var kids: [ProcEntry] = [], its: [ProcEntry] = []
                wait(5) {
                    kids = under(top.pid)
                    its = kids.first { MachineRules.isShell($0.comm) }.map { under($0.pid) } ?? []
                    return kids.contains { !MachineRules.isShell($0.comm) } && !its.isEmpty
                }
                let all = [top] + kids + its
                defer { for e in all where isAlive(e) { kill(e.pid, SIGKILL) }; root.waitUntilExit() }
                guard all.count == 4, let claude = kids.first(where: { MachineRules.isShell($0.comm) }) else { expect(false, "the command, its server, the agent and what that runs: \(all.count)"); continue }
                let store = CommandsStore()
                store.stop(.init(id: top.key, pid: top.pid, start: top.start, text: "serve", owner: "Terminal", fromAgent: fromAgent, cpu: 0, memory: 0, ports: []))
                wait(3) { !isAlive(top) }
                // Past the second signal, which comes 4 seconds after the first.
                wait(4.5)
                let agentLives = isAlive(claude) && its.allSatisfy(isAlive)
                if fromAgent {
                    expect(all.allSatisfy { !isAlive($0) }, "Stop on what an agent started ends all of it")
                } else {
                    expect(!isAlive(top) && kids.allSatisfy { $0 == claude || !isAlive($0) }, "Stop on a terminal's command ends it and what it runs")
                    expect(agentLives, "but not an agent under it, nor what that one runs")
                }
            }
        }
    }
}

/// `AINotch --commands-tasks [session-id-prefix] [--times 20]`: one scan of the live sessions' background tasks, as the
/// Tasks page would list them (kind, state, plain line, masked command, process, ports), printed. No UI.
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
        let moved = logs.flatMap(\.tasks).filter(\.wasMoved)
        print("\(moved.count) of them were moved to the background; the call of \(moved.filter { $0.command == nil }.count) was not found; \(logs.filter { !$0.isRead }.count) logs not read")
    }

    private final class Peak: @unchecked Sendable {
        private let lock = NSLock(); private var top: Double; private var on = true
        init(_ start: Double, _ read: @escaping @Sendable () -> Double) {
            top = start
            Thread.detachNewThread { [self] in while lock.withLock({ on }) { let v = read(); lock.withLock { top = max(top, v) }; usleep(3000) } }
        }
        func stop() -> Double { lock.withLock { on = false; return top } }
    }

    /// The count as the app's three places make it, each from its own code: the dashboard's tab, the page, the notch's footer.
    @MainActor private static func places(_ scan: CommandScanner.Scan, _ chats: [SessionState]) -> String {
        let sessions = SessionStore(), page = TasksPageFeed()
        sessions.injectForCheck(chats)
        CommandsStore.shared.apply(scan)
        page.set(sessions)
        defer { page.set(nil) }
        let tab = DashCounts.live(ReleaseBoardModel(board: ReleaseBoardStore(fixture: true), sessions: sessions, builds: nil, reviews: nil, prod: nil))[.tasks]?.text ?? "0"
        let footer = NotchFooter.make(store: sessions, prod: ProdStore(made: ProdSnapshot(), snoozedFrom: nil, known: nil, now: 0)).background
        return "tab: \(tab). page: \(TasksWords(state: page.state).headline). notch footer: \(footer). last Stop events: \(chats.reduce(0) { $0 + $1.backgroundTasks })"
    }

    static func runIfAsked(_ arguments: [String]) {
        if let at = arguments.firstIndex(of: "--commands-bench") { bench(Array(arguments[(at + 1)...])); exit(0) }
        guard let at = arguments.firstIndex(of: "--commands-tasks") else { return }
        let prefix = at + 1 < arguments.count && !arguments[at + 1].hasPrefix("--") ? arguments[at + 1] : ""
        let files = (try? FileManager.default.contentsOfDirectory(at: NotchPaths.sessions, includingPropertiesForKeys: nil)) ?? []
        var agents: [CommandScanner.Agent] = [], chats: [SessionState] = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(SessionState.self, from: data),
                  s.id.hasPrefix(prefix), let pid = s.pid, ProcessList.entry(pid) != nil else { continue }
            agents.append(.init(pid: pid, sessionId: s.id, title: s.project, notes: s.commandNotes ?? [], transcriptPath: s.transcriptPath))
            chats.append(s)
        }
        // `--times 20`: what a scan costs, the first and the ones after it, with counts only.
        if let n = arguments.firstIndex(of: "--times").flatMap({ $0 + 1 < arguments.count ? Int(arguments[$0 + 1]) : nil }), n > 0 {
            let scanner = CommandScanner(), clock = ContinuousClock()
            func ms(_ run: () -> Void) -> Double { let d = clock.measure(run); return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
            var found = 0, own = 0
            let first = ms { found = scanner.scan(agents: agents).tasks.count }, began = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            let rest = (0..<n).map { _ in ms { own = scanner.scan(agents: agents).commands.count } }.sorted(), used = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - began) / 1e6 / Double(n)
            print(String(format: "%d sessions, %d tasks, %d commands: first scan %.1f ms, then half under %.1f ms, longest of %d %.1f ms, %.1f ms of processor each", agents.count, found, own, first, rest[n / 2], n, rest[n - 1], used))
            exit(0)
        }
        let now = Date().timeIntervalSince1970
        let scan = CommandScanner().scan(agents: agents)
        print("\(agents.count) sessions, \(scan.tasks.count) tasks, \(scan.scanned.count) read in full")
        MainActor.assumeIsolated { print(places(scan, chats)) }
        for t in scan.tasks {
            let state = t.end.map { "\($0.rawValue) \(Int(now - (t.endedAt ?? now))) s ago" } ?? "running \(Int(now - t.start)) s"
            print("\(t.sessionId.prefix(8)) \(t.kind.rawValue) [\(state)] plain=\(t.plain ?? "-") command=\(t.command ?? "-") pid=\(t.pid.map(String.init) ?? "-") ports=\(t.ports)")
        }
        exit(0)
    }
}
