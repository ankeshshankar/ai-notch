import Combine
import Foundation

// `AINotch --perf-selfcheck`: the speed work's pure parts on made-up inputs: the shared process
// table (one read serves callers inside its age, a failed read is not kept), the ledger's write
// gap, a saved mute, the log's rotation, Expo's tool run without npx. No UI, no network. Exits 1 on any failure.

enum PerfSelfCheck {
    static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--perf-selfcheck") else { return }
        exit(run())
    }

    static func run() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ condition: Bool, _ what: String) {
            checks += 1
            if !condition { failures += 1; print("FAIL \(what)") }
        }

        // The shared process table.
        ProcessList.resetShared()
        let entry = ProcEntry(pid: 1, ppid: 0, pgid: 1, uid: 0, tty: nil, start: 1, comm: "launchd", path: "")
        var reads = 0
        let reader: () -> [ProcEntry]? = { reads += 1; return [entry] }
        expect(ProcessList.sharedTable(maxAge: 2.5, now: 100, read: reader)?.count == 1 && reads == 1, "first call reads")
        expect(ProcessList.sharedTable(maxAge: 2.5, now: 101, read: reader) != nil && reads == 1, "a call inside the age shares the read")
        expect(ProcessList.sharedTable(maxAge: 1.5, now: 101.6, read: reader) != nil && reads == 2, "a stricter caller reads again")
        expect(ProcessList.sharedTable(maxAge: 2.5, now: 102.5, read: reader) != nil && reads == 2, "and its read serves the others")
        expect(ProcessList.sharedTable(maxAge: 2.5, now: 110, read: reader) != nil && reads == 3, "an old read is not reused")
        var failedReads = 0
        expect(ProcessList.sharedTable(maxAge: 0, now: 120, read: { failedReads += 1; return nil }) == nil && failedReads == 1, "a failed read says nil")
        expect(ProcessList.sharedTable(maxAge: 2.5, now: 120.5, read: reader) != nil && reads == 4, "a failed read is not kept")
        ProcessList.resetShared()

        // The ledger is written at most every gap while it changes, at once the first time.
        let t = Date(timeIntervalSince1970: 10_000)
        expect(!UsageScanner.shouldWrite(unsavedSince: nil, lastWrite: .distantPast, now: t), "nothing changed: no write")
        expect(UsageScanner.shouldWrite(unsavedSince: t, lastWrite: .distantPast, now: t), "first change: written at once")
        expect(!UsageScanner.shouldWrite(unsavedSince: t, lastWrite: t.addingTimeInterval(-30), now: t), "30 s after a write: held")
        expect(UsageScanner.shouldWrite(unsavedSince: t, lastWrite: t.addingTimeInterval(-UsageScanner.minWriteGap), now: t), "a full gap after a write: written")
        var lastWrite = Date.distantPast, writes = 0
        for second in stride(from: 0.0, to: 1500, by: 15) where UsageScanner.shouldWrite(unsavedSince: t, lastWrite: lastWrite, now: t.addingTimeInterval(second)) {
            lastWrite = t.addingTimeInterval(second); writes += 1
        }
        expect(writes == 3, "25 minutes of constant change: 3 writes (\(writes))")

        // A repository muted in an older version stays muted, and what else that version saved is kept.
        let older: [String: Any] = ["scope": "mine", "muted": ["acme/quiet"], "pinned": ["bb:acme/app#1"], "branch": "main"]
        let prefs = PipelinePrefs(saved: older)
        let again = prefs.saved(over: older)
        expect(prefs.muted == ["acme/quiet"] && again["pinned"] as? [String] == ["bb:acme/app#1"] && again["branch"] as? String == "main",
               "older saved choices are read, and written back whole")
        expect(PipelinePrefs(saved: nil) == PipelinePrefs() && PipelinePrefs().muted.isEmpty, "nothing saved: nothing is muted")
        let now = Date().timeIntervalSince1970
        func pipeline(_ repo: String, _ number: Int, _ creator: String) -> PipelineRun {
            PipelineRun(uuid: "\(repo)\(number)", ref: PipelineRef(workspace: "acme", repo: repo, number: number), state: .running, selectorKey: "branches:main", creator: creator, createdAt: now - 60)
        }
        var runs = BitbucketSnapshot()
        runs.runs = [pipeline("app", 1, "Me"), pipeline("quiet", 2, "Me"), pipeline("app", 3, "Someone")]
        runs.owner = BitbucketOwner(name: "Me", how: "a check")
        MainActor.assumeIsolated {
            let muted = BuildStore.sample(runs, prefs: prefs), open = BuildStore.sample(runs, prefs: PipelinePrefs())
            expect(muted.rows.map(\.title) == ["app #1"] && muted.rowsAnyScope.count == 2 && !muted.workRuns(now: now).contains { $0.repo == "acme/quiet" },
                   "a muted repository's runs show nowhere (\(muted.rows.map(\.title)))")
            expect(open.rows.count == 2 && open.rowsAnyScope.count == 3 && open.workRuns(now: now).contains { $0.repo == "acme/quiet" }, "the same runs show when it is not muted")
        }

        // The log rotates at its size, keeping one previous file.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ai-notch-log-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let savedURL = NotchLog.url, savedMax = NotchLog.maxBytes
        NotchLog.url = dir.appendingPathComponent("notch.log")
        NotchLog.maxBytes = 400
        let previous = NotchLog.url.appendingPathExtension("1")
        for i in 0..<5 { NotchLog.append("line \(i) " + String(repeating: "x", count: 60)) }
        expect(!FileManager.default.fileExists(atPath: previous.path), "under the size: no rotation")
        for i in 5..<12 { NotchLog.append("line \(i) " + String(repeating: "x", count: 60)) }
        let current = (try? String(contentsOf: NotchLog.url, encoding: .utf8)) ?? ""
        let old = (try? String(contentsOf: previous, encoding: .utf8)) ?? ""
        expect(old.contains("line "), "rotated into .1")
        expect(current.contains("line 11") && !current.contains("line 0 "), "the new file starts fresh and keeps writing")
        for i in 12..<40 { NotchLog.append("line \(i) " + String(repeating: "x", count: 60)) }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()) ?? []
        expect(files == ["notch.log", "notch.log.1"], "only one previous file is kept")
        expect(!((try? String(contentsOf: previous, encoding: .utf8)) ?? "").contains("line 0 "), "the oldest lines are gone")
        NotchLog.url = savedURL
        NotchLog.maxBytes = savedMax
        try? FileManager.default.removeItem(at: dir)

        // Expo's tool: the copy npx installed is run directly, npx itself only when that copy is missing or broken.
        let tools = FileManager.default.temporaryDirectory.appendingPathComponent("ai-notch-observe-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        func tool(_ name: String, _ body: String) -> String {
            let path = tools.appendingPathComponent(name).path
            FileManager.default.createFile(atPath: path, contents: Data("#!/bin/sh\n\(body)\n".utf8), attributes: [.posixPermissions: 0o755])
            return path
        }
        let npx = tool("npx", "echo \"npx $*\""), good = tool("eas", "echo \"eas $*\""), refused = tool("eas-refused", "echo 'Not signed in' >&2; exit 1")
        let broken = tool("eas-broken", "echo \"Error: Cannot find module 'x'\" >&2; exit 1")
        func observe(npx: String?, direct: String?) -> String? {
            let reader = EASObserve.Reader(project: "p1", npx: npx, direct: direct, environment: ["PATH": "/usr/bin:/bin"], folder: tools)
            let done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var out: Data?
            Thread.detachNewThread { out = reader.read("observe:versions", days: 3, ["--environment", "production"]); done.signal() }
            done.wait()
            return out.map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .newlines) }
        }
        let asked = "observe:versions --project-id p1 --days 3 --json --non-interactive --environment production"
        expect(observe(npx: npx, direct: good) == "eas \(asked)", "the installed tool is run directly")
        expect(observe(npx: npx, direct: nil) == "npx -y eas-cli@27.11.0 \(asked)", "none installed: npx runs it, with the same words")
        expect(observe(npx: npx, direct: broken) == "npx -y eas-cli@27.11.0 \(asked)", "a broken copy: npx repairs it")
        expect(observe(npx: npx, direct: refused) == nil, "a refused read is a failed read: not asked twice")
        expect(observe(npx: nil, direct: good) == "eas \(asked)" && observe(npx: nil, direct: broken) == nil && observe(npx: nil, direct: nil) == nil, "no npx")
        try? FileManager.default.removeItem(at: tools)

        // The dashboard's reads: none while its window is covered, one at the moment it is seen again.
        MainActor.assumeIsolated {
            var count = 0
            let visible = CurrentValueSubject<Bool, Never>(false)
            let poll = SeenPoll(every: 0.2) { count += 1 }
            poll.open(while: visible)
            expect(count == 0 && !poll.isRunning, "opened but not seen yet: nothing is read")
            visible.send(true); visible.send(true)
            expect(count == 1 && poll.isRunning, "seen: read at once, and only once (\(count))")
            RunLoop.main.run(until: Date().addingTimeInterval(0.7))
            expect(count >= 3, "and again at its pace (\(count))")
            visible.send(false)
            let covered = count
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            expect(count == covered && !poll.isRunning, "covered: nothing is read")
            visible.send(true)
            expect(count == covered + 1 && poll.isRunning, "seen again: one read at once")
            poll.close(); visible.send(false); visible.send(true)
            expect(count == covered + 1 && !poll.isRunning, "closed: it stays quiet")
        }

        print("perf selfcheck: \(checks - failures)/\(checks)")
        return failures == 0 ? 0 : 1
    }
}
