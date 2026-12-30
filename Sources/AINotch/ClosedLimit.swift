import Foundation
import NotchCore

/// A plan limit's level: 90% and over is an alert, 70% a warning (where its number turns amber).
enum LimitTone: Equatable {
    case calm, warning, alert
    static func of(five: LimitWindow?, week: LimitWindow?) -> LimitTone {
        let top = max(five?.usedPercent ?? 0, week?.usedPercent ?? 0)
        return top >= 90 ? .alert : top >= 70 ? .warning : .calm
    }
}

/// The plan limit beside the closed notch. Off until it is switched on in Setup.
struct ClosedLimit: Equatable {
    var percent: Int
    var tone: LimitTone

    /// The higher of the 5-hour and the weekly use; nil when neither is known.
    static func make(_ limits: ToolLimits?, now: Double) -> ClosedLimit? {
        let shown = shownLimits(limits)
        let five = current(shown?.fiveHour, now: now), week = current(shown?.weekly, now: now)
        guard five != nil || week != nil else { return nil }
        return ClosedLimit(percent: Int(max(five?.usedPercent ?? 0, week?.usedPercent ?? 0).rounded()), tone: LimitTone.of(five: five, week: week))
    }

    /// What was saved: the names of the marks on the closed notch. This is the one that is left; the others are kept as they are.
    static let key = "strip.chips", name = "limit"
    static func isOn(_ saved: [String]?) -> Bool { saved?.contains(name) == true }
    static func saved(_ saved: [String]?, on: Bool) -> [String] { (saved ?? []).filter { $0 != name } + (on ? [name] : []) }

    var text: String { "\(percent)%" }
}
