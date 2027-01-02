import SwiftUI

// "All numbers" on the Production page: every health number with its line over the page's range, what each
// service's newest release did to them, the errors only that release has, and Datadog Watchdog's stories. Read only.

struct ProductionNumbers: View {
    @ObservedObject var prod: ProdStore
    @ObservedObject private var page: ProdPageModel

    init(prod: ProdStore) { self.prod = prod; page = prod.page }

    var body: some View {
        let snapshot = prod.snapshot, now = prod.now
        CappedHeight(cap: 560) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    DKHeading("Numbers", note: "over \(page.range.words)").padding(.bottom, 4)
                    numbers
                    if !snapshot.deploys.isEmpty || snapshot.deployNote != nil {
                        DKHeading("Releases").padding(.top, 18).padding(.bottom, 4)
                        ForEach(snapshot.deploys, id: \.service) { ProductionReleaseLines(report: $0, now: now).dkRule($0.service != snapshot.deploys.first?.service) }
                        if let note = snapshot.deployNote { quiet("Not checked: \(note)") }
                    }
                    if !snapshot.watchdog.isEmpty || snapshot.watchdogNote != nil {
                        DKHeading("Datadog Watchdog", count: snapshot.watchdog.isEmpty ? nil : snapshot.watchdog.count).padding(.top, 18).padding(.bottom, 4)
                        ForEach(snapshot.watchdog, id: \.id) { s in
                            Text([s.title, s.service.flatMap { s.title.localizedCaseInsensitiveContains($0) ? nil : $0 }, s.at > 0 ? AgentsWords.ago(now - s.at) : nil].compactMap { $0 }.joined(separator: ", "))
                                .font(.dk(.rowSub)).foregroundStyle(DK.ink1).fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
                        }
                        if let note = snapshot.watchdogNote { quiet("Not read: \(note)") }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        }
        .frame(width: 540)
    }

    private func quiet(_ text: String) -> some View { Text(text).font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize(horizontal: false, vertical: true).padding(.vertical, 4) }

    @ViewBuilder private var numbers: some View {
        let data = page.data, current = prod.snapshot.numbers, shown = data.range == page.range ? data.series : [], note = data.notes["series"]
        if shown.isEmpty, current.isEmpty { quiet("None are set up. Setup, Production shows how.") }
        // The values of now, while their lines are read.
        ForEach(shown.isEmpty ? current.map { ProdSeries(label: $0.label, unit: $0.unit, amber: $0.amber, values: $0.value.map { [$0] } ?? [], note: note == nil ? "Reading its line" : nil) } : shown, id: \.label) { s in
            row(s, now: current.first { $0.label == s.label }?.value)
        }
        if let note { quiet(note) }
    }

    private func row(_ s: ProdSeries, now current: Double?) -> some View {
        let value = s.last ?? current, level = s.level(value), color = level == .red ? DK.red : level == .amber ? DK.amber : DK.ink1
        let extent = "\(s.text(s.minimum)) to \(s.text(s.maximum))" + (s.changeText.map { ", \($0)" } ?? "")
        return HStack(spacing: 12) {
            Text(s.label).foregroundStyle(DK.ink2).lineLimit(1).frame(width: 96, alignment: .leading)
            Text(s.text(value)).fontWeight(.semibold).foregroundStyle(color).frame(width: 64, alignment: .trailing)
            if s.values.count >= 2 {
                NumberLine(values: s.spark(buckets: 60), limit: s.amber, color: level == .ok ? DK.ink2 : color).frame(height: 22).accessibilityHidden(true)
                Text(extent).foregroundStyle(DK.ink3).lineLimit(1).frame(width: 168, alignment: .trailing)
            } else {
                Text(s.note ?? "no values").foregroundStyle(DK.ink3).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .font(.dk(.rowSub)).frame(height: 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(s.label), \(s.text(value))\(level == .ok ? "" : level == .red ? ", far over its limit" : ", over its limit")")
        .accessibilityValue(s.values.count >= 2 ? extent : s.note ?? "")
    }
}

/// One service: what its newest version did to the numbers, the errors only it has, and its last releases.
private struct ProductionReleaseLines: View {
    let report: DeployReport
    let now: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(report.service).font(.dk(.row)).foregroundStyle(DK.ink1)
                Text(title).font(.dk(.rowSub)).foregroundStyle(DK.ink3).lineLimit(1)
            }
            if let v = report.verdict {
                if v.comparesNumbers { compared(v) } else { line(v.line, DK.ink2) }
            } else if let note = report.note { line(note, DK.ink3) }
            if !report.newErrors.isEmpty {
                line(report.sincePushAt != nil ? "New errors since the push" : "New errors in \(DeployVerdict.name(report.version ?? ""))", DK.ink3)
                ForEach(report.newErrors, id: \.line) { e in
                    HStack(alignment: .firstTextBaseline, spacing: 8) { DKMark(.failed, size: 11); line(e.line, DK.ink1) }
                }
            }
            // The newest one is in the title.
            ForEach(report.deploys.filter { $0.version != report.version || $0.at != report.changedAt }.prefix(2), id: \.at) { line(report.deployLine($0, now: now).replacing(" \u{00B7} ", with: ", "), DK.ink3) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
    }

    private func line(_ text: String, _ color: Color) -> some View { Text(text).font(.dk(.rowSub)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }

    /// "errors 0.4→2.1% ▲, p95 180→210ms ▲": only the worse parts red and the better ones green.
    private func compared(_ v: DeployVerdict) -> some View {
        var text = AttributedString()
        for (i, part) in v.parts.enumerated() {
            if i > 0 { text += AttributedString(",  ") }
            var piece = AttributedString(part.text)
            piece.foregroundColor = part.tone == .bad ? DK.red : part.tone == .good ? DK.green : DK.ink2
            text += piece
        }
        return Text(text).font(.dk(.rowSub)).foregroundStyle(DK.ink3).fixedSize(horizontal: false, vertical: true)
    }

    /// "v1.4.2 vs v1.4.1, 12 min ago", "since push, 14m vs 14m before", or "v1.4.2, 12 min ago" before there is
    /// anything to compare.
    private var title: String {
        let at = report.changedAt.map { ", " + AgentsWords.ago(now - $0) } ?? ""
        if let v = report.verdict, v.comparesNumbers || v.sinceMinutes != nil { return v.headline.replacing(" \u{00B7} ", with: ", ") + (report.sincePushAt == nil ? at : "") }
        return report.version.map { DeployVerdict.name($0) + at } ?? ""
    }
}

/// A number over the range, drawn once per change, with a dashed line at its limit when that falls in the drawn span.
private struct NumberLine: View {
    let values: [Double]
    let limit: Double?
    let color: Color

    var body: some View {
        Canvas { c, size in
            var low = values.min() ?? 0, high = values.max() ?? 1
            if let limit, limit <= high * 1.5 { low = min(low, limit); high = max(high, limit) }
            func y(_ v: Double) -> Double { size.height - 2 - (size.height - 4) * (v - low) / max(high - low, 1e-9) }
            if let limit, limit >= low, limit <= high {
                c.stroke(Path { $0.move(to: CGPoint(x: 0, y: y(limit))); $0.addLine(to: CGPoint(x: size.width, y: y(limit))) }, with: .color(DK.amber.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            let points = values.enumerated().map { CGPoint(x: size.width * Double($0.offset) / Double(max(values.count - 1, 1)), y: y($0.element)) }
            c.stroke(Path { $0.addLines(points) }, with: .color(color), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            if let last = points.last { c.fill(Path(ellipseIn: CGRect(x: last.x - 4, y: last.y - 2, width: 4, height: 4)), with: .color(color)) }
        }
    }
}
