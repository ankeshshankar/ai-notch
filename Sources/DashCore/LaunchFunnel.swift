import Foundation

/// The login funnel as PostHog counts it: per person and in order. A step counts only the people who also did every
/// step before it. Counting each event on its own let people who were already signed in fill the last step (300%).
public enum LaunchFunnel {
    private static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'") + "'" }

    /// One row: the app's events in the last `hours`, then the people who reached each step. `person_id`, because the
    /// distinct id changes at login.
    public static func query(steps: [String], lib: String, hours: Int = 24) -> String {
        let from = "FROM events WHERE timestamp > now() - INTERVAL \(hours) HOUR AND properties.$lib = \(quoted(lib))"
        guard !steps.isEmpty else { return "SELECT count() \(from)" }
        let conditions = steps.map { "event = \(quoted($0))" }.joined(separator: ", ")
        let counts = (1...steps.count).map { "countIf(level >= \($0))" }.joined(separator: ", ")
        return "SELECT sum(n), \(counts) FROM (SELECT person_id, count() AS n, windowFunnel(\(hours * 3600))(toDateTime(timestamp), \(conditions)) AS level \(from) GROUP BY person_id)"
    }

    /// No step above the one before it, whatever the answer said.
    public static func ordered(_ counts: [Int]) -> [Int] {
        var last = Int.max
        return counts.map { last = min(last, max(0, $0)); return last }
    }
}
