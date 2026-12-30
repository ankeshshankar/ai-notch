import Foundation
import NotchCore

// `AINotch --day-history-selfcheck`: each chat's day on made-up events and transcripts in a temporary folder: requests,
// steps, waits, refused calls, interrupts, subagents, several writers at once, a crash in mid-write, midnight, a resumed
// chat, sleep, and that no command, path or secret gets into a title or a phrase. Exits 1 on any failure.
// `AINotch --day-history-bench`: reads this Mac's real transcripts, writes nothing, and prints counts and times only.

enum DayHistorySelfCheck {
    static func runIfAsked(_ arguments: [String]) {
        if arguments.contains("--day-history-bench") { exit(bench(arguments)) }
        if arguments.contains("--day-history-selfcheck") { exit(run()) }
    }

    // MARK: Made-up transcripts

    /// A transcript as Claude Code writes one, line by line.
    private final class Transcript {
        let url: URL
        var data = Data()
        init(_ folder: URL, _ id: String) { url = folder.appendingPathComponent(id + ".jsonl") }
        static func iso(_ t: Double) -> String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter.string(from: Date(timeIntervalSince1970: t))
        }
        func line(_ type: String, _ t: Double, _ more: [String: Any]) {
            var entry: [String: Any] = ["timestamp": Self.iso(t), "sessionId": url.deletingPathExtension().lastPathComponent, "entrypoint": "claude-vscode", "cwd": "/tmp/shop-app"]
            entry.merge(more) { $1 }
            let body = try! JSONSerialization.data(withJSONObject: entry)
            data.append(Data("{\"type\":\"\(type)\",".utf8) + body.dropFirst() + Data("\n".utf8))
        }
        func prompt(_ t: Double, _ text: String, _ more: [String: Any] = [:]) {
            line("user", t, ["promptSource": "sdk", "origin": ["kind": "human"], "message": ["role": "user", "content": text]].merging(more) { $1 })
        }
        func call(_ t: Double, _ id: String, _ tool: String, _ input: [String: Any] = [:]) {
            line("assistant", t, ["message": ["role": "assistant", "stop_reason": "tool_use", "content": [["type": "tool_use", "id": id, "name": tool, "input": input]]]])
        }
        func began(_ t: Double, _ id: String) { line("call-started", t, ["toolUseId": id]) }
        func result(_ t: Double, _ id: String, isError: Bool = false, _ more: [String: Any] = [:]) {
            line("user", t, ["message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "is_error": isError, "content": "x"]]]].merging(more) { $1 })
        }
        func end(_ t: Double) { line("assistant", t, ["message": ["role": "assistant", "stop_reason": "end_turn", "content": [["type": "text", "text": "done"]]]]) }
        func save() { try! data.write(to: url) }
        func events(since: Double = 0) -> [DayEvent] { save(); let t = DayTranscript(path: url.path, since: since); _ = t.refresh(); return t.events }
    }

    static func run() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ condition: Bool, _ what: String) {
            checks += 1
            if !condition { failures += 1; print("FAIL \(what)") }
        }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ai-notch-day-\(getpid())", isDirectory: true)
        let projects = base.appendingPathComponent("projects", isDirectory: true), folder = projects.appendingPathComponent("p", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        // Noon of a fixed day, local time.
        let day = DayLog.startOfDay(1_797_000_000), noon = day + 43_200
        func lane(_ fold: DayFold, live: Bool = false, now: Double? = nil) -> DayLane { fold.lane(id: "x", title: nil, repository: nil, isLive: live, now: now ?? noon + 7200) }

        // MARK: Transcripts

        let plain = Transcript(folder, "plain")
        plain.prompt(noon, "fix the search box on the home screen")
        plain.call(noon + 5, "a", "Read", ["file_path": "/Users/me/secret/plan.swift"])
        plain.result(noon + 6, "a")
        plain.call(noon + 10, "b", "Bash", ["command": "swift test --token abc123"])
        plain.began(noon + 40, "b")
        plain.result(noon + 60, "b", isError: true, ["permissionDecision": ["decision": "accept", "source": "user_temporary"]])
        plain.end(noon + 70)
        plain.prompt(noon + 1000, "ok go ahead")
        plain.call(noon + 1005, "c", "Bash", ["command": "rm -rf /x"])
        plain.result(noon + 1030, "c", isError: true, ["toolDenialKind": "user-rejected", "permissionDecision": ["decision": "reject", "source": "user_reject"]])
        plain.line("user", noon + 1031, ["message": ["role": "user", "content": [["type": "text", "text": "[Request interrupted by user for tool use]"]]]])
        var one = lane(DayFold(plain.events()))
        expect(one.requests.count == 2, "two requests")
        expect(one.requests.first?.title == "Search box" || one.requests.first?.title == "Search box on home" || one.requests.first?.title.hasPrefix("Search box") == true, "a short title from the prompt")
        expect(one.requests.last?.title == one.requests.first?.title, "\u{201C}go ahead\u{201D} keeps the title before it")
        expect(one.requests.first?.start == noon && one.requests.first?.end == noon + 70 && one.requests.first?.outcome == .finished, "a request ends with its turn")
        expect(one.requests.first?.steps.map(\.phrase) == ["Reading the code", "Running tests"], "steps have plain phrases")
        expect(one.requests.first?.steps.last?.outcome == .failed, "a failed call says so")
        expect(one.requests.first?.waits == [DayWait(start: noon + 10, end: noon + 40, reason: "permission: Bash")], "a prompt you answered is a wait up to the call's start")
        expect(one.requests.last?.waits.isEmpty == true, "a refusal without a trace of its prompt claims no wait")
        expect(one.requests.last?.outcome == .stopped && one.requests.last?.end == noon + 1031, "an interrupt stops the request")
        expect(one.requests.last?.steps.last?.outcome == .stopped, "a refused call is stopped, not failed")
        expect(!one.waitsAreComplete, "rebuilt waits are never called complete")

        let rules = Transcript(folder, "rules")
        rules.prompt(noon, "update the price list")
        rules.call(noon + 1, "a", "Bash", ["command": "ls"])
        rules.began(noon + 30, "a")
        rules.result(noon + 31, "a", ["permissionDecision": ["decision": "accept", "source": "config"]])
        rules.call(noon + 40, "q", "AskUserQuestion", ["questions": []])
        rules.result(noon + 100, "q")
        rules.end(noon + 110)
        one = lane(DayFold(rules.events()))
        expect(one.requests.first?.waits == [DayWait(start: noon + 40, end: noon + 100, reason: "your answer")], "a question is a wait; a slow call nobody was asked about is not")
        expect(one.requests.first?.steps.count == 1, "a question is no step")

        // Two calls at once: the second one's prompt was not on screen before the first was over.
        let queue = Transcript(folder, "queue")
        queue.prompt(noon, "update the price list")
        queue.call(noon + 1, "a", "Bash", ["command": "ls"]); queue.call(noon + 1, "b", "Bash", ["command": "ls"])
        queue.began(noon + 1, "a"); queue.result(noon + 50, "a")
        queue.began(noon + 60, "b"); queue.result(noon + 61, "b", ["permissionDecision": ["decision": "accept", "source": "user_temporary"]])
        queue.end(noon + 62)
        expect(lane(DayFold(queue.events())).requests.first?.waits == [DayWait(start: noon + 50, end: noon + 60, reason: "permission: Bash")], "a prompt behind a running call waits only once that is over")

        // Subagents: one in the background, reporting after the turn; one refused.
        let agents = Transcript(folder, "agents")
        agents.prompt(noon, "review the login flow")
        agents.call(noon + 1, "g", "Agent", ["prompt": "x"])
        agents.result(noon + 2, "g", ["toolUseResult": ["status": "async_launched", "isAsync": true, "agentId": "z"]])
        agents.line("user", noon + 3, ["isSidechain": true, "message": ["role": "user", "content": "sub prompt"], "promptId": "p"])
        agents.end(noon + 5)
        var fold = DayFold(agents.events())
        one = lane(fold, live: true, now: noon + 60)
        expect(one.requests.count == 1 && one.requests[0].end == nil && one.requests[0].steps.first?.end == nil, "a request goes on while its agent runs")
        agents.line("user", noon + 900, ["origin": ["kind": "task-notification"], "promptSource": "system", "message": ["role": "user", "content": "<task-notification>\n<tool-use-id>g</tool-use-id>\n<status>completed</status>\n</task-notification>"]])
        agents.end(noon + 910)
        fold = DayFold(agents.events())
        one = lane(fold)
        expect(one.requests.count == 1 && one.requests[0].end == noon + 910 && one.requests[0].outcome == .finished, "the agent's report goes on with the same request")
        expect(one.requests[0].steps.first.map { $0.start == noon + 1 && $0.end == noon + 900 && $0.outcome == .finished } == true, "a background agent ends with its report, not its launch")

        // A message sent while it works comes from the transcript alone; a wake-up it set itself; a resumed chat; a slash command.
        let more = Transcript(folder, "more")
        more.prompt(noon, "clean the invoice table")
        more.call(noon + 1, "a", "Edit", ["file_path": "/x/a.swift"])
        more.line("attachment", noon + 20, ["attachment": ["type": "queued_command", "commandMode": "prompt", "origin": ["kind": "human"], "prompt": "also show the total amount"]])
        more.result(noon + 30, "a")
        more.end(noon + 40)
        more.line("user", noon + 100, ["promptId": "p", "message": ["role": "user", "content": "<command-name>/clear</command-name>"]])
        more.prompt(noon + 4000, "check the export button")
        more.call(noon + 4001, "b", "Grep")
        one = lane(DayFold(more.events()), live: true, now: noon + 4010)
        expect(one.requests.map(\.title).count == 3 && one.requests[1].start == noon + 20, "a message in mid-turn is a request; an empty /clear is not")
        expect(one.requests[0].steps.first?.outcome == .finished && one.requests[0].steps.first?.end == noon + 30, "what ran when you wrote ends as it did")
        expect(one.requests[2].end == nil && one.requests[2].steps.last?.end == nil, "a live chat's last request is open")
        one = lane(DayFold(more.events()), now: noon + 90_000)
        expect(one.requests[2].end == noon + 4001 && one.requests[2].outcome == .stopped, "a chat whose process is gone ended when last heard, not now")

        let failed = Transcript(folder, "failed")
        failed.prompt(noon, "clean the invoice table")
        failed.line("assistant", noon + 9, ["isApiErrorMessage": true, "message": ["role": "assistant", "stop_reason": "stop_sequence", "content": [["type": "text", "text": "limit"]]]])
        expect(lane(DayFold(failed.events())).requests.first?.outcome == .failed, "an API error fails the request")

        // Only what was added is read; a half line waits; a long file begins at the day asked for.
        let grow = DayTranscript(path: plain.url.path, since: 0)
        _ = grow.refresh()
        let whole = grow.bytesRead, count = grow.events.count
        let handle = try! FileHandle(forWritingTo: plain.url)
        _ = try? handle.seekToEnd()
        let next = Transcript(folder, "plain")
        next.prompt(noon + 2000, "check the export button")
        handle.write(next.data.prefix(60))
        expect(!grow.refresh() && grow.events.count == count, "half a line is not read")
        handle.write(next.data.dropFirst(60))
        try? handle.close()
        expect(grow.refresh() && grow.events.count == count + 1 && grow.bytesRead < whole + 2 * next.data.count, "only what was added is read")
        let long = Transcript(folder, "long")
        for i in 0..<9000 { long.prompt(day - 90_000 + Double(i) * 10, "old question about the table", ["pad": String(repeating: "x", count: 700)]) }
        for i in 0..<20 { long.prompt(day + Double(i) * 60, "new question about the menu", ["pad": String(repeating: "x", count: 700)]) }
        long.save()
        let late = DayTranscript(path: long.url.path, since: day)
        _ = late.refresh()
        expect(late.events.count == 20, "every event of the day is found")
        expect(late.bytesRead < long.data.count / 2, "the days before are not read through")

        // MARK: The log

        let root = base.appendingPathComponent("history", isDirectory: true)
        DispatchQueue.concurrentPerform(iterations: 40) { i in
            for j in 0..<25 { DayLog.append([DayEvent(.step, noon + Double(j), id: "s\(i)-\(j)", text: "Running tests", kind: .test, tool: "Bash")], chat: "many", root: root) }
        }
        let file = DayLog.file("many", day: DayLog.day(of: noon), root: root)
        var events = DayLog.parse((try? Data(contentsOf: file)) ?? Data())
        expect(Set(events.compactMap { $0.k == .step ? $0.id : nil }).count == 1000, "forty writers at once lose no line")
        func mode(_ url: URL) -> Int { ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int) ?? 0 }
        expect(mode(file) == 0o600 && mode(file.deletingLastPathComponent()) == 0o700 && mode(root) == 0o700, "readable by you only")
        let torn = try! FileHandle(forWritingTo: file)
        _ = try? torn.seekToEnd()
        torn.write(Data("\n{\"k\":\"s\",\"t\":17".utf8))
        try? torn.close()
        DayLog.append([DayEvent(.turnEnd, noon + 90, outcome: .finished)], chat: "many", root: root)
        events = DayLog.parse(try! Data(contentsOf: file))
        expect(events.last?.k == .turnEnd && events.filter { $0.k == .step }.count == 1000, "a line cut short by a crash spoils only itself")
        expect(!DayLog.append([DayEvent(.closed, noon)], chat: "unknown", onlyIfKnown: true, root: root), "closing a chat nobody used writes nothing")
        let link = DayLog.file("link", day: DayLog.day(of: noon), root: root)
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: base.appendingPathComponent("elsewhere"))
        expect(!DayLog.append([DayEvent(.closed, noon)], chat: "link", root: root), "a link is not followed")
        try? FileManager.default.removeItem(at: link)
        for back in 0..<12 { DayLog.append([DayEvent(.request, DayLog.startOfDay(noon, offset: Int32(-back)) + 100, id: "r", text: "Old one")], chat: "old", root: root) }
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("keep-me"), withIntermediateDirectories: true)
        DayLog.prune(now: noon, root: root)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        expect(left.count == DayLog.keepDays + 1 && left.contains("keep-me"), "old days go, nothing else does")

        // MARK: Both together

        let t = noon
        let log = [DayEvent(.header, t + 500, id: "x"), DayEvent(.request, t + 500, id: "r", text: "Export button"),
                   DayEvent(.step, t + 501, id: "b", text: "Running tests", kind: .test, tool: "Bash"),
                   DayEvent(.wait, t + 502, id: "w", text: "permission: Bash", tool: "Bash"),
                   DayEvent(.stepEnd, t + 560, id: "b", kind: .test, tool: "Bash", ran: t + 530, outcome: .finished),
                   DayEvent(.waitEnd, t + 560, text: "permission: Bash", tool: "Bash"),
                   DayEvent(.turnEnd, t + 570, outcome: .finished)]
        let same = [DayEvent(.request, t, id: "r0", text: "Search box"), DayEvent(.step, t + 1, id: "a", kind: .read, tool: "Read"), DayEvent(.stepEnd, t + 2, id: "a", kind: .read, tool: "Read", outcome: .finished),
                    DayEvent(.turnEnd, t + 3, outcome: .finished), DayEvent(.request, t + 500.02, id: "r1", text: "Export button"), DayEvent(.step, t + 501, id: "b", kind: .test, tool: "Bash"),
                    DayEvent(.wait, t + 501, id: "b", text: "permission: Bash", tool: "Bash"), DayEvent(.waitEnd, t + 530, id: "b"), DayEvent(.stepEnd, t + 560, id: "b", kind: .test, tool: "Bash", ran: t + 530, outcome: .finished),
                    DayEvent(.turnEnd, t + 569.9, outcome: .finished)]
        one = lane(DayFold(log: log, transcript: same))
        expect(one.requests.count == 2 && one.requests[1].steps.count == 1, "log and transcript tell of one request, not two")
        expect(one.requests.last?.waits == [DayWait(start: t + 502, end: t + 530, reason: "permission: Bash")], "the hook's wait stands, and ends when the call began to run")

        // The same prompt told of twice is one wait; two threads' waits are the time there was one.
        fold = DayFold([DayEvent(.header, t, id: "x"), DayEvent(.request, t, id: "r", text: "A b"), DayEvent(.wait, t + 5, text: "permission: Bash", tool: "Bash"), DayEvent(.wait, t + 5.3, text: "permission: Bash", tool: "Bash"),
                        DayEvent(.wait, t + 20, text: "permission: Edit", tool: "Edit", agent: "s"), DayEvent(.waitEnd, t + 30, text: "permission: Bash", tool: "Bash"), DayEvent(.waitEnd, t + 50, text: "permission: Edit", tool: "Edit", agent: "s"), DayEvent(.turnEnd, t + 60, outcome: .finished)])
        expect(lane(fold).requests.first?.waits == [DayWait(start: t + 5, end: t + 50, reason: "permission: Bash")], "waits that overlap are one")

        // Sleep: nine hours without a word are not work.
        fold = DayFold([DayEvent(.request, t, id: "r", text: "Night work"), DayEvent(.step, t + 5, id: "a", kind: .build, tool: "Bash"), DayEvent(.stepEnd, t + 9, id: "a", kind: .build, tool: "Bash", outcome: .finished), DayEvent(.turnEnd, t + 10, outcome: .finished),
                        DayEvent(.carryOn, t + 32_400), DayEvent(.step, t + 32_401, id: "b", kind: .test, tool: "Bash"), DayEvent(.stepEnd, t + 32_410, id: "b", kind: .test, tool: "Bash", outcome: .finished), DayEvent(.turnEnd, t + 32_411, outcome: .finished)])
        one = lane(fold)
        expect(one.requests.count == 2 && one.requests[0].end == t + 10 && one.requests[1].title == "Night work", "after the night it is a new bar with the same name")
        // Opened again after its process died without a word.
        fold = DayFold([DayEvent(.request, t, id: "r", text: "Night work"), DayEvent(.step, t + 5, id: "a", kind: .build, tool: "Bash"), DayEvent(.opened, t + 30_000), DayEvent(.request, t + 30_010, id: "r2", text: "Next thing"), DayEvent(.turnEnd, t + 30_020, outcome: .finished)])
        one = lane(fold)
        expect(one.requests.first.map { $0.end == t + 5 && $0.outcome == .stopped && $0.steps[0].end == t + 5 } == true, "a resumed chat's lost request ended when last heard")
        // Cursor tells of a tool once it is over; its waits are not known.
        fold = DayFold([DayEvent(.header, t, id: "x", tool: "cursor-agent"), DayEvent(.request, t, id: "r", text: "Menu page"), DayEvent(.stepEnd, t + 30, id: "a", text: "Reading the code", kind: .read, tool: "Read", ran: t + 20, outcome: .finished), DayEvent(.turnEnd, t + 31, outcome: .finished)])
        expect(lane(fold).requests.first?.steps == [DayStep(id: "a", phrase: "Reading the code", start: t + 20, end: t + 30, outcome: .finished)], "a step told of at its end alone has its true start")
        expect(fold.waitsSince == nil, "Cursor's waits are not called complete")

        // MARK: Joining

        var calls: [DayEvent] = [DayEvent(.request, t, id: "r", text: "Big job")]
        let kinds: [DayStepKind] = [.read, .edit, .test, .git, .build, .read, .edit, .lint]
        for i in 0..<240 {
            let at = t + 10 + Double(i) * 14
            calls.append(DayEvent(.step, at, id: "c\(i)", text: kinds[i / 3 % 8].phrase, kind: kinds[i / 3 % 8], tool: "Bash"))
            calls.append(DayEvent(.stepEnd, at + 12, id: "c\(i)", kind: kinds[i / 3 % 8], tool: "Bash", outcome: .finished))
        }
        calls.append(DayEvent(.turnEnd, t + 3500, outcome: .finished))
        one = lane(DayFold(calls))
        let steps = one.requests.first?.steps ?? []
        expect((3...6).contains(steps.count), "240 calls in an hour are 3 to 6 steps (\(steps.count))")
        expect(steps.first?.start == t + 10 && steps.last?.end == t + 10 + 239 * 14 + 12, "joined steps keep the true start and end")
        expect(zip(steps, steps.dropFirst()).allSatisfy { $0.end! <= $1.start }, "in order, none over another")
        calls.removeLast(2)
        one = lane(DayFold(calls), live: true, now: t + 3400)
        expect(one.requests.first?.steps.last?.end == nil && one.requests.first?.steps.last?.phrase == kinds[79 % 8].phrase, "what runs now keeps its own words")

        // MARK: Words

        let secrets = ["sk-ant-api03-AbCdEf", "hunter2", "/Users/me/x.swift", "ghp_AbCd1234", "eyJhbGciOi", "$HOME", "https://x.y/z?token=1", "me@x.com", "192.168.1.4", "Xk3Jq9ZpL"]
        for secret in secrets {
            for text in ["use password \(secret) to log in", "fix login with \(secret) on the screen", "\(secret)", "token \(secret) for the search page", "run `x \(secret)` on the search page"] {
                expect(DayWords.title(prompt: text)?.contains(secret) != true, "a title never holds \(secrets.firstIndex(of: secret)!)")
            }
            let step = DayWords.step(tool: "Bash", input: ["command": "frob \(secret)", "description": "Check \(secret) for the page"])
            expect(step.phrase?.contains(secret) != true, "a phrase never holds \(secrets.firstIndex(of: secret)!)")
        }
        for text in ["fix the search box on the home screen", "can you please look at the login page and tell me why it is slow", "ENG-1034 performance of the mobile app", "review PR 3403 for the visitor flow", "home screen ka search bar theek karo", "/code-review high"] {
            let words = DayWords.title(prompt: text)?.split(separator: " ").count ?? 0
            expect((2...4).contains(words), "2 to 4 words: \(text) (\(DayWords.title(prompt: text) ?? "none"))")
        }
        for text in ["ok", "haan karo", "yes go ahead", "", "```\nlet x = 1\n```", "??"] { expect(DayWords.title(prompt: text) == nil, "no title in \(text)") }
        let commands: [(String, String?)] = [("cd /x && swift test 2>&1 | tail -5", "Running tests"), ("npx tsc --noEmit", "Checking types"), ("git -C /x commit -m 'run the tests; build'", "Committing"), ("pnpm run build", "Building"),
                                             ("grep -rn foo . | head", "Reading the code"), ("FOO=1 timeout 60 npx jest a.test.ts", "Running tests"), ("frobnicate --all", nil), ("git push origin main", "Pushing the code"), ("cat <<EOF\ngit push\nEOF", "Reading the code")]
        for (command, phrase) in commands { expect(DayWords.step(tool: "Bash", input: ["command": command]).phrase == phrase, "phrase of \(command)") }
        expect(DayWords.step(tool: "Bash", input: ["command": "frob", "description": "Check weekly limits for Claude"]).phrase == "Checking weekly limits for Claude", "a plain description becomes a phrase")
        expect(DayWords.step(tool: "mcp__claude_ai_Google_Calendar__list", input: [:]).phrase == "Using Google Calendar" && DayWords.step(tool: "mcp__x9__y", input: [:]).phrase == "Using connected tools", "connectors by name when it is a word")

        // MARK: The store

        try? FileManager.default.removeItem(at: root)
        for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: old) }
        let night = DayLog.startOfDay(day, offset: 1)
        let past = Transcript(folder, "past")
        past.prompt(night - 600, "clean the invoice table")
        past.call(night - 590, "a", "Edit", ["file_path": "/x/a.swift"]); past.result(night + 30, "a")
        past.call(night + 40, "b", "Bash", ["command": "swift test"]); past.result(night + 90, "b")
        past.end(night + 100)
        past.save()
        let headless = Transcript(folder, "headless")
        headless.line("user", night + 5, ["entrypoint": "sdk-cli", "promptSource": "sdk", "message": ["role": "user", "content": "review the login flow"]])
        headless.end(night + 6); headless.save()
        let script = Transcript(folder, "script")
        script.line("user", night + 5, ["promptSource": "sdk", "message": ["role": "user", "content": "review the login flow"]])
        script.end(night + 6); script.save()
        for file in [past.url, headless.url, script.url] { try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: night + 100)], ofItemAtPath: file.path) }
        DayLog.append([DayEvent(.request, night - 60, id: "r", text: "Menu page", repo: "shop"), DayEvent(.step, night - 50, id: "s", text: "Building", kind: .build, tool: "Bash")], chat: "logged", source: "claude-vscode", root: root)
        DayLog.append([DayEvent(.stepEnd, night + 20, id: "s", kind: .build, tool: "Bash", outcome: .finished), DayEvent(.turnEnd, night + 25, outcome: .finished)], chat: "logged", source: "claude-vscode", root: root)
        DayLog.append([DayEvent(.hidden, night + 20)], chat: "review", root: root)
        DayLog.append([DayEvent(.request, night + 21, id: "r", text: "Menu page")], chat: "review", root: root)
        let store = DayHistoryStore(root: root, projects: projects, writes: true)
        store.updateNow([.init(id: "logged", name: "Shop menu", repository: "shop")], now: night + 200)
        var lanes = store.lanes(from: night, to: night + 200)
        expect(lanes.map(\.id) == ["past", "logged"], "the day's chats, oldest first; reviews and headless runs are not chats (\(lanes.map(\.id)))")
        expect(lanes.first.map { $0.requests.count == 1 && $0.requests[0].start == night - 600 && $0.requests[0].steps.count == 2 } == true, "a request over midnight keeps its true start")
        expect(lanes.last.map { $0.title == "Shop menu" && $0.repository == "shop" && $0.waitsAreComplete && $0.requests[0].start == night - 60 && $0.requests[0].steps[0].end == night + 20 } == true, "a logged chat over midnight is whole, waits too")
        expect(lanes.first?.waitsAreComplete == false, "a chat read from its transcript says its waits are not complete")
        expect(store.lanes(from: night + 150, to: night + 200).isEmpty, "nothing outside the window")
        // Its name stays when it is closed.
        store.updateNow([], now: night + 210)
        expect(store.lanes(from: night, to: night + 210).last?.title == "Shop menu", "a closed chat keeps its name")
        // Appended while running.
        DayLog.append([DayEvent(.request, night + 300, id: "r3", text: "Export button")], chat: "logged", root: root)
        store.updateNow([.init(id: "logged", isLive: true)], now: night + 301)
        lanes = store.lanes(from: night, to: night + 301)
        expect(lanes.last?.requests.count == 2 && lanes.last?.requests.last?.end == nil, "a new request shows at the next event")
        // An earlier day on demand, then the next midnight.
        _ = store.lanes(from: night - 86_000, to: night)
        store.updateNow([], now: night + 302)
        expect(store.lanes(from: night - 700, to: night - 500).map(\.id) == ["past"], "an earlier day is read when asked for")
        // A wait still open, and the word that something changed: once, and not when nothing did.
        DayLog.append([DayEvent(.wait, night + 303, text: "permission: Edit", tool: "Edit")], chat: "logged", root: root)
        MainActor.assumeIsolated {
            func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
            pump(0.1)
            let before = store.changes.revision
            store.update([.init(id: "logged", isLive: true)], now: night + 304)
            pump(0.3)
            let after = store.changes.revision
            store.update([.init(id: "logged", isLive: true)], now: night + 305)
            pump(0.3)
            expect(after == before + 1 && store.changes.revision == after, "a change is told once (\(before), \(after), \(store.changes.revision))")
        }
        let open = store.lanes(from: night, to: night + 305).last?.requests.last?.waits.last
        expect(open?.start == night + 303 && open?.end == nil, "a wait still open has no end")
        let quiet = DayHistoryStore(root: root, projects: nil, writes: false)
        quiet.updateNow([], now: night + 86_400 + 60)
        expect(quiet.lanes(from: night + 86_400, to: night + 86_460).isEmpty, "the next day begins empty")
        let clock = Date()
        for _ in 0..<1000 { _ = store.lanes(from: night, to: night + 302) }
        expect(Date().timeIntervalSince(clock) < 1, "a thousand reads take under a second")

        print(failures == 0 ? "day history self-check OK (\(checks) checks)" : "\(failures) of \(checks) checks failed")
        return failures == 0 ? 0 : 1
    }

    // MARK: This Mac's own day

    private static func bench(_ arguments: [String]) -> Int32 {
        let days = arguments.firstIndex(of: "--day-history-bench").flatMap { $0 + 1 < arguments.count ? Double(arguments[$0 + 1]) : nil } ?? 0
        let now = Date().timeIntervalSince1970, from = DayLog.startOfDay(now, offset: Int32(-days))
        // An empty log of its own, and nothing written.
        let store = DayHistoryStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("none-\(getpid())"),
                                    projects: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects"), writes: false)
        _ = store.lanes(from: from, to: now)
        var used = rusage()
        func cpu() -> Double { getrusage(RUSAGE_SELF, &used); return Double(used.ru_utime.tv_sec + used.ru_stime.tv_sec) + Double(used.ru_utime.tv_usec + used.ru_stime.tv_usec) / 1e6 }
        let c0 = cpu(), t0 = Date()
        store.updateNow([], now: now)
        let first = Date().timeIntervalSince(t0), c1 = cpu(), t1 = Date()
        store.updateNow([], now: now + 3)
        let second = Date().timeIntervalSince(t1), t2 = Date()
        let lanes = store.lanes(from: from, to: now)
        let read = Date().timeIntervalSince(t2)
        let requests = lanes.flatMap(\.requests), steps = requests.flatMap(\.steps), waits = requests.flatMap(\.waits)
        func ms(_ s: Double) -> String { String(format: "%.1f ms", s * 1000) }
        print("first read \(ms(first)) (CPU \(ms(c1 - c0))), next \(ms(second)), lanes() \(ms(read)), peak memory \(used.ru_maxrss / 1_048_576) MB")
        print("chats \(lanes.count), requests \(requests.count), steps \(steps.count), waits \(waits.count), open requests \(requests.filter { $0.end == nil }.count)")
        for outcome in [DayOutcome.finished, .failed, .stopped] { print("  \(outcome.rawValue): requests \(requests.filter { $0.outcome == outcome }.count), steps \(steps.filter { $0.outcome == outcome }.count)") }
        let withSteps = requests.filter { !$0.steps.isEmpty }
        let rate = withSteps.map { Double($0.steps.count) / max(1, (($0.end ?? now) - $0.start) / 3600) }.sorted()
        print("  no outcome: requests \(requests.filter { $0.outcome == nil }.count); steps an hour, median \(rate.isEmpty ? 0 : rate[rate.count / 2]), most \(rate.last ?? 0); steps without words \(steps.filter { $0.phrase == nil }.count)")
        print("  titles of 2 to 4 words: \(requests.filter { (2...4).contains($0.title.split(separator: " ").count) }.count) of \(requests.count); beginnings lost \(requests.filter { $0.title == "Earlier request" }.count)")
        return 0
    }
}
