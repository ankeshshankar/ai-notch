import NotchCore
import AppKit
import BoardCore
import SwiftUI

/// Today: a street with a house for every agent, and what needs you on the quay in front of it.
struct TodayPage: View {
    let board: ReleaseBoardModel
    @ObservedObject var state: DashboardState
    let query: String
    /// The page in front; the way there goes closer to what stands for it.
    let toward: DashPane
    @StateObject private var model: TodayModel
    @State private var linearBefore = false

    init(board: ReleaseBoardModel, state: DashboardState, query: String, toward: DashPane = .today) {
        self.board = board; self.state = state; self.query = query; self.toward = toward
        _model = StateObject(wrappedValue: TodayModel(board))
    }

    /// It stays under the other pages; it reads only while it is the page in front.
    private var isSeen: Bool { state.visible && state.pane == .today }
    var body: some View {
        TodayStreet(model: model, actions: actions, query: query, offer: offer, linearBefore: linearBefore, toward: toward)
            .onChange(of: query.isEmpty) { model.isSearching = !query.isEmpty }
            .onAppear { model.setVisible(isSeen); if !board.fixture { offer?.check() } }
            .onReceive(board.board.$linearWorkspace) { if linearBefore == $0.isEmpty { linearBefore.toggle() } }
            .onChange(of: isSeen) { model.setVisible(isSeen) }
            .onChange(of: state.refreshedAt) { model.readAgain() }
            .onDisappear { model.setVisible(false) }
    }

    private var offer: LinearOffer? { !board.fixture || LinearAuthModel.previewOffer ? .shared : nil }

    /// The Agents page with the automatic runs open.
    private var automatic: () -> Void { { [weak state] in AgentsAim.showRuns(); state?.tab = .agents } }
    private var actions: TodayActions {
        guard !board.fixture else { return TodayActions(open: { state.tab = $0 }, automatic: automatic) }
        return TodayActions(open: { state.tab = $0 }, automatic: automatic, chat: { [weak model] in model?.goTo($0) }, why: { AgentsAim.open([$0]) }, remind: { Reminders.shared.act($0, $1) }, review: { PRReviewWindowController.shared.openPullRequest(id: $0) },
                            web: { url, source in if let url { SafeLink.open(url, for: source) } }, reload: { [weak state] in state?.refresh() }, hide: { [weak model] in model?.hide($0) }, send: { [weak model] in model?.send($0) }, clear: { [weak board] in board?.query = "" })
    }
}

// MARK: Pictures

extension DashboardPreview {
    /// `today <out.png> [--case failure] [--span day] [--open s2] [--hover s2:b3] [--query text] [--offer]
    /// [--issues kept|none]`: Linear cannot be read, with the last list or with nothing. `[--again reading|done]`: Read again was pressed.
    static func today(_ arguments: [String]) -> AnyView {
        func value(_ name: String) -> String? { DashRender.option(name, arguments) }
        let span: TodaySpan = switch value("--span") { case "four": .four; case "day": .day; default: .hour }
        if arguments.contains("--real") { return AnyView(TodayFrame(model: TodayReal.model(arguments, span: span, open: value("--open")), query: value("--query") ?? "", under: value("--hover")?.split(separator: ":").map(String.init))) }
        let sample = TodayFixture.today(value("--case").flatMap(TodayFixture.Case.init(rawValue:)) ?? .today, span: span)
        var snapshot = sample.snapshot
        switch value("--issues") {
        case "kept": snapshot.issues = TodayFixture.unread(at: sample.now - 90 * 60)
        case "none": snapshot.issues = TodayFixture.unread(at: nil); snapshot.oldIssues = []
        default: break
        }
        let model = TodayModel(snapshot, now: sample.now, span: span, open: value("--open"), again: value("--again") == "reading" ? .reading : value("--again") == "done" ? .done(at: sample.now) : .no)
        let query = value("--query") ?? "", under = value("--hover")?.split(separator: ":").map(String.init)
        return AnyView(TodayFrame(model: model, query: query, under: under, offer: arguments.contains("--offer") ? .sample() : nil))
    }
}

/// The page in the window, as in the pictures.
private struct TodayFrame: View {
    @ObservedObject var model: TodayModel
    let query: String
    let under: [String]?
    var offer: LinearOffer?
    var body: some View {
        DashShell {
            TodayStreet(model: model, actions: TodayActions(), query: query, offer: offer, linearBefore: offer != nil, pointed: under?.joined(separator: ":"))
        } bar: {
            DashBar(pane: .today, counts: DashCounts(needsYou: model.snapshot.needsYou, agents: model.snapshot.lanes.count { $0.isOpen }, pullRequests: 1 + model.snapshot.toReview.count), width: $0,
                    prompt: DashBarWords.prompt(.today), query: .constant(query), pick: { _ in }) { EmptyView() }
        } page: { EmptyView() }
        .environment(\.dkPicture, true)
    }
}
