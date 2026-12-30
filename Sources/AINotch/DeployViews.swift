import SwiftUI

/// What the Production panel says about deploys: each linked service's verdict on its new version, the
/// errors only the new version has, the recent deploys, and Watchdog's stories. Read-only text.
struct DeployCardSections: View {
    @ObservedObject var prod: ProdStore
    private static let maxStories = 3

    var body: some View {
        let snapshot = prod.snapshot
        let now = prod.now
        VStack(alignment: .leading, spacing: 8) {
            ForEach(snapshot.deploys, id: \.service) { report in
                DeployReportView(report: report, now: now)
            }
            if !snapshot.watchdog.isEmpty {
                MarkedLines(icon: "eye.fill", color: Palette.waiting, title: snapshot.watchdog.count == 1 ? "Watchdog · 1 story" : "Watchdog · \(snapshot.watchdog.count) stories") {
                    ForEach(snapshot.watchdog.prefix(Self.maxStories), id: \.id) { story in
                        Text([story.title, story.service.flatMap { name in story.title.localizedCaseInsensitiveContains(name) ? nil : name }, story.at > 0 ? ago(max(0, now - story.at)) : nil].compactMap { $0 }.joined(separator: " · "))
                            .font(Typo.body()).foregroundStyle(Palette.ink2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                    let more = snapshot.watchdog.count - Self.maxStories
                    if more > 0 { Text("+\(more) more").font(Typo.body()).foregroundStyle(Palette.ink3) }
                }
            }
            if let note = snapshot.deployNote {
                Text("Deploy checks: \(note)").font(Typo.body()).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
            }
            if let note = snapshot.watchdogNote {
                Text("Watchdog: \(note)").font(Typo.body()).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A mark in the panel's column of marks, and beside it a title with its lines.
private struct MarkedLines<Content: View>: View {
    var icon: String
    var color: Color
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).font(Typo.body()).foregroundStyle(color).frame(width: NotchSize.mark).decorative()
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Typo.body(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                content
            }
        }
    }
}

/// One service: its verdict, the new errors and its deploys.
private struct DeployReportView: View {
    var report: DeployReport
    var now: Double

    var body: some View {
        MarkedLines(icon: "shippingbox.fill", color: color, title: title) {
            if let verdict = report.verdict {
                if verdict.comparesNumbers {
                    numbers(verdict)
                } else {
                    Text(verdict.line).font(Typo.body()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                }
            } else if let note = report.note {
                Text(note).font(Typo.body()).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
            }
            if !report.newErrors.isEmpty {
                Text(report.sincePushAt != nil ? "New since the push:" : "New on \(DeployVerdict.name(report.version ?? "")):")
                    .font(Typo.body()).foregroundStyle(Palette.ink3)
                ForEach(report.newErrors, id: \.line) { error in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill").font(Typo.label()).foregroundStyle(Palette.waiting).frame(width: 12).decorative()
                        Text(error.line).font(Typo.body()).foregroundStyle(Palette.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !report.deploys.isEmpty {
                Text("Deploys").font(Typo.body()).foregroundStyle(Palette.ink3)
                ForEach(report.deploys.prefix(3), id: \.at) { entry in
                    Text(report.deployLine(entry, now: now)).font(Typo.body()).foregroundStyle(Palette.ink2)
                }
            }
        }
    }

    /// One line: "errors 0.4→2.1% ▲ · p95 180→210ms ▲ · 129→127/min", only the worse parts red and the
    /// better ones green.
    private func numbers(_ verdict: DeployVerdict) -> some View {
        let parts = verdict.parts
        var text = AttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 {
                var dot = AttributedString(" · ")
                dot.foregroundColor = Palette.ink3
                text += dot
            }
            var piece = AttributedString(part.text)
            piece.foregroundColor = part.tone == .bad ? Palette.failed : part.tone == .good ? Palette.done : Palette.ink2
            text += piece
        }
        return Text(text).font(Typo.body()).lineLimit(1).minimumScaleFactor(0.8)
    }

    private var color: Color {
        switch report.verdict?.state {
        case .worse: return Palette.failed
        case .better: return Palette.done
        default: return Palette.ink3
        }
    }

    /// "orders · v1.4.2 vs v1.4.1 · 12m ago", "orders · since push · 14m vs 14m before", or just
    /// "orders · v1.4.2, 12m ago" before there is anything to compare.
    private var title: String {
        if let verdict = report.verdict, verdict.comparesNumbers || verdict.sinceMinutes != nil {
            let since = report.sincePushAt == nil ? report.changedAt.map { " · \(ago(max(0, now - $0)))" } ?? "" : ""
            return "\(report.service) · \(verdict.headline)\(since)"
        }
        guard let version = report.version else { return report.service }
        guard let at = report.changedAt else { return "\(report.service) · \(DeployVerdict.name(version))" }
        return "\(report.service) · \(DeployVerdict.name(version)), \(ago(max(0, now - at)))"
    }
}
