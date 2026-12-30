import NotchCore
import Foundation

/// What the notch's Usage chip panel shows, as plain values: the session and week meters with their reset
/// words, today's totals, the last days, and the tools by cost. Pure, so the panel is checked without a screen.
public struct UsagePanelModel: Equatable, Sendable {
    public struct Meter: Equatable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        /// 0...100
        public var percent: Double
        public var reset: String
    }
    public struct Bar: Equatable, Sendable, Identifiable {
        public var id: String
        public var label: String
        public var value: Double
    }
    public struct ToolShare: Equatable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        public var cost: Double
        /// 0...1 of the largest, for the bar.
        public var fraction: Double
    }

    public var meters: [Meter] = []
    public var cost = 0.0
    public var tokens = 0
    public var lines = 0
    /// The last days' tokens, oldest first; the last is today.
    public var days: [Bar] = []
    /// Today's tokens per hour, midnight first: 24 bars (empty when the hours are not known).
    public var hours: [Bar] = []
    public var tools: [ToolShare] = []

    public init() {}

    /// "resets in 2 h 10 min" within a day, "resets Thu 9:00 AM" after, "reset" once past, "" when unknown.
    public static func resetText(_ resetsAt: Double?, now: Double, calendar: Calendar = .current) -> String {
        guard let t = resetsAt else { return "" }
        if t <= now { return "reset" }
        if t - now < 86_400 {
            let minutes = Int(((t - now) / 60).rounded(.up))
            let h = minutes / 60, m = minutes % 60
            return "resets in " + (h > 0 ? (m > 0 ? "\(h) h \(m) min" : "\(h) h") : "\(m) min")
        }
        return "resets " + ClockTime.day(t, now: now, calendar: calendar)
    }

    public static func make(five: (percent: Double, resetsAt: Double?)?, week: (percent: Double, resetsAt: Double?)?, now: Double,
                            cost: Double, tokens: Int, lines: Int,
                            tokensByDay: [(day: String, label: String, tokens: Int)], toolCost: [(name: String, cost: Double)],
                            tokensByHour: [Int] = [],
                            calendar: Calendar = .current) -> UsagePanelModel {
        var m = UsagePanelModel()
        if let five { m.meters.append(.init(name: "5-hour limit", percent: five.percent, reset: resetText(five.resetsAt, now: now, calendar: calendar))) }
        if let week { m.meters.append(.init(name: "Weekly limit", percent: week.percent, reset: resetText(week.resetsAt, now: now, calendar: calendar))) }
        m.cost = cost; m.tokens = tokens; m.lines = lines
        m.days = tokensByDay.map { .init(id: $0.day, label: $0.label, value: Double($0.tokens)) }
        m.hours = tokensByHour.enumerated().map { .init(id: String(format: "%02d", $0.offset), label: ClockTime.hour($0.offset), value: Double($0.element)) }
        let top = toolCost.map(\.cost).max() ?? 0
        m.tools = toolCost.filter { $0.cost > 0 }.sorted { $0.cost > $1.cost }.map { .init(name: $0.name, cost: $0.cost, fraction: top > 0 ? $0.cost / top : 0) }
        return m
    }
}
