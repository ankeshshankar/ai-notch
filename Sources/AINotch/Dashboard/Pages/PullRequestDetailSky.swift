import AppKit
import ReviewCore
import SwiftUI

// What stands in the sky over an open pull request: what it is at the left, and at the right what the final check
// suggests with the two buttons, or what failed and what can be done about it. Each says how high it will be, so the
// picture under it starts lower when there is more to say.

/// The type of the sky, in the two window sizes.
private enum Sky {
    static func title(_ big: Bool) -> CGFloat { big ? 28 : 21 }
    static func titleLine(_ big: Bool) -> CGFloat { big ? 34 : 26 }
    static func small(_ big: Bool) -> CGFloat { big ? 21 : 18 }
    static func line(_ big: Bool) -> CGFloat { big ? 20 : 17 }
    static func text(_ big: Bool) -> CGFloat { big ? 13.5 : 12.5 }
    static func button(_ big: Bool) -> CGFloat { big ? 34 : 30 }
    static func lines(_ text: String, _ width: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight = .regular, most: Int = 2) -> Int {
        let all = DKFit.name(text, width: width, size: size, weight: weight, lines: most)
        return all.allSatisfy { DKFit.width($0, size, weight) <= width } ? max(all.count, 1) : 1
    }
}

// MARK: What it is

struct PRDetailWords: View {
    let state: PullRequestDetailState
    /// The list, with its way back, stands beside it.
    let listed: Bool
    let width: CGFloat, isBig: Bool
    let actions: PullRequestDetailActions
    private static func mutedWidth(_ isBig: Bool) -> CGFloat { PullRequestsMuted.width(isBig, gap: 14) + DKFit.width("Muted", isBig ? 14 : 12.5, .medium) }
    private static let gone = "That pull request is no longer in your list (merged, declined or not yours to review now). Showing the first one."

    static func height(_ s: PullRequestDetailState, width: CGFloat, isBig: Bool) -> CGFloat {
        var h = Sky.small(isBig) + CGFloat(Sky.lines(s.title, width, Sky.title(isBig), .semibold)) * Sky.titleLine(isBig)
        if s.notListed { h += CGFloat(Sky.lines(gone, width, Sky.text(isBig), most: 3)) * Sky.line(isBig) + 4 }
        if let ask = ask(s) { h += (isBig ? 14 : 9) + PRDetailAsk.height(ask, width: width, isBig: isBig) }
        if s.agent != nil { h += (isBig ? 14 : 9) + PRDetailAgentLine.height(!isBig) }
        return h
    }
    /// My failed pipeline stands here only while the suggestion has something of its own to say.
    private static func ask(_ s: PullRequestDetailState) -> PRDetailAsk.Words? { s.showsVerdict ? s.failed.map { .init($0, reasons: false) } : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if !listed, let back = actions.back {
                    Button(action: back) { Text("\u{2039} All").font(.page(Sky.text(isBig), 600)).foregroundStyle(PageInk.row).fixedSize().contentShape(Rectangle()) }
                        .buttonStyle(.plain).keyboardShortcut("[", modifiers: .command).accessibilityLabel("All pull requests").help("All pull requests (\u{2318}[)")
                }
                let isMuted = state.menu.muted == true
                AgentsText(state.byline, width - (listed ? 0 : 40) - (isMuted ? Self.mutedWidth(isBig) : 0), page: isBig ? 14 : 12.5, 600).foregroundStyle(PageInk.line).fixedSize(horizontal: isMuted, vertical: false)
                if isMuted {
                    HStack(spacing: 4) { PullRequestsMuted(isBig: isBig).accessibilityHidden(true); Text("Muted").font(.page(isBig ? 14 : 12.5, 500)) }
                        .foregroundStyle(PageInk.quiet).fixedSize().help(PullRequestsMuted.help).accessibilityElement(children: .ignore).accessibilityLabel("Muted").accessibilityHint(PullRequestsMuted.help)
                }
            }
            .frame(height: Sky.small(isBig), alignment: .top)
            AgentsText(state.title, width, page: Sky.title(isBig), 600, lines: 2).foregroundStyle(PageInk.strong).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if state.notListed { Text(Self.gone).font(.page(Sky.text(isBig))).foregroundStyle(PageInk.line).lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }
            if let ask = Self.ask(state) { PRDetailAsk(words: ask, width: width, isBig: isBig, actions: actions).padding(.top, isBig ? 14 : 9) }
            if let agent = state.agent { PRDetailAgentLine(line: agent, act: actions.agent).padding(.top, isBig ? 14 : 9) }
        }
        .frame(width: width, alignment: .leading)
    }
}

// MARK: What to do about it

struct PRDetailAnswer: View {
    let state: PullRequestDetailState
    let width: CGFloat, isBig: Bool, tall: Bool
    let actions: PullRequestDetailActions

    private static func ask(_ s: PullRequestDetailState, tall: Bool) -> PRDetailAsk.Words {
        if !s.showsVerdict, let failed = s.failed { return .init(failed, reasons: !tall) }
        return .init(s.verdict, reasons: !tall)
    }
    static func height(_ s: PullRequestDetailState, width: CGFloat, isBig: Bool, tall: Bool) -> CGFloat { PRDetailAsk.height(ask(s, tall: tall), width: width, isBig: isBig) }
    static func hasMain(_ s: PullRequestDetailState) -> Bool { ask(s, tall: false).choices.contains { $0.isMain } || s.agent?.buttons.contains { $0.isMain } == true }
    /// How far its last line reaches: a house may stand up beside it.
    static func reach(_ s: PullRequestDetailState, width: CGFloat, isBig: Bool) -> CGFloat { PRDetailAsk.reach(ask(s, tall: false), width: width, isBig: isBig) }
    var body: some View { PRDetailAsk(words: Self.ask(state, tall: tall), width: width, isBig: isBig, actions: actions, side: 40) }
}

/// The words of the red card.
enum PRDetailFailed {
    static let sendHelp = "Asks you first. Shows the folder, the branch and the exact text; a new agent starts only when you press Start agent."
    static let runHelp = "Opens the failed pipeline in Bitbucket. There you can run one failed step again, or the whole pipeline. Nothing is started from here."
}

/// A headline with its reasons, the buttons under them and what is happening to a click.
struct PRDetailAsk: View {
    enum Act: Hashable { case approve, requestChanges, again, send, run(URL) }
    struct Choice: Identifiable { var id: Act, text: String, isMain = false, symbol: String? = nil, help = "" }
    struct Words {
        var title = "", tone = DKTone.idle, aside = "", line = ""
        var reasons: [PullRequestDetailState.Verdict.Line] = [], hidden: [PullRequestDetailState.Verdict.Line] = []
        var choices: [Choice] = [], busy = false, note: PullRequestDetailState.Verdict.Note?

        init(_ v: PullRequestDetailState.Verdict, reasons shows: Bool) {
            title = v.title; tone = v.tone; aside = v.asOf; busy = v.busy; note = v.note
            if shows { reasons = v.lines } else { hidden = v.lines }
            let asks = "Asks first. Nothing is sent before you confirm."
            if let approve = v.approve { choices.append(.init(id: .approve, text: approve, isMain: v.main == .approve, help: asks)) }
            if v.requestChanges { choices.append(.init(id: .requestChanges, text: "Request changes", isMain: v.main == .requestChanges, help: asks)) }
            if let again = v.reviewAgain { choices.append(.init(id: .again, text: again, isMain: true)) }
            // The suggested one stands first.
            choices.sort { $0.isMain && !$1.isMain }
        }
        init(_ f: PullRequestDetailState.Failed, reasons shows: Bool) {
            title = f.title; tone = .failed; line = f.line
            if shows { reasons = f.reasons } else { hidden = f.reasons }
            if f.brief != nil { choices.append(.init(id: .send, text: "Send to agent", isMain: true, symbol: "paperplane.fill", help: PRDetailFailed.sendHelp)) }
            if let run = f.run { choices.append(.init(id: .run(run), text: "Run again on Bitbucket", symbol: "arrow.up.right", help: PRDetailFailed.runHelp)) }
        }
    }
    let words: Words, width: CGFloat, isBig: Bool
    let actions: PullRequestDetailActions
    /// What the title leaves free at its right.
    var side: CGFloat = 0

    private static func titleSize(_ big: Bool) -> CGFloat { big ? 20 : 16 }
    private static func choicesWidth(_ w: Words, _ big: Bool) -> CGFloat { w.choices.reduce(0) { $0 + DKFit.width($1.text, big ? 13.5 : 12.5, .semibold) + ($1.symbol == nil ? 0 : 18) + (big ? 28 : 24) + 8 } }
    private static func noteWidth(_ note: PullRequestDetailState.Verdict.Note, _ w: Words, _ big: Bool) -> CGFloat { DKFit.width(note.text, big ? 13 : 12, .regular) + (w.busy ? 18 : 0) + (note.canClear ? 22 : 0) + 6 }
    /// The note stands beside the buttons where there is room.
    private static func isBeside(_ w: Words, _ width: CGFloat, _ big: Bool) -> Bool { w.note.map { choicesWidth(w, big) + 4 + noteWidth($0, w, big) <= width } ?? true }
    private static func noteLines(_ w: Words, _ width: CGFloat, _ big: Bool) -> Int { w.note.map { Sky.lines($0.text, width - (w.busy ? 18 : 0) - ($0.canClear ? 22 : 0), big ? 13 : 12, most: 3) } ?? 0 }
    private static func reasonLines(_ r: PullRequestDetailState.Verdict.Line, _ width: CGFloat, _ big: Bool) -> Int { Sky.lines(r.text, width - 22, Sky.text(big)) }

    static func reach(_ w: Words, width: CGFloat, isBig big: Bool) -> CGFloat {
        guard isBeside(w, width, big) else { return width }
        return choicesWidth(w, big) + (w.note.map { 4 + noteWidth($0, w, big) } ?? 0)
    }
    static func height(_ w: Words, width: CGFloat, isBig big: Bool) -> CGFloat {
        var h: CGFloat = big ? 28 : 22
        if !w.line.isEmpty { h += Sky.line(big) }
        if !w.reasons.isEmpty { h += (big ? 4 : 2) + CGFloat(w.reasons.reduce(0) { $0 + reasonLines($1, width, big) }) * Sky.line(big) }
        if !w.choices.isEmpty { h += (big ? 13 : 9) + Sky.button(big) }
        if w.note != nil, w.choices.isEmpty || !isBeside(w, width, big) { h += (big ? 8 : 5) + CGFloat(noteLines(w, width, big)) * Sky.line(big) }
        return h
    }

    var body: some View {
        let beside = !words.choices.isEmpty && Self.isBeside(words, width, isBig), size = Self.titleSize(isBig)
        let title = AgentsText.fit(words.title, width - side, size, .semibold), left = width - side - DKFit.width(title, size, .semibold) - 10
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.page(size, 650)).foregroundStyle(ink).fixedSize().help(help).accessibilityLabel(words.title).accessibilityAddTraits(.isHeader)
                if !words.aside.isEmpty, DKFit.width(words.aside, isBig ? 13 : 12, .regular) <= left { Text(words.aside).font(.page(isBig ? 13 : 12)).foregroundStyle(PageInk.quiet).fixedSize() }
            }
            .frame(height: isBig ? 28 : 22, alignment: .top)
            if !words.line.isEmpty { AgentsText(words.line, width, page: Sky.text(isBig)).foregroundStyle(PageInk.line).frame(height: Sky.line(isBig)) }
            if !words.reasons.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(words.reasons) { r in PRDetailReason(line: r, width: width, isBig: isBig).frame(height: CGFloat(Self.reasonLines(r, width, isBig)) * Sky.line(isBig), alignment: .leading) }
                }
                .padding(.top, isBig ? 4 : 2)
            }
            if !words.choices.isEmpty {
                HStack(spacing: 8) {
                    ForEach(words.choices) { c in
                        Button { act(c.id) } label: { if let symbol = c.symbol { PRDetailIconLabel(c.text, symbol: symbol) } else { Text(c.text) } }
                            .buttonStyle(.page(main: c.isMain, Sky.button(isBig))).disabled(words.busy).opacity(words.busy ? 0.55 : 1).help(c.help).accessibilityHint(c.help)
                    }
                    if beside { note.padding(.leading, 4) }
                }
                .padding(.top, isBig ? 13 : 9)
            }
            if !beside { note.padding(.top, isBig ? 8 : 5) }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// While the report is open the reasons are behind the headline.
    private var help: String { ([words.title] + words.hidden.map(\.text)).joined(separator: "\n") }
    private var ink: Color { switch words.tone { case .failed: PageInk.bad; case .waiting: PageInk.need; default: PageInk.strong } }

    @ViewBuilder private var note: some View {
        if let note = words.note {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if words.busy { DashSpinner(size: 11).accessibilityHidden(true) }
                Text(note.text).font(.page(isBig ? 13 : 12)).foregroundStyle(note.isBad ? PageInk.bad : PageInk.line).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(note.text)
                if note.canClear {
                    Button(action: actions.clearNotice) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(PageInk.quiet).frame(width: 16, height: 16).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Clear this message")
                }
            }
        }
    }

    private func act(_ a: Act) {
        switch a {
        case .approve: actions.approve()
        case .requestChanges: actions.requestChanges()
        case .again: actions.startReview()
        case .send: actions.send()
        case .run(let url): actions.open(url)
        }
    }
}

/// A button's words with a small sign in front.
struct PRDetailIconLabel: View {
    let text: String, symbol: String
    init(_ text: String, symbol: String) { self.text = text; self.symbol = symbol }
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
            Text(text)
        }
    }
}

/// One reason: its mark and a line, two where it needs them.
struct PRDetailReason: View {
    let line: PullRequestDetailState.Verdict.Line
    let width: CGFloat, isBig: Bool
    var body: some View {
        let look = Self.look(line.mark)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: look.0).font(.system(size: 10, weight: .bold)).foregroundStyle(look.1).frame(width: 13).accessibilityHidden(true)
            AgentsText(line.text, width - 22, page: Sky.text(isBig), lines: 2).foregroundStyle(PageInk.row)
        }
    }
    static func look(_ mark: PullRequestDetailState.Verdict.Mark) -> (String, Color) {
        switch mark {
        case .bad: ("xmark", PageInk.bad)
        case .minor: ("exclamationmark", PageInk.need)
        case .look: ("text.bubble", PageInk.line)
        case .note: ("info.circle", PageInk.line)
        case .good: ("checkmark", PageInk.line)
        case .old: ("clock.arrow.circlepath", PageInk.need)
        }
    }
}
