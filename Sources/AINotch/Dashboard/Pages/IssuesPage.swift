import BoardCore
import DashCore
import NotchCore
import SwiftUI

// The Issues page: every issue is a letter on a counter that moves from left to right until it is done, and its list is
// right under it. One of them is in the light: the one to start next, or the one that was clicked. In progress has a
// house with a window for each issue; the agent on it is in the window. When Linear cannot be read there is fog on the
// counter and the lists are what they are, old. Everything here only reads; a row opens the issue in Linear.

struct IssuesPage: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @ObservedObject private var auth = LinearAuthModel.shared
    @State private var trying = false

    var body: some View {
        let state = state
        IssuesBoard(state: state, actions: IssuesActions(
            open: { SafeLink.open($0, for: .linear) },
            retry: { trying = !board.isFixture; board.refresh(force: true) },
            connect: { auth.signIn() }, cancel: { auth.cancel() }, reopen: { auth.reopen() }), chats: chats(state.data))
            .onAppear { if !model.fixture { auth.reload() } }
            .onChange(of: board.updatedAt) { trying = false }
    }

    private var state: IssuesState {
        let now = max(model.now, board.linearReadAt), reviews = model.reviews
        let pulls: DKSource = reviews.map { PullRequestsState.source(isOn: $0.isOn, status: $0.status, readAt: $0.updatedAt, now: now) } ?? (model.fixture ? .fresh : .reading)
        let input = IssuesData.Input(issues: board.linear, total: board.linearTotal, prs: reviews.map { $0.mine + $0.toReview } ?? [], pullsKnown: pulls.hasData,
                                     agents: IssuesPage.agents(model.sessions, reviews?.sessionLinks), old: WorkCounts.live(model, now: now).oldIssues, query: model.query, now: now)
        return IssuesState(data: .make(input), linear: board.linearState, readAt: board.linearReadAt, pulls: pulls, auth: auth.status, authNote: auth.note, trying: trying, query: model.query, now: now)
    }

    /// Each session's branch, and the branches its subagents work on in their own worktrees.
    static func agents(_ sessions: SessionStore?, _ links: SessionPRStore?) -> [IssueAgent] { onBranches(sessions, links).map(\.agent) }

    private static func onBranches(_ sessions: SessionStore?, _ links: SessionPRStore?) -> [(agent: IssueAgent, session: SessionState)] {
        guard let sessions, let links else { return [] }
        var out: [(agent: IssueAgent, session: SessionState)] = []
        func add(_ g: SessionGit, _ s: SessionState, _ doing: IssueAgent.Doing, _ since: Double) {
            guard g.isRepo, !g.isDetached, let repo = g.repo, let branch = g.branch else { return }
            out.append((IssueAgent(doing: doing, repo: repo, branch: branch, since: since), s))
        }
        for s in sessions.listed {
            if let g = links.git(of: s) {
                switch s.phase {
                case .waiting: add(g, s, .waiting, s.waitingSince ?? s.updatedAt)
                case .working: add(g, s, .working, s.turnStartedAt ?? s.updatedAt)
                case .idle: add(g, s, .idle, s.updatedAt)
                }
            }
            let branches = links.agentBranches(of: s)
            for a in s.runningAgents { if let w = branches[a.id] { add(w.git, s, .working, a.startedAt) } }
        }
        return out
    }

    /// Whose agent is on an issue, found as the list finds it: by the branch, the one that waits first, then the longest at work.
    private func chats(_ data: IssuesData) -> [String: IssueChat] {
        let wanted = Set((data.inProgress + data.inReview + data.upNext).filter { $0.tone != nil }.map(\.id))
        guard !wanted.isEmpty, let sessions = model.sessions else { return [:] }
        let all = Self.onBranches(sessions, model.reviews?.sessionLinks).filter { $0.agent.doing != .idle }
            .sorted { ($0.agent.doing.rawValue, $0.agent.since, $0.agent.branch) < ($1.agent.doing.rawValue, $1.agent.since, $1.agent.branch) }
            .map { (one: $0, index: LinearPRIndex([LinearPRInfo(key: "0", title: "", branch: $0.agent.branch)])) }
        var out: [String: IssueChat] = [:]
        for issue in board.linear where wanted.contains(issue.identifier) && out[issue.identifier] == nil {
            guard let hit = all.first(where: { $0.index.pullRequest(for: issue) != nil })?.one else { continue }
            out[issue.identifier] = IssueChat(id: hit.session.id, name: sessions.title(of: hit.session), doing: hit.agent.doing, since: hit.agent.since)
        }
        return out
    }
}

struct IssuesActions {
    var open: (URL) -> Void = { _ in }
    var retry: () -> Void = {}
    var connect: () -> Void = {}
    var cancel: () -> Void = {}
    var reopen: () -> Void = {}
}

/// The page itself, from plain values.
struct IssuesBoard: View {
    let state: IssuesState
    let actions: IssuesActions
    var chats: [String: IssueChat] = [:]
    /// For pictures and the bench: the letter that is in the light, and the one under the pointer.
    var picked: String?, over: String?
    @StateObject private var touch = IssuesTouch()
    @StateObject private var crew = IssuesCrew()
    @State private var showDone = false
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    private var d: IssuesData { state.data }
    static let readOnly = "Read only. AI Notch cannot change your issues."

    var body: some View {
        GeometryReader { g in page(IssuesPlan(width: g.size.width, height: g.size.height)) }
            .onAppear {
                touch.open = actions.open
                if let picked { touch.picked = picked }
                if let over { touch.over = over; touch.isOnCounter = true }
            }
            .onChange(of: picked) { touch.picked = picked }
            .onChange(of: over) { touch.over = over; touch.isOnCounter = over != nil }
    }

    private var known: Bool { state.source.hasData }
    private var isLost: Bool { state.problem != nil }
    private var nothing: String { "Nothing here matches \u{201C}\(state.query.trimmingCharacters(in: .whitespaces))\u{201D}." }

    /// What the page shows apart from what is pointed at.
    private struct Shown: Equatable { var plan: IssuesPlan, state: IssuesState, chats: [String: IssueChat], picked: String?, chosen: String?, showDone: Bool }

    private func page(_ plan: IssuesPlan) -> some View {
        let letters = known && !isLost ? d.letters(plan) : []
        // One that is gone from the list is not chosen any more.
        let hit = isLost ? nil : d.find(touch.picked), chosen = isLost ? nil : hit?.row.id ?? d.start?.id, isPicked = hit != nil
        let there = letters.first { $0.id == chosen }
        let people = letters.compactMap { l -> IssuesPerson? in
            guard let doing = l.doing, doing != .idle else { return nil }
            let chat = chats[l.id]
            return IssuesPerson(id: l.id, chat: chat?.id ?? l.id, seat: chat?.seat, isWaiting: doing == .waiting, x: l.x, scale: max(0.6, l.slot / plan.slot), isUp: isPicked && l.id == chosen)
        }
        let base = Shown(plan: plan, state: state, chats: chats, picked: touch.picked, chosen: chosen, showDone: showDone)
        // What is the same whichever letter is in the light. Only the button of the old ones counts on from one of them.
        let still = Shown(plan: plan, state: state, chats: [:], picked: d.old.contains { $0.id == touch.picked } ? touch.picked : nil, chosen: nil, showDone: showDone)
        let scene = IssuesCrew.Scene(people: people, plan: plan, isDay: scheme == .light)
        return ZStack(alignment: .topLeading) {
            IssuesGround().frame(width: plan.width, height: max(0, plan.height - plan.ground)).offset(y: plan.ground)
            IssuesPicture(plan: plan, letters: letters, isLost: isLost, seats: Dictionary(people.map { ($0.id, IssuesCrew.seat($0)) }, uniquingKeysWith: { a, _ in a })).equatable()
                .contentShape(Rectangle()).onTapGesture { touch.toggle(nil) }
            if let there { IssuesLamp(x: there.x, plan: plan, id: there.id) }
            IssuesCrewView(crew: crew, scene: scene, isFront: false)
            IssuesLetters(letters: letters, more: more(plan), plan: plan, chosen: chosen, isPicked: isPicked, over: touch.over, isFocused: focused)
            IssuesCrewView(crew: crew, scene: scene, isFront: true)
            DashKept.view(base) { words(plan, chosen) }
            lists(plan, chosen)
            DashKept.view(base) { IssuesReach(letters: letters, plan: plan, chosen: isPicked ? chosen : nil, touch: touch, open: open) }
                .focusable(!letters.isEmpty, interactions: .activate).focused($focused).focusEffectDisabled()
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .space, .escape]) { press in key(press.key, chosen) }
                .accessibilityElement(children: .contain).accessibilityLabel("Issues on the counter")
            DashKept.view(still) {
                ZStack(alignment: .topLeading) {
                    headings(plan)
                    footer(plan)
                    notes(plan)
                }
            }
            if let id = touch.isOnCounter ? touch.over : touch.card ? chosen : nil, let l = letters.first(where: { $0.id == id }) {
                IssuesCard(letter: l, plan: plan, isUp: isPicked && l.id == chosen).id(l.id).transition(.opacity.animation(.easeOut(duration: 0.12)))
            }
        }
        .frame(width: plan.width, height: plan.height, alignment: .topLeading)
    }

    private func more(_ plan: IssuesPlan) -> [(x: Double, count: Int)] {
        guard known, !isLost else { return [] }
        return IssuesPart.allCases.compactMap { part in
            let r = plan.row(d.rows(part).count, part.rawValue)
            return r.more > 0 ? (plan.left(part.rawValue) + r.slot * (Double(r.shown) + 1) + 5, r.more) : nil
        }
    }
    private func open(_ id: String) { if let url = d.find(id)?.row.url { actions.open(url) } }

    /// Left and right go through all of them, up and down stay in the part.
    private func key(_ key: KeyEquivalent, _ chosen: String?) -> KeyPress.Result {
        let all = IssuesPart.allCases.map { d.rows($0).map(\.id) }
        func step(_ list: [String], _ by: Int) {
            guard !list.isEmpty else { return }
            let at = chosen.flatMap { list.firstIndex(of: $0) }
            touch.over = nil
            touch.picked = list[min(max((at ?? (by > 0 ? -1 : list.count)) + by, 0), list.count - 1)]
        }
        switch key {
        case .leftArrow: step(all.flatMap(\.self), -1)
        case .rightArrow: step(all.flatMap(\.self), 1)
        case .upArrow: step(all.first { chosen.map($0.contains) ?? false } ?? [], -1)
        case .downArrow: step(all.first { chosen.map($0.contains) ?? false } ?? [], 1)
        case .return: if let chosen { open(chosen) }
        case .space: touch.card.toggle()
        default:
            guard touch.picked != nil || touch.card else { return .ignored }
            touch.toggle(nil)
        }
        return .handled
    }

    // MARK: The issue in the light

    private func words(_ plan: IssuesPlan, _ chosen: String?) -> some View {
        Group {
            if let problem = state.problem { IssuesTrouble(problem: problem, state: state, actions: actions, plan: plan) } else { verdict(plan) }
        }
        .frame(width: plan.verdictWide, alignment: .topLeading)
        .offset(x: plan.pad, y: plan.verdictTop)
    }

    private struct Verdict: Hashable { var over = "", note = "", title = "", line = "", agent: String?, isAmber = false, url: URL?, help = "", isReading = false }

    private var shown: Verdict {
        guard known else { return Verdict(title: "Reading your issues", line: "They show here after the first read from Linear.", isReading: true) }
        if let (row, part) = d.find(touch.picked) {
            let agent = agent(row, part)
            return Verdict(over: part.title, title: row.title, line: row.facts(part), agent: agent.text, isAmber: agent.isAmber, url: row.url, help: row.help)
        }
        if let s = d.start, let (row, part) = d.find(s.id) { return Verdict(over: "Start next", note: "urgent, due first", title: row.title, line: row.facts(part), url: s.url, help: s.detail) }
        // Nothing to start: said with what is left.
        let someoneWaits = (d.inProgress + d.inReview + d.upNext).contains { $0.tone == .waiting }
        let line = d.searching ? nothing : d.allTaken ? "Every issue up next has an agent on it." : "Nothing is planned."
        return Verdict(over: "Start next", title: d.searching || someoneWaits || d.allTaken ? "Nothing to start next" : "Nothing waits for you", line: line)
    }
    private func agent(_ row: IssuesData.Row, _ part: IssuesPart) -> (text: String?, isAmber: Bool) {
        let chat = chats[row.id], long = chat.map { state.now - $0.since } ?? 0, name = chat?.name.flatMap { $0.isEmpty ? nil : $0 }
        if row.tone == .waiting { return ("\(name ?? "Agent") waits for you" + (long < 60 ? "" : ", \(PageAge.short(long))"), true) }
        if row.tone == .working, !row.note.contains("agents"), let name { return ("\(name) \(long < 60 ? "is working on it" : "has worked on it for \(PageAge.short(long))")" + (part == .review ? ". \(row.note.replacingOccurrences(of: ", agent running", with: ""))" : ""), false) }
        if let old = d.old.first(where: { $0.id == row.id }), row.tone == nil { return (old.detail.components(separatedBy: ", ").last.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? row.note, false) }
        if part == .done { return (nil, false) }
        if part == .next, row.tone == nil { return ("No agent on it", false) }
        return (row.note, false)
    }

    private func verdict(_ plan: IssuesPlan) -> some View {
        let v = shown, big = plan.isBig
        return VStack(alignment: .leading, spacing: 0) {
            if !v.over.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(v.over).font(StudioFont.system(big ? 14.5 : 13, 650)).foregroundStyle(IssuesInk.head)
                    if !v.note.isEmpty { Text(v.note).font(StudioFont.system(big ? 13 : 12, 400)).foregroundStyle(IssuesInk.over) }
                }
                .frame(height: big ? 18 : 13).padding(.bottom, 3)
            }
            HStack(spacing: 10) {
                if v.isReading { DashSpinner(size: big ? 18 : 14) }
                IssuesTitle(text: v.title, plan: plan, lines: plan.titleLines(hasAgentLine: v.agent != nil))
            }
            said(v.line, plan).foregroundStyle(IssuesInk.line).frame(height: big ? 20 : 17).padding(.top, big ? 4 : 1)
            if let agent = v.agent { said(agent, plan).foregroundStyle(v.isAmber ? DK.amber : IssuesInk.agent).frame(height: big ? 20 : 17).padding(.top, big ? 4 : 1) }
            if let url = v.url { Button("Open in Linear") { actions.open(url) }.buttonStyle(.page(main: true, big ? 34 : 32)).help(v.help).padding(.top, big ? 16 : 10) }
        }
        .id(v).transition(.opacity)
        .animation(.easeInOut(duration: 0.15), value: v)
    }

    /// One line of whole words, measured once: this text changes with every letter that is picked.
    private func said(_ text: String, _ plan: IssuesPlan) -> some View {
        let size: CGFloat = plan.isBig ? 15 : 13
        return Text(DKFit.name(text, width: plan.verdictWide - 8, size: size, weight: .regular, lines: 1).first ?? text)
            .font(StudioFont.system(size, 400).monospacedDigit()).lineLimit(1).fixedSize().help(text).accessibilityLabel(text)
    }

    // MARK: On the counter

    private func headings(_ plan: IssuesPlan) -> some View {
        ForEach(IssuesPart.allCases) { part in
            IssuesHeading(part: part, count: known ? d.rows(part).count : nil, isBig: plan.isBig, button: button(part))
                .frame(width: plan.wide(part.rawValue)).offset(x: plan.left(part.rawValue), y: plan.counter + (plan.isBig ? 11 : 7))
        }
    }
    private func button(_ part: IssuesPart) -> (text: String, isOpen: Bool, help: String, spoken: String, action: () -> Void)? {
        guard known else { return nil }
        if part == .progress, !d.old.isEmpty, !isLost {
            let n = d.old.count, at = d.old.firstIndex { $0.id == touch.picked }, next = at.map { ($0 + 1) % n } ?? 0
            let detail = d.old[at ?? 0].detail.components(separatedBy: ", ").last ?? ""
            // With one alone a second press lets it go; with more each press goes on to the next.
            return ("\(n) old", n == 1 && at != nil, (n > 1 ? "\((at ?? 0) + 1) of \(n). " : "") + detail.prefix(1).uppercased() + detail.dropFirst(), n > 1 ? "Next old issue, \(next + 1) of \(n)" : "Old issue, \(detail)",
                    { touch.over = nil; touch.picked = n == 1 && at != nil ? nil : d.old[next].id })
        }
        if part == .done, !d.doneBefore.isEmpty {
            let n = d.doneBefore.count
            return (showDone ? "Hide earlier" : "Show \(n) earlier", showDone, "Done in the last 14 days", showDone ? "Hide the \(n) done earlier" : "Show \(n) done earlier, in the last 14 days", { withAnimation(.dashSnappy) { showDone.toggle() } })
        }
        return nil
    }

    // MARK: The lists

    private func none(_ part: IssuesPart) -> String? {
        guard known else { return nil }
        if d.searching { return nothing }
        return switch part { case .next: "Nothing planned."; case .progress: "Nothing in progress."; case .review: "Nothing in review."; case .done: nil }
    }
    @ViewBuilder private func lists(_ plan: IssuesPlan, _ chosen: String?) -> some View {
        if isLost, state.readAt == 0 {
            VStack(alignment: .leading, spacing: 3) {
                Text("No list has been read yet.").font(StudioFont.system(plan.isBig ? 13.5 : 12.5, 600)).foregroundStyle(IssuesInk.title)
                Text("Your issues show here after the first read from Linear.").font(StudioFont.system(plan.isBig ? 13 : 12, 400)).foregroundStyle(IssuesInk.second)
            }
            .offset(x: plan.pad, y: plan.lists + 8).accessibilityElement(children: .combine)
        } else {
            ForEach(IssuesPart.allCases) { part in
                IssuesList(part: part, rows: d.rows(part), earlier: part == .done && showDone ? d.doneBefore : [], none: none(part), isBig: plan.isBig, chosen: chosen, over: touch.over, touch: touch)
                    // The ground of a row is a little wider than its words.
                    .frame(width: plan.wide(part.rawValue) + 20, height: max(0, plan.footer - 8 - plan.ground))
                    .offset(x: plan.left(part.rawValue) - 10, y: plan.ground)
            }
        }
    }

    // MARK: At the foot, and what is not as fresh as it should be

    private func footer(_ plan: IssuesPlan) -> some View {
        let big = plan.isBig, font = StudioFont.system(big ? 12 : 11.5, 400).monospacedDigit(), busy = switch state.auth { case .working, .waiting: true; default: false }
        return HStack(spacing: 14) {
            if known { Text(PageAge.count(d.open, "open issue") + (big ? " assigned to you" : "")).fixedSize() }
            Text(big ? Self.readOnly : "Read only").help(Self.readOnly).accessibilityLabel(Self.readOnly).fixedSize()
            Spacer(minLength: 0)
            if state.problem == nil {
                HStack(spacing: 6) {
                    if busy || state.reconnect { signIn }
                    if known { Text("Linear, read \(PageAge.ago(state.now - state.readAt))").fixedSize().accessibilityLabel("Linear connected, read \(PageAge.ago(state.now - state.readAt))") }
                    if case .signedIn = state.auth, !state.reconnect {
                        Menu { Button("Reconnect Linear", action: actions.connect).help(Self.again) } label: { Image(systemName: "ellipsis").font(.system(size: 12, weight: .regular)).foregroundStyle(IssuesInk.over).frame(width: 26, height: 20).contentShape(Rectangle()) }
                            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).frame(width: 26, height: 20).help("Reconnect Linear").accessibilityLabel("More")
                    }
                }
            }
        }
        .font(font).foregroundStyle(IssuesInk.foot)
        .frame(width: plan.width - 2 * plan.pad, height: 20).offset(x: plan.pad, y: plan.footer - 2)
    }
    @ViewBuilder private var signIn: some View {
        let quiet = PageWordsStyle(size: 12, ink: IssuesInk.title)
        switch state.auth {
        case .working(let text): Text(text).fixedSize(); Button("Cancel", action: actions.cancel).buttonStyle(quiet)
        case .waiting:
            Text("Waiting for the browser").fixedSize()
            Button("Open again", action: actions.reopen).buttonStyle(quiet)
            Button("Cancel", action: actions.cancel).buttonStyle(quiet)
        default: Button("Reconnect Linear", action: actions.connect).buttonStyle(quiet).help(Self.again)
        }
    }
    private static let again = "Signs in to Linear again in your browser, for reading only"

    /// One line for each, under the line of the week, on the side where no issue is told.
    @ViewBuilder private func notes(_ plan: IssuesPlan) -> some View {
        let texts = isLost ? [] : [state.beyond, state.authNote, known ? d.more.map { "\($0) issues were read." } : nil].compactMap(\.self)
        let wide = max(0, min(plan.width - plan.pad * 2 - (plan.isBig ? 620 : 430), 460))
        VStack(alignment: .trailing, spacing: 5) {
            if isLost, state.readAt > 0 { IssuesLastList(state: state) }
            if !isLost {
                switch state.source {
                case .fresh, .reading: EmptyView()
                default: DKSourceNote(state.source, what: "issues", retry: state.trying ? nil : actions.retry)
                }
                if known, d.usesPulls, !state.pulls.isFresh { DKSourceNote(state.pulls, what: "approvals") }
            }
            ForEach(texts, id: \.self) { Text($0).font(StudioFont.system(12.5, 400)).foregroundStyle(IssuesInk.line).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(width: wide, alignment: .trailing)
        .offset(x: plan.width - plan.pad - wide, y: plan.verdictTop)
    }
}

/// The title of the issue in the light: whole words, on one line or two, and all of it on hover.
private struct IssuesTitle: View {
    let text: String, plan: IssuesPlan, lines: Int
    var body: some View {
        let size: CGFloat = plan.isBig ? 28 : 21, line: CGFloat = plan.isBig ? 34 : 26
        let words = DKFit.name(text, width: plan.verdictWide - 12, size: size, weight: .semibold, lines: lines)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(words.enumerated()), id: \.offset) { _, s in
                Text(s).font(StudioFont.system(size, 600)).tracking(plan.isBig ? -0.5 : -0.3).foregroundStyle(IssuesInk.head).lineLimit(1).fixedSize().frame(height: line)
            }
        }
        .help(text).accessibilityElement(children: .ignore).accessibilityLabel(text).accessibilityAddTraits(.isHeader)
    }
}

/// The lists are the last ones that could be read, and this says so.
private struct IssuesLastList: View {
    let state: IssuesState
    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 7) {
                DashIconView(icon: .trouble, size: 13, weight: 1.6).foregroundStyle(PageInk.need)
                Text("Last list we could read, \(DKSource.clock(state.readAt))").font(StudioFont.system(12.5, 600).monospacedDigit()).foregroundStyle(IssuesInk.head).fixedSize()
            }
            Text("It may be out of date. \(PageAge.count(state.data.open, "open issue")), \(PageAge.short(max(60, state.now - state.readAt))) old").font(StudioFont.system(12.5, 400).monospacedDigit()).foregroundStyle(IssuesInk.line).fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

/// What is wrong with Linear, in the place of the issue: the reason, and the one button that helps.
private struct IssuesTrouble: View {
    let problem: IssuesProblem
    let state: IssuesState
    let actions: IssuesActions
    let plan: IssuesPlan

    var body: some View {
        let big = plan.isBig, line = StudioFont.system(big ? 15 : 13, 400)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: big ? 10 : 8) {
                Image(systemName: problem.symbol).font(.system(size: big ? 22 : 17, weight: .medium)).foregroundStyle(DK.amber).accessibilityHidden(true)
                IssuesTitle(text: problem.title, plan: plan, lines: 1)
            }
            Text(problem.what).font(line).foregroundStyle(IssuesInk.agent).padding(.top, big ? 4 : 2)
            Text(state.beyond ?? state.authNote ?? problem.help).font(line).foregroundStyle(IssuesInk.line)
            HStack(spacing: 8) { buttons }.padding(.top, big ? 16 : 10)
            Text(state.readAt > 0 ? "Until this is fixed, issue counts elsewhere come from this list." : "Until this is fixed, issues are left out of every count.")
                .font(StudioFont.system(big ? 12.5 : 12, 400)).foregroundStyle(IssuesInk.over).padding(.top, big ? 12 : 8)
        }
        .fixedSize(horizontal: false, vertical: true)
        .help(state.source.reason ?? problem.what)
    }

    @ViewBuilder private var buttons: some View {
        let big = plan.isBig, high: CGFloat = big ? 34 : 32, main = DashButtonStyle.page(main: true, high), other = DashButtonStyle.page(high)
        switch (problem.cure, state.auth) {
        case (.reconnect, .working(let text)):
            DashSpinner(size: 13)
            Text(text).font(StudioFont.system(big ? 13.5 : 12.5, 400)).foregroundStyle(IssuesInk.line).fixedSize()
            Button("Cancel", action: actions.cancel).buttonStyle(other)
        case (.reconnect, .waiting):
            Button("Open again", action: actions.reopen).buttonStyle(main)
            Button("Cancel", action: actions.cancel).buttonStyle(other)
            Text("Waiting for the browser").font(StudioFont.system(big ? 13.5 : 12.5, 400)).foregroundStyle(IssuesInk.line).fixedSize()
        case (.reconnect, _):
            Button("Reconnect Linear", action: actions.connect).buttonStyle(main)
            again.buttonStyle(other)
        default: again.buttonStyle(main)
        }
    }
    private var again: some View { Button(state.trying ? "Trying" : "Try again", action: actions.retry).disabled(state.trying) }
}
