import NotchCore
import SwiftUI

/// On the sky of the Agents page, or as a card over Branches: what waits for you, longest first, one at a time. It keeps the notch card's rules: nothing works
/// for the first 0.6 s an item shows, a click carries this very item's id, there is no "always", and the approval centre
/// checks id, age and option again before it answers.
struct AgentsAskCard: View {
    let asks: [AgentsAsk]
    let now: Double
    let actions: AgentsActions
    /// It stands on the page's picture, as its headline.
    var headline: PageRoom?
    /// The item stepped to; the first one while it is gone.
    @State private var at: String?

    var body: some View {
        if let i = asks.firstIndex(where: { $0.id == at }) ?? (asks.isEmpty ? nil : 0) {
            AgentsAskItem(ask: asks[i], now: now, actions: actions, headline: headline, place: asks.count > 1 ? (i + 1, asks.count) : nil) { step in
                at = asks[(i + step + asks.count) % asks.count].id
            }
            .id(asks[i].id)      // another item is another card: it waits its 0.6 s again
        }
    }
}

private struct AgentsAskItem: View {
    let ask: AgentsAsk
    let now: Double
    let actions: AgentsActions
    let headline: PageRoom?
    let place: (at: Int, of: Int)?
    let step: (Int) -> Void
    @State private var isArmed = false
    @State private var showsAll = false
    @State private var showsForm = false
    @State private var room: CGFloat = 0
    @Environment(\.dkSmall) private var small

    /// The options stand as buttons when the whole question and all of them fit; else they are in the form.
    private var isShort: Bool {
        guard ask.isOneClick, let q = ask.questions.first else { return false }
        return DKFit.width(q.text, .titleSmall) < (small ? 330 : 520) && q.options.reduce(0) { $0 + DKFit.width($1, 13) + 42 } < (small ? 360 : 560)
    }

    var body: some View {
        Group { if let headline { sky(headline) } else { card } }
        .accessibilityElement(children: .contain)
        .popover(isPresented: $showsAll, arrowEdge: .bottom) { if let r = ask.pending?.request { PromptWhole(request: r) } }
        .popover(isPresented: $showsForm, arrowEdge: .bottom) {
            if let r = ask.pending?.request { PromptForm(request: r, note: "For any other answer, open the chat.") { picks in actions.submit(ask.id, picks); showsForm = false } }
        }
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + ApprovalCenter.armDelay) { isArmed = true } }
        .onDisappear { isArmed = false }
    }

    /// Who asks, what, on what exactly, and the answers: over the houses.
    private func sky(_ at: PageRoom) -> some View {
        let most = min(at.w - 2 * at.pad, at.pick(980, 760)), large = at.pick(28, 21), one = DKFit.width(titleText, large) <= most, size = one ? large : at.pick(20, 16.5)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(ask.line(now: now)).font(.page(at.pick(14, 13), 600)).foregroundStyle(PageInk.need).lineLimit(1)
                pager
            }.frame(height: at.pick(20, 17))
            DKWords(titleText).font(.page(size, 600)).foregroundStyle(PageInk.strong).accessibilityAddTraits(.isHeader).padding(.top, at.pick(2, 1))
            detail.padding(.top, at.pick(7, 4))
            buttons.padding(.top, at.pick(12, 8))
        }
        .frame(width: most, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { room = min($0, at.pick(720, 560)) }
        .fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private var detail: some View {
        let size: CGFloat = headline?.pick(15, 13) ?? DKType.body.size, ink = headline == nil ? DK.ink2 : PageInk.line
        if ask.pending == nil { DKWords(ask.reason ?? "").font(.page(size)).foregroundStyle(ink) }
        else if !ask.questions.isEmpty { if !isShort { DKWords(ask.questions[0].text).font(.page(size)).foregroundStyle(ink) } }
        else if ask.isPlan { link("Read the plan").opacity(ask.pending?.request.preview?.isEmpty == false ? 1 : 0) }
        else if let detail = ask.detail { command(detail) }
    }

    private var card: some View {
        HStack(spacing: 14) {
            DKMark(.waiting, size: 20)
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) { title.fixedSize(); age.fixedSize(); pager }
                    VStack(alignment: .leading, spacing: 2) { HStack(spacing: 10) { titleWords; pager }; DKWords(ask.line(now: now)).font(.dk(.cardAge)).foregroundStyle(DK.ink2) }
                }
                detail
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { room = $0 }
            buttons.fixedSize(horizontal: true, vertical: false)
        }
        .frame(minHeight: 42).padding(.horizontal, small ? 12 : 16).padding(.vertical, small ? 8 : 10).background(PageInk.fill, in: .rect(cornerRadius: 12, style: .continuous))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var titleText: String { !ask.questions.isEmpty && ask.questions.count == 1 && !isShort ? ask.questions[0].header ?? "A question for you" : ask.title }
    private var title: some View { Text(titleText).font(.dk(.titleSmall)).foregroundStyle(DK.ink1).lineLimit(1).accessibilityAddTraits(.isHeader) }
    private var titleWords: some View { DKWords(titleText).font(.dk(.titleSmall)).foregroundStyle(DK.ink1) }
    private var age: some View { Text(ask.line(now: now)).font(.dk(.cardAge)).foregroundStyle(DK.ink2).lineLimit(1) }

    @ViewBuilder private var pager: some View {
        if let place {
            HStack(spacing: 4) {
                arrow("chevron.left", "The one before", -1)
                Text("\(place.at) of \(place.of)").font(.dk(.cardAge)).foregroundStyle(DK.ink2).fixedSize()
                arrow("chevron.right", "The next one", 1)
            }.fixedSize()
        }
    }
    private func arrow(_ symbol: String, _ label: String, _ by: Int) -> some View {
        Button { step(by) } label: { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(DK.ink2).frame(width: 20, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private func link(_ text: String) -> some View {
        Button { showsAll = true } label: { Text(text).font(.dk(.rowSub)).fontWeight(.medium).foregroundStyle(DK.ink1).underline().contentShape(Rectangle()) }.buttonStyle(.plain).fixedSize()
    }

    private func command(_ text: String) -> some View {
        let hasMore = ask.pending?.request.preview?.isEmpty == false
        let fit = AgentsCommand.fit(text, width: room - 40 - 92)
        return HStack(spacing: 10) {
            DKCommand([fit.text], of: text, isFile: ask.pending?.request.tool != "Bash")
            if hasMore { link("Show change") } else if !fit.whole { link("Show all") }
        }
    }

    private var buttons: some View {
        let id = ask.id
        return HStack(spacing: 8) {
            if ask.pending == nil {
                key("Open chat", main: true) { actions.open(ask.session) }
            } else if isShort {
                ForEach(ask.questions[0].options, id: \.self) { o in key(o) { actions.answer(id, .answer, o) } }
            } else if !ask.questions.isEmpty {
                key("Answer", main: true) { showsForm = true }
            } else if ask.isPlan {
                key("Approve plan", main: true) { actions.answer(id, .allow, nil) }
                if ask.allowsSession { key("Approve, accept edits") { actions.answer(id, .allowSession, nil) }.help("Approve, and for this chat: " + rules) }
                key("Keep planning") { actions.answer(id, .deny, nil) }
            } else {
                key("Allow once", main: true) { actions.answer(id, .allow, nil) }
                if ask.allowsSession { key("Allow for this chat") { actions.answer(id, .allowSession, nil) }.help("Until this chat closes: " + rules) }
                key("Deny") { actions.answer(id, .deny, nil) }
            }
        }
        .disabled(ask.pending != nil && !isArmed)
        .accessibilityElement(children: .contain).accessibilityLabel(ask.title)
    }
    private func key(_ name: String, main: Bool = false, _ act: @escaping () -> Void) -> some View {
        let height: CGFloat = if let headline { headline.pick(34, 32) } else { small ? 30 : 32 }
        return Button(name, action: act).buttonStyle(.page(main: main, height))
    }
    private var rules: String { ask.pending?.request.sessionRules.joined(separator: ", ") ?? "" }
}

/// A command on one line. What does not fit is behind a button, so it is never approved from its start alone.
enum AgentsCommand {
    private static let one = (String(repeating: "0", count: 40) as NSString).size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: DKType.mono.size, weight: .regular)]).width / 40

    static func fit(_ text: String, width: CGFloat) -> (text: String, whole: Bool) {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let flat = lines.joined(separator: " \u{21B5} "), per = max(6, Int(width / one))
        func cells(_ s: Substring) -> Int { s.reduce(0) { $0 + ($1.isASCII || $1 == "\u{21B5}" ? 1 : 2) } }
        if cells(flat[...]) <= per { return (flat, true) }
        var out = "", used = 0
        for part in flat.split(separator: " ") {
            let n = cells(part) + (out.isEmpty ? 0 : 1)
            if used + n > per - 1 { break }
            out += (out.isEmpty ? "" : " ") + part; used += n
        }
        // One word longer than the line (a long address): its start, and the button has the rest.
        return ((out.isEmpty ? String(flat.prefix(max(4, per / 2 - 1))) : out) + "\u{2026}", false)
    }
}

/// Changed lines, with a sign and a tint for each kind.
struct AgentsLines: View {
    let lines: [AgentsFiles.Line]
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                let tone: DKTone? = l.kind == .added ? .done : l.kind == .removed ? .failed : nil
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(l.kind == .added ? "+" : l.kind == .removed ? "\u{2212}" : " ").foregroundStyle(tone?.color ?? DK.ink3)
                        .accessibilityLabel(l.kind == .added ? "Added" : l.kind == .removed ? "Removed" : "")
                    Text(verbatim: l.text.isEmpty ? " " : l.text).foregroundStyle(DK.ink1).fixedSize(horizontal: false, vertical: true)
                }
                .font(.dk(.mono)).padding(.horizontal, 8).padding(.vertical, 1.5).frame(maxWidth: .infinity, alignment: .leading)
                .background((tone?.color ?? .clear).opacity(0.12))
                .accessibilityElement(children: .combine)
                .dkRule(l.kind == .gap)
            }
        }
        .textSelection(.enabled)
        .clipShape(.rect(cornerRadius: DK.controlRadius, style: .continuous))
    }
}
