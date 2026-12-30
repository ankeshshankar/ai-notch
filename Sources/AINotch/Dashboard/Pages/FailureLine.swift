import DashCore
import NotchCore
import ReviewCore
import SwiftUI

// The one line under the red card about the agent that got the failure: at work, waiting for you, or what came of it. It
// says only what the app can know: the chat's state, the files that differ, the agent's own last words.

struct FailureLine: Equatable {
    enum Kind: Equatable { case starting, working, terminal, question, permission, reading, finished, unchanged, failed, closed }
    enum Act: Equatable { case agents, chat, terminal, folder }
    struct Button: Equatable { var title: String, act: Act, isMain = false }

    var kind: Kind, title: String, line: String, buttons: [Button] = []
    var tone: DKTone {
        switch kind {
        case .starting, .working, .reading: .working
        case .terminal, .question, .permission: .waiting
        case .finished: .done
        case .unchanged, .failed: .failed
        case .closed: .idle
        }
    }
    /// While one is, another can't be sent.
    var isAtWork: Bool { switch kind { case .starting, .working, .reading, .terminal, .question, .permission: true; default: false } }

    static let starting = FailureLine(kind: .starting, title: "Starting an agent", line: "A terminal window opens for it.")
    /// This long without a word from the chat, it asks something the notch can't show (whether to trust the folder).
    static let silence: Double = 25

    /// Its turn is over and nothing runs on behind it.
    static func hasStopped(_ s: SessionState) -> Bool { s.phase == .idle && s.backgroundTasks == 0 && s.runningAgents.isEmpty && (s.finishedAt != nil || s.isFailed) }

    static func make(_ run: FailureRun, session: SessionState?, ask: AgentsAsk?, alive: Bool, now: Double) -> FailureLine {
        let agents = Button(title: "Show in Agents", act: .agents), since = "started \(PageAge.ago(max(0, now - run.startedAt)))"
        guard let s = session else {
            if alive, run.end == nil {
                return now - run.startedAt < silence ? .init(kind: .working, title: "An agent is fixing this", line: "It has just started.")
                    : .init(kind: .terminal, title: "The agent waits in its terminal window", line: "It may ask whether you trust the folder.", buttons: [.init(title: "Open the terminal", act: .terminal, isMain: true)])
            }
            return over(run, chat: nil)
        }
        if s.phase == .waiting || ask != nil {
            let isQuestion = ask.map { !$0.questions.isEmpty } ?? false
            let words = ask.flatMap { $0.pending == nil ? nil : Redact.mask($0.title) } ?? "It waits for \(s.waitingFor ?? "you")."
            return .init(kind: isQuestion ? .question : .permission, title: isQuestion ? "The agent has a question" : "The agent asks for your permission", line: words,
                         buttons: [.init(title: "Answer", act: .agents, isMain: true), .init(title: "Open chat", act: .chat)])
        }
        if hasStopped(s) {
            if s.isFailed { return .init(kind: .failed, title: "The agent stopped early", line: s.failureText, buttons: [.init(title: "Open chat", act: .chat, isMain: true), agents]) }
            guard let end = run.end, end.at >= (s.finishedAt ?? 0) else { return .init(kind: .reading, title: "The agent finished", line: "Reading what it changed.", buttons: [agents]) }
            return over(run, chat: s)
        }
        let doing = s.phase == .idle ? "Getting ready" : AgentsWords.doing(s, lane: nil)
        return .init(kind: .working, title: "An agent is fixing this", line: "\(Redact.mask(doing)), \(since).", buttons: [agents])
    }

    /// `chat`: its window is still open.
    private static func over(_ run: FailureRun, chat: SessionState?) -> FailureLine {
        let folder = Button(title: "Open the folder", act: .folder)
        guard let end = run.end else { return .init(kind: .closed, title: "The agent\u{2019}s window was closed", line: "Reading what it changed.") }
        let files = end.files.map { $0 == 0 ? "No files changed" : "\(PageAge.count($0, "file")) changed" }
        if end.kind == .closed { return .init(kind: .closed, title: "The agent was stopped before it finished", line: (files ?? "Its window was closed") + ".", buttons: end.files == 0 ? [] : [folder]) }
        let line = [files.map { $0 + "." }, end.said].compactMap { $0 }.joined(separator: " ")
        let open = Button(title: "Open chat", act: .chat), see = Button(title: "See changes", act: .agents)
        func main(_ b: Button) -> Button { var b = b; b.isMain = true; return b }
        if end.files == 0 { return .init(kind: .unchanged, title: "The agent changed nothing", line: end.said ?? "It gave no reason.", buttons: chat == nil ? [] : [main(open)]) }
        return .init(kind: .finished, title: end.pushed ? "The agent finished, and its work is pushed" : "The agent finished, not pushed", line: line.isEmpty ? "What it changed could not be read." : line,
                     buttons: chat == nil ? [main(folder)] : [main(see), open])
    }
}

struct PRDetailAgentLine: View {
    let line: FailureLine
    let act: (FailureLine.Act) -> Void
    @Environment(\.dkSmall) private var small

    static func help(_ act: FailureLine.Act) -> String {
        switch act {
        case .agents: "Opens the Agents tab with this chat"
        case .chat: "Brings its terminal window to the front"
        case .terminal: "Brings Terminal to the front"
        case .folder: "Opens the folder it worked in"
        }
    }

    static func height(_ small: Bool) -> CGFloat { small ? 34 : 40 }

    var body: some View {
        HStack(spacing: small ? 9 : 11) {
            mark.frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: small ? 0 : 1) {
                Text(line.title).font(.page(small ? 12.5 : 13.5, 600)).foregroundStyle(PageInk.strong).lineLimit(1).accessibilityAddTraits(.isHeader)
                Text(line.line).font(.page(small ? 11.5 : 12.5)).foregroundStyle(PageInk.line).lineLimit(1)
            }
            .help(line.title + "\n" + line.line)
            HStack(spacing: 8) {
                ForEach(line.buttons, id: \.title) { b in
                    Button(b.title) { act(b.act) }.buttonStyle(.page(main: b.isMain, small ? 26 : 30)).help(Self.help(b.act)).accessibilityHint(Self.help(b.act))
                }
            }
            .padding(.leading, 6).layoutPriority(1)
        }
        .frame(height: Self.height(small))
        .accessibilityElement(children: .contain).accessibilityLabel("The agent for this failure")
    }

    @ViewBuilder private var mark: some View {
        switch line.kind {
        case .starting, .working, .reading: DashSpinner(size: 16)
        case .terminal, .question, .permission: Image(systemName: "hand.raised.fill").font(.system(size: 16)).foregroundStyle(DK.amber)
        case .finished: Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(DK.green)
        case .unchanged, .failed: Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(DK.red)
        case .closed: Image(systemName: "stop.circle.fill").font(.system(size: 16)).foregroundStyle(DK.ink3)
        }
    }
}
