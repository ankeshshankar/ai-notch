import NotchCore
import SwiftUI

// What opens over a page from a prompt: all of its text, and the form for its questions. Today and Agents both use them.

/// All of a prompt's text, and the change it makes.
struct PromptWhole: View {
    let request: ApprovalRequest
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if request.tool != "ExitPlanMode" { Text(verbatim: request.detail).font(.dk(.mono)).foregroundStyle(DK.ink1).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                if let lines = request.preview, !lines.isEmpty {
                    AgentsLines(lines: lines.map { .init(kind: $0.kind == .added ? .added : $0.kind == .removed ? .removed : .same, text: $0.text) })
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 540).frame(minHeight: 80, maxHeight: 400)
    }
}

/// Every question of a prompt with its own options; Send works when each has an answer.
struct PromptForm: View {
    let request: ApprovalRequest
    /// What the form says under its last question.
    var note: String?
    let submit: ([[String]]) -> Void
    @State private var picks: [[String]] = []
    @State private var isArmed = false

    var body: some View {
        let questions = request.allQuestions
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(questions.enumerated()), id: \.offset) { i, q in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(q.text).font(.dk(.heading)).foregroundStyle(DK.ink1).fixedSize(horizontal: false, vertical: true)
                            if q.multiSelect { Text("Choose one or more").font(.dk(.rowSub)).foregroundStyle(DK.ink3) }
                            ForEach(q.options, id: \.self) { o in option(o, q, i) }
                        }
                    }
                    if let note { Text(note).font(.dk(.rowSub)).foregroundStyle(DK.ink3) }
                }.padding(16)
            }.scrollBounceBehavior(.basedOnSize)
            Button("Send") { submit(picks) }.buttonStyle(.dk(main: true, height: 32, fill: true))
                .disabled(!isArmed || ApprovalRequest.Question.answers(picks: picks, for: questions) == nil).padding(.horizontal, 16).padding(.bottom, 14)
        }
        .frame(width: 420).frame(maxHeight: 460)
        .onAppear { picks = questions.map { _ in [] }; DispatchQueue.main.asyncAfter(deadline: .now() + ApprovalCenter.armDelay) { isArmed = true } }
    }

    /// What a click on an option makes of the picks: one, or several in the question's own order.
    static func toggled(_ o: String, in picked: [String], of q: ApprovalRequest.Question) -> [String] {
        guard q.multiSelect else { return [o] }
        let next = picked.contains(o) ? picked.filter { $0 != o } : picked + [o]
        return q.options.filter(next.contains)
    }

    private func option(_ o: String, _ q: ApprovalRequest.Question, _ i: Int) -> some View {
        let on = i < picks.count && picks[i].contains(o)
        return Button { if i < picks.count { picks[i] = Self.toggled(o, in: picks[i], of: q) } } label: {
            HStack(spacing: 9) {
                Image(systemName: q.multiSelect ? (on ? "checkmark.square.fill" : "square") : (on ? "largecircle.fill.circle" : "circle")).font(.system(size: 14)).foregroundStyle(on ? DK.blue : DK.ink3)
                Text(o).font(.dk(.body)).foregroundStyle(DK.ink1).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.padding(.horizontal, 10).padding(.vertical, 7).background(on ? DK.hover : DK.raised, in: .rect(cornerRadius: DK.controlRadius, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}
