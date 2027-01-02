import Combine
import DashCore
import NotchCore
import SwiftUI

/// How the Agents page shows its agents.
enum AgentsLook: String {
    case list, branches
    /// Where the last choice is kept.
    static let key = "dashboard.agents.look"
}

/// Words that fly along a branch once: an agent begins, or its result comes back.
struct BranchPill: Identifiable, Equatable {
    var id: String
    var agent: String
    var words: String
    var isBack: Bool
    /// What you said to its question, and when: it stands on the line there.
    var said: Double? = nil
}

/// The Branches view's values: one chat's run, as it is now or as it was at a moment of the replay. Reads only while the
/// view can be seen: a write to the chat's logs or a hook event wakes it, and with neither only the clock moves.
@MainActor
final class BranchesModel: ObservableObject {
    /// Nil until the chat's logs were read.
    @Published private(set) var run: BranchRun? { didSet { told = nil } }
    @Published private(set) var chat: String?
    @Published private(set) var sides = BranchLayout.Sides()
    @Published private(set) var now: Double
    @Published private(set) var pills: [BranchPill] = []

    /// Show every finished agent's own line.
    @Published var all = false
    /// Only the last 20 minutes.
    @Published var near = false { didSet { if near != oldValue { startClock() } } }
    @Published var selected: String?
    @Published var filter: BranchState.Kind?
    /// The moment shown in the replay; nil: live.
    @Published private(set) var replay: Double?
    @Published private(set) var isPlaying = false

    static let nearSpan: Double = 1200
    /// A replay of the whole run takes this long.
    static let playTime: Double = 40
    static let pillTime: Double = 1.6
    /// Not more than one read in this time, however much happens; one of several chats on a map is read more calmly.
    static let pace: Double = 0.4, lanePace: Double = 1

    private weak var sessions: SessionStore?
    private var reader: (chat: String, it: BranchReader)?
    private var source: BranchSource?
    private var watch: FolderWatch?, watched: [String] = []
    private var cancellables = Set<AnyCancellable>()
    private var clock: Timer?
    private var isOn = false
    private var changed: Set<String>? = []
    private var isReading = false, isQueued = false
    private var lastRead = 0.0
    private(set) var reads = 0
    private let isSample: Bool
    /// A lane's model stays with its own chat.
    private let isBound: Bool
    /// It is one lane of several: they share one clock, and words do not fly.
    var isLane = false { didSet { if isLane != oldValue { stopPlaying(); replay = nil; pills = []; if !isLane { now = max(now, isSample ? now : Date().timeIntervalSince1970) }; startClock() } } }

    init(_ sessions: SessionStore) { self.sessions = sessions; now = Date().timeIntervalSince1970; isSample = false; isBound = false }
    init(_ sessions: SessionStore, only chat: String) { self.sessions = sessions; now = Date().timeIntervalSince1970; isSample = false; isBound = true; self.chat = chat }
    /// Fixed data, for pictures and checks.
    init(sample run: BranchRun?, chat: String?, now: Double) {
        isSample = true; isBound = true; self.now = now; self.run = run; self.chat = chat
        if let run { sides.give(run, at: now) }
    }

    // MARK: The moment shown

    /// The newest moment there is: now while anyone is at work, else when the last one ended.
    var end: Double {
        guard let run else { return now }
        if run.agents.values.contains(where: { $0.to == nil }) { return max(now, run.start + 1) }
        return min(now, run.agents.values.compactMap(\.to).max() ?? now)
    }
    var isLive: Bool { replay == nil }
    /// Somebody is at work now: the map ends at "Now", else at the time it all ended.
    var isGoing: Bool { run?.agents.values.contains { $0.to == nil } ?? false }
    var at: Double { min(replay ?? end, end) }
    var start: Double { let from = run?.start ?? at; return near ? max(from, at - Self.nearSpan) : from }

    /// What happened up to a moment, for the time line. It is asked for at every step of the replay and stays the same.
    func happened(until end: Double) -> (moments: [BranchRun.Moment], waits: [ClosedRange<Double>]) {
        if let told, told.end == end { return (told.moments, told.waits) }
        let moments = run?.moments(until: end) ?? [], waits = run?.waits(until: end) ?? []
        told = (end, moments, waits)
        return (moments, waits)
    }
    private var told: (end: Double, moments: [BranchRun.Moment], waits: [ClosedRange<Double>])?

    // MARK: Replay

    func seek(_ t: Double) {
        let from = at
        replay = min(max(t, run?.start ?? t), end)
        if replay ?? 0 < from { pills = [] }
    }
    func goLive() { stopPlaying(); replay = nil; pills = [] }
    /// `byHand`: nothing moves it but `advance`, for pictures and checks.
    func play(byHand: Bool = false) {
        guard let run, end > run.start else { return }
        if replay == nil || at >= end - 1 { replay = run.start }
        isPlaying = true
        if !byHand { DashPulse.shared.add(self) { [weak self] in self?.advance($0) } }
    }
    func pause() { stopPlaying() }
    /// One step of the replay. It stops at the end; a click on "Back to live" leaves it.
    func advance(_ seconds: Double) {
        guard isPlaying, let run else { return }
        let from = at, to = min(end, from + (end - run.start) / Self.playTime * seconds)
        replay = to
        tell(run, from: from, to: to)
        if to >= end { stopPlaying() }
    }
    private func stopPlaying() { DashPulse.shared.remove(self); isPlaying = false }

    /// The pills of what happened between two moments.
    private func tell(_ run: BranchRun, from: Double, to until: Double, before: BranchRun? = nil) {
        var new: [BranchPill] = []
        for a in run.agents.values where a.id != BranchRun.chat {
            if a.from > from, a.from <= until, before?.agents[a.id] == nil { new.append(.init(id: a.id + "-starts", agent: a.id, words: "\(a.name) starts", isBack: false)) }
            if let end = a.to, end > from, end <= until, before == nil || before?.agents[a.id]?.to == nil { new.append(.init(id: a.id + "-back", agent: a.id, words: a.resultWords, isBack: true)) }
        }
        for a in run.agents.values {
            for ask in a.asks {
                guard let to = ask.to, to > from, to <= until else { continue }
                if let before {
                    // Now: once what you said is known, and only then.
                    let was = before.agents[a.id]?.asks.first { abs($0.from - ask.from) < 5 }
                    guard ask.answer != .unknown, was?.to == nil || was?.answer == .unknown else { continue }
                }
                new.append(.init(id: "\(a.id)-said-\(Int(ask.from))", agent: a.id, words: ask.words, isBack: false, said: to))
            }
        }
        let news = new.filter { n in !pills.contains { $0.id == n.id } }.prefix(3)
        guard !news.isEmpty else { return }
        pills += news
        let gone = Set(news.map(\.id))
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pillTime) { [weak self] in MainActor.assumeIsolated { self?.pills.removeAll { gone.contains($0.id) } } }
    }

    // MARK: Which chat

    /// The chat that needs you, else the one most lately at work, one with agents before one without.
    static func pick(_ chats: [SessionState], asking: Set<String>) -> String? {
        func rank(_ s: SessionState) -> (Int, Double) {
            let agents = !s.runningAgents.isEmpty
            return (asking.contains(s.id) || s.phase == .waiting ? 3 : agents ? 2 : s.phase == .working ? 1 : 0, s.updatedAt)
        }
        return chats.max { rank($0) < rank($1) }?.id
    }

    func choose(_ id: String?) {
        guard !isSample, let sessions, isOn else { return }
        guard !isBound else { return look() }
        let shown = sessions.shown
        let next = id.flatMap { id in shown.first { $0.id == id }?.id } ?? chat.flatMap { id in shown.first { $0.id == id }?.id }
            ?? Self.pick(shown, asking: Set(sessions.approvals.pending.map(\.request.session)))
        if next != chat {
            stopPlaying(); replay = nil; selected = nil; filter = nil; pills = []
            run = nil; sides = .init(); chat = next; source = nil
        }
        look()
    }

    // MARK: Reading

    func setOn(_ on: Bool, picked: String?) {
        guard !isSample, let sessions, on != isOn else { return }
        isOn = on
        cancellables.removeAll(); clock?.invalidate(); clock = nil; watch = nil; watched = []; source = nil
        guard on else { stopPlaying(); pills = []; return }
        choose(picked)
        sessions.$sessions.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.look() } }.store(in: &cancellables)
        sessions.approvals.$pending.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.look() } }.store(in: &cancellables)
        CommandsStore.shared.$tasks.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.look() } }.store(in: &cancellables)
        startClock()
    }

    private func startClock() {
        clock?.invalidate(); clock = nil
        guard isOn, !isLane else { return }
        // Lengths are in whole minutes; the near view's scale moves faster.
        clock = Timer.scheduledTimer(withTimeInterval: near ? 5 : 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.isGoing, self.isLive { self.now = Date().timeIntervalSince1970 } }
        }
        clock?.tolerance = near ? 1 : 3
    }

    /// The chat's state as the hooks have it now. The same as before is no reason to read or draw anything.
    private func look() {
        guard isOn, let sessions, let chat, let state = sessions.sessions.first(where: { $0.id == chat }) else {
            if isOn, !isBound, chat != nil, sessions?.sessions.contains(where: { $0.id == chat }) == false { self.chat = nil; run = nil; source = nil; choose(nil) }
            return
        }
        let next = Self.source(state, pending: sessions.approvals.pending, tasks: CommandsStore.shared.tasks)
        guard next != source else { return }
        source = next
        follow(next.transcript)
        poke([])
    }

    static func source(_ s: SessionState, pending: [ApprovalCenter.Pending], tasks: [CommandsStore.TaskRow]) -> BranchSource {
        var out = BranchSource(id: s.id, transcript: s.kind == .claude ? s.transcriptPath : nil, isWorking: s.phase != .idle, startedAt: s.startedAt, turnStartedAt: s.turnStartedAt,
                               finishedAt: s.phase == .idle ? s.finishedAt ?? s.updatedAt : nil, firstPrompt: s.firstPrompt, model: s.model, agents: s.agents)
        // Its counters are not drawn: without this every event of any kind would be news.
        for i in out.agents.indices { out.agents[i].toolCount = 0; out.agents[i].mcp = [:]; out.agents[i].lastCwd = nil; out.agents[i].workDir = nil; out.agents[i].actingRoot = nil }
        for p in pending where p.request.session == s.id {
            let ask = AgentsAsk(id: p.id, session: s.id, chat: "", since: p.request.since, pending: p, plain: p.request.tool == "Bash" ? AgentText.note(CommandPlain.lookup(command: p.request.detail, in: s.commandNotes)) : nil)
            out.asks.append(.init(agent: p.request.agent, text: AgentText.line(ask.title) ?? "It asks you something", since: p.request.since, tool: p.request.tool))
        }
        if s.phase == .waiting {
            for w in s.waits ?? [] where !out.asks.contains(where: { $0.agent == w.agent }) { out.asks.append(.init(agent: w.agent, text: BranchSource.elsewhere, since: w.since, tool: w.tool)) }
            if out.asks.isEmpty { out.asks.append(.init(agent: nil, text: BranchSource.elsewhere, since: s.waitingSince ?? s.updatedAt)) }
        }
        out.works = tasks.filter { $0.sessionId == s.id && $0.kind != .agent }.map { t in
            .init(agent: t.agent, what: t.plain.flatMap(AgentText.note).map { "Running a command: \($0)" } ?? "Running a command", from: t.start, to: t.end == nil ? nil : t.endedAt ?? t.start)
        }
        return out
    }

    private func follow(_ transcript: String?) {
        guard let transcript else { watch = nil; watched = []; return }
        // The folder comes with the first agent; watching begins again then.
        let folder = (transcript as NSString).deletingPathExtension
        let paths = [transcript, folder].filter { FileManager.default.fileExists(atPath: $0) }
        guard paths != watched else { return }
        watched = paths
        changed = nil
        watch = paths.isEmpty ? nil : FolderWatch(paths) { [weak self] files in
            let mine = files.filter { $0 == transcript || $0.contains("/subagents/") && !$0.contains("/model-calls/") && ($0.hasSuffix(".jsonl") || $0.hasSuffix(".meta.json")) }
            guard !mine.isEmpty else { return }
            Task { @MainActor in self?.poke(mine) }
        }
    }

    /// Something changed: read it at once, or as soon as the last read is long enough ago.
    private func poke(_ files: Set<String>) {
        guard isOn else { return }
        changed = changed.map { $0.union(files) }
        guard !isReading, !isQueued else { return }
        isQueued = true
        let wait = max(0.02, lastRead + (isLane ? Self.lanePace : Self.pace) - Date().timeIntervalSince1970)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in MainActor.assumeIsolated { self?.read() } }
    }

    private func read() {
        isQueued = false
        guard isOn, let source else { return }
        let files = changed, time = Date().timeIntervalSince1970
        changed = []; isReading = true; lastRead = time; reads += 1
        // Until the first answer is there every file counts as changed.
        let isFirst = run == nil
        // Kept from the page's last visit: it reads only what is new since.
        let held = reader.flatMap { $0.chat == source.id ? $0.it : nil } ?? AgentsReaders.run(of: source.id)
        reader = (source.id, held)
        Task { [weak self] in
            let next = await held.run(source, changed: isFirst ? nil : files, now: time)
            guard let self else { return }
            self.isReading = false
            if self.isOn, source.id == self.chat { self.take(next, at: time) }
            if self.changed.map({ !$0.isEmpty }) ?? true || self.source != source { self.poke([]) }
        }
    }

    private func take(_ next: BranchRun, at time: Double) {
        let before = run
        // A lane's clock is the one they share: with nothing new in it, it is not drawn again.
        if !isLane { now = max(now, time) }
        guard next != before else { return }
        now = max(now, time)
        run = next
        sides.give(next, at: end)
        if let selected, next.agents[selected] == nil { self.selected = nil }
        // Only what happened just now flies along its branch: what the logs tell of earlier is simply there.
        if let before, isLive, !isLane { tell(next, from: time - 10, to: time + 1, before: before) }
    }

    /// Reads a real chat once, for a picture or a check.
    static func once(_ state: SessionState, now: Double) async -> BranchRun {
        await BranchReader().run(source(state, pending: [], tasks: []), changed: nil, now: now)
    }
}

/// The lines glide to their new places when an agent comes or goes, and the names along them when something came in their way,
/// for a third of a second; the rest of the time nothing runs.
@MainActor
final class BranchEase: ObservableObject {
    @Published private(set) var y: [String: Double] = [:]
    /// How far along its line each name stands just now.
    @Published private(set) var along: [String: Double] = [:]
    /// Where the names were put last: the next map begins with these. Nothing is drawn by it, so it tells nobody.
    private(set) var words: [String: BranchLayout.Label] = [:]
    private var from: [String: Double] = [:], to: [String: Double] = [:], began = 0.0
    private var ways: [String: Way] = [:]
    nonisolated static let time = 0.35
    /// A name that gives way by less is there at once: the clock takes the whole map along by as much.
    nonisolated static let least = 6.0

    /// One name's way to its place.
    private struct Way {
        var from: Double, to: Double, began = 0.0
        func at(_ now: Double) -> Double { from + (to - from) * BranchEase.part(now - began) }
    }
    /// How much of the way is done after `passed` seconds.
    nonisolated private static func part(_ passed: Double) -> Double { 1 - pow(1 - min(1, max(0, passed / time)), 3) }

    func go(_ next: [String: Double], parent: (String) -> String?, still: Bool) {
        guard next != to else { return }
        // A new line grows out of its parent's.
        var start = next
        if !still, !y.isEmpty { for id in next.keys { start[id] = y[id] ?? parent(id).flatMap { y[$0] } ?? next[id] } }
        to = next
        // A height that only gave way by a hair is not worth a glide.
        guard start.contains(where: { abs($0.value - (next[$0.key] ?? 0)) > 0.5 }) else { from = next; y = next; return }
        from = start; y = start; began = CACurrentMediaTime()
        run()
    }

    /// The names' places on the newest map. One that is new stands at its place at once, and so does one that only gave way
    /// a little, as they do while the clock goes on.
    func stand(_ labels: [String: BranchLayout.Label], still: Bool) {
        words = labels
        let now = CACurrentMediaTime()
        var next: [String: Way] = [:]
        for (id, label) in labels {
            let end = label.along
            guard !still, var way = ways[id] else { next[id] = Way(from: end, to: end); continue }
            if abs(end - way.to) > Self.least { way = Way(from: way.at(now), to: end, began: now) } else if now - way.began < Self.time { way.to = end } else { way = Way(from: end, to: end) }
            next[id] = way
        }
        ways = next
        show(at: now)
        if isOnTheWay(now) { run() }
    }

    private func isOnTheWay(_ now: Double) -> Bool { ways.values.contains { $0.from != $0.to && now - $0.began < Self.time } }
    private func show(at now: Double) { let next = ways.mapValues { $0.at(now) }; if next != along { along = next } }

    private func run() { DashPulse.shared.add(self) { [weak self] _ in self?.step() } }
    private func step() {
        let now = CACurrentMediaTime(), e = Self.part(now - began)
        let lines = Dictionary(uniqueKeysWithValues: to.map { id, end in let begin = from[id] ?? end; return (id, begin + (end - begin) * e) })
        if lines != y { y = lines }
        show(at: now)
        if now - began >= Self.time, !isOnTheWay(now) { DashPulse.shared.remove(self) }
    }
}
