import DashCore
import NotchCore
import SwiftUI

/// What one thing that needs you says and offers, in plain values. The same rules as before: a prompt's buttons are what the
/// ApprovalCenter takes, a question is answered only with a label it offered, and nothing is ever allowed for good.
struct StreetCard: Identifiable {
    enum Act: Equatable { case allow, session, deny, option(String), form, whole, chat(String), why, remind(ReminderAct), alert, production, release, log, send, hide }
    struct Button: Identifiable {
        var title: String, short: String?, help: String?, key: String?, act: Act, isOff = false
        /// Its name changes with its state; its width does not, so the next button stays under the pointer.
        var room: String?
        var id: String { room ?? title }
    }

    let need: TodayNeed
    var id: String { need.id }
    var name = "", what = "", age = "", say: String?, line: String?
    /// The command or the file, letter by letter.
    var exact: String?, hasMore = false, isCommand = false
    var notes: [String] = [], plan: [String] = []
    var buttons: [Button] = []
    /// The answers of a short question fill the row in equal parts.
    var isOptions = false
    var request: ApprovalRequest?
    var more = 0

    /// For VoiceOver, in one breath.
    var spoken: String { ([name, what == age ? "" : what, say ?? "", exact ?? "", line ?? "", age] + plan).filter { !$0.isEmpty }.joined(separator: ", ") }
    /// The same key, the same words.
    var key: String { [name, what, age, say ?? "", line ?? "", exact ?? "", "\(hasMore)", notes.joined(separator: "|"), plan.joined(separator: "|"), buttons.map(\.title).joined(separator: "|"), "\(more)"].joined(separator: "\u{1}") }

    @MainActor init(_ need: TodayNeed, now: Double) {
        self.need = need
        func button(_ title: String, _ act: Act, short: String? = nil, help: String? = nil, key: String? = nil) -> Button { Button(title: title, short: short, help: help, key: key, act: act) }
        switch need {
        case .ask(let item, let chat, let plain, let more, let helper):
            let r = item.request, ask = TodayAsk(r, plain: plain)
            request = r
            name = helper ?? chat
            age = (r.agent == nil ? "" : helper == nil ? "a helper, " : "part of \(chat), ") + "waiting \(TodayWords.length(now - r.since))" + (more > 0 ? ", then \(more) more" : "")
            what = Self.what(ask)
            if !ask.questions.isEmpty {
                say = ask.title
                if !ask.titleIsQuestion { line = ask.questions[0].text }
                if ask.isShort {
                    isOptions = true
                    buttons = ask.questions[0].options.map { button($0, .option($0)) }
                } else { buttons = [button("Answer", .form)] }
            } else if ask.isPlan {
                plan = Self.steps(r.preview?.map(\.text) ?? [])
                if plan.isEmpty { say = ask.title }
                hasMore = r.preview?.isEmpty == false
                buttons = [button("Approve plan", .allow, short: "Approve", key: "\u{2303}\u{2325}Y"),
                           button("Approve, accept edits", .session, short: "Accept edits", help: "File edits are allowed without asking until this chat closes"),
                           button("Keep planning", .deny, key: "\u{2303}\u{2325}N")]
            } else {
                say = ask.title
                exact = r.detail.isEmpty ? nil : r.detail
                hasMore = r.preview?.isEmpty == false
                isCommand = r.tool == "Bash"
                buttons = [button("Allow once", .allow, key: "\u{2303}\u{2325}Y")]
                if !r.sessionRules.isEmpty, r.askRule == nil { buttons.append(button("Allow for this chat", .session, short: "For this chat", help: "Until this chat closes: \(r.sessionRules.joined(separator: ", "))")) }
                buttons.append(button("Deny", .deny, key: "\u{2303}\u{2325}N"))
            }
        case .chat(let s, let title, let reason, let since):
            name = title; what = "waits for you"; age = "waiting \(TodayWords.length(now - since))"
            say = "Waiting for you"; line = TodayWords.reason(reason)
            buttons = [button("Open chat", .chat(s))]
        case .stuck(let s):
            name = s.name; what = "quiet"; age = "quiet for \(TodayWords.length(now - s.since))"
            say = "Looks stuck"; line = "No step since \(TodayWords.clock(s.since)), and nothing is running."
            buttons = [button("See why", .why), button("Open chat", .chat(s.session))]
        case .reminder(let due):
            name = "Reminder"; age = ReminderWords.since(due.reminder, now: now, clock: ReminderLines.clock); what = age
            say = due.reminder.name; line = due.line
            buttons = [button("Open", .remind(.open)), button("In 30 min", .remind(.later)), button("Done", .remind(.done))]
        case .production(let a):
            name = "Production"; age = a.since.map { "for \(TodayWords.length(now - $0))" } ?? "has an open alert"; what = age
            say = a.title; line = a.line
            buttons = [button("Open the alert", .alert)]
            if a.release != nil { buttons.append(button("Open the release", .release)) }
            if a.others > 0 { buttons.append(button("\(a.others) more open", .production)) }
        case .failure(let f):
            name = f.name; age = f.at > 0 ? TodayWords.ago(now - f.at) : "failed"; what = f.title.prefix(1).lowercased() + f.title.dropFirst()
            // "The step “Unit tests” did not pass." is said as the headline, in fewer words.
            let own = f.line.flatMap { l in l.hasPrefix("The step ") && l.hasSuffix(".") ? String(l.dropFirst(9).dropLast()) : nil }
            say = own ?? f.title
            line = [own == nil ? f.line : nil, f.stopped == nil ? nil : "An error stopped its agent."].compactMap { $0 }.joined(separator: " ")
            if line == "" { line = nil }
            buttons = [button("Open the log", .log)]
            if let s = f.stopped { buttons.append(button("Open chat", .chat(s))) }
            // "Send to agent", and afterwards what became of it, in the same place. The notch's words.
            if let state = f.handOver {
                var send = switch state {
                case .ready: button("Send to agent", .send, help: "Its chat gets the failure and the end of its log at its next step.")
                case .sending: button("Sending", .send)
                case .sent: button("Sent", .send, help: "Its chat gets it at its next step.")
                case .copied: button("Copied, open chat", f.session.map(Act.chat) ?? .send, help: "The agent finished first. Paste it in its chat.")
                }
                send.room = "Send to agent"
                send.isOff = state == .sending || state == .sent
                buttons.append(send)
            }
            buttons.append(button("Hide", .hide, help: "It stays hidden until it fails again"))
        case .stopped(let s, let title, let why, let at):
            name = title; what = "stopped"; age = TodayWords.ago(now - at)
            say = "Stopped by an error"; line = why
            buttons = [button("Open chat", .chat(s)), button("Hide", .hide, help: "It stays hidden until it stops again")]
        }
    }

    private static func what(_ ask: TodayAsk) -> String {
        if ask.isPlan { return "has a plan" }
        if !ask.questions.isEmpty { return "asks" }
        if ask.request.server != nil { return "wants to use a tool" }
        return switch ask.request.tool {
        case "Bash": "wants to run"
        case "Edit", "MultiEdit", "NotebookEdit": "wants to change a file"
        case "Write": "wants to write a file"
        case "Read": "wants to read"
        case "WebFetch": "wants to open a page"
        case "WebSearch": "wants to search"
        default: "wants to go on"
        }
    }
    /// The first three numbered or dotted lines of a plan.
    private static func steps(_ lines: [String]) -> [String] {
        let marks = CharacterSet(charactersIn: "0123456789.)-*\u{2022} \t")
        let list = lines.filter { l in
            let s = l.trimmingCharacters(in: .whitespaces)
            return s.range(of: #"^(\d+[.)]|[-*\x{2022}])\s+\S"#, options: .regularExpression) != nil
        }
        return Array(list.prefix(3)).map { l in
            var s = l.trimmingCharacters(in: .whitespaces)
            while let c = s.unicodeScalars.first, marks.contains(c) { s.unicodeScalars.removeFirst() }
            return s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        }.filter { !$0.isEmpty }
    }
}

/// What the two pieces of one card share: the words above the counter and the buttons on it.
@MainActor final class StreetCardState: ObservableObject {
    @Published var isOver = false
    @Published var isFirst = true
    @Published var showsWhole = false
    @Published var showsForm = false
    @Published var option = false
}

/// The words above the counter.
struct StreetCardWords: View {
    let card: StreetCard, ink: StreetInk, isBig: Bool, width: Double, behind: Int
    @ObservedObject var state: StreetCardState
    let turn: () -> Void, submit: ([[String]]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Text(card.name).accessibilityLabel(card.spoken).font(StudioFont.system(14.5, 650)).tracking(-0.1).foregroundStyle(ink.card).lineLimit(1).truncationMode(.tail)
                ZStack(alignment: .leading) {
                    Text(card.what).opacity(state.isOver ? 0 : 1)
                    Text(card.age).opacity(state.isOver ? 1 : 0)
                }
                .accessibilityHidden(true)
                .font(StudioFont.system(13, 400)).foregroundStyle(ink.what).lineLimit(1).layoutPriority(card.age.count > 40 ? 0 : 1)
                .animation(.easeOut(duration: 0.14), value: state.isOver)
                Spacer(minLength: 0)
                if behind > 0, !state.isFirst {
                    Button("\(behind) more", action: turn).buttonStyle(.words(12, ink: ink.need, height: 22, pad: 8)).help("Shows the next one here")
                }
            }
            .frame(height: 20)
            if !card.plan.isEmpty { plan } else { words }
        }
        .padding(.top, isBig ? 12 : 8)
        .frame(width: width, height: isBig ? 122 : 104, alignment: .topLeading)
        .contentShape(Rectangle())
        .popover(isPresented: $state.showsWhole, arrowEdge: .top) { if let r = card.request { PromptWhole(request: r) } }
        .accessibilityElement(children: .contain).accessibilityLabel(card.spoken)
    }

    @ViewBuilder private var words: some View {
        if let say = card.say {
            Text(say).accessibilityHidden(true).font(StudioFont.system(isBig ? 18 : 16, 550)).tracking(-0.2).foregroundStyle(ink.card).lineSpacing(isBig ? 1 : 0.5)
                .lineLimit(card.exact == nil && card.line == nil && card.notes.isEmpty ? 3 : card.exact != nil || StreetText.width(say, isBig ? 18 : 16, 550) < width ? 1 : 2)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8.5).help(say)
        }
        if let exact = card.exact { command(exact).padding(.top, 7.5) }
        else if let line = card.line { Text(line).accessibilityHidden(true).font(StudioFont.system(isBig ? 13.5 : 12.5, 400)).foregroundStyle(ink.what).lineLimit(2).padding(.top, 6).help(line) }
    }
    private func command(_ text: String) -> some View {
        let size = isBig ? 13.5 : 12, cell = StreetCardWords.cell * size, per = Int(width / cell), one = text.replacingOccurrences(of: "\n", with: " \u{21B5} "), isWhole = one.count <= per && !card.hasMore
        return HStack(alignment: .lastTextBaseline, spacing: 10) {
            Text(verbatim: one).accessibilityHidden(true).font(StudioFont.mono(size)).foregroundStyle(ink.command).lineSpacing(isBig ? 2.5 : 2).lineLimit(isWhole ? 1 : 2).truncationMode(.tail).textSelection(.enabled)
            if !isWhole, card.hasMore || one.count > (per - 10) * 2 { whole(card.hasMore ? "Show change" : "Show all") }
        }
    }
    /// The width of one letter of Menlo at size 1.
    static let cell = 0.6021
    private var plan: some View {
        HStack(alignment: .lastTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(card.plan.enumerated()), id: \.offset) { i, s in
                    HStack(spacing: 5) {
                        Text("\(i + 1).").monospacedDigit().foregroundStyle(ink.what)
                        Text(s).foregroundStyle(ink.plan).lineLimit(1)
                    }
                    .font(StudioFont.system(isBig ? 13.5 : 12.5, 400)).frame(height: isBig ? 19 : 17).accessibilityHidden(true)
                }
            }
            if card.hasMore { whole("Read the plan") }
        }
        .padding(.top, 7)
    }
    private func whole(_ title: String) -> some View {
        Button(title) { state.showsWhole = true }.buttonStyle(.words(12.5, ink: ink.need, height: 22, pad: 5)).padding(.trailing, 2)
            .accessibilityLabel("\(title), \(card.name)")
    }
}
/// The buttons on the counter.
struct StreetCardButtons: View {
    let card: StreetCard, ink: StreetInk, isBig: Bool, width: Double
    @ObservedObject var state: StreetCardState
    let act: (StreetCard.Act) -> Void, submit: ([[String]]) -> Void

    var body: some View {
        Group {
            if card.isOptions {
                let most = card.buttons.map { StreetText.width($0.title, isBig ? 13.5 : 12.5, 600) }.max() ?? 0, n = Double(card.buttons.count)
                if most + (isBig ? 28 : 22) <= (width - 8 * (n - 1)) / n { row(wide: true) } else if fits { row(wide: false) } else { answer }
            } else if fits { row(wide: false) } else { row(wide: false, isShort: true) }
        }
        .frame(width: width, height: isBig ? 34 : 32, alignment: .leading)
        .environment(\.streetOption, state.option)
        .popover(isPresented: $state.showsForm, arrowEdge: .top) {
            if let r = card.request { PromptForm(request: r) { picks in state.showsForm = false; submit(picks) } }
        }
    }
    private var fits: Bool { card.buttons.reduce(-8) { $0 + 8 + max(StreetText.width($1.title, isBig ? 13.5 : 12.5, 600), $1.room.map { StreetText.width($0, isBig ? 13.5 : 12.5, 600) } ?? 0) + (isBig ? 28 : 22) } <= width }
    private var answer: some View { Button("Answer") { act(.form) }.buttonStyle(.street(state.isFirst ? .first : .wood, isBig: isBig, isDay: ink.isDay)) }
    private func row(wide: Bool, isShort: Bool = false) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(card.buttons.enumerated()), id: \.element.id) { i, b in
                Button { act(b.act) } label: {
                    if let room = b.room { ZStack { Text(room).hidden().accessibilityHidden(true); Text(b.title) } } else { Text(isShort ? b.short ?? b.title : b.title) }
                }
                    .disabled(b.isOff)
                    .buttonStyle(.street(i == 0 && state.isFirst && !card.isOptions ? .first : .wood, isBig: isBig, isWide: wide, isDay: ink.isDay, key: b.key))
                    .modifier(StreetHelp(text: b.help)).accessibilityLabel("\(b.title), \(card.name)")
            }
        }
    }
}
private struct StreetHelp: ViewModifier {
    let text: String?
    func body(content: Content) -> some View { if let text { content.help(text) } else { content } }
}
