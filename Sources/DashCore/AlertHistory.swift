import Foundation

public enum AlertHistory {
    /// Monitor states that count as open: every count of open alerts reads this rule.
    public static func isOpen(status: String) -> Bool { status == "Alert" || status == "Warn" }
    /// "29 min", "1 h 5 min", "2 d 3 h".
    public static func duration(_ seconds: Double) -> String {
        let s = max(0, seconds)
        if s < 90 { return "\(Int(s)) s" }
        let minutes = Int((s / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return minutes % 60 == 0 ? "\(hours) h" : "\(hours) h \(minutes % 60) min" }
        let days = hours / 24
        return hours % 24 == 0 ? "\(days) d" : "\(days) d \(hours % 24) h"
    }

    /// The limit a monitor query compares against: the number after the last comparison (`> 800`, `<= 0.5`).
    public static func limit(inQuery query: String) -> String? {
        let pattern = try! NSRegularExpression(pattern: #"(?:>=|<=|>|<)\s*(-?\d+(?:\.\d+)?)\s*$"#)
        let q = query.trimmingCharacters(in: .whitespaces)
        guard let m = pattern.firstMatch(in: q, range: NSRange(q.startIndex..., in: q)), let r = Range(m.range(at: 1), in: q) else { return nil }
        let number = String(q[r])
        if let d = Double(number), d == d.rounded(), abs(d) < 1e15 { return String(Int(d)) }
        return number
    }
}
