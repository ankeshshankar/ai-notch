import NotchCore
import Charts
import SwiftUI

// Parts of the Usage page that the kit does not have.

/// Beside the page's search: whether the page counts money or tokens.
struct UsageMeasureSwitch: View {
    @Binding var measure: UsageMeasure
    var body: some View { DKSegments(label: "Show usage as", items: UsageMeasure.allCases.map { ($0, $0.title) }, selection: $measure, height: 20, pad: 11).frame(height: 24) }
}

/// The kit's heading with a sum of money in the count's place.
struct UsageHeading: View {
    let title: String
    var value: String?
    var note: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.dk(.heading)).foregroundStyle(DK.ink1).fixedSize()
            if let value { Text(value).font(.dk(.count)).foregroundStyle(DK.ink3).fixedSize() }
            Spacer(minLength: 0)
            if let note { DKWords(note).font(.dk(.rowSub)).foregroundStyle(DK.ink3) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel([title, value, note].compactMap { $0 }.joined(separator: ", ")).accessibilityAddTraits(.isHeader)
    }
}

/// A word that can be picked: the picked one stands on a ground.
struct UsageChipStyle: ButtonStyle {
    let isOn: Bool, height: CGFloat
    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }
    private struct Face: View {
        let style: UsageChipStyle, configuration: Configuration
        @State private var isOver = false
        var body: some View {
            configuration.label.foregroundStyle(style.isOn || isOver ? PageInk.strong : PageInk.label).padding(.horizontal, 11).frame(height: style.height)
                .background { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(PageInk.chip).opacity(style.isOn ? 1 : configuration.isPressed ? 0.8 : isOver ? 0.5 : 0) }
                .contentShape(Rectangle()).onHover { isOver = $0 }.animation(.dashSnappy, value: isOver).animation(.dashSnappy, value: style.isOn)
        }
    }
}

/// How dear a row is among its neighbours: a bar without a track.
struct UsageShare: View {
    let share: Double, height: CGFloat, color: Color
    var body: some View {
        GeometryReader { g in RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: share > 0 ? max(3, g.size.width * min(share, 1)) : 0, height: height).frame(height: g.size.height) }.accessibilityHidden(true)
    }
}

/// The words of the picture, made from the model's own.
struct UsageWords {
    let state: UsagePageState
    private var measure: UsageMeasure { state.measure }
    /// What the page counts, and what one window of a house stands for.
    func about(window: Double?) -> (title: String, line: String) {
        let (title, line) = measure == .cost ? ("What the use would cost at the makers\u{2019} prices", "A plan is paid on its own.") : ("Everything the models read and wrote", "Text read again from the cache counts too.")
        guard let window else { return (title, line) }
        let isWhole = measure == .tokens || abs(window - window.rounded()) < 1e-6
        return (title, line + (isWhole ? " A full window is \(measure.sum(window))." : " Two full windows are \(measure.sum(window * 2)).") + (state.span == .year ? "" : " Today\u{2019}s house has a floor for each chat."))
    }

    // MARK: The street

    func day(_ b: UsagePageState.Bar) -> (title: String, line: String) {
        let when = b.full + (state.chart.split == nil || b.weight == 2 ? "" : b.weight == 1 ? ", last 7 days" : ", the 7 days before")
        // With one tool there is nothing to add to its sum.
        let tools = b.tools.count < 2 ? b.tools.first.map { ", all in " + $0.name } ?? "" : "\n" + b.tools.prefix(4).map { "\($0.name) \(measure.words($0.amount))" }.joined(separator: " \u{00B7} ") + (b.tools.count > 4 ? " \u{00B7} \(b.tools.count - 4) more" : "")
        return (b.amount.map { measure.sum($0) + (state.only.map { " in " + $0 } ?? "") } ?? "Nothing on record", when + tools)
    }
    /// "$1,240 the 7 days before", or since when there is a record.
    var before: String {
        if state.unknown != nil { return "" }
        if let sum = state.chart.before.split(separator: ", ", maxSplits: 1).dropFirst().first { return "\(sum) the 7 days before" }
        return state.chart.compare ?? ""
    }
    /// The sum under the houses; the tool's name when what it used is not known.
    var total: String { state.unknown?.tool ?? measure.sum(state.chart.total) }
    /// After the total: which days, and against the ones before.
    var after: String {
        if let gap = state.unknown { return gap.why }
        var out = (state.only.map { "in \($0), " } ?? "") + state.span.words + (state.cursorNote.map { ", " + $0 } ?? "")
        let c = state.chart.compare ?? ""
        if state.isCounting { return out + ", still counting" }
        if state.chart.split == nil { return out + (c.isEmpty ? "" : ", " + c.prefix(1).lowercased() + c.dropFirst()) }
        if c.hasPrefix("The same") { out += ", the same" } else if let than = c.range(of: " than ") { out += ", " + c[..<than.lowerBound] }
        return out
    }
}

/// What the street says to VoiceOver.
struct UsageChartWords: AXChartDescriptorRepresentable {
    let chart: UsagePageState.ChartData
    let measure: UsageMeasure
    private let only: String?, gap: String?
    init(_ s: UsagePageState) { chart = s.chart; measure = s.measure; only = s.only; gap = s.unknown.map { "\($0.tool): \($0.why)" } }
    var title: String { measure.title + ", " + (only ?? "all AI tools") }
    var spoken: String {
        if let gap { return gap }
        let known = chart.bars.filter { $0.amount != nil }
        guard let last = known.last, let most = known.max(by: { $0.amount ?? 0 < $1.amount ?? 0 }) else { return "Nothing on record" }
        return "\(last.full): \(measure.sum(last.amount ?? 0)). Highest: \(most.full), \(measure.sum(most.amount ?? 0))." + (chart.compare.map { " \($0)." } ?? "")
    }
    func makeChartDescriptor() -> AXChartDescriptor {
        let x = AXCategoricalDataAxisDescriptor(title: "Time", categoryOrder: chart.bars.map(\.full))
        let y = AXNumericDataAxisDescriptor(title: measure.title, range: 0...UsagePageState.top(chart.bars.compactMap(\.amount)), gridlinePositions: []) { measure.words($0) }
        return AXChartDescriptor(title: title, summary: spoken, xAxis: x, yAxis: y, series: [
            AXDataSeriesDescriptor(name: measure.title, isContinuous: false, dataPoints: chart.bars.compactMap { b in b.amount.map { AXDataPoint(x: b.full, y: $0) } })])
    }
}

/// Every span with both its cost and its tokens: of all tools with a line for each, or of the one that is shown; and today by hour.
struct UsageMoreCard: View {
    let more: UsagePageState.More
    var only: String?
    private static let first: CGFloat = 132, column: CGFloat = 88

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            UsageHeading(title: only ?? "All tools", note: "Cost and tokens").padding(.bottom, 8)
            if more.tools.isEmpty { ForEach(more.spans) { line($0) } } else { table }
            if let since = more.since {
                Text("On record since \(since)." + (more.gap.map { " " + $0.prefix(1).uppercased() + $0.dropFirst() + "." } ?? "")).font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
            Text("Tokens by hour, today" + (only == nil ? "" : ", all tools")).font(.dk(.heading)).foregroundStyle(DK.ink1).padding(.top, 14).padding(.bottom, 8)
            hours.frame(height: 58)
            Text("Without Cursor and OpenCode, which do not give an hour.").font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
        .padding(16).frame(width: more.tools.isEmpty ? 360 : 32 + Self.first + Self.column * CGFloat(more.spans.count))
    }

    /// A line for each tool, and the sums of all of them under it.
    private var table: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: Self.first, height: 1)
                ForEach(more.spans) { Text($0.name).font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize().frame(width: Self.column, alignment: .trailing) }
            }
            .frame(height: 22).accessibilityHidden(true)
            ForEach(more.tools) { row($0.name, $0.spans, isSum: false) }
            row("All of them", more.spans, isSum: true)
        }
    }
    private func row(_ name: String, _ spans: [UsagePageState.More.Line], isSum: Bool) -> some View {
        HStack(spacing: 0) {
            Text(name).font(.dk(isSum ? .heading : .row)).foregroundStyle(isSum ? DK.ink1 : DK.ink2).lineLimit(1).truncationMode(.tail).frame(width: Self.first, alignment: .leading)
            ForEach(spans) { l in
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Self.cost(l)).font(.dk(isSum ? .heading : .row)).foregroundStyle(l.missing.isEmpty ? DK.ink1 : DK.ink3)
                    Text(l.missing == "not read" ? " " : Self.tokens(l.tokens)).font(.dk(.rowSub)).foregroundStyle(DK.ink3)
                }
                .lineLimit(1).fixedSize().frame(width: Self.column, alignment: .trailing)
            }
        }
        .frame(height: 42).dkRule().accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(spans.map { "\($0.name): \(Self.spoken($0))" }.joined(separator: "; "))
    }

    private func line(_ l: UsagePageState.More.Line) -> some View {
        HStack(spacing: 10) {
            ProductionName(l.name).font(.dk(.rowSub)).foregroundStyle(DK.ink2)
            Spacer(minLength: 0)
            if l.missing != "not read" { Text(Self.tokens(l.tokens)).font(.dk(.row)).foregroundStyle(DK.ink1).fixedSize() }
            Text(Self.cost(l)).font(.dk(.row)).foregroundStyle(l.missing.isEmpty ? DK.ink1 : DK.ink3).fixedSize().frame(minWidth: 58, alignment: .trailing)
        }
        .frame(height: 30).dkRule().accessibilityElement(children: .ignore).accessibilityLabel(l.name).accessibilityValue(Self.spoken(l))
    }
    private static func cost(_ l: UsagePageState.More.Line) -> String { l.missing.isEmpty ? UsageMeasure.cost.words(l.cost) : l.missing }
    private static func spoken(_ l: UsagePageState.More.Line) -> String { l.missing == "not read" ? l.missing : "\(cost(l)), \(tokens(l.tokens)) tokens" }
    private static func tokens(_ n: Int) -> String { UsageMeasure.tokens.words(Double(n)) }

    private var hours: some View {
        let top = Double(max(more.hours.max() ?? 0, 1))
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<24, id: \.self) { h in
                let n = more.hours.indices.contains(h) ? more.hours[h] : 0
                RoundedRectangle(cornerRadius: 2).fill(DK.ink(h == more.hours.count - 1 ? 0.9 : h < more.hours.count ? 0.42 : 0.1)).frame(height: max(2, 56 * Double(n) / top))
                    .help(h < more.hours.count ? "\(clock(h)): \(Self.tokens(n)) tokens" : "\(clock(h)): not yet")
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .accessibilityElement(children: .ignore).accessibilityLabel("Tokens by hour, today").accessibilityValue(more.hours.enumerated().filter { $0.element > 0 }.map { "\(clock($0.offset)), \(Self.tokens($0.element))" }.joined(separator: "; "))
    }
    private func clock(_ h: Int) -> String { ClockTime.hour(h) }
}
