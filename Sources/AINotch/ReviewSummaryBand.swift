import ReviewCore
import SwiftUI

// The band above a finished review's comment cards: a badge (the core in the verdict's colour, ringed by one dot
// per reviewer and one tick per file), the verdict and its reason, what the review covered, and chips that filter
// the cards below by the kind of reviewer that found them. It wraps on a narrow pane. Static: nothing moves.

struct ReviewSummaryBand: View {
    var summary: ReviewSummary
    var diagram: CoreDiagram
    var reason: String
    @Binding var kind: String?
    @State private var width: Double = 0

    private var gate: MergeGate { summary.gate ?? .needsLook }

    var body: some View {
        let look = PRReviewGate.style(gate)
        let narrow = width > 0 && width < 520
        let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
        layout {
            ReviewBadge(diagram: diagram, gate: gate).frame(width: narrow ? 104 : 132, height: narrow ? 104 : 132)
            VStack(alignment: .leading, spacing: 8) {
                Text(gate.title).font(Typo.font(.figureLarge, .bold)).foregroundStyle(look.color)
                Text(reason).font(Typo.body()).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                stats
                if !summary.kinds.isEmpty { chips }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(look.color.opacity(0.35), lineWidth: 1))
        .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { width = $0 }
        .accessibilityElement(children: .contain)
    }

    private var stats: some View {
        PRReviewFlow(spacing: 22, rowSpacing: 6) {
            stat(summary.filesTotal > 0 ? "\(summary.filesRead) / \(summary.filesTotal)" : "\(summary.filesRead)", "files read")
            stat("\(summary.reviewers)", "reviewers")
            stat("\(summary.raised) → \(summary.kept)", "findings kept by the final check")
            if let time = summary.timeText { stat(time, "review time") }
        }
    }

    private func stat(_ figure: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(figure).font(Typo.figure(.bold, digits: true)).foregroundStyle(Palette.ink)
            Text(caption).font(Typo.label()).foregroundStyle(Palette.ink3)
        }
        .accessibilityElement(children: .combine)
    }

    private var chips: some View {
        PRReviewFlow(spacing: 6, rowSpacing: 6) {
            chip("All \(summary.kept)", selected: kind == nil) { kind = nil }
            ForEach(summary.kinds, id: \.area) { k in
                chip("\(k.name) \(k.cards)", selected: kind == k.area) { kind = kind == k.area ? nil : k.area }
            }
            InfoMark(text: "Filters the comments below by the kind of reviewer that found each one. A comment no report matches shows only under All.")
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Typo.label(.semibold)).foregroundStyle(selected ? Palette.onSelected : Palette.ink2)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(selected ? Palette.selected : Palette.chip))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The core in the verdict's colour with the reviewers and files as rings around it.
struct ReviewBadge: View {
    var diagram: CoreDiagram
    var gate: MergeGate

    var body: some View {
        let look = PRReviewGate.style(gate)
        Canvas { gc, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let k = min(size.width, size.height) / 2 / 322
            func pt(_ p: CorePoint) -> CGPoint { CGPoint(x: c.x + p.x * k, y: c.y + p.y * k) }
            for t in diagram.ticks {
                var p = Path(); p.move(to: pt(t.inner)); p.addLine(to: pt(t.outer))
                gc.stroke(p, with: .color(CoreTone.color(t.flow).opacity(t.flow == .waiting ? 0.4 : 1)), style: StrokeStyle(lineWidth: max(1, 2.4 * k), lineCap: .round))
            }
            for d in diagram.dots {
                let r = max(1.4, d.radius * k * 1.1), q = pt(d.at)
                gc.fill(Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2)), with: .color(CoreTone.color(d.flow)))
            }
            let r = 150 * k
            let core = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            gc.fill(core, with: .radialGradient(Gradient(colors: [look.color.opacity(0.95), look.color.opacity(0.6)]), center: c, startRadius: 0, endRadius: r))
            gc.stroke(core, with: .color(look.color), lineWidth: 1.5)
            let symbol = CoreTone.coreSymbol(.decided(gate)) ?? "checkmark"
            gc.draw(Text(Image(systemName: symbol)).font(.system(size: r * 0.9, weight: .bold)).foregroundStyle(.white), at: c, anchor: .center)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(gate.title)
    }
}
