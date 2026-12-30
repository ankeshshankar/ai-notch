import DashCore
import Foundation

/// The ten checks as the pages read them: All checks, Production, Releases and Today take this one result, so they
/// cannot disagree. Its own object, because the store publishes every second and a page need not redraw for that.
@MainActor
final class LaunchChecksFeed: ObservableObject {
    struct Reading: Equatable {
        /// Worst first; empty until the store judged once.
        var checks: [LaunchCheck] = []
        var changes: [LaunchChange] = []
        /// The last time the dashboard was looked at.
        var since = 0.0
        /// The oldest answer among the ones shown.
        var readAt = 0.0
        /// The owner asked for a new read and it is still going.
        var reading = false
        /// Why launch.json cannot be used: without its limits nothing is judged.
        var problem: String?
    }
    @Published private(set) var last = Reading()

    func take(_ next: Reading) { if next != last { last = next } }
}

extension LaunchCheck {
    /// The server alone: its worst figure, `.grey` while the errors or the reply times are not read. Too few requests
    /// to judge is not a gap: nothing is wrong at night.
    static func server(_ checks: [LaunchCheck]) -> LHue {
        let server = checks.filter(\.id.isServer), worst = server.filter { $0.hue != .grey }.map(\.hue).min() ?? .ok
        if worst < .grey { return worst }
        return server.isEmpty || server.contains { $0.gap != nil } ? .grey : worst
    }
}
