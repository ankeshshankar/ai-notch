import Foundation
import NotchCore

/// What a limit's notification says: the tool, whose account, how much is left and when it resets, in the Usage page's words.
public enum LimitWords {
    /// "Codex, Work: 18% left of the week".
    public static func title(_ alert: LimitAlert) -> String {
        [AccountRows.name(alert.account, isOneOfMany: alert.isOneOfMany), alert.windows.first.map(left)].compactMap { $0 }.joined(separator: ": ")
    }

    /// "82% used. Resets Wed 9:30 PM. At this pace it runs out at about Tue 5:10 PM."
    public static func body(_ alert: LimitAlert, now: Double, calendar: Calendar = .current) -> String {
        func clock(_ t: Double) -> String { ClockTime.day(t, now: now, calendar: calendar) }
        guard let first = alert.windows.first else { return "" }
        let others = alert.windows.dropFirst()
        guard !others.isEmpty else {
            return ["\(first.percent)% used.", first.resetsAt.map { "Resets \(clock($0))." },
                    alert.runsOutAt.map { "At this pace it runs out at about \(clock($0))." }].compactMap { $0 }.joined(separator: " ")
        }
        let times = alert.windows.map { $0.resetsAt.map(clock) }
        // They all reset at one time, or none says when.
        if Set(times).count == 1 {
            let reset = times[0].map { " \(alert.windows.count == 2 ? "Both" : "All") reset \($0)." } ?? ""
            return "Also \(list(others.map(left)))." + reset
        }
        return [times[0].map { "Resets \($0)." }, "Also " + list(zip(others, times.dropFirst()).map { left($0) + ($1.map { ", which resets \($0)" } ?? "") }) + "."].compactMap { $0 }.joined(separator: " ")
    }

    private static func left(_ window: AccountWindow) -> String {
        let rest = max(0, 100 - window.percent)
        return (rest == 0 ? "nothing" : "\(rest)%") + " left " + AccountRows.of(window)
    }

    private static func list(_ parts: [String]) -> String {
        guard let last = parts.last, parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + last
    }
}
