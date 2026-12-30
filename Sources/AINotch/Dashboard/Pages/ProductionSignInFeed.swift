import DashCore
import Foundation

/// The sign-in steps for the Production page, from the one PostHog read of `LaunchStore` (launch.json's steps, last 24
/// hours). Its own object, because the store publishes every second and the page need not redraw for that.
@MainActor
final class ProductionSignInFeed: ObservableObject {
    /// Counts older than this are said to be old.
    static let oldAfter = 900.0

    private struct Reading: Equatable { var events: [String] = [], people: [Int]?, at = 0.0, failure: String? }
    @Published private var last = Reading()

    /// What a read of `events` answered. A failed read keeps the last good counts; those of other steps are worthless.
    func take(events: [String], people: [Int]?, failure: String?, now: Double) {
        var next = last.events == events ? last : Reading(events: events)
        if let people { next.people = people; next.at = now; next.failure = nil } else { next.failure = failure ?? "No answer." }
        if next != last { last = next }
    }

    func steps(_ config: Result<LaunchConfig, LaunchConfigError>, now: Double) -> ProductionSignIn {
        switch config {
        case .failure(let why): return ProductionSignIn(problem: "The steps come from launch.json: \(why.text).")
        case .success(let c):
            let r = last.events == c.newApp.funnel ? last : Reading()
            return ProductionSignIn(events: c.newApp.funnel, people: r.people, source: Self.source(at: r.at, failure: r.failure, now: now))
        }
    }

    static func source(at: Double, failure: String?, now: Double) -> DKSource {
        if let failure { return .failed(reason: failure, lastGood: at > 0 ? at : nil) }
        return at == 0 ? .reading : now - at > oldAfter ? .old(at: at) : .fresh
    }
}
