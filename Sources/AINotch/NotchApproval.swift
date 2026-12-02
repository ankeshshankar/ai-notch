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
    /// In the queue its row already names the chat and the time; the card then keeps to the ask and the answers.
    var inQueue = false
    /// Off for a moment after the card appears: a click meant for the card before it is ignored.
    @State private var isArmed = false
    /// For a question form: the labels picked so far, by question.
    @State private var picked: [Int: Set<String>] = [:]

    var body: some View {
        let request = item.request
        VStack(alignment: .leading, spacing: 7) {
            // Which chat asks: the row above may be scrolled past, or another chat's.
            if !inQueue { HStack(spacing: 4) {
                Image(systemName: "bubble.left.fill").font(Typo.micro()).decorative()
                Text(chat).font(Typo.label(.medium)).lineLimit(1).truncationMode(.tail)
            }
            .foregroundStyle(Palette.ink2)
            .help(chat) }
            if !inQueue || isPlan || !questions.isEmpty { HStack(spacing: 6) {
                Text(title).font(Typo.body(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                if let type = request.agentType {
                    Text(type).font(Typo.label(.medium)).foregroundStyle(Palette.ink3).lineLimit(1).fixedSize()
                }
                Spacer(minLength: 4)
                if more > 0 { Text("+\(more) more").font(Typo.label()).foregroundStyle(Palette.ink3) }
                InfoMark(text: note)
            } }
            if isOneClickQuestion, let question = questions.first {
                Text(question.text).font(Typo.body()).foregroundStyle(Palette.ink.opacity(0.85))
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            } else if !questions.isEmpty {
                EmptyView()
            } else if !request.detail.isEmpty, request.detail != request.tool {
                Text(commandText)
                    .font(Typo.label(mono: true)).foregroundStyle(Palette.ink.opacity(0.8))
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 7).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.inset))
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
                    .buttonStyle(NotchGlass()).controlSize(.small)
                    .disabled(!isArmed)
                    .opacity(isArmed ? 1 : 0.55)
                }
            } else {
            HStack(spacing: 8) {
                answer(isPlan ? "Keep planning" : "Deny", .deny, prominent: false)
                answer(isPlan ? "Approve plan" : "Allow once", .allow, prominent: true)
                if !request.sessionRules.isEmpty, request.askRule == nil {
                    answer(isPlan ? "Approve, accept edits" : "Allow for this session", .allowSession, prominent: false)
                        .help((isPlan ? "Approve, and for this session: " : "Until this session ends: ") + request.sessionRules.joined(separator: ", "))
                }
                Spacer(minLength: 4)
                // Never an "always": the most it can do is last until the session ends.
                Text("never \u{201C}always\u{201D}").font(Typo.label()).foregroundStyle(Palette.ink3)
                if inQueue && questions.isEmpty && !isPlan { InfoMark(text: note) }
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
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        if questions.count > 1 {
                            Text("\(index + 1)").font(Typo.caption(.bold)).foregroundStyle(Palette.ink2)
                                .frame(width: 14, height: 14).background(Circle().fill(Palette.chip))
                        }
                        if let header = question.header, !header.isEmpty {
                            Text(header).font(Typo.label(.semibold)).foregroundStyle(Palette.ink2).lineLimit(1)
                        }
                        if question.multiSelect {
                            Text("pick any").font(Typo.caption()).foregroundStyle(Palette.ink3)
                        }
                        Spacer(minLength: 0)
                        if !(picked[index] ?? []).isEmpty {
                            Image(systemName: "checkmark.circle.fill").font(Typo.caption()).foregroundStyle(Palette.done).decorative()
                        }
                    }
                    Text(question.text).font(Typo.body()).foregroundStyle(Palette.ink.opacity(0.85))
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    FlowOptions(options: question.options) { option in
                        let isOn = picked[index]?.contains(option) == true
                        Button { toggle(option, in: index, multi: question.multiSelect) } label: {
                            HStack(spacing: 4) {
                                if isOn { Image(systemName: "checkmark").font(Typo.micro(.bold)).decorative() }
                                Text(option).lineLimit(1)
                            }
                        }
                        .buttonStyle(NotchGlass(prominent: isOn)).controlSize(.small)
                        .ax(option, selected: isOn)
                    }
                }
            }
            HStack(spacing: 6) {
                let done = questions.indices.filter { !(picked[$0] ?? []).isEmpty }.count
                Text("\(done) of \(questions.count) answered").font(Typo.label()).foregroundStyle(Palette.ink3)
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

    private var note: String {
        if isPlan {
            return "Claude finished planning. The editor shows this too; whichever you answer first counts. Keep planning sends it back to plan mode to revise."
        }
        if isOneClickQuestion {
            return "The editor shows this question too; whichever you answer first counts. Pick an option to answer; for anything else, answer in the editor."
        }
        if !questions.isEmpty {
            return "The editor shows these questions too; whichever you answer first counts. Pick an answer for each question, then Submit. A typed answer (Other) can only be given in the editor."
        }
        let base = "The editor shows this prompt too; whichever you answer first counts. Allow once runs this call only."
        if let rule = item.request.askRule {
            return base + " Your ask rule \(rule) covers it, so it needs your approval every time: no Allow for session."
        }
        if item.request.sessionRules.isEmpty {
            return base + " Claude Code suggested no rule for it, so there is no Allow for session."
        }
        return base + " Allow for session adds what Claude Code suggested, until the session ends; nothing is saved to settings. There is no always-allow here."
    }

    private func answer(_ label: String, _ decision: ApprovalDecision, prominent: Bool) -> some View {
        Button {
            center.answer(item.id, decision)
        } label: {
            Text(label).lineLimit(1)
        }
        .buttonStyle(NotchGlass(prominent: prominent)).controlSize(.regular)
        .disabled(!isArmed)
        .opacity(isArmed ? 1 : 0.55)
    }
}


extension NotchApprovalCard {
    /// The command line: in the queue the tool's name leads in the quiet ink, then the detail.
    fileprivate var commandText: AttributedString {
        guard inQueue else { return AttributedString(item.request.detail) }
        var tool = AttributedString(item.request.tool + "  ")
        tool.foregroundColor = Palette.ink3
        return tool + AttributedString(item.request.detail)
    }
}
