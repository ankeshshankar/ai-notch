import AppKit
import ApplicationServices
import SwiftUI
import UserNotifications
import NotchCore
import ReviewCore
import VPNCore

/// The setup window's state: each item's live status, re-read every second while it is open.
/// Nothing is written until Set Up (or Disconnect) is clicked.
@MainActor
final class SetupModel: ObservableObject {
    @Published private(set) var location = AppLocation.current()
    @Published private(set) var claude: ItemStatus = .notSetUp
    /// Nil when there is no `~/.cursor`: the row is not shown.
    @Published private(set) var cursor: ItemStatus?
    /// Nil without `~/.codex` or `~/.gemini`: their rows are not shown.
    @Published private(set) var codex: ItemStatus?
    /// Whether Codex runs the hooks that are in its file: it asks the user first. Nil: not asked yet.
    @Published private(set) var codexTrust: CodexTrust?
    @Published private(set) var gemini: ItemStatus?
    /// Nil without `~/.config/opencode`.
    @Published private(set) var opencode: ItemStatus?
    @Published private(set) var login: ItemStatus = .notSetUp
    @Published private(set) var notifications: UNAuthorizationStatus?
    @Published private(set) var accessibility = false
    /// The optional items Set Up asks for.
    @Published var wantsNotifications = true
    @Published var wantsAccessibility = false
    /// The agent process watcher (AgentWatcher): on unless turned off here.
    @Published private(set) var watchAgents = AgentWatcher.isEnabled
    /// The last Set Up's or Disconnect's errors, by item.
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var backups: [String] = []
    /// The last probe of this copy's hook (nil: not probed yet) and the hook's quarantine flag
    /// then. Probed when the window opens, on Set Up and on Check Again; never on the timer.
    @Published private(set) var probe: HookProbe.Result?
    @Published private(set) var quarantine: String?
    @Published private(set) var probing = false
    /// builds.json, and the build sources it sets up, from the running notch (nil when the file
    /// leaves a source out, and in a setup preview).
    @Published private(set) var buildsConfig = BuildsConfigInfo(nil, exists: false)
    @Published private(set) var eas: BuildSourceInfo?
    @Published private(set) var bitbucket: BuildSourceInfo?
    /// Pull requests: on or off in builds.json, and whether they read (nil without a bitbucket part).
    @Published private(set) var pullRequests: PRSetupInfo?
    @Published private(set) var prNotify = ReviewStore.NotifyPrefs.load()
    /// Automatic reviews of the pull requests I review, and whether the write token (Approve) is stored.
    @Published private(set) var autoReviewOn = UserDefaults.standard.object(forKey: PRReviewStore.autoKey) as? Bool ?? true
    @Published private(set) var writeTokenSet = false
    @Published var reviewNames = ReviewNames.load()
    @Published var autoRepos = ReviewRepos.load().text
    /// Production (Datadog): its state, and which of its news notifies.
    @Published private(set) var prod = ProdSetupInfo.make(nil)
    @Published private(set) var prodAlerts = ProdAlertPrefs.load()
    /// The machine guard: on or off, and whether memory critical notifies.
    @Published private(set) var machineOn = UserDefaults.standard.object(forKey: "machine.enabled") as? Bool ?? true
    @Published private(set) var commandsOn = CommandsStore.isEnabled
    @Published private(set) var hotkeysOn = Hotkeys.isEnabled
    @Published private(set) var limitAlertsOn = LimitAlerts.isEnabled
    @Published private(set) var contextAlertsOn = SessionAlerts.contextOn
    @Published private(set) var failureAlertsOn = SessionAlerts.failureOn
    @Published private(set) var telemetryOn = AgentTelemetry.isOn()
    @Published private(set) var telemetryProblem: String?
    @Published private(set) var machineNotify = UserDefaults.standard.object(forKey: "machine.notifyCritical") as? Bool ?? true
    /// The page that shows.
    @Published var page = SetupPage.general
    /// Set Up was clicked in this window and went through: General says so.
    @Published private(set) var didSetUp = false
    private var probedAt = Date.distantPast
    private var pendingProbe: HookProbe.Run?
    private var trustAskedAt = Date.distantPast
    private var isAskingTrust = false
    private var timer: Timer?

    var hookBlocked: Bool { probe.map { !$0.runs } ?? false }
    var requiredDone: Bool {
        location.problem == nil && !hookBlocked && claude.isDone && (cursor?.isDone ?? true)
            && (codex?.isDone ?? true) && (gemini?.isDone ?? true) && (opencode?.isDone ?? true) && login.isDone
    }
    /// Hooks in the user's files point at this copy (all of them or some).
    var connected: Bool {
        let all: [ItemStatus?] = [claude, cursor, codex, gemini, opencode]
        return all.contains { (status: ItemStatus?) -> Bool in status == .done || status == .incomplete }
    }
    var unquarantineCommand: String { HookProbe.unquarantineCommand(location.bundle) }

    func start() {
        refresh()
        // The sign-in is read again (it may have changed while the window was closed).
        DatadogAuthModel.shared.reload()
        // A probe from the launch check a moment ago stands; otherwise check again.
        if Date().timeIntervalSince(probedAt) > 5 { checkHook() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        AccountStore.shared.setupShows(false)
        didSetUp = false
    }

    func refresh() {
        let location = AppLocation.current()
        if location.bundle != self.location.bundle || location.problem != self.location.problem { self.location = location }
        set(\.claude, Setup.claudeStatus(location))
        if claude.isDone { UserDefaults.standard.set(location.bundle.path, forKey: SetupWindowController.connectedKey) }
        set(\.cursor, Setup.hasCursor ? Setup.cursorStatus(location) : nil)
        set(\.codex, Setup.hasCodex ? Setup.codexStatus(location) : nil)
        set(\.gemini, Setup.hasGemini ? Setup.geminiStatus(location) : nil)
        set(\.opencode, OpenCodePlugin.hasOpenCode ? OpenCodePlugin.status(hook: location.hook.path) : nil)
        set(\.login, Setup.loginStatus(location))
        set(\.accessibility, AXIsProcessTrusted())
        set(\.buildsConfig, BuildsConfigInfo(BuildsConfig.current, exists: BuildsConfig.fileExists))
        let builds = SetupWindowController.shared.builds
        set(\.eas, builds.flatMap { $0.easOn ? BuildSourceInfo.eas($0.eas) : nil })
        set(\.bitbucket, builds.flatMap { $0.bitbucketOn ? BuildSourceInfo.bitbucket($0.bitbucket) : nil })
        let reviews = SetupWindowController.shared.reviews
        set(\.pullRequests, PRSetupInfo.make(reviews))
        if let reviews {
            set(\.prNotify, reviews.notify)
            set(\.autoReviewOn, reviews.autoReview.autoOn)
            set(\.writeTokenSet, reviews.autoReview.hasWriteToken)
            reviews.autoReview.refreshWriteToken()
        }
        let prodStore = SetupWindowController.shared.prod
        set(\.prod, ProdSetupInfo.make(prodStore))
        if let prodStore { set(\.prodAlerts, prodStore.alertPrefs) }
        if let machine = SetupWindowController.shared.machine {
            set(\.machineOn, machine.isOn)
            set(\.machineNotify, machine.notifyCritical)
        }
        Notifier.shared.permission { [weak self] status in self?.set(\.notifications, status) }
        AccountStore.shared.setupShows(page == .accounts)
        askCodex()
    }

    /// Asks Codex whether it runs the hooks, off the main thread, while General shows them: every 15 seconds while they wait
    /// for the user's yes, else once a minute. The yes itself is only ever given in Codex.
    private func askCodex() {
        guard codex == .done else { trustAskedAt = .distantPast; return set(\.codexTrust, nil) }
        let isWaiting = if case .waiting = codexTrust { true } else { codexTrust == .notConnected }
        guard page == .general, !isAskingTrust, Date().timeIntervalSince(trustAskedAt) >= (isWaiting ? 15 : 60) else { return }
        isAskingTrust = true; trustAskedAt = Date()
        let folder = SetupPaths.isTestHome ? SetupPaths.codexDir.path : nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let trust = CodexProbe.trust(folder: folder)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isAskingTrust = false
                    if self.codex == .done { self.set(\.codexTrust, trust) }
                }
            }
        }
    }

    /// Publishes only a change, so the once-a-second refresh redraws nothing when nothing moved.
    private func set<T: Equatable>(_ key: ReferenceWritableKeyPath<SetupModel, T>, _ value: T) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }

    /// Probes the hook off the main thread (answered within `HookProbe.timeout`) and calls `then`
    /// on the main thread with whether it ran.
    func checkHook(then: ((Bool) -> Void)? = nil) {
        guard location.problem == nil else { return }
        guard !probing else { return }
        probing = true
        let hook = location.hook
        // A probe macOS is still judging is waited on, not stacked with another (see killAfter).
        let run = pendingProbe.flatMap { $0.isRunning ? $0 : nil } ?? HookProbe.Run(hook)
        pendingProbe = run
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = run.result()
            let mark = HookProbe.quarantine(hook)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.note(result, quarantine: mark)
                    then?(result.runs)
                }
            }
        }
    }

    /// A probe's outcome, from `checkHook` or the launch check.
    func note(_ result: HookProbe.Result, quarantine: String?) {
        probing = false
        probedAt = Date()
        probe = result
        self.quarantine = quarantine
    }

    /// Set Up and Check Again: the hook must run first; only then is anything written.
    func setUp() {
        checkHook { [weak self] runs in
            guard runs, let self, let probe = self.probe else { return }
            self.connect(probe)
        }
    }

    private func connect(_ probe: HookProbe.Result) {
        let outcome = Setup.connect(location, probe: probe)
        errors = outcome.errors
        backups = outcome.written.compactMap { $0.backup.map(SetupPaths.short) }
        UserDefaults.standard.set(location.bundle.path, forKey: SetupWindowController.seenKey)
        if location.problem == nil {
            if wantsNotifications, notifications == .notDetermined {
                Notifier.shared.requestPermission { [weak self] _ in self?.refresh() }
            }
            if wantsAccessibility, !accessibility { askForAccessibility() }
        }
        trustAskedAt = .distantPast
        refresh()
        didSetUp = requiredDone
    }

    func disconnect() {
        let outcome = Setup.disconnect()
        UserDefaults.standard.removeObject(forKey: SetupWindowController.connectedKey)
        errors = outcome.errors
        backups = outcome.written.compactMap { $0.backup.map(SetupPaths.short) }
        refresh()
    }

    /// Which Datadog alerts notify, pop the notch open or remind (the running notch's, else saved).
    func setProdAlerts(_ prefs: ProdAlertPrefs) {
        prodAlerts = prefs
        if let prod = SetupWindowController.shared.prod { prod.setAlertPrefs(prefs) } else { prefs.save() }
    }

    /// The pull-requests switch: written into builds.json (the source of truth), picked up
    /// within seconds.
    func setPullRequests(_ on: Bool) {
        errors["prs"] = BuildsConfig.setPullRequests(on)
        refresh()
    }

    func setPRNotify(_ prefs: ReviewStore.NotifyPrefs) {
        prNotify = prefs
        if let reviews = SetupWindowController.shared.reviews { reviews.setNotify(prefs) } else { prefs.save() }
    }

    func setAutoReview(_ on: Bool) {
        autoReviewOn = on
        if let reviews = SetupWindowController.shared.reviews { reviews.autoReview.setAuto(on) } else { UserDefaults.standard.set(on, forKey: PRReviewStore.autoKey) }
    }

    /// Check Again for Bitbucket: Pipelines and pull requests read the Keychain again now.
    func recheckBitbucket() {
        SetupWindowController.shared.builds?.recheckBitbucket()
        SetupWindowController.shared.reviews?.recheckToken()
    }

    func setWatchAgents(_ on: Bool) {
        watchAgents = on
        UserDefaults.standard.set(on, forKey: AgentWatcher.enabledKey)
    }

    func setMachineOn(_ on: Bool) {
        machineOn = on
        if let machine = SetupWindowController.shared.machine { machine.setEnabled(on) } else { UserDefaults.standard.set(on, forKey: "machine.enabled") }
    }

    func setTelemetry(_ on: Bool) {
        telemetryProblem = on ? AgentTelemetry.turnOn(hook: location.hook) : AgentTelemetry.turnOff()
        telemetryOn = AgentTelemetry.isOn()
    }

    func setLimitAlerts(_ on: Bool) {
        limitAlertsOn = on
        UserDefaults.standard.set(on, forKey: LimitAlerts.enabledKey)
    }

    func setContextAlerts(_ on: Bool) {
        contextAlertsOn = on
        UserDefaults.standard.set(on, forKey: SessionAlerts.contextKey)
    }

    func setFailureAlerts(_ on: Bool) {
        failureAlertsOn = on
        UserDefaults.standard.set(on, forKey: SessionAlerts.failureKey)
    }

    func setHotkeys(_ on: Bool) {
        hotkeysOn = on
        UserDefaults.standard.set(on, forKey: Hotkeys.enabledKey)
        Hotkeys.shared.apply()
    }

    func setCommandsOn(_ on: Bool) {
        commandsOn = on
        UserDefaults.standard.set(on, forKey: CommandsStore.enabledKey)
    }

    func setMachineNotify(_ on: Bool) {
        machineNotify = on
        if let machine = SetupWindowController.shared.machine { machine.setNotify(on) } else { UserDefaults.standard.set(on, forKey: "machine.notifyCritical") }
    }

    func askForNotifications() {
        if notifications == .denied {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
        } else {
            Notifier.shared.requestPermission { [weak self] _ in self?.refresh() }
        }
    }

    func askForAccessibility() {
        // The notch's first jump would ask too; asked here, it does not ask again.
        UserDefaults.standard.set(true, forKey: "askedForAccessibility")
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}

/// builds.json in Setup: whether it is there and what it sets up.
struct BuildsConfigInfo: Equatable {
    var text: String
    var ok: Bool
    var isSetUp: Bool
    var problems: [String]

    init(_ config: BuildsConfig?, exists: Bool) {
        let parts = [config?.eas != nil ? "EAS" : nil, config?.bitbucket != nil ? "Bitbucket" : nil].compactMap { $0 }
        problems = config?.problems ?? []
        isSetUp = !parts.isEmpty
        ok = isSetUp && problems.isEmpty
        text = isSetUp ? parts.joined(separator: " · ") : exists ? "Check the file" : "Not set up"
    }
}

/// Production's line in Setup: a few words, whether it works, its ⓘ, and whether the steps show.
struct ProdSetupInfo: Equatable {
    var text: String
    var ok: Bool
    var help: String
    /// No `datadog` in builds.json: the example shows.
    var needsConfig = false
    /// Not connected, the sign-in ended, or keys Datadog refused.
    var needsKeys = false

    static let about = "The dashboard's Production page, and the window in the open notch: Datadog monitors (a search query from \(BuildsConfig.displayPath), muted ones count as OK), active incidents, and a few numbers, read with your Datadog sign-in (monitors_read, incident_read, timeseries_query, apm_read, events_read) or, without one, a read-only service-account key from the Keychain (\(DatadogConfig.keyService)). Monitors every minute (3 while the screen is locked), incidents every 3 minutes, the numbers every 5 and Watchdog every 15 (not while locked): about 110 requests an hour, up to 144 in the 20 minutes after a push from a linked repo (the deploy check), never more than 150, backing off on Datadog's rate-limit headers. Never mutes or changes anything in Datadog."

    @MainActor static func make(_ prod: ProdStore?) -> ProdSetupInfo {
        guard BuildsConfig.current?.datadog != nil else {
            return ProdSetupInfo(text: "Not set up", ok: false, help: about, needsConfig: true)
        }
        guard let prod else { return ProdSetupInfo(text: "Not connected", ok: false, help: about, needsKeys: true) }
        let snapshot = prod.snapshot
        switch snapshot.access {
        case .notConfigured, .noKeys:
            return ProdSetupInfo(text: "Not connected", ok: false, help: DatadogConfig.setupHelp + "\n\n" + about, needsKeys: true)
        case .signInAgain(let why):
            return ProdSetupInfo(text: "Sign in again", ok: false, help: why + "\n\n" + about, needsKeys: true)
        case .rejected(let why) where snapshot.viaSignIn:
            return ProdSetupInfo(text: "Refused", ok: false, help: why + "\n\n" + about)
        case .rejected(let why):
            return ProdSetupInfo(text: "Key rejected", ok: false, help: why + " Store new keys (the steps below); they are picked up within a minute.\n\n" + about, needsKeys: true)
        case .ok:
            if snapshot.monitorsAt == 0 {
                return ProdSetupInfo(text: snapshot.problem?.text.capitalizedFirst ?? "Checking…", ok: false, help: (snapshot.problem.map { $0.help + "\n\n" } ?? "") + about)
            }
            var notes = [snapshot.incidentsNote.map { "Incidents: \($0)." }, snapshot.numbersNote.map { "Numbers: \($0)." }].compactMap { $0 }
            if let problem = snapshot.problem { notes.insert("\(problem.text.capitalizedFirst): \(problem.help)", at: 0) }
            let count = snapshot.monitorTotal == 1 ? "1 monitor" : "\(snapshot.monitorTotal) monitors"
            let via = snapshot.viaSignIn ? "Read with your Datadog sign-in. " : "Read with the service-account keys. "
            return ProdSetupInfo(text: "Connected · \(count)", ok: notes.isEmpty,
                                 help: (notes.isEmpty ? "" : notes.joined(separator: "\n") + "\n\n") + via + about + " (\(snapshot.requestsLastHour) in the last hour.)")
        }
    }
}

/// Pull requests' line in Setup: on or off, whether they read, and its ⓘ. A missing scope is a
/// grey hint, never an error.
struct PRSetupInfo: Equatable {
    var text: String
    var ok: Bool
    var on: Bool
    var help: String
    /// The token cannot read pull requests (no read:pullrequest, none stored, refused): the
    /// steps can show.
    var needsToken = false

    static let about = "Your open pull requests and the ones waiting for your review, in the repositories of bitbucket in \(BuildsConfig.displayPath), with the same token as Builds (it needs read:pullrequest; read:user finds your account at once). Mine every 2 minutes, each repository's review list every 10 (20 while one of your pipelines runs), details only for what changed, and the merge checks of up to 4 of yours (those on a live session first) every 15 minutes: about 70 requests an hour for 7 repositories plus up to 18 for those checks, capped at 150, beside Pipelines' own budget. Read only. The switch writes \"pullRequests\" into the bitbucket part of that file."

    @MainActor static func make(_ reviews: ReviewStore?) -> PRSetupInfo? {
        guard let bitbucket = BuildsConfig.current?.bitbucket else { return nil }
        guard bitbucket.pullRequests else { return PRSetupInfo(text: "Off", ok: false, on: false, help: about) }
        guard let reviews else { return PRSetupInfo(text: "On", ok: false, on: true, help: about) }
        if let status = reviews.status {
            let needsToken = status.isSetup && status.text != "no repositories" && status.text != "who am I?"
            return PRSetupInfo(text: status.text.prefix(1).uppercased() + status.text.dropFirst(), ok: false, on: true,
                               help: status.help + "\n\n" + about, needsToken: needsToken)
        }
        if reviews.updatedAt == 0 { return PRSetupInfo(text: "Checking…", ok: false, on: true, help: about) }
        let repos = BitbucketConfig.loadReposCached().count
        return PRSetupInfo(text: "Connected · " + (repos == 1 ? "1 repo" : "\(repos) repos"), ok: true, on: true,
                           help: about + (reviews.requestSummary.isEmpty ? "" : " (\(reviews.requestSummary).)"))
    }
}

/// One build source's line in Setup: a few words, whether it works, and its ⓘ.
struct BuildSourceInfo: Equatable {
    var text: String
    var ok: Bool
    var help: String
    /// Not connected yet: Setup shows the steps.
    var needsSetup = false

    static func eas(_ snapshot: EASSnapshot) -> BuildSourceInfo {
        let about = "Read over Expo's GraphQL API (the one eas-cli uses) with the CLI's own login from ~/.expo/state.json, or an EXPO_TOKEN in the Keychain (\(EASConfig.tokenService)) if you store one; if that API fails or changes, the EAS CLI (eas build:list) stands in. A build in flight every 25 s, the list every 5 minutes (every minute while anything runs), paused while the screen is locked. Never starts or cancels a build."
        if let status = snapshot.status { return BuildSourceInfo(text: status.text, ok: false, help: status.help + "\n\n" + about) }
        if snapshot.fetchedAt == 0 { return BuildSourceInfo(text: "Checking…", ok: false, help: about) }
        let via = snapshot.via.map { " · \($0)" } ?? ""
        let fallback = snapshot.fallback.map { "GraphQL failed (\($0)); the CLI stands in for now.\n\n" } ?? ""
        return BuildSourceInfo(text: "Connected\(via)", ok: true, help: fallback + about)
    }

    static func bitbucket(_ snapshot: BitbucketSnapshot) -> BuildSourceInfo {
        let about = "Read over Bitbucket's API with a read-only token from the Keychain (\(BitbucketConfig.tokenService)): one workspace request every 2 minutes for pushes, every repository every 15 minutes, one with a running pipeline every 25 s, under 390 requests an hour (\(snapshot.requestsLastHour) in the last hour), paused while the screen is locked. Repositories: bitbucket in \(BuildsConfig.displayPath). Never starts, stops or reruns a pipeline."
        if let status = snapshot.status {
            return BuildSourceInfo(text: status.text.prefix(1).uppercased() + status.text.dropFirst(), ok: false, help: status.help + "\n\n" + about, needsSetup: status.isSetup)
        }
        if snapshot.fetchedAt == 0 { return BuildSourceInfo(text: "Checking…", ok: false, help: about) }
        var text = "Connected · " + (snapshot.repoCount == 1 ? "1 repository" : "\(snapshot.repoCount) repositories")
        if let expiry = snapshot.tokenExpiresAt {
            let days = Int((expiry - Date().timeIntervalSince1970) / 86_400)
            if days < 14 { text += " · token expires in \(max(0, days))d" }
        }
        return BuildSourceInfo(text: text, ok: true, help: about)
    }
}

/// The window itself: opened on a first launch, when the app is opened again, and from the
/// notch's menu.
@MainActor
final class SetupWindowController: NSObject, NSWindowDelegate {
    static let shared = SetupWindowController()
    /// The app path whose setup window was last seen: a copy moved elsewhere shows it again.
    static let seenKey = "setupSeenPath"
    /// The app path whose hooks were last seen connected. Hooks gone from under it without the
    /// window's Disconnect (a Homebrew upgrade's uninstall step takes them out) show it again.
    static let connectedKey = "setupConnectedPath"
    /// A preview's window quits the app when it closes.
    var quitsOnClose = false
    /// The running notch's builds, for the Builds page.
    weak var builds: BuildStore?
    /// The running notch's prod health, for the Production page.
    weak var prod: ProdStore?
    /// The running notch's machine guard, for the Machine page.
    weak var machine: MachineStore?
    /// The running notch's VPN, for the VPN and Power pages.
    weak var vpn: VPNStore?
    /// The running notch's pull requests, for their page.
    weak var reviews: ReviewStore?
    let model = SetupModel()
    private var window: NSWindow?

    /// A first launch of this copy that is not set up shows the window by itself, and so does a
    /// launch that finds the hooks this copy had gone.
    func shouldShowAtLaunch() -> Bool {
        let location = AppLocation.current()
        let defaults = UserDefaults.standard
        if location.problem != nil { return true }
        if Setup.claudeStatus(location).isDone {
            defaults.set(location.bundle.path, forKey: Self.connectedKey)
            return false
        }
        let path = location.bundle.path
        return defaults.string(forKey: Self.seenKey) != path || defaults.string(forKey: Self.connectedKey) == path
    }

    /// A launch that does not show the window by itself: when the hooks point at this copy, its
    /// hook is probed in the background, and one macOS now blocks shows the window with that
    /// state (as hooks gone from under it do).
    func checkHookAtLaunch() {
        let location = AppLocation.current()
        guard location.problem == nil else { return }
        let here: [ItemStatus] = [.done, .incomplete]
        let connected = here.contains(Setup.claudeStatus(location))
            || (Setup.hasCursor && here.contains(Setup.cursorStatus(location)))
            || (Setup.hasCodex && here.contains(Setup.codexStatus(location)))
            || (Setup.hasGemini && here.contains(Setup.geminiStatus(location)))
            || UserDefaults.standard.string(forKey: Self.connectedKey) == location.bundle.path
        guard connected else { return }
        model.checkHook { [weak self] runs in
            if !runs { self?.show() }
        }
    }

    static let size = NSSize(width: 800, height: 660), minimum = NSSize(width: 660, height: 420)
    /// Kept clear of the screen's edges (menu bar and Dock excluded).
    private static let margin: CGFloat = 24

    /// Opens the window in the middle of the notch's screen, at `page` when one is asked for.
    func show(page: SetupPage? = nil) {
        if let page { model.page = page }
        let window = self.window ?? makeWindow()
        model.start()
        if !window.isVisible {
            if page == nil { model.page = .general }
            let screen = Self.notchScreen.visibleFrame
            let size = NSSize(width: min(Self.size.width, screen.width - 2 * Self.margin), height: min(Self.size.height, screen.height - 2 * Self.margin))
            window.setFrame(NSRect(x: (screen.midX - size.width / 2).rounded(), y: (screen.midY - size.height / 2).rounded(), width: size.width, height: size.height), display: true)
        }
        // On this desktop first: an app with no window here is taken to one it has, such as a dashboard pinned on another desktop.
        window.orderFrontRegardless()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let view = SetupView(model: model, close: { [weak self] in self?.window?.close() },
                             confirmDisconnect: { [weak self] in self?.confirmDisconnect() })
        let host = NSHostingController(rootView: view)
        // The window keeps its own size: a page longer than it scrolls.
        host.sizingOptions = []
        let window = SetupNSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.collectionBehavior = [.fullScreenPrimary]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "AI Notch Setup"
        // An empty toolbar gives the title bar the page title's height, as in the dashboard, so the three window
        // buttons stand inside the sidebar.
        let bar = NSToolbar(identifier: "setup")
        bar.allowsUserCustomization = false
        window.titlebarSeparatorStyle = .none
        window.toolbar = bar
        window.toolbarStyle = .unified
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.level = .aboveNotch
        window.contentMinSize = Self.minimum
        window.delegate = self
        self.window = window
        return window
    }

    /// The screen with the notch (the built-in display), as the notch itself picks it; else the
    /// main one.
    private static var notchScreen: NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// `--setup-preview --cycle`: closes the window as its close button does.
    func closeForCheck() { window?.close() }

    /// The window's number and frame, for a preview's screenshots.
    var windowInfo: (number: Int, frame: NSRect)? { window.map { ($0.windowNumber, $0.frame) } }

    func windowWillClose(_ notification: Notification) {
        model.stop()
        UserDefaults.standard.set(model.location.bundle.path, forKey: Self.seenKey)
        if quitsOnClose { NSApp.terminate(nil) }
        // The window and its SwiftUI tree (the whole of Setup: about 15 MB) went on living, hidden,
        // after the first time it opened. Let go once the close has finished; show() makes a new one.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, !window.isVisible, !window.isMiniaturized else { return }
            window.delegate = nil
            window.contentViewController = nil
            self.window = nil
        }
    }

    private func confirmDisconnect() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Disconnect AI Notch?"
        alert.informativeText = "Its hooks leave Claude Code and Cursor, and your status line goes back to your own command. A backup is saved first."
        alert.addButton(withTitle: "Disconnect").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated { self?.model.disconnect() }
        }
    }
}

/// The setup window. The app has no menu bar of its own (it is an accessory), so the window
/// takes the standard keys itself: Control-Command-F for full screen, Command-W to close.
final class SetupNSWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        switch (event.charactersIgnoringModifiers?.lowercased(), mods) {
        case ("f", [.control, .command]):
            toggleFullScreen(nil)
            return true
        case ("w", [.command]):
            performClose(nil)
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }
}
