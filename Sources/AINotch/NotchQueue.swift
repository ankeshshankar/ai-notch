import AppKit
import BoardCore
import NotchCore
import SwiftUI

// The opened notch: one "Needs you" queue, most urgent first, then what is running and a reply
// field. The data is a plain value (`NotchQueue`) built from the stores, so the order and the
// words are checked without a screen (`--strip-selfcheck`) and the preview can draw fixtures.

struct NotchQueue: Equatable {
    struct Prod: Equatable { var title: String; var detail: String }
    struct Ask: Equatable, Identifiable {
        var pending: ApprovalCenter.Pending
        var chat: String
        var kind: String
        var since: Double
        var more: Int
        var id: String { pending.id }
    }
    struct Failed: Equatable, Identifiable {
        var id: String
        var title: String
        var detail: String
        var url: URL?
        var rerun: BoardActions.Rerun?
    }
    struct Warning: Equatable, Identifiable {
        var id: String
        var symbol: String
        var title: String
        var detail: String
    }
    struct Run: Equatable, Identifiable {
        var id: String
        var name: String
        var kind: String
        var line: String
        /// Takes a note (a Claude Code session the hooks cover).
        var takesReply: Bool
        /// Its live subagents, newest-first as the session lists them (finished ones are not here).
        var subs: [Sub] = []
    }
    struct Sub: Equatable, Identifiable {
        var id: String
        var type: String
        var desc: String?
        /// The tool it runs now, or "thinking\u{2026}" / "quiet".
        var tool: String
        var quiet = false
        var since: Double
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
    var warnings: [Warning] = []
    var running: [Run] = []
    /// Open sessions with no turn running (their process is alive).
    var idle: [Idle] = []
    /// Reviews at work: their own section, not a needs-you item.
    var reviewing = 0
    /// Prod's level in words for the quiet line; nil when Prod is off.
    var prodWord: String?

    /// The items that need you, in order: prod alert, approvals, my failed PR pipelines, my failed builds.
    var itemCount: Int { (prod == nil ? 0 : 1) + asks.count + prs.count + builds.count }
    var title: String { itemCount > 0 ? "Needs you" : warnings.isEmpty ? "All clear" : "Agents" }
    var subtitle: String {
        let review = reviewing > 0 ? " \u{00B7} \(reviewing) reviewing" : ""
        if itemCount > 0 { return "\(itemCount) \(itemCount == 1 ? "item" : "items") \u{00B7} most urgent first" + review }
        if reviewing > 0 { return "\(reviewing) reviewing \u{00B7} nothing needs you" }
        return running.isEmpty ? "nothing needs you" : "\(running.count) running \u{00B7} nothing needs you"
    }
    var quietLine: String {
        var parts: [String] = []
        if let prodWord { parts.append(prodWord) }
        parts.append("no failed builds")
        parts.append("no approvals")
        return parts.joined(separator: " \u{00B7} ")
    }

    /// The reply field's target: the first running session that takes a note.
    var replyTarget: Run? { running.first { $0.takesReply } }
}

/// A running subagent as one inline line: what it runs now, or that it is thinking or quiet.
func liveSub(_ agent: AgentNow, activity: Double?, now: Double) -> NotchQueue.Sub {
    let quiet = agent.current == nil && activity.map { now - $0 > 90 } == true
    return .init(id: agent.id, type: agent.type, desc: agent.description,
                 tool: agent.current?.shortName ?? (quiet ? "quiet" : "thinking\u{2026}"), quiet: quiet, since: agent.startedAt)
}

@MainActor
extension NotchQueue {
    static func make(store: SessionStore, approvals: ApprovalCenter, builds: BuildStore, prod: ProdStore, machine: MachineStore, vpn: VPNStore) -> NotchQueue {
        var q = NotchQueue()
        q.reviewing = NotchReviewRuns.shared.runs.count
        let now = store.now
        if prod.hasOpenAlert {
            let monitors = prod.alertingMonitors
            q.prod = .init(title: "Prod alert" + (monitors.first.map { ": \($0.name)" } ?? ""),
                           detail: monitors.count > 1 ? "\(monitors.count) monitors firing" : "1 monitor firing")
        }
        var seen: [String] = []
        for item in approvals.pending where !seen.contains(item.request.session) {
            seen.append(item.request.session)
            let session = store.sessions.first { $0.id == item.request.session }
            q.asks.append(.init(pending: item, chat: session.map { store.title(of: $0) } ?? "A session",
                                kind: session?.kind.name ?? "Agent", since: item.request.since,
                                more: approvals.pending(for: item.request.session).count - 1))
        }
        for row in builds.rows where row.isMine && row.state == .failed {
            var rerun: BoardActions.Rerun?
            if row.source == .bitbucket {
                let parts = row.muteKey.split(separator: "/").map(String.init)
                if parts.count == 2, let branch = row.branch {
                    let custom = row.detail.flatMap { $0.hasPrefix("custom: ") ? String($0.dropFirst(8)) : nil }
                    rerun = .init(workspace: parts[0], repo: parts[1], branch: branch, custom: custom)
                }
            }
            let age = row.finishedAt.map { ago(max(0, now - $0)) } ?? ""
            let detail = [row.muteName.isEmpty ? nil : row.muteName, row.failure, age.isEmpty ? nil : age].compactMap { $0 }.joined(separator: " \u{00B7} ")
            let item = Failed(id: row.id, title: row.title, detail: detail, url: row.url, rerun: rerun)
            if row.source == .bitbucket { q.prs.append(item) } else { q.builds.append(item) }
        }
        if vpn.showsSlot { q.warnings.append(.init(id: "vpn", symbol: "lock.shield.fill", title: "VPN dropped", detail: "Bitbucket and the dev cluster are unreachable")) }
        if machine.showsSlot { q.warnings.append(.init(id: "memory", symbol: "memorychip.fill", title: "Memory is high", detail: "Close something heavy before it slows everything down")) }
        let asking = Set(q.asks.map { $0.pending.request.session })
        let listed = store.listed
        for s in listed where (s.phase == .working || s.phase == .waiting) && !(s.phase == .waiting && asking.contains(s.id)) {
            let tool = s.current.map { $0.shortName }
            let since = s.turnStartedAt.map { elapsed(max(0, now - $0)) }
            q.running.append(.init(id: s.id, name: store.title(of: s), kind: s.kind.name,
                                   line: [s.phase == .waiting ? "Waiting" : tool, since].compactMap { $0 }.joined(separator: " \u{00B7} "),
                                   takesReply: AgentControls.kind(of: s) == .hooked,
                                   subs: s.runningAgents.map { liveSub($0, activity: store.agentActivity[$0.id], now: now) }))
        }
        for s in listed where s.phase == .idle && store.isOpen(s) {
            q.idle.append(.init(id: s.id, name: store.title(of: s), kind: s.kind.name, since: s.finishedAt ?? s.updatedAt))
        }
        if prod.isOn {
            switch prod.level {
            case .ok: q.prodWord = "Prod healthy"
            case .alert: break
            default: q.prodWord = "Prod checked"
            }
        }
        return q
    }
}

// MARK: Fixtures for the preview

/// `--preview --notch-state <closed-idle|closed-waiting|closed-alert|closed-done|open-needs-you|open-quiet|open-machine>`
/// draws one made-up state, the same as the approved mockups, without touching the stores.
enum NotchFixture {
    static let name: String? = {
        let args = CommandLine.arguments
        guard args.contains("--preview"), let at = args.firstIndex(of: "--notch-state"), at + 1 < args.count else { return nil }
        return args[at + 1]
    }()
    static var isOn: Bool { name != nil }
    /// The `*-reviewing` states: a made-up running review (see NotchReviewRuns).
    static var hasReview: Bool { name?.contains("reviewing") == true }

    static var strip: StripState? {
        guard let name else { return nil }
        var s = StripState()
        s.hasSessions = true
        s.accent = .claude
        switch name {
        case "closed-idle": s.dots = []; s.pose = .asleep
        case "closed-waiting": s.dots = [.working, .waiting]; s.slot = .waiting(1); s.attention = .waiting; s.pose = .waving; s.waiting = 1
        case "closed-alert": s.dots = [.working, .working]; s.slot = .prodAlert; s.attention = .alarm; s.pose = .alarmed; s.corner = .prod
        case "closed-working": s.dots = [.working, .working]; s.pose = .focused; s.busy = true
        case "closed-done": s.dots = [.idle]; s.slot = .done; s.pose = .celebrate
        case "open-needs-you": s.dots = [.working, .waiting]; s.slot = .prodAlert; s.attention = .alarm; s.pose = .alarmed; s.corner = .prod
        case _ where name.contains("agents"):
            s.dots = [.working, .working]; s.pose = .focused; s.busy = true
            s.agents = name == "closed-agents" ? 5 : AgentsFixture.heavy(name) ? AgentsFixture.heavyCount : AgentsFixture.lightCount
        case "open-quiet", "open-reviewing", "open-reviewing-collapsed", "closed-reviewing", "open-reviewing-quiet", "closed-reviewing-quiet": s.dots = [.working, .working, .working]; s.pose = .focused; s.busy = true
        case "open-machine": s.dots = [.working, .working]; s.slot = .vpnDropped; s.attention = .alarm; s.pose = .alarmed
        default: return nil
        }
        return s
    }

    static var queue: NotchQueue? {
        guard let name, name.hasPrefix("open-") || name.hasPrefix("closed-") else { return nil }
        var q = NotchQueue()
        q.running = [
            .init(id: "f1", name: "ai-notch", kind: "Claude Code", line: "Editing \u{00B7} 2m10s", takesReply: true),
            .init(id: "f2", name: "api-service", kind: "Cursor", line: "Running tests \u{00B7} 41s", takesReply: true),
        ]
        if name.contains("agents") { return AgentsFixture.queue(name) }
        if hasReview {
            q.reviewing = 1
            q.running = [
                .init(id: "f1", name: "Notch dashboard for prod and dev", kind: "Claude Code", line: "7m02s", takesReply: true),
                .init(id: "f2", name: "Marketplace v2 APIs on old app", kind: "Claude Code", line: "Bash \u{00B7} 56s", takesReply: true),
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
            q.prod = .init(title: "Prod alert: 5xx rate 4.8 %", detail: "limit 2 % \u{00B7} firing 18 min \u{00B7} 3 monitors")
            let json = #"{"id":"fx-1","session":"fx","tool":"Bash","detail":"npm run verify","sessionRules":["Bash(npm run verify)"],"since":0}"#
            if let request = try? JSONDecoder().decode(ApprovalRequest.self, from: Data(json.utf8)) {
                q.asks = [.init(pending: .init(request: request, shownAt: 0), chat: "web-app", kind: "Claude Code", since: Date().timeIntervalSince1970 - 120, more: 0)]
            }
            q.prs = [.init(id: "p1", title: "My PR failed: Calendar: sync", detail: "api-service #3,521 \u{00B7} Tests failed \u{00B7} 6 min ago", url: nil,
                           rerun: .init(workspace: "ws", repo: "api-service", branch: "feat/calendar"))]
            q.builds = [.init(id: "b1", title: "My build failed: Android preview", detail: "EAS 1.4.0 (42) \u{00B7} Run gradlew \u{00B7} 12 min ago", url: nil, rerun: nil)]
        case "open-quiet": q.prodWord = "Prod healthy"
        case "open-machine": q.warnings = [.init(id: "vpn", symbol: "lock.shield.fill", title: "VPN dropped", detail: "Bitbucket and the dev cluster are unreachable")]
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
    var controller: NotchController
    var isPinned: Bool
    var openPanel: String?
    var maxHeight: CGFloat
    @ObservedObject var looks = EffectsPrefs.shared

    @State private var detailId: String?
    @State private var moreAgents: Set<String> = []
    @State private var idleOpen = false
    private static let inlineAgents = 4
    @State private var headerHeight: CGFloat = 40
    @State private var replyText = ""
    @State private var replySent = false
    @FocusState private var replyFocused: Bool
    private static let padTop: CGFloat = 10, padBottom: CGFloat = 10, spacing: CGFloat = 10

    private var queue: NotchQueue {
        NotchFixture.queue ?? NotchQueue.make(store: store, approvals: approvals, builds: builds, prod: prod, machine: machine, vpn: vpn)
    }

    var body: some View {
        let q = queue
        VStack(alignment: .leading, spacing: Self.spacing) {
            header(q)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { if headerHeight != $0 { headerHeight = $0 } }
            Divider().overlay(Color.white.opacity(0.10))
            let cap = max(140, maxHeight - Self.padTop - Self.padBottom - 3 * Self.spacing - headerHeight - 52)
            CappedHeight(cap: cap) {
                ScrollView(.vertical) {
                    if let openPanel { panel(openPanel, q) } else { queueRows(q) }
                }
            }
            if openPanel == nil { replyField(q) }
        }
        .padding(.horizontal, 14 - RootView.bezel + 4)
        .padding(.top, Self.padTop)
        .padding(.bottom, Self.padBottom)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Header

    private func header(_ q: NotchQueue) -> some View {
        HStack(spacing: 8) {
            if let openPanel {
                Button { withAnimation(.dashSmooth) { controller.openPanel = nil } } label: { Label("Back", systemImage: "chevron.left") }
                    .buttonStyle(NotchGlass()).controlSize(.small)
                Text(openPanel).font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
            } else {
                Text(q.title).font(.title3.weight(.semibold)).foregroundStyle(Palette.ink).fixedSize()
                Text(q.subtitle).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                controller.collapse()
                DashboardController.shared.show()
            } label: { Label("Open dashboard", systemImage: "rectangle.on.rectangle") }
                .buttonStyle(NotchGlass()).controlSize(.regular)
                .help("Open the dashboard")
            Text("\u{2303}\u{2325}B").font(Typo.label()).foregroundStyle(Palette.ink3)
            moreMenu
        }
    }

    /// What has no dashboard home: Machine, VPN and Commands (controls, not readouts), the pin, Setup, Quit.
    /// Board, PRs, Usage, Code and Prod live in the dashboard now.
    private var moreMenu: some View {
        Menu {
            ForEach([NotchController.machinePanel, NotchController.vpnPanel, NotchController.commandsPanel], id: \.self) { name in
                Button(name) { withAnimation(.dashSmooth) { controller.openPanel = name } }
            }
            Divider()
            Button(isPinned ? "Unpin" : "Pin open") { controller.togglePin() }
            Button("Setup") { controller.collapse(); SetupWindowController.shared.show() }
            Button("Quit AI Notch") { quit() }
        } label: { Image(systemName: "ellipsis") }
            .menuStyle(.button).buttonStyle(NotchGlass()).controlSize(.regular).menuIndicator(.hidden).fixedSize()
            .help("Machine, VPN, Commands, pin, Setup, Quit")
            .accessibilityLabel("More")
    }

    private func quit() {
        var parts: [String] = []
        if !store.working.isEmpty { parts.append("\(store.working.count) working") }
        if !store.waiting.isEmpty { parts.append("\(store.waiting.count) waiting") }
        if builds.activeCount > 0 { parts.append("\(builds.activeCount) running") }
        guard !parts.isEmpty else { NSApp.terminate(nil); return }
        let alert = NSAlert()
        alert.messageText = "Quit AI Notch?"
        alert.informativeText = "Running now: " + parts.joined(separator: ", ") + "."
        alert.addButton(withTitle: "Quit"); alert.addButton(withTitle: "Cancel")
        if alert.window.runModalAboveNotch({ alert.runModal() }) == .alertFirstButtonReturn { NSApp.terminate(nil) }
    }

    // MARK: The queue

    @ViewBuilder private func queueRows(_ q: NotchQueue) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let p = q.prod {
                item(symbol: .bad, title: p.title, detail: p.detail) {
                    Button("Open Prod alerts") { controller.collapse(); DashboardController.shared.show(pane: .prodAlerts) }
                        .buttonStyle(NotchGlass(prominent: true, tint: .red))
                }
            }
            ForEach(q.asks) { ask in askRow(ask) }
            ForEach(q.prs) { f in
                item(symbol: .bad, title: f.title, detail: f.detail) {
                    HStack(spacing: 8) {
                        openButton(f)
                        if let rerun = f.rerun { RerunButton(rerun: rerun) }
                    }
                }
            }
            ForEach(q.builds) { f in
                item(symbol: .bad, title: f.title, detail: f.detail) { openButton(f) }
            }
            ForEach(q.warnings) { w in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: w.symbol).foregroundStyle(.yellow).frame(width: 22).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(w.title).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        Text(w.detail).font(Typo.body()).foregroundStyle(Palette.ink3)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8).padding(.horizontal, 2)
            }
            if q.itemCount == 0 && q.warnings.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(q.quietLine).font(.body).foregroundStyle(Palette.ink3)
                }
                .padding(.vertical, 8).padding(.horizontal, 2)
            }
            NotchReviewingSection { run in
                guard let id = run.prID else { return }
                controller.collapse()
                PRReviewWindowController.shared.openPullRequest(id: id)
            }
            if !q.running.isEmpty { runningList(q) }
            if !q.idle.isEmpty { idleList(q) }
        }
    }

    private func openButton(_ f: NotchQueue.Failed) -> some View {
        Button("Open") {
            if let url = f.url { NSWorkspace.shared.open(url) }
        }
        .buttonStyle(NotchGlass()).disabled(f.url == nil)
    }

    private func item<Trailing: View>(symbol: DashStatus, title: String, detail: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: symbol.symbol).symbolRenderingMode(.hierarchical).foregroundStyle(symbol.color).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(detail).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1)
                }
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.vertical, 10).padding(.horizontal, 2)
            Divider().overlay(Color.white.opacity(0.08))
        }
    }

    private func askRow(_ ask: NotchQueue.Ask) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "hand.raised.fill").foregroundStyle(Palette.waiting).frame(width: 22).padding(.top, 2)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text(ask.chat).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                        Text(ask.kind).font(Typo.body()).foregroundStyle(Palette.ink3)
                        if ask.more > 0 { Text("+\(ask.more) more").font(Typo.label()).foregroundStyle(Palette.ink3) }
                        Spacer(minLength: 8)
                        Text("waiting " + elapsed(max(0, store.now - ask.since))).font(Typo.body()).foregroundStyle(Palette.ink3).monospacedDigit()
                    }
                    NotchApprovalCard(center: approvals, item: ask.pending, chat: ask.chat, more: ask.more, inQueue: true).id(ask.pending.id)
                }
            }
            .padding(.vertical, 10).padding(.horizontal, 2)
            Divider().overlay(Color.white.opacity(0.08))
        }
    }

    // MARK: Running

    private func runningList(_ q: NotchQueue) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Running \u{00B7} \(q.running.count)").font(Typo.label(.semibold)).foregroundStyle(Palette.ink3).padding(.top, 14).padding(.bottom, 2)
                .onAppear { if NotchFixture.name?.hasSuffix("expanded") == true, let first = q.running.first { moreAgents.insert(first.id) } }
            ForEach(q.running) { run in
                let session = store.sessions.first { $0.id == run.id }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Spinner(color: Palette.claudeNS, size: 14)
                        Text(run.name).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                        Text(run.kind).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1)
                        Text(run.line).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1).monospacedDigit()
                        Spacer(minLength: 8)
                        if session != nil || NotchFixture.isOn {
                            Button { withAnimation(.dashSnappy) { detailId = detailId == run.id ? nil : run.id } } label: {
                                Image(systemName: detailId == run.id ? "chevron.up" : "chevron.down")
                            }
                            .buttonStyle(.plain).foregroundStyle(Palette.ink3).help("Details, pause, stop")
                            .accessibilityLabel(detailId == run.id ? "Hide details" : "Show details")
                        }
                        Button {
                            if let session { controller.collapse(); Jump.to(session) }
                        } label: { Label("Jump to window", systemImage: "arrow.up.forward.square") }
                            .buttonStyle(.plain).foregroundStyle(Palette.ink3).font(Typo.body())
                            .disabled(session == nil && !NotchFixture.isOn)
                    }
                    agentLines(run)
                    if detailId == run.id, let session { details(session, title: run.name) }
                }
                .padding(.vertical, 4).padding(.horizontal, 2)
            }
        }
    }

    /// One line per live subagent under its session: the first few, the rest behind "+N more agents".
    @ViewBuilder private func agentLines(_ run: NotchQueue.Run) -> some View {
        if !run.subs.isEmpty {
            let all = moreAgents.contains(run.id)
            let shown = all ? run.subs : Array(run.subs.prefix(Self.inlineAgents))
            VStack(alignment: .leading, spacing: 3) {
                ForEach(shown) { sub in
                    HStack(spacing: 8) {
                        Spinner(size: 9)
                        Text(sub.type).font(Typo.label(.semibold)).foregroundStyle(Palette.ink).lineLimit(1).fixedSize()
                        if let desc = sub.desc { Text(desc).font(Typo.label()).foregroundStyle(Palette.ink2).lineLimit(1) }
                        Spacer(minLength: 6)
                        Text(sub.quiet ? "quiet" : sub.tool).font(Typo.label()).foregroundStyle(sub.quiet ? Palette.waiting : Palette.ink3).lineLimit(1)
                        Text(elapsed(max(0, store.now - sub.since))).font(Typo.label(.medium).monospacedDigit()).foregroundStyle(Palette.claude)
                            .frame(width: 46, alignment: .trailing)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.subcard))
                }
                if run.subs.count > Self.inlineAgents {
                    Button {
                        withAnimation(.dashSnappy) { if all { moreAgents.remove(run.id) } else { moreAgents.insert(run.id) } }
                    } label: {
                        HStack(spacing: 4) {
                            Text(all ? "Show fewer" : "+\(run.subs.count - Self.inlineAgents) more agents").font(Typo.label(.medium))
                            Image(systemName: all ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(Palette.claude).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.leading, 8)
                    .accessibilityLabel(all ? "Show fewer agents" : "Show all \(run.subs.count) agents")
                }
            }
            .padding(.leading, 24)
        }
    }

    /// Open sessions with no turn running: one collapsed line, the list behind it.
    private func idleList(_ q: NotchQueue) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(.dashSnappy) { idleOpen.toggle() } } label: {
                HStack(spacing: 8) {
                    Text("Idle \u{00B7} \(q.idle.count)").font(Typo.label(.semibold)).foregroundStyle(Palette.ink3)
                    if !idleOpen {
                        Text(q.idle.map(\.name).joined(separator: " \u{00B7} ")).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: idleOpen ? "chevron.up" : "chevron.down").foregroundStyle(Palette.ink3)
                }
                .padding(.top, 14).padding(.bottom, 2).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(idleOpen ? "Hide idle sessions" : "Show idle sessions")
            if idleOpen {
                ForEach(q.idle) { row in
                    let session = store.sessions.first { $0.id == row.id }
                    HStack(spacing: 10) {
                        Circle().strokeBorder(Palette.ink3, lineWidth: 1.2).frame(width: 12, height: 12).padding(.horizontal, 1)
                        Text(row.name).font(.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                        Text(row.kind).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1)
                        Text("idle " + elapsed(max(0, store.now - row.since))).font(Typo.body()).foregroundStyle(Palette.ink3).lineLimit(1).monospacedDigit()
                        Spacer(minLength: 8)
                        Button {
                            if let session { controller.collapse(); Jump.to(session) }
                        } label: { Label("Jump to window", systemImage: "arrow.up.forward.square") }
                            .buttonStyle(.plain).foregroundStyle(Palette.ink3).font(Typo.body())
                            .disabled(session == nil && !NotchFixture.isOn)
                    }
                    .padding(.vertical, 4).padding(.horizontal, 2)
                }
            }
        }
        .onAppear { if NotchFixture.name?.hasSuffix("idle-open") == true { idleOpen = true } }
    }

    /// The old row's full card: usage, subagents, pull request, CI, with its pause, stop and note controls.
    private func details(_ session: SessionState, title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            RowControls(controls: controls, session: session, title: title)
            SessionRow(session: session, title: title, now: store.now, agentActivity: store.agentActivity, agentModels: store.agentModels,
                       usage: store.usage.sessions[session.id], agentUsage: store.usage.agentShare[session.id], isDetailed: true,
                       reserved: 0, live: store.usage.live[session.id], compact: looks.compactRows,
                       prodWatch: prodWatch(session), hasPRLine: prLinks.linked[session.id] != nil,
                       git: prLinks.git(of: session), ci: ciMark(for: session),
                       work: prLinks.work(of: session), agentWork: prLinks.agentBranches(of: session),
                       paused: controls.isPaused(session), stopping: controls.isStopping(session))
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

    // MARK: Reply

    @ViewBuilder private func replyField(_ q: NotchQueue) -> some View {
        if let target = q.replyTarget {
            HStack(spacing: 8) {
                TextField("Reply to \(target.name)\u{2026}", text: $replyText)
                    .textFieldStyle(.plain).font(.body)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
                    .focused($replyFocused)
                    .onSubmit { send(to: target) }
                    // The panel takes keys only after a click in the field, never on its own when the
                    // notch opens: your typing stays with the app you were in until you choose.
                    .simultaneousGesture(TapGesture().onEnded { controller.beginTyping(); replyFocused = true })
                    .onChange(of: replyFocused) { _, on in if !on { controller.endTyping() } }
                Button { send(to: target) } label: { Image(systemName: replySent ? "checkmark" : "arrow.up") }
                    .buttonStyle(NotchGlass()).controlSize(.large)
                    .disabled(replyText.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("Send reply")
                InfoMark(text: "Claude gets your reply with its next step. It does not interrupt the step it is on.")
            }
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
        VStack(alignment: .leading, spacing: Self.spacing) {
            // A waiting prompt stays above any panel: its hook is blocked until it is answered.
            ForEach(q.asks) { ask in askRow(ask) }
            if name == "Usage" { UsagePanel(usage: store.usage, now: store.now, claudeLimits: store.claudeLimits) }
            if name == "Code" { CodePanel(lines: store.usage.lines, git: store.gitLines, now: store.now) }
            if name == NotchController.machinePanel, machine.isOn { MachinePanel(machine: machine, feed: machine.feed) }
            if name == NotchController.vpnPanel, vpn.isOn { VPNPanel(vpn: vpn, now: store.now) }
            if name == NotchController.commandsPanel { CommandsPanel(commands: CommandsStore.shared, now: store.now) }
            if name == NotchController.prodPanel, prod.isOn { ProdPanel(prod: prod) }
            if name == NotchController.boardPanel {
                BoardPanel(board: board, links: prLinks, reviews: reviews, title: { store.title(of: $0) }, controller: controller, now: store.now, isWide: false)
            }
            if name == NotchController.pullRequestsPanel, reviews.isOn {
                PullRequestsPanel(reviews: reviews, controller: controller, now: store.now, isWide: false)
            }
        }
    }

    private var board: Board {
        BoardModel.build(sessions: store.sessions, links: BoardFixtures.isOn ? BoardFixtures.links : prLinks.linked,
                         mine: BoardFixtures.isOn ? BoardFixtures.mine : reviews.mine)
    }
}

/// Re-run: the first click asks, a second within four seconds starts a new run on the branch.
/// (The dashboard's Board has the full confirm sheet; here the button itself confirms.)
struct RerunButton: View {
    let rerun: BoardActions.Rerun
    @State private var step = 0
    @State private var result: String?

    var body: some View {
        Button(label) {
            if step == 0 {
                step = 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if step == 1 { step = 0 } }
            } else if step == 1 {
                step = 2
                Task {
                    let r = await ReleaseBoardStore.send(rerun)
                    switch r {
                    case .success: result = "Started"
                    case .failure(let e): result = e.text
                    }
                    step = 3
                }
            }
        }
        .buttonStyle(NotchGlass(prominent: step == 1))
        .disabled(step >= 2)
        .help(result ?? "Start a new run of this branch's pipeline. Click twice to confirm.")
    }

    private var label: String {
        switch step {
        case 1: "Confirm?"
        case 2: "Starting\u{2026}"
        case 3: result == "Started" ? "Started" : "Failed"
        default: "Re-run"
        }
    }
}

/// A button on Liquid Glass that keeps its look in the notch's window, which is never key (the
/// system buttons go grey there). Prominent carries its own colour.
struct NotchGlass: ButtonStyle {
    var prominent = false
    var tint: Color?
    @Environment(\.controlSize) private var size
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let small = size == .small || size == .mini
        configuration.label
            .font(small ? .callout.weight(.medium) : .body)
            .foregroundStyle(prominent ? Color.white : Palette.ink)
            .padding(.horizontal, small ? 10 : 14).padding(.vertical, small ? 4 : 7)
            .background { if prominent { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint ?? Palette.runningHue) } }
            .glassEffect(prominent ? .clear.interactive() : .regular.interactive(), in: .rect(cornerRadius: 9))
            .opacity(!enabled ? 0.5 : configuration.isPressed ? 0.85 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 9))
    }
}
