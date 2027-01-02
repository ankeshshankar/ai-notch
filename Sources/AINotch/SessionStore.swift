import AppKit
import Darwin
import DashCore
import NotchCore
import ReviewCore
import WidgetKit

/// The live sessions, read from the state files the hook writes, plus the alerts their changes raise.
@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [SessionState] = []
    @Published private(set) var now = Date().timeIntervalSince1970
    /// When a session last finished a turn, for the brief "done" flash.
    @Published private(set) var lastDoneAt: Double = 0
    /// The model each subagent's replies came from, read from its transcript.
    @Published private(set) var agentModels: [String: String] = [:]
    /// Tokens and cost from the transcripts: per session, per day.
    @Published private(set) var usage = UsageSnapshot()
    /// Lines committed per repository per day (repo root → day → lines), for comparison.
    @Published private(set) var gitLines: [String: [String: LineTally]] = [:]
    /// Claude Code's plan limits: from the status line (terminal sessions) or Claude Code's own
    /// usage request when that has said nothing lately.
    @Published private(set) var claudeLimits: ToolLimits?
    private var limitsMtime: Double = 0
    private var limitsCheckedAt: Double = 0
    /// What each chat is called in its editor's list (by session id), read from its transcript.
    @Published private(set) var titles: [String: ChatTitles.Found] = [:]
    private let titleReader = ChatTitles()
    /// Agents without hooks, seen as processes.
    private let watcher = AgentWatcher()
    /// Who started the chats whose files do not say.
    private let origins = ChatOrigins()
    /// Permission prompts waiting for a click in the notch.
    let approvals = ApprovalCenter(preview: CommandLine.arguments.contains("--preview"))
    private var scanner: UsageScanner?
    private var git: GitStats?
    private var gitReadAt: Double = 0
    /// A reading is owed: once after launch, or the Code page was opened before the usage scan had named the repositories.
    private var gitWanted = true
    /// The widget's last snapshot, and when WidgetKit was last asked to reload (it has a daily budget).
    private var widgetRows: [WidgetSnapshot.Row] = []
    private var widgetReloadAt: Double = 0
    private var widgetReloadPending = false
    /// The widget's file in the app group; nil in an ad-hoc build (no app group, no widget).
    private lazy var widgetURL: URL? = WidgetSnapshot.url

    /// A session without a known process counts as gone after this long untouched.
    private let orphanAfter: Double = 3 * 3600
    /// A session whose process is gone stays until the check has failed this long on end, so one
    /// bad read of the process list never removes a live session, and until it has been quiet
    /// for `quietBeforeDrop`: a process still writing to its state file is not gone.
    private let goneAfter: Double = 1.5
    private let quietBeforeDrop: Double = 10
    /// Second files of Cursor runs, which go with the next reload.
    private var twins: Set<String> = []
    /// When each session's process first failed its check (session id → time); forgotten once it passes.
    private var failingSince: [String: Double] = [:]
    /// A finished turn shorter than this plays no sound.
    private let soundAfterTurn: Double = 20
    private var phases: [String: Phase] = [:]
    /// What the end of each transcript says, cached by the file's modification time:
    /// the last interrupt, and the model of the last reply.
    /// And the context in use, which keeps its last value when a newer end of the file holds no reply.
    private var tails: [String: (mtime: Double, interruptAt: Double?, model: String?, context: ContextUse.Reading?)] = [:]
    /// Sessions seen over 200K tokens (or on a 1M model): their window stays 1M after a compaction.
    private var wideSessions: Set<String> = []
    /// Sessions already told their context is nearly full, until they fall back under it.
    private var contextAlerted: Set<String> = []
    /// The failure each session was last told about (by when it failed).
    private var failureNotified: [String: Double] = [:]
    /// When a notification last told that a session waits, so the later "it still waits" does not say it again.
    private(set) var waitPosted: [String: Double] = [:]
    /// Each chat's whole day: what it was asked, its steps and waits.
    let dayHistory = DayHistoryStore()
    private var timer: Timer?
    /// `CLAUDE_NOTCH_LATENCY_LOG=1`: each change of the session list is written to stderr with its
    /// time in ms, to time a hook event against the list (scripts/dev/README.md).
    private static let latencyLog = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_LATENCY_LOG"] != nil
    /// `CLAUDE_NOTCH_POLL_ONLY=1`: no folder watch and the old 0.5 s tick, to measure the poll.
    private static let pollOnly = ProcessInfo.processInfo.environment["CLAUDE_NOTCH_POLL_ONLY"] != nil
    private var folderWatch: DispatchSourceFileSystemObject?
    /// A subagent transcript's model, once read.
    private var agentModelCache: [String: String] = [:]
    private var reloadQueued = false
    /// Each state file as last decoded, by path, with its modification time and size: a file
    /// that has not changed is not read again.
    private var decoded: [String: (mtime: Date, size: Int, state: SessionState)] = [:]

    var working: [SessionState] { listed.filter { $0.phase == .working } }
    var waiting: [SessionState] { listed.filter { $0.phase == .waiting } }

    /// A finished turn shorter than this sends no notification.
    private let notifyAfterTurn: Double = 60

    func start() {
        approvals.start()
        Notifier.shared.setUp()
        Notifier.shared.onOpen = { [weak self] id in
            if let session = self?.sessions.first(where: { $0.id == id }) { Jump.to(session) }
        }
        Notifier.shared.onReminder = { act, id in if let r = Reminders.shared.list[id] { Reminders.shared.act(act, r) } }
        Notifier.shared.onStop = { no in StopWatcher.shared.answerNotice(notNow: no) { Notifier.shared.onOpen?($0) } }
        git = GitStats { [weak self] lines in
            Task { @MainActor in self?.gitLines = lines }
        }
        scanner = UsageScanner { [weak self] snapshot in
            Task { @MainActor in self?.took(snapshot) }
        }
        connectAccounts()
        scanner?.start()
        watcher.start()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushUsage() }
        }
        reload()
        // Once a second, on the second (so the clocks never skip one): the clock, transcripts and
        // process checks. A hook's write reaches us at once through the folder watch.
        let first = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down) + 1.05)
        let tick = Timer(fire: first, interval: Self.pollOnly ? 0.5 : 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        tick.tolerance = 0.05
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
        if !Self.pollOnly { watchSessions() }
    }

    /// What follows from the accounts' numbers: Claude Code's own go where the status line's do, and a mark that one passed is told.
    /// `alerts`: a check's own in place of the app's, so nothing real is kept or sent.
    func connectAccounts(alerts: LimitAlerts? = nil) {
        let alerts = alerts ?? .shared
        AccountStore.shared.onClaude = { [weak self] in self?.took($0) }
        AccountStore.shared.onReadings = { alerts.check($0) }
        AccountStore.shared.onFolders = { [weak self] in self?.scanner?.setFolders($0) }
        AccountStore.shared.onCursorKey = { [weak self] in self?.scanner?.cursorKeyChanged() }
    }

    /// Made-up sessions for a check: nothing is started, read or written.
    func injectForCheck(_ states: [SessionState]) { sessions = states }
    /// One read of the sessions folder, for a check whose store was never started; the limits are left alone.
    func reloadForCheck() { limitsCheckedAt = .infinity; reload() }
    /// What the clock does once a second, for a check whose store was never started.
    func tickForCheck() { now = Date().timeIntervalSince1970 }
    /// One look at the limits file, and the accounts told of it, for a check whose store was never started.
    func readLimitsForCheck() { (now, limitsCheckedAt) = (Date().timeIntervalSince1970, 0); readLimits() }

    func flushUsage() { scanner?.flush() }
    func rescanUsage() { scanner?.scanNow() }

    /// The hook saves each event by renaming a new file over the old one, which is a write to the
    /// folder: that wakes a reload without waiting for the next tick.
    private func watchSessions() {
        try? FileManager.default.createDirectory(at: NotchPaths.sessions, withIntermediateDirectories: true)
        let fd = Darwin.open(NotchPaths.sessions.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // A burst of writes is one reload.
                guard !self.reloadQueued else { return }
                self.reloadQueued = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
                    MainActor.assumeIsolated {
                        self.reloadQueued = false
                        self.reload()
                    }
                }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        folderWatch = source
    }

    /// Which sessions another one started (`parentId`): the launcher's own word, else the process tree. A link seen
    /// once is kept in a small file, so it survives the launcher exiting and an app restart.
    private lazy var parentLinks: ParentLinks = {
        let seen = (try? Data(contentsOf: Self.linksFile)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        return ParentLinks(seen: seen)
    }()
    private static var linksFile: URL { NotchPaths.sessions.appendingPathComponent(".parent-links") }

    private func linked(_ live: [SessionState], now: Double) -> [SessionState] {
        let before = parentLinks.seen
        let out = parentLinks.apply(live, now: now, parentOf: ProcessTree.parent(of:))
        if parentLinks.seen != before, let data = try? JSONEncoder().encode(parentLinks.seen) { try? data.write(to: Self.linksFile, options: .atomic) }
        return out
    }

    private func reload() {
        // The clocks show whole seconds: a new `now` redraws the panel, so once a second is enough.
        let time = Date().timeIntervalSince1970
        if time.rounded(.down) != now.rounded(.down) { now = time }
        let dir = NotchPaths.sessions
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? []
        var live: [SessionState] = []
        var seenIds = Set<String>()
        var present = Set<String>()
        for file in files where file.pathExtension == "json" {
            present.insert(file.path)
            let values = try? file.resourceValues(forKeys: Set(keys))
            let stamp = (values?.contentModificationDate ?? .distantPast, values?.fileSize ?? -1)
            let state: SessionState
            if let hit = decoded[file.path], hit.mtime == stamp.0, hit.size == stamp.1 {
                state = hit.state
            } else {
                guard let data = try? Data(contentsOf: file),
                      let read = try? JSONDecoder.notch.decode(SessionState.self, from: data) else { continue }
                decoded[file.path] = (stamp.0, stamp.1, read)
                state = read
            }
            // A session that never got a prompt is a helper run, not a conversation: not shown,
            // and its file goes once it is ten minutes old.
            let isEmpty = state.turnStartedAt == nil && state.toolCount == 0 && state.firstPrompt == nil && state.sessionTitle == nil && state.agents.isEmpty
            if isEmpty, now - state.startedAt < 600 { continue }
            seenIds.insert(state.id)
            if isGone(state, at: time) || isEmpty || twins.contains(state.id) {
                try? FileManager.default.removeItem(at: file)
                try? FileManager.default.removeItem(at: NotchPaths.lock(state.id))
                try? FileManager.default.removeItem(at: NotchPaths.control(state.id))
                continue
            }
            var shown = settled(state)
            // The hooks first saw sessions that were already open when they were installed;
            // the transcript knows when each really began.
            if let first = usage.firstAt[shown.id], first < shown.startedAt { shown.startedAt = first }
            live.append(shown)
        }
        if decoded.count != present.count || decoded.keys.contains(where: { !present.contains($0) }) {
            decoded = decoded.filter { present.contains($0.key) }
        }
        failingSince = failingSince.filter { seenIds.contains($0.key) }
        // Agents the hooks do not cover, seen as processes; one a hook reports is left to the hook.
        watcher.setHooked(Set(live.compactMap(\.pid)))
        live += watcher.sessions.filter { row in !live.contains { $0.pid != nil && $0.pid == row.pid } }
        (live, twins) = origins.settle(live, isHeadless: { [dayHistory] in dayHistory.isHeadless($0) })
        live = linked(live, now: time)
        live.sort(by: SessionOrder.before)
        approvals.reconcile(with: live)
        alert(for: live)
        if live != sessions {
            if Self.latencyLog {
                FileHandle.standardError.write(Data("sessions-changed \(Int(Date().timeIntervalSince1970 * 1000)) \(live.map(\.id).joined(separator: ","))\n".utf8))
            }
            sessions = live
        }
        let anyWorking = live.contains { $0.phase == .working }
        KeepAwake.shared.update(working: anyWorking, now: time)
        LidAwake.shared.update(working: anyWorking, now: time)
        AgentControls.shared.refresh(sessions)
        CommandsStore.shared.setAgents(sessions.compactMap { session in
            session.pid.map { CommandScanner.Agent(pid: $0, sessionId: session.id, title: title(of: session), notes: session.commandNotes ?? [], transcriptPath: session.transcriptPath) }
        })
        titleReader.refresh(live) { [weak self] found in
            MainActor.assumeIsolated {
                guard let self, found != self.titles else { return }
                self.titles = found
            }
        }
        dayHistory.update(live.map { DayHistoryStore.Chat($0, name: name(of: $0)) }, now: time)
        feedWidget(live.filter { !isFolded($0) })
        // When each running helper's log last changed, and each chat's own (known from reading its end).
        let logs = live.reduce(into: readAgentActivity(live)) { found, s in if let path = s.transcriptPath, let mtime = tails[path]?.mtime { found[s.id] = mtime } }
        StopWatcher.shared.update(live, pending: approvals.pending, tasks: CommandsStore.shared.tasks, changed: logs, posted: waitPosted, name: { title(of: $0) }, now: now)
        Reminders.shared.tick(now)
        let models = readAgentModels(live)
        if models != agentModels { agentModels = models }
        readLimits()
    }

    /// The limits file when it changed (every 2 s at most), then the accounts whose numbers are old are asked.
    private func readLimits() {
        guard now - limitsCheckedAt > 2 else { return }
        limitsCheckedAt = now
        let mtime = ((try? FileManager.default.attributesOfItem(atPath: LimitsFile.url.path)[.modificationDate]) as? Date)?.timeIntervalSince1970 ?? 0
        if mtime != limitsMtime {
            limitsMtime = mtime
            if var limits = LimitsFile.load(), limits.at >= (claudeLimits?.at ?? 0) {
                // The status line names no plan; the last probe did.
                if limits.plan == nil { limits.plan = claudeLimits?.plan }
                claudeLimits = limits
            }
        }
        AccountStore.shared.tick(now: now, busy: Set(sessions.compactMap { $0.phase == .idle ? nil : $0.kind.account }), feed: claudeLimits)
    }

    /// The notch opened: Claude Code's own numbers older than three minutes are refreshed.
    func panelOpened() { AccountStore.shared.notchOpened(now: now) }

    /// Claude Code's own folder was asked: its two main limits go where the status line's do.
    private func took(_ limits: ToolLimits) {
        var limits = limits
        if limits.plan == nil { limits.plan = claudeLimits?.plan }
        claudeLimits = limits
        LimitsFile.save(limits)
        limitsMtime = ((try? FileManager.default.attributesOfItem(atPath: LimitsFile.url.path)[.modificationDate]) as? Date)?.timeIntervalSince1970 ?? 0
    }

    /// A new usage snapshot. The first complete one also reads the git history once, so the Code page's first opening has it.
    private func took(_ snapshot: UsageSnapshot) {
        usage = snapshot
        AccountStore.shared.took(logged: snapshot.codexLog)
        if gitWanted { readGitHistory() }
    }

    /// The Code page came on screen: the git history it compares with is read again when it is over five minutes old.
    func codePageOpened() {
        gitWanted = true
        readGitHistory()
    }

    /// Reads the git history of the repositories Claude Code wrote in.
    private func readGitHistory() {
        guard !usage.isScanning else { return }
        gitWanted = false
        guard GitStats.isDue(lastReadAt: gitReadAt, now: now) else { return }
        gitReadAt = now
        git?.refresh(Self.repositories(usage.lines), days: 183)
    }
    /// The ones the Code page counts commits of: a temporary folder is not one of them, so nothing is read there.
    nonisolated static func repositories(_ lines: [String: [String: LineTally]]) -> [String] {
        Set(lines.values.flatMap(\.keys)).filter { !$0.isEmpty && !ActingRepo.isNoise($0) }.sorted()
    }

    /// A turn you interrupted raises no hook, so the session still says working; its transcript
    /// records the interrupt, and that ends the turn and its foreground work here.
    private func settled(_ original: SessionState) -> SessionState {
        var state = approved(original)
        // The last reply names its model; that covers a session that began before the hooks did.
        if let path = state.transcriptPath {
            let end = tail(path)
            if let model = end.model { state.model = model }
            if state.kind == .claude { fillContext(&state, reading: end.context) }
        }
        guard state.phase != .idle, let path = state.transcriptPath, let at = tail(path).interruptAt,
              at >= (state.turnStartedAt ?? 0) - 1 else { return state }
        state.phase = .idle
        state.clearWaits()
        state.current = nil
        state.finishedAt = at
        if let started = state.turnStartedAt { state.lastTurnSeconds = at - started }
        for index in state.agents.indices where state.agents[index].isRunning && state.agents[index].isBackground != true {
            state.agents[index].end(.stopped, at: at)
        }
        return state
    }

    /// The context in use and its window, from the transcript's last reply. Nothing at all when the
    /// transcript says nothing (or says it oddly) or the last reply is older than the last compaction.
    private func fillContext(_ state: inout SessionState, reading: ContextUse.Reading?) {
        guard let tokens = reading?.valid(after: state.compactedAt)?.tokens else {
            state.contextTokens = nil
            state.contextWindow = nil
            return
        }
        var window = ContextUse.window(model: state.model, observed: tokens, env: state.autoCompact)
        if window >= ContextUse.wideWindow { wideSessions.insert(state.id) }
        else if wideSessions.contains(state.id), state.autoCompact?.no1M != true { window = ContextUse.wideWindow }
        state.contextTokens = tokens
        state.contextWindow = window
    }

    /// A permission prompt you approved raises no hook until the tool finishes; a shell command
    /// shows itself sooner, as a new shell under the Claude Code process started after the prompt.
    /// Only a shell counts: Claude Code also starts MCP servers and helpers (uv, node, ioreg) at
    /// any time, and those said nothing about the prompt.
    /// Not while a subagent runs: its own commands start shells too, and would read as approved.
    private func approved(_ state: SessionState) -> SessionState {
        guard state.phase == .waiting, state.waitingFor?.hasPrefix("permission") == true, state.waitingTool == "Bash",
              state.runningAgents.isEmpty, (state.waits?.count ?? 1) == 1,
              let pid = state.pid, let since = state.waitingSince,
              ProcessList.hasChild(of: pid, startedAfter: since + 0.3, named: ["zsh", "bash", "fish"]) else { return state }
        var state = state
        state.phase = .working
        state.clearWaits()
        return state
    }

    /// The end of a transcript: when its last exchange is "[Request interrupted by user…]", its
    /// time, and the model of its last reply.
    /// `isAgent`: a subagent's own transcript, where every line is a sidechain.
    private func tail(_ path: String, isAgent: Bool = false) -> (interruptAt: Double?, model: String?, context: ContextUse.Reading?) {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        if let hit = tails[path], hit.mtime == mtime { return (hit.interruptAt, hit.model, hit.context) }
        var found: Double?
        var model: String?
        var context: ContextUse.Reading? = tails[path]?.context
        var exchangeSeen = false
        if let handle = FileHandle(forReadingAtPath: path) {
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            try? handle.seek(toOffset: size > 65_536 ? size - 65_536 : 0)
            let tail = String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
            // The context in use, from the same read (a subagent's file has none of its own).
            if !isAgent { context = ContextUse.reading(inTail: tail) ?? context }
            for line in tail.split(separator: "\n").reversed() {
                guard let data = line.data(using: .utf8),
                      let entry = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let type = entry["type"] as? String, type == "user" || type == "assistant",
                      isAgent || entry["isSidechain"] as? Bool != true else { continue }
                if !exchangeSeen {
                    exchangeSeen = true
                    if type == "user", line.contains("[Request interrupted by user"), let stamp = entry["timestamp"] as? String {
                        found = Self.isoTime(stamp)
                    }
                }
                if type == "assistant", let message = entry["message"] as? [String: Any],
                   let name = message["model"] as? String, !name.hasPrefix("<") {
                    model = name
                    break
                }
            }
        }
        tails[path] = (mtime, found, model, context)
        return (found, model, context)
    }

    private static func isoTime(_ text: String) -> Double? { ISODate.seconds(text) }

    /// Each running subagent's transcript, `<session>/subagents/agent-<id>.jsonl`, by when it last changed.
    private func readAgentActivity(_ live: [SessionState]) -> [String: Double] {
        var activity: [String: Double] = [:]
        for session in live {
            guard let path = session.transcriptPath else { continue }
            let folder = URL(fileURLWithPath: path).deletingPathExtension().appendingPathComponent("subagents")
            for agent in session.runningAgents {
                let file = folder.appendingPathComponent("agent-\(agent.id).jsonl").path
                if let date = try? FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date {
                    activity[agent.id] = date.timeIntervalSince1970
                }
            }
        }
        return activity
    }

    /// Each subagent's model, from the last reply in its own transcript.
    private func readAgentModels(_ live: [SessionState]) -> [String: String] {
        var models: [String: String] = [:]
        if agentModelCache.count > 500 { agentModelCache.removeAll() }
        for session in live {
            guard let path = session.transcriptPath else { continue }
            let folder = URL(fileURLWithPath: path).deletingPathExtension().appendingPathComponent("subagents")
            for agent in session.agents {
                let file = folder.appendingPathComponent("agent-\(agent.id).jsonl").path
                // A subagent's model is set by its first reply: once known, its transcript is not
                // read again while it grows (a busy one rewrote its 64 KB tail every second).
                if let known = agentModelCache[file] { models[agent.id] = known; continue }
                if let model = tail(file, isAgent: true).model { models[agent.id] = model; agentModelCache[file] = model }
            }
        }
        return models
    }

    /// The chat's name as its editor lists it: your rename, else Claude Code's AI title (Cursor's
    /// own name for its chats), else the first prompt, else the project.
    func title(of session: SessionState) -> String {
        name(of: session) ?? session.firstPrompt.flatMap { $0.hasPrefix("<") ? nil : $0 } ?? session.project
    }

    /// Its name alone; nil while it has none.
    private func name(of session: SessionState) -> String? {
        let found = titles[session.id]
        switch session.kind {
        case .cursor: return found?.cursor
        case .claude: return found?.custom ?? session.sessionTitle ?? found?.ai
        default: return session.sessionTitle
        }
    }

    /// The desktop widget's snapshot in the shared app group; a change asks WidgetKit to reload,
    /// at most every two minutes (the turn timers tick in the widget by themselves).
    private func feedWidget(_ live: [SessionState]) {
        guard let widgetURL else { return }
        let rows = live.prefix(8).map { session -> WidgetSnapshot.Row in
            let detail: String
            switch session.phase {
            case .waiting: detail = "Waiting for \(session.waitingFor ?? "you")"
            case .working: detail = session.current.map { $0.server.map { s in "\(s) · \(session.current?.shortName ?? "")" } ?? $0.name } ?? "Thinking…"
            case .idle: detail = session.isFailed ? session.failureText : session.finishedAt.map { "Done \(elapsed(now - $0)) ago" } ?? "Idle"
            }
            return WidgetSnapshot.Row(id: session.id, project: session.project, title: title(of: session), phase: session.phase.rawValue, detail: detail,
                                      model: session.model.map(modelName), isCursor: session.isCursorAgent,
                                      turnStartedAt: session.phase == .working ? session.turnStartedAt : nil, agents: session.runningAgents.count,
                                      context: session.contextPercent, failed: session.isFailed ? true : nil, startedIn: session.secondaryProject)
        }
        // Idle rows' "Done … ago" changes every second; compare what matters to the widget.
        let key: (WidgetSnapshot.Row) -> String = { "\($0.id)|\($0.title ?? "")|\($0.phase)|\($0.phase == "idle" && $0.failed != true ? "" : $0.detail)|\($0.agents)|\($0.context.map { $0 / 5 } ?? -1)|\($0.failed == true)|\($0.project)|\($0.startedIn ?? "")" }
        let changed = rows.map(key) != widgetRows.map(key)
        guard changed || widgetReloadPending else { return }
        widgetRows = Array(rows)
        if now - widgetReloadAt < 120 {
            widgetReloadPending = true
            return
        }
        let today = usage.total(sinceDay: UsageScanner.day(of: now))
        let snapshot = WidgetSnapshot(updatedAt: now, sessions: Array(rows), todayTokens: today.total, todayCost: today.cost)
        if let data = try? JSONEncoder().encode(snapshot) {
            try? FileManager.default.createDirectory(at: widgetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: widgetURL, options: .atomic)
            WidgetCenter.shared.reloadTimelines(ofKind: "Sessions")
        }
        widgetReloadAt = now
        widgetReloadPending = false
    }

    /// Opens a session the widget links to (`ainotch://open?session=<id>`).
    func open(_ url: URL) {
        guard let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "session" })?.value,
              let session = sessions.first(where: { $0.id == id }) else { return }
        Jump.to(session)
    }

    /// Notify only while the screen is locked: at the Mac, the notch's glow and sound say it (a
    /// preview started with `--notify-unlocked` may notify anyway).
    private func shouldNotify(_ session: SessionState) -> Bool {
        Notifier.mayPostAlerts
    }

    /// A pull-request review's own session: shown under Reviewing, not under Running (matched by process, not entrypoint).
    func isReviewSession(_ state: SessionState) -> Bool {
        let live = PRReviewRunner.livePIDs
        guard !live.isEmpty else { return false }
        return ReviewSessionMatch.isReview(pid: state.pid, livePIDs: live) { ProcessList.entry($0)?.ppid }
    }

    /// A run that another chat or a script started, kept out of your own chats and their counts. One that asks you for
    /// something stands among them until it is answered.
    func isFolded(_ state: SessionState) -> Bool {
        state.isAutomatic && state.phase != .waiting && !approvals.pending.contains { $0.request.session == state.id }
    }

    /// The sessions the notch lists as agents: your own chats, not a review's nor an automatic run.
    var listed: [SessionState] { sessions.filter { !isFolded($0) && !isReviewSession($0) } }

    /// The automatic runs the notch knows now, folded under the chat that started them or together.
    var automatic: [SessionState] { sessions.filter { isFolded($0) && !isReviewSession($0) } }

    /// The background tasks the notch counts: an automatic run's too, as the Tasks list shows them.
    var runningTasks: Int { CommandsStore.shared.runningTotal(sessions: sessions.filter { !isReviewSession($0) }) }

    /// The sessions the notch, the Agents pane and the strip draw as agents: the listed ones that run, wait, have an open
    /// process, or finished a turn lately. One filter, so their counts agree.
    var shown: [SessionState] {
        listed.filter { $0.phase != .idle || isOpen($0) || ($0.finishedAt.map { now - $0 < AgentGroups.readyFor } ?? false) }
    }

    /// The launcher tree over `shown`, with each session's chat title.
    func tree() -> AgentTree { AgentTree.make(shown, now: now, title: { [self] in title(of: $0) }, models: agentModels) }

    /// Its process is still there (not a state file left from days ago).
    func isOpen(_ state: SessionState) -> Bool {
        guard let pid = state.pid else { return false }
        return !processIsGone(pid, began: state.pidStartedAt, lastReport: state.updatedAt)
    }

    private func isGone(_ state: SessionState, at time: Double) -> Bool {
        if state.pid != nil || isOverWithoutProcess(state, at: time) {
            if let pid = state.pid, !processIsGone(pid, began: state.pidStartedAt, lastReport: state.updatedAt) {
                failingSince[state.id] = nil
                return false
            }
            // Gone on two reads at least `goneAfter` apart, and quiet for a while: a hook that
            // just wrote the file is proof enough that its agent is still around.
            let first = failingSince[state.id] ?? time
            failingSince[state.id] = first
            return time - first >= goneAfter && time - state.updatedAt > quietBeforeDrop
        }
        failingSince[state.id] = nil
        // Chats in the Cursor app name no process to watch, nor does an agent that reports itself without
        // --pid: one quiet for half an hour has left the notch.
        if state.kind != .claude { return now - state.updatedAt > 1800 }
        return now - state.updatedAt > orphanAfter
    }

    /// No such process (or an exited one nobody has collected), or a different one now holding its number.
    private func processIsGone(_ pid: Int32, began: Double?, lastReport: Double) -> Bool {
        if kill(pid, 0) != 0 { return errno == ESRCH }
        // kill() still succeeds on a process that has exited but is not yet collected.
        if ProcessList.isZombie(pid) { return true }
        return ProcessList.entry(pid).map { RunLife.isGone(found: $0.start, began: began, lastReport: lastReport) } ?? false
    }

    /// A command-line Cursor run written down before its process was noted, with no process left that could be it.
    private func isOverWithoutProcess(_ state: SessionState, at time: Double) -> Bool {
        state.pid == nil && origins.isOver(state, claimed: Set(sessions.compactMap(\.pid)), now: time)
    }

    private func alert(for live: [SessionState]) {
        // A watched agent's working or idle is read from its CPU: no sounds or notifications on it.
        for session in live where !session.id.hasPrefix("watch-") {
            let before = phases[session.id]
            defer { phases[session.id] = session.phase }
            // Nobody waits for an automatic run to end or looks after its context: only what it asks is told.
            if session.isAutomatic, session.phase != .waiting { continue }
            alertContext(session, firstSight: before == nil)
            alertFailure(session, firstSight: before == nil)
            guard let before, before != session.phase else { continue }
            let took = session.lastTurnSeconds ?? 0
            if let cue = SoundCues.session(before: before, now: session.phase, tookSeconds: took, soundAfterTurn: soundAfterTurn) {
                SoundPlayer.shared.play(cue)
            }
            if session.phase == .waiting {
                if shouldNotify(session) {
                    waitPosted[session.id] = now
                    Notifier.shared.post(session: session.id, title: title(of: session), subtitle: "\(session.project) needs you",
                                         body: Self.withFrom("Waiting for \(session.waitingFor ?? "you")", session))
                }
            } else if session.phase == .idle, before == .working {
                lastDoneAt = now
                if took >= notifyAfterTurn, shouldNotify(session) {
                    Notifier.shared.post(session: session.id, title: title(of: session), subtitle: "\(session.project) finished",
                                         body: Self.withFrom("Took \(elapsed(took))", session))
                }
            }
        }
        let ids = Set(live.map(\.id))
        phases = phases.filter { ids.contains($0.key) }
        contextAlerted.formIntersection(ids)
        failureNotified = failureNotified.filter { ids.contains($0.key) }
        waitPosted = waitPosted.filter { ids.contains($0.key) }
    }

    /// "<text> · from <start folder>" when the session acts in another repository than it started in.
    static func withFrom(_ text: String, _ session: SessionState) -> String {
        session.secondaryProject.map { "\(text) \u{00B7} from \($0)" } ?? text
    }

    /// One notification each time a session's context reaches the strong level (and not again
    /// until it is back under the warn level, which a compaction does). A session already there
    /// when the app starts is not told.
    private func alertContext(_ session: SessionState, firstSight: Bool) {
        let step = ContextUse.alertStep(level: session.contextLevel, alerted: contextAlerted.contains(session.id))
        if step.alerted { contextAlerted.insert(session.id) } else { contextAlerted.remove(session.id) }
        if step.fire, !firstSight, SessionAlerts.contextOn { SoundPlayer.shared.play(.contextFull) }
        guard step.fire, !firstSight, SessionAlerts.contextOn, shouldNotify(session) else { return }
        Notifier.shared.post(session: session.id, title: title(of: session), subtitle: "\(session.project): chat memory nearly full",
                             body: "Will compact soon")
    }

    /// One notification when a turn ends on an API error. One already failed when the app starts is not told.
    private func alertFailure(_ session: SessionState, firstSight: Bool) {
        guard session.isFailed, let at = session.failedAt else { return }
        guard failureNotified[session.id] != at else { return }
        failureNotified[session.id] = at
        if !firstSight, SessionAlerts.failureOn { SoundPlayer.shared.play(.failed) }
        guard !firstSight, SessionAlerts.failureOn, shouldNotify(session) else { return }
        Notifier.shared.post(session: session.id, title: title(of: session), subtitle: "\(session.project): agent stopped by an error",
                             body: session.failureText)
    }
}
