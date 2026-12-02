import Foundation

/// Which Claude Code session is a pull-request review's own process. A review runs as a headless `claude`
/// that the app started and tracks by pid; its hooks fill a session state like any other, which the notch must
/// list under Reviewing only. The session names the process it belongs to (`pid`), which is the review's
/// process or one of its descendants: matched on that, never on the entrypoint, so other SDK sessions stay.
public enum ReviewSessionMatch {
    /// True when `pid`, or one of its next `depth` parents, is a pid the app started for a review.
    public static func isReview(pid: Int32?, livePIDs: Set<Int32>, depth: Int = 4, parent: (Int32) -> Int32?) -> Bool {
        guard let pid, pid > 1, !livePIDs.isEmpty else { return false }
        var at = pid
        for _ in 0...depth {
            if livePIDs.contains(at) { return true }
            guard let up = parent(at), up > 1, up != at else { return false }
            at = up
        }
        return false
    }
}
