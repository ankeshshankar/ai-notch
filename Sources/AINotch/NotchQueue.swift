import AppKit
import BoardCore
import DashCore
import NotchCore
import SwiftUI

// The opened notch: one "Needs you" queue, most urgent first, then what is running and a reply
// field. The data is a plain value (`NotchQueue`) built from the stores, so the order and the
// words are checked without a screen (`--notch-selfcheck`) and the preview can draw fixtures.

struct NotchQueue: Equatable {
    struct Prod: Equatable { var title: String; var detail: String; var first: String? }
    struct Ask: Equatable, Identifiable {
        var pending: ApprovalCenter.Pending
        var chat: String
        var kind: String
        var since: Double
        var more: Int
        /// The folder the session works in, as its name.
        var project = ""
        var id: String { pending.id }
    }
    struct Failed: Equatable, Identifiable {
        var id: String
        var title: String
        var detail: String
        var url: URL?
    }
    struct Warning: Equatable, Identifiable {
        var id: String
        var symbol: String
        var title: String
        var detail: String
    }
    struct Run: Equatable, Identifiable {
        var id: String
        /// The chat's name.
        var name: String
        /// The tool: Claude Code, Cursor.
        var kind: String
        var model: String? = nil
        /// What it does now, in words ("Editing", "Thinking", "Finished").
        var step: String = ""
        /// When this turn began, or (a finished session) when it ended.
        var since: Double = 0
        /// Takes a note (a Claude Code session the hooks cover).
        var takesReply: Bool
        /// Its subagents: the running ones, then those that finished a moment ago.
        var subs: [SubagentDetail] = []
        /// The repository it acts in (nil until it has acted or when it has one folder), and where it started when that differs.
        var repo: String?
        var from: String?

        /// "Claude Code · Opus 5.5 · Editing"
        var line: String { [kind, model, step.isEmpty ? nil : step].compactMap { $0 }.joined(separator: " \u{00B7} ") }
    }
    struct Idle: Equatable, Identifiable {
        var id: String
        var name: String
        var kind: String
        var since: Double
    }

    var prod: Prod?
    var asks: [Ask] = []
    var prs: [Failed] = []
    var builds: [Failed] = []
    /// Agents that wait for you without a prompt here.
    var waits: [NotchNeed.WaitingChat] = []
    /// Agents stopped by an error.
    var stopped: [StoppedAgent] = []
    /// Agents that look stuck.
    var stuck: [AgentStop] = []
    /// Reminders whose time is up.
    var reminders: [DueReminder] = []
    var warnings: [Warning] = []
    var running: [Run] = []
    /// Open sessions with no turn running (their process is alive), just-finished ones first.
    var idle: [Idle] = []
    /// The launcher tree, when some session started others: it replaces the Working and Idle lists.
    var tree: AgentTree?
    /// Reviews at work: their own section, not a needs-you item.
    var reviewing = 0
    /// Prod's level in words for the quiet line; nil when Prod is off.
    var prodWord: String?

    /// The items that need you, the same count as the board and the closed notch: production, prompts, waiting, stuck and stopped agents, reminders, my failed work.
    var itemCount: Int { (prod == nil ? 0 : 1) + asks.count + waits.count + stuck.count + reminders.count + stopped.count + prs.count + builds.count }
    var title: String { "Agents" }
    /// Subagents running now, over every listed session.
    var agentCount: Int { running.reduce(0) { $0 + $1.subs.filter { !$0.done }.count } }
    /// "3 running · 5 agents"; "nothing running" when neither.
    var counts: String { tree?.strip ?? AgentStrip.counts(running: running.count, agents: agentCount) ?? "nothing running" }
    var needsText: String? { AgentStrip.needsYou(itemCount) }
    var quietLine: String {
        var parts: [String] = []
        if let prodWord { parts.append(prodWord) }
        parts.append("no failed builds")
        parts.append("no approvals")
        return parts.joined(separator: " \u{00B7} ")
    }

}

@MainActor
extension NotchQueue {
    static func make(store: SessionStore, builds: BuildStore, prod: ProdStore, machine: MachineStore, vpn: VPNStore, needs: [NotchNeed]) -> NotchQueue {
        var q = NotchQueue()
        q.reviewing = NotchReviewRuns.shared.runs.count
        let now = store.now
        let failed = needs.compactMap { need in if case .failure(let work) = need { work } else { nil } }
        for need in needs {
            switch need {
            case .ask(let ask): q.asks.append(ask)
            case .chat(let chat): q.waits.append(chat)
            case .stopped(let agent): q.stopped.append(agent)
            case .stuck(let stops): q.stuck = stops
            case .reminder(let due): q.reminders.append(due)
            case .production(let alert): q.prod = .init(title: alert.title, detail: alert.line, first: alert.first)
            case .failure: break
            }
        }
        // The same failures as on the page; a run the build rows know gives more detail.
        for work in failed {
            guard let row = builds.rowsAnyScope.first(where: { $0.url == work.url }) else {
                q.prs.append(Failed(id: work.id, title: work.name, detail: [work.title, ago(max(0, now - work.at))].joined(separator: " \u{00B7} "), url: work.url))
                continue
            }
            let age = row.finishedAt.map { ago(max(0, now - $0)) } ?? ""
            let detail = [row.muteName.isEmpty ? nil : row.muteName, row.failure, age.isEmpty ? nil : age].compactMap { $0 }.joined(separator: " \u{00B7} ")
            let item = Failed(id: row.id, title: row.title, detail: detail, url: row.url)
            if row.source == .bitbucket { q.prs.append(item) } else { q.builds.append(item) }
        }
        if vpn.showsSlot { q.warnings.append(.init(id: "vpn", symbol: "lock.shield.fill", title: "VPN is off", detail: "Bitbucket and the dev cluster are unreachable")) }
        if machine.showsSlot { q.warnings.append(.init(id: "memory", symbol: "memorychip.fill", title: "Memory nearly full", detail: "Close something heavy before it slows everything down")) }
        let asking = Set(q.asks.map { $0.pending.request.session } + q.waits.map(\.session))
        let groups = AgentGroups.make(store.shown, now: now)
        let tree = store.tree()
        q.tree = tree
        func run(_ s: SessionState, since: Double?) -> Run {
            .init(id: s.id, name: store.title(of: s), kind: s.kind.name, model: s.model.map(modelName), step: StepText.current(of: s),
                  since: since ?? s.turnStartedAt ?? s.startedAt, takesReply: AgentControls.kind(of: s) == .hooked,
                  subs: SubagentDetail.make(of: s, now: now, models: store.agentModels),
                  repo: s.actingRoot != nil || s.project == "multi-repo" ? s.project : nil, from: s.secondaryProject)
        }
        // A waiting session with its prompt in the queue is not listed twice; one without (a question) is working.
        for s in groups.working + groups.needs where s.phase != .idle && !(s.phase == .waiting && asking.contains(s.id)) {
            q.running.append(run(s, since: nil))
        }
        // Just-finished sessions go first in Idle: the notch lists only Needs you and Working.
        let finished = groups.needs.filter { $0.phase == .idle } + groups.ready
        for s in finished + groups.idle.filter({ store.isOpen($0) }) {
            q.idle.append(.init(id: s.id, name: store.title(of: s), kind: s.kind.name, since: s.finishedAt ?? s.updatedAt))
        }
        if prod.isOn {
            switch prod.level {
            case .ok: q.prodWord = "Production healthy"
            case .alert: break
            default: q.prodWord = "Production checked"
            }
        }
        return q
    }
}

// MARK: Fixtures for the preview

/// `--preview --notch-state <closed-idle|closed-waiting|closed-alert|closed-done|open-needs-you|open-quiet|open-quiet-idle|open-machine>`
/// draws one made-up state in the real window, without touching the stores.
enum NotchFixture {
    static let name: String? = {
        let args = CommandLine.arguments
        guard args.contains("--preview"), let at = args.firstIndex(of: "--notch-state"), at + 1 < args.count else { return nil }
        return args[at + 1]
    }()
    static var isOn: Bool { name != nil }
    /// The `*-reviewing` states: a made-up running review (see NotchReviewRuns).
    static var hasReview: Bool { name?.contains("reviewing") == true }

    /// The approved mockup N2: made-up sessions, generic names.
    static var n2: NotchQueue {
        let now = Date().timeIntervalSince1970
        var q = NotchQueue()
        q.prod = .init(title: "API p95 latency above 800 ms", detail: "Production \u{00B7} firing 14 min \u{00B7} now 1,120 ms")
        let json = #"{"id":"fx-1","session":"fx","tool":"Bash","detail":"npm run migrate","sessionRules":["Bash(npm run migrate)"],"since":0}"#
        if let request = try? JSONDecoder().decode(ApprovalRequest.self, from: Data(json.utf8)) {
            q.asks = [.init(pending: .init(request: request, shownAt: 0), chat: "Orders: edit and remove", kind: "Claude Code", since: now - 240, more: 0, project: "web-app")]
        }
        q.builds = [.init(id: "b1", title: "iOS production build failed", detail: "mobile-app \u{00B7} 1.1.0 (13) \u{00B7} 6 min ago", url: nil)]
        func sub(_ id: String, _ type: String, _ task: String, _ tool: String, _ tools: Int, _ model: String, _ secs: Double, done: Bool = false) -> SubagentDetail {
            SubagentDetail(id: id, type: type, task: task, lastTool: tool, toolCount: tools, model: model, elapsed: secs, background: true, done: done, failed: false)
        }
        q.running = [
            .init(id: "n1", name: "Messages v2: thread list", kind: "Claude Code", model: "Opus 5.5", step: "Editing", since: now - 18 * 60, takesReply: true, subs: [
                sub("s1", "code-finder", "Find thread schema usages", "Grep", 14, "Haiku 5.5", 72),
                sub("s2", "quick-fixer", "Rename thread fields", "Edit", 6, "Sonnet 5.5", 41),
                sub("s3", "test-runner", "Run unit tests", "Bash", 9, "Sonnet 5.5", 124, done: true)]),
            .init(id: "n2", name: "Design tokens sync", kind: "Cursor", model: "Sonnet 5.5", step: "Reading the spec", since: now - 7 * 60, takesReply: false, subs: [
                sub("s4", "web-researcher", "Check token format docs", "WebFetch", 23, "Haiku 5.5", 190)]),
        ]
        q.idle = [.init(id: "n3", name: "Docs: sidebar rewrite", kind: "Cursor", since: now - 12 * 60),
                  .init(id: "n4", name: "Release notes script", kind: "Claude Code", since: now - 7200)]
        return q
    }

    /// Row-title check: a long title with a long repo, a short row, a row with subagents. Neutral names.
    static var rowTitle: NotchQueue {
        let now = Date().timeIntervalSince1970
        var q = NotchQueue()
        func sub(_ id: String, _ type: String, _ task: String, _ tool: String, _ tools: Int, _ model: String, _ secs: Double) -> SubagentDetail {
            SubagentDetail(id: id, type: type, task: task, lastTool: tool, toolCount: tools, model: model, elapsed: secs, background: true, done: false, failed: false)
        }
        q.running = [
            .init(id: "t1", name: "Notification row links for the app", kind: "Claude Code", model: "Opus 5.5", step: "Thinking", since: now - 60, takesReply: true,
                  repo: "shop-ecosystem-row-links-app", from: "design-system"),
            .init(id: "t2", name: "Docs sidebar", kind: "Claude Code", model: "Sonnet 5.5", step: "Editing", since: now - 7 * 60, takesReply: true, repo: "web-app"),
            .init(id: "t3", name: "Messages v2: thread list", kind: "Claude Code", model: "Opus 5.5", step: "Editing", since: now - 18 * 60, takesReply: true, subs: [
                sub("s1", "code-finder", "Find thread schema usages", "Grep", 14, "Haiku 5.5", 72),
                sub("s2", "quick-fixer", "Rename thread fields", "Edit", 6, "Sonnet 5.5", 41)], repo: "api-service"),
        ]
        return q
    }

    static var queue: NotchQueue? {
        guard let name, name.hasPrefix("open-") || name.hasPrefix("closed-") else { return nil }
        var q = NotchQueue()
        q.running = [
            .init(id: "f1", name: "ai-notch", kind: "Claude Code", model: "Opus 5.5", step: "Editing", since: Date().timeIntervalSince1970 - 130, takesReply: true),
            .init(id: "f2", name: "api-service", kind: "Cursor", model: "Sonnet 5.5", step: "Running a command", since: Date().timeIntervalSince1970 - 41, takesReply: true),
        ]
        if TreeFixture.isTree(name) { return TreeFixture.queue(name) }
        if name.contains("agents") { return AgentsFixture.queue(name) }
        if name == "open-rowtitle" { return rowTitle }
        if name == "open-n2" { return n2 }
        if name == "open-n3" { var q = n2; q.asks = []; q.builds = []; q.prod = nil; return q }
        if hasReview {
            q.reviewing = 1
            q.running = [
                .init(id: "f1", name: "Notch dashboard for production and dev", kind: "Claude Code", model: "Opus 5.5", step: "Thinking", since: Date().timeIntervalSince1970 - 422, takesReply: true),
                .init(id: "f2", name: "Catalogue v2 APIs", kind: "Claude Code", model: "Opus 5.5", step: "Running a command", since: Date().timeIntervalSince1970 - 56, takesReply: true),
            ]
            if name.hasPrefix("open-") {
                let json = #"{"id":"fx-1","session":"fx","tool":"Bash","detail":"pnpm test","sessionRules":["Bash(pnpm test)"],"since":0}"#
                if let request = try? JSONDecoder().decode(ApprovalRequest.self, from: Data(json.utf8)) {
                    q.asks = [.init(pending: .init(request: request, shownAt: 0), chat: "web-app", kind: "Claude Code", since: Date().timeIntervalSince1970 - 120, more: 0)]
                }
            }
            return q
        }
        switch name {
        case "open-needs-you":
            q.prod = .init(title: "Production alert: 5xx rate 4.8 %", detail: "limit 2 % \u{00B7} firing 18 min \u{00B7} 3 monitors")
            let json = #"{"id":"fx-1","session":"fx","tool":"Bash","detail":"npm run verify","sessionRules":["Bash(npm run verify)"],"since":0}"#
            if let request = try? JSONDecoder().decode(ApprovalRequest.self, from: Data(json.utf8)) {
                q.asks = [.init(pending: .init(request: request, shownAt: 0), chat: "web-app", kind: "Claude Code", since: Date().timeIntervalSince1970 - 120, more: 0)]
            }
            q.prs = [.init(id: "p1", title: "My PR failed: Calendar: sync", detail: "api-service #3,521 \u{00B7} Tests failed \u{00B7} 6 min ago", url: nil)]
            q.builds = [.init(id: "b1", title: "My build failed: Android production", detail: "EAS 1.4.0 (42) \u{00B7} Run gradlew \u{00B7} 12 min ago", url: nil)]
        case "open-quiet": q.prodWord = "Production healthy"
        case "open-quiet-idle":
            q.running = []
            q.prodWord = "Production healthy"
            q.idle = [.init(id: "i1", name: "Docs: sidebar rewrite", kind: "Cursor", since: Date().timeIntervalSince1970 - 12 * 60),
                      .init(id: "i2", name: "Release notes script", kind: "Claude Code", since: Date().timeIntervalSince1970 - 7200)]
        case "open-machine": q.warnings = [.init(id: "vpn", symbol: "lock.shield.fill", title: "VPN is off", detail: "Bitbucket and the dev cluster are unreachable")]
        default: break
        }
        return q
    }
}

// MARK: The opened notch

struct NotchBody: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var approvals: ApprovalCenter
    @ObservedObject private var controls = AgentControls.shared
    @ObservedObject var builds: BuildStore
    @ObservedObject var prod: ProdStore
    @ObservedObject var machine: MachineStore
    @ObservedObject var vpn: VPNStore
    @ObservedObject var reviews: ReviewStore
    @ObservedObject var prLinks: SessionPRStore
    @ObservedObject private var hidden = HiddenFailures.shared
    @ObservedObject private var stops = StopWatcher.shared
    @ObservedObject private var reminders = Reminders.shared
    var controller: NotchController
    var openPanel: String
    /// Laid out at this width from the first frame.
    var panelWidth: CGFloat
    var maxHeight: CGFloat
    /// The size of what is on show, for the shape around it.
    var onSize: (CGSize) -> Void = { _ in }

    @State private var detailId: String?
    @State private var moreAgents: Set<String> = []
    @State private var idleOpen = false
    private static let inlineAgents = 4
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var headerHeight: CGFloat = 40
    @State private var replyText = ""
    @State private var replySent = false
    @FocusState private var replyFocused: Bool
    private static let padTop: CGFloat = 8, padBottom: CGFloat = 10, spacing: CGFloat = 10

    private var queue: NotchQueue {
        NotchFixture.queue ?? NotchQueue.make(store: store, builds: builds, prod: prod, machine: machine, vpn: vpn,
                                              needs: NeedsYou.make(store: store, builds: builds, prod: prod, reviews: reviews))
    }

    var body: some View {
        ZStack(alignment: .top) { measured(panelBody(openPanel).frame(width: panelWidth)).id(openPanel).transition(Motion.content) }
    }

    private func measured(_ view: some View) -> some View {
        view.fixedSize(horizontal: false, vertical: true).onGeometryChange(for: CGSize.self, of: { $0.size }, action: onSize)
    }

    private func jump(_ id: String) {
        guard let session = store.sessions.first(where: { $0.id == id }) else { return }
        controller.collapse()
        Jump.to(session)
    }

    private func go(_ to: NotchGo) {
        switch to {
        case .panel(let name): controller.openPanel = name
        case .page: controller.openPanel = nil
        case .chat(let id): jump(id)
        case .alert(let id): controller.collapse(); ProductionAim.open(id)
        case .dashboard: controller.collapse(); DashboardController.shared.show()
        }
    }

    // MARK: A page over the room

    private func panelBody(_ openPanel: String) -> some View {
        let q = queue
        return VStack(alignment: .leading, spacing: Self.spacing) {
            header(q, openPanel)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { if headerHeight != $0 { headerHeight = $0 } }
            PanelLine()
            let cap = max(140, maxHeight - Self.padTop - Self.padBottom - 3 * Self.spacing - headerHeight - 44)
            CappedHeight(cap: cap) {
                PanelScroll {
                    if openPanel == NotchController.agentsPanel { queueRows(q) } else { panel(openPanel, q) }
                }
            }
            footer(openPanel)
        }
        .padding(.horizontal, NotchSize.side)
        .padding(.top, Self.padTop)
        .padding(.bottom, Self.padBottom)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Header

    private func header(_ q: NotchQueue, _ openPanel: String) -> some View {
        let agents = openPanel == NotchController.agentsPanel
        return HStack(spacing: 8) {
            NotchHover(key: "panel:back") { over in
                Button { controller.openPanel = nil } label: {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).foregroundStyle(over ? Palette.ink : Palette.ink2)
                        .modifier(NotchPill(over: over, icon: true, ink: NotchInk()))
                }
                .buttonStyle(.plain).help("Back").accessibilityLabel("Back")
            }
            .padding(.leading, -8)
            Text(agents ? q.title : openPanel).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink).fixedSize()
            if let note = agents ? q.counts : panelNote(openPanel) { Text(note).font(Typo.subtitle(digits: true)).foregroundStyle(Palette.ink3).lineLimit(1) }
            // The Agents panel's first section says it already.
            if !agents, let needs = q.needsText {
                Button { controller.openPanel = nil } label: { Text(needs).font(Typo.subtitle(.medium)).foregroundStyle(Palette.waiting).lineLimit(1).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Back to what needs you")
            }
            Spacer(minLength: 8)
        }
    }

    /// The plan, beside the Usage panel's name.
    private func panelNote(_ name: String) -> String? {
        name == "Usage" ? store.claudeLimits?.plan.map { "Claude \($0.capitalized)" } : nil
    }

    // MARK: The queue

    @ViewBuilder private func queueRows(_ q: NotchQueue) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if q.itemCount > 0 { groupTitle("Needs you", q.itemCount, color: Palette.waiting, first: true) }
            if let p = q.prod {
                item(symbol: .bad, title: p.title, detail: p.detail) {
                    Button("Open the alert") { go(.alert(p.first)) }
                        .buttonStyle(NotchGlass()).controlSize(.small)
                }
            }
            ForEach(q.asks) { ask in askRow(ask) }
            ForEach(q.waits, id: \.session) { chat in
                item(symbol: .warn, title: chat.name, detail: chat.reason ?? "Waits for you in the chat") {
                    Button("Open chat") { jump(chat.session) }.buttonStyle(NotchGlass()).controlSize(.small)
                }
            }
            ForEach(q.stuck) { stop in
                item(symbol: .bad, title: stop.name, detail: "Looks stuck, no step for \(PlainTime.length(store.now - stop.since))") {
                    HStack(spacing: 8) {
                        Button("See why") { controller.dismiss(); AgentsAim.open([stop]) }.buttonStyle(NotchGlass()).controlSize(.small)
                        Button("Not now") { StopWatcher.shared.notNow([stop]) }.buttonStyle(NotchGlass()).controlSize(.small)
                    }
                }
            }
            ForEach(q.reminders) { due in
                item(symbol: .warn, title: due.reminder.name, detail: "Your reminder \u{00B7} \(due.line)") {
                    HStack(spacing: 8) {
                        Button("Open") { controller.collapse(); reminders.act(.open, due.reminder) }.buttonStyle(NotchGlass()).controlSize(.small)
                        Button("Done") { reminders.act(.done, due.reminder) }.buttonStyle(NotchGlass()).controlSize(.small)
                    }
                }
            }
            ForEach(q.stopped, id: \.session) { agent in
                item(symbol: .bad, title: agent.name, detail: "Stopped by an error" + (agent.reason.map { " \u{00B7} \($0)" } ?? "")) {
                    HStack(spacing: 8) {
                        Button("Open chat") { jump(agent.session) }.buttonStyle(NotchGlass()).controlSize(.small)
                        Button("Hide") { hidden.hide(.stopped(agent)) }.buttonStyle(NotchGlass()).controlSize(.small)
                    }
                }
            }
            ForEach(q.prs) { f in
                item(symbol: .bad, title: f.title, detail: f.detail) { openButton(f) }
            }
            ForEach(q.builds) { f in
                item(symbol: .bad, title: f.title, detail: f.detail) { openButton(f) }
            }
            // Worth a look, not in the count.
            if !q.warnings.isEmpty { groupTitle("Also", q.warnings.count, first: q.itemCount == 0) }
            ForEach(q.warnings) { w in
                line(w.symbol, Palette.waiting, title: w.title, detail: w.detail) {}
            }
            NotchReviewingSection { run in
                guard let id = run.prID else { return }
                controller.collapse()
                PRReviewWindowController.shared.openPullRequest(id: id)
            }
            if let tree = q.tree {
                sessionTree(tree, first: q.itemCount == 0 && q.warnings.isEmpty)
            } else {
                if !q.running.isEmpty {
                    groupTitle("Working", q.running.count, first: q.itemCount == 0 && q.warnings.isEmpty)
                    runningList(q)
                }
                if !q.idle.isEmpty { idleList(q) }
            }
            if q.itemCount == 0 && q.warnings.isEmpty && q.running.isEmpty && q.idle.isEmpty && q.tree == nil {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").font(Typo.title()).foregroundStyle(Palette.done).frame(width: NotchSize.mark)
                    Text(q.quietLine).font(Typo.title()).foregroundStyle(Palette.ink2)
                }
                .padding(.vertical, 8)
            }
        }
    }

    private func groupTitle(_ title: String, _ count: Int, color: Color = Palette.ink2, first: Bool) -> some View {
        PanelTitle(text: title, count: count, color: color).padding(.top, first ? 0 : NotchSize.section).padding(.bottom, 4)
    }

    /// A link: the run's own page has its log, and is where it is run again.
    private func openButton(_ f: NotchQueue.Failed) -> some View {
        Button("Open the log") { if let url = f.url { NSWorkspace.shared.open(url) } }
            .buttonStyle(NotchGlass()).controlSize(.small).disabled(f.url == nil)
            .help("Opens the run in the browser. To run it again, use its page.")
    }

    private func item<Trailing: View>(symbol: DashStatus, title: String, detail: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        line(symbol.symbol, symbol == .bad ? Palette.failed : Palette.waiting, title: title, detail: detail, trailing: trailing)
    }

    /// A mark, a name with its line, and what you can do about it.
    private func line<Trailing: View>(_ symbol: String, _ color: Color, title: String, detail: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(Typo.title()).foregroundStyle(color).frame(width: NotchSize.mark)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Typo.title(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                Text(detail).font(Typo.subtitle()).foregroundStyle(Palette.ink2).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 6)
    }

    private func askRow(_ ask: NotchQueue.Ask) -> some View {
        let plain = ask.pending.request.allQuestions.isEmpty && ask.pending.request.tool != "ExitPlanMode"
        return Group {
            if plain {
                NotchApprovalCard(center: approvals, item: ask.pending, chat: ask.chat, more: ask.more,
                                  compact: (ask.project.isEmpty ? ask.kind : ask.project, "waiting " + elapsedWords(max(0, store.now - ask.since))))
                    .id(ask.pending.id)
                    .padding(.vertical, 6)
            } else {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "hand.raised.fill").font(Typo.title()).foregroundStyle(Palette.waiting).frame(width: NotchSize.mark).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(ask.chat).font(Typo.title(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                            Text(ask.kind).font(Typo.subtitle()).foregroundStyle(Palette.ink3).fixedSize()
                            if ask.more > 0 { Text("+\(ask.more) more").font(Typo.subtitle()).foregroundStyle(Palette.ink3).fixedSize() }
                            Spacer(minLength: 8)
                            Text("waiting " + elapsedWords(max(0, store.now - ask.since))).font(Typo.subtitle(digits: true)).foregroundStyle(Palette.ink3).fixedSize()
                        }
                        NotchApprovalCard(center: approvals, item: ask.pending, chat: ask.chat, more: ask.more).id(ask.pending.id)
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: Sessions

    /// The launcher tree (replaces Working and Idle when a session started others): rows jump, a hover chevron opens the details.
    private func sessionTree(_ tree: AgentTree, first: Bool) -> some View {
        SessionTreeView(tree: tree, now: store.now, jump: { id in
            if let session = store.sessions.first(where: { $0.id == id }) { controller.collapse(); Jump.to(session) }
        }, details: { node in
            guard let session = store.sessions.first(where: { $0.id == node.id }) else { return nil }
            let run = NotchQueue.Run(id: session.id, name: node.title, kind: session.kind.name, takesReply: AgentControls.kind(of: session) == .hooked)
            return AnyView(VStack(alignment: .leading, spacing: 6) {
                details(session, title: node.title)
                if run.takesReply { replyField(run) }
            })
        }, taskChip: { id in
            guard let session = store.sessions.first(where: { $0.id == id }) else { return nil }
            return AnyView(TaskCountChip(session: session, open: openCommands))
        }, subDetails: { sub in
            AnyView(VStack(alignment: .leading, spacing: 4) {
                Text(sub.line).font(Typo.subtitle()).foregroundStyle(Palette.ink2).lineLimit(2)
                if let task = sub.task { Text(task).font(Typo.subtitle()).foregroundStyle(Palette.ink3).lineLimit(3) }
                if let repo = sub.repo { Text("in \(repo)").font(Typo.subtitle()).foregroundStyle(Palette.ink3) }
            }
            .frame(maxWidth: .infinity, alignment: .leading))
        }, openId: $detailId)
        .padding(.top, first ? 0 : NotchSize.section)
    }

    private func runningList(_ q: NotchQueue) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(q.running) { run in sessionRow(run) }
        }
        .onAppear { if NotchFixture.name?.hasSuffix("expanded") == true, let first = q.running.first { moreAgents.insert(first.id) } }
    }

    /// One session: its mark, its chat's name, tool, model and step, the time; its subagents under it.
    @ViewBuilder private func sessionRow(_ run: NotchQueue.Run) -> some View {
        let session = store.sessions.first { $0.id == run.id }
        VStack(alignment: .leading, spacing: 4) {
            PanelRow(key: run.id, active: session != nil) {
                HStack(spacing: 8) {
                    LoopLayer(kind: .spinner(lineWidth: 1.8), color: Palette.runningNS, animated: !Motion.reduce).frame(width: 14, height: 14).frame(width: NotchSize.mark).accessibilityLabel("Working")
                    VStack(alignment: .leading, spacing: 1) {
                        // Line 1: the chat's name takes all the room the time and chevron leave.
                        Text(run.name).font(Typo.title(.medium)).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                        // Line 2, under the name: tool, model, step, then the repository. It gives way on its own line:
                        // "from X" drops first, then the repository name is cut in the middle.
                        sessionMeta(run)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 8)
                    if let session { TaskCountChip(session: session, open: openCommands) }
                    Text(elapsedWords(max(0, store.now - run.since)))
                        .font(Typo.subtitle(digits: true)).foregroundStyle(Palette.ink3).lineLimit(1).fixedSize()
                    if session != nil || NotchFixture.isOn {
                        NotchChevron(key: run.id, open: detailId == run.id, help: "Details, note, pause, stop", spoken: detailId == run.id ? "Hide details" : "Show details") {
                            withAnimation(Motion.reshape) { detailId = detailId == run.id ? nil : run.id }
                        }
                        .padding(.trailing, -6)
                    }
                }
                .padding(.vertical, 4)
            }
            .onTapGesture { if let session { controller.collapse(); Jump.to(session) } }
            .help("Open the chat")
            agentLines(run)
            if detailId == run.id, let session {
                VStack(alignment: .leading, spacing: 8) {
                    details(session, title: run.name)
                    if run.takesReply { replyField(run) }
                }
                .padding(.leading, NotchSize.words).padding(.bottom, 6)
            }
        }
    }

    private func openCommands() { controller.openPanel = NotchController.commandsPanel }

    /// "2 shells · 1 monitor · 1 agent": what the chat runs in the background (the transcript's, else the Stop event's count).
    private func backgroundLine(_ id: String) -> String? {
        if let line = CommandsStore.shared.counts(for: id)?.line { return line }
        if let n = store.sessions.first(where: { $0.id == id })?.backgroundTasks, n > 0 { return BackgroundWords.full(n) }
        return nil
    }

    private func repoChip(_ repo: String, from: String?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: repo == "multi-repo" ? "square.stack.3d.up" : "folder").font(Typo.label()).foregroundStyle(Palette.ink3)
            Text(repo).font(Typo.subtitle()).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
            if let from { Text("from \(from)").font(Typo.subtitle()).foregroundStyle(Palette.ink3).lineLimit(1) }
        }
    }

    @ViewBuilder private func sessionMeta(_ run: NotchQueue.Run) -> some View {
        let line = Text(run.line + (backgroundLine(run.id).map { (run.line.isEmpty ? "" : " \u{00B7} ") + $0 } ?? "")).font(Typo.subtitle()).foregroundStyle(Palette.ink2).lineLimit(1)
        if let repo = run.repo {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { line.fixedSize(); repoChip(repo, from: run.from).fixedSize(); Spacer(minLength: 0) }
                if run.from != nil { HStack(spacing: 8) { line.fixedSize(); repoChip(repo, from: nil).fixedSize(); Spacer(minLength: 0) } }
                HStack(spacing: 8) { line.fixedSize(); repoChip(repo, from: nil).layoutPriority(0); Spacer(minLength: 0) }
            }
        } else {
            line
        }
    }

    private func elapsedWords(_ s: Double) -> String {
        let m = Int(s) / 60
        if m < 1 { return "\(Int(s)) s" }
        if m < 60 { return "\(m) min" }
        return "\(m / 60) h \(m % 60) min"
    }
    private func subTime(_ s: Double) -> String { let n = Int(s); return n < 3600 ? "\(n / 60)m \(String(format: "%02d", n % 60))s" : "\(n / 3600)h \(n % 3600 / 60)m" }

    /// One card per subagent under its session: what it was asked, its last tool, tool count, model, time.
    /// The first few; the rest behind "+N more helpers".
    @ViewBuilder private func agentLines(_ run: NotchQueue.Run) -> some View {
        if !run.subs.isEmpty {
            let all = moreAgents.contains(run.id)
            let shown = all ? run.subs : Array(run.subs.prefix(Self.inlineAgents))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { sub in
                    HStack(alignment: .top, spacing: 8) {
                        Group {
                            if sub.done { Image(systemName: sub.failed ? "xmark.circle.fill" : "checkmark.circle.fill").font(Typo.subtitle()).foregroundStyle(sub.failed ? Palette.failed : Palette.done) }
                            else { LoopLayer(kind: .spinner(lineWidth: 1.6), color: Palette.runningNS, animated: !Motion.reduce).frame(width: 12, height: 12) }
                        }
                        .frame(width: NotchSize.mark).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 8) {
                                Text(sub.type).font(Typo.subtitle(.medium)).foregroundStyle(Palette.ink).lineLimit(1).fixedSize()
                                if let task = sub.task { Text(task).font(Typo.subtitle()).foregroundStyle(Palette.ink2).lineLimit(1) }
                                if let repo = sub.repo {
                                    HStack(spacing: 4) {
                                        Image(systemName: "folder").font(Typo.label()).foregroundStyle(Palette.ink3)
                                        Text(repo).font(Typo.body()).foregroundStyle(Palette.ink2).lineLimit(1)
                                    }.fixedSize().layoutPriority(3)
                                }
                                Spacer(minLength: 6)
                                Text(subTime(sub.elapsed)).font(Typo.body(digits: true)).foregroundStyle(Palette.ink3).fixedSize()
                            }
                            Text(sub.line).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1)
                        }
                    }
                    .padding(.vertical, 4)
                }
                if run.subs.count > Self.inlineAgents {
                    Button {
                        withAnimation(Motion.reshape) { if all { moreAgents.remove(run.id) } else { moreAgents.insert(run.id) } }
                    } label: {
                        MoreWords(text: all ? "Show fewer" : "+\(run.subs.count - Self.inlineAgents) more helpers", open: all)
                    }
                    .buttonStyle(.plain).padding(.leading, NotchSize.words)
                    .accessibilityLabel(all ? "Show fewer helpers" : "Show all \(run.subs.count) helpers")
                }
            }
            .padding(.leading, NotchSize.words).padding(.bottom, 4)
        }
    }

    /// Open sessions with no turn running: one collapsed line, the list behind it.
    private func idleList(_ q: NotchQueue) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Motion.reshape) { idleOpen.toggle() } } label: {
                HStack(spacing: 8) {
                    PanelTitle(text: "Idle", count: q.idle.count).fixedSize()
                    if !idleOpen {
                        Text(q.idle.map(\.name).joined(separator: " \u{00B7} ")).font(Typo.subtitle()).foregroundStyle(Palette.ink3).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: idleOpen ? "chevron.up" : "chevron.down").font(Typo.body(.medium)).foregroundStyle(Palette.ink3).frame(width: 12)
                }
                .padding(.top, NotchSize.section).padding(.bottom, 4).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(idleOpen ? "Hide idle chats" : "Show idle chats")
            if idleOpen {
                ForEach(q.idle) { row in
                    let session = store.sessions.first { $0.id == row.id }
                    PanelRow(key: row.id, active: session != nil) {
                        HStack(spacing: 8) {
                            Circle().strokeBorder(Palette.ink3, lineWidth: 1.2).frame(width: 10, height: 10).frame(width: NotchSize.mark)
                            Text(row.name).font(Typo.title()).foregroundStyle(Palette.ink).lineLimit(1)
                            Text(row.kind).font(Typo.subtitle()).foregroundStyle(Palette.ink3).lineLimit(1)
                            Spacer(minLength: 8)
                            Text("idle " + elapsedWords(max(0, store.now - row.since))).font(Typo.subtitle(digits: true)).foregroundStyle(Palette.ink3).lineLimit(1)
                        }
                        .frame(height: 28)
                    }
                    .onTapGesture { if let session { controller.collapse(); Jump.to(session) } }
                    .help("Open the chat")
                }
            }
        }
        .onAppear { if NotchFixture.name?.hasSuffix("idle-open") == true { idleOpen = true } }
    }

    /// Everything the notch knows about a session, with its pause, stop and note controls and its pull request.
    private func details(_ session: SessionState, title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            SessionDetails(controls: controls, session: session, title: title, now: store.now,
                           usage: store.usage.sessions[session.id], agentUsage: store.usage.agentShare[session.id], live: store.usage.live[session.id],
                           prodWatch: prodWatch(session), git: prLinks.git(of: session), ci: ciMark(for: session),
                           work: prLinks.work(of: session), agentWork: prLinks.agentBranches(of: session))
            if let pr = prLinks.linked[session.id] {
                SessionPRLine(controller: controller, links: prLinks, session: session, pr: pr)
            }
        }
    }

    private func prodWatch(_ session: SessionState) -> ProdWatch? {
        guard prod.isOn, let at = session.shippedAt, DeployWindow.isOpen(pushedAt: at, now: store.now) else { return nil }
        return ProdWatch(level: prod.level, since: at, what: session.shipped ?? "push", alerting: prod.alertingMonitors.first?.name)
    }

    private func ciMark(for session: SessionState) -> CIMark? {
        guard let git = prLinks.git(of: session) else { return nil }
        return SessionCI.match(git, runs: builds.bitbucket.runs, builds: builds.eas.builds)
    }

    // MARK: Footer

    private func footer(_ openPanel: String) -> some View {
        NotchFooterLine(footer: .make(store: store, prod: prod), ink: NotchInk(strong: contrast == .increased), open: openPanel, go: go)
    }

    // MARK: Reply

    private func replyField(_ target: NotchQueue.Run) -> some View {
            HStack(spacing: 8) {
                TextField("Reply to \(target.name)\u{2026}", text: $replyText)
                    .textFieldStyle(.plain).font(Typo.title())
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(NotchInk().raised, in: .rect(cornerRadius: NotchSize.control, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: NotchSize.control, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.5) }
                    .focused($replyFocused)
                    .onSubmit { send(to: target) }
                    // The panel takes keys only after a click in the field, never on its own when the
                    // notch opens: your typing stays with the app you were in until you choose.
                    .simultaneousGesture(TapGesture().onEnded { controller.beginTyping(); replyFocused = true })
                    .onChange(of: replyFocused) { _, on in if !on { controller.endTyping() } }
                Button { send(to: target) } label: { Image(systemName: replySent ? "checkmark" : "arrow.up") }
                    .buttonStyle(NotchGlass()).controlSize(.regular)
                    .disabled(replyText.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("Send reply")
                InfoMark(text: "Claude gets your reply with its next step. It does not interrupt the step it is on.")
            }
    }

    private func send(to target: NotchQueue.Run) {
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let session = store.sessions.first(where: { $0.id == target.id }) else { return }
        let ok = SessionControl.update(session.id) { control in
            let joined = [control.note, text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
            control.note = String(joined.prefix(SessionControl.noteLimit))
        }
        controls.refresh(store.sessions)
        if ok {
            replyText = ""; replySent = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { replySent = false }
        }
    }

    // MARK: A panel

    @ViewBuilder private func panel(_ name: String, _ q: NotchQueue) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // A waiting prompt stays above any panel: its hook is blocked until it is answered.
            ForEach(q.asks) { ask in askRow(ask) }
            if name == "Usage" { UsageChipPanel(usage: store.usage, now: store.now, claudeLimits: store.claudeLimits) }
            if name == "Code" { CodePanel(lines: store.usage.lines, git: store.gitLines, now: store.now).onAppear { store.codePanelOpened() } }
            if name == NotchController.machinePanel, machine.isOn { MachinePanel(machine: machine, feed: machine.feed) }
            if name == NotchController.vpnPanel, vpn.isOn { VPNPanel(vpn: vpn, now: store.now) }
            if name == NotchController.commandsPanel { CommandsPanel(commands: CommandsStore.shared, now: store.now, show: { id in if let s = store.sessions.first(where: { $0.id == id }) { controller.collapse(); Jump.to(s) } }) }
            if name == NotchController.prodPanel, prod.isOn { ProdPanel(prod: prod) }
            if name == NotchController.boardPanel {
                BoardPanel(board: board, links: prLinks, reviews: reviews, title: { store.title(of: $0) }, controller: controller, now: store.now)
            }
            if name == NotchController.pullRequestsPanel, reviews.isOn {
                PullRequestsPanel(reviews: reviews, controller: controller, now: store.now)
            }
        }
    }

    private var board: Board {
        BoardModel.build(sessions: store.sessions, links: BoardFixtures.isOn ? BoardFixtures.links : prLinks.linked,
                         mine: BoardFixtures.isOn ? BoardFixtures.mine : reviews.mine)
    }
}

/// The tool panels' button: flat like the page's own, white where it is the one to press. The system's would go grey in
/// the notch's window, which is never key.
struct NotchGlass: ButtonStyle {
    var prominent = false
    /// It ends something: the word is red, the button stays as quiet as the others.
    var urgent = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, prominent: prominent, urgent: urgent) }

    private struct Face: View {
        var configuration: Configuration
        var prominent: Bool
        var urgent: Bool
        @State private var key = UUID().uuidString
        @Environment(\.controlSize) private var size
        @Environment(\.isEnabled) private var enabled
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            let small = size == .small || size == .mini, down = configuration.isPressed, ink = NotchInk(strong: contrast == .increased)
            let shape = RoundedRectangle(cornerRadius: small ? 6 : NotchSize.control, style: .continuous)
            NotchHover(key: key) { over in
                configuration.label
                    .font(.system(size: 12, weight: prominent ? .semibold : .medium)).lineLimit(1)
                    .foregroundStyle(prominent ? Palette.onSelected : urgent ? Palette.failed : Palette.ink)
                    .padding(.horizontal, small ? 10 : 12).frame(minHeight: small ? 24 : 28)
                    .background(prominent ? Color.white.opacity(down ? 0.78 : over ? 1 : 0.90) : down ? ink.pressed : over && enabled ? ink.hover : ink.raised, in: shape)
                    .overlay { if !prominent { shape.strokeBorder(ink.hair, lineWidth: ink.strong ? 1 : 0.5) } }
                    .opacity(enabled ? 1 : 0.5)
                    .scaleEffect(down ? Motion.pressed : 1).animation(Motion.press, value: down)
                    .contentShape(shape)
            }
        }
    }
}
