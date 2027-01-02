import Foundation
import NotchCore

/// Every chat's day, for the lanes: the hook's log and Claude Code's transcripts, read on a queue of its own as they
/// grow and kept folded, so `lanes` costs next to nothing. A view watches `changes` (not the session store, which says
/// something each second) and asks again.
final class DayHistoryStore: DayHistoryReading, @unchecked Sendable {
    /// One of the sessions the notch shows.
    struct Chat: Equatable {
        var id: String, name: String?, repository: String?, transcriptPath: String?
        /// A turn runs, or a subagent does.
        var isLive: Bool
        var finishedAt: Double?
        /// The steps of its running subagents; nil when one of them is not known by its call.
        var agents: Set<String>?
        /// Who started it, and which chat did, as far as that is known.
        var starter: Starter?, parent: String?

        init(id: String, name: String? = nil, repository: String? = nil, transcriptPath: String? = nil, isLive: Bool = false, finishedAt: Double? = nil, agents: Set<String>? = nil,
             starter: Starter? = nil, parent: String? = nil) {
            self.starter = starter; self.parent = parent
            self.id = id; self.name = name; self.repository = repository; self.transcriptPath = transcriptPath
            self.isLive = isLive; self.finishedAt = finishedAt; self.agents = agents
        }

        init(_ session: SessionState, name: String?) {
            let running = session.runningAgents
            self.init(id: session.id, name: name, repository: session.project, transcriptPath: session.kind == .claude ? session.transcriptPath : nil,
                      isLive: session.phase != .idle || !running.isEmpty, finishedAt: session.finishedAt,
                      agents: running.contains { $0.toolUseId == nil } ? nil : Set(running.map(DayRecorder.key)),
                      starter: session.startedBy.flatMap(Starter.init), parent: session.isAutomatic ? session.parentId : nil)
        }
    }

    /// Counts up when any lane changed.
    @MainActor final class Changes: ObservableObject {
        @Published fileprivate(set) var revision = 0
        nonisolated init() {}
    }

    let changes = Changes()

    // Read by anyone, under the lock.
    private struct Built: Equatable { var lane: DayLane, waitsSince: Double? }
    private let lock = NSLock()
    private var built: [Built] = []
    /// Chats whose transcript alone says that a script runs them.
    private var headless: Set<String> = []
    private var time = 0.0
    /// The earliest time asked for in this hour and the one before it.
    private var wanted = (now: Double.infinity, before: Double.infinity, hour: 0.0)
    private var isBusy = false
    private var isReady = false

    // The queue's own.
    private final class Source {
        var log: [DayEvent] = [], logRead: [String: UInt64] = [:]
        var transcript: DayTranscript?, transcriptSize: UInt64 = 0, readAt = 0.0
        var chat: Chat?, built: Built?, foldedAt = 0.0, isStale = true, savedName: String?, savedStart: DayEvent?
    }
    private let queue = DispatchQueue(label: "ai-notch.day-history", qos: .utility)
    private var sources: [String: Source] = [:]
    private var since = 0.0, listedAt = 0.0
    private let root: URL, projects: URL?, writes: Bool

    /// `projects`: Claude Code's transcripts; nil reads only those the sessions name. `writes`: keeps chats' names in the
    /// log and removes old days (a preview does neither).
    init(root: URL = DayLog.root, projects: URL? = DayHistoryStore.realProjects, writes: Bool = !isPreviewRun) {
        self.root = root; self.projects = projects; self.writes = writes
    }

    /// Not for a dev run on a sessions folder of its own: its history is that folder's.
    static var realProjects: URL? {
        guard ProcessInfo.processInfo.environment["CLAUDE_NOTCH_SESSIONS"]?.isEmpty ?? true else { return nil }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true)
    }

    // MARK: Reading

    /// Today is held at once. An earlier day (as far back as the log is kept) is read when first asked for: `changes`
    /// says when it is there.
    func lanes(from: Double, to: Double) -> [DayLane] {
        lock.lock()
        let built = self.built, now = max(time, to)
        wanted.now = min(wanted.now, from)
        lock.unlock()
        return built.compactMap { item in
            var lane = item.lane
            lane.requests.removeAll { $0.start > to || ($0.end ?? now) < from }
            guard let first = lane.requests.first else { return nil }
            // The two sources' word of one prompt are a moment apart.
            lane.waitsAreComplete = item.waitsSince.map { first.start >= $0 - 5 } ?? false
            return lane
        }
    }

    func isHeadless(_ id: String) -> Bool { lock.withLock { headless.contains(id) } }

    /// Whether everything asked for so far has been read.
    var isLoaded: Bool { lock.withLock { isReady } }

    // MARK: Following

    /// Told each second, and at each hook event, which sessions there are.
    func update(_ chats: [Chat], now: Double) {
        lock.lock()
        let skip = isBusy
        isBusy = true
        lock.unlock()
        // A long first read is still running: the next second tells it again.
        if skip { return }
        queue.async { [self] in
            refresh(chats, now: now)
            lock.withLock { isBusy = false }
        }
    }

    /// The same, and waits for it: for the self-check.
    func updateNow(_ chats: [Chat], now: Double) { queue.sync { refresh(chats, now: now) } }

    private func refresh(_ chats: [Chat], now: Double) {
        let today = DayLog.startOfDay(now)
        let earliest: Double = lock.withLock {
            time = now
            if abs(now - wanted.hour) >= 3600 { wanted = (.infinity, wanted.now, now) }
            return max(min(wanted.now, wanted.before, today), DayLog.startOfDay(now, offset: Int32(1 - DayLog.keepDays)))
        }
        let from = DayLog.startOfDay(earliest)
        // A new day, or an earlier one asked for: all is read again from there. What was shown stays until then.
        let isFirst = since == 0
        let isNew = isFirst || from < since || (today > since && from > since)
        if isNew {
            lock.withLock { isReady = false }
            since = from
            sources = [:]
            logOwner = [:]
            listedAt = 0
            if writes { DayLog.prune(now: now, root: root) }
        }
        let live = Dictionary(chats.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        readLogs(now: now)
        if now - listedAt >= 60 || now < listedAt { listedAt = now; listTranscripts(live) }
        for chat in chats {
            let source = sources[chat.id] ?? Source()
            sources[chat.id] = source
            if source.transcript == nil, let path = chat.transcriptPath { source.transcript = DayTranscript(path: path, since: since) }
        }
        // The chats you see first.
        let order = sources.keys.sorted { (live[$0] == nil ? 1 : 0, $0) < (live[$1] == nil ? 1 : 0, $1) }
        var told = now
        for id in order {
            guard let source = sources[id] else { continue }
            autoreleasepool { settle(id, source, live[id], now) }
            // A long first read shows what it has.
            let clock = Date().timeIntervalSince1970
            if isFirst || !isNew, clock - told > 1 { told = clock; publish() }
        }
        publish()
        lock.withLock { isReady = true }
    }

    private func settle(_ id: String, _ source: Source, _ chat: Chat?, _ now: Double) {
        if source.chat != chat { source.chat = chat; source.isStale = true }
        if let transcript = source.transcript, now - source.readAt >= 2 || now < source.readAt {
            var info = stat()
            if stat(transcript.path, &info) == 0, UInt64(max(0, info.st_size)) != source.transcriptSize {
                source.transcriptSize = UInt64(max(0, info.st_size))
                source.readAt = now
                if transcript.refresh() { source.isStale = true }
            }
        }
        // What is open looks different as time passes.
        if chat?.isLive == true, now - source.foldedAt >= 60 { source.isStale = true }
        guard source.isStale else { return }
        source.isStale = false
        source.foldedAt = now
        var fold = DayFold(log: source.log, transcript: source.transcript?.events ?? [])
        // A request open at midnight began the day before.
        if fold.beganEarlier, let transcript = source.transcript, transcript.readsSince >= since {
            transcript.reset(since: DayLog.startOfDay(since, offset: -1))
            _ = transcript.refresh()
            fold = DayFold(log: source.log, transcript: transcript.events)
        }
        // A headless run no hook told of may be a review the app ran itself: not one of your chats. Nor is the second log of a
        // Cursor run, which Cursor's use of Claude Code's hooks wrote before they told the two apart.
        let isHeadless = source.transcript?.isHeadless == true
        let isTwin = source.transcript == nil && chat == nil && fold.source == nil && sources["cursor-" + id] != nil
        guard !fold.isHidden, !isTwin, !(source.log.isEmpty && isHeadless) else { source.built = nil; return }
        if let running = chat?.agents { fold.keepOnly(agents: running) }
        // Its last line may be a moment behind the state's word that the turn is over.
        let isSettling = chat != nil && now - fold.lastHeard < 3
        if isSettling { source.isStale = true }
        let name = chat?.name ?? source.transcript?.name ?? fold.name
        var lane = fold.lane(id: id, title: name, repository: chat?.repository ?? fold.repository.map(repositoryName) ?? source.transcript?.folder.map(ActingRepo.name(of:)),
                             isLive: chat?.isLive == true || isSettling, endedAt: chat?.finishedAt, now: now)
        // That you started it, or went on with it, stands. Else the hook's word first, then what the app found out, then the transcript's.
        let starter = chat?.starter == .person ? .person : fold.starter ?? chat?.starter
        lane.isAutomatic = starter.map { $0 != .person } ?? (fold.isAutomatic || isHeadless)
        lane.parent = lane.isAutomatic ? fold.parent ?? chat?.parent : nil
        source.built = lane.requests.isEmpty ? nil : Built(lane: lane, waitsSince: fold.waitsSince)
        // Kept for after the chat is closed, when nobody else remembers it.
        if writes, let name = chat?.name, !source.log.isEmpty, name != fold.name, name != source.savedName {
            source.savedName = name
            DayLog.append([DayEvent(.name, now, text: name)], chat: id, source: fold.source, root: root)
        }
        if writes, let starter = chat?.starter, !source.log.isEmpty,
           lane.isAutomatic ? !fold.isAutomatic || fold.parent == nil && lane.parent != nil : starter == .person && fold.starter != .person {
            let start = DayEvent(.started, 0, id: lane.parent, tool: starter.rawValue)
            guard start != source.savedStart else { return }
            source.savedStart = start
            DayLog.append([DayEvent(.started, now, id: lane.parent, tool: starter.rawValue)], chat: id, source: fold.source, root: root)
        }
    }

    /// The repository's name as the log has it: a run in no folder Cursor trusts was written down with that folder's whole
    /// path for a name.
    private func repositoryName(_ name: String) -> String {
        if let known = folderNames[name] { return known }
        let found = CursorFolder.folder(named: name).map(ActingRepo.name(of:)) ?? name
        folderNames[name] = found
        return found
    }
    private var folderNames: [String: String] = [:]

    private func publish() {
        let scripted = Set(sources.filter { $0.value.transcript?.isHeadless == true }.keys)
        let new = sources.values.compactMap(\.built).sorted { ($0.lane.requests[0].start, $0.lane.id) < ($1.lane.requests[0].start, $1.lane.id) }
        let isChange: Bool = lock.withLock {
            headless = scripted
            guard new != built else { return false }
            built = new
            return true
        }
        if isChange { Task { @MainActor [changes] in changes.revision += 1 } }
    }

    // MARK: Files

    /// What the hooks appended to each chat's file since, from the day before on: it tells of a request open at midnight.
    private func readLogs(now: Double) {
        let days = Set([DayLog.startOfDay(since, offset: -1)] + stride(from: since, through: now, by: 43_200).map { $0 } + [now]).map(DayLog.day(of:))
        for day in Set(days).sorted() {
            let folder = root.appendingPathComponent(day, isDirectory: true)
            for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [] where file.pathExtension == "jsonl" {
                let key = day + "/" + file.lastPathComponent
                let size = UInt64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                let known = logOwner[key].flatMap { sources[$0] }
                guard size > known?.logRead[key] ?? 0, let handle = FileHandle(forReadingAtPath: file.path) else { continue }
                defer { try? handle.close() }
                let at = known?.logRead[key] ?? 0
                try? handle.seek(toOffset: at)
                // Up to the last whole line: one being written is read next time.
                guard let data = try? handle.readToEnd(), let end = data.lastIndex(of: 0x0A) else { continue }
                let events = DayLog.parse(data[...end])
                // The header names the chat; a file name may be a shortened id.
                guard let id = known == nil ? events.first(where: { $0.k == .header })?.id ?? file.deletingPathExtension().lastPathComponent : logOwner[key] else { continue }
                let source = sources[id] ?? Source()
                sources[id] = source
                logOwner[key] = id
                source.logRead[key] = at + UInt64(end - data.startIndex + 1)
                source.log += events
                source.isStale = true
            }
        }
    }
    private var logOwner: [String: String] = [:]

    /// Transcripts written to since the day began, of chats that are closed too.
    private func listTranscripts(_ live: [String: Chat]) {
        guard let projects else { return }
        let fm = FileManager.default
        for folder in (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [] {
            for file in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where file.pathExtension == "jsonl" {
                guard let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, changed.timeIntervalSince1970 >= since else { continue }
                let id = file.deletingPathExtension().lastPathComponent
                let source = sources[id] ?? Source()
                sources[id] = source
                if source.transcript == nil { source.transcript = DayTranscript(path: live[id]?.transcriptPath ?? file.path, since: since) }
            }
        }
    }
}
