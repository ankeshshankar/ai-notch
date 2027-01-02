import BoardCore
import DashCore
import Foundation
import NotchCore

/// Where the page's buttons lead: the places the app already has.
struct TodayActions {
    var open: (DashTab) -> Void = { _ in }
    /// The runs a program or another chat started, on the Agents page.
    var automatic: () -> Void = {}
    var chat: (String) -> Void = { _ in }
    /// An agent that looks stuck, on the Agents page.
    var why: (AgentStop) -> Void = { _ in }
    var remind: (ReminderAct, Reminder) -> Void = { _, _ in }
    var review: (String) -> Void = { _ in }
    var web: (URL?, LinkSource) -> Void = { _, _ in }
    var reload: () -> Void = {}
    /// Takes a failure or a stopped agent out of sight until it comes again.
    var hide: (TodayNeed) -> Void = { _ in }
    /// Gives a failure and the end of its log to the chat that works on it.
    var send: (TodayFailure) -> Void = { _ in }
    /// Ends the search.
    var clear: () -> Void = {}
}

/// A prompt in words.
struct TodayAsk {
    let request: ApprovalRequest
    let plain: String?
    init(_ r: ApprovalRequest, plain: String?) { request = r; self.plain = plain }

    var questions: [ApprovalRequest.Question] { request.allQuestions }
    var isPlan: Bool { request.tool == "ExitPlanMode" }
    var title: String {
        if isPlan { return "The plan is ready" }
        if questions.count > 1 { return "\(questions.count) questions" }
        if let q = questions.first { return titleIsQuestion ? q.text : "A question for you" }
        if let server = request.server { return "Use \(ToolNow(id: "", name: request.tool, server: server, since: 0).shortName) from \(server)?" }
        if let plain, !plain.isEmpty { return plain.trimmingCharacters(in: CharacterSet(charactersIn: ".? ")) + "?" }
        let file = request.detail.split(separator: "/").last.map(String.init) ?? request.detail
        switch request.tool {
        case "Bash": return "Run this command?"
        case "Edit", "MultiEdit", "NotebookEdit": return "Change \(file)?"
        case "Write": return "Write \(file)?"
        case "Read": return "Read \(file)?"
        case "WebFetch": return "Open this web page?"
        case "WebSearch": return "Search the web?"
        default: return "Use \(request.tool)?"
        }
    }
    /// One question short enough to stand whole as the card's title; else the text goes under the title.
    var titleIsQuestion: Bool { questions.count == 1 && DKFit.width(questions[0].text, 16, .bold) < 380 }
    /// Such a question with one answer is answered with its own buttons.
    var isShort: Bool { titleIsQuestion && !questions[0].multiSelect && questions[0].options.count <= 4 }
}

extension DKSource { var isSetUp: Bool { if case .off = self { false } else { true } } }
