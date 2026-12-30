import SwiftUI
import NotchCore

/// A permission prompt answered from the notch: what the tool will do, and the three answers.
/// The editor shows the same prompt meanwhile; whichever is answered first counts.
struct NotchApprovalCard: View {
    @ObservedObject var center: ApprovalCenter
    var item: ApprovalCenter.Pending
    /// The chat that asks, by its title.
    var chat: String
    var more: Int
    /// The queue's one-row form for a plain tool request: "<project> wants to run <command>", the chat and the
    /// wait under it, the answers on the right. Questions and plans keep the full card.
    var compact: (project: String, waiting: String)?
    /// Off for a moment after the card appears: a click meant for the card before it is ignored.
    @State private var isArmed = false
    /// For a question form: the labels picked so far, by question.
    @State private var picked: [Int: Set<String>] = [:]

    var body: some View {
        if let compact, questions.isEmpty, !isPlan { compactBody(compact) } else { fullBody }
    }

    @ViewBuilder private func compactBody(_ info: (project: String, waiting: String)) -> some View {
        let request = item.request
        let what: String = {
            if request.tool == "Bash", !request.detail.isEmpty { return "run \(request.detail)" }
            if request.detail.isEmpty || request.detail == request.tool { return "use \(title)" }
            return "use \(title): \(request.detail)"
        }()
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "hand.raised.fill").foregroundStyle(Palette.waiting).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(info.project) wants to \(what)").font(Typo.title(.medium)).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                Text([chat, info.waiting].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ") + (more > 0 ? " \u{00B7} +\(more) more" : ""))
                    .font(Typo.subtitle()).foregroundStyle(Palette.ink3).lineLimit(1)
            }
            Spacer(minLength: 8)
            answer("Deny", .deny, prominent: false, size: .small)
            answer("Allow once", .allow, prominent: true, size: .small)
            if !request.sessionRules.isEmpty, request.askRule == nil {
                Menu {
                    Button("Allow for this chat") { center.answer(item.id, .allowSession) }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).buttonStyle(NotchGlass()).controlSize(.small).menuIndicator(.hidden).fixedSize()
                    .disabled(!isArmed).opacity(isArmed ? 1 : 0.55)
                    .help("Until this chat closes: " + request.sessionRules.joined(separator: ", ") + ". There is no always-allow here.")
                    .accessibilityLabel("More answers")
            } else {
                InfoMark(text: note)
            }
        }
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + ApprovalCenter.armDelay) { isArmed = true } }
    }

    private var fullBody: some View {
        let request = item.request
        return VStack(alignment: .leading, spacing: 8) {
            // The row above names the chat and the time, so the card keeps to the ask and the answers.
            if isPlan || !questions.isEmpty { HStack(spacing: 6) {
                Text(title).font(Typo.subtitle(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                if let type = request.agentType {
                    Text(type).font(Typo.body(.medium)).foregroundStyle(Palette.ink3).lineLimit(1).fixedSize()
                }
                Spacer(minLength: 4)
                if more > 0 { Text("+\(more) more").font(Typo.body()).foregroundStyle(Palette.ink3) }
                InfoMark(text: note)
            } }
            if isOneClickQuestion, let question = questions.first {
                Text(question.text).font(Typo.subtitle()).foregroundStyle(Palette.ink)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            } else if !questions.isEmpty {
                EmptyView()
            } else if !request.detail.isEmpty, request.detail != request.tool {
                Text(commandText)
                    .font(Typo.body(mono: true)).foregroundStyle(Palette.ink)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(NotchInk().raised, in: .rect(cornerRadius: NotchSize.control, style: .continuous))
            }
            if questions.isEmpty, let preview = request.preview, !preview.isEmpty {
                PreviewLines(lines: preview)
            }
            if !questions.isEmpty, !isOneClickQuestion {
                questionForm
            } else if let question = questions.first {
                // One single-select question: each option is its answer.
                FlowOptions(options: question.options) { option in
                    Button { center.answer(item.id, .answer, option: option) } label: {
                        Text(option).lineLimit(1)
                    }
                    .buttonStyle(NotchGlass()).controlSize(.small).help(question.description(of: option) ?? "")
                    .disabled(!isArmed)
                    .opacity(isArmed ? 1 : 0.55)
                }
            } else {
            HStack(spacing: 8) {
                answer(isPlan ? "Keep planning" : "Deny", .deny, prominent: false)
                answer(isPlan ? "Approve plan" : "Allow once", .allow, prominent: true)
                if !request.sessionRules.isEmpty, request.askRule == nil {
                    answer(isPlan ? "Approve, accept edits" : "Allow for this chat", .allowSession, prominent: false)
                        .help((isPlan ? "Approve, and for this chat: " : "Until this chat closes: ") + request.sessionRules.joined(separator: ", "))
                }
                Spacer(minLength: 4)
                // Never an "always": the most it can do is last until the session ends.
                Text("never \u{201C}always\u{201D}").font(Typo.body()).foregroundStyle(Palette.ink3)
                if questions.isEmpty && !isPlan { InfoMark(text: note) }
            }
            }
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + ApprovalCenter.armDelay) { isArmed = true }
        }
    }

    private var isPlan: Bool { item.request.tool == "ExitPlanMode" }
    private var questions: [ApprovalRequest.Question] { item.request.allQuestions }
    /// One question with one pick: its options are buttons that answer at once.
    private var isOneClickQuestion: Bool { questions.count == 1 && !questions[0].multiSelect }

    private var isComplete: Bool { questions.indices.allSatisfy { !(picked[$0] ?? []).isEmpty } }

    /// Several questions, or one that takes several picks: choose for each, then Submit once
    /// every question has an answer.
    private var questionForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        if questions.count > 1 {
                            Text("\(index + 1)").font(Typo.body(.medium, digits: true)).foregroundStyle(Palette.ink3)
                        }
                        if let header = question.header, !header.isEmpty {
                            Text(header).font(Typo.body(.semibold)).foregroundStyle(Palette.ink2).lineLimit(1)
                        }
                        if question.multiSelect {
                            Text("pick any").font(Typo.label()).foregroundStyle(Palette.ink3)
                        }
                        Spacer(minLength: 0)
                        if !(picked[index] ?? []).isEmpty {
                            Image(systemName: "checkmark.circle.fill").font(Typo.label()).foregroundStyle(Palette.done).decorative()
                        }
                    }
                    Text(question.text).font(Typo.subtitle()).foregroundStyle(Palette.ink)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    FlowOptions(options: question.options) { option in
                        let isOn = picked[index]?.contains(option) == true
                        Button { toggle(option, in: index, multi: question.multiSelect) } label: {
                            HStack(spacing: 4) {
                                if isOn { Image(systemName: "checkmark").font(Typo.label(.semibold)).decorative() }
                                Text(option).lineLimit(1)
                            }
                        }
                        .buttonStyle(NotchGlass(prominent: isOn)).controlSize(.small).help(question.description(of: option) ?? "")
                        .ax(option, selected: isOn)
                    }
                }
            }
            HStack(spacing: 6) {
                let done = questions.indices.filter { !(picked[$0] ?? []).isEmpty }.count
                Text("\(done) of \(questions.count) answered").font(Typo.body()).foregroundStyle(Palette.ink3)
                Spacer(minLength: 4)
                let ready = isArmed && isComplete
                Button {
                    center.answerQuestions(item.id, picks: questions.enumerated().map { index, question in
                        question.options.filter { picked[index]?.contains($0) == true }
                    })
                } label: {
                    Text("Submit")
                }
                .buttonStyle(NotchGlass(prominent: true)).controlSize(.small)
                .disabled(!ready)
                .opacity(ready ? 1 : 0.4)
            }
        }
    }

    private func toggle(_ option: String, in index: Int, multi: Bool) {
        var now = picked[index] ?? []
        if multi {
            if now.contains(option) { now.remove(option) } else { now.insert(option) }
        } else {
            now = [option]
        }
        picked[index] = now
    }

    private var title: String {
        let request = item.request
        if isPlan { return "Plan ready" }
        if questions.count > 1 { return "\(questions.count) questions" }
        if let question = questions.first { return question.header ?? "Question" }
        if let server = request.server { return "\(server) · \(ToolNow(id: "", name: request.tool, server: server, since: 0).shortName)" }
        return request.tool
    }

    private var note: String { ApprovalWords.note(item.request) }

    private func answer(_ label: String, _ decision: ApprovalDecision, prominent: Bool, size: ControlSize = .regular) -> some View {
        Button {
            center.answer(item.id, decision)
        } label: {
            Text(label).lineLimit(1)
        }
        .buttonStyle(NotchGlass(prominent: prominent)).controlSize(size)
        .disabled(!isArmed)
        .opacity(isArmed ? 1 : 0.55)
    }
}


extension NotchApprovalCard {
    /// The command line: the tool's name leads in the quiet ink, then the detail.
    fileprivate var commandText: AttributedString {
        var tool = AttributedString(item.request.tool + "  ")
        tool.foregroundColor = Palette.ink3
        return tool + AttributedString(item.request.detail)
    }
}

/// The words around a prompt, shared by the card in the Agents panel and the notch's own page.
enum ApprovalWords {
    /// What the ask is, after the chat's name: "wants to run a command".
    static func wants(_ request: ApprovalRequest) -> String {
        if let server = request.server { return "wants to use \(server)" }
        switch request.tool {
        case "ExitPlanMode": return "has a plan ready"
        case "Bash": return "wants to run a command"
        case "Edit", "MultiEdit", "NotebookEdit": return "wants to edit a file"
        case "Write": return "wants to write a file"
        case "Read": return "wants to read a file"
        case "WebFetch": return "wants to open a web page"
        case "WebSearch": return "wants to search the web"
        default: return "wants to use \(request.tool)"
        }
    }

    /// Why an answer means what it means, for the \u{24D8}.
    static func note(_ request: ApprovalRequest) -> String {
        let questions = request.allQuestions
        if request.tool == "ExitPlanMode" {
            return "Claude finished planning. The editor shows this too; whichever you answer first counts. Keep planning sends it back to plan mode to revise."
        }
        if questions.count == 1 && !questions[0].multiSelect {
            return "The editor shows this question too; whichever you answer first counts. Pick an option to answer; for anything else, answer in the editor."
        }
        if !questions.isEmpty {
            return "The editor shows these questions too; whichever you answer first counts. Pick an answer for each question, then send them. A typed answer (Other) can only be given in the editor."
        }
        let base = "The editor shows this prompt too; whichever you answer first counts. Allow once runs this call only."
        if let rule = request.askRule {
            return base + " Your ask rule \(rule) covers it, so it needs your approval every time: no Allow for this chat."
        }
        if request.sessionRules.isEmpty {
            return base + " Claude Code suggested no rule for it, so there is no Allow for this chat."
        }
        return base + " Allow for this chat adds what Claude Code suggested, until the chat closes; nothing is saved to settings. There is no always-allow here."
    }
}
