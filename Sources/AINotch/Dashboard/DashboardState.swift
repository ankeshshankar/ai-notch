import AppKit
import SwiftUI

/// The nine panes. Raw values are the `--pane` names of the preview.
enum DashPane: String, CaseIterable, Identifiable, Hashable {
    case prodOverview = "prod-overview", prodAlerts = "prod-alerts", prodShip = "prod-ship"
    case prodApp = "prod-app", prodRelease = "prod-release"
    case workOverview = "work-overview", workPullRequests = "work-prs", workAgents = "work-agents", workUsage = "work-usage"

    var id: String { rawValue }
    var isProd: Bool { Self.prod.contains(self) }
    static let prod: [DashPane] = [.prodOverview, .prodAlerts, .prodShip, .prodApp, .prodRelease]
    static let work: [DashPane] = [.workOverview, .workPullRequests, .workAgents, .workUsage]

    var title: String {
        switch self {
        case .prodOverview, .workOverview: "Overview"
        case .prodAlerts: "Alerts"
        case .prodShip: "Ship"
        case .prodApp: "App"
        case .prodRelease: "Release lens"
        case .workPullRequests: "Pull requests"
        case .workAgents: "Agents"
        case .workUsage: "Usage"
        }
    }

    var symbol: String {
        switch self {
        case .prodOverview, .workOverview: "gauge.with.dots.needle.67percent"
        case .prodAlerts: "bell"
        case .prodShip: "shippingbox"
        case .prodApp: "iphone"
        case .prodRelease: "flag"
        case .workPullRequests: "arrow.triangle.pull"
        case .workAgents: "terminal"
        case .workUsage: "chart.bar"
        }
    }
}

/// The time range the Prod charts and Work usage read.
enum DashRange: String, CaseIterable, Identifiable {
    case hour = "1h", sixHours = "6h", day = "24h", week = "7d"
    var id: String { rawValue }
    var seconds: TimeInterval {
        switch self {
        case .hour: 3600
        case .sixHours: 6 * 3600
        case .day: 86400
        case .week: 7 * 86400
        }
    }
}

extension DashPane {
    /// The panes whose figures follow the time range; the picker is hidden on the others.
    var usesRange: Bool { self != .workAgents && self != .workPullRequests }
}

/// What the dashboard window shows right now. Panes read it from the environment; the menu
/// commands and the toolbar both write it, so each is the other's twin.
@MainActor
final class DashboardState: ObservableObject {
    @Published var pane: DashPane = .prodOverview
    @Published var range: DashRange = .day
    @Published var sidebarVisible = true
    @Published private(set) var refreshedAt = Date()
    @Published private(set) var refreshing = false
    var onRefresh: () -> Void = {}

    /// Always opens on Prod > Overview.
    func reset() { pane = .prodOverview }

    func refresh() {
        onRefresh()
        refreshedAt = Date()
        refreshing = true
        Task { try? await Task.sleep(for: .seconds(1)); self.refreshing = false }
    }

    func focusSearch() { NotificationCenter.default.post(name: .boardFocusSearch, object: nil) }
}

extension ReleaseBoardModel {
    /// Reads every source again.
    func refreshAll() {
        board.refresh(force: true)
        app.refresh()
        rebuild(refreshClock: true)
    }

    /// How many of the sources the dashboard reads answer, out of how many it has.
    var sourceCount: (ok: Int, total: Int) {
        let states = [board.easUpdatesState, board.linearState, board.posthogState, board.releaseState]
        var ok = states.filter { $0 == .ok }.count, total = states.count
        // Datadog is the fifth source: it answers when the sign-in or keys work.
        if let prod { total += 1; if prod.snapshot.access == .ok { ok += 1 } }
        return (ok, total)
    }
}
