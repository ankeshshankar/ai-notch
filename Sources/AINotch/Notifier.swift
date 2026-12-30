import AppKit
import CoreGraphics
import DashCore
import NotchCore
import UserNotifications

/// macOS notifications for the moments that matter when you are away from the screen: a session
/// waiting on you, and a long turn finishing. They show on the lock screen as your notification
/// settings allow; "Open" (or a click) unlocks to the session's window. Datadog news is the one
/// exception to "only while locked": it notifies while unlocked too (Setup can turn that off).
@MainActor
final class Notifier: NSObject {
    static let shared = Notifier()
    /// Opens the session a notification names.
    var onOpen: ((String) -> Void)?
    /// A build notification's action: open the run, or copy its failure details.
    enum BuildAction { case open, copy }
    var onBuild: ((String, BuildAction) -> Void)?
    /// A machine guard notification's Open: the notch on its Machine panel.
    var onMachine: (() -> Void)?
    /// A VPN notification's Open: the notch on its VPN panel.
    var onVPN: (() -> Void)?
    /// A health check's notification was clicked: the dashboard on All checks.
    var onChecks: (() -> Void)?
    /// A usage limit's notification was clicked: the dashboard on Usage.
    var onLimit: (() -> Void)?
    /// A review-done notification was clicked: open the review window on that pull request.
    var onReviewOpen: ((String) -> Void)?
    /// A Datadog notification's Snooze 1 h.
    var onProdSnooze: (() -> Void)?
    /// A button of the "stands still" notification: See why, Answer (or a click), or Not now.
    var onStop: ((_ notNow: Bool) -> Void)?
    /// A button of a reminder's notification, with the reminder's id.
    var onReminder: ((ReminderAct, String) -> Void)?

    /// Notifications need an app bundle; a bare binary (a build run from `.build`) has none.
    private var isAvailable: Bool { Bundle.main.bundleIdentifier != nil }

    /// False for a copy that is not set up yet: the permission prompt then waits for Set up
    /// instead of greeting a first launch.
    var asksAtLaunch = true

    func setUp() {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let open = UNNotificationAction(identifier: "open", title: "Open", options: [.foreground])
        let notNow = UNNotificationAction(identifier: "notNow", title: "Not now", options: [])
        // A failed build or run also offers its failure details, copied without opening anything.
        let copy = UNNotificationAction(identifier: "copy", title: "Copy", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "session", actions: [open], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "build", actions: [open], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "build-failed", actions: [copy, open], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "alert", actions: [open], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "pullrequest", actions: [open], intentIdentifiers: [], options: []),
            // Datadog: Open, or silence its notifications and banners for an hour.
            UNNotificationCategory(identifier: "prod", actions: [open, UNNotificationAction(identifier: "snooze", title: "Snooze 1 h", options: [])],
                                   intentIdentifiers: [], options: []),
            // A reminder whose time is up (Reminders).
            UNNotificationCategory(identifier: "reminder", actions: [open, UNNotificationAction(identifier: "later", title: "In 30 min", options: []), UNNotificationAction(identifier: "done", title: "Done", options: [])], intentIdentifiers: [], options: []),
            // An agent stands still (StopWatcher).
            UNNotificationCategory(identifier: "stuck", actions: [UNNotificationAction(identifier: "why", title: "See why", options: [.foreground]), notNow], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "question", actions: [UNNotificationAction(identifier: "answer", title: "Answer", options: [.foreground]), notNow], intentIdentifiers: [], options: []),
        ])
        if asksAtLaunch { requestPermission { _ in } }
    }

    /// macOS asks once; later calls answer with the choice made then.
    func requestPermission(_ done: @escaping @MainActor (Bool) -> Void) {
        guard isAvailable else { done(false); return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            Task { @MainActor in
                self.note("notifications \(granted ? "allowed" : "not allowed")\(error.map { ": \($0.localizedDescription)" } ?? "")")
                done(granted)
            }
        }
    }

    /// The permission's state; nil without an app bundle.
    func permission(_ done: @escaping @MainActor (UNAuthorizationStatus?) -> Void) {
        guard isAvailable else { done(nil); return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            Task { @MainActor in done(status) }
        }
    }

    /// Whether the screen is locked now (the login window's own flag).
    var isScreenLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// One notification per session: a newer one replaces the older.
    /// `title` is the chat's name, on one line; `subtitle` the project and what happened.
    func post(session: String, title: String, subtitle: String, body: String) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        let flat = title.split(whereSeparator: \.isNewline).joined(separator: " ")
        content.title = flat.count > 80 ? String(flat.prefix(79)) + "…" : flat
        content.subtitle = subtitle
        content.body = body
        content.categoryIdentifier = "session"
        content.userInfo = ["session": session]
        content.sound = systemSound
        let request = UNNotificationRequest(identifier: "session-\(session)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            Task { @MainActor in self.note("posted “\(subtitle)”\(error.map { " failed: \($0.localizedDescription)" } ?? "")") }
        }
    }

    /// A build or run that passed or failed; one notification per run. `title` names the source.
    func postBuild(id: String, title: String, subtitle: String, body: String, failed: Bool) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        let flat = body.split(whereSeparator: \.isNewline).joined(separator: " ")
        content.body = flat.count > 160 ? String(flat.prefix(159)) + "…" : flat
        content.categoryIdentifier = failed ? "build-failed" : "build"
        content.userInfo = ["build": id]
        content.sound = systemSound
        let request = UNNotificationRequest(identifier: "build-\(id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            Task { @MainActor in self.note("posted “\(title)”\(error.map { " failed: \($0.localizedDescription)" } ?? "")") }
        }
    }

    /// One poll's Datadog news, grouped (see ProdAlertPlanner): posted while the screen is
    /// unlocked too, which only Prod does. "Open" (or a click) opens the monitor, incident or
    /// filtered list; "Snooze 1 h" silences Prod for an hour. Each notification stays in the list
    /// (a new identifier each time). The log gets the kinds and ids, never a title or name.
    func postProd(_ notice: ProdNotice) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        let flat = notice.subtitle.split(whereSeparator: \.isNewline).joined(separator: " ")
        content.subtitle = flat.count > 80 ? String(flat.prefix(79)) + "…" : flat
        content.body = notice.body
        content.categoryIdentifier = "prod"
        content.threadIdentifier = "prod"
        var info: [String: String] = ["prod": "1"]
        if let url = notice.url { info["url"] = url.absoluteString }
        content.userInfo = info
        content.sound = systemSound
        prodCount += 1
        let request = UNNotificationRequest(identifier: "prod-\(Int(Date().timeIntervalSince1970))-\(prodCount)", content: content, trigger: nil)
        let what = "\(notice.kinds) [\(notice.keys.joined(separator: ","))]"
        UNUserNotificationCenter.current().add(request) { error in
            Task { @MainActor in self.note("posted a prod notification: \(what)\(error.map { " failed: \($0.localizedDescription)" } ?? "")") }
        }
    }

    private var prodCount = 0

    /// The notification's own sound: none while AI Notch plays its event sounds (they replace it;
    /// one sound per event, and a switch turned off silences that event's notification too).
    private var systemSound: UNNotificationSound? { SoundPlayer.shared.replacesSystemSound ? nil : .default }

    /// A VPN connection dropped. Unlike the other status news it notifies while unlocked too:
    /// traffic has stopped going through the VPN. Its one action opens the VPN panel.
    func postVPN(title: String, subtitle: String, body: String) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.categoryIdentifier = "alert"
        content.userInfo = ["vpn": "1"]
        content.sound = systemSound
        let request = UNNotificationRequest(identifier: "vpn-dropped", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            Task { @MainActor in self.note("posted “\(title)”\(error.map { " failed: \($0.localizedDescription)" } ?? "")") }
        }
    }

    /// The machine guard's memory-critical news: only while the screen is locked, like the other
    /// status news. Its one action is Open (the notch's Machine panel); nothing is ever closed
    /// from a notification.
    func postMachine(title: String, subtitle: String, body: String) {
        guard isAvailable, Self.mayPostAlerts else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.categoryIdentifier = "alert"
        content.userInfo = ["machine": "1"]
        content.sound = systemSound
        let request = UNNotificationRequest(identifier: "machine-critical", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            Task { @MainActor in self.note("posted “\(title)”\(error.map { " failed: \($0.localizedDescription)" } ?? "")") }
        }
    }

    /// News on a pull request (approved, changes requested, new comments, a review request, a
    /// failed build, merged or declined, ready to merge): only while the screen is locked, like the other status news. One per pull
    /// request and kind, a newer one replacing the older. "Open" (or a click) opens it on the web.
    /// The log gets the kind only, never the title.
    func postPullRequest(_ event: PREvent) {
        guard isAvailable, Self.mayPostAlerts else { return }
        let content = UNMutableNotificationContent()
        switch event.kind {
        case .approved: content.title = "Pull request approved"
        case .changesRequested: content.title = "Changes requested"
        case .newComments: content.title = "New comments"
        case .reviewRequested: content.title = "Review requested"
        case .buildFailed: content.title = "Pull request build failed"
        case .merged: content.title = "Merged: " + oneLine(event.title, 60)
        case .declined: content.title = "Declined: " + oneLine(event.title, 60)
        case .readyToMerge: content.title = "Ready to merge: " + oneLine(event.title, 60)
        }
        var flat = "\(event.pr.repo) #\(event.pr.id) · " + event.title.split(whereSeparator: \.isNewline).joined(separator: " ")
        switch event.kind {
        case .merged, .declined, .readyToMerge: flat = "\(event.pr.repo) #\(event.pr.id)"   // the title is above
        default: break
        }
        content.subtitle = flat.count > 80 ? String(flat.prefix(79)) + "…" : flat
        if case .buildFailed(let pipeline?) = event.kind {
            content.body = "Pipeline #\(pipeline.number) failed"
        } else {
            content.body = event.text
        }
        content.categoryIdentifier = "pullrequest"
        if let url = event.url { content.userInfo = ["url": url.absoluteString] }
        content.sound = systemSound
        let request = UNNotificationRequest(identifier: "pr-\(event.pr.key)-\(event.tag)", content: content, trigger: nil)
        let tag = event.tag
        UNUserNotificationCenter.current().add(request) { error in
            Task { @MainActor in self.note("posted a pull-request notification (\(tag))\(error.map { " failed: \($0.localizedDescription)" } ?? "")") }
        }
    }

    private func oneLine(_ text: String, _ limit: Int) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return flat.count > limit ? String(flat.prefix(limit - 1)) + "…" : flat
    }

    /// Status news notifies only while the screen is locked; a preview may say otherwise.
    static var mayPostAlerts: Bool {
        shared.isScreenLocked || (CommandLine.arguments.contains("--preview") && CommandLine.arguments.contains("--notify-unlocked"))
    }

    /// When the last click on a notification arrived. Read from the reopen handler on the main
    /// thread, so it sits behind a lock instead of the main actor.
    private nonisolated static let responseClock = ResponseClock()
    nonisolated static var lastResponse: Date? { responseClock.value }
    nonisolated static func markResponse() { responseClock.set(Date()) }

    func note(_ line: String) {
        NotchLog.append(line)
    }
}

/// A date behind a lock, set by the notification click and read by the reopen check.
private final class ResponseClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date?
    var value: Date? { lock.lock(); defer { lock.unlock() }; return date }
    func set(_ new: Date) { lock.lock(); date = new; lock.unlock() }
}

extension Notifier: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let session = info["session"] as? String
        let build = info["build"] as? String
        let url = (info["url"] as? String).flatMap(URL.init(string:))
        let machine = info["machine"] != nil
        let vpn = info["vpn"] != nil
        let review = info["review"] as? String
        let prod = info["prod"] != nil
        let stop = info["stop"] != nil
        let checks = info["checks"] != nil
        let limit = info["limit"] != nil
        let reminder = info["reminder"] as? String
        let action = response.actionIdentifier
        // Marked before anything else: macOS may tell the app to "reopen" around the same moment,
        // and that must not open Setup (see AppDelegate.applicationShouldHandleReopen).
        Notifier.markResponse()
        let kind = prod ? "prod" : stop ? "agent stands still" : reminder != nil ? "reminder" : machine ? "machine" : vpn ? "vpn" : session != nil ? "session"
            : review != nil ? "review" : checks ? "health check" : limit ? "limit"
            : build != nil ? "build" : url != nil ? "pull request" : "other"
        Task { @MainActor in
            Notifier.shared.note("notification click: \(kind), action \(action)")
            if prod {
                // Snooze opens nothing; a dismissal neither.
                if action == "snooze" {
                    Notifier.shared.onProdSnooze?()
                } else if action != UNNotificationDismissActionIdentifier, let url {
                    SafeLink.open(url, for: .datadog)
                }
                completionHandler()
                return
            }
            if stop {
                if action != UNNotificationDismissActionIdentifier { Notifier.shared.onStop?(action == "notNow") }
                completionHandler()
                return
            }
            if let reminder {
                if action != UNNotificationDismissActionIdentifier { Notifier.shared.onReminder?(action == "later" ? .later : action == "done" ? .done : .open, reminder) }
                completionHandler()
                return
            }
            SafeLink.open(url, for: .anyKnown)
            if machine, action != UNNotificationDismissActionIdentifier { Notifier.shared.onMachine?() }
            if vpn, action != UNNotificationDismissActionIdentifier { Notifier.shared.onVPN?() }
            if checks, action != UNNotificationDismissActionIdentifier { Notifier.shared.onChecks?() }
            if limit, action != UNNotificationDismissActionIdentifier { Notifier.shared.onLimit?() }
            if let review { Notifier.shared.onReviewOpen?(review) }
            if let session { Notifier.shared.onOpen?(session) }
            if let build { Notifier.shared.onBuild?(build, action == "copy" ? .copy : .open) }
            completionHandler()
        }
    }
}

extension Notifier {
    /// A review or follow-up finished ("#214 web-app · Request changes · 1 blocking"); a click opens the window on it.
    /// Unlike status news, a finished review notifies while the screen is unlocked too: it asks
    /// for a decision. Posted only when it says something new (`ReviewNews`). Setup's "Review done" turns it off.
    func postReviewDone(prID: String, title: String, body: String) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["review": prID]
        content.sound = systemSound
        let request = UNNotificationRequest(identifier: "review-\(prID)-\(Int(Date().timeIntervalSince1970))", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            Task { @MainActor in self.note("posted review done \(prID)\(error.map { " failed: \($0.localizedDescription)" } ?? "")") }
        }
    }
}

extension Notifier {
    /// Reminders whose time came, one each: only while the screen is locked. The log gets the count only.
    func postReminders(_ list: [DueReminder]) {
        guard isAvailable, Self.mayPostAlerts else { return }
        for due in list {
            let content = UNMutableNotificationContent()
            content.title = oneLine(due.reminder.name, 80)
            content.body = oneLine("Your reminder. " + due.line, 160)
            content.categoryIdentifier = "reminder"
            content.userInfo = ["reminder": due.reminder.id]
            content.sound = systemSound
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: due.id, content: content, trigger: nil)) { error in
                Task { @MainActor in self.note("posted a reminder\(error.map { " failed: \($0.localizedDescription)" } ?? "")") }
            }
        }
    }
}

extension Notifier {
    /// Agents that stand still, in one line: only while the screen is locked. A later one takes the place of the one
    /// before. The log gets the count only, never a name or a question.
    func postStops(_ stops: [AgentStop]) {
        guard isAvailable, Self.mayPostAlerts, let words = StopWords.notice(stops, now: Date().timeIntervalSince1970) else { return }
        let content = UNMutableNotificationContent()
        content.title = oneLine(words.title, 80)
        content.body = oneLine(words.body, 160)
        content.categoryIdentifier = words.asks ? "question" : "stuck"
        content.userInfo = ["stop": "1"]
        content.sound = systemSound
        let request = UNNotificationRequest(identifier: "agents-stand-still", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            Task { @MainActor in self.note("posted that \(stops.count) agents stand still\(error.map { " failed: \($0.localizedDescription)" } ?? "")") }
        }
    }
}

extension Notifier {
    /// A health check turned to Watch or Act now (the caller posts only while the screen is locked), with the sound
    /// chosen for production alerts. "Open" (or a click) opens All checks.
    func postLaunch(id: String, title: String, body: String) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = "launch"
        content.categoryIdentifier = "alert"
        content.userInfo = ["checks": "1"]
        content.sound = systemSound
        let request = UNNotificationRequest(identifier: "launch-\(id)-\(Int(Date().timeIntervalSince1970))", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            Task { @MainActor in self.note("posted launch \(id)\(error.map { " failed: \($0.localizedDescription)" } ?? "")") }
        }
        SoundPlayer.shared.play(.prodAlert)
    }
}

extension Notifier {
    /// A Claude usage limit crossed 80% or 95%: notifies while unlocked too (you are about to be
    /// stopped mid-work). One per window, threshold and reset. "Open" (or a click) opens the Usage page.
    func postLimit(id: String, title: String, body: String) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = "alert"
        content.userInfo = ["limit": "1"]
        content.sound = .default
        let request = UNNotificationRequest(identifier: "limit-\(id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            Task { @MainActor in self.note("posted limit \(id)\(error.map { " failed: \($0.localizedDescription)" } ?? "")") }
        }
    }
}

/// Which session alerts are on (Setup): a context window nearly full, and a turn that ended on an
/// API error. Both default on; like every session notification they post only while the screen is locked.
enum SessionAlerts {
    static let contextKey = "alerts.contextFull"
    static let failureKey = "alerts.sessionFailed"
    static var contextOn: Bool { UserDefaults.standard.object(forKey: contextKey) as? Bool ?? true }
    static var failureOn: Bool { UserDefaults.standard.object(forKey: failureKey) as? Bool ?? true }
}

/// Watches Claude's usage limits for the 80% and 95% marks, with the time to the reset and, when
/// two readings allow, when this pace runs out.
@MainActor
final class LimitAlerts {
    static let shared = LimitAlerts()
    static let enabledKey = "limits.alerts"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    private static let sentKey = "limits.alertsSent"
    private static let marks: [Double] = [95, 80]

    /// The previous reading per window, for the pace.
    private var previous: [String: (used: Double, at: Double)] = [:]

    func check(_ limits: ToolLimits) {
        guard Self.isEnabled else { return }
        for (name, window) in [("5-hour", limits.fiveHour), ("weekly", limits.weekly)] {
            guard let window else { continue }
            let used = window.usedPercent
            var pace: Double?
            if let last = previous[name], limits.at > last.at + 60, used > last.used {
                pace = (used - last.used) / (limits.at - last.at)
            }
            if previous[name].map({ used < $0.used }) ?? true || pace != nil { previous[name] = (used, limits.at) }
            guard let mark = Self.marks.first(where: { used >= $0 }) else { continue }
            let sent = UserDefaults.standard.stringArray(forKey: Self.sentKey) ?? []
            guard let id = LimitMarks.fresh(window: name, mark: Int(mark), resetsAt: window.resetsAt, at: limits.at, sent: sent) else { continue }
            UserDefaults.standard.set(Array((sent + [id]).suffix(40)), forKey: Self.sentKey)
            var parts: [String] = []
            if let resets = window.resetsAt, resets > limits.at { parts.append("Resets in \(elapsed(resets - limits.at)).") }
            if let pace, pace > 0 {
                let left = (100 - used) / pace
                if let resets = window.resetsAt, limits.at + left < resets {
                    parts.append("At this pace it runs out in about \(elapsed(left)).")
                }
            }
            Notifier.shared.postLimit(id: id, title: "Claude \(name) limit at \(Int(used.rounded()))%", body: parts.joined(separator: " "))
        }
    }
}
