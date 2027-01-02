import Combine
import DashCore

/// "See why": opens the Agents page on its Branches look, at the agent that stands still, or at all of a chat's that look
/// stuck. The page takes the wish once it can be seen (AgentsPage.swift).
@MainActor
final class AgentsAim: ObservableObject {
    static let shared = AgentsAim()

    struct Wish: Equatable {
        var session: String
        /// `BranchRun.chat` for the chat itself; nil: those that look stuck.
        var agent: String?
    }
    @Published private(set) var wish: Wish?
    /// "28 automatic runs" on Today: the list with those runs open.
    @Published private(set) var wantsRuns = false

    static func wish(for stops: [AgentStop]) -> Wish? {
        stops.first.map { Wish(session: $0.session, agent: stops.count == 1 ? $0.agent ?? BranchRun.chat : nil) }
    }
    static func open(_ stops: [AgentStop]) {
        guard let wish = wish(for: stops) else { return }
        shared.wish = wish
        DashboardController.shared.show(pane: .agents)
    }
    static func showRuns() { shared.wantsRuns = true }
    func takeRuns() -> Bool { defer { if wantsRuns { wantsRuns = false } }; return wantsRuns }
    /// The wish, once.
    func take() -> Wish? { defer { if wish != nil { wish = nil } }; return wish }
}
