import DashCore
import Foundation
import NotchCore

// What needs the user, for the closed strip and the opened notch: the open production alerts (one item for all of
// them), agents waiting for an answer, agents stopped by an error, and failed tests or deploys of the user's own
// work. Which of them count is `WorkCounts`' decision, the same for the notch and the dashboard; this file only gives
// each one its words. A dropped VPN is shown, but is not in the number.

// MARK: One thing that needs you

/// A prompt an agent sent here, with the chat it is from.
struct NotchAsk: Equatable, Identifiable {
    var pending: ApprovalCenter.Pending
    var chat: String
    var kind: String
    var since: Double
    /// How many more the same chat has asked.
    var more: Int
    /// The folder the session works in, as its name.
    var project = ""
    var id: String { pending.id }
}

enum NotchNeed: Equatable, Identifiable {
    /// A prompt an agent sent here: a permission, a plan or a question.
    case ask(NotchAsk)
    /// An agent that waits, with no prompt to answer from here.
    case chat(WaitingChat)
    case failure(FailedWork)
    /// Everything open in production, as one item.
    case production(ProductionAlert)
    /// An agent stopped by an error, until its chat goes on, is closed or is hidden here.
    case stopped(StoppedAgent)
    /// Every agent that looks stuck, on one page. Each counts.
    case stuck([AgentStop])
    /// A reminder whose time is up.
    case reminder(DueReminder)

    struct WaitingChat: Equatable {
        var session: String
        var name: String
        var reason: String?
        var since: Double
    }

    /// Stable while the thing on screen is the same thing: a new prompt or a newer failure is a new id.
    var id: String {
        switch self {
        case .ask(let ask): "ask:\(ask.pending.id)"
        case .chat(let chat): "chat:\(chat.session)"
        case .failure(let work): "fail:\(work.mark)"
        case .production: "production"
        case .stopped(let agent): agent.mark
        case .stuck: Self.stuckId
        case .reminder(let due): due.id
        }
    }
    static let stuckId = "stuck"

    /// How many things it is in the number.
    var weight: Int { if case .stuck(let stops) = self { stops.count } else { 1 } }

    /// The session it is about, when it is about one.
    var session: String? {
        switch self {
        case .ask(let ask): ask.pending.request.session
        case .chat(let chat): chat.session
        case .stopped(let agent): agent.session
        case .stuck(let stops): stops.count == 1 ? stops[0].session : nil
        case .reminder(let due): due.reminder.kind == .agent ? due.reminder.key : nil
        case .failure, .production: nil
        }
    }

    /// Red on the strip and the page: something broke, rather than an agent that asks.
    var isRed: Bool {
        switch self {
        case .ask, .chat, .reminder: false
        case .failure, .production, .stopped, .stuck: true
        }
    }

    /// The strip's words when this is all that needs the user.
    var title: String? {
        switch self {
        case .ask, .chat, .reminder: nil
        case .failure(let work): work.title
        case .production(let alert): alert.title
        case .stopped: "Agent stopped"
        case .stuck(let stops): stops.count == 1 ? stops[0].name : "\(stops.count) look stuck"
        }
    }
}

extension [NotchNeed] {
    /// The number of things that need you: a page can hold more than one.
    var things: Int { reduce(0) { $0 + $1.weight } }
}

struct ProductionAlert: Equatable {
    /// The names of what is open: monitors, then incidents.
    var names: [String]
    /// The first of them, as `WorkAlert` names it: what "Open the alert" opens.
    var first: String?
    /// When the oldest of them started, when all of it is known.
    var since: Double?

    var title: String { names.count > 1 ? "\(names.count) production alerts" : "Production alert" }
    /// "Checkout replies are slow, and 2 more."
    var line: String {
        guard let first = names.first else { return "An alert is open." }
        return first + (names.count > 1 ? ", and \(names.count - 1) more" : "") + (first.hasSuffix(".") && names.count == 1 ? "" : ".")
    }
}

struct StoppedAgent: Equatable {
    var session: String
    var name: String
    var reason: String?
    var at: Double
    /// Names this stop: a later error of the same chat is another one.
    var mark: String { WorkCounts.Stopped(session: session, at: at).id }
}

// MARK: Failed work

/// What is known of a failed run, from either build source, for its words.
struct NotchRun: Equatable {
    var startedAt: Double = 0
    /// The step that failed, or the build's error.
    var reason: String?
    /// What started it ("custom: deploy-stage"), for the words.
    var selector: String?
    var isAppBuild = false
    /// Without its workspace.
    var repo: String?
    var branch: String?
    /// "iOS production", for an app build.
    var name: String?
    var url: URL?
}

/// One `WorkCounts.Failure` with its words.
struct FailedWork: Equatable, Identifiable {
    /// The pull request's or the run's id.
    var work: String
    /// Names this failure: the next one of the same work is another.
    var mark: String
    /// When it failed.
    var at: Double
    /// "Tests failed"
    var title: String
    /// "Parcel reminders"
    var name: String
    /// One more plain sentence, when something is known: "The step \u{201C}Unit tests\u{201D} did not pass."
    var line: String?
    var url: URL?
    var startedAt: Double = 0
    /// The chat that works on the failed branch, when there is exactly one.
    var session: String?
    /// The agents an error stopped on this branch: this same trouble, not a second one. Hide takes them along.
    var stopped: [StoppedAgent] = []
    /// Its chat can take it, or has it; nil: not offered.
    var handOver: HandOver?
    var id: String { work }
}

enum FailedWorks {
    /// `chats`: those on the failed branch. One alone gives the failure its name; else the pull request's title does, else the branch.
    static func make(_ f: WorkCounts.Failure, run: NotchRun?, chats: [(id: String, name: String)] = [], url: URL? = nil, stopped: [StoppedAgent] = []) -> FailedWork {
        let chat = chats.count == 1 ? chats[0] : nil
        let own = f.pullRequest != nil && !f.title.isEmpty ? f.title : run.map(name)
        return FailedWork(work: f.id, mark: f.mark, at: f.at, title: run.map(title) ?? (f.kind == .deploy ? "Deploy failed" : f.kind == .build ? "Build failed" : "Tests failed"),
                          name: chat?.name ?? own ?? f.title, line: run.flatMap(line), url: run?.url ?? url, startedAt: min(run?.startedAt ?? f.at, f.at), session: chat?.id, stopped: stopped)
    }

    /// Two words for what failed.
    static func title(_ run: NotchRun) -> String {
        let step = (run.reason ?? "").lowercased(), started = (run.selector ?? "").lowercased()
        func has(_ text: String, _ words: [String]) -> Bool { words.contains { text.contains($0) } }
        if run.isAppBuild { return "Build failed" }
        if has(step, ["test", "jest", "e2e"]) { return "Tests failed" }
        if has(step, ["deploy", "release", "publish", "submit", "migrat"]) { return "Deploy failed" }
        if has(step, ["build", "bundle", "docker", "image"]) { return "Build failed" }
        if has(step, ["lint", "check", "type", "format"]) { return "Checks failed" }
        if has(started, ["deploy", "release"]) { return "Deploy failed" }
        return "Pipeline failed"
    }

    /// A branch in plain words: "feat/parcel-reminders" is "Parcel reminders", "fix/eng-929-login" is "ENG-929 login".
    /// The main branch is named by its repository.
    static func name(_ run: NotchRun) -> String {
        if let name = run.name { return name }
        let repo = run.repo.map(plain) ?? "A pipeline"
        guard let branch = run.branch, !branch.isEmpty else { return repo }
        if ["main", "master", "develop", "stage", "production"].contains(branch.lowercased()) { return "\(repo) (\(branch))" }
        let last = branch.split(separator: "/").last.map(String.init) ?? branch
        var words = last.split { "-_. ".contains($0) }.map(String.init)
        if words.count >= 2, words[0].allSatisfy(\.isLetter), words[0].count <= 6, words[1].allSatisfy(\.isNumber), words[1].count >= 2 {
            let ticket = "\(words[0].uppercased())-\(words[1])"
            words = [ticket] + words.dropFirst(2)
            return words.joined(separator: " ")
        }
        return capital(words.joined(separator: " "))
    }

    private static func plain(_ text: String) -> String { capital(text.split { "-_".contains($0) }.joined(separator: " ")) }
    private static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    static func line(_ run: NotchRun) -> String? {
        guard let reason = run.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty else { return nil }
        if run.isAppBuild { return reason.hasSuffix(".") ? reason : reason + "." }
        return "The step \u{201C}\(reason)\u{201D} did not pass."
    }
}

/// The failures and stopped agents the user hid, by the names `WorkCounts` gives them. A newer failure of the same work has
/// another name, so it shows again. A production alert is never here.
@MainActor
final class HiddenFailures: ObservableObject {
    static let shared = HiddenFailures()
    static let key = "notch.hiddenFailures"
    /// A note is kept this long.
    static let keepFor: Double = 90 * 86_400

    /// Each name with when it was hidden.
    @Published private(set) var marks: [String: Double]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        marks = (defaults.dictionary(forKey: Self.key) as? [String: Double]) ?? [:]
    }

    var ids: Set<String> { Set(marks.keys) }

    /// Only a failure and a stopped agent can be hidden; anything else is left as it is.
    func hide(_ need: NotchNeed, now: Double = Date().timeIntervalSince1970) {
        let names: [String]
        switch need {
        case .failure(let work): names = [work.mark] + work.stopped.map(\.mark)
        case .stopped(let agent): names = [agent.mark]
        case .ask, .chat, .production, .stuck, .reminder: return
        }
        var next = marks.filter { now - $0.value < Self.keepFor }
        for name in names { next[name] = now }
        marks = next
        defaults.set(next, forKey: Self.key)
    }
}

// MARK: The list

enum NeedsYou {
    /// What `WorkCounts` counts, one item each, in the order the notch pages through it: production, prompts (oldest first,
    /// one page for each agent), agents that wait without one, those that look stuck (one page), reminders, agents stopped by an error, then failed
    /// work (newest first).
    static func make(_ counts: WorkCounts, production: ProductionAlert? = nil, asks: [NotchAsk] = [], waiting: (String) -> NotchNeed.WaitingChat,
                     due: (Reminder) -> DueReminder = { DueReminder(reminder: $0, line: "") }, stopped: (WorkCounts.Stopped) -> StoppedAgent, failed: (WorkCounts.Failure) -> FailedWork) -> [NotchNeed] {
        var out: [NotchNeed] = counts.production > 0 ? [.production(production ?? ProductionAlert(names: []))] : []
        var asking: Set<String> = []
        for ask in asks where counts.agents.contains(ask.pending.request.session) && asking.insert(ask.pending.request.session).inserted { out.append(.ask(ask)) }
        out += counts.agents.filter { !asking.contains($0) }.map { .chat(waiting($0)) }
        if !counts.stuck.isEmpty { out.append(.stuck(counts.stuck)) }
        out += counts.reminders.map { .reminder(due($0)) }
        return out + counts.stopped.map { .stopped(stopped($0)) } + counts.failures.map { .failure(failed($0)) }
    }

    /// "1 thing needs you", "2 things need you"; nil for none.
    static func words(_ count: Int) -> String? { count == 0 ? nil : count == 1 ? "1 thing needs you" : "\(count) things need you" }
}

@MainActor
extension NeedsYou {
    static func make(store: SessionStore, builds: BuildStore, prod: ProdStore, reviews: ReviewStore) -> [NotchNeed] {
        let counts = WorkCounts.live(sessions: store, reviews: reviews, builds: builds, issues: [], prod: prod, now: store.now)
        guard counts.needsYou > 0 else { return [] }
        let pending = store.approvals.pending
        func session(_ id: String) -> SessionState? { store.sessions.first { $0.id == id } }
        let asks = pending.map { item -> NotchAsk in
            let session = session(item.request.session)
            return .init(pending: item, chat: session.map { store.title(of: $0) } ?? "An agent", kind: session?.kind.name ?? "Agent", since: item.request.since,
                         more: pending.filter { $0.request.session == item.request.session }.count - 1, project: session?.project ?? "")
        }
        func stopped(_ stop: WorkCounts.Stopped) -> StoppedAgent {
            let s = session(stop.session)
            return StoppedAgent(session: stop.session, name: s.map { store.title(of: $0) } ?? "An agent", reason: s?.failureText, at: stop.at)
        }
        lazy var places = store.listed.compactMap { s -> (id: String, name: String, place: WorkCounts.Place)? in
            guard let git = reviews.sessionLinks.git(of: s), let repo = git.repo, let branch = git.branch else { return nil }
            return (s.id, store.title(of: s), .init(repo: repo, branch: branch))
        }
        return make(counts, production: ProductionAlert.open(prod), asks: asks, waiting: { id in
            let s = session(id)
            return .init(session: id, name: s.map { store.title(of: $0) } ?? "An agent", reason: s?.waitingFor.map { "Waiting for \($0)" }, since: s?.waitingSince ?? s?.updatedAt ?? store.now)
        }, due: { ReminderLines.due($0, sessions: store, reviews: reviews, now: store.now) }, stopped: stopped, failed: { f in
            let chats = places.filter { !$0.place.isShared && $0.place.repo.lowercased() == f.repo.lowercased() && $0.place.branch == f.branch }
            let page = f.pullRequest.flatMap { id in reviews.mine.first { $0.id == id } }
            var work = FailedWorks.make(f, run: f.run.flatMap { NotchRun.find($0, builds) }, chats: chats.map { ($0.id, $0.name) }, url: page?.build?.url ?? page?.url, stopped: f.stopped.map(stopped))
            work.handOver = reviews.sessionLinks.handOver(work.mark, pullRequest: f.pullRequest, session: work.session)
            return work
        })
    }
}

@MainActor
extension NotchRun {
    /// The run a `WorkRun.id` names.
    static func find(_ id: String, _ builds: BuildStore) -> NotchRun? {
        if let run = builds.bitbucket.runs.first(where: { $0.id == id }) {
            return NotchRun(startedAt: run.createdAt, reason: run.failedStep?.name, selector: run.selector, repo: run.ref.repo, branch: run.branch, url: run.url)
        }
        return builds.eas.builds.first { "eas:\($0.id)" == id }.map { build in
            NotchRun(startedAt: build.createdAt, reason: build.errorMessage ?? build.errorCode, isAppBuild: true,
                     name: [build.platformName, build.profile].compactMap { $0 }.joined(separator: " "), url: build.url)
        }
    }
}

@MainActor
extension ProductionAlert {
    /// What is open now and asks for the user: a snoozed alert does not (`WorkSnooze`).
    static func open(_ prod: ProdStore) -> ProductionAlert? {
        guard prod.askingCount > 0 else { return nil }
        let asking = Set(prod.askingAlerts.map(\.id))
        let open = prod.alertingMonitors.filter { asking.contains("m:\($0.id)") }.map { (id: "m:\($0.id)", name: $0.name, at: $0.triggeredAt) }
            + prod.snapshot.incidents.filter { asking.contains("i:\($0.id)") }.map { (id: "i:\($0.id)", name: $0.title, at: $0.createdAt) }
        return .init(names: open.map(\.name), first: open.first?.id, since: open.contains { $0.at == nil } ? nil : open.compactMap(\.at).min())
    }
}

// MARK: Paging

/// Which of the things that need you is on screen. Pure: the ids come in, the page comes out. The page belongs to an
/// item, not to a place in the row: when the list grows or changes order the same item stays on screen, and when
/// that item goes its neighbour takes its place and takes no click for a moment.
struct NotchPages: Equatable {
    /// A page that just came on screen ignores clicks this long, the same as a new prompt.
    static let armDelay = 0.6

    private(set) var ids: [String] = []
    private(set) var shown: String?
    /// When the item on screen came there.
    private(set) var shownAt: Double = 0

    var index: Int? { shown.flatMap { ids.firstIndex(of: $0) } }
    /// "1 of 2"; nil for one item or none.
    var label: String? { ids.count > 1 ? index.map { "\($0 + 1) of \(ids.count)" } : nil }
    var canGoBack: Bool { (index ?? 0) > 0 }
    var canGoForward: Bool { index.map { $0 + 1 < ids.count } ?? false }

    mutating func update(_ next: [String], now: Double) {
        let before = ids
        ids = next
        if let shown, next.contains(shown) { return }
        // The one after the item that went, else the one before it, else the first.
        let at = shown.flatMap { before.firstIndex(of: $0) }
        let after = at.flatMap { before[($0 + 1)...].first(where: next.contains) }
        let ahead = at.flatMap { before[..<$0].last(where: next.contains) }
        show(after ?? ahead ?? next.first, now: now)
    }

    /// This item, when it is there.
    mutating func turn(to id: String, now: Double) { if ids.contains(id), shown != id { show(id, now: now) } }

    mutating func move(_ by: Int, now: Double) {
        guard let index, ids.indices.contains(index + by) else { return }
        show(ids[index + by], now: now)
    }

    /// The notch closed: the next opening starts at the first item again.
    mutating func reset() { shown = nil; ids = [] }

    /// Whether a click on `id` counts now: only for the item on screen, and not in its first moment.
    func accepts(_ id: String, now: Double, after delay: Double = Self.armDelay) -> Bool { shown == id && now - shownAt >= delay }

    private mutating func show(_ id: String?, now: Double) {
        shown = id
        shownAt = now
    }
}

/// Which prompt the allow and deny shortcuts answer. With the notch open on its page it is the one on screen or none:
/// never one you do not see. Otherwise it is the oldest prompt, as the shortcut always did. Never a question.
enum AnswerKeys {
    static func target(onPage: Bool, shown: String?, pending: [ApprovalRequest]) -> ApprovalRequest? {
        let answerable = pending.filter { $0.allQuestions.isEmpty }
        return onPage ? answerable.first { "ask:\($0.id)" == shown } : answerable.first
    }
}

/// Opened again, the notch shows a panel left open only right after it closed (the pointer slipped off) and only when
/// nothing needs you. Otherwise it opens on its page.
enum PanelMemory {
    static let grace: Double = 20
    static func keeps(closedFor: Double, needs: Int) -> Bool { needs == 0 && closedFor < grace }
}

/// The page on screen, shared by the view, its buttons and the keyboard shortcuts.
@MainActor
final class NotchPager: ObservableObject {
    @Published private(set) var pages = NotchPages()
    /// What was picked so far in a question that is not sent yet, by item: paging away and back keeps it.
    @Published var picks: [String: [Int: Set<String>]] = [:]

    /// How long an item on screen takes no answer; shorter when the notch was opened by key.
    var arm = NotchPages.armDelay

    /// The item to show as soon as it is there: the notch opened for it.
    private var wanted: String?
    func turn(to id: String) {
        guard pages.ids.contains(id) else { wanted = id; return }
        wanted = nil
        pages.turn(to: id, now: Date().timeIntervalSince1970)
    }

    func update(_ ids: [String]) {
        if picks.keys.contains(where: { !ids.contains($0) }) { picks = picks.filter { ids.contains($0.key) } }
        var next = pages
        next.update(ids, now: Date().timeIntervalSince1970)
        if let id = wanted, ids.contains(id) { next.turn(to: id, now: Date().timeIntervalSince1970); wanted = nil }
        if next != pages { pages = next }
    }

    func move(_ by: Int) { pages.move(by, now: Date().timeIntervalSince1970) }

    func reset() { wanted = nil; if pages != NotchPages() { pages = NotchPages() } }

    /// Runs `action` when `id` is the item on screen and has been for a moment. Every button of a page goes through
    /// here with the id it was drawn for, so a queue that changes under the pointer never redirects a click.
    @discardableResult
    func tap(_ id: String, _ action: () -> Void) -> Bool {
        guard pages.accepts(id, now: Date().timeIntervalSince1970, after: arm) else { return false }
        action()
        return true
    }
}
