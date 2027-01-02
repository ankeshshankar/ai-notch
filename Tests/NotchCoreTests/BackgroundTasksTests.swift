import XCTest
@testable import NotchCore

final class BackgroundTasksTests: XCTestCase {
    // Lines shaped like Claude Code's transcript records (fields the reader does not use are left out).
    private func json(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }
    private func use(_ id: String, _ name: String, _ input: [String: Any], at: String) -> String {
        json(["type": "assistant", "timestamp": at, "message": ["role": "assistant", "content": [["type": "tool_use", "id": id, "name": name, "input": input]]]])
    }
    private func result(_ id: String, _ info: [String: Any], at: String) -> String {
        json(["type": "user", "timestamp": at, "toolUseResult": info,
              "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": "ok"]]]])
    }
    private func notice(_ task: String, status: String?, at: String, asList: Bool = false) -> String {
        let body = "<task-notification>\n<task-id>\(task)</task-id>\n" + (status.map { "<status>\($0)</status>\n" } ?? "") + "<summary>x</summary>\n</task-notification>"
        let content: Any = asList ? [["type": "text", "text": body]] : body
        return json(["type": "user", "timestamp": at, "origin": ["kind": "task-notification", "producer": "session-task"], "message": ["role": "user", "content": content]])
    }
    private let t0 = "2026-12-13T10:00:00.000Z"
    private var t0s: Double { ISO8601DateFormatter().date(from: "2026-12-13T10:00:00Z")!.timeIntervalSince1970 }

    private func transcript(_ lines: [String]) -> String { lines.joined(separator: "\n") }

    func testAllThreeKindsAreReadWithTheirTextsAndTimes() {
        let tail = transcript([
            "{\"half\": a cut first line",
            use("u1", "Bash", ["command": "sleep 600", "description": "Wait ten minutes", "run_in_background": true], at: t0),
            result("u1", ["backgroundTaskId": "bsh1", "backgroundOutputPath": "/tmp/x/tasks/bsh1.output"], at: "2026-12-13T10:00:01.000Z"),
            use("u2", "Monitor", ["command": "./watch.sh 3403", "description": "Watch the pipeline", "timeout_ms": 900_000, "persistent": false], at: "2026-12-13T10:00:02.000Z"),
            result("u2", ["taskId": "mon1", "timeoutMs": 900_000, "persistent": false], at: "2026-12-13T10:00:03.000Z"),
            use("u3", "Agent", ["subagent_type": "x", "description": "Review the auth changes", "prompt": "p", "run_in_background": true], at: "2026-12-13T10:00:04.000Z"),
            result("u3", ["isAsync": true, "status": "async_launched", "agentId": "ag1", "description": "Review the auth changes", "outputFile": "/tmp/x/tasks/ag1.output"], at: "2026-12-13T10:00:05.000Z"),
            use("u4", "Bash", ["command": "ls", "description": "A foreground call"], at: "2026-12-13T10:00:06.000Z"),
        ])
        let tasks = BackgroundTasks.parse(tail: tail)
        XCTAssertEqual(tasks.map(\.id), ["bsh1", "mon1", "ag1"])
        XCTAssertEqual(tasks.map(\.kind), [.shell, .monitor, .agent])
        XCTAssertEqual(tasks[0].plain, "Wait ten minutes")
        XCTAssertEqual(tasks[0].command, "sleep 600")
        XCTAssertEqual(tasks[0].startedAt, t0s, accuracy: 0.01)
        XCTAssertEqual(tasks[0].outputFile, "/tmp/x/tasks/bsh1.output")
        XCTAssertEqual(tasks[1].timeoutMs, 900_000)
        XCTAssertFalse(tasks[1].persistent)
        XCTAssertEqual(tasks[1].command, "./watch.sh 3403")
        XCTAssertEqual(tasks[2].plain, "Review the auth changes")
        XCTAssertNil(tasks[2].command)
        XCTAssertTrue(tasks.allSatisfy(\.isRunning))
        XCTAssertEqual(BackgroundTasks.counts(tasks), .init(shells: 1, monitors: 1, agents: 1))
        XCTAssertEqual(BackgroundTasks.counts(tasks).line, "1 command · 1 monitor · 1 helper")
    }

    /// A subagent's transcript has no `toolUseResult`: the result's own text carries the ids.
    func testATranscriptWithoutToolUseResultIsReadFromTheResultText() {
        func textResult(_ id: String, _ text: String, at: String) -> String {
            json(["type": "user", "timestamp": at, "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": [["type": "text", "text": text]]]]]])
        }
        let tail = transcript([
            use("u1", "Bash", ["command": "sleep 600", "description": "Wait ten minutes", "run_in_background": true], at: t0),
            textResult("u1", "Command running in background with ID: bvso6n5x. Output is being written to: /private/tmp/x/tasks/bvso6n5x.output", at: t0),
            use("u2", "Monitor", ["command": "tail -f x", "description": "Follow the log", "timeout_ms": 120_000, "persistent": false], at: t0),
            textResult("u2", "Monitor started (task br043wclu, expires in 2m unless the source ends first)", at: t0),
            use("u3", "Agent", ["description": "Dig in", "run_in_background": true], at: t0),
            textResult("u3", "Async agent launched successfully. (internal)\nagentId: a86082c7aac411426 (internal ID)\nThe agent is working", at: t0),
        ])
        let tasks = BackgroundTasks.parse(tail: tail)
        XCTAssertEqual(tasks.map(\.id), ["bvso6n5x", "br043wclu", "a86082c7aac411426"])
        XCTAssertEqual(tasks.map(\.kind), [.shell, .monitor, .agent])
        XCTAssertEqual(tasks[0].plain, "Wait ten minutes")
        XCTAssertEqual(tasks[0].outputFile, "/private/tmp/x/tasks/bvso6n5x.output")
        XCTAssertEqual(tasks[1].timeoutMs, 120_000)
        XCTAssertEqual(tasks[2].plain, "Dig in")
    }

    func testEachStatusEndsItsTask() {
        for (status, expected) in [("completed", BackgroundEnd.completed), ("failed", .failed), ("killed", .killed), ("stopped", .stopped)] {
            let tail = transcript([
                use("u1", "Bash", ["command": "npm test", "description": "Run tests", "run_in_background": true], at: t0),
                result("u1", ["backgroundTaskId": "b1"], at: t0),
                notice("b1", status: status, at: "2026-12-13T10:05:00.000Z"),
            ])
            let task = BackgroundTasks.parse(tail: tail).first
            XCTAssertEqual(task?.end, expected, status)
            XCTAssertEqual(task?.endedAt ?? 0, t0s + 300, accuracy: 0.01)
        }
    }

    /// A helper's task: its end is no message of its own, but an attachment in the helper's file and a line of the chat's queue.
    func testAHelpersTaskEndsByItsAttachmentOrTheChatsQueue() {
        let body = "<task-notification>\n<task-id>b1</task-id>\n<status>completed</status>\n<summary>x</summary>\n</task-notification>"
        let ends = [
            json(["type": "attachment", "timestamp": "2026-12-13T10:05:00.000Z", "attachment": ["type": "queued_command", "commandMode": "task-notification", "prompt": body]]),
            json(["type": "attachment", "timestamp": "2026-12-13T10:05:00.000Z", "attachment": ["type": "queued_command", "origin": ["kind": "task-notification"], "prompt": [["type": "text", "text": body]]]]),
            json(["type": "queue-operation", "operation": "enqueue", "timestamp": "2026-12-13T10:05:00.000Z", "content": body]),
        ]
        let start = [use("u1", "Bash", ["command": "npm test", "description": "Run tests", "run_in_background": true], at: t0), result("u1", ["backgroundTaskId": "b1"], at: t0)]
        for end in ends {
            let task = BackgroundTasks.parse(tail: transcript(start + [end])).first
            XCTAssertEqual(task?.end, .completed, end)
            XCTAssertEqual(task?.endedAt ?? 0, t0s + 300, accuracy: 0.01)
        }
        // What the user queued is no end, nor is the same line taken out of the queue.
        for other in [json(["type": "queue-operation", "operation": "enqueue", "timestamp": t0, "content": "please stop b1"]), json(["type": "queue-operation", "operation": "dequeue", "timestamp": t0])] {
            XCTAssertEqual(BackgroundTasks.parse(tail: transcript(start + [other])).first?.isRunning, true)
        }
    }

    /// A kept copy of a request repeats the calls without a time: it must not move a task's start to 1970.
    func testACopyOfARequestDoesNotMoveTheStart() {
        let call: [String: Any] = ["type": "tool_use", "id": "u1", "name": "Bash", "input": ["command": "npm test", "description": "Run tests", "run_in_background": true]]
        let tail = transcript([
            use("u1", "Bash", ["command": "npm test", "description": "Run tests", "run_in_background": true], at: t0), result("u1", ["backgroundTaskId": "b1"], at: t0),
            json(["type": "api-request-blob", "message": ["role": "assistant", "content": [call]]]),
        ])
        XCTAssertEqual(BackgroundTasks.parse(tail: tail).map(\.startedAt), [t0s])
    }

    func testATaskWithoutAKnownEndRunsOnlyWithAProcess() {
        func task(_ kind: BackgroundKind) -> ChatBackgroundTask { ChatBackgroundTask(id: "b1", kind: kind, startedAt: 1000) }
        for kind in [BackgroundKind.shell, .monitor] {
            XCTAssertTrue(BackgroundTasks.mayRun(task(kind), chatStart: 900, hasProcess: true, now: 5000))
            XCTAssertFalse(BackgroundTasks.mayRun(task(kind), chatStart: 900, hasProcess: false, now: 5000), "nothing runs it")
            XCTAssertTrue(BackgroundTasks.mayRun(task(kind), chatStart: 900, hasProcess: false, now: 1010), "just started")
            XCTAssertTrue(BackgroundTasks.mayRun(task(kind), chatStart: 900, hasProcess: nil, now: 5000), "not all processes were looked at")
        }
        XCTAssertTrue(BackgroundTasks.mayRun(task(.agent), chatStart: 900, hasProcess: false, now: 5000), "an agent has no process of its own")
        XCTAssertFalse(BackgroundTasks.mayRun(task(.agent), chatStart: 2000, hasProcess: nil, now: 5000), "older than its chat's process")
    }

    func testANotificationMayCarryItsTextAsAList() {
        let tail = transcript([
            use("u1", "Agent", ["description": "Dig", "run_in_background": true], at: t0), result("u1", ["isAsync": true, "agentId": "a1"], at: t0),
            notice("a1", status: "failed", at: "2026-12-13T10:01:00.000Z", asList: true),
        ])
        XCTAssertEqual(BackgroundTasks.parse(tail: tail).first?.end, .failed)
    }

    func testAMonitorEventWithoutAStatusDoesNotEndIt() {
        let tail = transcript([
            use("u1", "Monitor", ["command": "tail -f x", "description": "Follow", "timeout_ms": 60_000], at: t0), result("u1", ["taskId": "m1", "timeoutMs": 60_000, "persistent": false], at: t0),
            notice("m1", status: nil, at: "2026-12-13T10:00:10.000Z"),
        ])
        XCTAssertTrue(BackgroundTasks.parse(tail: tail).first?.isRunning == true)
    }

    func testTaskStopEndsAsStoppedButANotificationWins() {
        let base = [
            use("u1", "Bash", ["command": "sleep 9", "description": "Sleep", "run_in_background": true], at: t0), result("u1", ["backgroundTaskId": "b1"], at: t0),
            use("u2", "TaskStop", ["task_id": "b1"], at: "2026-12-13T10:00:30.000Z"),
        ]
        let stopped = BackgroundTasks.parse(tail: transcript(base)).first
        XCTAssertEqual(stopped?.end, .stopped)
        XCTAssertEqual(stopped?.endedAt ?? 0, t0s + 30, accuracy: 0.01)
        let killed = BackgroundTasks.parse(tail: transcript(base + [notice("b1", status: "killed", at: "2026-12-13T10:00:31.000Z")])).first
        XCTAssertEqual(killed?.end, .killed)
    }

    func testAMonitorEndsAtItsTimeoutUnlessPersistent() {
        let timed = ChatBackgroundTask(id: "m", kind: .monitor, startedAt: 1_000, timeoutMs: 60_000)
        let forever = ChatBackgroundTask(id: "p", kind: .monitor, startedAt: 1_000, timeoutMs: 60_000, persistent: true)
        let shell = ChatBackgroundTask(id: "s", kind: .shell, startedAt: 1_000, timeoutMs: 60_000)
        XCTAssertTrue(BackgroundTasks.resolved([timed], now: 1_059)[0].isRunning)
        let done = BackgroundTasks.resolved([timed, forever, shell], now: 1_061)
        XCTAssertEqual(done[0].end, .completed)
        XCTAssertEqual(done[0].endedAt, 1_060)
        XCTAssertTrue(done[1].isRunning && done[2].isRunning, "persistent monitors and shells never time out")
    }

    func testAFinishedRowStaysThreeMinutesThenDrops() {
        let running = ChatBackgroundTask(id: "r", kind: .shell, startedAt: 0)
        let ok = ChatBackgroundTask(id: "a", kind: .shell, startedAt: 0, end: .completed, endedAt: 1_000)
        let bad = ChatBackgroundTask(id: "b", kind: .agent, startedAt: 0, end: .failed, endedAt: 1_000)
        let all = [running, ok, bad]
        XCTAssertEqual(BackgroundTasks.visible(all, now: 1_000).map(\.id), ["r", "a", "b"])
        XCTAssertEqual(BackgroundTasks.visible(all, now: 1_179).map(\.id), ["r", "a", "b"], "just under 3 minutes: still there")
        XCTAssertEqual(BackgroundTasks.visible(all, now: 1_180).map(\.id), ["r"], "3 minutes: finished and failed ones drop, the running stays")
        XCTAssertEqual(BackgroundTasks.counts(all), .init(shells: 1), "a finished task is not counted")
    }

    func testTheSameTaskInTwoTranscriptsTakesTheEndFromEither() {
        let a = ChatBackgroundTask(id: "x", kind: .shell, plain: nil, command: "ls", startedAt: 5)
        let b = ChatBackgroundTask(id: "x", kind: .shell, plain: "List", startedAt: 5, end: .completed, endedAt: 9)
        let merged = BackgroundTasks.merged([[a], [b]])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].end, .completed)
        XCTAssertEqual(merged[0].plain, "List")
        XCTAssertEqual(merged[0].command, "ls")
    }

    func testThePlainLineIsCleanedLikeABashDescription() {
        let tail = transcript([
            use("u1", "Bash", ["command": "x", "description": "Deploy with TOKEN=abc123 to https://u:p@host.example now", "run_in_background": true], at: t0),
            result("u1", ["backgroundTaskId": "b1"], at: t0),
        ])
        let plain = BackgroundTasks.parse(tail: tail).first?.plain ?? ""
        XCTAssertFalse(plain.contains("abc123") || plain.contains("host.example") || plain.contains("://"), plain)
    }

    func testCountsLineIsEmptyWhenNothingRuns() {
        XCTAssertNil(BackgroundTasks.Counts().line)
        XCTAssertEqual(BackgroundTasks.Counts(shells: 2, monitors: 0, agents: 3).line, "2 commands · 3 helpers")
    }

    // MARK: The whole log, read on from where it was

    private func file(_ body: (URL) throws -> Void) rethrows {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try body(url)
    }
    private func write(_ lines: [String], to url: URL) { try! Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url) }
    private func append(_ text: String, to url: URL) {
        let h = try! FileHandle(forWritingTo: url)
        try! h.seekToEnd(); try! h.write(contentsOf: Data(text.utf8)); try! h.close()
    }
    private func start(_ n: Int, at: String? = nil) -> [String] {
        [use("u\(n)", "Bash", ["command": "serve \(n)", "description": "Run server \(n)", "run_in_background": true], at: at ?? t0), result("u\(n)", ["backgroundTaskId": "bsh\(n)"], at: at ?? t0)]
    }
    /// Other lines of a busy chat: with the words, but about nothing.
    private func busy(_ megabytes: Int, _ words: String = "words of a file ") -> [String] {
        let line = json(["type": "user", "timestamp": t0, "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "x", "content": String(repeating: words, count: 640)]]]])
        return Array(repeating: line, count: megabytes * 1_048_576 / (line.utf8.count + 1) + 1)
    }

    func testATaskStartedLongBeforeTheWindowIsKnownAndItsEndIsSeen() {
        file { url in
            write(start(1) + busy(6) + start(2) + busy(1), to: url)
            XCTAssertTrue(BackgroundTasks.parse(tail: String(decoding: try! Data(contentsOf: url).suffix(524_288), as: UTF8.self)).isEmpty, "the end of the log alone shows neither")
            let log = BackgroundTaskLog(path: url.path)
            XCTAssertTrue(log.refresh())
            XCTAssertEqual(log.tasks.map(\.id), ["bsh1", "bsh2"])
            XCTAssertEqual(log.tasks.map(\.isRunning), [true, true])
            XCTAssertEqual(log.tasks[0].plain, "Run server 1")
            let whole = log.bytesRead
            append(notice("bsh1", status: "completed", at: "2026-12-13T12:00:00.000Z") + "\n", to: url)
            XCTAssertTrue(log.refresh())
            XCTAssertEqual(log.tasks.map(\.isRunning), [false, true])
            XCTAssertLessThan(log.bytesRead - whole, 1000, "only what was added is read")
            XCTAssertFalse(log.refresh(), "nothing new")
        }
    }

    func testAFinishedTaskIsNotCounted() {
        file { url in
            write(start(1) + [notice("bsh1", status: "completed", at: "2026-12-13T10:05:00.000Z")] + busy(1) + start(2), to: url)
            let log = BackgroundTaskLog(path: url.path)
            log.refresh()
            XCTAssertEqual(BackgroundTasks.counts(log.tasks).shells, 1)
            XCTAssertEqual(BackgroundTasks.visible(log.tasks, now: t0s + 7200).map(\.id), ["bsh2"])
        }
    }

    func testALineStillBeingWrittenIsReadWhenItIsWhole() {
        file { url in
            write(start(1), to: url)
            let log = BackgroundTaskLog(path: url.path), end = notice("bsh1", status: "failed", at: "2026-12-13T10:05:00.000Z")
            log.refresh()
            append(String(end.prefix(60)), to: url)
            log.refresh()
            XCTAssertEqual(log.tasks.first?.isRunning, true)
            append(String(end.dropFirst(60)) + "\n", to: url)
            log.refresh()
            XCTAssertEqual(log.tasks.first?.end, .failed)
        }
    }

    func testAShorterOrReplacedLogIsReadAnew() {
        file { url in
            let log = BackgroundTaskLog(path: url.path)
            write(start(1) + busy(1), to: url); log.refresh()
            // Cut in place: the same file, shorter.
            let h = try! FileHandle(forWritingTo: url)
            try! h.truncate(atOffset: 0); try! h.write(contentsOf: Data((start(2).joined(separator: "\n") + "\n").utf8)); try! h.close()
            log.refresh()
            XCTAssertEqual(log.tasks.map(\.id), ["bsh2"], "truncated")
            // Another file under the name, longer.
            try! FileManager.default.removeItem(at: url)
            write(start(3) + busy(1), to: url); log.refresh()
            XCTAssertEqual(log.tasks.map(\.id), ["bsh3"], "replaced")
            // Written over in place, and longer than what was read.
            let w = try! FileHandle(forWritingTo: url)
            try! w.write(contentsOf: Data((start(4) + busy(2, "other words here ")).joined(separator: "\n").utf8 + Data("\n".utf8))); try! w.close()
            log.refresh()
            XCTAssertEqual(log.tasks.map(\.id), ["bsh4"], "written over")
            // Gone: what was known stays until the chat goes.
            try! FileManager.default.removeItem(at: url)
            XCTAssertFalse(log.refresh())
        }
    }

    func testAHelperThatHadFinishedRunsAgain() {
        func task(_ end: Double?) -> ChatBackgroundTask { .init(id: "a1", kind: .agent, startedAt: 100, end: end == nil ? nil : .completed, endedAt: end) }
        XCTAssertEqual(BackgroundTasks.woken([task(200)], written: ["a1": 230]).map(\.isRunning), [true], "its log goes on after its end")
        XCTAssertEqual(BackgroundTasks.woken([task(200)], written: ["a1": 201]).map(\.isRunning), [false], "its last words")
        XCTAssertEqual(BackgroundTasks.woken([task(200)], written: [:]).map(\.isRunning), [false])
        var shell = task(200); shell.kind = .shell
        XCTAssertEqual(BackgroundTasks.woken([shell], written: ["a1": 230]).map(\.isRunning), [false])
        // A message resumed it: from then on, under the name it had; its next end counts.
        func answer(_ id: String, _ result: String, _ at: String) -> String {
            #"{"type":"user","timestamp":"\#(at)","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","content":"{}"}]},"toolUseResult":\#(result)}"#
        }
        let first = [answer("t1", #"{"isAsync":true,"agentId":"a1","description":"Read the code"}"#, "2026-12-13T10:00:00.000Z"), notice("a1", status: "completed", at: "2026-12-13T10:05:00.000Z"),
                     answer("t2", #"{"success":true,"resumedAgentId":"a1"}"#, "2026-12-13T11:00:00.000Z")]
        let again = BackgroundTasks.parse(tail: transcript(first))
        XCTAssertEqual(again.map(\.isRunning), [true])
        XCTAssertEqual(again.first?.plain, "Read the code")
        XCTAssertEqual(again.first?.startedAt, ISODate.seconds("2026-12-13T11:00:00.000Z"))
        XCTAssertEqual(BackgroundTasks.parse(tail: transcript(first + [notice("a1", status: "completed", at: "2026-12-13T11:05:00.000Z")])).map(\.isRunning), [false])
    }

    func testAnEarlierEndDoesNotEndALaterStartAndOldFinishedOnesAreForgotten() {
        let again = start(1) + [notice("bsh1", status: "completed", at: "2026-12-13T10:05:00.000Z")] + start(1, at: "2026-12-13T11:00:00.000Z")
        XCTAssertEqual(BackgroundTasks.parse(tail: transcript(again)).map(\.isRunning), [true])
        var reader = BackgroundTaskReader()
        for line in start(0) { _ = reader.take(Data(line.utf8)) }
        for n in 1...900 { for line in start(n) + [notice("bsh\(n)", status: "completed", at: "2026-12-13T10:05:00.000Z")] { _ = reader.take(Data(line.utf8)) } }
        XCTAssertLessThanOrEqual(reader.tasks.count, 121)
        XCTAssertEqual(reader.tasks.first?.id, "bsh0", "a running one is never forgotten")
    }

    func testTheCommandsDescriptionsComeFromTheEndOfTheLogAndWhatIsAdded() {
        file { url in
            func call(_ n: Int) -> String { use("c\(n)", "Bash", ["command": "make part\(n)", "description": "Build part \(n)"], at: t0) }
            write([call(1)] + busy(1) + [call(2)], to: url)
            let log = BackgroundTaskLog(path: url.path)
            log.refresh()
            append(call(3) + "\n", to: url)
            log.refresh()
            XCTAssertEqual((1...3).map { CommandPlain.lookup(command: "make part\($0)", in: log.notes) }, [nil, "Build part 2", "Build part 3"])
        }
    }

    // MARK: Moved to the background later

    /// What Claude Code adds to the output of a command the chat waited for, in its three wordings.
    private func words(_ id: String) -> [String] {
        ["Command was moved to the background (ID: \(id)) after running for 120s, the maximum for a foreground command.",
         "Command was moved to the background (ID: \(id)) after running for 9s so that a message that arrived while it was running can reach you; it was not interrupted.",
         "Command did not complete within its 300s timeout and was moved to the background (ID: \(id))."]
    }
    private func answer(_ n: Int, _ text: String, at: String, _ info: [String: Any]? = nil) -> String {
        json(["type": "user", "timestamp": at, "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "u\(n)", "content": text]]]].merging(info.map { ["toolUseResult": $0] } ?? [:]) { a, _ in a })
    }
    private func waited(_ n: Int, at: String? = nil) -> String { use("u\(n)", "Bash", ["command": "serve \(n)", "description": "Run server \(n)"], at: at ?? t0) }
    private let later = "2026-12-13T10:02:00.000Z"

    func testACommandMovedToTheBackgroundIsATaskInAChatsLogAndInAHelpers() {
        for (n, text) in words("mov1").enumerated() {
            for isHelper in [false, true] {
                // The call stands a little before its answer, or far before it: pictures and long outputs lie between.
                for between in [[], busy(1), busy(3)] {
                    file { url in
                        let said = "a line of output\n\n\(text) Output is being written to: /tmp/x/tasks/mov1.output. Read it there.\nmore output"
                        write([waited(0), waited(1)] + between + [answer(1, said, at: later, isHelper ? nil : ["stdout": "", "backgroundTaskId": "mov1"])], to: url)
                        let log = BackgroundTaskLog(path: url.path)
                        XCTAssertTrue(log.refresh())
                        let what = "wording \(n), \(isHelper ? "a helper's" : "a chat's"), \(between.count) lines between"
                        XCTAssertEqual(log.tasks.map(\.id), ["mov1"], what)
                        XCTAssertEqual(log.tasks.first?.command, "serve 1", what)
                        XCTAssertEqual(log.tasks.first?.plain, "Run server 1", what)
                        XCTAssertEqual(log.tasks.first?.startedAt ?? 0, t0s, accuracy: 0.01, what)
                        XCTAssertEqual(log.tasks.first?.answeredAt ?? 0, t0s + 120, accuracy: 0.01, what)
                        XCTAssertEqual(log.tasks.first?.wasMoved, true, what)
                        XCTAssertEqual(log.tasks.first?.outputFile?.hasPrefix("/tmp/x/tasks/mov1.output"), true, what)
                        append(notice("mov1", status: "completed", at: "2026-12-13T10:30:00.000Z") + "\n", to: url)
                        log.refresh()
                        XCTAssertEqual(log.tasks.map(\.isRunning), [false], what)
                    }
                }
            }
        }
    }

    func testAMoveIsKnownWithoutItsCallAndATextAboutOneIsNotATask() {
        let path = " Output is being written to: /tmp/x/tasks/mov1.output"
        for text in words("mov1") {
            let task = BackgroundTasks.parse(tail: answer(1, text + path, at: later)).first
            XCTAssertEqual(task?.id, "mov1")
            XCTAssertEqual(task?.startedAt, task?.answeredAt, "without the call only the move is known")
            XCTAssertTrue(BackgroundTasks.parse(tail: answer(1, text, at: later)).isEmpty, "no path")
            XCTAssertTrue(BackgroundTasks.parse(tail: answer(1, "log: " + text + path, at: later)).isEmpty, "inside another line")
            XCTAssertTrue(BackgroundTasks.parse(tail: answer(1, text + path, at: later, ["stdout": "x"])).isEmpty, "a chat's own log has the id in a field: this is a command that printed another's log")
            // The same words printed again after the end do not start it again.
            let again = [waited(1), answer(1, text + path, at: later), notice("mov1", status: "completed", at: "2026-12-13T10:30:00.000Z"), waited(2, at: "2026-12-13T10:31:00.000Z"), answer(2, text + path, at: "2026-12-13T10:31:01.000Z")]
            XCTAssertEqual(BackgroundTasks.parse(tail: transcript(again)).map(\.isRunning), [false])
        }
    }

    func testANewlyMovedCommandHasTheGraceOfANewOne() {
        var task = ChatBackgroundTask(id: "a", kind: .shell, startedAt: 1000)
        task.answeredAt = 1600
        XCTAssertTrue(BackgroundTasks.mayRun(task, chatStart: 900, hasProcess: false, now: 1610), "told ten seconds ago")
        XCTAssertFalse(BackgroundTasks.mayRun(task, chatStart: 900, hasProcess: false, now: 1630))
    }

    func testALogIsReadOnlyWhenItWasReadToItsEnd() {
        file { url in
            let log = BackgroundTaskLog(path: url.path)
            log.refresh()
            XCTAssertFalse(log.isRead, "not there")
            write([], to: url)
            log.refresh()
            XCTAssertTrue(log.isRead, "empty, and read")
            write(start(1), to: url)
            try! FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
            log.refresh()
            XCTAssertFalse(log.isRead, "it may not be opened")
            try! FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            log.refresh()
            XCTAssertTrue(log.isRead)
            XCTAssertEqual(log.tasks.map(\.id), ["bsh1"])
            let folder = BackgroundTaskLog(path: url.deletingLastPathComponent().path)
            folder.refresh()
            XCTAssertFalse(folder.isRead, "opened, but not to be read")
        }
    }
}
