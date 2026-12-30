import DashCore
import Foundation
import NotchCore

/// A reminder whose time is up, with one sentence about the thing now.
struct DueReminder: Equatable, Identifiable {
    var reminder: Reminder
    var line: String
    var id: String { "remind:\(reminder.id)" }
}

/// What the buttons of a due reminder do.
enum ReminderAct { case open, later, done }

/// "Remind me" on pull requests and agents: kept on this Mac, told only to the user, sent to nobody. `SessionStore` looks
/// once a second whether one's time has come, with the dashboard open or closed; `ReminderList` (DashCore) decides.
@MainActor
final class Reminders: ObservableObject {
    /// A check or a picture puts one of its own here, which is not kept.
    static var shared = Reminders(defaults: .standard)
    static let key = "reminders"

    @Published private(set) var list: ReminderList
    private let defaults: UserDefaults?

    /// Shows the notch for those whose time just came.
    var onTell: (([Reminder]) -> Void)?
    /// Opens the pull request or the chat.
    var onOpen: ((Reminder) -> Void)?
    /// The sentence for a notification.
    var describe: (Reminder) -> String = { _ in "" }
    /// Whether a pull request is merged or declined, asked of Bitbucket once, read only; nil when it did not say.
    var isClosed: ((String) async -> Bool?)?
    /// The screen is locked: a notification instead of the notch.
    var isLocked: () -> Bool = { Notifier.mayPostAlerts }
    var post: ([DueReminder]) -> Void = { Notifier.shared.postReminders($0) }
    /// The time on the rows and in the menu; a picture has its own.
    var clock: () -> Double = { Date().timeIntervalSince1970 }
    /// The row drawn as if the pointer were on it, for pictures.
    var pinned: String?

    /// A reminder waits at most this long for the answer whether its pull request is still open.
    static let patience: Double = 10
    /// A pull request missing from the lists is not asked about again sooner than this.
    static let askAgain: Double = 600
    private var asking: [String: Double] = [:], answered: Set<String> = [], askedAt: [String: Double] = [:]
    /// Told while the screen was locked: the notch opens for them once it is unlocked.
    private var unseen: Set<String> = []

    init(defaults: UserDefaults?, list given: ReminderList? = nil) {
        self.defaults = defaults
        list = given ?? defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(ReminderList.self, from: $0) } ?? ReminderList()
    }

    // MARK: The user's clicks

    func set(_ thing: Reminder, _ choice: ReminderChoice) {
        forget(thing.id)
        change { $0.set(thing, choice, now: clock()) }
    }

    func remove(_ id: String) {
        forget(id)
        change { $0.remove(id) }
    }

    func act(_ act: ReminderAct, _ r: Reminder) {
        switch act {
        case .open: remove(r.id); onOpen?(r)
        case .later: set(r, .halfHour)
        case .done: remove(r.id)
        }
    }

    // MARK: Once a second

    func tick(_ now: Double) {
        if !unseen.isEmpty, !isLocked() {
            let still = list.due.filter { unseen.contains($0.id) }
            unseen = []
            if !still.isEmpty { onTell?(still) }
        }
        guard let next = list.next, next <= now else { return }
        // Merged meanwhile: nothing to say. Bitbucket is asked once, and has a moment to answer.
        if isClosed != nil {
            for r in list.all where r.kind == .pullRequest && !r.isDue && r.at <= now && !answered.contains(r.id) && asking[r.id] == nil { asking[r.id] = now; ask(r) }
        }
        let held = Set(asking.filter { now - $0.value < Self.patience && !answered.contains($0.key) }.keys)
        var after = list
        let came = after.step(now: now, held: held)
        guard !came.isEmpty else { return }
        for r in came { asking[r.id] = nil; answered.remove(r.id) }
        change { $0 = after }
        NotchLog.append("reminders: \(came.count) due")
        if isLocked() {
            unseen.formUnion(came.map(\.id))
            post(came.map { DueReminder(reminder: $0, line: describe($0)) })
        } else { onTell?(came) }
    }

    // MARK: Merged or declined

    /// Bitbucket said so.
    func closed(_ pullRequest: String) {
        guard let r = list.all.first(where: { $0.kind == .pullRequest && $0.key == pullRequest }) else { return }
        remove(r.id)
        NotchLog.append("reminders: one dropped, its pull request is closed")
    }

    /// The lists were read. One that is in none of them is asked about: a list can miss one that is open.
    func saw(open: Set<String>, now: Double = Date().timeIntervalSince1970) {
        guard isClosed != nil else { return }
        for r in list.all where r.kind == .pullRequest && !open.contains(r.key) && now - (askedAt[r.id] ?? -.infinity) >= Self.askAgain { ask(r, now: now) }
    }

    private func ask(_ r: Reminder, now: Double = Date().timeIntervalSince1970) {
        guard let isClosed else { return }
        askedAt[r.id] = now
        Task {
            let gone = await isClosed(r.key)
            // Set again or removed while it was asked: this answer is still about the same pull request.
            if gone == true { closed(r.key) } else if asking[r.id] != nil { answered.insert(r.id) }
        }
    }

    // MARK: Keeping

    private func forget(_ id: String) { asking[id] = nil; askedAt[id] = nil; answered.remove(id); unseen.remove(id) }

    private func change(_ edit: (inout ReminderList) -> Void) {
        var next = list
        edit(&next)
        guard next != list else { return }
        list = next
        if let data = try? JSONEncoder().encode(next) { defaults?.set(data, forKey: Self.key) }
    }
}

/// One plain sentence about the thing now. It claims nothing the app does not know: Bitbucket does not say who has
/// opened a pull request.
enum ReminderLines {
    static func pullRequest(_ pr: PullRequest?, now: Double) -> String {
        guard let pr else { return "It is not in your list of open pull requests now." }
        let age = pr.openedAt.map { PlainTime.length(now - $0) }
        if pr.role == .reviewing {
            switch pr.myReview {
            case .approved: return "You approved it. It is still open."
            case .changesRequested: return "You asked for changes. It is still open."
            case .none: return "It waits for your review" + (age.map { ", opened \($0) ago." } ?? ".")
            }
        }
        if !pr.changesRequestedBy.isEmpty { return "Changes were asked for." }
        if pr.build?.state == .failed { return "Its tests failed." }
        if pr.approvalsNeeded == 0 { return "Nobody is asked to review it." }
        if pr.approvals == 0 { return "Nobody has approved it yet" + (age.map { ", after \($0)." } ?? ".") }
        return "\(pr.approvals) of \(pr.approvalsNeeded) approved" + (age.map { ", opened \($0) ago." } ?? ".")
    }

    static func agent(_ s: SessionState?, now: Double) -> String {
        guard let s else { return "The chat is closed." }
        if s.isFailed { return "An error stopped it" + (s.failedAt.map { " \(PlainTime.ago(now - $0))." } ?? ".") }
        switch s.phase {
        case .waiting: return "It waits for you" + (s.waitingSince.map { ", for \(PlainTime.length(now - $0))." } ?? ".")
        case .working: return "It still works" + (s.turnStartedAt.map { ", for \(PlainTime.length(now - $0))." } ?? ".")
        default: return s.finishedAt.map { "Finished \(PlainTime.ago(now - $0))." } ?? "It rests."
        }
    }

    @MainActor
    static func due(_ r: Reminder, sessions: SessionStore?, reviews: ReviewStore?, now: Double) -> DueReminder {
        switch r.kind {
        case .pullRequest: DueReminder(reminder: r, line: pullRequest(reviews.flatMap { s in (s.mine + s.toReview).first { $0.id == r.key } }, now: now))
        case .agent: DueReminder(reminder: r, line: agent(sessions?.sessions.first { $0.id == r.key }, now: now))
        }
    }

    /// "5:40 PM", as the clock of this Mac is set.
    static func clock(_ t: Double) -> String { ClockTime.at(t) }
}
