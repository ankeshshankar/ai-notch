import Foundation
import ReviewCore

/// A review or follow-up on the Cursor agent. Same folder, same output files and same one-at-a-time slot as the Claude
/// path; what differs is the process (`cursor-agent -p … --output-format stream-json`, no `--force`) and where its limits
/// come from: a runner folder inside this run's scratch folder (the shell allow-list, the guard hook, the agents), never
/// the repository, the worktree or the user's `~/.cursor`. A refused call (the guard, the allow-list) is recorded, not
/// worked around. The stream is kept in `cursor-stream.jsonl`; `out.json` is written from its result line so the rest of
/// the app reads one shape.
extension PRReviewRunner {
    func runCursor(_ job: Job) -> Outcome {
        guard let tool = CursorTool.executable else { return .failed("cursor-agent is not installed") }
        if let refusal = CursorRunner.approval(configData: try? Data(contentsOf: CursorRunner.globalConfigURL())).refusal { return .failed(refusal) }
        guard let node = CursorTool.node else { return .failed("node is not installed (the review guard needs it)") }
        let fm = FileManager.default
        try? fm.createDirectory(at: job.dir, withIntermediateDirectories: true)
        Self.installHelper()
        ReviewRuns.begin(job.dir)
        let extra = job.replayLines + Self.writeFacts(job)
        let home = NSHomeDirectory()
        let names = ReviewNames.load()
        let scratch = job.dir.path
        let skillDir = home + "/.claude/skills/" + names.skill
        let bbget = ReviewCommand.bbGetPath(home: home)
        let out = job.dir.appendingPathComponent("out.json")
        let stream = job.dir.appendingPathComponent(CursorRunner.streamFile)
        let errors = job.dir.appendingPathComponent("cursor-stream.err")
        for url in [stream, errors, job.dir.appendingPathComponent(CursorRunner.eventsFile)] { fm.createFile(atPath: url.path, contents: nil) }
        try? fm.removeItem(at: out)
        fm.createFile(atPath: job.dir.appendingPathComponent("err.log").path, contents: nil)
        guard let streamHandle = try? FileHandle(forWritingTo: stream), let errHandle = try? FileHandle(forWritingTo: errors) else {
            return .failed("cannot write in \(scratch)")
        }
        defer { try? streamHandle.close(); try? errHandle.close() }

        Self.useWorktree(job.dir)
        defer { Self.leaveWorktree(repo: job.repoPath, dir: job.dir, remove: true) }
        let prompt: String
        if let followUp = job.followUp {
            switch Self.prepareFollowUp(job, followUp) {
            case .success(let text): prompt = text + "\n" + CursorRunner.engineNote
            case .failure(let failure): return .failed(failure.message)
            }
        } else {
            guard let skill = try? String(contentsOfFile: skillDir + "/SKILL.md", encoding: .utf8) else {
                return .failed("the \(names.skill) skill is not installed (Setup, Pull requests)")
            }
            if job.branch != nil { _ = PRChatRunner.ensureWorktree(repo: job.repoPath, dir: job.dir, head: job.branch!.head) }
            if !job.replayLines.isEmpty { _ = PRChatRunner.ensureWorktree(repo: job.repoPath, dir: job.dir, head: job.head) }
            prompt = CursorRunner.prompt(prNumber: job.ref.id, scratch: scratch, skill: skill, bbget: bbget, branch: job.branch, extra: extra)
        }
        let agentFiles = [names.lens, names.verifier].compactMap { try? String(contentsOfFile: home + "/.claude/agents/\($0).md", encoding: .utf8) }
        let plan = CursorRunner.Plan(scratch: scratch, repo: job.repoPath, skillDir: skillDir, home: home, node: node, bbget: bbget, model: job.cursorModel, agentFiles: agentFiles)
        guard CursorRunner.write(plan) else { return .failed("cannot write the Cursor runner folder in \(scratch)") }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = CursorRunner.arguments(model: job.cursorModel, scratch: scratch, repo: job.repoPath, skillDir: skillDir, prompt: prompt)
        process.currentDirectoryURL = URL(fileURLWithPath: CursorRunner.runner(scratch: scratch), isDirectory: true)
        process.environment = CursorRunner.environment(base: Self.environment(token: job.token, dir: scratch, title: "PR review #\(job.ref.id) · \(job.ref.repo)"))
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = streamHandle
        process.standardError = errHandle

        lock.lock()
        if cancelled { lock.unlock(); return .cancelled }
        do { try process.run() } catch { lock.unlock(); return .failed("could not start cursor-agent") }
        self.process = process
        lock.unlock()
        let marker = job.dir.appendingPathComponent(RunMarker.fileName(reply: false))
        Self.track(process, marker: marker)
        defer { Self.untrack(process, marker: marker) }

        let limit = Self.timeoutOverride ?? Self.timeout
        let startedAt = Date()
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self, process.isRunning else { return }
            self.lock.lock(); self.timedOut = true; self.lock.unlock()
            self.stop(process)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: watchdog)
        process.waitUntilExit()
        watchdog.cancel()

        lock.lock()
        let wasCancelled = cancelled, wasTimedOut = timedOut
        lock.unlock()
        if wasCancelled { return .cancelled }
        if wasTimedOut {
            let stopped = StoppedRun(files: StoppedRun.present(in: job.dir), elapsed: Date().timeIntervalSince(startedAt), limit: limit)
            stopped.record(in: out)
            return .timedOut(stopped)
        }
        let events = (try? Data(contentsOf: job.dir.appendingPathComponent(CursorRunner.eventsFile))) ?? Data()
        guard let output = CursorStream.output(stream: (try? Data(contentsOf: stream)) ?? Data(), events: events) else {
            let said = CursorStream.failure(stderr: String(decoding: (try? Data(contentsOf: errors)) ?? Data(), as: UTF8.self))
            return .failed(said ?? (process.terminationStatus == 0 ? "cursor-agent's answer could not be read" : "cursor-agent stopped (exit \(process.terminationStatus))"))
        }
        let object: [String: Any] = ["result": output.text, "is_error": output.isError, "duration_ms": (output.durationSeconds ?? 0) * 1000,
                                     "engine": "cursor"]
        if let data = try? JSONSerialization.data(withJSONObject: object) { try? data.write(to: out) }
        return .finished(output)
    }
}
