import Foundation

/// How often each panel of the notch and each page of the dashboard was opened, per day: a number beside a fixed name,
/// nothing else. It stays on this Mac, in `~/.claude/notch/opens.json`, and is there to see which ones are used at all.
public struct OpenCounts: Equatable, Sendable {
    /// Day ("2026-12-31") → name ("panel Agents", "page today") → times opened.
    public private(set) var days: [String: [String: Int]]
    /// The days kept; older ones are dropped.
    public static let kept = 180

    public init(days: [String: [String: Int]] = [:]) { self.days = days }
    /// A file that cannot be read counts as none.
    public init(data: Data?) { days = data.flatMap { try? JSONDecoder().decode([String: [String: Int]].self, from: $0) } ?? [:] }

    public mutating func add(_ name: String, day: String) {
        days[day, default: [:]][name, default: 0] += 1
        for old in days.keys.sorted().dropLast(Self.kept) { days[old] = nil }
    }

    public var data: Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(days)
    }
}
