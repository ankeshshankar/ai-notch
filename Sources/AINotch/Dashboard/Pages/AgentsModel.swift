import Combine
import DashCore
import NotchCore
import SwiftUI

/// The clicks the page can make. Every one goes to what the app already has; the approval centre checks each answer again.
struct AgentsActions {
    var answer: (_ id: String, _ decision: ApprovalDecision, _ option: String?) -> Void = { _, _, _ in }
    var submit: (_ id: String, _ picks: [[String]]) -> Void = { _, _ in }
    var open: (_ session: String) -> Void = { _ in }
    var stop: (_ session: String) -> Void = { _ in }
    var pause: (_ session: String) -> Void = { _ in }
    var note: (_ session: String) -> Void = { _ in }
    var lines: (_ file: String, _ transcript: String) async -> [AgentsFiles.Line] = { _, _ in [] }
    /// The card with everything known about a chat; nil leaves "All details" out.
    var details: ((_ session: String) -> AnyView)?
}

/// Reads the stores into the page's values, and only while the page can be seen. A change rebuilds it at most every
/// quarter second; equal values are dropped. `now` moves every 15 s: the shortest time shown is a minute.
@MainActor
final class AgentsPageModel: ObservableObject {
    @Published private(set) var snapshot = AgentsSnapshot(source: .reading)
    @Published private(set) var asks: [AgentsAsk] = []
    @Published private(set) var detail: AgentsDetail?
    @Published private(set) var files: AgentsFiles.Answer = .reading
    @Published private(set) var now = Date().timeIntervalSince1970
    @Published var picked: String? { didSet { if picked != oldValue { showDetail(new: true) } } }
    private(set) var actions = AgentsActions()

    private weak var sessions: SessionStore?
    private let reader = AgentsReaders.files
    private var lanes: [String: DayLane] = [:]
    private var isLoaded = false
    private var isVisible = false
    private var cancellables = Set<AnyCancellable>()
    private var clock: Timer?
    private var reading: Task<Void, Never>?, filing: Task<Void, Never>?
    private let sample: AgentsSample?

    init(_ sessions: SessionStore, details: ((String) -> AnyView)? = nil) {
        sample = nil
        self.sessions = sessions
        let center = sessions.approvals, controls = AgentControls.shared, reader = reader
        func with(_ id: String, _ act: (SessionState, SessionStore) -> Void) { if let s = sessions.sessions.first(where: { $0.id == id }) { act(s, sessions) } }
        actions = AgentsActions(
            answer: { [weak center] in center?.answer($0, $1, option: $2) },
            submit: { [weak center] in center?.answerQuestions($0, picks: $1) },
            open: { id in with(id) { s, _ in Jump.to(s) } },
            stop: { id in with(id) { s, _ in controls.stop(s) } },
            pause: { id in with(id) { s, _ in controls.togglePause(s) } },
            note: { id in with(id) { s, store in controls.askNote(s, title: store.title(of: s)) } },
            lines: { await reader.lines(of: $0, transcript: $1) }, details: details)
    }

    /// Fixed data, for pictures and checks. Nil: the app has no session store, so there is nothing to read.
    init(_ sample: AgentsSample?, actions: AgentsActions = AgentsActions()) {
        self.sample = sample ?? AgentsSample(snapshot: AgentsSnapshot(source: .off(reason: "This window has no chats to read.")), now: Date().timeIntervalSince1970)
        guard let s = self.sample else { return }
        now = s.now; snapshot = s.snapshot; asks = s.asks; picked = s.picked
        self.actions = actions
        self.actions.lines = { _, _ in s.lines }
        showDetail(new: true)
    }

    var selected: AgentsRow? { snapshot.row(picked) ?? snapshot.row(snapshot.first) }

    // MARK: Reading

    func setVisible(_ on: Bool) {
        guard on != isVisible, sample == nil, let sessions else { return }
        isVisible = on
        clock?.invalidate(); clock = nil; cancellables.removeAll(); reading?.cancel(); filing?.cancel()
        guard on else { return }
        rebuild()
        clock = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.rebuild() } }
        clock?.tolerance = 3
        let changes: [AnyPublisher<Void, Never>] = [
            sessions.dashChanges,
            sessions.dayHistory.changes.$revision.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            sessions.$titles.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            CommandsStore.shared.$tasks.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            AgentControls.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
            StopWatcher.shared.$hanging.dropFirst().map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(changes).debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.rebuild() } }.store(in: &cancellables)
        // A prompt that came or went shows at once: the card must never stand for one that is gone.
        sessions.approvals.$pending.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.rebuild() } }.store(in: &cancellables)
    }

    func rebuild() {
        guard isVisible, let sessions else { return }
        let time = Date().timeIntervalSince1970, shown = sessions.shown
        draw(shown, sessions, time)
        // The history may read a file: off the main thread, and only the last request for it counts.
        let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: time)).timeIntervalSince1970
        let from = min(midnight, shown.compactMap(\.turnStartedAt).min() ?? midnight), store = sessions.dayHistory
        reading?.cancel()
        reading = Task { [weak self] in
            let (day, loaded) = await Task.detached(priority: .userInitiated) { (store.lanes(from: from, to: time), store.isLoaded) }.value
            guard !Task.isCancelled, let self, self.isVisible else { return }
            let next = Dictionary(day.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            guard next != self.lanes || loaded != self.isLoaded else { return }
            self.lanes = next; self.isLoaded = loaded
            self.draw(sessions.shown, sessions, time)
        }
    }

    private func draw(_ shown: [SessionState], _ sessions: SessionStore, _ time: Double) {
        let asking = Dictionary(sessions.approvals.pending.map { ($0.request.session, $0.request.since) }, uniquingKeysWith: min)
        let hanging = Dictionary(StopWatcher.shared.hanging.map { ($0.session, $0.since) }, uniquingKeysWith: min)
        let next = AgentsSnapshot.live(shown, folded: sessions.automatic, title: sessions.title(of:), lanes: lanes, tasks: CommandsStore.shared, asking: asking, hanging: hanging, now: time)
        if next != snapshot { snapshot = next }
        now = time
        readAsks()
        showDetail(new: false)
    }

    private func readAsks() {
        guard isVisible, let sessions else { return }
        let next = AgentsAsk.all(pending: sessions.approvals.pending, sessions: sessions.sessions, waiting: sessions.shown, title: sessions.title(of:))
        if next != asks { asks = next }
    }

    private func showDetail(new: Bool) {
        guard let row = selected else { detail = nil; return }
        if let sample { detail = sample.detail[row.id] ?? AgentsDetail(id: row.id, history: .none); files = sample.files[row.id] ?? .unknown; return }
        let isOther = detail?.id != row.id
        let next = AgentsDetail.make(row, lane: lanes[row.id], isLoaded: isLoaded)
        if next != detail { detail = next }
        guard isVisible, let path = row.transcript else { filing?.cancel(); files = .unknown; return }
        if isOther { files = .reading }
        filing?.cancel()
        filing = Task { [weak self, reader] in
            let answer = await reader.files(of: path)
            guard !Task.isCancelled, let self, self.selected?.id == row.id, answer != self.files else { return }
            self.files = answer
        }
    }
}

extension AgentsSnapshot {
    @MainActor
    static func live(_ shown: [SessionState], folded: [SessionState] = [], title: (SessionState) -> String, lanes: [String: DayLane], tasks: CommandsStore, asking: [String: Double], hanging: [String: Double] = [:], now: Double) -> AgentsSnapshot {
        let controls = AgentControls.shared, names = Dictionary((folded + shown).map { ($0.id, title($0)) }, uniquingKeysWith: { $1 })
        let attached = tasks.agentTasks, starts = ChatStarts.of(shown + folded)
        func row(_ state: SessionState) -> AgentsRow {
            let lane = lanes[state.id], kind = AgentControls.kind(of: state)
            var row = AgentsRow(id: state.id, name: names[state.id] ?? state.project, place: RepoName.shown(state.project), tone: tone(state, now: now), doing: AgentsWords.doing(state, lane: lane), times: AgentTimes(state, chatStart: starts[state.id]), lastRequest: state.lastTurnSeconds)
            row.parent = state.parentId
            row.kids = AgentsKids.of(state, tasks: attached[state.id], rows: Dictionary(tasks.tasks.filter { $0.sessionId == state.id }.map { ($0.taskId, $0) }, uniquingKeysWith: { $1 }), now: now)
            row.memory = state.contextPercent; row.isCompacting = state.isCompacting(at: now); row.isTight = state.contextLevel != .normal
            row.model = state.model.map(modelName)
            row.controls = AgentsControls(canAsk: kind != .none && (state.phase != .idle || controls.isPaused(state)), takesNote: kind == .hooked, quits: kind == .process,
                                          isPaused: controls.isPaused(state), isStopping: controls.isStopping(state), hasNote: controls.hasNote(state), trouble: controls.troubled.contains(state.id))
            row.canOpen = state.appBundleId != nil
            row.agent = state.kind.name
            // The one who has helpers out looks after them: it has the tablet.
            row.work = min(StudioMap.tool(state, phrase: row.doing).rawValue, 5)
            row.transcript = state.kind == .claude ? state.transcriptPath : nil
            if controls.isPaused(state), state.phase == .working { row.doing = "Paused" }
            // A prompt of its own waits, whatever its last state says: the shared count has it as waiting too.
            if state.phase != .waiting, let since = asking[state.id] { row.tone = .waiting; row.doing = "Waiting for you"; row.times.step = since }
            return row
        }
        var s = AgentsSnapshot()
        s.rows = shown.map { state in
            var row = row(state)
            // A run that asks for something stands among your chats while it does.
            if let parent = state.parentId.flatMap({ names[$0] }) { row.place += ", started by \(parent)" } else if state.isAutomatic { row.place += ", started by a program" }
            return row
        }.sorted(by: before)
        // The same count as on Today: what ran since midnight.
        let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        let day = lanes.values.filter { $0.requests.contains { ($0.end ?? now) >= midnight } }, runs = Dictionary(folded.map { state in
            var row = row(state)
            if let since = hanging[state.id] { row.isHanging = true; row.doing = "Looks stuck, quiet for \(AgentsWords.length(now - since))" }
            return (state.id, row)
        }, uniquingKeysWith: { $1 })
        s.put(AutomaticRuns(day: day, folded: folded, shown: shown), live: runs, lanes: lanes, names: names, now: now)
        (s.helpers, s.background) = AgentsKids.running(shown, tasks: attached)
        return s
    }

    /// The chats that wait or run now, as the page counts them: the number beside its name in the sidebar.
    static func active(_ shown: [SessionState], asking: Set<String>, now: Double) -> Int {
        shown.count { asking.contains($0.id) || [.waiting, .working].contains(tone($0, now: now)) }
    }

    /// Finished counts for as long as the app calls a chat ready to read; then it is idle.
    static func tone(_ s: SessionState, now: Double) -> DKTone {
        switch s.phase {
        case .waiting: .waiting
        case .working: .working
        case .idle: s.isFailed ? .failed : s.finishedAt.map { now - $0 < AgentGroups.readyFor } ?? false ? .done : .idle
        }
    }
}

extension AgentsAsk {
    /// The prompts the app can answer, oldest first, then the chats that wait in their own window.
    static func all(pending: [ApprovalCenter.Pending], sessions: [SessionState], waiting: [SessionState], title: (SessionState) -> String) -> [AgentsAsk] {
        let asked = Set(pending.map(\.request.session))
        return pending.map { p in
            let state = sessions.first { $0.id == p.request.session }
            return AgentsAsk(id: p.id, session: p.request.session, chat: state.map(title) ?? "A chat", since: p.request.since, pending: p,
                             plain: p.request.tool == "Bash" ? CommandPlain.lookup(command: p.request.detail, in: state?.commandNotes) : nil, fromHelper: p.request.agent != nil)
        } + waiting.filter { $0.phase == .waiting && !asked.contains($0.id) }.sorted { ($0.waitingSince ?? $0.updatedAt, $0.id) < ($1.waitingSince ?? $1.updatedAt, $1.id) }.map { s in
            AgentsAsk(id: "chat-" + s.id, session: s.id, chat: title(s), since: s.waitingSince ?? s.updatedAt, reason: reason(s.waitingFor))
        }
    }
    static func reason(_ r: String?) -> String {
        switch r {
        case nil, "", "you": "Answer it in its own window."
        case "permission": "It asks for permission in its own window."
        case let r?: r.prefix(1).uppercased() + r.dropFirst() + ", in its own window."
        }
    }
}
