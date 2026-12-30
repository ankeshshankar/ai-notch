import Foundation

/// Which limit alerts were sent, so each window tells each mark once. An alert's id is "<window>-<mark>-<reset minute>".
/// Claude reports the same window's reset a little earlier or later from one reading to the next, so two resets within
/// half an hour are one window: the 5-hour windows are 5 hours apart, the weekly ones a week.
public enum LimitMarks {
    static let sameWindowMinutes = 30

    /// The id to post and keep, or nil when this window was told this mark already.
    public static func fresh(window: String, mark: Int, resetsAt: Double?, at: Double, sent: [String]) -> String? {
        let start = "\(window)-\(mark)-"
        guard let resetsAt else {
            // No reset known: once a day.
            let id = start + String(Int(at / 86400))
            return sent.contains(id) ? nil : id
        }
        let minute = Int(resetsAt / 60)
        let told = sent.contains { $0.hasPrefix(start) && Int($0.dropFirst(start.count)).map { abs($0 - minute) <= sameWindowMinutes } == true }
        return told ? nil : start + String(minute)
    }
}
