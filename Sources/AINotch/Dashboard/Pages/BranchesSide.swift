import DashCore
import NotchCore
import SwiftUI

/// One agent of the run: what it was given, by whom, what it did and what came of it.
struct BranchesSide: View {
    let id: String
    let run: BranchRun
    let at: Double
    let isLive: Bool
    let ask: AgentsAsk?
    let now: Double
    let actions: AgentsActions
    let chat: String?
    let canOpen: Bool
    let pick: (String?) -> Void
    @State private var answers = false
    @Environment(\.dkSmall) private var small

    static func width(_ small: Bool) -> CGFloat { small ? 280 : 336 }
    private var width: CGFloat { Self.width(small) }

    var body: some View {
        if let a = run.agents[id] {
            let state = run.state(of: id, at: at)
            PageOpened {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(DKFit.name(a.name, width: width - 36, .titleSmall, lines: 2).joined(separator: "\n")).font(.dk(.titleSmall)).foregroundStyle(PageInk.strong).fixedSize().help(a.name).accessibilityLabel(a.name).accessibilityAddTraits(.isHeader)
                        Text([.working, .waiting].contains(state.kind) && state.line != "Just started" ? state.line : state.word).font(.dk(.row)).foregroundStyle(BranchInk.words(state.kind)).lineLimit(2)
                        spent(a, isOver: state.kind == .done)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button { pick(nil) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(PageInk.line).frame(width: 26, height: 26).background(PageInk.chip, in: .circle).contentShape(Circle()) }
                        .buttonStyle(.plain).accessibilityLabel("Close")
                }
            } known: {
                VStack(alignment: .leading, spacing: 16) { parts(a, state) }.padding(.top, 14).padding(.bottom, 8)
            }
            .accessibilityLabel(a.name)
        }
    }

    /// The model and what it cost, with its helpers' too, and why that is not known.
    @ViewBuilder private func spent(_ a: BranchAgent, isOver: Bool) -> some View {
        let money = run.money(of: id, at: at), helpers = id == BranchRun.chat ? [] : run.helpers(of: id, at: at)
        VStack(alignment: .leading, spacing: 2) {
            if let line = Self.cost(a, money, isOver: isOver) { Text(line) }
            if !helpers.isEmpty, let all = helpers.map({ run.money(of: $0, at: at) }).reduce(money, +).words {
                Text("\(all.prefix(1).uppercased() + all.dropFirst()) with its \(helpers.count == 1 ? "1 helper" : "\(helpers.count) helpers")")
            }
            if run.hasNoPrice(id, at: at) { Text("There is no price for this model yet.").foregroundStyle(PageInk.quiet).padding(.top, 3) }
        }.font(.dk(.body)).foregroundStyle(PageInk.line).fixedSize(horizontal: false, vertical: true).padding(.top, 1)
    }

    @ViewBuilder private func parts(_ a: BranchAgent, _ state: BranchState) -> some View {
        let isChat = id == BranchRun.chat, isOver = state.kind == .done
        if let task = a.task { part(isChat ? "You asked" : "Its task") { text(task) } }
        if !isChat, let parent = a.parent, let starter = run.agents[parent] {
            Button { pick(parent) } label: { Text("Started by \(parent == BranchRun.chat ? "the main chat" : starter.name)").font(.dk(.cardName)).foregroundStyle(PageInk.strong).lineLimit(1).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Shows who started it").padding(.top, a.task == nil ? 0 : -8)
        }
        if state.kind == .you {
            part(isChat ? "The chat asks you" : "It asks you") {
                text(state.line)
                if isLive {
                    if ask?.pending != nil {
                        Button("Answer") { answers = true }.buttonStyle(.page(main: true, 28)).padding(.top, 5)
                            .popover(isPresented: $answers, arrowEdge: .leading) { BranchAnswer(ask: ask, now: now, actions: actions) }
                    } else { open(main: true) }
                } else if let ask = a.asks.last(where: { $0.isOpen(at: at) }) {
                    Text(ask.to.map { "You answered at \(BranchRun.clock($0))" } ?? "Not answered yet").font(.dk(.body)).foregroundStyle(PageInk.quiet)
                }
            }
        }
        if state.kind == .stuck {
            part("Why it looks stuck") {
                text(run.whyStuck(id, at: at))
                if isLive { open(main: false) }
            }
        }
        if isOver, !isChat {
            part("What it brought back") { text(a.outcome == .finished ? a.resultMore ?? a.resultWords : a.resultWords) }
        }
        if isChat, !a.isPartial { costs }
        let answered = run.answered(id, at: at)
        if !answered.isEmpty {
            part(answered.count == 1 ? "Question you answered" : "Questions you answered") {
                if answered.count > 8 { Text("\(answered.count - 8) earlier").font(.dk(.rowSub)).foregroundStyle(PageInk.quiet) }
                ForEach(answered.suffix(8), id: \.from) { ask in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(BranchRun.clock(ask.from)).font(.dk(.body)).foregroundStyle(PageInk.quiet).frame(width: 72, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) { text(ask.text); Text(ask.said).font(.dk(.body)).foregroundStyle(PageInk.line).fixedSize(horizontal: false, vertical: true) }
                    }.accessibilityElement(children: .combine)
                }
            }
        }
        // The chat's own agents; an agent's helpers with theirs, as its cost counts them.
        let kids = isChat ? run.kids(of: id, at: at).reversed() : run.helpers(of: id, at: at)
        if !kids.isEmpty {
            part(isChat ? "Its agents" : "Its helpers") {
                ForEach(kids.prefix(12), id: \.self) { kid in helper(kid) }
                if kids.count > 12 { Text("and \(kids.count - 12) earlier").font(.dk(.rowSub)).foregroundStyle(PageInk.quiet) }
            }
        }
        let taken = run.steps(of: id, at: at).filter { !$0.isAsk && ($0.sort != .other || $0.doing != "Working") }.suffix(7).map { (id: $0.id, at: $0.at, words: $0.isOpen(at: at) ? $0.doing : $0.did) }
        let steps = (taken + a.asks.filter { $0.from <= at }.suffix(7).map { (id: "ask-\($0.from)", at: $0.from, words: "Asked you") }).sorted { $0.at > $1.at }.prefix(7)
        part("Last steps") {
            if steps.isEmpty { text(a.isPartial ? "This tool keeps no steps to read." : "None yet") }
            ForEach(steps, id: \.id) { step in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(BranchRun.clock(step.at)).font(.dk(.body)).foregroundStyle(PageInk.quiet).frame(width: 72, alignment: .leading)
                    Text(step.words).font(.dk(.body)).foregroundStyle(PageInk.strong).lineLimit(2)
                }.accessibilityElement(children: .combine)
            }
        }
    }

    /// Bright only where it is the way to answer.
    private func open(main: Bool) -> some View {
        Button("Open the chat") { if let chat { actions.open(chat) } }.buttonStyle(.page(main: main, 28)).padding(.top, 5).disabled(!canOpen || chat == nil)
            .help(canOpen ? "Brings its window to the front" : "The app this chat runs in is not known")
    }

    private func helper(_ kid: String) -> some View {
        let a = run.agents[kid], state = run.state(of: kid, at: at)
        let name = AgentsText.fit(a?.name ?? "", width, DKType.cardName.size, .medium), left = width - DKFit.width(name, .cardName) - 8
        return Button { pick(kid) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(name).font(.dk(.cardName)).foregroundStyle(PageInk.strong).fixedSize()
                if left > 60 {
                    AgentsText(state.kind == .done ? a?.resultWords ?? state.word : state.kind == .you ? "Waiting for you" : state.kind == .stuck ? "Looks stuck" : "Working", left, .rowSub)
                        .foregroundStyle(state.kind == .you || state.kind == .stuck ? BranchInk.words(state.kind) : PageInk.quiet)
                }
                Spacer(minLength: 0)
            }.contentShape(Rectangle()).help(a?.name ?? "")
        }
        .buttonStyle(.plain).accessibilityLabel("\(a?.name ?? ""), \(state.word)")
    }

    /// "Opus 5.6, $2.40 so far".
    static func cost(_ a: BranchAgent, _ money: BranchMoney, isOver: Bool) -> String? {
        let words = money.words.map { $0 + (isOver ? " in all" : " so far") } ?? (a.isPartial ? nil : isOver ? "cost not known" : "cost not known yet")
        let line = [a.model, words].compactMap { $0 }.joined(separator: ", ")
        return line.isEmpty ? nil : line.prefix(1).uppercased() + line.dropFirst()
    }

    /// What the chat, its dearest agents and the rest of them came to.
    @ViewBuilder private var costs: some View {
        let all = run.on(at: at).map { (id: $0, money: run.money(of: $0, at: at)) }.sorted { ($0.money.isKnown ? $0.money.sum : -1, $1.id) > ($1.money.isKnown ? $1.money.sum : -1, $0.id) }
        let most = small ? 4 : 6, shown = all.count > most + 1 ? Array(all.prefix(most)) : all, rest = all.dropFirst(shown.count)
        part("Cost of this run") {
            cost("Main chat", run.money(of: BranchRun.chat, at: at))
            ForEach(shown, id: \.id) { cost(run.agents[$0.id]?.name ?? "", $0.money) }
            if !rest.isEmpty {
                let unknown = rest.filter { !$0.money.isKnown }.count
                // Those left out of its sum are named beside it.
                cost("\(rest.count) more agents" + (unknown > 0 ? ", \(unknown) not known yet" : ""), rest.map(\.money).reduce(BranchMoney(missing: -unknown), +), isRest: true)
            }
            Rectangle().fill(PageInk.track).frame(height: 1).padding(.vertical, 2)
            cost("Whole run", run.money(at: at), isSum: true)
        }
    }
    private func cost(_ name: String, _ money: BranchMoney, isRest: Bool = false, isSum: Bool = false) -> some View {
        let words = money.words.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name).foregroundStyle(isRest ? PageInk.line : PageInk.strong).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            Text(words ?? "not known yet").monospacedDigit().foregroundStyle(words == nil ? PageInk.line : PageInk.strong).fixedSize()
        }
        .font(isSum ? .dk(.row) : .dk(.body)).accessibilityElement(children: .combine)
    }

    private func part(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.dk(.row)).foregroundStyle(PageInk.strong).accessibilityAddTraits(.isHeader)
            content()
        }
    }
    private func text(_ words: String) -> some View { Text(words).font(.dk(.body)).foregroundStyle(PageInk.strong).fixedSize(horizontal: false, vertical: true).lineSpacing(2) }
}
