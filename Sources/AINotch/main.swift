import AppKit
import Combine

// `--studio-bench` is a preview that opens and closes: its other flags are filled in before anything reads them.
StudioBench.prepare()

/// A preview window for screenshots, never the app: it skips the one-copy check and the first-launch setup.
let isPreviewRun = CommandLine.arguments.contains("--preview") || CommandLine.arguments.contains("--setup-preview") || CommandLine.arguments.contains("--review-window-preview") || CommandLine.arguments.contains("--progress-replay") || CommandLine.arguments.contains("--release-board-preview") || CommandLine.arguments.contains("--board-bench") || CommandLine.arguments.contains("--studio-render") || CommandLine.arguments.contains("--studio-film")
let showSetupNotification = Notification.Name("info.ankeshshiv.notch.show-setup")
/// `AINotch --show-dashboard [pane]` asks the running copy to open the dashboard (a way in that needs no keys).
let showDashboardNotification = Notification.Name("info.ankeshshiv.notch.show-dashboard")

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SessionStore()
    private let builds = BuildStore()
    private let prod = ProdStore()
    private let machine = MachineStore()
    private let vpn = VPNStore()
    private let reviews = ReviewStore()
    private let releaseBoard = ReleaseBoardStore()
    private var controller: NotchController?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The panel follows the system's appearance, live. `--preview --theme light|dark` (or
        // `--setup-preview`) forces one for screenshots.
        let args = CommandLine.arguments
        if isPreviewRun, let i = args.firstIndex(of: "--theme"), i + 1 < args.count {
            NSApp.appearance = NSAppearance(named: args[i + 1] == "light" ? .aqua : .darkAqua)
        }
        // A preview never asks the real helper: it shows a fixed lid-awake state (`--lid-fixture`).
        if isPreviewRun {
            let i = args.firstIndex(of: "--lid-fixture")
            LidAwake.shared.applyFixture(i.flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "off")
        }
        let setup = SetupWindowController.shared
        // `--progress-replay`: the progress view of an existing run, read only (see ProgressReplay).
        if args.contains("--progress-replay") {
            ProgressReplay.run(args)
            return
        }
        // `--review-window-preview`: the review window alone, on fixtures (see PRReviewDev).
        if args.contains("--review-window-preview") {
            PRReviewDev.preview(args)
            return
        }
        // `--release-board-preview`: the release board alone, on sample data (no notch, no accounts).
        if args.contains("--release-board-preview") {
            ReleaseBoardDev.preview(args)
            return
        }
        // `--studio-render <folder>`: the studio notch with made-up agents, drawn offscreen to PNGs (dev only).
        if args.contains(StudioRender.flag) {
            StudioRender.run(args)
            return
        }
        // `--studio-film <folder>`: the same notch opened, answered and closed by a made-up pointer, a picture for every frame.
        if args.contains(StudioFilm.flag) {
            StudioFilm.run(args)
            return
        }
        // `--board-bench`: board timings offscreen on sample data (dev only).
        if args.contains("--board-bench") {
            BoardBench.run()
            return
        }
        // `--setup-preview`: the setup window alone (no notch, no socket), for screenshots; with
        // CLAUDE_NOTCH_SETUP_HOME it reads and writes a copy of a home folder.
        if args.contains("--setup-preview") {
            setup.quitsOnClose = true
            // `--focus production|vpn|…`: opened at a page (SetupPage's names).
            let focus = args.firstIndex(of: "--focus").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
            setup.show(page: focus.flatMap { SetupPage(flag: $0) })
            // Its number and frame once SwiftUI has laid it out, for `screencapture -l` and clicks.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard let info = setup.windowInfo else { return }
                FileHandle.standardError.write(Data("setup-window \(info.number) \(Int(info.frame.minX)) \(Int(info.frame.minY)) \(Int(info.frame.width)) \(Int(info.frame.height))\n".utf8))
            }
            // `--cycle`: closes it after 15 s and opens it again after 30 s (the window and its tree go
            // when it closes), for a memory check.
            if args.contains("--cycle") {
                setup.quitsOnClose = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 15) { setup.closeForCheck() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { setup.show() }
            }
            return
        }
        let firstLaunch = !args.contains("--preview") && setup.shouldShowAtLaunch()
        // A copy not set up yet asks for notifications from Set Up, not on its first launch.
        Notifier.shared.asksAtLaunch = !firstLaunch
        store.start()
        builds.start()
        prod.start()
        machine.start()
        vpn.start()
        LidAwake.shared.env.helper = { [weak vpn] in MainActor.assumeIsolated { vpn?.leaseHelper ?? .missing } }
        LidAwake.shared.env.buildsActive = { [weak builds] in MainActor.assumeIsolated { builds?.hasActive ?? false } }
        CommandsStore.shared.start()
        // Pull requests: notified through Notifier (locked screen only), a failed build Pipelines
        // already announced left out, and read less often while one of my pipelines runs.
        reviews.onEvents = { [weak reviews] events in reviews?.post(events) }
        reviews.pipelineNotified = { [weak builds] ref in builds?.hasNotified(ref) ?? false }
        reviews.pipelineUUID = { [weak builds] ref in builds?.runUUID(ref) }
        PullRequestRunReader.shared.snapshot = { [weak builds] ref in builds?.bitbucket.runs.first { $0.ref == ref } }
        PullRequestRunReader.shared.branchRun = { [weak builds] pr in
            builds?.bitbucket.runs.filter { $0.ref.workspace == pr.ref.workspace && $0.ref.repo == pr.ref.repo && $0.pullRequest == nil && $0.branch != nil && $0.branch == pr.destination && $0.state.isFinished }.max { $0.createdAt < $1.createdAt }
        }
        builds.onMyPipelineRunning = { [weak reviews] running in reviews?.setMyPipelineRunning(running) }
        reviews.start()
        // A session's folder is matched to one of my pull requests for the line under its row.
        store.$sessions.sink { [weak reviews] sessions in reviews?.sessionLinks.setSessions(sessions) }.store(in: &cancellables)
        // A push from a repo with a `services` entry starts that service's deploy check.
        store.$sessions.sink { [weak prod] sessions in prod?.setSessions(sessions) }.store(in: &cancellables)
        SetupWindowController.shared.builds = builds
        SetupWindowController.shared.prod = prod
        SetupWindowController.shared.machine = machine
        SetupWindowController.shared.vpn = vpn
        SetupWindowController.shared.reviews = reviews
        PRReviewWindowController.shared.reviews = reviews
        // A reminder tells the user only; all it asks Bitbucket is whether its pull request is still open.
        let reminders = Reminders.shared
        reminders.isClosed = { [weak reviews] id in await reviews?.isClosed(id) }
        reminders.describe = { [weak store, weak reviews] in ReminderLines.due($0, sessions: store, reviews: reviews, now: Date().timeIntervalSince1970).line }
        reminders.onOpen = { [weak store] r in
            switch r.kind {
            case .pullRequest: PRReviewWindowController.shared.openPullRequest(id: r.key)
            case .agent: if let s = store?.sessions.first(where: { $0.id == r.key }) { Jump.to(s) } else { DashboardController.shared.show(pane: .agents) }
            }
        }
        Notifier.shared.onReviewOpen = { id in PRReviewWindowController.shared.openPullRequest(id: id) }
        Notifier.shared.onChecks = { DashboardController.shared.show(pane: .health) }
        Notifier.shared.onLimit = { DashboardController.shared.show(pane: .usage) }
        releaseBoard.easBuilds = { [weak builds] in MainActor.assumeIsolated { builds?.eas.builds ?? [] } }
        releaseBoard.start()
        let boardModel = ReleaseBoardModel(board: releaseBoard, sessions: store, builds: builds, reviews: reviews, prod: prod)
        boardModel.machine = machine
        boardModel.launch.start()
        ReleaseBoardController.shared.configure(model: boardModel)
        controller = NotchController(store: store, builds: builds, prod: prod, machine: machine, vpn: vpn, reviews: reviews)
        if let controller { StudioBench.runIfAsked(controller) }
        if let controller, !args.contains("--preview") { Hotkeys.shared.start(controller: controller, store: store) }
        if !args.contains("--preview") { Dictation.shared.start() }
        if !args.contains("--preview") {
            Multitouch.shared.start { MainActor.assumeIsolated { ReleaseBoardController.shared.toggle() } }
        }
        // Another copy opened while this one runs asks this one to show the window (see below).
        DistributedNotificationCenter.default().addObserver(forName: showSetupNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SetupWindowController.shared.show() }
        }
        DistributedNotificationCenter.default().addObserver(forName: showDashboardNotification, object: nil, queue: .main) { note in
            let pane = (note.object as? String).flatMap { DashPane(rawValue: $0) }
            MainActor.assumeIsolated { ReleaseBoardController.shared.show(pane: pane) }
        }
        if firstLaunch { setup.show() } else if !args.contains("--preview") { setup.checkHookAtLaunch() }
    }

    /// Opening the app again (Finder, Spotlight, `open`) shows the setup window: the app has no
    /// other window or Dock icon. Clicking a notification also activates the app, and macOS may
    /// send the same "reopen" for it, so a click on a notification never counts: the check waits
    /// a moment for the click to arrive, then skips Setup if one came just before or just after.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let opened = Date()
        let from = Self.reopenSender()
        let early = Notifier.lastResponse.map { opened.timeIntervalSince($0) <= Self.clickWindow } ?? false
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.reopenDelay) {
            MainActor.assumeIsolated {
                let click = Notifier.lastResponse.map { abs($0.timeIntervalSince(opened)) <= Self.clickWindow } ?? false
                let verdict: String
                if click { verdict = "skipped, a notification click came \(early ? "just before" : "just after")" }
                else if isPreviewRun { verdict = "skipped, preview run (would show Setup)" }
                else { verdict = "showed Setup"; SetupWindowController.shared.show() }
                Notifier.shared.note("reopen from \(from): \(verdict)")
            }
        }
        return false
    }

    /// How long a reopen waits for a notification click, and how close a click must be to it.
    private static let reopenDelay = 0.4
    private static let clickWindow = 1.0

    /// Who sent the reopen, for the log: the process behind the current Apple Event.
    private static func reopenSender() -> String {
        guard let pid = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value,
              pid > 0 else { return "unknown" }
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)"
        return "\(name) (\(pid))"
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Hooks still waiting see the socket close and leave the prompt to the editor.
        store.approvals.stop()
        // A review pass never goes on after the app: stopped now, marked interrupted at the next launch.
        PRReviewRunner.stopAll()
        store.flushUsage()
        KeepAwake.shared.stop()
        LidAwake.shared.stop()
    }

    /// A widget row's link.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "ainotch" { store.open(url) }
    }
}

if let index = CommandLine.arguments.firstIndex(of: "--scan-usage"), index + 1 < CommandLine.arguments.count {
    UsageScanner.scanOnce(ledger: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
    exit(0)
}

// A dev check, never the app: Cursor's usage into a copy of a ledger.
if let index = CommandLine.arguments.firstIndex(of: "--cursor-usage-run"), index + 1 < CommandLine.arguments.count {
    exit(UsageScanner.readCursorOnce(ledger: URL(fileURLWithPath: CommandLine.arguments[index + 1]), Array(CommandLine.arguments[(index + 2)...])))
}

// A dev check, never the app: without a path it says so and stops.
if let index = CommandLine.arguments.firstIndex(of: "--chat-title") {
    guard index + 1 < CommandLine.arguments.count, !CommandLine.arguments[index + 1].isEmpty else {
        FileHandle.standardError.write(Data("usage: AINotch --chat-title <transcript.jsonl>\n".utf8))
        exit(2)
    }
    ChatTitles.printTitles(of: CommandLine.arguments[index + 1])
    exit(0)
}

// Pictures, previews and checks never show or keep the user's own reminders.
if CommandLine.arguments.contains(where: { $0.hasPrefix("--") && ["check", "render", "preview"].contains(where: $0.hasSuffix) }) { MainActor.assumeIsolated { Reminders.shared = Reminders(defaults: nil) } }

// Dev checks of the pull-request data layer, never the app: `--pr-selfcheck`, `--pr-watch <s>`.
PullRequestDev.runIfAsked(CommandLine.arguments)

// Read-only look at the real EAS update data, never the app: `--eas-updates-check` prints which channel
// points at which branch and how many update groups each branch has (names and counts only).
if CommandLine.arguments.contains("--eas-updates-check") {
    let read = ReleaseBoardStore.readEAS(ReleaseBoardStore.config())
    if let problem = read.problem { print("problem: \(problem)") }
    print("channels: \(read.channels.sorted { $0.key < $1.key }.map { "\($0.key)->\($0.value)" }.joined(separator: ", "))")
    var perBranch = [String: [Double]]()
    for g in read.groups ?? [] { perBranch[g.branch, default: []].append(g.createdAt) }
    print("groups: \(read.groups?.count.description ?? "none read")")
    for (branch, list) in perBranch.sorted(by: { $0.key < $1.key }) { print("branch \(branch): \(list.count) groups, newest \(Int((Date().timeIntervalSince1970 - (list.max() ?? 0)) / 3600)) h ago") }
    // Store submissions: counts per version, production builds only, and whether the read reached far enough.
    let auth: EASGraphQL.Auth? = EASConfig.readToken().map { .token($0) } ?? EASConfig.cliSession().map { .session($0.secret) }
    if let auth, case .success(let list) = EASGraphQL.list(auth: auth, limit: 20) {
        let built = ReleaseBoardStore.builtVersions(EASBuild.production(list))
        print("newest production builds: \(built.map { "\($0.platform) \($0.version)" }.joined(separator: ", "))")
        let subs = ReleaseBoardStore.readEAS(ReleaseBoardStore.config(), built: built).submissions
        print("production submissions: \(subs.map { "\($0.items.count), \($0.complete ? "complete" : "not complete")" } ?? "not read")")
        for (v, n) in Dictionary(grouping: subs?.items ?? [], by: { "\($0.platform) \($0.version ?? "?") \($0.status)" }).sorted(by: { $0.key < $1.key }) { print("  \(v): \(n.count)") }
    }
    if let eas = EASConfig.settings, let auth: EASGraphQL.Auth = EASConfig.readToken().map({ .token($0) }) ?? EASConfig.cliSession().map({ .session($0.secret) }) {
        let q = "query P($appId: String!) { app { byId(appId: $appId) { id updateBranchByName(name: \"production\") { id updates(offset: 0, limit: 5) { id group createdAt platform } } } } }"
        switch EASGraphQL.post(auth: auth, query: q, variables: ["appId": eas.projectId]) {
        case .success(let data):
            let b = (((data["app"] as? [String: Any])?["byId"] as? [String: Any])?["updateBranchByName"] as? [String: Any])
            print("production branch by name: \(b == nil ? "no such branch" : "found"), updates: \((b?["updates"] as? [Any])?.count ?? 0)")
        case .failure(let f): print("by-name query failed: \(f.reason)")
        }
    }
    exit(0)
}

// Dev check of the release board's keys, requests and dry runs, never the app: `--release-board-selfcheck`.
ReleaseBoardSelfCheck.runIfAsked(CommandLine.arguments)

// Dev check of the review window's comment, chat and post logic (a dry run, nothing sent), never the app: `--review-selfcheck`.
PRReviewDev.runIfAsked(CommandLine.arguments)

// Dev check of the accounts' limits, never the app: `--limits-check`, `--codex-hooks-check`.
AccountDev.runIfAsked(CommandLine.arguments)

// Dev check of the limit alerts, from a reading to the words, with nothing sent, never the app: `--limit-alerts-check`.
LimitAlertsCheck.runIfAsked(CommandLine.arguments)

// Dev check of Cursor's usage parsing and totals, never the app: `--cursor-usage-selfcheck`.
CursorUsageSelfCheck.runIfAsked(CommandLine.arguments)
CommandsTasksDump.runIfAsked(CommandLine.arguments)

// Dev check of the Board's sorting, never the app: `--board-selfcheck`.
BoardDev.runIfAsked(CommandLine.arguments)

// Dev checks of the Datadog sign-in, never the app: `--datadog-auth <command>` (stub or probe).
DatadogAuthDev.runIfAsked(CommandLine.arguments)
// Dev check of the Linear sign-in and read against a stub, never the app: `--linear-auth <command>`.
LinearAuthDev.runIfAsked(CommandLine.arguments)
// Dev check of a renewal that ends after a sign-out or a new sign-in, against a stub, never the app: `--renewal-race`.
RenewalRaceDev.runIfAsked(CommandLine.arguments)

// Dev check of Prod's alerts (snapshot diffing, grouping, flapping), never the app: `--prod-alerts-selfcheck`.
ProdAlertsCheck.runIfAsked(CommandLine.arguments)

// Dev check of the notch's rules (what needs you, hide, paging, words), never the app: `--notch-selfcheck`.
NotchNowSelfCheck.runIfAsked(CommandLine.arguments)

// Dev check of the alerts for agents that stand still, never the app: `--stop-watch-check`; `--stop-watch-bench` measures it.
StopWatcherCheck.runIfAsked(CommandLine.arguments)
RemindersCheck.runIfAsked(CommandLine.arguments)

// Dev check of the notch's room (closed states, items, words, room for them, menu), never the app: `--studio-selfcheck`.
StudioSelfCheck.runIfAsked(CommandLine.arguments)

// Dev check of the dashboard window's full-screen flags, never shown: `--dashboard-window-check`.
DashboardWindowCheck.runIfAsked(CommandLine.arguments)
AgentsPageCheck.runIfAsked(CommandLine.arguments)
OwnChatsCheck.runIfAsked(CommandLine.arguments)
BranchesPageCheck.runIfAsked(CommandLine.arguments)
BranchesLive.runIfAsked(CommandLine.arguments)
ReleasesPageCheck.runIfAsked(CommandLine.arguments)

// Dev check of the Prod page (timeline, series, history, plan, links), never the app: `--prodpage-selfcheck`.
ProdPageSelfCheck.runIfAsked(CommandLine.arguments)

// Dev check of the per-session row features (context, failure, git, CI), never the app: `--session-selfcheck`.
SessionFeaturesSelfCheck.runIfAsked(CommandLine.arguments)

// Dev check of each chat's day (log, transcript, steps, waits, titles), never the app: `--day-history-selfcheck`;
// `--day-history-bench` times this Mac's own day and prints counts only.
DayHistorySelfCheck.runIfAsked(CommandLine.arguments)

// Dev check of the link rule (schemes, hosts, encoded ids), never the app: `--link-selfcheck`.
SafeLink.runIfAsked(CommandLine.arguments)

// Dev check that the Commands list masks secrets and its plain line holds none, never the app: `--commands-selfcheck`.
CommandsSelfCheck.runIfAsked(CommandLine.arguments)

// Dev check of the approval socket (prompt in, click out, replaced file healed), never the app: `--approvals-selfcheck`.
ApprovalsSelfCheck.runIfAsked(CommandLine.arguments)

// Dev check that a preview never reaches the Keychain, never the app: `--keychain-selfcheck`.
KeychainGuard.runIfAsked(CommandLine.arguments)

// Dev check of the event sounds (files, collision rule, switches, first sight), never the app: `--sound-selfcheck`.
SoundSelfCheck.runIfAsked(CommandLine.arguments)

// Dev check of the speed work (shared process table, ledger write gap, log rotation), never the app: `--perf-selfcheck`.
PerfSelfCheck.runIfAsked(CommandLine.arguments)

// Dev check of Prod's deploy checks, new errors, deploys list, Watchdog and budget, never the app: `--deploy-check-selfcheck`.
DeployCheckSelfCheck.runIfAsked(CommandLine.arguments)

// Dev checks of the build sources, never the app: a failure report as Copy failure copies it
// (`--eas-failure <build id>`, `--bitbucket-failure <ws/repo#n>`), one poll of a repository as
// the app reads it (`--bitbucket-runs <ws/repo>`), EAS over GraphQL against the CLI, timed
// (`--eas-compare -`), and the masking alone (`--redact <file>`).
if let index = CommandLine.arguments.firstIndex(where: { ["--eas-failure", "--bitbucket-failure", "--bitbucket-runs", "--bitbucket-watch", "--eas-compare", "--redact"].contains($0) }) {
    let flag = CommandLine.arguments[index]
    guard index + 1 < CommandLine.arguments.count else {
        FileHandle.standardError.write(Data("usage: AINotch \(flag) <argument>\n".utf8))
        exit(2)
    }
    let argument = CommandLine.arguments[index + 1]
    if flag == "--redact" {
        let text = (try? String(contentsOfFile: argument, encoding: .utf8)) ?? ""
        print(Redact.mask(text))
        exit(0)
    }
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        var text = ""
        if flag == "--bitbucket-watch" {
            // The poller as the app runs it, headless, for <seconds>: each snapshot it publishes.
            let seconds = Double(argument) ?? 60
            let started = Date()
            let source = BitbucketSource { snapshot in
                let t = Int(Date().timeIntervalSince(started))
                let active = snapshot.runs.filter { $0.state.isRunning }.count
                let waiting = snapshot.runs.filter { $0.state == .paused }.count
                FileHandle.standardError.write(Data("[\(t)s] status=\(snapshot.status?.text ?? "ok") runs=\(snapshot.runs.count) running=\(active) waiting=\(waiting) owner=\(snapshot.owner?.how ?? "-") requests: \(snapshot.requests.summary), 304s \(snapshot.notModified)\n".utf8))
            }
            await source.start()
            // CLAUDE_NOTCH_TEST_OPENS="70,90,140": the notch opens at those seconds (as the panel
            // does it) and closes 3 s later, to time the sweep on opening.
            let opens = (ProcessInfo.processInfo.environment["CLAUDE_NOTCH_TEST_OPENS"] ?? "").split(separator: ",").compactMap { Double($0) }
            if !opens.isEmpty {
                Task.detached {
                    for at in opens.sorted() {
                        let wait = at - Date().timeIntervalSince(started)
                        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                        FileHandle.standardError.write(Data("[\(Int(Date().timeIntervalSince(started)))s] notch opened\n".utf8))
                        await source.setPanelOpen(true)
                        try? await Task.sleep(for: .seconds(3))
                        await source.setPanelOpen(false)
                    }
                }
            }
            try? await Task.sleep(for: .seconds(seconds))
            text = "after \(Int(seconds)) s: \(await source.debugCounts().summary)"
        } else if flag == "--eas-compare" {
            text = EASSource.debugCompare()
        } else if flag == "--bitbucket-runs", let slash = argument.firstIndex(of: "/") {
            let source = BitbucketSource { _ in }
            let repo = BitbucketRepo(workspace: String(argument[..<slash]), repo: String(argument[argument.index(after: slash)...]),
                                     path: BitbucketConfig.loadRepos().first { $0.key == argument }?.path)
            let runs = await source.debugFetch(repo)
            let owner = await source.debugOwner()
            let now = Date().timeIntervalSince1970
            var lines = ["owner: \(owner.map { "\($0.name ?? "?") \($0.uuid ?? "-") via \($0.how)" } ?? "none")"]
            for run in runs {
                let mine = owner?.owns(run) == true ? "mine" : "    "
                let wait = run.wait.map { " | \($0.detail)" } ?? ""
                let usual = run.usualDuration.map { " | usual \(shortDuration($0))" } ?? ""
                lines.append("#\(run.ref.number) \(mine) \(run.state.rawValue)\(run.stage.map { "/\($0)" } ?? "") stale=\(run.isStale(now: now)) fast=\(run.needsFastPoll(now: now)) | \(run.branch ?? "-")\(run.pullRequest.map { " PR #\($0)" } ?? "") | \(run.selectorKey) | \(run.trigger ?? "-") | \(run.creator ?? "-") | steps \(run.steps.count)\(wait)\(usual)")
            }
            lines.append("requests: \(await source.debugCounts().summary)")
            text = lines.joined(separator: "\n")
        } else if flag == "--eas-failure" {
            let id = argument
            let build = EASBuild(id: id, state: .failed, platform: "", createdAt: 0, url: EASBuild.pageURL(owner: EASConfig.settings?.account ?? "_", slug: EASConfig.settings?.slug ?? "_", id: id))
            text = await EASFailure.report(for: build, pipelineURL: nil)
        } else if let ref = PipelineRef.find(in: "bb:" + argument) {
            let source = BitbucketSource { _ in }
            let runs = await source.debugFetch(BitbucketRepo(workspace: ref.workspace, repo: ref.repo))
            FileHandle.standardError.write(Data("runs: \(runs.map { "#\($0.ref.number) \($0.state.rawValue) steps \($0.steps.count)" }.joined(separator: ", "))\n".utf8))
            text = await source.failureReport(for: ref.key, easURLs: [])
        }
        print(text)
        done.signal()
    }
    done.wait()
    exit(0)
}

// Dev checks of the machine guard, never the app: `--machine-selfcheck <fixtures.json>` runs the
// classifier and safety rules on saved process tables; `--machine-scan [seconds]` scans this Mac
// twice that far apart (CPU needs two) and prints each row: kind, pid, footprint, state, plan.
if let index = CommandLine.arguments.firstIndex(of: "--machine-selfcheck") {
    guard index + 1 < CommandLine.arguments.count else {
        FileHandle.standardError.write(Data("usage: AINotch --machine-selfcheck <fixtures.json>\n".utf8))
        exit(2)
    }
    exit(MachineSelfCheck.run(fixtures: CommandLine.arguments[index + 1]))
}
if let index = CommandLine.arguments.firstIndex(of: "--machine-scan") {
    let seconds = index + 1 < CommandLine.arguments.count ? Double(CommandLine.arguments[index + 1]) ?? 3 : 3
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        let source = MachineSource { _ in }
        _ = await source.debugLines()
        try? await Task.sleep(for: .seconds(seconds))
        print((await source.debugLines()).joined(separator: "\n"))
        if index + 2 < CommandLine.arguments.count, let count = Int(CommandLine.arguments[index + 2]) { print(await source.benchmark(count)) }
        done.signal()
    }
    done.wait()
    exit(0)
}

// `--awake-selfcheck`: when the Mac is kept awake, on made-up inputs, and a real assertion.
if CommandLine.arguments.contains("--awake-selfcheck") {
    exit(MainActor.assumeIsolated { KeepAwakeSelfCheck.run() })
}

// The setup logic without the window, for tests against a copy of a home folder
// (CLAUDE_NOTCH_SETUP_HOME): `--setup-cli status|apply|disconnect`.
if let index = CommandLine.arguments.firstIndex(of: "--setup-cli") {
    let command = index + 1 < CommandLine.arguments.count ? CommandLine.arguments[index + 1] : ""
    exit(MainActor.assumeIsolated { Setup.runCLI(command) })
}

// Dictation's dev entry points (see DictationDebug.swift).
DictationDebug.runIfAsked(CommandLine.arguments)

// `--show-dashboard [pane]`: the running copy opens the dashboard on that pane; this process leaves.
if let index = CommandLine.arguments.firstIndex(of: "--show-dashboard") {
    let pane = index + 1 < CommandLine.arguments.count ? CommandLine.arguments[index + 1] : "overview"
    DistributedNotificationCenter.default().postNotificationName(showDashboardNotification, object: pane, userInfo: nil, deliverImmediately: true)
    exit(0)
}

// One copy at a time: a second launch (from a disk image, another folder, or a login item beside
// a copy started by hand) asks the running one to show its setup window, then leaves. A clean
// exit, so the login item does not restart it.
if !isPreviewRun, let bundleId = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).contains(where: { $0.processIdentifier != getpid() }) {
    DistributedNotificationCenter.default().postNotificationName(showSetupNotification, object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}

// The bundle check above sees only copies registered as apps: a bare binary run from a build folder has no
// bundle id, passes it, and used to start a second app that took over the approvals socket (2026-12-12: every
// prompt was then refused). A lock the running copy holds for its whole life stops that too. A dev run with a
// socket of its own (CLAUDE_NOTCH_SOCKET) may run beside it.
var singleCopyLock: Int32 = -1
if !isPreviewRun, ProcessInfo.processInfo.environment["CLAUDE_NOTCH_SOCKET"] == nil {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/notch").path
    singleCopyLock = open(dir + "/ai-notch.lock", O_CREAT | O_RDWR, 0o600)
    if singleCopyLock >= 0, flock(singleCopyLock, LOCK_EX | LOCK_NB) != 0 {
        FileHandle.standardError.write(Data("AI Notch is already running; this copy leaves.\n".utf8))
        exit(0)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
