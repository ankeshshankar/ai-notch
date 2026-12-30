import Foundation

/// The one count of the monitors. Every page counts the same list (builds.json's monitor search) with this, so the
/// Overview and Alerts cannot show two totals, and a monitor without data is neither OK nor firing.
public struct MonitorTally: Equatable, Sendable {
    public var alert = 0, warn = 0, noData = 0, total = 0
    /// Firing or warning: what "not OK" and "open" mean everywhere.
    public var open: Int { alert + warn }
    public var ok: Int { max(0, total - open - noData) }

    /// `total`: the search's own total, when the list is cut at a page.
    public init(statuses: [String], total: Int? = nil) {
        for s in statuses {
            if s == "Alert" { alert += 1 } else if s == "Warn" { warn += 1 } else if s == "No Data" { noData += 1 }
        }
        self.total = max(total ?? 0, statuses.count)
    }

    private var noDataWords: String { noData == 0 ? "" : " \u{00B7} \(noData) \(noData == 1 ? "has" : "have") no data" }
    /// "All 14 monitors OK", "12 of 14 monitors OK · 1 has no data".
    public var line: String {
        if total == 0 { return "No monitors" }
        if ok == total { return total == 1 ? "1 monitor OK" : "All \(total) monitors OK" }
        return "\(ok) of \(total) monitors OK\(noDataWords)"
    }
    /// The Production page's count: "14 · 12 OK · 1 firing · 1 no data".
    public var head: String { "\(total) \u{00B7} \(ok) OK \u{00B7} \(open) firing" + (noData == 0 ? "" : " \u{00B7} \(noData) no data") }
}
