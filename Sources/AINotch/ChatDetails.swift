import DashCore
import NotchCore
import SwiftUI

// Everything the app knows about one chat, for "All details" on the Agents page: what it does this moment and what that
// costs, its helpers, its branch with what became of it, and the rest of its state, a name and a value to a line.

/// The words alone, built from the stores' values, so they are checked without a screen (`--session-selfcheck`).
struct ChatFacts: Equatable {
    struct Line: Equatable, Identifiable {
        var id: String
        var text: String
        var tone = DKTone.idle
        var help: String?
        /// The CI run's own page.
        var run: CIMark?
    }
    /// What production does in the 20 minutes after this chat pushed or deployed.
    struct Ship: Equatable {
        var level: ProdStore.Level
        var since: Double
        var what: String
        var alerting: String?
    }
    struct Input {
        var session: SessionState
        /// The chat's name, as its editor lists it.
        var title: String
        /// The app its window is in.
        var app: String?
        var now: Double
        var isPaused = false, isStopping = false
        /// This chat's tokens and cost, its helpers' included, and their share of it.
        var usage: TokenTally?, helpers: TokenTally?
        /// Its recent spend and prompt cache.
        var live: LiveSpend?
        var ship: Ship?
        /// The git state of the folder it works in, and the latest CI run on its branch.
        var git: SessionGit?, ci: CIMark?
        /// Where it works when that is another checkout than the one it started in; and its helpers', by id.
        var work: SessionWork?, helperWork: [String: SessionWork] = [:]
        var background: String?
        var models: [String: String] = [:]
    }

    /// What it does this moment, and beside it what that costs a minute or how long its prompt cache stays warm.
    var moment: Line
    var pace: Line?
    var helpers: [SubagentDetail]
    var work: [Line]
    var cost: [Line]
    var chat: [Line]
    var todos: [TodoItem]

    static func make(_ i: Input) -> ChatFacts {
        let s = i.session, now = i.now
        func since(_ t: Double) -> String { AgentsWords.length(now - t) }
        func tool(_ t: ToolNow) -> String { t.server.map { "\($0), \(t.shortName)" } ?? t.name }

        let moment: (String, DKTone) = if i.isStopping { ("Stopping before its next step", .failed) }
            else if i.isPaused { (s.id.hasPrefix("watch-") ? "Paused" : "Paused, its next step waits for you", .waiting) }
            else if s.isCompacting(at: now) { ("Making room in its chat memory" + (s.compactingSince.map { ", for \(since($0))" } ?? ""), .working) }
            else {
                switch s.phase {
                case .waiting: ("Waiting for \(s.waitingFor ?? "you")", .waiting)
                case .working: (s.current.map { "\(tool($0)) for \(since($0.since))" } ?? s.lastTool.map { "Thinking, last \(tool($0)) \(AgentsWords.ago(now - $0.since))" } ?? "Thinking", .working)
                case .idle: s.isFailed ? (s.failureText + (s.failedAt.map { ", \(AgentsWords.ago(now - $0))" } ?? ""), .failed)
                    : (s.finishedAt.map { "Finished \(AgentsWords.ago(now - $0))" } ?? "Idle", .idle)
                }
            }
        var pace: Line?
        if s.phase != .idle, let rate = i.live?.perMinute(now: now, since: s.turnStartedAt) {
            pace = Line(id: "pace", text: "\(money(rate)) a minute", help: "This chat's replies, its helpers' included, over the last 10 minutes or this request, if that is shorter. At API prices.")
        } else if s.phase == .idle, let cold = s.promptCacheExpiresAt ?? i.live?.coldAt, cold > now {
            pace = Line(id: "pace", text: "Cache warm for \(since(2 * now - cold))", tone: cold - now < 300 ? .waiting : .idle,
                        help: "Each reply renews it. A message after that reads the whole chat memory again at the full price.")
        }

        var work: [Line] = []
        if let git = i.git, let line = GitMarks.fullLine(git) { work.append(Line(id: "Git", text: line.replacing(" \u{00B7} ", with: ", "))) }
        if let w = i.work { work.append(Line(id: "Worktree", text: w.line)) }
        let others = i.helperWork.values.filter { $0.dir != i.work?.dir }
        if !others.isEmpty { work.append(Line(id: "Helpers work in", text: others.map { "\(GitMarks.branchText($0.git) ?? "?") (\($0.name))" }.sorted().joined(separator: ", "))) }
        if let ci = i.ci { work.append(Line(id: "Build", text: "\(ci.name), \(ci.word), \(AgentsWords.ago(now - ci.at))", tone: ci.state == .failed ? .failed : ci.state == .passed ? .done : .idle, run: ci)) }
        if let p = i.ship {
            let (tone, word): (DKTone, String) = switch p.level {
            case .unknown: (.idle, "no answer yet")
            case .ok: (.done, "all well")
            case .warn: (.waiting, "warning")
            case .alert: (.failed, p.alerting.map { "alert, \($0)" } ?? "alert")
            }
            work.append(Line(id: "Production", text: "\(since(p.since)) after \(p.what), \(word)", tone: tone,
                             help: "For 20 minutes after this chat ran \(p.what) it says how production does. It does not know which service that went to."))
        }

        var cost: [Line] = []
        if let u = i.usage, !u.isEmpty {
            cost.append(Line(id: "Cost", text: "about \(money(u.cost))" + (i.helpers.flatMap { $0.isEmpty ? nil : ", \(money($0.cost)) of it by helpers" } ?? "")))
            cost.append(Line(id: "Tokens", text: "\(compactTokens(u.total)): \(compactTokens(u.input)) in, \(compactTokens(u.output)) out, \(compactTokens(u.cacheWrite)) cache written, \(compactTokens(u.cacheRead)) cache read"))
        } else if s.isCursorAgent { cost.append(Line(id: "Tokens", text: "Cursor does not report them")) }
        if let line = ContextText.detail(s) {
            cost.append(Line(id: "Chat memory", text: line.replacing(" \u{00B7} ", with: ", "), tone: s.contextLevel == .strong ? .failed : s.contextLevel == .warn ? .waiting : .idle))
        }

        var chat: [Line] = []
        if let from = s.secondaryProject { chat.append(Line(id: "Project", text: "\(s.project), started in \(from)")) }
        else if s.project == "multi-repo" { chat.append(Line(id: "Project", text: "\(s.roots?.count ?? 0) folders")) }
        else if i.title != s.project { chat.append(Line(id: "Project", text: s.project)) }
        chat.append(Line(id: "Folder", text: s.cwd.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")))
        chat.append(Line(id: "Runs in", text: s.isCursorAgent ? "Cursor's own agent" : "\(s.kind.name) in \(i.app ?? (s.kind == .claude ? s.entrypoint : nil) ?? "a terminal")"))
        if let model = s.model { chat.append(Line(id: "Model", text: "\(modelName(model)) (\(model))")) }
        chat.append(Line(id: "Started", text: "\(AgentsWords.ago(now - s.startedAt)), \(s.toolCount) tool call\(s.toolCount == 1 ? "" : "s") since"))
        if s.phase == .working, let turn = s.turnStartedAt { chat.append(Line(id: "This request", text: "for \(since(turn))")) }
        if let took = s.lastTurnSeconds { chat.append(Line(id: "Last request", text: "took \(AgentsWords.length(took))")) }
        if let last = s.lastTool, s.phase != .working || s.current != nil { chat.append(Line(id: "Last tool", text: "\(tool(last)), \(AgentsWords.ago(now - last.since))")) }
        if !s.agents.isEmpty {
            func n(_ o: AgentOutcome) -> Int { s.agents.count { !$0.isRunning && $0.outcome == o } }
            chat.append(Line(id: "Helpers so far", text: [(s.runningAgents.count, "running"), (n(.done), "finished"), (n(.failed), "failed"), (n(.stopped), "stopped")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")))
        }
        if !s.mcp.isEmpty { chat.append(Line(id: "MCP calls", text: s.mcp.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(12).map { "\($0.key) \($0.value)" }.joined(separator: ", "))) }
        if let b = i.background { chat.append(Line(id: "Background", text: b.replacing(" \u{00B7} ", with: ", "))) }
        return ChatFacts(moment: Line(id: "moment", text: moment.0, tone: moment.1), pace: pace, helpers: SubagentDetail.make(of: s, now: now, models: i.models), work: work, cost: cost, chat: chat, todos: s.todos ?? [])
    }
}

@MainActor
extension ChatFacts.Input {
    /// From what the app holds.
    static func live(_ s: SessionState, _ store: SessionStore, links: SessionPRStore?, builds: BuildStore?, prod: ProdStore?) -> Self {
        let controls = AgentControls.shared, git = links?.git(of: s), now = store.now
        var out = Self(session: s, title: store.title(of: s), app: AppInfo.of(s.appBundleId)?.name, now: now, isPaused: controls.isPaused(s), isStopping: controls.isStopping(s))
        out.usage = store.usage.sessions[s.id]; out.helpers = store.usage.agentShare[s.id]; out.live = store.usage.live[s.id]
        if let prod, prod.isOn, let at = s.shippedAt, DeployWindow.isOpen(pushedAt: at, now: now) {
            out.ship = .init(level: prod.level, since: at, what: s.shipped ?? "push", alerting: prod.alertingMonitors.first?.name)
        }
        out.git = git
        if let git, let builds { out.ci = SessionCI.match(git, runs: builds.bitbucket.runs, builds: builds.eas.builds) }
        out.work = links?.work(of: s); out.helperWork = links?.agentBranches(of: s) ?? [:]
        out.background = CommandsStore.shared.counts(for: s.id).map(\.line) ?? (s.backgroundTasks > 0 ? BackgroundWords.full(s.backgroundTasks) : nil)
        out.models = store.agentModels
        return out
    }
}

/// The card "All details" opens.
struct ChatDetails: View {
    let id: String
    @ObservedObject var store: SessionStore
    @ObservedObject var links: SessionPRStore
    var builds: BuildStore?
    var prod: ProdStore?

    /// For the Agents page: the card of a chat, from the stores the dashboard holds.
    static func card(_ model: ReleaseBoardModel) -> ((String) -> AnyView)? {
        guard let sessions = model.sessions, let links = model.reviews?.sessionLinks else { return nil }
        return { [weak builds = model.builds, weak prod = model.prod] id in AnyView(ChatDetails(id: id, store: sessions, links: links, builds: builds, prod: prod)) }
    }

    var body: some View {
        if let s = store.sessions.first(where: { $0.id == id }) {
            ChatFactsCard(name: store.title(of: s), facts: .make(.live(s, store, links: links, builds: builds, prod: prod))) {
                if let pr = links.linked[id] { ChatPullRequest(links: links, session: s, pr: pr) }
            }
        } else {
            Text("This chat has ended.").font(.dk(.row)).foregroundStyle(DK.ink2).padding(16)
        }
    }
}

struct ChatFactsCard<PullRequest: View>: View {
    let name: String
    let facts: ChatFacts
    @ViewBuilder let pullRequest: PullRequest

    var body: some View {
        CappedHeight(cap: 560) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.dk(.title)).foregroundStyle(DK.ink1).lineLimit(2).accessibilityAddTraits(.isHeader)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(facts.moment.text).font(.dk(.row)).foregroundStyle(facts.moment.tone == .idle ? DK.ink2 : facts.moment.tone.color).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if let p = facts.pace { Text(p.text).font(.dk(.rowSub)).foregroundStyle(p.tone == .idle ? DK.ink3 : p.tone.color).fixedSize().help(p.help ?? "") }
                    }.padding(.top, 3)
                    if !facts.helpers.isEmpty {
                        DKHeading("Helpers", count: facts.helpers.count).padding(.top, 18).padding(.bottom, 4)
                        ForEach(facts.helpers) { helper($0) }
                    }
                    group("Its work", facts.work)
                    pullRequest
                    group("Cost and memory", facts.cost)
                    group("The chat", facts.chat)
                    if !facts.todos.isEmpty {
                        DKHeading("Its list", count: facts.todos.count).padding(.top, 18).padding(.bottom, 4)
                        ForEach(Array(facts.todos.enumerated()), id: \.offset) { _, t in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                DKMark(t.status == .completed ? .done : t.status == .inProgress ? .working : .idle, size: 12).frame(width: 14)
                                Text(t.content).font(.dk(.rowSub)).foregroundStyle(t.status == .completed ? DK.ink3 : DK.ink1).fixedSize(horizontal: false, vertical: true)
                            }.padding(.vertical, 3)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        }
        .frame(width: 520)
    }

    private func helper(_ h: SubagentDetail) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            DKMark(h.done ? h.failed ? .failed : .done : .working, size: 12).frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(h.task ?? h.type).font(.dk(.row)).foregroundStyle(DK.ink1).fixedSize(horizontal: false, vertical: true)
                Text([h.task == nil ? nil : h.type, h.repo.map { "in \($0)" }, h.line.replacing(" \u{00B7} ", with: ", ")].compactMap { $0 }.joined(separator: ", ")).font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(AgentsWords.length(h.elapsed)).font(.dk(.rowSub)).foregroundStyle(DK.ink2).fixedSize()
        }
        .padding(.vertical, 6).dkRule(h.id != facts.helpers.first?.id).accessibilityElement(children: .combine)
    }

    @ViewBuilder private func group(_ title: String, _ lines: [ChatFacts.Line]) -> some View {
        if !lines.isEmpty {
            DKHeading(title).padding(.top, 18).padding(.bottom, 4)
            ForEach(lines) { l in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(l.id).foregroundStyle(DK.ink3).frame(width: 108, alignment: .leading)
                    Text(l.text).foregroundStyle(l.tone == .idle ? DK.ink1 : l.tone.color).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Spacer(minLength: 0)
                    if let run = l.run { DKRowButton("Open", of: run.name, width: 58) { SafeLink.open(run.url, for: run.source == .pipelines ? .bitbucket : .expo) } }
                }
                .font(.dk(.rowSub)).padding(.vertical, 3).help(l.help ?? "").accessibilityElement(children: l.run == nil ? .combine : .contain)
            }
        }
    }
}

/// The chat's pull request: what it needs, its page, and its failed build's log and new comments as a note for the agent.
/// Sending only reads the pull request: nothing is approved, merged or commented from here.
struct ChatPullRequest: View {
    @ObservedObject var links: SessionPRStore
    var session: SessionState
    var pr: PullRequest

    var body: some View {
        let tone = PRLine.tone(pr), notice = links.notices[session.id]
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("Pull request").foregroundStyle(DK.ink3).frame(width: 108, alignment: .leading)
            Text(notice ?? PRLine.text(pr).replacing(" \u{00B7} ", with: ", ")).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(notice != nil ? DK.green : tone == .bad ? DK.red : tone == .attention ? DK.amber : tone == .good ? DK.green : DK.ink1)
            Spacer(minLength: 0)
            if notice == nil, !pr.feedbackKinds.isEmpty {
                DKRowButton(links.sending.contains(session.id) ? "Sending" : "Send to agent", of: pr.title, width: 104) { links.send(session) }.disabled(links.sending.contains(session.id))
                    .help(session.phase != .idle && AgentControls.kind(of: session) == .hooked ? "Hands the failed build's log and the new comments to it as a note for its next step."
                        : "Copies the failed build's log and the new comments, and brings the chat forward so you can paste them.")
            }
            DKRowButton("Open", of: pr.title, width: 58) { PRReviewWindowController.shared.openPullRequest(id: pr.id) }
        }
        .font(.dk(.rowSub)).padding(.vertical, 3)
    }
}

/// The context window in words.
enum ContextText {
    static func tokens(_ n: Int) -> String { n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : n >= 1000 ? "\(Int((Double(n) / 1000).rounded()))K" : "\(n)" }
    /// "124K of 1M tokens · 12% · Claude compacts at about 967K".
    static func detail(_ session: SessionState) -> String? {
        guard let used = session.contextTokens, let window = session.contextWindow, let percent = session.contextPercent else { return nil }
        let point = ContextUse.compactPoint(window: window, env: session.autoCompact)
        var text = "\(tokens(used)) of \(tokens(window)) tokens · \(percent)% · Claude compacts at about \(tokens(point))"
        switch session.contextLevel { case .normal: break; case .warn: text += " · getting full"; case .strong: text += " · nearly full" }
        return text
    }
}
