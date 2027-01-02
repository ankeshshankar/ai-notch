import AppKit
import BoardCore
import Combine
import DashCore
import NotchCore
import SwiftUI

/// Reads the stores into a `TodaySnapshot`, and only while the page can be seen. A change of a store rebuilds it at most
/// every quarter second; a snapshot that is the same is dropped. `now` moves every 15 s: at one hour on a wide window
/// that is four points, and a lane is one Canvas.
@MainActor
final class TodayModel: ObservableObject {
    @Published private(set) var snapshot = TodaySnapshot()
    @Published private(set) var now = Date().timeIntervalSince1970
    @Published var span: TodaySpan = .hour { didSet { if span != oldValue { rebuild() } } }
    /// While words are searched for, the whole day is read; the time chosen stays as it is.
    var isSearching = false { didSet { if isSearching != oldValue { rebuild() } } }
    /// The one opened lane.
    @Published var open: String? { didSet { if open != oldValue { readFiles(isNew: true) } } }
    /// The files the opened lane's chat changed with its edit tools.
    @Published private(set) var files = AgentsFiles.Answer.unknown
    private var filing: Task<Void, Never>?
    /// Read again was pressed: until every source has answered since then, and a moment after.
    enum Again: Equatable { case no, reading, done(at: Double) }
    @Published private(set) var again = Again.no
    private var asked = 0.0

    /// The clicks a prompt card can make; they go to the app's one ApprovalCenter, which checks each again.
    struct Answers {
        var answer: (_ id: String, _ decision: ApprovalDecision, _ option: String?) -> Void = { _, _, _ in }
        var submit: (_ id: String, _ picks: [[String]]) -> Void = { _, _ in }
    }
    var answers = Answers()

    private weak var board: ReleaseBoardModel?
    private var cancellables = Set<AnyCancellable>()
    private var clock: Timer?
    private var isVisible = false
    private var reading: Task<Void, Never>?
    private let fixed: Bool

    init(_ board: ReleaseBoardModel) {
        self.board = board
        fixed = false
        guard !board.fixture, let sessions = board.sessions else {
            // The dashboard on sample data (previews, checks).
            let sample = TodayFixture.today()
            now = sample.now; snapshot = sample.snapshot
            return
        }
        let center = sessions.approvals
        answers = Answers(answer: { [weak center] in center?.answer($0, $1, option: $2) }, submit: { [weak center] in center?.answerQuestions($0, picks: $1) })
    }

    /// Fixed data, for pictures and checks.
    init(_ snapshot: TodaySnapshot, now: Double, span: TodaySpan = .hour, open: String? = nil, again: Again = .no) {
        fixed = true
        self.again = again
        self.snapshot = snapshot; self.now = now; self.span = span; self.open = open
        readFiles(isNew: true)
    }

    /// It follows the real clock; pictures and sample data stand still.
    var isLive: Bool { !fixed && board?.fixture == false }

    /// Fixed data moving on, to measure what "Now" costs.
    func show(_ next: TodaySnapshot, now time: Double) { guard fixed else { return }; if next != snapshot { snapshot = next }; now = time }

    func session(_ id: String) -> SessionState? { board?.sessions?.sessions.first { $0.id == id } }
    func goTo(_ id: String) { if let s = session(id) { Jump.to(s) } }

    /// Out of sight until it happens again; the same mark as Hide in the notch.
    func hide(_ need: TodayNeed) {
        guard !fixed, let board, let sessions = board.sessions, let builds = board.builds, let prod = board.prod, let reviews = board.reviews else { return }
        let found = NeedsYou.make(store: sessions, builds: builds, prod: prod, reviews: reviews).first {
            switch ($0, need) {
            case (.failure(let work), .failure(let f)): work.work == f.id
            case (.stopped(let agent), .stopped(let session, _, _, _)): agent.session == session
            default: false
            }
        }
        if let found { HiddenFailures.shared.hide(found) }
    }

    /// Only of the opened lane, and only what its log has more than at the last look.
    private func readFiles(isNew: Bool) {
        guard !fixed, board?.fixture == false else { files = open.flatMap { TodayFixture.files[$0] }.map { .known($0) } ?? .unknown; return }
        filing?.cancel()
        guard let id = open, let state = session(id), state.kind == .claude, let path = state.transcriptPath else { if files != .unknown { files = .unknown }; return }
        if isNew { files = .reading }
        filing = Task { [weak self] in
            let answer = await AgentsReaders.files.files(of: path)
            guard !Task.isCancelled, let self, self.open == id, answer != self.files else { return }
            self.files = answer
        }
    }

    /// Gives a failure to the chat that works on it; the notch's own hand-over, which checks everything again.
    func send(_ f: TodayFailure) {
        guard !fixed, let id = f.session else { return }
        board?.reviews?.sessionLinks.handOver(f.mark, to: id)
    }

    /// Every source is asked now. The page says so until each has answered; after 20 s it stops saying it.
    func readAgain() {
        guard !fixed, isVisible, let board, !board.fixture else { return }
        asked = Date().timeIntervalSince1970
        again = .reading
        let mine = asked
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in if let self, self.asked == mine, self.again == .reading { self.again = .no } }
    }
    private func checkAgain(_ board: ReleaseBoardModel, _ time: Double) {
        guard again == .reading else { return }
        var read: [Double] = []
        if let b = board.builds { if b.bitbucketOn { read.append(b.bitbucket.fetchedAt) }; if b.easOn { read.append(b.eas.fetchedAt) } }
        if let r = board.reviews, r.isOn { read.append(r.updatedAt) }
        if board.board.linearState != .needsKey { read.append(board.board.linearReadAt) }
        if let p = board.prod?.snapshot, p.access == .ok { read.append(p.monitorsAt) }
        guard !read.isEmpty, read.allSatisfy({ $0 >= asked - 0.5 }) else { return }
        again = .done(at: time)
        let mine = asked
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.35) { [weak self] in if let self, self.asked == mine { self.again = .no } }
    }

    // MARK: Reading

    func setVisible(_ on: Bool) {
        guard on != isVisible, !fixed, let board, !board.fixture, let sessions = board.sessions else { return }
        isVisible = on
        clock?.invalidate(); clock = nil; cancellables.removeAll(); reading?.cancel(); filing?.cancel()
        guard on else { return }
        rebuild()
        clock = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.rebuild() } }
        clock?.tolerance = 3
        var changes: [AnyPublisher<Void, Never>] = [sessions.dashChanges, sessions.dayHistory.changes.$revision.dropFirst().map { _ in () }.eraseToAnyPublisher(), board.board.objectWillChange.map { _ in () }.eraseToAnyPublisher(), CommandsStore.shared.$tasks.dropFirst().map { _ in () }.eraseToAnyPublisher(),
                                                    board.launch.checks.$last.dropFirst().map { LaunchCheck.server($0.checks) }.removeDuplicates().map { _ in () }.eraseToAnyPublisher()]
        if let r = board.reviews {
            changes.append(r.objectWillChange.map { _ in () }.eraseToAnyPublisher())
            changes.append(r.sessionLinks.objectWillChange.map { _ in () }.eraseToAnyPublisher())
        }
        if let b = board.builds { changes.append(b.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
        if let p = board.prod {
            changes.append(p.$snapshot.dropFirst().map { _ in () }.eraseToAnyPublisher())
            changes.append(p.$snoozedUntil.dropFirst().map { _ in () }.eraseToAnyPublisher())
        }
        // Hide on the notch's page takes a failure out of the number here too.
        changes.append(HiddenFailures.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher())
        changes.append(StopWatcher.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher())
        changes.append(Reminders.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher())
        Publishers.MergeMany(changes).debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.rebuild() } }.store(in: &cancellables)
        // A prompt that came or went shows at once: a card must never stand for one that is gone.
        sessions.approvals.$pending.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.rebuild() } }.store(in: &cancellables)
    }

    func rebuild() {
        guard !fixed, isVisible, let board, let sessions = board.sessions else { return }
        let time = Date().timeIntervalSince1970
        let chats = sessions.shown.map { (state: $0, title: sessions.title(of: $0)) }
        var next = Self.read(board, sessions, chats, time)
        let pending = sessions.approvals.pending, still = StopWatcher.shared.stuck
        func marked(_ l: TodayLane) -> TodayLane { l.with(asking: Set(pending.filter { $0.request.session == l.id }.map(\.request.agent)), stuck: still.filter { $0.session == l.id }) }
        next.lanes = snapshot.lanes.map(marked); next.automatic = snapshot.automatic; next.hasLanes = snapshot.hasLanes; next.firstChat = snapshot.firstChat; next.releases = snapshot.releases
        if next != snapshot { snapshot = next }
        now = time
        checkAgain(board, time)
        if open != nil { readFiles(isNew: false) }
        // Folding a long day into lanes: off the main thread, and only the last request for it counts.
        let store = sessions.dayHistory
        let span = isSearching ? .day : span, midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: time)).timeIntervalSince1970
        let rows = board.builds?.rowsAnyScope ?? [], folded = sessions.automatic
        reading?.cancel()
        reading = Task { [weak self] in
            let day = await Task.detached(priority: .userInitiated) { TodayDay.read(store, chats: chats, folded: folded, rows: rows, span: span, midnight: midnight, now: time) }.value
            guard !Task.isCancelled, let self else { return }
            var done = self.snapshot
            done.lanes = day.lanes.map(marked); done.automatic = day.automatic; done.releases = day.releases; done.firstChat = day.first
            // Until the day was read once, an empty list is not an empty day.
            done.hasLanes = store.isLoaded || !day.lanes.isEmpty
            if done != self.snapshot { self.snapshot = done }
        }
    }

    private static func read(_ model: ReleaseBoardModel, _ sessions: SessionStore, _ chats: [(state: SessionState, title: String)], _ now: Double) -> TodaySnapshot {
        var s = TodaySnapshot()
        let prs = (model.reviews?.mine ?? []) + (model.reviews?.toReview ?? []), rows = model.builds?.rowsAnyScope ?? [], issues = model.board.linear
        let counts = WorkCounts.live(model, now: now)

        if let b = model.builds {
            s.builds = TodaySource.worst([TodaySource.of(on: b.bitbucketOn, status: b.bitbucket.status, at: b.bitbucket.fetchedAt, now: now), TodaySource.of(on: b.easOn, status: b.eas.status, at: b.eas.fetchedAt, now: now)])
        } else { s.builds = .off(reason: "") }
        s.reviews = model.reviews.map { TodaySource.of(on: $0.isOn, status: $0.status, at: $0.updatedAt, now: now) } ?? .off(reason: "")
        s.issues = TodaySource.of(model.board.linearState, readAt: model.board.linearReadAt, now: now)

        // MARK: needs
        let production = model.prod?.snapshot
        let prodSource = TodaySource.of(production, now: now)
        s.production = TodayProduction(source: prodSource, alerts: production?.alertCount ?? 0, warnings: production?.warnCount ?? 0, server: model.launch.config == nil ? .ok : LaunchCheck.server(model.launch.checks.last.checks))
        if counts.production > 0, let production { s.needs.append(.production(TodaySource.alert(production, count: counts.production, rows: rows))) }
        let pending = sessions.approvals.pending
        var asking = Set<String>()
        for p in pending where asking.insert(p.request.session).inserted {
            let state = sessions.sessions.first { $0.id == p.request.session }
            let plain = p.request.tool == "Bash" ? CommandPlain.lookup(command: p.request.detail, in: state?.commandNotes) : nil
            s.needs.append(.ask(p, chat: state.map(sessions.title(of:)) ?? "A chat", plain: plain, more: pending.filter { $0.request.session == p.request.session }.count - 1,
                                helper: state.flatMap { AgentNames.helper(p.request.agent, in: $0) }))
        }
        for id in counts.agents where !asking.contains(id) {
            guard let state = sessions.sessions.first(where: { $0.id == id }) else { continue }
            s.needs.append(.chat(session: id, name: sessions.title(of: state), reason: state.waitingFor, since: state.waitingSince ?? state.updatedAt))
        }
        s.needs += counts.stuck.map(TodayNeed.stuck)
        s.needs += counts.reminders.map { .reminder(ReminderLines.due($0, sessions: sessions, reviews: model.reviews, now: now)) }
        // Who can take a failure is worked out in one place, for the notch and for this page.
        var works = [String: FailedWork]()
        if !counts.failures.isEmpty, let builds = model.builds, let prod = model.prod, let reviews = model.reviews {
            for case .failure(let work) in NeedsYou.make(store: sessions, builds: builds, prod: prod, reviews: reviews) { works[work.work] = work }
        }
        for f in counts.failures {
            let run = f.run.flatMap { id in rows.first { $0.id == id || $0.id == "bb:\(id)" } }, pr = f.pullRequest.flatMap { id in prs.first { $0.id == id } }
            let step = run?.source == .bitbucket ? run?.steps.first { $0.state == .failed }?.name : nil
            let name = pr?.title ?? run.map(TodayWords.work) ?? f.title
            s.needs.append(.failure(TodayFailure(id: f.id, name: name, title: run == nil ? "Tests failed" : TodayWords.failed(step: step ?? run?.failure, isBuild: run?.source == .eas),
                                                 line: step.map { "The step \u{201C}\($0)\u{201D} did not pass." } ?? (run?.source == .eas ? run?.failure : nil), at: f.at, url: run?.url ?? pr?.url, source: run?.source == .eas ? .expo : .bitbucket, stopped: f.stopped.first?.session,
                                                 handOver: works[f.id]?.handOver, session: works[f.id]?.session, mark: works[f.id]?.mark ?? "")))
        }
        for stop in counts.stopped {
            guard let state = sessions.sessions.first(where: { $0.id == stop.session }) else { continue }
            s.needs.append(.stopped(session: state.id, name: sessions.title(of: state), why: state.failureText, at: stop.at))
        }
        // The number would be a guess while the runs were never read, or production is still being asked.
        if s.builds.hasData || !s.builds.isSetUp, prodSource != .reading { s.needsYou = counts.needsYou }

        // MARK: rows
        if s.reviews.hasData {
            s.toReview = counts.toReview.compactMap { id in prs.first { $0.id == id } }.map { TodayRow(id: $0.id, title: $0.title, detail: RepoName.shown($0.ref.repo), since: nil, url: $0.url) }
            s.waitingOnOthers = counts.waitingOnOthers
        }
        if s.issues.hasData {
            s.oldIssues = counts.oldIssues.compactMap { id in issues.first { $0.identifier == id } }.map { TodayRow(id: $0.identifier, title: $0.title, detail: $0.identifier, since: $0.updatedAt, url: URL(string: $0.url)) }
        }
        if CommandsStore.isEnabled {
            let tasks = CommandsStore.shared.tasks.filter { $0.kind != .agent }
            func row(_ t: CommandsStore.TaskRow) -> TodayTask { TodayTask(id: t.id, name: t.plain ?? (t.kind == .monitor ? "Watcher" : "Command"), chat: t.owner, start: t.start, end: t.endedAt, ports: t.ports) }
            s.tasks = tasks.filter(\.isRunning).map(row).sorted { ($0.start, $0.id) < ($1.start, $1.id) }
            s.stopped = tasks.filter { $0.end == .failed && now - ($0.endedAt ?? 0) < 3600 }.map(row).sorted { ($1.end ?? 0, $0.id) < ($0.end ?? 0, $1.id) }
        }
        return s
    }
}

/// One read of the day: its lanes and releases in the time shown.
struct TodayDay {
    var lanes: [TodayLane] = []
    var releases: [TodayRelease] = []
    /// The first request of the day in one of your own chats.
    var first: Double?
    /// The automatic runs since midnight that no chat of yours is known to have started.
    var automatic = 0

    /// `folded`: the live runs that stand for nobody but the chat or the script that started them.
    static func read(_ store: any DayHistoryReading, chats: [(state: SessionState, title: String)], folded: [SessionState] = [], rows: [BuildRow], span: TodaySpan, midnight: Double, now: Double) -> TodayDay {
        let day = store.lanes(from: midnight, to: now), out = Set(folded.map(\.id)), runs = AutomaticRuns(day: day, folded: folded, shown: chats.map(\.state))
        let first = day.filter { !$0.isAutomatic && !out.contains($0.id) }.compactMap { $0.requests.first?.start }.filter { $0 >= midnight }.min(), from = span.start(now: now, first: first)
        var lanes = TodayLane.make(history: day, sessions: chats, folded: out, from: from, now: now)
        for i in lanes.indices { lanes[i].runs = runs.under[lanes[i].id]?.count ?? 0 }
        return TodayDay(lanes: lanes, releases: TodayRelease.make(rows, from: from, now: now), first: first, automatic: runs.others.count)
    }
}

/// How each store says its last read went, in the kit's words.
enum TodaySource {
    /// Nothing here polls more slowly than every 5 minutes.
    static let staleAfter: Double = 20 * 60

    static func of(on: Bool, status: SourceStatus?, at: Double, now: Double) -> DKSource {
        if !on || status?.isSetup == true { return .off(reason: status?.help ?? "") }
        if let status { return .failed(reason: status.help, lastGood: at > 0 ? at : nil) }
        if at == 0 { return .reading }
        return now - at > staleAfter ? .old(at: at) : .fresh
    }

    /// Linear keeps its last good list, so after a failure that one still shows, with its time. Also when the sign-in is
    /// gone without a sign-out (that one empties the list).
    static func of(_ s: BoardSource, readAt: Double, now: Double) -> DKSource {
        switch s {
        case .needsKey: return readAt > 0 ? .failed(reason: "Connect Linear on the Issues page.", lastGood: readAt) : .off(reason: "Connect Linear on the Issues page.")
        case .ok, .idle, .loading: return readAt == 0 ? .reading : now - readAt > staleAfter ? .old(at: readAt) : .fresh
        case .failed, .signInEnded, .outdated: return .failed(reason: (LinearNotice.of(s, readAt: readAt)?.title ?? "Linear did not answer"), lastGood: readAt > 0 ? readAt : nil)
        }
    }

    static func of(_ p: ProdSnapshot?, now: Double) -> DKSource {
        guard let p else { return .off(reason: "") }
        switch p.access {
        case .notConfigured, .noKeys: return .off(reason: "Connect Datadog on the Production page.")
        case .signInAgain(let why), .rejected(let why): return .failed(reason: why, lastGood: p.monitorsAt > 0 ? p.monitorsAt : nil)
        case .ok:
            if let problem = p.problem, p.monitorsAt == 0 || now - p.monitorsAt >= 600 { return .failed(reason: problem.help, lastGood: p.monitorsAt > 0 ? p.monitorsAt : nil) }
            if p.monitorsAt == 0 { return .reading }
            return now - p.monitorsAt >= 600 ? .old(at: p.monitorsAt) : .fresh
        }
    }

    /// Two sources behind one row: what is not set up is left out, then the worse one speaks.
    static func worst(_ all: [DKSource]) -> DKSource {
        let on = all.filter { if case .off = $0 { false } else { true } }
        func rank(_ s: DKSource) -> Int { switch s { case .failed: 3; case .reading: 2; case .old: 1; default: 0 } }
        return on.max { rank($0) < rank($1) } ?? all.first ?? .off(reason: "")
    }

    /// The newest open production alert, else the newest incident, with the release it followed when one went out in the hour before.
    static func alert(_ p: ProdSnapshot, count: Int, rows: [BuildRow]) -> TodayAlert {
        let open = p.monitors.filter { $0.status == "Alert" }.sorted { ($0.triggeredAt ?? 0, $1.id) > ($1.triggeredAt ?? 0, $0.id) }
        let incident = p.incidents.max { ($0.createdAt ?? 0, $1.id) < ($1.createdAt ?? 0, $0.id) }
        let title: String, since: Double?, url: URL?
        if let first = open.first { (title, since, url) = (first.name, first.triggeredAt, DatadogConfig.monitorURL(site: p.site, id: first.id)) }
        else if let incident { (title, since, url) = (incident.title, incident.createdAt, DatadogConfig.incidentURL(site: p.site, incident: incident)) }
        else { (title, since, url) = ("Production has an open alert", nil, DatadogConfig.monitorsListURL(site: p.site, query: p.monitorQuery)) }
        var line = open.isEmpty && incident != nil ? "Production has an open incident." : "Production has an open alert.", link: URL?
        if let at = since {
            line = "It began at \(TodayWords.clock(at))"
            let deploy = rows.filter { $0.state == .succeeded && TodayRelease.place($0) == "Production" }.compactMap { r in r.finishedAt.map { (r, $0) } }.filter { $0.1 <= at && at - $0.1 < 3600 }.max { $0.1 < $1.1 }
            if let deploy { line += ", after the \(TodayWords.clock(deploy.1)) release"; link = deploy.0.url }
            line += "."
        }
        return TodayAlert(title: title, since: since, line: line, others: max(0, count - 1), url: url, release: link)
    }
}
