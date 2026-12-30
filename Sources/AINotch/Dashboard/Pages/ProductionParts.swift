import NotchCore
import BoardCore
import DashCore
import SwiftUI

// Parts of the Production page that the kit does not have; the Usage page uses the names too.

/// A name from outside: a folder, a service, a chat. Like `DKWords`, but it is also cut at a hyphen, a dot or a slash, as
/// "store-notification-service" has no spaces. Such a name loses parts from its middle, as its end tells it apart.
struct ProductionName: View {
    let text: String
    init(_ text: String) { self.text = text }
    /// The name, then shorter ones, each ending after a whole part; at most 12.
    static func shorter(_ text: String) -> [String] {
        let parts = text.split { !($0.isLetter || $0.isNumber) }, n = parts.count
        guard n > 1 else { return [text] }
        let cut = (1..<n).reversed().map { keep -> String in
            let tail = text.contains(where: \.isWhitespace) ? 0 : keep / 2
            return String(text[..<parts[keep - tail - 1].endIndex]) + "\u{2026}" + (tail > 0 ? String(text[parts[n - tail].startIndex...]) : "")
        }
        // "A…" says nothing: a cut through the middle is better than three letters.
        let step = max(1, Int((Double(cut.count) / 12).rounded(.up)))
        return [text] + cut.enumerated().filter { $0.offset % step == 0 && $0.element.count > 5 }.map(\.element)
    }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(Self.shorter(text).enumerated()), id: \.offset) { Text($0.element).lineLimit(1).fixedSize() }
            Text(text).lineLimit(1).truncationMode(.middle)
        }
        .help(text).accessibilityElement(children: .ignore).accessibilityLabel(text).accessibilityAddTraits(.isStaticText)
        // Before a Spacer beside it, which would take half of the room for itself.
        .layoutPriority(1)
    }
}

/// The words of the errors chart: its numbers, its times, and what it says to VoiceOver.
struct ProductionChartWords {
    let chart: ProductionState.Chart
    private typealias S = ProductionState

    func start(_ i: Int) -> Double { chart.from + (chart.to - chart.from) * Double(i) / Double(max(1, chart.values.count)) }
    func number(_ v: Double) -> String {
        if chart.unit == "%" { return (v == v.rounded() ? "\(Int(v))" : String(format: v < 0.1 ? "%.2f" : "%.1f", v)) + "%" }
        return ProdNumber(label: "", value: v, unit: chart.unit, amber: nil).valueText
    }
    /// A clock for a day; a day for longer.
    func time(_ t: Double, full: Bool = false) -> String {
        let d = Date(timeIntervalSince1970: t), span = chart.to - chart.from
        if span <= 90_000 { return ClockTime.at(t) }
        let day = span <= 700_000 ? d.formatted(.dateTime.weekday(.abbreviated).day()) : d.formatted(.dateTime.day().month(.abbreviated))
        return full ? day + ", " + ClockTime.at(t) : day
    }
    /// "Server errors", without the time that stands beside it.
    var name: String { chart.title.components(separatedBy: ", last ").first ?? chart.title }
    func isOver(_ i: Int) -> Bool { chart.limit.map { chart.values[i] > $0 } ?? false }
    func bar(_ i: Int) -> (title: String, line: String) {
        let v = number(chart.values[i]), what = chart.unit == "%" ? (chart.values[i] == 0 ? "No request failed" : "\(v) of requests failed") : v
        return (what, chart.gaps ? "Some of this time had no numbers, so its time is not exact" : time(start(i), full: true) + (isOver(i) ? ", over the limit of \(number(chart.limit ?? 0))" : ""))
    }
    func release(_ m: ProductionState.Mark) -> String { "\(m.label), \(time(m.at, full: true))" }
    var spoken: String {
        guard let last = chart.values.last, let most = chart.values.max() else { return "No numbers" }
        var out = "Now \(number(last)). Highest \(number(most))."
        if let l = chart.limit { out += " The alert is above \(number(l))." }
        if let m = chart.marks.last { out += " Last release: \(release(m))." }
        return out
    }
}

extension ProductionChartWords: AXChartDescriptorRepresentable {
    func makeChartDescriptor() -> AXChartDescriptor {
        let scale = S.scale(chart.values, limit: chart.limit)
        let x = AXNumericDataAxisDescriptor(title: "Time", range: 0...Double(max(1, chart.values.count - 1)), gridlinePositions: []) { chart.gaps ? "Part \(Int($0) + 1)" : time(start(Int($0)), full: true) }
        let y = AXNumericDataAxisDescriptor(title: chart.title, range: 0...scale.top, gridlinePositions: []) { number($0) }
        return AXChartDescriptor(title: chart.title, summary: spoken, xAxis: x, yAxis: y, series: [
            AXDataSeriesDescriptor(name: chart.title, isContinuous: false, dataPoints: chart.values.enumerated().map { AXDataPoint(x: Double($0.offset), y: $0.element) })])
    }
}

/// A group's monitors, with the state, the limit and the last time each one fired. A click opens it in Datadog.
struct ProductionMonitorCard: View {
    let group: ProductionState.Group
    let now: Double
    let open: (ProdMonitor) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DKHeading(ProductionBoard.shown(group.name), count: group.monitors.count)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(group.monitors, id: \.id) { m in
                        Button { open(m) } label: {
                            HStack(spacing: 9) {
                                DKMark(tone(m), size: 13, symbol: m.status == "Warn" ? "exclamationmark.triangle.fill" : nil)
                                VStack(alignment: .leading, spacing: 2) {
                                    ProductionName(m.name).font(.dk(.row)).foregroundStyle(DK.ink1)
                                    Text(line(m)).font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize()
                                }
                                .layoutPriority(1)
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.forward").font(.system(size: 10, weight: .semibold)).foregroundStyle(DK.ink3).accessibilityHidden(true)
                            }
                            .frame(height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).dkRule()
                        .accessibilityElement(children: .ignore).accessibilityLabel("\(m.name), \(line(m))").accessibilityHint("Opens it in Datadog").accessibilityAddTraits(.isButton)
                    }
                }
            }
            .frame(height: min(320, CGFloat(group.monitors.count) * 45))
        }
        .padding(16).frame(width: 400)
    }

    private func tone(_ m: ProdMonitor) -> DKTone { switch m.status { case "Alert": .failed; case "Warn": .waiting; case "OK": .done; default: .idle } }
    private func line(_ m: ProdMonitor) -> String {
        let state = switch m.status { case "Alert": "Firing"; case "Warn": "Warning"; case "OK": "Fine"; case "No Data": "No data"; default: m.status }
        return [state, ProductionLimit.words(m).map { "limit \($0)" }, m.triggeredAt.map { "last fired \(dashAgo($0, now: now))" }].compactMap { $0 }.joined(separator: ", ")
    }
}

/// What the App pane had besides its versions: people a week and a month, how many come back, crashes, slow screens.
struct ProductionAppCard: View {
    let usage: ProductionState.Usage

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DKHeading("More about the app").padding(.bottom, 8)
            if usage.people.hasData {
                line("People, last 7 days", usage.week.map { $0.formatted() })
                line("People, last 30 days", usage.month.map { $0.formatted() })
                line("Come back", usage.comeBack.map { String(format: "%.0f%%", $0) }, help: "People of the last 24 hours, as a share of the people of the last 30 days")
                line("Starts without a crash, live update", usage.crashPercent.map { String(format: "%.1f%%", 100 - $0) }, help: "From the starts of the app on its newest live update")
                if usage.days.count > 1 { days.frame(height: 62).padding(.vertical, 10).dkRule() }
            }
            DKSourceNote(usage.people, what: "the app's people").padding(.vertical, usage.people.isFresh ? 0 : 6)
            Text("Slowest screens, \(usage.span)").font(.dk(.heading)).foregroundStyle(DK.ink1).padding(.top, 12).padding(.bottom, 4)
            if usage.screens.hasData {
                if usage.slow.isEmpty { Text("No screen was timed.").font(.dk(.rowSub)).foregroundStyle(DK.ink2) }
                ForEach(usage.slow, id: \.route) { line($0.route, String(format: "%.1f s", $0.p90), help: "9 in 10 opens of this screen are faster") }
            }
            DKSourceNote(usage.screens, what: "the screens' times").padding(.top, 4)
        }
        .padding(16).frame(width: 340)
    }

    private func line(_ name: String, _ value: String?, help: String = "") -> some View {
        HStack(spacing: 10) {
            ProductionName(name).font(.dk(.rowSub)).foregroundStyle(DK.ink2)
            Spacer(minLength: 0)
            Text(value ?? "Not known").font(.dk(.heading)).foregroundStyle(value == nil ? DK.ink3 : DK.ink1).fixedSize()
        }
        .frame(height: 30).dkRule().help(help).accessibilityElement(children: .combine)
    }

    private var days: some View {
        let top = Double(usage.days.map(\.users).max() ?? 1)
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(usage.days, id: \.day) { d in
                RoundedRectangle(cornerRadius: 2).fill(DK.ink(d.day == usage.days.last?.day ? 0.9 : 0.42)).frame(height: max(2, 58 * Double(d.users) / max(top, 1)))
                    .help("\(UsageScanner.date(of: d.day).map { $0.formatted(.dateTime.weekday().day().month()) } ?? d.day): \(d.users.formatted()) people")
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .accessibilityElement(children: .ignore).accessibilityLabel("People a day, last \(usage.days.count) days")
        .accessibilityValue(usage.days.map { $0.users.formatted() }.joined(separator: ", "))
    }
}
