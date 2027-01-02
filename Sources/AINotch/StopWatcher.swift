import DashCore
import Foundation
import NotchCore

/// Setup: tell when an agent stands still, and after how many minutes.
enum StopAlerts {
    static let onKey = "alerts.stuckAgents", minutesKey = "alerts.stuckMinutes"
    static let choices = [5, 10, 20, 30]
    static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
    static var minutes: Int { let kept = UserDefaults.standard.integer(forKey: minutesKey); return choices.contains(kept) ? kept : 10 }
}

/// A helper's own name, by the words it was started with, else its kind.
enum AgentNames {
    static func helper(_ id: String?, in s: SessionState) -> String? {
        id.map { id in
            let a = s.agents.first { $0.id == id }
            return AgentText.note(a?.description) ?? BranchReader.kind(a?.type)
        }
    }
}

/// Agents that stand still, watched with the dashboard open or closed. `SessionStore` hands it the live chats and when
/// their logs last changed (both known already, once a second); only an agent whose log is quiet for the chosen time has
/// that log read, once for as long as it stays quiet, off the main thread. `AgentWatch` (DashCore) says when to tell.
@MainActor
final class StopWatcher: ObservableObject {
    static let shared = StopWatcher()

    /// Those that look stuck now, "Not now" or not, the longest first.
    @Published private(set) var stuck: [AgentStop] = []
    /// Those that have waited for an answer for the chosen time and were not put off.
    @Published private(set) var waits: [AgentStop] = []
    /// Automatic runs that look stuck: marked on their own rows, told to nobody and counted nowhere.
    @Published private(set) var hanging: [AgentStop] = []
    /// The question the notch opened for, until it is answered or put off.
    @Published private(set) var asking: AgentStop?
    /// "Not now" was pressed for these stuck ones: shown quietly, not counted.
    @Published private(set) var muted: Set<String> = []

    /// Shows the notch for an alert. False when it may not open now.
    var onTell: (([AgentStop]) -> Void)?
    /// The ones the last notification named: its buttons are about them.
    private var noticed: [AgentStop] = []
    /// The stuck agents that count.
    var counted: [AgentStop] { stuck.filter { !muted.contains($0.id) } }

    private var watch: AgentWatch
    private let defaults: UserDefaults
    private static let toldKey = "alerts.stopsTold", mutedKey = "alerts.stopsMuted"
    /// The clock stood still this long: the Mac slept, and so did the agents.
    static let slept: Double = 30
    /// A quiet log that did explain itself (a command runs) is looked at again this much later.
    static let again: Double = 300
    private var lastTick = 0.0, awakeSince = 0.0

    /// What a log said, for as long as it does not change.
    private struct Verdict { var mtime: Double, readAt: Double, quietSince: Double? }
    private var verdicts: [String: Verdict] = [:]
    private var isReading = false
    /// Logs read so far, for the measurement of what watching costs.
    private(set) var reads = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        watch = AgentWatch(told: defaults.dictionary(forKey: Self.toldKey) as? [String: Double] ?? [:], muted: defaults.dictionary(forKey: Self.mutedKey) as? [String: Double] ?? [:])
    }

    // MARK: Once a second

    /// `posted`: when a notification already told that a chat waits, by session.
    /// `changed`: when each helper's log, and each chat's own, was last written (by helper id and by session id).
    func update(_ live: [SessionState], pending: [ApprovalCenter.Pending], tasks: [CommandsStore.TaskRow], changed: [String: Double], posted: [String: Double] = [:], name: (SessionState) -> String, now: Double) {
        if lastTick > 0, now - lastTick > Self.slept { awakeSince = now }
        lastTick = now
        guard StopAlerts.isOn else {
            if !(stuck.isEmpty && waits.isEmpty && hanging.isEmpty && asking == nil && verdicts.isEmpty) { stuck = []; waits = []; hanging = []; asking = nil; verdicts = [:] }
            return
        }
        let limit = Double(StopAlerts.minutes) * 60
        var waiting: [AgentStop] = [], quiet: [AgentStop] = [], hung: [AgentStop] = [], next: [Double] = [], seen = Set<String>(), unread: [(SessionState, String?)] = []
        for s in live where !s.id.hasPrefix("watch-") {
            let asks = s.phase == .waiting || pending.contains(where: { $0.request.session == s.id }) ? BranchesModel.source(s, pending: pending, tasks: []).asks : []
            for ask in asks {
                let own = pending.contains { $0.request.session == s.id && $0.request.agent == ask.agent && $0.request.since == ask.since }
                let stop = AgentStop(kind: .waits, session: s.id, agent: ask.agent, name: AgentNames.helper(ask.agent, in: s) ?? name(s), chat: name(s), since: ask.since, question: own ? ask.text : nil)
                if now - ask.since >= limit { waiting.append(stop) } else { next.append(ask.since + limit) }
            }
            // Only Claude Code keeps logs that can say whether something runs. An automatic run without one is marked once
            // it has reported nothing for that long.
            guard s.kind == .claude, s.transcriptPath != nil else {
                if s.isAutomatic, s.phase == .working, asks.isEmpty, now - max(s.updatedAt, awakeSince) >= limit {
                    hung.append(AgentStop(kind: .stuck, session: s.id, agent: nil, name: name(s), chat: name(s), since: s.updatedAt))
                }
                continue
            }
            var candidates: [String?] = s.runningAgents.map(\.id)
            if s.phase == .working, candidates.isEmpty { candidates = [nil] }
            for id in candidates {
                guard let mtime = changed[id ?? s.id], !asks.contains(where: { $0.agent == id }),
                      !tasks.contains(where: { $0.sessionId == s.id && $0.agent == id && $0.kind != .agent && $0.isRunning }) else { continue }
                let key = "\(s.id)/\(id ?? BranchRun.chat)"
                seen.insert(key)
                guard now - max(mtime, awakeSince) >= limit else { if !s.isAutomatic { next.append(max(mtime, awakeSince) + limit) }; continue }
                if let v = verdicts[key], v.mtime == mtime, v.quietSince != nil || now - v.readAt < Self.again {
                    guard let since = v.quietSince else { continue }
                    guard now - max(since, awakeSince) >= limit else { if !s.isAutomatic { next.append(max(since, awakeSince) + limit) }; continue }
                    let stop = AgentStop(kind: .stuck, session: s.id, agent: id, name: AgentNames.helper(id, in: s) ?? name(s), chat: name(s), since: since)
                    if s.isAutomatic { hung.append(stop) } else { quiet.append(stop) }
                } else { unread.append((s, id)) }
            }
        }
        if verdicts.count > seen.count { verdicts = verdicts.filter { seen.contains($0.key) } }
        // Your own chats first: many quiet runs never keep you waiting for word of one of them.
        let mine = unread.filter { !$0.0.isAutomatic }
        read(mine + unread.filter { $0.0.isAutomatic }, tasks: tasks, changed: changed, now: now)

        quiet = AgentWatch.order(quiet); waiting = AgentWatch.order(waiting)
        // One whose log is being read is not told of without it: those that stop together are one line.
        let told = mine.isEmpty ? watch.step(waiting + quiet, next: next, now: now) : []
        publish(quiet, waiting)
        hung = AgentWatch.order(hung)
        if hung != hanging { hanging = hung }
        guard !told.isEmpty else { return }
        keep()
        tell(told, posted: posted)
    }

    private func publish(_ quiet: [AgentStop], _ waiting: [AgentStop]) {
        if quiet != stuck { stuck = quiet }
        let off = Set(quiet.filter(watch.isMuted).map(\.id))
        if off != muted { muted = off }
        let still = waiting.filter { !watch.isMuted($0) }
        if still != waits { waits = still }
        if let asking, !still.contains(where: { $0.id == asking.id }) { self.asking = nil }
    }

    // MARK: Reading

    private func read(_ list: [(SessionState, String?)], tasks: [CommandsStore.TaskRow], changed: [String: Double], now: Double) {
        guard !isReading, let first = list.first else { return }
        isReading = true; reads += 1
        // One chat at a time; its log tells of all its agents.
        let s = first.0, ids = list.filter { $0.0.id == s.id }.map(\.1)
        let source = BranchesModel.source(s, pending: [], tasks: tasks)
        // The scan of background commands rests while the screen is locked or it is off in Setup: their log knows them too.
        let looks = !CommandsStore.isEnabled || BuildPolling.isScreenLocked
        Task {
            let run = await BranchReader().run(source, changed: nil, now: now)
            var busy = Set<String>()
            if looks, let path = source.transcript { busy = await Task.detached(priority: .utility) { Self.withCommands(ids, chat: path) }.value }
            for id in ids {
                let who = id ?? BranchRun.chat
                verdicts["\(s.id)/\(who)"] = Verdict(mtime: changed[id ?? s.id] ?? 0, readAt: now, quietSince: busy.contains(who) ? nil : run.quietSince(who, at: now))
            }
            isReading = false
        }
    }

    /// Those with a command that runs behind them, by their own logs.
    private nonisolated static func withCommands(_ ids: [String?], chat: String) -> Set<String> {
        Set(ids.filter { id in
            let log = BackgroundTaskLog(path: id.map { "\(BranchReader.folder(of: chat))/agent-\($0).jsonl" } ?? chat)
            _ = log.refresh()
            return log.tasks.contains { $0.kind != .agent && $0.end == nil }
        }.map { $0 ?? BranchRun.chat })
    }

    // MARK: Telling, and "Not now"

    private func tell(_ stops: [AgentStop], posted: [String: Double]) {
        NotchLog.append("agents stand still: \(stops.filter { $0.kind == .waits }.count) wait, \(stops.filter { $0.kind == .stuck }.count) stuck")
        if Notifier.mayPostAlerts {
            // The screen was locked already when it began to wait, and that was told: not twice.
            let news = stops.filter { stop in stop.kind == .stuck || !(posted[stop.session].map { $0 >= stop.since - 5 } ?? false) }
            if !news.isEmpty { noticed = news; Notifier.shared.postStops(news) }
            return
        }
        onTell?(stops)
    }

    /// The notch opened for a question: it stands first until it is answered, put off or the notch closes.
    func show(_ stop: AgentStop?) { if asking != stop { asking = stop } }

    /// A button of the notification. `open` brings a chat to the front.
    func answerNotice(notNow no: Bool, open: (String) -> Void) {
        guard let first = noticed.first else { return }
        if no { notNow(noticed) } else if first.kind == .waits { open(first.session) } else { AgentsAim.open(noticed) }
        noticed = []
    }

    /// Quiet until they move and stop again.
    func notNow(_ stops: [AgentStop]) {
        watch.mute(stops)
        keep()
        if let asking, stops.contains(where: { $0.id == asking.id }) { self.asking = nil }
        publish(stuck, waits)
    }

    private func keep() { defaults.set(watch.told, forKey: Self.toldKey); defaults.set(watch.muted, forKey: Self.mutedKey) }

    var isIdleForCheck: Bool { !isReading }
    /// Made-up stops, for a check; nothing is kept.
    func injectForCheck(stuck: [AgentStop], waits: [AgentStop] = [], notNow: [AgentStop] = [], hanging: [AgentStop] = []) {
        watch.mute(notNow)
        self.hanging = hanging
        publish(AgentWatch.order(stuck), AgentWatch.order(waits))
    }
}
