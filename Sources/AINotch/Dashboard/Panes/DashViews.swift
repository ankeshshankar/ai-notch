import BoardCore
import AppKit
import Charts
import Combine
import SwiftUI

// Shared pieces of the Lane B panes: the host that turns the stores into a `DashFeed`, a link to
// another pane, adaptive columns, a metric chart, tables sized to their rows, "+N more" links.

/// Builds the feed for a pane and keeps the sources it needs open while it shows.
struct DashFeedHost<Content: View>: View {
    @ObservedObject var model: ReleaseBoardModel
    @ObservedObject var board: ReleaseBoardStore
    @EnvironmentObject private var state: DashboardState
    var prodPage = false
    var appTab = false
    @ViewBuilder var content: (DashFeed) -> Content
    @State private var tick = 0

    private var changes: AnyPublisher<Void, Never> {
        var list: [AnyPublisher<Void, Never>] = [model.app.objectWillChange.map { _ in () }.eraseToAnyPublisher()]
        if let prod = model.prod {
            list.append(prod.objectWillChange.map { _ in () }.eraseToAnyPublisher())
            list.append(prod.page.objectWillChange.map { _ in () }.eraseToAnyPublisher())
        }
        return Publishers.MergeMany(list).receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    var body: some View {
        let feed = DashFeed.live(model: model, board: board, range: state.range)
        content(feed)
            .id(tick)
            .onReceive(changes) { tick &+= 1 }
            .onAppear {
                if prodPage { model.prod?.page.setOpen(true); model.prod?.page.setRange(state.range.prodRange) }
                if appTab { model.app.days = 30; model.app.open() }
            }
            .onDisappear {
                if prodPage { model.prod?.page.setOpen(false) }
                if appTab { model.app.close() }
            }
            .onChange(of: state.range) { _, next in if prodPage { model.prod?.page.setRange(next.prodRange) } }
    }
}

/// A link to another pane, drawn as a quiet "Open X" with a chevron.
struct PaneLink: View {
    @EnvironmentObject private var state: DashboardState
    let title: String
    let pane: DashPane

    var body: some View {
        Button { state.pane = pane } label: {
            HStack(spacing: 3) { Text(title); Image(systemName: "chevron.right").font(.caption.weight(.semibold)) }
        }
        .buttonStyle(.link)
        .help("Go to \(pane.title)")
    }
}

/// Columns when there is room, one column when not. Never scrolls sideways.
struct AdaptiveColumns<Content: View>: View {
    var minWidth: CGFloat
    var spacing: CGFloat = 24
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: spacing) { content.frame(minWidth: minWidth, idealWidth: minWidth, maxWidth: .infinity, alignment: .topLeading) }
            VStack(alignment: .leading, spacing: 20) { content }
        }
    }
}

/// A table's height: its header plus exactly its rows, so no empty striped rows show below.
func dashTableHeight(rows: Int, row: CGFloat = 24, header: CGFloat = 30) -> CGFloat { header + CGFloat(max(rows, 1)) * row + 14 }

extension View {
    /// A quiet sub-heading inside a block.
    func dashSub() -> some View { font(.subheadline.weight(.semibold)).foregroundStyle(.secondary) }
}

/// "+N more" under a list that was cut; a link to the pane that has the rest, or plain text.
struct MoreLink: View {
    let count: Int
    var pane: DashPane?
    @EnvironmentObject private var state: DashboardState

    var body: some View {
        if count > 0 {
            if let pane {
                Button("+\(count) more in \(pane.title)") { state.pane = pane }.buttonStyle(.link)
            } else {
                Text("+\(count) more").foregroundStyle(.secondary)
            }
        }
    }
}

/// A drawn bar: blue whether or not the window is key (a system gauge greys out when it is not).
struct LinearBar: View {
    var fraction: Double
    var color: Color = .blue
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.14))
                Capsule().fill(color).frame(width: max(5, g.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 6)
    }
}

/// A linear gauge with its percent: a rollout, an adoption.
struct PercentGauge: View {
    let label: String
    let value: Double
    var width: CGFloat = 180

    var body: some View {
        HStack(spacing: 10) {
            LinearBar(fraction: value / 100)
                .accessibilityLabel(label).accessibilityValue("\(Int(value.rounded())) percent")
                .frame(minWidth: 100, idealWidth: width, maxWidth: width + 40)
            Text("\(Int(value.rounded())) %").monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }
}

/// One health number: a figure and a small chart with its limit.
struct MetricChart: View {
    let metric: DashFeed.Metric

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(metric.label).font(.subheadline).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(metric.value).font(.title.weight(.semibold)).foregroundStyle(metric.bad ? Color.red : Color.primary).dashNumeric(metric.value)
                    if !metric.unit.isEmpty { Text(metric.unit).foregroundStyle(.secondary) }
                }.monospacedDigit()
            }.frame(width: 110, alignment: .leading)
            Chart {
                ForEach(metric.data) { r in
                    if metric.area { AreaMark(x: .value("Time", r.t), y: .value(metric.label, r.v)).foregroundStyle(Color.accentColor.opacity(0.18)) }
                    LineMark(x: .value("Time", r.t), y: .value(metric.label, r.v), series: .value("s", "base")).foregroundStyle(Color.accentColor).interpolationMethod(.monotone)
                }
                if let limit = metric.limit {
                    ForEach(metric.data.filter { $0.v > limit }) { r in
                        LineMark(x: .value("Time", r.t), y: .value(metric.label, r.v), series: .value("s", "over")).foregroundStyle(.red).interpolationMethod(.monotone)
                    }
                    RuleMark(y: .value("Limit", limit)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.secondary)
                        .annotation(position: .top, alignment: .leading, spacing: 2) { Text(metric.limitLabel).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .chartYScale(domain: metric.domain)
            .chartYAxis(.hidden).chartXAxis(.hidden)
            .frame(height: 54)
            .accessibilityLabel("\(metric.label) over the selected range")
            .accessibilityValue("\(metric.value) \(metric.unit)")
        }
    }
}

/// The big error-rate area chart of the overview (the first metric).
struct AreaMetricChart: View {
    let metric: DashFeed.Metric
    var body: some View {
        Chart {
            ForEach(metric.data) { r in
                AreaMark(x: .value("Time", r.t), y: .value(metric.label, r.v)).foregroundStyle(Color.accentColor.opacity(0.14)).interpolationMethod(.monotone)
                LineMark(x: .value("Time", r.t), y: .value(metric.label, r.v), series: .value("s", "base")).foregroundStyle(Color.accentColor).interpolationMethod(.monotone)
            }
            if let limit = metric.limit {
                ForEach(metric.data.filter { $0.v > limit }) { r in
                    LineMark(x: .value("Time", r.t), y: .value(metric.label, r.v), series: .value("s", "over")).foregroundStyle(.red).interpolationMethod(.monotone)
                }
                RuleMark(y: .value("Limit", limit)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.secondary)
                    .annotation(position: .top, alignment: .trailing, spacing: 2) { Text(metric.limitLabel).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .chartYScale(domain: metric.domain)
        .chartYAxis { AxisMarks(position: .leading) { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text("\(dashAxisNumber(d)) \(metric.unit)") } } } }
        .chartXAxis { AxisMarks { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.hour()) } }
        .accessibilityLabel("\(metric.label) over the selected range")
        .accessibilityValue("\(metric.value) \(metric.unit) now")
    }
}

/// Shown where a source has nothing: one quiet line that says why.
struct NoData: View {
    let text: String
    var body: some View { Label(text, systemImage: "minus.circle").foregroundStyle(.secondary) }
}

/// A fixed-label row: a quiet key, a value, and an age at the end.
struct KeyValueAge: View {
    let key: String
    let value: String
    let age: String
    var mono = true

    var body: some View {
        HStack(spacing: 10) {
            Text(key).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
            Text(value).font(mono ? .body.monospaced() : .body).lineLimit(1)
            Spacer(minLength: 8)
            Text(age).foregroundStyle(.secondary).monospacedDigit()
        }.padding(.vertical, 6)
    }
}

/// Links that open the source in a browser, in one menu.
struct OpenInMenu: View {
    let items: [(String, String)]
    var body: some View {
        Menu("Open in", systemImage: "arrow.up.forward.app") {
            ForEach(items, id: \.0) { item in Button(item.0) { if let url = URL(string: item.1) { NSWorkspace.shared.open(url) } } }
        }.fixedSize()
    }
}


func dashAxisNumber(_ d: Double) -> String { AxisText.number(d) }
func dashAxisThousands(_ k: Double) -> String { AxisText.thousands(k) }
