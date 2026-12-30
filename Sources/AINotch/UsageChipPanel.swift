import Charts
import DashCore
import NotchCore
import SwiftUI

/// The Usage panel in the opened notch: the session and week meters with their reset words, the
/// cost, tokens and lines of the chosen range, the last days as bars (per hour once the ledger keeps hours),
/// and the tools by cost. The numbers come from `UsagePanelModel`.
struct UsageChipPanel: View {
    var usage: UsageSnapshot
    var now: Double
    var claudeLimits: ToolLimits?
    @State private var range = 0
    private static let ranges = ["Today", "30 days", "Lifetime"]

    private var model: UsagePanelModel {
        let sinceDay: String? = range == 0 ? UsageScanner.day(of: now) : range == 1 ? UsageScanner.day(of: now - 29 * 86_400) : nil
        let total = sinceDay.map { usage.total(sinceDay: $0) } ?? usage.allTime
        let lines = usage.lines.filter { entry in sinceDay.map { entry.key >= $0 } ?? true }.values.reduce(0) { sum, repos in sum + repos.values.reduce(0) { $0 + $1.added } }
        let days = (0..<14).reversed().map { back -> (day: String, label: String, tokens: Int) in
            let day = UsageScanner.day(of: now - Double(back) * 86_400)
            return (day, String(day.suffix(2)), usage.byDay[day]?.total ?? 0)
        }
        var byTool: [String: Double] = [:]
        for (source, tally) in usage.breakdown(sinceDay: sinceDay).bySource {
            let name = UsagePanel.sourceName(source)
            byTool[name.components(separatedBy: " \u{00B7} ").first ?? name, default: 0] += tally.cost
        }
        let five = current(claudeLimits?.fiveHour, now: now), week = current(claudeLimits?.weekly, now: now)
        return UsagePanelModel.make(five: five.map { ($0.usedPercent, $0.resetsAt) }, week: week.map { ($0.usedPercent, $0.resetsAt) }, now: now,
                                    cost: total.cost, tokens: total.total, lines: lines, tokensByDay: days, toolCost: byTool.map { ($0.key, $0.value) },
                                    tokensByHour: UsageBuckets.hours(of: UsageScanner.day(of: now), in: usage.byHour).map(\.total))
    }

    var body: some View {
        let m = model
        VStack(alignment: .leading, spacing: 16) {
            if !m.meters.isEmpty {
                VStack(alignment: .leading, spacing: 8) { ForEach(m.meters) { meter($0) } }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(money(m.cost)).font(Typo.figureLarge(.semibold, digits: true)).foregroundStyle(Palette.ink)
                Text(range == 0 ? "today" : range == 1 ? "30 days" : "lifetime").font(Typo.subtitle()).foregroundStyle(Palette.ink3)
                Text("\(compactTokens(m.tokens)) tokens \u{00B7} +\(m.lines.formatted()) lines").font(Typo.subtitle(digits: true)).foregroundStyle(Palette.ink3).padding(.leading, 8)
                if usage.isScanning { Text("counting\u{2026}").font(Typo.body()).foregroundStyle(Palette.ink3) }
                Spacer(minLength: 8)
                NotchSegments(options: Array(Self.ranges.indices), chosen: range, name: { Self.ranges[$0] }, spoken: { "Range \(Self.ranges[$0])" }, pick: { range = $0 })
            }
            if range == 0, !m.hours.isEmpty { hourChart(m) } else { dayChart(m) }
            VStack(spacing: 0) {
                ForEach(m.tools) { tool in
                    HStack(spacing: 12) {
                        Text(tool.name).font(Typo.subtitle()).foregroundStyle(Palette.ink).frame(width: 130, alignment: .leading)
                        NotchBar(part: tool.fraction, color: NotchInk().ink3)
                        Text(money(tool.cost)).font(Typo.subtitle(.medium, digits: true)).foregroundStyle(Palette.ink).frame(width: 70, alignment: .trailing)
                    }
                    .frame(height: 24)
                }
            }
        }
    }

    private func dayChart(_ m: UsagePanelModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelTitle(text: "Last 14 days")
            Chart(Array(m.days.enumerated()), id: \.offset) { i, bar in
                BarMark(x: .value("Day", i), y: .value("Tokens", bar.value / 1e6), width: .fixed(22))
                    .foregroundStyle(i == m.days.count - 1 ? Palette.ink : Color.white.opacity(0.24)).cornerRadius(2)
            }
            .chartXAxis {
                AxisMarks(values: [0, 4, 8, 13]) { v in
                    AxisValueLabel { if let i = v.as(Int.self), m.days.indices.contains(i) { Text(m.days[i].label) } }.foregroundStyle(Color.white.opacity(0.5))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { v in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.1))
                    AxisValueLabel { if let d = v.as(Double.self) { Text(compactTokens(Int(d * 1e6))) } }.foregroundStyle(Color.white.opacity(0.5))
                }
            }
            .frame(height: 120)
            .accessibilityLabel("Tokens per day, last 14 days")
        }
    }

    /// Today by hour (the Today range): 24 bars, the current hour white.
    private func hourChart(_ m: UsagePanelModel) -> some View {
        let thisHour = Calendar.current.component(.hour, from: Date(timeIntervalSince1970: now))
        return VStack(alignment: .leading, spacing: 14) {
            PanelTitle(text: "Today by hour")
            Chart(Array(m.hours.enumerated()), id: \.offset) { i, bar in
                BarMark(x: .value("Hour", i), y: .value("Tokens", bar.value / 1e6), width: .fixed(14))
                    .foregroundStyle(i == thisHour ? Palette.ink : Color.white.opacity(0.24)).cornerRadius(2)
            }
            .chartXScale(domain: -0.5...23.5)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18]) { v in
                    AxisValueLabel { if let i = v.as(Int.self) { Text(ClockTime.hour(i)) } }.foregroundStyle(Color.white.opacity(0.5))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { v in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.1))
                    AxisValueLabel { if let d = v.as(Double.self) { Text(compactTokens(Int(d * 1e6))) } }.foregroundStyle(Color.white.opacity(0.5))
                }
            }
            .frame(height: 120)
            .accessibilityLabel("Tokens per hour today")
        }
    }

    private func meter(_ meter: UsagePanelModel.Meter) -> some View {
        HStack(spacing: 12) {
            Text(meter.name).font(Typo.subtitle()).foregroundStyle(Palette.ink).frame(width: 130, alignment: .leading)
            NotchBar(part: meter.percent / 100, color: limitColor(meter.percent))
            Text("\(Int(meter.percent.rounded()))%").font(Typo.subtitle(.medium, digits: true)).foregroundStyle(Palette.ink).frame(width: 40, alignment: .trailing)
            Text(meter.reset).font(Typo.body(digits: true)).foregroundStyle(Palette.ink3).frame(width: 150, alignment: .leading)
        }
    }
}
