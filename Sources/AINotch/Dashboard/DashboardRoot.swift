import AppKit
import BoardCore
import Combine
import DashCore
import SwiftUI

/// The dashboard window's content. It follows the system's light or dark look. Everything around the page is also a menu
/// command (DashboardMenu).
struct DashboardRoot: View {
    let model: ReleaseBoardModel
    let board: ReleaseBoardStore
    @ObservedObject var state: DashboardState

    var body: some View {
        DashShell {
            DashGround(model: model, state: state)
        } bar: {
            DashLiveBar(model: model, state: state, width: $0)
        } page: {
            // Today is the ground under the bar; only the other pages come here.
            DashStage(pane: state.pane) { _ in EmptyView() } page: { pane in
                DashPaneHost(model: model, board: board, state: state, pane: pane)
            }
        }
        .overlay { DashConfirmLayer(board: board) }
        .frame(minWidth: 980, minHeight: 620)
        .environmentObject(state)
    }
}

/// The street of Today, made when it is first shown and kept under the other pages: the way back is as quick as the way there.
private struct DashGround: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var state: DashboardState
    @State private var hasToday = false
    var body: some View {
        let away = state.pane != .today
        ZStack { if hasToday || !away { TodayPage(board: model, state: state, query: away ? "" : model.query, toward: state.pane).accessibilityHidden(away) } }
            .onAppear { if !away { hasToday = true } }
            .onChange(of: state.pane) { if state.pane == .today { hasToday = true } }
    }
}

/// The question before something is sent, over the dimmed window.
private struct DashConfirmLayer: View {
    @ObservedObject var board: ReleaseBoardStore
    var body: some View {
        ZStack {
            if let pending = board.pending {
                Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { if pending.phase != .sending { board.cancelPending() } }.transition(.opacity)
                ConfirmSheet(board: board, pending: pending).transition(.scale(scale: 0.97).combined(with: .opacity))
            }
        }
        .animation(.dashSnappy, value: board.pending)
    }
}

/// The page for a name. Each one is its own file and root view.
struct DashPaneHost: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @ObservedObject var state: DashboardState
    let pane: DashPane

    var body: some View {
        switch pane {
        case .today: TodayPage(board: model, state: state, query: model.query)
        case .health: ChecksPage(model: model, state: state, query: model.query, feed: model.launch.checks)
        case .agents: AgentsPage(model: model, state: state)
        case .pullRequests: PullRequestsPage(model: model, board: board, showChat: { [weak state] in state?.showChat($0) })
        case .linear: IssuesPage(model: model, board: board)
        case .builds: ReleasesPage(model: model, board: board, state: state)
        case .usage: UsagePage(model: model, board: board)
        case .production: ProductionPage(model: model, board: board)
        case .tasks: TasksPage(model: model)
        case .code: CodePage(model: model)
        case .machine: MachinePage(model: model)
        }
    }
}
