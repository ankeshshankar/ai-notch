import AppKit
import SwiftUI

/// The tabs along the top of the window, in order (Command-1 to Command-7).
enum DashTab: String, CaseIterable, Identifiable, Hashable {
    case today, agents, pullRequests, releases, production, issues, usage
    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: "Today"
        case .agents: "Agents"
        case .pullRequests: "Pull requests"
        case .releases: "Releases"
        case .production: "Production"
        case .issues: "Issues"
        case .usage: "Usage"
        }
    }
    /// The pages a tab holds; the first is the one it opens on.
    var panes: [DashPane] {
        switch self {
        case .today: [.today]
        case .agents: [.agents]
        case .pullRequests: [.pullRequests]
        case .releases: [.builds, .health]
        case .production: [.production]
        case .issues: [.linear]
        case .usage: [.usage]
        }
    }
}

/// One page of the window. `rawValue` is its name on the command line (`--show-dashboard <name>`, `--pane <name>`);
/// `init(rawValue:)` also takes every earlier name and every tab's name, so old links open the right tab.
enum DashPane: RawRepresentable, CaseIterable, Identifiable, Hashable {
    case today, agents, pullRequests, builds, health, production, linear, usage

    var rawValue: String {
        switch self {
        case .today: "today"
        case .agents: "agents"
        case .pullRequests: "prs"
        case .builds: "builds"
        case .health: "health"
        case .production: "production"
        case .linear: "linear"
        case .usage: "usage"
        }
    }

    init?(rawValue: String) {
        let name = rawValue.lowercased()
        if let pane = Self.allCases.first(where: { $0.rawValue == name }) { self = pane; return }
        switch name {
        case "overview", "launch": self = .today            // the pages the window opened on before
        case "pullrequests", "pull-requests", "pull requests": self = .pullRequests
        case "releases": self = .builds
        case "alerts", "app", "prod": self = .production
        case "issues": self = .linear
        default: return nil
        }
    }

    var id: String { rawValue }
    var tab: DashTab { DashTab.allCases.first { $0.panes.contains(self) } ?? .today }

    /// The page's name inside its tab.
    var title: String {
        switch self {
        case .today: "Today"
        case .agents: "Agents"
        case .usage: "Usage"
        case .pullRequests: "Pull requests"
        case .linear: "Linear"
        case .builds: "Releases"
        case .health: "All checks"
        case .production: "Production"
        }
    }
}

/// The time range the Production page is shown over. Its picker offers the last three; the menu has them all.
enum DashRange: String, CaseIterable, Identifiable {
    case hour = "1h", sixHours = "6h", day = "24h", week = "7d", month = "30d"
    var id: String { rawValue }
    var seconds: TimeInterval {
        switch self {
        case .hour: 3600
        case .sixHours: 6 * 3600
        case .day: 86400
        case .week: 7 * 86400
        case .month: 30 * 86400
        }
    }
    /// The same range as the Datadog reads name it.
    var prodRange: ProdRange {
        switch self { case .hour: .hour; case .sixHours: .sixHours; case .day: .day; case .week: .week; case .month: .month }
    }
}

/// Display text for a time that has passed: "just now", "21 min ago", "2 h ago", "3 d ago".
func dashAgo(_ time: Double, now: Double) -> String {
    let s = max(0, now - time)
    if s < 60 { return "just now" }
    if s < 3600 { return "\(Int(s / 60)) min ago" }
    if s < 86_400 { return "\(Int(s / 3600)) h ago" }
    return "\(Int(s / 86_400)) d ago"
}

extension DashPane {
    /// The page whose figures follow the time range; the menu hides it on the others.
    var usesRange: Bool { self == .production }
}

/// What the dashboard window shows right now. Pages read it from the environment; the menu
/// commands and the top bar both write it, so each is the other's twin.
@MainActor
final class DashboardState: ObservableObject {
    @Published var pane: DashPane = .today {
        didSet {
            lastPane[pane.tab] = pane
            if pane != oldValue { onPane(pane) }
        }
    }
    @Published var range: DashRange = .day
    /// The window can be seen. Hidden, covered or minimised, a page stops its clock and its reads.
    @Published var visible = false
    /// The page each tab was left on.
    private var lastPane: [DashTab: DashPane] = [:]
    var tab: DashTab {
        get { pane.tab }
        set { if newValue != pane.tab { pane = lastPane[newValue] ?? newValue.panes[0] } }
    }
    @Published private(set) var refreshedAt = Date()
    /// Sessions whose list of agents is open past the first ones (the Agents page).
    @Published private(set) var expandedSessions: Set<String> = []
    var onRefresh: () -> Void = {}
    /// Another page was turned to.
    var onPane: (DashPane) -> Void = { _ in }

    func toggleExpanded(_ id: String) {
        if !expandedSessions.insert(id).inserted { expandedSessions.remove(id) }
    }

    /// The chat another page asked the Agents page to select; that page takes it.
    @Published var chatToShow: String?
    func showChat(_ id: String) { chatToShow = id; tab = .agents }

    /// Always opens on Today, and every tab on its first page.
    func reset() { lastPane = [:]; pane = .today }

    func refresh() {
        refreshedAt = Date()
        onRefresh()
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
}
