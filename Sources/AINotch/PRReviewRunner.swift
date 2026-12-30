import Foundation
import ReviewCore

/// One headless review: `claude -p` with the review skill's text in the repository's clone, through
/// the user's own Claude login (the subscription CLI; an API key in the environment is removed,
/// so it never bills the API). The Bitbucket READ token reaches the child through its
/// environment only (`BB_API_TOKEN`, what the skill's curl calls use): it is never in the
/// arguments, a file or a log.
///
/// Permissions: no user, project or local settings are loaded (the user's own allow rules would
/// widen the run), `--permission-mode dontAsk` plus the allow-list in `ReviewCommand`. Anything
/// outside it is refused on the spot, with no prompt (and `AI_NOTCH_NO_APPROVALS=1` keeps the
/// notch's own approval prompt out of it). A review that needed a refused tool is marked failed
/// and names the tool, rather than carrying on half blind.
final class PRReviewRunner: @unchecked Sendable {
    struct Job: Sendable {
        var ref: PullRequestRef
        var head: String
        var repoPath: String
        var dir: URL
        var token: String
        /// A follow-up on new commits (one focused pass) instead of the full multi-lens review.
        var followUp: FollowUpJob? = nil
        /// A branch with no pull request yet.
        var branch: BranchTarget? = nil
        /// A read of the author's replies (one fresh read-only pass in the review's folder, output kept apart from the review's).
        var replyRead: ReplyReadJob? = nil
        /// Dev replay: extra prompt lines, and the worktree made at `head` before the run.
        var replayLines: [String] = []
        /// What the app read about a failed pipeline, for a full review: written as `ci-facts.json` and named in the prompt.
        var ciFacts: ReviewCIFacts? = nil
        /// The model the review or follow-up runs on (a read of replies has its own, in `replyRead`).
        var model: ReviewModel = .standard
        /// The engine the pass runs on; on Cursor `cursorModel` is the model id (a read of replies always runs on Claude).
        var engine: ReviewEngine = .claude
        var cursorModel: String = CursorModels.preferredDefault
    }

    struct ReplyReadJob: Sendable {
        var inputJSON: Data
        /// Haiku reads first; a disagreement is read again on Opus (ReplyReading).
        var model: String = ReviewModels.replies
    }

    /// What a follow-up pass is given: the commit the last review covered and the input file's content.
    struct FollowUpJob: Sendable {
        var baseHead: String
        var inputJSON: Data
        /// The input carries reply threads: the pass is asked to read them too.
        var readReplies = false
    }

    enum Outcome: Sendable {
        case finished(ReviewOutput)
        case failed(String)
        case cancelled
        case timedOut(StoppedRun)
    }

    /// A chunked review of a large pull request (100+ files) runs past half an hour.
    static let timeout: Double = 90 * 60
    static var timeoutOverride: Double? { ProcessInfo.processInfo.environment["CLAUDE_NOTCH_REVIEW_TIMEOUT"].flatMap(Double.init) }

    let lock = NSLock()
    var process: Process?
    var cancelled = false
    var timedOut = false

    func start(_ job: Job, done: @escaping @Sendable (Outcome) -> Void) {
        DispatchQueue.global(qos: .utility).async { [self] in done(run(job)) }
    }

    /// Dev only: the run, on this thread.
    func runSync(_ job: Job) -> Outcome { run(job) }

    func cancel() {
        lock.lock()
        cancelled = true
        let process = self.process
        lock.unlock()
        if let process, process.isRunning { stop(process) }
    }

    /// SIGTERM, then SIGKILL if it is still there 5 seconds later.
    func stop(_ process: Process) {
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if process.isRunning { kill(pid, SIGKILL) } }
    }

    /// One pass at a time per review folder and output file (a review or follow-up, a reply read): two runs writing
    /// the same `out.json` and `followup.json` would leave files of one run next to the verdict of the other.
    private static let busyLock = NSLock()
    nonisolated(unsafe) private static var busy: Set<String> = []

    static func claim(_ job: Job) -> String? {
        let key = job.dir.standardizedFileURL.path + (job.replyRead != nil ? "#reply" : "#run")
        busyLock.lock(); defer { busyLock.unlock() }
        return busy.insert(key).inserted ? key : nil
    }

    static func release(_ key: String) { busyLock.lock(); busy.remove(key); busyLock.unlock() }

    // MARK: Runs never left untracked

    private static let liveLock = NSLock()
    nonisolated(unsafe) private static var live: [Int32: Process] = [:]

    /// The processes of the passes running now (the notch lists their sessions under Reviewing only).
    static var livePIDs: Set<Int32> { liveLock.lock(); defer { liveLock.unlock() }; return Set(live.keys) }

    /// A started pass: listed for `stopAll`, and its mark written in the folder for the next launch's sweep.
    static func track(_ process: Process, marker: URL) {
        let pid = process.processIdentifier
        liveLock.lock(); live[pid] = process; liveLock.unlock()
        if let now = processInfo(pid) { RunMarker(pid: pid, started: now.started, path: now.path, owner: getpid()).write(to: marker) }
    }

    static func untrack(_ process: Process, marker: URL) {
        liveLock.lock(); live[process.processIdentifier] = nil; liveLock.unlock()
        try? FileManager.default.removeItem(at: marker)
    }

    /// The app is quitting: every pass it runs is stopped (SIGTERM, SIGKILL after `grace`), so none goes on untracked.
    /// The record stays "reviewing" in the ledger and is marked interrupted at the next launch, which may start it once more.
    static func stopAll(grace: Double = 2) {
        liveLock.lock(); let processes = Array(live.values); liveLock.unlock()
        let running = processes.filter(\.isRunning)
        guard !running.isEmpty else { return }
        running.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(grace)
        while running.contains(where: \.isRunning), Date() < deadline { usleep(50_000) }
        for process in running where process.isRunning { kill(process.processIdentifier, SIGKILL) }
        if !running.isEmpty { NotchLog.append("review: stopped \(running.count) pass\(running.count == 1 ? "" : "es") as the app quit") }
    }

    /// At launch: a pass left running by a copy of the app that quit or crashed (its mark in a review folder, the same
    /// process by pid, start time and executable) is stopped; a mark whose process is gone, or whose pid is now another
    /// process, is only removed. Returns the folders whose pass was stopped.
    @discardableResult
    static func sweepOrphans(base: URL, grace: Double = 5) -> [URL] {
        let fm = FileManager.default
        var stopped: [URL] = []
        for folder in (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] {
            for name in [RunMarker.fileName(reply: false), RunMarker.fileName(reply: true)] {
                let url = folder.appendingPathComponent(name)
                guard let mark = RunMarker.read(url) else { continue }
                let me = Bundle.main.executablePath.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
                let ownerRuns = mark.owner == getpid() || (processInfo(mark.owner)?.path).map { $0 == me } == true
                switch mark.verdict(live: processInfo(mark.pid), ownerRuns: ownerRuns) {
                case .tracked: continue
                case .gone, .notOurs: try? fm.removeItem(at: url)
                case .stop:
                    kill(mark.pid, SIGTERM)
                    let deadline = Date().addingTimeInterval(grace)
                    while mark.verdict(live: processInfo(mark.pid), ownerRuns: false) == .stop, Date() < deadline { usleep(50_000) }
                    if mark.verdict(live: processInfo(mark.pid), ownerRuns: false) == .stop { kill(mark.pid, SIGKILL) }
                    try? fm.removeItem(at: url)
                    stopped.append(folder)
                    NotchLog.append("review: stopped a pass left running in \(folder.lastPathComponent) (pid \(mark.pid))")
                }
            }
        }
        return stopped
    }

    /// The kernel's start time and executable of a process (nil: no such process).
    static func processInfo(_ pid: Int32) -> (started: Double, path: String)? {
        guard pid > 0 else { return nil }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let start = info.kp_proc.p_starttime
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return (Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000, String(cString: buffer))
    }

    private func run(_ job: Job) -> Outcome {
        if PRReviewStore.isDevRun, PRReviewStore.isRealFolder(job.dir) { return .failed("a dev run never writes in the real review folders") }
        let what = "\(Self.kind(job)) \(job.ref.repo)#\(job.ref.id) \(job.head.prefix(7))"
        guard let slot = Self.claim(job) else {
            NotchLog.append("review: not started \(what): a pass is already running for this commit")
            return .failed("a pass is already running for this commit")
        }
        defer { Self.release(slot) }
        NotchLog.append("review: start \(what)")
        let outcome = runClaimed(job)
        switch outcome {
        case .finished(let output) where output.isError: NotchLog.append("review: finished \(what) with an error result")
        case .finished: NotchLog.append("review: finished \(what)")
        case .failed(let message): NotchLog.append("review: failed \(what): \(message)")
        case .cancelled: NotchLog.append("review: cancelled \(what)")
        case .timedOut: NotchLog.append("review: timed out \(what)")
        }
        return outcome
    }

    static func kind(_ job: Job) -> String {
        job.replyRead != nil ? "reply read" : job.followUp != nil ? "follow-up" : job.branch != nil ? "branch review" : "full review"
    }

    // MARK: The checkout in a review folder, shared

    private static let worktreeLock = NSLock()
    nonisolated(unsafe) private static var worktreeUsers: [String: Int] = [:]
    nonisolated(unsafe) private static var worktreeRemove: Set<String> = []

    /// A pass or chat turn that may read `dir/wt` while it runs.
    static func useWorktree(_ dir: URL) {
        let key = dir.standardizedFileURL.path
        worktreeLock.lock(); worktreeUsers[key, default: 0] += 1; worktreeLock.unlock()
    }

    /// The pass is done with `dir/wt`; `remove`: it wants the checkout gone. It goes only when no other pass or chat turn
    /// still uses it (the last one out removes it).
    static func leaveWorktree(repo: String, dir: URL, remove: Bool) {
        let key = dir.standardizedFileURL.path
        worktreeLock.lock()
        let left = max((worktreeUsers[key] ?? 1) - 1, 0)
        worktreeUsers[key] = left == 0 ? nil : left
        if remove { worktreeRemove.insert(key) }
        let now = left == 0 && worktreeRemove.remove(key) != nil
        worktreeLock.unlock()
        if now { removeWorktree(repo: repo, dir: dir) }
    }

    /// Self-check only: a fake `claude` (a shell script) in place of the real one.
    nonisolated(unsafe) static var claudeForCheck: String?

    private func runClaimed(_ job: Job) -> Outcome {
        if job.engine == .cursor, job.replyRead == nil { return runCursor(job) }
        guard let claude = Self.claudeForCheck ?? UsageProbe.executable else { return .failed("claude is not installed") }
        let fm = FileManager.default
        try? fm.createDirectory(at: job.dir, withIntermediateDirectories: true)
        Self.installHelper()
        // An earlier run of this folder is kept in runs/<n>/ and cleared from the top level before the new one writes.
        if job.replyRead == nil { ReviewRuns.begin(job.dir) }
        let extra = job.replayLines + Self.writeFacts(job)
        let prefix = job.replyRead != nil ? "reply-" : ""
        let out = job.dir.appendingPathComponent(prefix + "out.json"), err = job.dir.appendingPathComponent(prefix + "err.log")
        fm.createFile(atPath: out.path, contents: nil)
        fm.createFile(atPath: err.path, contents: nil)
        guard let outHandle = try? FileHandle(forWritingTo: out), let errHandle = try? FileHandle(forWritingTo: err) else {
            return .failed("cannot write in \(job.dir.path)")
        }
        defer { try? outHandle.close(); try? errHandle.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: claude)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let names = ReviewNames.load()
        var madeWorktree = false
        // The checkout may be shared with a reply read or a chat turn in the same folder: the last one out removes it.
        Self.useWorktree(job.dir)
        defer { Self.leaveWorktree(repo: job.repoPath, dir: job.dir, remove: job.replyRead == nil || madeWorktree) }
        if let read = job.replyRead {
            do { try read.inputJSON.write(to: job.dir.appendingPathComponent("reply-input.json")) } catch { return .failed("cannot write in \(job.dir.path)") }
            madeWorktree = PRChatRunner.ensureWorktree(repo: job.repoPath, dir: job.dir, head: job.head)
            process.arguments = FollowUp.arguments(scratch: job.dir.path, hookCommand: Self.hookCommand(), prompt: ReplyRead.prompt(scratch: job.dir.path, head: job.head), model: read.model)
        } else if let followUp = job.followUp {
            switch Self.prepareFollowUp(job, followUp) {
            case .success(let prompt):
                process.arguments = FollowUp.arguments(scratch: job.dir.path, hookCommand: Self.hookCommand(), prompt: prompt, model: job.model.rawValue)
            case .failure(let failure):
                return .failed(failure.message)
            }
        } else {
            guard let skill = try? String(contentsOfFile: home + "/.claude/skills/\(names.skill)/SKILL.md", encoding: .utf8) else {
                return .failed("the \(names.skill) skill is not installed (Setup, Pull requests)")
            }
            let agents = [names.lens, names.verifier].compactMap { try? String(contentsOfFile: home + "/.claude/agents/\($0).md", encoding: .utf8) }
            guard agents.count == 2 else { return .failed("the \(names.lens) or \(names.verifier) agent is missing (Setup, Pull requests)") }
            if job.branch != nil { _ = PRChatRunner.ensureWorktree(repo: job.repoPath, dir: job.dir, head: job.branch!.head) }
            if !job.replayLines.isEmpty { _ = PRChatRunner.ensureWorktree(repo: job.repoPath, dir: job.dir, head: job.head) }
            process.arguments = ReviewCommand.arguments(prNumber: job.ref.id, scratch: job.dir.path, skill: skill, agentsJSON: ReviewAgents.json(files: agents), hookCommand: Self.hookCommand(), skillName: names.skill, branch: job.branch, extra: extra, model: job.model)
        }
        process.currentDirectoryURL = URL(fileURLWithPath: job.repoPath, isDirectory: true)
        var env = Self.environment(token: job.token, dir: job.dir.path, title: "PR review #\(job.ref.id) · \(job.ref.repo)")
        // Only a full review has subagents: the pick is forced onto them there (Opus sets nothing).
        ReviewModel.apply(job.replyRead == nil && job.followUp == nil ? job.model : nil, to: &env)
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outHandle
        process.standardError = errHandle

        lock.lock()
        if cancelled { lock.unlock(); return .cancelled }
        do { try process.run() } catch { lock.unlock(); return .failed("could not start claude") }
        self.process = process
        lock.unlock()
        // Tracked while it runs: stopped when the app quits, and found by its mark if the app crashed.
        let marker = job.dir.appendingPathComponent(RunMarker.fileName(reply: job.replyRead != nil))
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
        let data = (try? Data(contentsOf: out)) ?? Data()
        guard let output = ReviewOutput.parse(data) else {
            return .failed(process.terminationStatus == 0 ? "claude's answer could not be read" : "claude stopped (exit \(process.terminationStatus))")
        }
        return .finished(output)
    }

    /// For each base commit: is it an ancestor of `head`? Reads git only (a fetch when a commit is missing). A base the clone
    /// still lacks was rewritten away (false); when `head` itself cannot be found nothing is known (no entry).
    nonisolated static func ancestry(repo: String, bases: [String], head: String) -> [String: Bool] {
        func git(_ args: [String], timeout: Double = 60) -> ProcessResult? { Git.run(repo, args, timeout: timeout) }
        func has(_ sha: String) -> Bool { git(["cat-file", "-e", sha + "^{commit}"])?.status == 0 }
        if !has(head) || bases.contains(where: { !has($0) }) { _ = git(["fetch", "--quiet", "origin"], timeout: 180) }
        guard has(head) else { return [:] }
        var out: [String: Bool] = [:]
        for base in bases {
            guard has(base) else { out[base] = false; continue }
            // 0: an ancestor, 1: not one; anything else says nothing.
            if let status = git(["merge-base", "--is-ancestor", base, head])?.status, status == 0 || status == 1 { out[base] = status == 0 }
        }
        return out
    }

    /// The follow-up's files in the review folder (input, diff of the new commits, the checkout at the new head)
    /// and its prompt. Reads git only; a diff over 200 KB is split into parts, none cut; merge commits that brought the target in are left out.
    static func prepareFollowUp(_ job: Job, _ followUp: FollowUpJob) -> Result<String, FailText> {
        let repo = job.repoPath
        func git(_ args: [String], timeout: Double = 60) -> ProcessResult? { Git.run(repo, args, timeout: timeout) }
        func has(_ sha: String) -> Bool { git(["cat-file", "-e", sha + "^{commit}"])?.status == 0 }
        if !has(followUp.baseHead) || !has(job.head) { _ = git(["fetch", "--quiet", "origin"], timeout: 180) }
        guard has(job.head) else { return .failure(FailText("the new commit is not in the local clone")) }
        let range = has(followUp.baseHead) ? "\(followUp.baseHead)..\(job.head)" : "\(job.head)~1..\(job.head)"
        // Merge commits that brought the target branch in are not the author's work: only the commits on the
        // branch's own line count, so the pass is not shown (or blamed for) what came in from the target.
        let merges = Int(String(data: git(["rev-list", "--merges", "--count", range])?.output ?? Data(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        var diff = Data()
        // A git step that fails stops the follow-up with that reason: an empty or partial diff would read as "nothing changed".
        let diffFailed = FailText("the diff of the new commits could not be read (git failed)")
        if merges > 0 {
            guard let list = git(["rev-list", "--reverse", "--no-merges", "--first-parent", range]), list.status == 0 else { return .failure(diffFailed) }
            let own = String(data: list.output, encoding: .utf8)?.split(separator: "\n").map(String.init) ?? []
            for sha in own {
                guard let shown = git(["show", "--no-color", "--stat", "-p", "--format=commit %h %s", sha], timeout: 60), shown.status == 0 else { return .failure(diffFailed) }
                diff.append(shown.output)
            }
        } else {
            guard let made = git(["diff", "--no-color", "--stat", "-p", range], timeout: 120), made.status == 0 else { return .failure(diffFailed) }
            diff = made.output
        }
        // Over the size limit: split into parts, each read; never cut.
        let parts = DiffSplit.parts(diff)
        let names = DiffSplit.names(count: parts.count)
        let fm = FileManager.default
        for old in (try? fm.contentsOfDirectory(atPath: job.dir.path)) ?? [] where old.hasPrefix("followup") && old.hasSuffix(".diff") {
            try? fm.removeItem(at: job.dir.appendingPathComponent(old))
        }
        try? fm.removeItem(at: job.dir.appendingPathComponent("followup.json"))
        do {
            for (name, part) in zip(names, parts) { try part.write(to: job.dir.appendingPathComponent(name)) }
            try followUp.inputJSON.write(to: job.dir.appendingPathComponent("followup-input.json"))
        } catch { return .failure(FailText("cannot write in \(job.dir.path)")) }
        guard Self.checkout(repo: repo, dir: job.dir, head: job.head) else {
            return .failure(FailText("the checkout at the new commit could not be made (git worktree failed)"))
        }
        return .success(FollowUp.prompt(scratch: job.dir.path, previousHead: followUp.baseHead, newHead: job.head, diffParts: names, mergesSkipped: merges, readReplies: followUp.readReplies))
    }

    struct FailText: Error { var message: String; init(_ message: String) { self.message = message } }

    /// The child's environment: ours without API keys, a PATH that finds git and curl, the
    /// read token, and the markers the hook looks for.
    /// The hook beside this app's executable (the installed one when run from a build folder).
    static func hookCommand() -> String? {
        let beside = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("ai-notch-hook").path
        let installed = NSHomeDirectory() + "/Applications/AINotch.app/Contents/MacOS/ai-notch-hook"
        return [beside, installed].compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func environment(token: String, dir: String = "", title: String = "PR review") -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN"] { env[key] = nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        env["BB_API_TOKEN"] = token
        env["AI_NOTCH_REVIEW_DIR"] = dir
        env["AI_NOTCH_NO_APPROVALS"] = "1"
        env["AI_NOTCH_REVIEW"] = "1"
        env["AI_NOTCH_REVIEW_TITLE"] = title
        return env
    }

    /// Writes the pipeline facts of a full review; returns the prompt line that names them (none without facts).
    static func writeFacts(_ job: Job) -> [String] {
        guard job.followUp == nil, job.replyRead == nil, let data = job.ciFacts?.json else { return [] }
        let file = job.dir.appendingPathComponent(ReviewCIFacts.fileName)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return [] }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return [ReviewCIFacts.promptLine(scratch: job.dir.path)]
    }

    /// The GET-only Bitbucket helper the review (and its chat) reads the API with.
    static func installHelper() {
        let fm = FileManager.default
        let helper = URL(fileURLWithPath: ReviewCommand.bbGetPath(home: NSHomeDirectory()))
        try? fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? ReviewCommand.bbGetScript.write(to: helper, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
    }

    /// The read-only checkout at `head` in `dir/wt`: a good one from an earlier pass is kept, anything else there is
    /// replaced. False when git cannot make it (the pass must not run without the code).
    static func checkout(repo: String, dir: URL, head: String) -> Bool {
        let worktree = dir.appendingPathComponent("wt")
        if FileManager.default.fileExists(atPath: worktree.path) {
            let at = Git.run(worktree.path, ["rev-parse", "HEAD"], timeout: 30)
            let sha = String(data: at?.output ?? Data(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if at?.status == 0, !sha.isEmpty, sha.hasPrefix(head) || head.hasPrefix(sha) { return true }
            removeWorktree(repo: repo, dir: dir)
            if FileManager.default.fileExists(atPath: worktree.path) {
                // Not a worktree git knows (a stray file or folder): only a plain file or an empty folder is cleared.
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: worktree.path, isDirectory: &isDir)
                let empty = isDir.boolValue && ((try? FileManager.default.contentsOfDirectory(atPath: worktree.path))?.isEmpty ?? false)
                guard !isDir.boolValue || empty else { return false }
                try? FileManager.default.removeItem(at: worktree)
            }
        }
        return PRChatRunner.ensureWorktree(repo: repo, dir: dir, head: head)
    }

    /// The skill's scratch worktree, when a stop or a crash left it behind.
    static func removeWorktree(repo: String, dir: URL) {
        let worktree = dir.appendingPathComponent("wt").path
        guard FileManager.default.fileExists(atPath: worktree) else { return }
        Git.run(repo, ["worktree", "remove", "--force", worktree], timeout: 30)
        Git.run(repo, ["worktree", "prune"], timeout: 30)
    }
}
