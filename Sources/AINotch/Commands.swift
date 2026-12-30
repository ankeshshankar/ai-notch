import AppKit
import Darwin
import Foundation
import DashCore
import NotchCore
import SwiftUI

/// The commands running in the background: what agents started (Claude Code's Bash and Monitor
/// commands, a watched agent's shells) and what has been running a while in your terminals (dev
/// servers, watch builds). Each with its folder, time, CPU, memory and the ports it listens on,
/// and Stop (SIGTERM to it and everything under it, SIGKILL 4 s later for what is left).
/// Scanned off the main thread every 3 s while the panel is open, every 10 s otherwise.
@MainActor
final class CommandsStore: ObservableObject {
    static let shared = CommandsStore()

    struct Command: Identifiable, Equatable, Sendable {
        /// Pid and start: the process the row saw, never a later one with its number.
        var id: String
        var pid: Int32
        var start: Double
        var text: String
        /// The chat that started it, or the app it runs in for a terminal's own.
        var owner: String
        var sessionId: String?
        var fromAgent: Bool
        var cwd: String?
        var cpu: Double
        var memory: UInt64
        var ports: [Int]
        /// One plain line for what it does (Claude's own description of the call, else a known tool); nil when unknown.
        var plain: String? = nil
    }

    /// One background task of a chat (a shell, a monitor or a background agent), as the transcript tells it.
    struct TaskRow: Identifiable, Equatable, Sendable {
        /// Session and task id.
        var id: String
        var taskId: String
        var sessionId: String
        var owner: String
        var kind: BackgroundKind
        /// Claude's description of the call, cleaned; nil when it gave none.
        var plain: String?
        /// The command, masked; nil for an agent.
        var command: String?
        var start: Double
        var end: BackgroundEnd?
        var endedAt: Double?
        /// The process writing its output (shells and monitors), when one is found; Stop needs it.
        var pid: Int32?
        var pidStart: Double?
        var ports: [Int] = []
        /// The subagent that started it; nil for the chat itself.
        var agent: String?

        var isRunning: Bool { end == nil }
        /// Stop works on what has a process of its own.
        var canStop: Bool { isRunning && kind != .agent && pid != nil }
    }

    @Published private(set) var commands: [Command] = []
    @Published private(set) var tasks: [TaskRow] = []
    /// Stopping: SIGTERM sent, SIGKILL due.
    @Published private(set) var stopping: Set<String> = []

    private let scanner = CommandScanner()
    private var agents: [CommandScanner.Agent] = []
    private var timer: Timer?
    private var panelOpen = false
    private var lastScan: Double = 0

    static let enabledKey = "commands.watch"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 0.2
    }

    /// The agents whose children are theirs: their pid, row and chat title.
    func setAgents(_ list: [CommandScanner.Agent]) { agents = list }

    func setPanelOpen(_ open: Bool) {
        panelOpen = open
        if open { lastScan = 0 }
    }

    private func tick() {
        let now = Date().timeIntervalSince1970
        guard now - lastScan >= (panelOpen ? 3 : 10) else { return }
        lastScan = now
        // Nothing here notifies: no scan while the screen is locked.
        if BuildPolling.isScreenLocked { return }
        guard Self.isEnabled else {
            if !commands.isEmpty { commands = [] }
            if !tasks.isEmpty { tasks = [] }
            return
        }
        let agents = self.agents
        let scanner = self.scanner
        DispatchQueue.global(qos: .utility).async {
            let result = scanner.scan(agents: agents)
            Task { @MainActor in
                let found = result.commands
                if found != self.commands { self.commands = found }
                if result.tasks != self.tasks { self.tasks = result.tasks }
                let live = Set(found.map(\.id) + result.tasks.map(\.id))
                if !self.stopping.isSubset(of: live) { self.stopping = self.stopping.intersection(live) }
            }
        }
    }

    func stop(_ command: Command) { stop(id: command.id, pid: command.pid, start: command.start) }

    func stop(_ task: TaskRow) {
        guard let pid = task.pid, let start = task.pidStart else { return }
        stop(id: task.id, pid: pid, start: start)
    }

    private func stop(id: String, pid: Int32, start: Double) {
        stopping.insert(id)
        DispatchQueue.global(qos: .userInitiated).async {
            let tree = CommandScanner.tree(of: pid, start: start)
            for target in tree { kill(target, SIGTERM) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 4) {
                for target in tree where ProcessList.entry(target) != nil { kill(target, SIGKILL) }
            }
        }
        lastScan = 0
    }

    func open(port: Int) {
        SafeLink.open(URL(string: "http://localhost:\(port)"), for: .localhost)
    }

    /// The tasks of one chat that still run, by type; nil when the transcript showed it none at all
    /// (then the Stop event's `backgroundTasks` is the count).
    func counts(for session: String) -> BackgroundTasks.Counts? {
        let mine = tasks.filter { $0.sessionId == session }
        guard !mine.isEmpty else { return nil }
        var c = BackgroundTasks.Counts()
        for task in mine where task.isRunning {
            switch task.kind { case .shell: c.shells += 1; case .monitor: c.monitors += 1; case .agent: c.agents += 1 }
        }
        return c
    }

    /// The running tasks' texts for a tooltip: Claude's line, else the masked command.
    func texts(for session: String) -> [String] {
        tasks.filter { $0.sessionId == session && $0.isRunning }.map { $0.plain ?? $0.command ?? "Background task" }
    }

    /// The tasks by session, for `AgentTree.attach`.
    var agentTasks: [String: [AgentTask]] {
        Dictionary(grouping: tasks, by: \.sessionId).mapValues { rows in
            rows.map { AgentTask(id: $0.taskId, kind: $0.kind, title: $0.plain ?? $0.command ?? "Background task", start: $0.start, end: $0.end, endedAt: $0.endedAt, agent: $0.agent) }
        }
    }

    /// What the session row and the closed strip show: the typed count, else the Stop event's.
    func runningCount(for session: SessionState) -> Int {
        counts(for: session.id)?.total ?? session.backgroundTasks
    }

    /// Running tasks over all chats the app watches (the closed strip's chip), else the Stop events' counts.
    func runningTotal(sessions: [SessionState]) -> Int {
        sessions.reduce(0) { $0 + runningCount(for: $1) }
    }
}

/// The scan itself, off the main thread. Arguments are read once per process.
final class CommandScanner: @unchecked Sendable {
    struct Agent: Sendable {
        var pid: Int32
        var sessionId: String
        var title: String
        var notes: [CommandNote] = []
        var transcriptPath: String? = nil
    }

    private let lock = NSLock()
    private var argCache: [String: [String]] = [:]
    private var samples: [String: (cpu: UInt64, at: Double)] = [:]
    /// Processes an agent's command started (the command and everything under it), by pid and
    /// start: one still running once its agent or its shell has gone stays listed, as left by it.
    private var started: [String: (text: String?, owner: String, session: String?)] = [:]

    static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish"]
    /// Interactive programs and agents in a terminal: what you use there, not what runs on its own.
    static let interactive: Set<String> = [
        "vim", "nvim", "vi", "nano", "emacs", "less", "more", "man", "top", "htop", "btop", "ssh", "mosh",
        "tmux", "screen", "login", "sudo", "su", "claude", "codex", "gemini", "aider", "goose", "amp",
        "cursor-agent", "copilot", "opencode", "qwen", "droid", "crush", "lazygit", "tig", "k9s", "ipython",
        "psql", "mysql", "sqlite3", "redis-cli", "watch", "tail", "ai-notch-hook",
    ]
    /// A terminal's command counts once it has run this long.
    static let terminalAge: Double = 60
    /// An agent's command counts once it has run this long (short calls come and go).
    static let agentAge: Double = 5

    struct Scan: Sendable {
        var commands: [CommandsStore.Command] = []
        var tasks: [CommandsStore.TaskRow] = []
    }

    func scan(agents: [Agent]) -> Scan {
        guard let table = ProcessList.sharedTable(maxAge: 2.5) else { return Scan() }
        let now = Date().timeIntervalSince1970
        let me = getuid()
        let byPid = Dictionary(table.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var children: [Int32: [Int32]] = [:]
        for entry in table { children[entry.ppid, default: []].append(entry.pid) }
        let agentByPid = Dictionary(agents.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })

        lock.lock()
        defer { lock.unlock() }
        var seen = Set<String>()
        func args(_ entry: ProcEntry) -> [String] {
            let key = "\(entry.pid)-\(entry.start)"
            seen.insert(key)
            if let cached = argCache[key] { return cached }
            let read = ProcessList.arguments(of: entry.pid) ?? []
            argCache[key] = read
            return read
        }
        func below(_ pid: Int32) -> [Int32] {
            var out: [Int32] = []
            var stack = children[pid] ?? []
            while let next = stack.popLast(), out.count < 300 {
                out.append(next)
                stack += children[next] ?? []
            }
            return out
        }

        var found: [(entry: ProcEntry, text: String, owner: String, session: String?, fromAgent: Bool, plain: String?)] = []
        var transcripts: [String: TranscriptInfo] = [:]
        for agent in agents where transcripts[agent.sessionId] == nil { transcripts[agent.sessionId] = transcriptInfo(agent.transcriptPath) }
        logs = logs.filter { logsUsed.contains($0.key) }
        logsUsed = []
        let notesBySession = Dictionary(agents.map { ($0.sessionId, $0.notes + (transcripts[$0.sessionId]?.notes ?? [])) }, uniquingKeysWith: { first, _ in first })
        // An agent's commands: the shells it runs them in (`zsh -c …`), straight under it.
        for agent in agents {
            for pid in children[agent.pid] ?? [] {
                guard let entry = byPid[pid], entry.uid == me, Self.shells.contains(entry.comm),
                      now - entry.start >= Self.agentAge else { continue }
                let argv = args(entry)
                guard let index = argv.firstIndex(where: { $0 == "-c" || $0 == "-lc" || $0 == "-cl" }) else { continue }
                let script = argv[(index + 1)...].drop { $0.hasPrefix("-") }.joined(separator: " ")
                let text = Self.command(from: script)
                if text.contains("ai-notch-hook") || text.isEmpty { continue }
                found.append((entry, text, agent.title, agent.sessionId, true,
                              CommandPlain.lookup(command: text, in: notesBySession[agent.sessionId]) ?? CommandPlain.known(argv: text.split(separator: " ").map(String.init), folder: nil)))
                started["\(entry.pid)-\(entry.start)"] = (text, agent.title, agent.sessionId)
                for pid in below(entry.pid) {
                    guard let child = byPid[pid] else { continue }
                    let key = "\(child.pid)-\(child.start)"
                    if started[key] == nil { started[key] = (nil, agent.title, agent.sessionId) }
                }
            }
        }
        // Left running: what an agent's command started, now on its own (its agent or its shell
        // gone, so it hangs off launchd), listed under the agent that started it.
        let listed = Set(found.map { $0.entry.pid })
        for entry in table where entry.uid == me && entry.ppid == 1 && !listed.contains(entry.pid) {
            guard let origin = started["\(entry.pid)-\(entry.start)"] else { continue }
            let text = origin.text ?? args(entry).map(Self.shortArg).joined(separator: " ")
            let note = origin.text.flatMap { t in origin.session.flatMap { CommandPlain.lookup(command: t, in: notesBySession[$0]) } }
            found.append((entry, text.isEmpty ? entry.comm : text, origin.owner + " (ended)", origin.session, true,
                          note ?? CommandPlain.known(argv: args(entry), folder: ProcessList.cwd(of: entry.pid).map { ($0 as NSString).lastPathComponent })))
        }
        let alive = Set(table.map { "\($0.pid)-\($0.start)" })
        started = started.filter { alive.contains($0.key) }
        // Your terminals' own: a process under an interactive shell (one without -c) that holds a
        // terminal, has run a minute, and is not an editor, a pager or an agent.
        for entry in table where entry.uid == me && entry.tty != nil {
            guard let parent = byPid[entry.ppid], Self.shells.contains(parent.comm),
                  !Self.shells.contains(entry.comm), !Self.interactive.contains(entry.comm),
                  now - entry.start >= Self.terminalAge, agentByPid[entry.pid] == nil else { continue }
            let parentArgs = args(parent)
            if parentArgs.dropFirst().contains(where: { $0.hasPrefix("-c") }) { continue }
            // Under an agent: already listed, or one of its own.
            var up = parent.ppid
            var underAgent = false
            for _ in 0..<12 where up > 1 {
                if agentByPid[up] != nil { underAgent = true; break }
                up = byPid[up]?.ppid ?? 0
            }
            if underAgent { continue }
            let argv = args(entry)
            // A bare REPL (node, python with nothing after) is yours to use, not a command.
            if argv.count <= 1, ["node", "python", "python3", "bun", "deno", "ruby", "irb"].contains(entry.comm) { continue }
            let text = argv.isEmpty ? entry.comm : argv.map(Self.shortArg).joined(separator: " ")
            found.append((entry, text, Self.hostName(of: entry, byPid: byPid), nil, false,
                          CommandPlain.known(argv: argv, folder: ProcessList.cwd(of: entry.pid).map { ($0 as NSString).lastPathComponent })))
        }

        // Background tasks, from each chat's transcript; a shell's or monitor's process is the one under the
        // chat that holds the task's output file open. Those processes are the task's, not separate commands.
        var taskRows: [CommandsStore.TaskRow] = []
        var taskPids = Set<Int32>()
        for agent in agents {
            let tasks = BackgroundTasks.visible(BackgroundTasks.resolved(transcripts[agent.sessionId]?.tasks ?? [], now: now), now: now)
            let descendants = below(agent.pid)
            for task in tasks {
                if task.isRunning, !BackgroundTasks.mayRun(task, chatStart: byPid[agent.pid]?.start, hasProcess: nil, now: now) { continue }
                var row = CommandsStore.TaskRow(id: agent.sessionId + "|" + task.id, taskId: task.id, sessionId: agent.sessionId, owner: agent.title, kind: task.kind,
                                                plain: task.plain, command: task.command.map(Self.maskedCommand),
                                                start: task.startedAt, end: task.end, endedAt: task.endedAt, agent: task.agent)
                if row.plain == nil, let command = task.command {
                    row.plain = CommandPlain.known(argv: command.split(separator: " ").map(String.init), folder: nil)
                }
                if task.kind != .agent, task.isRunning {
                    let found = holder(of: task, in: descendants, byPid: byPid, children: children, now: now)
                    if let entry = found {
                        let key = "\(entry.pid)-\(entry.start)"
                        taskHolders[agent.sessionId + "|" + task.id] = key
                        if task.isRunning {
                            row.pid = entry.pid; row.pidStart = entry.start
                            let tree = [entry.pid] + below(entry.pid)
                            var ports = Set<Int>()
                            for pid in tree { for socket in ProcessList.tcpSockets(of: pid) where socket.listening && socket.localPort > 0 { ports.insert(socket.localPort) } }
                            row.ports = ports.sorted()
                            // The process and the shells above it up to the chat.
                            var up = entry.pid
                            for _ in 0..<12 where up > 1 && up != agent.pid { taskPids.insert(up); up = byPid[up]?.ppid ?? 0 }
                        }
                    } else if row.end == nil, let key = taskHolders[agent.sessionId + "|" + task.id], !isAlive(key, table) {
                        // It had a process and the process is gone: it ended, as far as the transcript will say later.
                        let first = goneAt[agent.sessionId + "|" + task.id] ?? now
                        goneAt[agent.sessionId + "|" + task.id] = first
                        row.end = .completed; row.endedAt = first
                    } else if row.end == nil, !BackgroundTasks.mayRun(task, chatStart: nil, hasProcess: lookedAtAll ? false : nil, now: now) {
                        // Nothing runs it and no record says how it ended.
                        continue
                    }
                }
                if row.end != nil, now - (row.endedAt ?? now) >= BackgroundTasks.keepFinished { continue }
                taskRows.append(row)
            }
        }
        let liveTaskIds = Set(taskRows.map(\.id))
        taskHolders = taskHolders.filter { liveTaskIds.contains($0.key) }
        goneAt = goneAt.filter { liveTaskIds.contains($0.key) }
        found.removeAll { taskPids.contains($0.entry.pid) }

        var out: [CommandsStore.Command] = []
        var live = Set<String>()
        for item in found {
            let entry = item.entry
            let key = "\(entry.pid)-\(entry.start)"
            live.insert(key)
            let tree = [entry.pid] + below(entry.pid)
            var cpuNanos: UInt64 = 0
            var memory: UInt64 = 0
            var ports = Set<Int>()
            for pid in tree {
                if let usage = ProcessList.usage(of: pid) {
                    cpuNanos &+= usage.cpuNanos
                    memory &+= usage.footprint
                }
                for socket in ProcessList.tcpSockets(of: pid) where socket.listening && socket.localPort > 0 { ports.insert(socket.localPort) }
            }
            var share = 0.0
            if let previous = samples[key], now > previous.at, cpuNanos >= previous.cpu {
                share = Double(cpuNanos - previous.cpu) / 1e9 / (now - previous.at)
            }
            samples[key] = (cpuNanos, now)
            out.append(.init(id: key, pid: entry.pid, start: entry.start, text: String(Redact.mask(item.text).prefix(300)), owner: item.owner,
                             sessionId: item.session, fromAgent: item.fromAgent, cwd: ProcessList.cwd(of: entry.pid),
                             cpu: share, memory: memory, ports: ports.sorted(), plain: item.plain))
        }
        samples = samples.filter { live.contains($0.key) }
        argCache = argCache.filter { seen.contains($0.key) }
        // The agents' first, then by how long they have run.
        return Scan(commands: out.sorted { ($0.fromAgent ? 0 : 1, $0.start) < ($1.fromAgent ? 0 : 1, $1.start) },
                    tasks: taskRows.sorted { $0.start < $1.start })
    }

    /// A task's command as shown (row, tooltip, Stop label): normalized, masked, cut.
    static func maskedCommand(_ command: String) -> String { String(Redact.mask(CommandPlain.normalize(command)).prefix(300)) }

    /// Task id (with its session) to the process it was last seen in, and when it was first found gone.
    private var taskHolders: [String: String] = [:]
    private var goneAt: [String: Double] = [:]
    /// Processes already looked at for a task's output file, so a long-running one is read once.
    private var notHolders = Set<String>()
    private var holderCache: [String: (pid: Int32, start: Double)] = [:]

    /// The last `holder` call looked at every process it could be.
    private var lookedAtAll = true

    private func isAlive(_ key: String, _ table: [ProcEntry]) -> Bool {
        table.contains { "\($0.pid)-\($0.start)" == key }
    }

    /// The process under the chat holding the task's output file (`tasks/<id>.output`) open: the topmost
    /// one when several do. The chat's own process is never one (only what runs under it is looked at).
    private func holder(of task: ChatBackgroundTask, in descendants: [Int32], byPid: [Int32: ProcEntry], children: [Int32: [Int32]], now: Double) -> ProcEntry? {
        let suffix = "/tasks/" + task.id + ".output"
        if let cached = holderCache[task.id], let entry = byPid[cached.pid], entry.start == cached.start { return entry }
        holderCache[task.id] = nil
        var holders: [ProcEntry] = []
        var looked = 0
        lookedAtAll = true
        for pid in descendants {
            guard let entry = byPid[pid], entry.uid == getuid(), entry.start >= task.startedAt - 5 else { continue }
            let key = "\(entry.pid)-\(entry.start)-\(task.id)"
            if notHolders.contains(key) { continue }
            looked += 1
            if looked > 80 { lookedAtAll = false; break }
            if ProcessList.openPaths(of: pid).contains(where: { $0.hasSuffix(suffix) }) { holders.append(entry) } else { notHolders.insert(key) }
        }
        let ids = Set(holders.map(\.pid))
        guard let top = holders.filter({ !ids.contains($0.ppid) }).min(by: { $0.start < $1.start }) ?? holders.first else { return nil }
        holderCache[task.id] = (top.pid, top.start)
        // Forget old negatives of processes that have gone.
        if notHolders.count > 2000 { notHolders.removeAll() }
        return top
    }

    struct TranscriptInfo: Sendable {
        var notes: [CommandNote] = []
        var tasks: [ChatBackgroundTask] = []
    }
    /// One reader per log: whole the first time, then only what was added.
    private var logs: [String: (stamp: Double, log: BackgroundTaskLog)] = [:]
    private var logsUsed = Set<String>()

    /// Notes and background tasks of a session: its own log and those of its helpers, each read on only when it changed.
    /// Always from the scan's background queue.
    private func transcriptInfo(_ path: String?) -> TranscriptInfo {
        guard let path else { return TranscriptInfo() }
        let folder = URL(fileURLWithPath: path).deletingPathExtension().appendingPathComponent("subagents").path
        var files = [path]
        if let names = try? FileManager.default.contentsOfDirectory(atPath: folder) {
            files += names.filter { $0.hasSuffix(".jsonl") }.map { folder + "/" + $0 }
        }
        var notes: [CommandNote] = []
        var taskLists: [[ChatBackgroundTask]] = []
        for file in files {
            let mtime = (try? FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            // A helper quiet this long is over. The chat's own log counts however quiet: its server may run all day.
            if mtime == 0 || file != path && logs[file] == nil && Date().timeIntervalSince1970 - mtime > 6 * 3600 { continue }
            let held = logs[file], log = held?.log ?? BackgroundTaskLog(path: file)
            if held?.stamp != mtime { log.refresh() }
            logs[file] = (mtime, log)
            logsUsed.insert(file)
            let agent = BackgroundTasks.agent(ofTranscript: file)
            notes += log.notes
            taskLists.append(log.tasks.map { var t = $0; t.agent = agent; return t })
        }
        return TranscriptInfo(notes: notes, tasks: BackgroundTasks.merged(taskLists))
    }

    /// The command a shell was given, without Claude Code's wrapper (`source <snapshot> && …
    /// eval '<command>' < /dev/null && pwd -P >| <file>`).
    static func command(from script: String) -> String {
        var text = script
        if let start = text.range(of: "eval '") {
            var rest = String(text[start.upperBound...])
            for tail in ["' \\< /dev/null", "' < /dev/null", "' && pwd -P"] {
                if let end = rest.range(of: tail, options: .backwards) { rest = String(rest[..<end.lowerBound]); break }
            }
            if rest.hasSuffix("'") { rest.removeLast() }
            text = rest.replacingOccurrences(of: "'\\''", with: "'")
        }
        return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ⏎ ")
    }

    /// Long paths in a command line shortened to their last two parts.
    static func shortArg(_ arg: String) -> String {
        guard arg.hasPrefix("/"), arg.count > 40 else { return arg }
        let parts = arg.split(separator: "/")
        return "…/" + parts.suffix(2).joined(separator: "/")
    }

    /// The app a terminal command runs in (Terminal, iTerm, an editor's terminal).
    static func hostName(of entry: ProcEntry, byPid: [Int32: ProcEntry]) -> String {
        var pid = entry.ppid
        for _ in 0..<16 where pid > 1 {
            let path = ProcessList.path(of: pid)
            if let range = path.range(of: ".app/Contents/") {
                return ((String(path[..<range.lowerBound]) as NSString).lastPathComponent)
            }
            pid = byPid[pid]?.ppid ?? 0
        }
        return "Terminal"
    }

    /// The process and everything under it, if it is still the one that was seen.
    static func tree(of pid: Int32, start: Double) -> [Int32] {
        guard let entry = ProcessList.entry(pid), entry.uid == getuid(), abs(entry.start - start) < 1,
              let table = ProcessList.table() else { return [] }
        var children: [Int32: [Int32]] = [:]
        for item in table { children[item.ppid, default: []].append(item.pid) }
        var out: [Int32] = []
        var stack = [pid]
        while let next = stack.popLast(), out.count < 300 {
            out.append(next)
            stack += children[next] ?? []
        }
        return out
    }
}

// MARK: Views

/// The Commands panel: Shells, Monitors and Background agents of the chats (each task with Claude's own
/// line, its command in grey, how long it runs, its ports, and Stop or Show), then your terminals' commands.
/// A task that ended stays as a faint line for 3 minutes. A second click on Stop within 5 s confirms.
struct CommandsPanel: View {
    @ObservedObject var commands: CommandsStore
    var now: Double
    /// Brings a chat's window forward (a background agent's Show).
    var show: (String) -> Void = { _ in }
    @State private var confirming: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                if !summary.isEmpty { Text(summary).font(Typo.subtitle(digits: true)).foregroundStyle(Palette.ink2) }
                InfoMark(text: Self.about)
                Spacer(minLength: 0)
            }
            if commands.commands.isEmpty && commands.tasks.isEmpty {
                Text("Nothing running in the background.").font(Typo.title()).foregroundStyle(Palette.ink2)
            } else {
                VStack(alignment: .leading, spacing: NotchSize.section) {
                    ForEach(BackgroundKind.allCases, id: \.self) { kind in group(kind) }
                    let yours = commands.commands.filter { !$0.fromAgent }
                    if !yours.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            header("In your terminals", count: yours.count, tip: "What has run a minute in your own terminals, without editors, pagers, shells or agents")
                            ForEach(yours) { command in row(command) }
                        }
                    }
                }
            }
        }
    }

    private var summary: String {
        let yours = commands.commands.filter { !$0.fromAgent }.count
        let long = commands.commands.count - yours, running = commands.tasks.filter(\.isRunning).count
        // The first number is the footer's: background tasks. What agents run in the open for long is counted apart.
        return [running > 0 ? "\(running) running" : nil, long > 0 ? "\(long) long \(long == 1 ? "command" : "commands")" : nil, yours > 0 ? "\(yours) in your terminals" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    static func title(_ kind: BackgroundKind) -> (name: String, tip: String) {
        switch kind {
        case .shell: ("Commands", "Commands Claude started with run in background")
        case .monitor: ("Monitors", "Watchers that report each new event to Claude")
        case .agent: ("Helpers", "Helpers that work while the chat goes on")
        }
    }

    @ViewBuilder private func group(_ kind: BackgroundKind) -> some View {
        let tasks = commands.tasks.filter { $0.kind == kind }.sorted { ($0.isRunning ? 0 : 1, $0.start) < ($1.isRunning ? 0 : 1, $1.start) }
        // An agent's command that no transcript task claimed (a long foreground call) is listed with the shells.
        let loose = kind == .shell ? commands.commands.filter(\.fromAgent) : []
        if !tasks.isEmpty || !loose.isEmpty {
            let info = Self.title(kind)
            VStack(alignment: .leading, spacing: 8) {
                header(info.name, count: tasks.filter(\.isRunning).count + loose.count, tip: info.tip)
                ForEach(tasks) { task in taskRow(task) }
                ForEach(loose) { command in row(command) }
            }
        }
    }

    private func header(_ name: String, count: Int, tip: String) -> some View {
        PanelTitle(text: name, count: count, info: tip)
    }

    private func taskRow(_ task: CommandsStore.TaskRow) -> some View {
        let done = task.end != nil
        let isStopping = commands.stopping.contains(task.id)
        return HStack(alignment: .top, spacing: 8) {
            Group {
                switch task.end {
                case nil: Circle().fill(Palette.runningHue).frame(width: 8, height: 8).padding(.top, 4)
                case .completed: Image(systemName: "checkmark.circle").foregroundStyle(Palette.done)
                case .failed: Image(systemName: "xmark.circle").foregroundStyle(Palette.failed)
                case .killed, .stopped: Image(systemName: "stop.circle").foregroundStyle(Palette.ink3)
                }
            }
            .font(Typo.subtitle()).frame(width: NotchSize.mark).padding(.top, 1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(task.plain ?? task.command ?? "Background task")
                    .font(task.plain == nil && task.command != nil ? Typo.subtitle(mono: true) : Typo.title())
                    .foregroundStyle(done ? Palette.ink3 : Palette.ink).lineLimit(1).truncationMode(.tail)
                if !done, task.plain != nil, let command = task.command {
                    Text(command).font(Typo.body(mono: true)).foregroundStyle(Palette.ink3)
                        .lineLimit(1).truncationMode(.tail).help(command)
                }
                HStack(spacing: 6) {
                    Text(status(task)).foregroundStyle(Palette.ink3)
                    if !done {
                        ForEach(task.ports.prefix(2), id: \.self) { port in
                            Button { commands.open(port: port) } label: {
                                Text(verbatim: ":" + String(port)).foregroundStyle(Palette.ink2).underline()
                            }.buttonStyle(.plain).help("Open http://localhost:\(port)").accessibilityLabel("Open localhost port \(port)")
                        }
                    }
                    if task.kind == .agent, !done { Text("no process \u{00B7} ends on its own").foregroundStyle(Palette.ink3) }
                }
                .font(Typo.subtitle(digits: true)).lineLimit(1)
            }
            Spacer(minLength: 6)
            if task.kind == .agent, !done {
                PanelButton("Show", spoken: "Show the chat of " + (task.plain ?? "this agent")) { show(task.sessionId) }
            } else if isStopping {
                Text("Stopping\u{2026}").font(Typo.subtitle()).foregroundStyle(Palette.ink3).padding(.top, 3)
            } else if task.canStop {
                PanelButton(confirming == task.id ? "Confirm stop" : "Stop", urgent: true, spoken: (confirming == task.id ? "Confirm stop " : "Stop ") + (task.plain ?? task.command ?? "task")) {
                    if confirming == task.id {
                        confirming = nil
                        commands.stop(task)
                    } else {
                        confirming = task.id
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if confirming == task.id { confirming = nil } }
                    }
                }
            }
        }
    }

    /// "Running 12 m", or how it ended and how long ago.
    private func status(_ task: CommandsStore.TaskRow) -> String {
        guard let end = task.end else { return "Running " + Self.age(now - task.start) }
        let word: String
        switch end { case .completed: word = "Finished"; case .failed: word = "Failed"; case .killed: word = "Killed"; case .stopped: word = "Stopped" }
        return word + " " + Self.age(now - (task.endedAt ?? now)) + " ago"
    }

    /// "40 s", "12 m", "2 h 5 m": coarse on purpose, as pictured.
    static func age(_ seconds: Double) -> String {
        let s = Int(max(0, seconds))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) m" }
        return "\(s / 3600) h \(s % 3600 / 60) m"
    }

    private func row(_ command: CommandsStore.Command) -> some View {
        let isStopping = commands.stopping.contains(command.id)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: command.fromAgent ? "sparkles" : "terminal")
                .font(Typo.subtitle()).frame(width: NotchSize.mark).padding(.top, 1)
                .foregroundStyle(command.fromAgent ? Palette.claude : Palette.ink3)
                .accessibilityLabel(command.fromAgent ? "Started by an agent" : "Terminal command")
            VStack(alignment: .leading, spacing: 2) {
                if let plain = command.plain {
                    Text(plain).font(Typo.title()).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                }
                Text(command.text).font(command.plain == nil ? Typo.subtitle(mono: true) : Typo.body(mono: true)).foregroundStyle(command.plain == nil ? Palette.ink : Palette.ink3)
                    .lineLimit(1).truncationMode(.tail)
                    .help(command.text)
                Text(meta(command, home: home)).font(Typo.subtitle(digits: true)).foregroundStyle(Palette.ink3)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 6)
            ForEach(command.ports.prefix(2), id: \.self) { port in
                PanelButton(":\(port)", spoken: "Open localhost port \(port)") { commands.open(port: port) }.help("Open http://localhost:\(port)")
            }
            if isStopping {
                Text("Stopping…").font(Typo.subtitle()).foregroundStyle(Palette.ink3).padding(.top, 3)
            } else {
                PanelButton(confirming == command.id ? "Confirm stop" : "Stop", urgent: true, spoken: (confirming == command.id ? "Confirm stop " : "Stop ") + command.text) {
                    if confirming == command.id {
                        confirming = nil
                        commands.stop(command)
                    } else {
                        confirming = command.id
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if confirming == command.id { confirming = nil } }
                    }
                }
            }
        }
    }

    private func meta(_ command: CommandsStore.Command, home: String) -> String {
        var parts = [command.owner, elapsed(now - command.start)]
        if command.cpu >= 0.01 { parts.append("\(Int((command.cpu * 100).rounded()))% CPU") }
        if command.memory > 0 { parts.append(ByteCountFormatter.string(fromByteCount: Int64(command.memory), countStyle: .memory)) }
        if let cwd = command.cwd { parts.append(cwd.replacingOccurrences(of: home, with: "~")) }
        return parts.joined(separator: " · ")
    }

    static let about = "What each chat runs in the background, read from its transcript: commands (Bash run in background), monitors and helpers, each with Claude's own line for it. A task that ended stays 3 minutes as a faint line. Also the other commands an agent runs once they have run 5 seconds, and what has run a minute in your terminals, without editors, pagers, shells or agents. Ports count everything under the command. Stop sends SIGTERM to it and everything under it, then SIGKILL 4 s later to what is left; Claude Code sees its command end. A background agent has no process: Show brings its chat forward. Setup → Machine turns the list off."
}
