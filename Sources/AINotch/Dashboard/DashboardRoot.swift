import SwiftUI
import BoardCore
import AppKit
import BoardCore

/// The dashboard window's content: a sidebar (Prod, Work), the pane, a toolbar (time range,
/// refresh, search) and a "Sources N of N" footer. Dark only. Every toolbar item is also a menu
/// command (DashboardMenu).
struct DashboardRoot: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @ObservedObject var state: DashboardState
    @FocusState private var searchFocus: Bool
    @State private var width: CGFloat = 2000

    private func foldSidebarIfNarrow() {
        if state.pane == .workPullRequests, width < 1300, state.sidebarVisible { state.sidebarVisible = false }
    }

    var body: some View {
        ZStack {
            NavigationSplitView(columnVisibility: columns) {
                sidebar
            } detail: {
                DashPaneHost(model: model, board: board, pane: state.pane)
                    .id(state.pane)
                    .navigationTitle(title)
                    .navigationSubtitle(subtitle)
            }
            .toolbar { toolbar }
            .searchable(text: $model.query, placement: .toolbar, prompt: state.pane == .workPullRequests ? "Search pull requests" : "Search")
            .searchFocused($searchFocus)
            .onReceive(NotificationCenter.default.publisher(for: .boardFocusSearch)) { _ in searchFocus = true }
            // Pull requests has its own list column: in a narrow window the sidebar steps aside so both fit.
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0; foldSidebarIfNarrow() }
            .onChange(of: state.pane) { foldSidebarIfNarrow() }
            if let pending = board.pending {
                Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { if pending.phase != .sending { board.cancelPending() } }
                ConfirmSheet(board: board, pending: pending).transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
        .animation(.dashSnappy, value: board.pending)
        .environmentObject(state)
        .preferredColorScheme(.dark)
        .frame(minWidth: 980, minHeight: 620)
    }

    private var columns: Binding<NavigationSplitViewVisibility> {
        Binding(get: { state.sidebarVisible ? .all : .detailOnly }, set: { state.sidebarVisible = $0 != .detailOnly })
    }

    private var sidebar: some View {
        List(selection: $state.pane) {
            Section("Prod") { ForEach(DashPane.prod) { Label($0.title, systemImage: $0.symbol).tag($0) } }
            Section("Work") { ForEach(DashPane.work) { pane in
                if pane == .workPullRequests, needMe > 0 {
                    Label(pane.title, systemImage: pane.symbol).badge(needMe).tag(pane)
                } else {
                    Label(pane.title, systemImage: pane.symbol).tag(pane)
                }
            } }
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 260)
        .safeAreaInset(edge: .bottom) { footer }
    }

    /// Pull requests, from the PR lane (the fixture's own in a preview).
    private var prs: DashPRSummary {
        model.fixture ? DashPRData.fixture() : DashPRData.live(reviews: model.reviews, now: model.now)
    }
    private var needMe: Int { prs.needMe }
    private var title: String { state.pane.isProd ? "Production" : state.pane == .workPullRequests ? "Pull requests" : "Work" }
    private var subtitle: String {
        if state.pane.isProd { return "\(AppBrand.current.lowercased) \u{00B7} live" }
        if state.pane == .workPullRequests { let p = prs; return "\(p.total) open \u{00B7} \(p.needMe) need you" }
        return "you"
    }

    private var footer: some View {
        let sources = model.sourceCount
        return HStack {
            StatusLabel(sources.ok == sources.total ? .ok : .warn, "Sources \(sources.ok) of \(sources.total)")
                .font(.caption).num()
                .help("How many of the places the dashboard reads (EAS, Linear, PostHog, Datadog, the release lens) answer.")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Sidebar", systemImage: "sidebar.leading") { state.sidebarVisible.toggle() }
                .help("Show or hide the sidebar (\u{2303}\u{2318}S)")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if state.pane == .workPullRequests {
                Button("Review a branch", systemImage: "arrow.triangle.branch") { Task { @MainActor in startBranchReview() } }
                    .help("Review a branch (\u{2318}\u{21E7}B)")
                Button("Switch pull request", systemImage: "list.bullet.rectangle") { Task { @MainActor in showCompactPicker() } }
                    .help("Switch pull request (\u{2318}K)")
            }
            if state.pane.usesRange {
                Picker("Range", selection: $state.range) {
                    ForEach(DashRange.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Time range for the charts")
            }
            Text("Updated \(state.refreshedAt, style: .relative) ago").font(.callout).foregroundStyle(.secondary).num()
            Button("Refresh", systemImage: "arrow.clockwise") { state.refresh() }
                .symbolEffect(.rotate, value: state.refreshedAt)
                .help("Read every source again (\u{2318}R)")
            Menu("Open in", systemImage: "arrow.up.forward.app") {
                ForEach(DashboardLinks.items) { item in Button(item.title) { DashboardLinks.open(item) } }
            }
            .help("Open the source in your browser")
        }
    }
}

/// Picks the pane for a sidebar row. Each pane is its own file and root view.
struct DashPaneHost: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    let pane: DashPane

    var body: some View {
        switch pane {
        case .prodOverview: ProdOverviewPane(model: model, board: board)
        case .prodAlerts: ProdAlertsPane(model: model, board: board)
        case .prodShip: ProdShipPane(model: model, board: board)
        case .prodApp: ProdAppPane(model: model, board: board)
        case .prodRelease: ProdReleasePane(model: model, board: board)
        case .workOverview: WorkOverviewPane(model: model, board: board)
        case .workPullRequests: WorkPullRequestsPane(model: model, board: board)
        case .workAgents: WorkAgentsPane(model: model, board: board)
        case .workUsage: WorkUsagePane(model: model, board: board)
        }
    }
}
