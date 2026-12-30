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
    /// What the page counts.
    var about: (title: String, line: String) {
        measure == .cost ? ("What the use would cost at the makers\u{2019} prices", "A plan is paid on its own.") : ("Everything the models read and wrote", "Text read again from the cache counts too.")
    }

    // MARK: The bands

    var week: (bold: String, rest: String) {
        let w = state.weekly
        guard let left = w.left else { return ("Weekly limit", ", not read yet") }
        if w.outlook == .gone { return ("Nothing left", " of the week") }
        return (left, " of the week" + age(w.source))
    }
    var five: (bold: String, rest: String) {
        let f = state.fiveHour
        // When nothing was reported at all, the headline says why.
        guard let used = f.used else { return state.weekly.used == nil ? ("5-hour limit", ", not read yet") : ("5 hours", "  " + f.why) }
        // Both limits are read together, so their age is said once.
        return (used.rounded() >= 100 ? "Nothing left" : "\(Int(100 - used.rounded()))% left", " of 5 hours" + (state.weekly.used == nil ? age(f.source) : ""))
    }
    private func age(_ s: DKSource) -> String { if case .old(let at) = s { ", read at \(DKSource.clock(at))" } else { "" } }

    /// The line under the headline: where the pace leads, in short. The model's own sentence where there is none.
    var line: String {
        let w = state.weekly, pace = w.detail.contains("yesterday's pace") ? "At yesterday\u{2019}s pace" : "At today\u{2019}s pace"
        switch w.outlook {
        case .fine, .close:
            guard let left, let reset else { return typeset(w.detail) }
            return "\(pace) about \(left)% is left \(reset)."
        case .short:
            guard let out = w.detail.range(of: "it runs out ") else { return typeset(w.detail) }
            return "\(pace) it ends \(w.detail[out.upperBound...])" + (reset.map { " Claude works again \($0)." } ?? "")
        default: return typeset(w.detail)
        }
    }
    private func typeset(_ s: String) -> String { s.replacing("'", with: "\u{2019}") }
    private var left: Int? { state.weekly.expected.map { max(0, 100 - Int($0.rounded())) } }
    /// "at 9:30 PM", "tomorrow at 9:30 AM".
    private var reset: String? {
        guard let r = state.weekly.reset, r.hasPrefix("Resets ") else { return nil }
        let t = String(r.dropFirst(7))
        return ["tonight ", "today "].first { t.hasPrefix($0) }.map { String(t.dropFirst($0.count)) } ?? t
    }

    var weekCard: (title: String, line: String) {
        let w = state.weekly
        guard let used = w.used, let now = w.left else { return (w.title, typeset(w.detail)) }
        let shown = "\(Int(used.rounded()))% of the weekly Claude limit is used."
        switch w.outlook {
        case .fine, .close: return ("\(now), about \(left ?? 0)% at the reset", "\(shown)\nThe striped part is what \(w.detail.contains("yesterday's pace") ? "yesterday" : "today")\u{2019}s pace will still use.")
        case .short: return ("\(now), none at the reset", "\(shown)\nAt this pace all that is left is used before.")
        default: return (w.title, typeset(w.detail))
        }
    }

    // MARK: The street

    func day(_ b: UsagePageState.Bar) -> (title: String, line: String) {
        let when = b.full + (state.chart.split == nil || b.weight == 2 ? "" : b.weight == 1 ? ", last 7 days" : ", the 7 days before")
        return (b.amount.map(measure.sum) ?? "Nothing on record", when)
    }
    /// "$1,240 the 7 days before", or since when there is a record.
    var before: String {
        if let sum = state.chart.before.split(separator: ", ", maxSplits: 1).dropFirst().first { return "\(sum) the 7 days before" }
        return state.chart.compare ?? ""
    }
    /// After the total: which days, and against the ones before.
    var after: String {
        var out = state.span.words + (state.withoutCursor ? ", without Cursor" : "")
        let c = state.chart.compare ?? ""
        if state.isCounting { return out + ", still counting" }
        if state.chart.split == nil { return out + (c.isEmpty ? "" : ", " + c.prefix(1).lowercased() + c.dropFirst()) }
        if c.hasPrefix("The same") { out += ", the same" } else if let than = c.range(of: " than ") { out += ", " + c[..<than.lowerBound] }
        return out
    }
}

/// What a band says: what is left where its light ends, and when it starts again at its right. Where there is no room beside the
/// light they stand on it, in dark ink; over the stripes on a small dark plate.
struct UsageBandWords: View {
    let bold: String, rest: String, end: String
    let left: Double, keep: Double
    let isWeek: Bool
    let width: CGFloat, height: CGFloat
    let isBig: Bool
    @Environment(\.colorScheme) private var scheme

    private enum Ground { case trough, light, plate }
    var body: some View {
        let size: CGFloat = isBig ? 12 : 11.5, a = UsagePlace.side, b = width - a, lit = a + (b - a) * left, solid = a + (b - a) * min(keep, left)
        let mine = DKFit.width(bold, size, .bold) + DKFit.width(rest, size, .regular) + 2, theirs = end.isEmpty ? 0 : DKFit.width(end, size, .regular) + 2
        let isBeside = lit + 10 + mine + (theirs > 0 ? theirs + 34 : 10) <= b, x = isBeside ? lit + 10 : a + 10
        ZStack(alignment: .topLeading) {
            Color.clear
            words(Text("\(Text(bold).font(.page(size, 650)).foregroundStyle(ink(isBeside ? .trough : solid - a > mine + 24 ? .light : .plate, true)))\(rest)"), isBeside ? .trough : solid - a > mine + 24 ? .light : .plate, size).placed(x, 0)
            if theirs > 0 {
                let from = b - 10 - theirs, ground: Ground = from - 8 >= lit ? .trough : solid >= b - 4 ? .light : .plate
                words(Text(end), ground, size).placedRight(b - 10, 0)
            }
        }
        .frame(width: width, height: height)
    }
    private func words(_ t: Text, _ g: Ground, _ size: CGFloat) -> some View {
        t.font(.page(size)).foregroundStyle(ink(g, false)).lineLimit(1).fixedSize().frame(height: height)
            .background { if g == .plate { RoundedRectangle(cornerRadius: 4, style: .continuous).fill(DashTag.back.opacity(0.82)).padding(.horizontal, -6).padding(.vertical, 1.5) } }
    }
    private func ink(_ g: Ground, _ isStrong: Bool) -> Color {
        switch g {
        case .trough: isStrong ? PageInk.strong : PageInk.band
        case .light: isWeek || scheme == .light ? Color(red: 0.06, green: 0.06, blue: 0.05).opacity(isStrong ? 1 : 0.86) : .white.opacity(isStrong ? 1 : 0.86)
        case .plate: .white.opacity(isStrong ? 1 : 0.86)
        }
    }
}

/// What the street says to VoiceOver.
struct UsageChartWords: AXChartDescriptorRepresentable {
    let chart: UsagePageState.ChartData
    let measure: UsageMeasure
    init(_ s: UsagePageState) { chart = s.chart; measure = s.measure }
    var title: String { measure.title + ", all AI tools" }
    var spoken: String {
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

/// Every span with both its cost and its tokens, and today by hour.
struct UsageMoreCard: View {
    let more: UsagePageState.More

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            UsageHeading(title: "All tools", note: "Tokens and cost").padding(.bottom, 8)
            ForEach(more.spans) { line($0) }
            if let since = more.since { Text("On record since \(since).").font(.dk(.rowSub)).foregroundStyle(DK.ink3).padding(.top, 6) }
            Text("Tokens by hour, today").font(.dk(.heading)).foregroundStyle(DK.ink1).padding(.top, 14).padding(.bottom, 8)
            hours.frame(height: 58)
            Text("Without Cursor and OpenCode, which do not give an hour.").font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
        .padding(16).frame(width: 360)
    }

    private func line(_ l: UsagePageState.More.Line) -> some View {
        HStack(spacing: 10) {
            ProductionName(l.name).font(.dk(.rowSub)).foregroundStyle(DK.ink2)
            Spacer(minLength: 0)
            Text(Self.tokens(l.tokens)).font(.dk(.row)).foregroundStyle(DK.ink1).fixedSize()
            Text(UsageMeasure.cost.words(l.cost)).font(.dk(.row)).foregroundStyle(DK.ink1).fixedSize().frame(minWidth: 58, alignment: .trailing)
        }
        .frame(height: 30).dkRule().accessibilityElement(children: .ignore).accessibilityLabel(l.name).accessibilityValue("\(UsageMeasure.cost.words(l.cost)), \(Self.tokens(l.tokens)) tokens")
    }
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
