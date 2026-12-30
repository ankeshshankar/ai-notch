import SwiftUI

/// How long ago, in the few words a page has room for.
enum PageAge {
    /// "Now", "4 min", "2 h", "3 d": the right edge of a row.
    static func short(_ seconds: Double) -> String {
        if seconds < 60 { return "Now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min" }
        if seconds < 86_400 { return "\(Int(seconds / 3600)) h" }
        return "\(Int(seconds / 86_400)) d"
    }
    /// "just now", "4 min ago".
    static func ago(_ seconds: Double) -> String { seconds < 60 ? "just now" : short(seconds) + " ago" }
    /// "1 file", "3 files".
    static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? one + "s")" }
}
