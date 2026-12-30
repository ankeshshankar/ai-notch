import AppKit
import Combine
import NotchCore
import ReviewCore

// The agents started for a failed pipeline. A start opens a terminal window with a normal Claude Code chat, whose first
// message is the text the user saw: it asks for permission like every chat, so its questions reach the notch's own
// approval card. Nothing here answers, pushes, or passes an option that skips a question. The chat's id is chosen here, so
// the app follows it in the session files the hooks write.

/// One agent started for one failed pull request.
struct FailureRun: Codable, Equatable, Identifiable {
    /// How it ended the last time it stopped.
    struct End: Codable, Equatable {
        enum Kind: String, Codable { case finished, closed }
        var kind: Kind, at: Double
        /// Files that differ from the start, those it committed included. Nil: git did not answer.
        var files: Int?
        var pushed = false
        /// The first line of its last message.
        var said: String?
    }
    /// The chat's id.
    var id: String
    var pr: String, commit: String?, branch: String, folder: String, model: String, startedAt: Double
    /// What was checked out at the start, and the files that already differed then.
    var base: String?, before: [String: String] = [:]
    var pid: Int32, pidStart: Double
    var transcript: String?
    var end: End?
}

/// What one press of "Start agent" asks for.
struct FailureOrder: Equatable, Sendable {
    var pr: String, repoKey: String, branch: String, commit: String?
    var folder: String, copy: AgentCopy?
    /// The folder's own unsaved changes, or its older commit, were shown and accepted.
    var accepted: AgentFolder.Fit = .ready
    var model: String, text: String
}

enum FailureStart: Equatable {
    case started
    /// The folder is no longer what the sheet showed.
    case changed
    case failed(Problem)
    /// A start for it runs already, or an agent is at work.
    case busy

    struct Problem: Equatable {
        var title: String, line: String, offersTerminal = false
        /// The separate copy was made before it failed.
        var copy: String?
    }
}

/// The three things outside the app a start needs, so a check can put a stub in their place.
struct FailureLauncher: Sendable {
    var claude: @Sendable () -> String?
    var signedIn: @Sendable (String) async -> Bool
    /// Runs the script in a window of its own.
    var open: @Sendable (URL) async -> Bool
    var wait: Double = 20

    /// Any run with an option (a check, a render, a preview) is not the app: it never starts a real agent and never
    /// touches the real list of runs.
    static let isDevRun = CommandLine.arguments.dropFirst().contains { $0.hasPrefix("--") }

    static let real = FailureLauncher(
        claude: { isDevRun ? nil : UsageProbe.executable },
        signedIn: { await FailureGit.run($0, ["auth", "status"], in: nil, seconds: 15) != nil },
        open: { file in
            guard !isDevRun, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return false }
            let how = NSWorkspace.OpenConfiguration()
            how.activates = true
            return (try? await NSWorkspace.shared.open([file], withApplicationAt: app, configuration: how)) != nil
        })

    @MainActor static func openTerminal() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// Git's answers about the folders of one repository. Reads only, but for the copy the user asked for.
enum FailureGit {
    /// The output, or nil when it failed or took too long.
    static func run(_ tool: String, _ arguments: [String], in folder: String?, seconds: Double) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), out = Pipe()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                if let folder { process.currentDirectoryURL = URL(fileURLWithPath: folder, isDirectory: true) }
                let own = ProcessInfo.processInfo.environment
                var env = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin", "GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0", "GIT_SSH_COMMAND": "ssh -o BatchMode=yes"]
                for key in ["USER", "TMPDIR", "SSH_AUTH_SOCK"] { env[key] = own[key] }
                process.environment = env
                process.standardInput = FileHandle.nullDevice; process.standardOutput = out; process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return continuation.resume(returning: nil) }
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { if process.isRunning { process.terminate() } }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: process.terminationReason == .exit && process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil)
            }
        }
    }

    static func git(_ folder: String, _ arguments: [String], seconds: Double = 6) async -> String? {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        return await run("/usr/bin/git", ["-C", folder] + arguments, in: nil, seconds: seconds)
    }

    static func folder(_ path: String, repoKey: String, commit: String?) async -> AgentFolder {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else { return AgentFolder(path: path, exists: false) }
        async let status = git(path, ["status", "--porcelain=v2", "--branch"], seconds: 20)
        async let remotes = git(path, ["config", "--get-regexp", #"^remote\..*\.url$"#])
        let state = await status.map(GitStatusParse.parse), repo = await remotes.flatMap(GitRemote.repo(fromConfig:))
        guard let state, repo?.lowercased() == repoKey.lowercased() else { return AgentFolder(path: path, isRepository: false) }
        let has = if let commit { FailureBrief.isCommit(commit) ? await git(path, ["merge-base", "--is-ancestor", commit, "HEAD"]) != nil : false } else { true }
        return AgentFolder(path: path, branch: state.branch, unsaved: state.changed, hasCommit: has)
    }

    /// The checkouts of one clone: folder and branch, the clone itself first.
    static func checkouts(_ path: String) async -> [(path: String, branch: String?)] {
        guard let text = await git(path, ["worktree", "list", "--porcelain"]) else { return [] }
        return checkouts(from: text)
    }
    static func checkouts(from text: String) -> [(path: String, branch: String?)] {
        text.components(separatedBy: "\n\n").compactMap { part in
            let lines = part.split(separator: "\n")
            guard let path = lines.first(where: { $0.hasPrefix("worktree ") }), !lines.contains(where: { $0 == "bare" || $0.hasPrefix("prunable") }) else { return nil }
            return (String(path.dropFirst(9)), lines.first { $0.hasPrefix("branch refs/heads/") }.map { String($0.dropFirst(18)) })
        }
    }

    /// The separate copy for this pull request, as it would be made now.
    static func plan(_ folder: String, branch: String, commit: String?) async -> AgentCopy? {
        guard let commit, FailureBrief.isCommit(commit) else { return nil }
        let all = await checkouts(folder)
        guard let main = all.first?.path, let names = await git(folder, ["for-each-ref", "--format=%(refname:short)", "refs/heads"]) else { return nil }
        let branches = Set(names.split(separator: "\n").map(String.init))
        let state: AgentCopy.Branch
        if all.contains(where: { $0.branch == branch }) { state = .open }
        else if !branches.contains(branch) { state = .none }
        else { state = .free(hasCommit: await git(folder, ["merge-base", "--is-ancestor", commit, "refs/heads/" + branch]) != nil) }
        return AgentCopy.plan(main: main, branch: branch, commit: commit, state: state, isTaken: { FileManager.default.fileExists(atPath: $0) }, hasBranch: branches.contains)
    }

    /// Nil when it is made, else why not.
    static func make(_ copy: AgentCopy, from folder: String, branch: String, commit: String) async -> String? {
        if await git(folder, ["cat-file", "-e", commit + "^{commit}"]) == nil {
            _ = await git(folder, ["fetch", "--no-tags", "origin", "refs/heads/" + branch], seconds: 90)
            guard await git(folder, ["cat-file", "-e", commit + "^{commit}"]) != nil else { return "The failed commit is not on this Mac, and Bitbucket did not send it." }
        }
        return await git(folder, copy.arguments, seconds: 180) == nil ? "Git could not make the separate copy." : nil
    }

    /// The files that differ from the last commit, each with a mark that moves when it is written again.
    static func dirty(_ folder: String) async -> [String: String]? {
        guard let text = await git(folder, ["status", "--porcelain=v1", "-z", "--untracked-files=all", "--no-renames"], seconds: 20) else { return nil }
        var out: [String: String] = [:]
        for part in text.split(separator: "\0").prefix(5000) where part.count > 3 {
            let name = String(part.dropFirst(3)), kind = String(part.prefix(2))
            let info = try? FileManager.default.attributesOfItem(atPath: folder + "/" + name)
            out[name] = "\(kind) \(info?[.size] as? Int ?? -1) \((info?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        }
        return out
    }

    /// What changed in the folder since the start: files, and whether its commits are on the server.
    static func since(_ run: FailureRun) async -> (files: Int, pushed: Bool)? {
        guard let now = await dirty(run.folder) else { return nil }
        var names = Set(now.filter { run.before[$0.key] != $0.value }.map(\.key))
        // A file that differed at the start and no longer does was changed too.
        names.formUnion(run.before.keys.filter { now[$0] == nil })
        guard let base = run.base, let head = await git(run.folder, ["rev-parse", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines), head != base else { return (names.count, false) }
        if let text = await git(run.folder, ["diff", "--name-only", "-z", "--no-renames", base, "HEAD"]) { names.formUnion(text.split(separator: "\0").map(String.init)) }
        let here = await git(run.folder, ["rev-list", "--count", base + "..HEAD", "--not", "--remotes"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (names.count, here == "0" && now.allSatisfy { run.before[$0.key] == $0.value })
    }
}

@MainActor
final class FailureAgents: ObservableObject {
    static let shared = FailureAgents(root: (FailureLauncher.isDevRun ? FileManager.default.temporaryDirectory.appendingPathComponent("ai-notch-dev", isDirectory: true) : NotchPaths.sessions.deletingLastPathComponent())
        .appendingPathComponent("failure-agents", isDirectory: true), launcher: .real)

    /// The newest start of each pull request.
    @Published private(set) var runs: [String: FailureRun] = [:]
    @Published private(set) var starting: Set<String> = []
    /// Draws the page again when a chat it follows did something.
    @Published private(set) var beat = 0
    /// The text as the user changed it, by pull request and commit.
    var drafts: [String: String] = [:]
    /// Copies made for a start that did not come about.
    private var made: Set<AgentCopy> = []
    private var seen: [String: SessionState] = [:]

    private let root: URL
    let launcher: FailureLauncher
    private weak var sessions: SessionStore?
    private var cancellables = Set<AnyCancellable>()
    private var finishing: Set<String> = []
    private var file: URL { root.appendingPathComponent("runs.json") }

    init(root: URL, launcher: FailureLauncher) {
        self.root = root; self.launcher = launcher
        if let data = try? Data(contentsOf: file), let held = try? JSONDecoder().decode([String: FailureRun].self, from: data) { runs = held }
        prune()
    }

    /// Follows the chats of the runs. Nothing is read while none is open.
    func attach(_ store: SessionStore?) {
        guard let store, sessions !== store else { return }
        sessions = store
        cancellables.removeAll()
        store.dashChanges.sink { [weak self] in MainActor.assumeIsolated { self?.follow() } }.store(in: &cancellables)
        store.approvals.$pending.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.follow(); if self?.runs.isEmpty == false { self?.beat += 1 } } }.store(in: &cancellables)
        follow()
    }

    // MARK: What the page asks

    func session(_ run: FailureRun) -> SessionState? { sessions?.sessions.first { $0.id == run.id } }
    func ask(_ run: FailureRun) -> AgentsAsk? {
        guard let sessions else { return nil }
        return AgentsAsk.all(pending: sessions.approvals.pending, sessions: sessions.sessions, waiting: sessions.shown, title: sessions.title(of:)).first { $0.session == run.id }
    }
    nonisolated static func isAlive(_ run: FailureRun) -> Bool {
        guard let info = PRReviewRunner.processInfo(run.pid) else { return false }
        return abs(info.started - run.pidStart) < 2
    }

    /// The agent's line on the page: nil when there is none for this commit and none at work.
    func line(pr: String, commit: String?, now: Double) -> FailureLine? {
        if starting.contains(pr) { return .starting }
        guard let run = runs[pr] else { return nil }
        let line = FailureLine.make(run, session: session(run), ask: ask(run), alive: Self.isAlive(run), now: now)
        return line.isAtWork || run.commit == commit ? line : nil
    }
    func isBusy(_ pr: String) -> Bool { starting.contains(pr) || line(pr: pr, commit: nil, now: Date().timeIntervalSince1970)?.isAtWork == true }

    // MARK: Start

    /// One start per press: the pull request is taken before anything is awaited.
    func start(_ order: FailureOrder) async -> FailureStart {
        guard !isBusy(order.pr) else { return .busy }
        starting.insert(order.pr)
        defer { starting.remove(order.pr) }
        let answer = await launch(order)
        let word = switch answer { case .started: "started"; case .changed: "the folder changed"; case .busy: "busy"; case .failed(let why): "failed, \(why.title)" }
        NotchLog.append("failure agent: \(order.pr) \(word)")
        return answer
    }

    private func launch(_ order: FailureOrder) async -> FailureStart {
        guard let text = AgentScript.message(order.text) else { return .failed(.init(title: "The text is empty or too long", line: "The agent needs something to work on.")) }
        guard let claude = launcher.claude() else { return .failed(.init(title: "Claude Code was not found on this Mac", line: "Install it, then try again.")) }
        // The folder may have changed since the sheet looked: it is read again right before the start.
        let folder = await FailureGit.folder(order.folder, repoKey: order.repoKey, commit: order.commit)
        guard folder.exists, folder.isRepository else { return .changed }
        if order.copy == nil {
            let fit = folder.fit(for: order.branch)
            guard fit == .ready || fit == order.accepted else { return .changed }
        } else if let copy = order.copy, made.contains(copy) {
            // Made by a start that failed afterwards: it is used as it is.
        } else if let commit = order.commit, await FailureGit.plan(order.folder, branch: order.branch, commit: commit) != order.copy { return .changed }
        guard await launcher.signedIn(claude) else { return .failed(.init(title: "Claude Code is signed out on this Mac", line: "Sign in in a terminal window, then try again.", offersTerminal: true)) }

        var place = order.folder
        if let copy = order.copy, let commit = order.commit {
            if !made.contains(copy), let why = await FailureGit.make(copy, from: order.folder, branch: order.branch, commit: commit) { return .failed(.init(title: "The separate copy was not made", line: why)) }
            place = copy.path; made.insert(copy)
        }
        func failed(_ title: String, _ line: String) -> FailureStart { .failed(.init(title: title, line: line, copy: order.copy?.path)) }

        let base = await FailureGit.git(place, ["rev-parse", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines), before = await FailureGit.dirty(place) ?? [:]
        let id = UUID().uuidString.lowercased(), home = root.appendingPathComponent(id, isDirectory: true)
        let script = AgentScript(home: home.path, folder: place, claude: claude, model: order.model, session: id)
        let command = home.appendingPathComponent(AgentScript.file), started = home.appendingPathComponent(AgentScript.started)
        guard Self.write(text, home.appendingPathComponent(AgentScript.text), 0o600), Self.write(script.script, command, 0o700) else { return failed("The start could not be prepared", "This Mac did not let the app write its own file.") }
        guard await launcher.open(command) else { try? FileManager.default.removeItem(at: home); return failed("No terminal window opened", "Open Terminal once, then try again.") }

        var until = Date().addingTimeInterval(launcher.wait), hasClaim = false
        while true {
            if let pid = (try? String(contentsOf: started, encoding: .utf8)).flatMap({ Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) {
                let info = PRReviewRunner.processInfo(pid)
                runs[order.pr] = FailureRun(id: id, pr: order.pr, commit: order.commit, branch: order.copy?.branch ?? order.branch, folder: place, model: order.model,
                                            startedAt: Date().timeIntervalSince1970, base: base, before: before, pid: pid, pidStart: info?.started ?? 0)
                save()
                if let copy = order.copy { made.remove(copy) }
                drafts = drafts.filter { !$0.key.hasPrefix(order.pr + " ") }
                return .started
            }
            if FileManager.default.fileExists(atPath: home.appendingPathComponent(AgentScript.ended).path) { return failed("The folder could not be opened", "The terminal window says why.") }
            if Date() > until {
                // Taking the start's own folder makes sure the script can't begin after this.
                if hasClaim || mkdir(home.appendingPathComponent(AgentScript.taken).path, 0o700) == 0 { return failed("The terminal window did not start it", "It gave no answer in time.") }
                hasClaim = true; until = Date().addingTimeInterval(5)
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    private static func write(_ text: String, _ url: URL, _ mode: Int) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return fm.createFile(atPath: url.path, contents: Data(text.utf8), attributes: [.posixPermissions: mode])
    }

    // MARK: Follow

    /// Reads each open run once: where its chat stands, and, when it stopped, what it did.
    func follow() {
        guard !runs.isEmpty else { return }
        var moved = false
        for (pr, run) in runs {
            let chat = session(run)
            if let path = chat?.transcriptPath, path != run.transcript { runs[pr]?.transcript = path; save() }
            if chat != seen[pr] { seen[pr] = chat; moved = true }
            if let chat {
                if FailureLine.hasStopped(chat), !chat.isFailed, let at = chat.finishedAt, at > run.end?.at ?? 0 { finish(pr, run, at) }
            } else if run.end == nil, !Self.isAlive(run) { finish(pr, run, nil); moved = true }
        }
        if moved { beat += 1 }
    }

    /// `at`: when its turn ended. Nil: its window is closed, and its log says whether it had finished.
    private func finish(_ pr: String, _ run: FailureRun, _ at: Double?) {
        guard finishing.insert(run.id).inserted else { return }
        Task {
            defer { finishing.remove(run.id) }
            // The log's last lines are written just after the hook speaks.
            try? await Task.sleep(for: .milliseconds(600))
            let path = runs[pr]?.transcript ?? Self.transcript(run.id)
            let told = await Task.detached(priority: .utility) { () -> (at: Double?, said: String?) in
                guard let path else { return (nil, nil) }
                let log = AgentLog(path: path, isChat: true)
                _ = log.refresh()
                return (log.history.ended, log.history.result)
            }.value
            let did = await FailureGit.since(run)
            guard runs[pr]?.id == run.id else { return }
            let done = at ?? (told.said == nil ? nil : told.at)
            runs[pr]?.end = .init(kind: done == nil ? .closed : .finished, at: done ?? Date().timeIntervalSince1970, files: did?.files, pushed: did?.pushed ?? false, said: told.said.map { Redact.mask($0) })
            if at == nil { try? FileManager.default.removeItem(at: root.appendingPathComponent(run.id, isDirectory: true)) }
            save()
        }
    }

    /// Claude Code names a chat's log after its id.
    private static func transcript(_ id: String) -> String? {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
        return folders.lazy.map { $0.appendingPathComponent(id + ".jsonl").path }.first { FileManager.default.fileExists(atPath: $0) }
    }

    private func save() { if let data = try? JSONEncoder().encode(runs) { _ = Self.write(String(decoding: data, as: UTF8.self), file, 0o600) } }

    /// Two weeks are kept; a start's own folder goes with it.
    private func prune() {
        let old = Date().timeIntervalSince1970 - 14 * 86400
        runs = runs.filter { $0.value.startedAt > old || Self.isAlive($0.value) }
        let kept = Set(runs.values.map(\.id))
        for url in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where UUID(uuidString: url.lastPathComponent) != nil && !kept.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
