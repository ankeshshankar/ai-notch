import AppKit
import Darwin
import Foundation
import DashCore
import NotchCore
import os
import SwiftUI

/// The commands running in the background: what agents started (Claude Code's Bash and Monitor
/// commands, a watched agent's shells) and what has been running a while in your terminals (dev
/// servers, watch builds). Each with its folder, time, CPU, memory and the ports it listens on,
/// and Stop (SIGTERM to it and what it runs, SIGKILL 4 s later for what is left).
/// Scanned off the main thread every 3 s while the dashboard's page shows, every 10 s otherwise.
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
        /// Seen twice, so its processor share is known.
        var hasCPU = true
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
        /// The process writing its output (shells and monitors), when it is certain which one that is; Stop needs it.
        var pid: Int32?
        var pidStart: Double?
        var ports: [Int] = []
        /// The subagent that started it; nil for the chat itself.
        var agent: String?

        var isRunning: Bool { end == nil }
        /// Stop works on what has a process of its own.
        var canStop: Bool { isRunning && kind != .agent && pid != nil }
        /// Why there is no Stop on a command or a monitor that runs.
        static let noStop = "No Stop here: which process runs it is not certain. Ask its chat to end it."
    }

    @Published private(set) var commands: [Command] = []
    @Published private(set) var tasks: [TaskRow] = []
    /// The chats whose log the last scan read: what it does not name there does not run.
    @Published private(set) var scanned: Set<String> = []
    /// The chats it was to read.
    private var looked: Set<String> = []
    /// Stopping: SIGTERM sent, SIGKILL due.
    @Published private(set) var stopping: Set<String> = []
    /// Not once it ended: a task's row stays three minutes after that.
    func isStopping(_ task: TaskRow) -> Bool { task.isRunning && stopping.contains(task.id) }

    private let scan: @Sendable ([CommandScanner.Agent]) -> CommandScanner.Scan
    /// `scan`: only for a check.
    init(scan: (@Sendable ([CommandScanner.Agent]) -> CommandScanner.Scan)? = nil) {
        let scanner = CommandScanner()
        self.scan = scan ?? { scanner.scan(agents: $0) }
    }
    private var agents: [CommandScanner.Agent] = []
    private var timer: Timer?
    private(set) var isLookedAt = false
    private var lastScan: Double = 0
    private var isScanning = false
    /// A scan has come in: until then nothing is known, and that is not the same as nothing running.
    private(set) var hasScanned = false
    /// What the tasks with a process use, in its own object: it changes with every scan, and only the dashboard's page shows it.
    let use = TaskUseFeed()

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

    /// The dashboard's page shows, or no longer: who comes to look gets a scan at once.
    func look(_ isLooking: Bool) {
        if isLooking, !isLookedAt { lastScan = 0 }
        isLookedAt = isLooking
    }
    /// Seconds between two scans.
    var pace: Double { isLookedAt ? 3 : 10 }

    func tick(now: Double = Date().timeIntervalSince1970, isLocked: @autoclosure () -> Bool = BuildPolling.isScreenLocked) {
        // One at a time: the first reads the chats' logs whole, which on a busy Mac takes far longer than the pace, and each one
        // after it would hold a thread to wait for it.
        guard !isScanning, now - lastScan >= pace else { return }
        lastScan = now
        // Nothing here notifies: no scan while the screen is locked.
        if isLocked() { return }
        guard Self.isEnabled else {
            if !commands.isEmpty { commands = [] }
            if !tasks.isEmpty { tasks = [] }
            if !scanned.isEmpty { scanned = [] }
            looked = []
            use.set([:])
            return
        }
        let agents = self.agents
        let scan = self.scan
        isScanning = true
        // Somebody waits for the first one and for the page; the others are in no hurry.
        DispatchQueue.global(qos: hasScanned && !isLookedAt ? .utility : .userInitiated).async {
            let result = scan(agents)
            Task { @MainActor in
                self.isScanning = false
                self.apply(result)
            }
        }
    }

    /// What a scan found, on the main thread.
    func apply(_ result: CommandScanner.Scan) {
        // The processes could not be read: that says nothing about what runs, so what was found before stays.
        guard result.isKnown else { return }
        hasScanned = true
        if result.commands != commands { commands = result.commands }
        if result.tasks != tasks { tasks = result.tasks }
        if result.scanned != scanned { scanned = result.scanned }
        looked = result.looked
        use.set(result.use)
        let live = Set(result.commands.map(\.id) + result.tasks.map(\.id))
        if !stopping.isSubset(of: live) { stopping = stopping.intersection(live) }
    }

    /// What an agent started ends whole. A command of your terminals leaves an agent or an editor under it alone.
    func stop(_ command: Command) { stop(id: command.id, pid: command.pid, start: command.start, sparing: !command.fromAgent) }

    func stop(_ task: TaskRow) {
        guard let pid = task.pid, let start = task.pidStart else { return }
        stop(id: task.id, pid: pid, start: start)
    }

    private func stop(id: String, pid: Int32, start: Double, sparing: Bool = false) {
        stopping.insert(id)
        DispatchQueue.global(qos: .userInitiated).async {
            let tree = CommandScanner.tree(of: pid, start: start, sparing: sparing)
            CommandScanner.signal(tree, SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + 4) { CommandScanner.signal(tree, SIGKILL) }
        }
        lastScan = 0
    }

    func open(port: Int) {
        SafeLink.open(URL(string: "http://localhost:\(port)"), for: .localhost)
    }

    /// The tasks of one chat that still run, by type: none when its log was read and none of its tasks runs. Nil when that is not
    /// known: the log, or a helper's, was not read, and what was read names none that runs (then the Stop event's
    /// `backgroundTasks` is the count).
    func counts(for session: String) -> BackgroundTasks.Counts? {
        var c = BackgroundTasks.Counts()
        for task in tasks where task.sessionId == session && task.isRunning {
            switch task.kind { case .shell: c.shells += 1; case .monitor: c.monitors += 1; case .agent: c.agents += 1 }
        }
        return c.total > 0 || scanned.contains(session) ? c : nil
    }

    /// The tasks by session, for `AgentTree.attach`: an empty list for a chat that was read and has none, no list for one whose
    /// count is not known.
    var agentTasks: [String: [AgentTask]] {
        Dictionary(grouping: tasks, by: \.sessionId).filter { id, rows in scanned.contains(id) || rows.contains(where: \.isRunning) }.mapValues { rows in
            rows.map { AgentTask(id: $0.taskId, kind: $0.kind, title: $0.plain ?? $0.command ?? "Background task", start: $0.start, end: $0.end, endedAt: $0.endedAt, agent: $0.agent) }
        }.merging(scanned.map { ($0, []) }) { rows, _ in rows }
    }

    /// A chat's background tasks: the typed count, else the Stop event's.
    func runningCount(for session: SessionState) -> Int {
        counts(for: session.id)?.total ?? session.backgroundTasks
    }

    /// Running tasks over all chats the app watches (the notch's reel), else the Stop events' counts.
    func runningTotal(sessions: [SessionState]) -> Int {
        sessions.reduce(0) { $0 + runningCount(for: $1) }
    }

    /// The chats of Claude Code whose logs could not all be read, so that they may run more than is known, and how many tasks the
    /// last Stop events named where none is known to run. `runningTotal` is the known ones and these. A chat that was not asked
    /// anything yet has no log and runs nothing; at its first request the log comes a moment later.
    func unread(sessions: [SessionState], now: Double = Date().timeIntervalSince1970) -> (chats: Int, said: Int) {
        func hasLog(_ s: SessionState) -> Bool { s.lastTurnSeconds != nil || s.finishedAt != nil || s.turnStartedAt.map { now - $0 > 20 } ?? false }
        let blind = sessions.filter { !scanned.contains($0.id) && ($0.backgroundTasks > 0 || $0.kind == .claude && looked.contains($0.id) && hasLog($0)) }
        return (blind.count, blind.reduce(0) { $0 + (counts(for: $1.id) == nil ? $1.backgroundTasks : 0) })
    }
}

/// What the Tasks page says at its top. The first number is the notch's own: background tasks.
/// What agents run in the open for long is counted apart.
struct CommandsCount: Equatable {
    var running = 0, long = 0, terminals = 0
    var all: Int { running + long + terminals }
    init() {}
    init(tasks: [CommandsStore.TaskRow], commands: [CommandsStore.Command]) {
        running = tasks.filter(\.isRunning).count
        terminals = commands.filter { !$0.fromAgent }.count
        long = commands.count - terminals
    }
    var words: [String] {
        [running > 0 ? "\(running) running" : nil, long > 0 ? "\(long) long \(long == 1 ? "command" : "commands")" : nil, terminals > 0 ? "\(terminals) in your terminals" : nil].compactMap { $0 }
    }
}

/// The processor and memory of the tasks that have a process, by row, as the last scan found them.
@MainActor
final class TaskUseFeed: ObservableObject {
    struct Use: Equatable, Sendable {
        /// A share of one core; nil until the task has been seen twice.
        var cpu: Double?
        var memory: UInt64
    }
    @Published private(set) var tasks: [String: Use] = [:]
    func set(_ next: [String: Use]) { if next != tasks { tasks = next } }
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
    /// So many processes under one are looked at, no more.
    static let mostBelow = 300

    struct Scan: Sendable {
        var commands: [CommandsStore.Command] = []
        var tasks: [CommandsStore.TaskRow] = []
        /// The chats whose log could be read.
        var scanned: Set<String> = []
        /// The chats it was asked about.
        var looked: Set<String> = []
        var use: [String: TaskUseFeed.Use] = [:]
        /// Not so when macOS did not say what runs: then none of the rest means anything.
        var isKnown = true
    }

    func scan(agents: [Agent], now: Double = Date().timeIntervalSince1970, processes: () -> [ProcEntry]? = { ProcessList.sharedTable(maxAge: 2.5) }) -> Scan {
        guard let table = processes() else { return Scan(isKnown: false) }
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
            while let next = stack.popLast(), out.count < Self.mostBelow {
                out.append(next)
                stack += children[next] ?? []
            }
            return out
        }

        var found: [(entry: ProcEntry, text: String, owner: String, session: String?, fromAgent: Bool, plain: String?)] = []
        var transcripts: [String: TranscriptInfo] = [:]
        // Two processes may have the same chat open: what either runs counts.
        let began = Dictionary(agents.compactMap { a in byPid[a.pid].map { (a.sessionId, $0.start) } }, uniquingKeysWith: min)
        for agent in agents where transcripts[agent.sessionId] == nil { transcripts[agent.sessionId] = transcriptInfo(agent.transcriptPath, since: began[agent.sessionId]) }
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
            if Self.isSpared(entry, args: argv) { continue }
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
        /// A task's process and the shells above it up to the chat: they are not in the list a second time, as a command.
        func belongs(_ pid: Int32, under chat: Int32) {
            var up = pid
            for _ in 0..<12 where up > 1 && up != chat { taskPids.insert(up); up = byPid[up]?.ppid ?? 0 }
        }
        var use: [String: TaskUseFeed.Use] = [:]
        var live = Set<String>()
        /// The share since the last scan; nil the first time a process is seen.
        func share(_ key: String, _ cpuNanos: UInt64) -> Double? {
            live.insert(key)
            defer { samples[key] = (cpuNanos, now) }
            guard let previous = samples[key], now > previous.at, cpuNanos >= previous.cpu else { return nil }
            return Double(cpuNanos - previous.cpu) / 1e9 / (now - previous.at)
        }
        for agent in agents {
            let tasks = BackgroundTasks.visible(BackgroundTasks.resolved(transcripts[agent.sessionId]?.tasks ?? [], now: now), now: now)
            let descendants = below(agent.pid)
            // A process found by its time alone may have been another's: what ended holds none.
            for task in tasks where !task.isRunning { taskHolders[agent.sessionId + "|" + task.id] = nil }
            for task in tasks {
                if task.isRunning, !BackgroundTasks.mayRun(task, chatStart: byPid[agent.pid]?.start, hasProcess: nil, now: now) { continue }
                var row = CommandsStore.TaskRow(id: agent.sessionId + "|" + task.id, taskId: task.id, sessionId: agent.sessionId, owner: agent.title, kind: task.kind,
                                                plain: task.plain, command: task.command.map(Self.maskedCommand),
                                                start: task.startedAt, end: task.end, endedAt: task.endedAt, agent: task.agent)
                if row.plain == nil, let command = task.command {
                    row.plain = CommandPlain.known(argv: command.split(separator: " ").map(String.init), folder: nil)
                }
                if task.kind != .agent, task.isRunning {
                    let holds = holder(of: task, in: descendants, isAll: descendants.count < Self.mostBelow, byPid: byPid)
                    if case .one(let entry) = holds {
                        let key = "\(entry.pid)-\(entry.start)"
                        taskHolders[row.id] = (key, true)
                        if task.isRunning {
                            row.pid = entry.pid; row.pidStart = entry.start
                            let tree = [entry.pid] + below(entry.pid)
                            var ports = Set<Int>(), cpuNanos: UInt64 = 0, memory: UInt64 = 0
                            for pid in tree {
                                if let used = ProcessList.usage(of: pid) { cpuNanos &+= used.cpuNanos; memory &+= used.footprint }
                                for socket in ProcessList.tcpSockets(of: pid) where socket.listening && socket.localPort > 0 { ports.insert(socket.localPort) }
                            }
                            row.ports = ports.sorted()
                            use[row.id] = .init(cpu: share("task " + key, cpuNanos), memory: memory)
                            belongs(entry.pid, under: agent.pid)
                        }
                    } else if case .notCertain(let first, let writers) = holds {
                        // It runs, and nobody can say in which of them: without a pid there is no Stop, here or in a row of theirs.
                        taskHolders[row.id] = ("\(first.pid)-\(first.start)", true); goneAt[row.id] = nil
                        for writer in writers { belongs(writer.pid, under: agent.pid) }
                    } else if taskHolders[row.id]?.isSure != true,
                              let entry = beganWith(task, under: children[agent.pid] ?? [], byPid: byPid, but: Set(taskHolders.filter { $0.key != row.id }.values.map(\.key))) {
                        // Without its pid: the time alone is not enough to offer Stop.
                        taskHolders[row.id] = ("\(entry.pid)-\(entry.start)", false); goneAt[row.id] = nil
                        // Nor to take a command off the list: only one that is the task's own, word for word.
                        if let command = task.command.map(CommandPlain.normalize), found.contains(where: { $0.entry.pid == entry.pid && $0.text == command }) { belongs(entry.pid, under: agent.pid) }
                    } else if let key = taskHolders[row.id]?.key, !isAlive(key, table) {
                        // It had a process and the process is gone: it ended, as far as the transcript will say later.
                        let first = goneAt[row.id] ?? now
                        goneAt[row.id] = first
                        row.end = .completed; row.endedAt = first
                    } else if !BackgroundTasks.mayRun(task, chatStart: nil, hasProcess: lookedAtAll ? false : nil, now: now) {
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
        if !contested.isEmpty { contested.formIntersection(taskRows.map(\.taskId)) }
        found.removeAll { taskPids.contains($0.entry.pid) }

        var out: [CommandsStore.Command] = []
        for item in found {
            let entry = item.entry
            let key = "\(entry.pid)-\(entry.start)"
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
            let cpu = share(key, cpuNanos)
            out.append(.init(id: key, pid: entry.pid, start: entry.start, text: String(Redact.mask(item.text).prefix(300)), owner: item.owner,
                             sessionId: item.session, fromAgent: item.fromAgent, cwd: ProcessList.cwd(of: entry.pid),
                             cpu: cpu ?? 0, memory: memory, ports: ports.sorted(), plain: item.plain, hasCPU: cpu != nil))
        }
        samples = samples.filter { live.contains($0.key) }
        argCache = argCache.filter { seen.contains($0.key) }
        // The agents' first, then by how long they have run.
        return Scan(commands: out.sorted { ($0.fromAgent ? 0 : 1, $0.start) < ($1.fromAgent ? 0 : 1, $1.start) },
                    tasks: taskRows.sorted { $0.start < $1.start }, scanned: Set(transcripts.filter(\.value.isRead).keys), looked: Set(transcripts.keys), use: use.filter { liveTaskIds.contains($0.key) })
    }

    /// A task's command as shown (row, tooltip, Stop label): normalized, masked, cut.
    static func maskedCommand(_ command: String) -> String { String(Redact.mask(CommandPlain.normalize(command)).prefix(300)) }

    /// Task id (with its session) to the process it was last seen in, and when it was first found gone. Sure: it held the
    /// task's file; the others are known by their time alone.
    private var taskHolders: [String: (key: String, isSure: Bool)] = [:]
    private var goneAt: [String: Double] = [:]
    /// Processes already looked at for a task's output file, so a long-running one is read once.
    private var notHolders = Set<String>()
    private var holderCache: [String: (pid: Int32, start: Double)] = [:]

    /// The last `holder` call looked at every process it could be.
    private var lookedAtAll = true

    private func isAlive(_ key: String, _ table: [ProcEntry]) -> Bool {
        table.contains { "\($0.pid)-\($0.start)" == key }
    }

    /// Who writes a task's output file (`tasks/<id>.output`).
    private enum Holder { case none, one(ProcEntry), notCertain(ProcEntry, writers: [ProcEntry]) }
    /// Tasks whose file was written by several at once: one of them that is left alone later is still not certain.
    private var contested = Set<String>()

    /// The process under the chat that holds the task's output file open for writing, with everything it runs. Who only reads the
    /// file (a `tail`, an editor, this app) is never one: Stop would end the wrong program. The chat's own process is none either
    /// (only what runs under it is looked at). Not certain: several write it that have nothing to do with each other, or the only
    /// one began after the chat was told that the task runs, or not all that runs under the chat was looked at (`isAll`).
    private func holder(of task: ChatBackgroundTask, in descendants: [Int32], isAll: Bool, byPid: [Int32: ProcEntry]) -> Holder {
        let suffix = "/tasks/" + task.id + ".output"
        if let cached = holderCache[task.id], let entry = byPid[cached.pid], entry.start == cached.start { return .one(entry) }
        holderCache[task.id] = nil
        var writers: [ProcEntry] = []
        var looked = 0
        lookedAtAll = isAll
        for pid in descendants {
            // What began before its call is not the task's. Where the call was not found, only the move to the background is
            // known, and its process is older than that.
            guard let entry = byPid[pid], entry.uid == getuid(), task.startedAt == task.answeredAt || entry.start >= task.startedAt - 5 else { continue }
            let key = "\(entry.pid)-\(entry.start)-\(task.id)"
            if notHolders.contains(key) { continue }
            looked += 1
            if looked > 80 { lookedAtAll = false; break }
            if ProcessList.openFiles(of: pid).contains(where: { $0.isWritten && $0.path.hasSuffix(suffix) }) { writers.append(entry) } else { notHolders.insert(key) }
        }
        // Forget old negatives of processes that have gone.
        if notHolders.count > 2000 { notHolders.removeAll() }
        // What a writer runs writes too: the one on top has the others under it.
        let ids = Set(writers.map(\.pid))
        func isUnderAnother(_ e: ProcEntry) -> Bool {
            var up = e.ppid
            for _ in 0..<40 where up > 1 { if ids.contains(up) { return true }; up = byPid[up]?.ppid ?? 0 }
            return false
        }
        let tops = writers.filter { !isUnderAnother($0) }
        guard let first = tops.min(by: { $0.start < $1.start }) ?? writers.first else { return .none }
        if tops.count != 1 { contested.insert(task.id) }
        guard tops.count == 1, lookedAtAll, !contested.contains(task.id), task.answeredAt.map({ first.start <= $0 + 5 }) ?? true else { return .notCertain(first, writers: writers) }
        holderCache[task.id] = (first.pid, first.start)
        return .one(first)
    }

    /// A command whose output goes to a file of its own (`node server.js > server.log`) leaves the task's file to nobody: its
    /// process is right under the chat and holds no other task's file. It began last before the chat was told of it, or, where
    /// the chat first waited for it, first after the call. Each command leads a group of its own; what the chat runs for itself
    /// (its servers) does not, and a hook of this app that waits for your answer is none. Looked for anew with every scan,
    /// without those of other tasks, so a wrong one is not kept when it ends.
    private func beganWith(_ task: ChatBackgroundTask, under children: [Int32], byPid: [Int32: ProcEntry], but others: Set<String>) -> ProcEntry? {
        guard let told = task.answeredAt else { return nil }
        let from = task.wasMoved ? min(task.startedAt, told) - 3 : told - 3
        let can = children.compactMap { byPid[$0] }.filter { e in
            e.uid == getuid() && e.pgid == e.pid && e.comm != "ai-notch-hook" && e.start > from && e.start <= told && !others.contains("\(e.pid)-\(e.start)")
                && !ProcessList.openFiles(of: e.pid).contains { $0.path.contains("/tasks/") && $0.path.hasSuffix(".output") }
        }
        return task.wasMoved ? can.min { $0.start < $1.start } : can.max { $0.start < $1.start }
    }

    struct TranscriptInfo: Sendable {
        /// The chat's own log is there, and it and its helpers' were read to the end: what they do not name does not run.
        var isRead = false
        var notes: [CommandNote] = []
        var tasks: [ChatBackgroundTask] = []
    }
    /// One reader per log: whole the first time, then only what was added.
    private var logs: [String: (stamp: Double, log: BackgroundTaskLog)] = [:]
    private var logsUsed = Set<String>()

    /// Whether what a helper started may still run, by when its log was last written. However quiet it is, a server may run all
    /// day; only what an earlier process of the chat started is over.
    static func mayRun(helperLog mtime: Double, since: Double?, now: Double) -> Bool { mtime >= (since.map { $0 - 5 } ?? now - 6 * 3600) }

    /// Notes and background tasks of a session: its own log and those of its helpers, each read on only when it changed.
    /// Always from the scan's background queue. `since`: when the chat's process began; a task does not outlive it.
    private func transcriptInfo(_ path: String?, since: Double?) -> TranscriptInfo {
        guard let path else { return TranscriptInfo() }
        let folder = URL(fileURLWithPath: path).deletingPathExtension().appendingPathComponent("subagents").path
        var files = [path]
        let names = try? FileManager.default.contentsOfDirectory(atPath: folder)
        files += (names ?? []).filter { $0.hasSuffix(".jsonl") }.map { folder + "/" + $0 }
        var notes: [CommandNote] = [], isRead = names != nil || !FileManager.default.fileExists(atPath: folder)
        var taskLists: [[ChatBackgroundTask]] = [], written: [String: Double] = [:]
        var found: [(file: String, mtime: Double, log: BackgroundTaskLog)] = [], due: [BackgroundTaskLog] = []
        for file in files {
            let mtime = (try? FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            if mtime == 0 { if file == path { isRead = false }; continue }
            if file != path, logs[file] == nil, !Self.mayRun(helperLog: mtime, since: since, now: Date().timeIntervalSince1970) { continue }
            let held = logs[file], log = held?.log ?? BackgroundTaskLog(path: file)
            if held?.stamp != mtime || !log.isRead { due.append(log) }
            found.append((file, mtime, log))
        }
        Self.refresh(due)
        for (file, mtime, log) in found {
            if !log.isRead { isRead = false }
            logs[file] = (mtime, log)
            logsUsed.insert(file)
            let agent = BackgroundTasks.agent(ofTranscript: file)
            if let agent { written[agent] = mtime }
            notes += log.notes
            taskLists.append(log.tasks.map { var t = $0; t.agent = agent; return t })
        }
        return TranscriptInfo(isRead: isRead, notes: notes, tasks: BackgroundTasks.woken(BackgroundTasks.merged(taskLists), written: written))
    }

    /// Reads on in each of them, four side by side: the first time there can be a GB in a chat's helpers. Each has a file and a
    /// reader of its own.
    static func refresh(_ logs: [BackgroundTaskLog]) {
        nonisolated(unsafe) let logs = logs
        let next = OSAllocatedUnfairLock(initialState: 0)
        DispatchQueue.concurrentPerform(iterations: min(4, logs.count)) { _ in
            while true {
                let i = next.withLock { n in defer { n += 1 }; return n }
                guard i < logs.count else { return }
                logs[i].refresh()
            }
        }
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

    /// An agent, an editor or another terminal: never listed as a command of your terminals, and never ended with one.
    private static func isSpared(_ entry: ProcEntry, args: [String]?) -> Bool {
        var entry = entry
        entry.path = ProcessList.path(of: entry.pid)
        entry.sessionLeader = MachineRules.isShell(entry.comm) && ProcessList.leadsSession(entry.pid)
        return MachineRules.isProtected(entry, args: args, selfPid: getpid())
    }

    /// The process and everything under it, if it is still the one that was seen. `sparing`: without the agents and editors
    /// among them, nor what those run.
    static func tree(of pid: Int32, start: Double, sparing: Bool) -> [ProcEntry] {
        guard let entry = ProcessList.entry(pid), entry.uid == getuid(), abs(entry.start - start) < 1,
              let table = ProcessList.table() else { return [] }
        let children = Dictionary(grouping: table, by: \.ppid)
        var out: [ProcEntry] = [], stack = [entry]
        while let next = stack.popLast(), out.count < 300 {
            if sparing, isSpared(next, args: ProcessList.arguments(of: next.pid)) { continue }
            out.append(next)
            stack += children[next.pid] ?? []
        }
        return out
    }

    /// Only to what is still the process that was seen: one that has ended since may have left its number to another.
    static func signal(_ targets: [ProcEntry], _ signal: Int32) {
        for target in targets where ProcessList.entry(target.pid)?.start == target.start { kill(target.pid, signal) }
    }
}

/// What the Tasks page and Setup say about what runs.
enum CommandWords {
    /// "Running 12 m", or how it ended and how long ago.
    static func status(_ task: CommandsStore.TaskRow, now: Double) -> String {
        guard let end = task.end else { return "Running " + age(now - task.start) }
        let word: String
        switch end { case .completed: word = "Finished"; case .failed: word = "Failed"; case .killed: word = "Killed"; case .stopped: word = "Stopped" }
        return word + " " + age(now - (task.endedAt ?? now)) + " ago"
    }

    /// "40 s", "12 m", "2 h 5 m": coarse on purpose, as pictured.
    static func age(_ seconds: Double) -> String {
        let s = Int(max(0, seconds))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) m" }
        return "\(s / 3600) h \(s % 3600 / 60) m"
    }

    static let about = "What each chat runs in the background, read from its transcript: commands (Bash run in background), monitors and helpers, each with Claude's own line for it. A task that ended stays 3 minutes as a faint line. Also the other commands an agent runs once they have run 5 seconds, and what has run a minute in your terminals, without editors, pagers, shells or agents. Ports count everything under the command. Stop sends SIGTERM to a command and what it runs, then SIGKILL 4 s later to what is left; Claude Code sees its command end. An agent or an editor under a command of your terminals is left running. A background agent has no process: Show brings its chat forward. Setup → Machine turns the list off."
}
