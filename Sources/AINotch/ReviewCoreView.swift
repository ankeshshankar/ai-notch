import AppKit
import ReviewCore
import SwiftUI

// The core picture of a review (see CoreDiagram in ReviewCore for where everything goes and when a beam or a pulse
// exists). The static picture is one Canvas; the core's fill is a SwiftUI circle under it so a verdict can fade in;
// the slow ambient motion (the core breathing, a dashed ring turning) is two LoopLayers, which run in the render
// server, stop with Reduce Motion and stop while the window cannot be seen. A pulse is drawn only for something that
// just happened, from a finite explicit-frame timeline that ends when the last pulse does. Colour is never the only
// sign: every dot has a tooltip, every arc a word, the core a word and a symbol.

enum CoreTone {
    static func color(_ flow: CoreFlow) -> Color {
        switch flow {
        case .waiting: return Palette.ink3
        case .working: return Palette.claude
        case .done: return Palette.done
        case .warning: return Palette.waiting
        case .blocking: return Palette.failed
        }
    }

    static func arc(_ state: CoreArc.State) -> Color {
        switch state {
        case .waiting: return Palette.ink3
        case .reading: return Palette.claude
        case .done: return Palette.done
        case .failed: return Palette.failed
        }
    }

    /// The colour of the core for a stage.
    static func core(_ stage: CoreStage) -> Color {
        switch stage {
        case .decided(let gate): return PRReviewGate.style(gate).color
        case .failed: return Palette.failed
        case .cancelled: return Palette.ink3
        case .stalled: return Palette.waiting
        case .preparing, .reviewing, .checking: return Palette.mcp
        }
    }

    static func coreSymbol(_ stage: CoreStage) -> String? {
        switch stage {
        case .decided(let gate): return gate == .ready ? "checkmark" : gate == .notReady ? "xmark" : "eye"
        case .failed: return "exclamationmark"
        case .cancelled: return "stop.fill"
        case .stalled: return "pause.fill"
        default: return nil
        }
    }
}

struct ReviewCoreView: View {
    var progress: ReviewProgress
    var diagram: CoreDiagram
    var scale: Double
    /// Dev replay: the moment the run is read at.
    var fixedNow: Double?
    /// A finished review's badge: no motion, no labels, no hover.
    var badge = false
    @State private var hovered: Hover?
    @Environment(\.colorScheme) private var scheme

    enum Hover: Equatable { case dot(Int), tick(Int) }

    private var size: CGSize { let (w, h) = CoreFit.size(scale: scale, labelY: badge ? 0 : diagram.labelReach); return CGSize(width: w, height: h) }
    private var light: Bool { scheme == .light }
    private var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }
    private var live: Bool {
        switch diagram.stage { case .preparing, .reviewing, .checking: return true; default: return false }
    }

    /// The moment the picture is read at: the replay's own, or with `--freeze-pulses` (dev) a moment after the newest
    /// event, so a still screenshot catches the pulses halfway.
    private var clock: Double? {
        if let fixedNow { return fixedNow }
        guard CommandLine.arguments.contains("--freeze-pulses") else { return nil }
        let newest = (progress.reviewers.map(\.lastAt) + [progress.gateAt ?? 0]).max() ?? 0
        return newest > 0 ? newest + 0.8 : nil
    }

    var body: some View {
        let core = CoreTone.core(diagram.stage)
        let r = CoreDiagram.coreRadius * scale
        let emphasised: Bool = { if case .checking = diagram.stage { return true }; return false }()
        ZStack {
            if !badge {
                // The soft light behind the whole picture, brightest at the core and taking the core's colour.
                Circle()
                    .fill(RadialGradient(colors: [core.opacity(light ? 0.14 : 0.24), core.opacity(light ? 0.05 : 0.08), .clear], center: .center, startRadius: r * 0.6, endRadius: 360 * scale))
                    .frame(width: 720 * scale, height: 720 * scale)
                    .position(center)
            }
            // The glow under the core.
            Circle()
                .fill(RadialGradient(colors: [core.opacity(light ? 0.4 : 0.55), core.opacity(0.0)], center: .center, startRadius: r * 0.7, endRadius: r * 2.6))
                .frame(width: r * 5.2, height: r * 5.2)
                .position(center)
            if live, !badge {
                // The core breathing, and a dashed ring turning slowly around it.
                LoopLayer(kind: .halo, color: NSColor(core).withAlphaComponent(emphasised ? 0.5 : 0.3), animated: !Motion.reduce)
                    .frame(width: r * (emphasised ? 3.4 : 2.8), height: r * (emphasised ? 3.4 : 2.8))
                    .blur(radius: r * 0.45)
                    .position(center)
                LoopLayer(kind: .drift(lineWidth: 1.4), color: NSColor(Palette.ink3), animated: !Motion.reduce)
                    .frame(width: (CoreDiagram.progressRadius + 16) * 2 * scale, height: (CoreDiagram.progressRadius + 16) * 2 * scale)
                    .position(center)
            }
            Circle()
                .fill(RadialGradient(colors: [core.opacity(1), core.opacity(0.66)], center: UnitPoint(x: 0.5, y: 0.4), startRadius: 0, endRadius: r * 1.15))
                .overlay(Circle().fill(RadialGradient(colors: [Color.white.opacity(0.24), .clear], center: UnitPoint(x: 0.38, y: 0.28), startRadius: 0, endRadius: r * 0.9)))
                .frame(width: r * 2, height: r * 2)
                .shadow(color: core.opacity(live ? 0.6 : 0.45), radius: r * 0.35)
                .position(center)
                .animation(Motion.easeInOut(0.8), value: diagram.stage)
            if badge { canvas(now: 0) }
            else {
                let moving = live && !Motion.reduce && clock == nil
                let start = clock ?? Date().timeIntervalSince1970
                let remaining = moving ? CorePulses.remaining(diagram, progress: progress, now: start) : 0
                // One frame per 50 ms for as long as a pulse is on its way, then the timeline ends; a new poll starts a new one.
                let frames: [Date] = remaining > 0 ? stride(from: 0.0, through: remaining + 0.05, by: 0.05).map { Date(timeIntervalSince1970: start + $0) } : [Date(timeIntervalSince1970: start)]
                TimelineView(.explicit(frames)) { context in
                    canvas(now: context.date.timeIntervalSince1970)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .bottom) {
            if let text = hoverText, !badge {
                Text(text).font(Typo.label()).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Palette.card))
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            guard !badge else { return }
            switch phase {
            case .active(let p): hovered = hit(p)
            case .ended: hovered = nil
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Review")
        .accessibilityValue(diagram.accessibilityText)
    }

    private func canvas(now: Double) -> some View {
        Canvas { gc, _ in draw(gc, now: now) }
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
    }

    // MARK: Hover

    private var hoverText: String? {
        switch hovered {
        case .dot(let i)?: return progress.reviewers[diagram.dots[i].reviewer].chipTooltip(stopped: diagram.stopped).replacingOccurrences(of: "\n", with: " · ")
        case .tick(let i)?:
            let t = diagram.ticks[i]
            if t.aggregate { return "\(t.files.count) files · \(t.files.filter { progress.fileMap[$0].state == .reported }.count) checked" }
            return progress.fileMap[t.files[0]].tooltip.replacingOccurrences(of: "\n", with: " · ")
        case nil: return nil
        }
    }

    private func hit(_ p: CGPoint) -> Hover? {
        let x = (p.x - center.x) / scale, y = (p.y - center.y) / scale
        let r = hypot(x, y)
        if abs(r - CoreDiagram.dotRadius) < 24, let i = diagram.dots.indices.min(by: { d(diagram.dots[$0].at, x, y) < d(diagram.dots[$1].at, x, y) }),
           d(diagram.dots[i].at, x, y) < 14 { return .dot(i) }
        if r > CoreDiagram.tickRadius - 10, r < 340, let i = diagram.ticks.indices.min(by: { d(diagram.ticks[$0].inner, x, y) < d(diagram.ticks[$1].inner, x, y) }),
           d(diagram.ticks[i].inner, x, y) < 16 { return .tick(i) }
        return nil
    }

    private func d(_ a: CorePoint, _ x: Double, _ y: Double) -> Double { hypot(a.x - x, a.y - y) }

    // MARK: Drawing

    private func pt(_ p: CorePoint) -> CGPoint { CGPoint(x: center.x + p.x * scale, y: center.y + p.y * scale) }

    private func draw(_ gc: GraphicsContext, now: Double) {
        var gc = gc
        let s = scale
        let stopped = diagram.stopped

        // Faint guide circles.
        if !badge {
            for radius in [118.0, 164.0, 262.0] {
                gc.stroke(Path(ellipseIn: CGRect(x: center.x - radius * s, y: center.y - radius * s, width: radius * 2 * s, height: radius * 2 * s)),
                          with: .color(Palette.ink3.opacity(light ? 0.18 : 0.14)), lineWidth: 0.8)
            }
        }

        // The reviewer arcs: one faint stroke per kind, in the state of its reviewers, with a mark where one kind ends and the next starts.
        for arc in diagram.arcs {
            var p = Path()
            p.addArc(center: center, radius: CoreDiagram.arcRadius * s, startAngle: .degrees(arc.start + 3), endAngle: .degrees(arc.end - 3), clockwise: false)
            let tone = CoreTone.arc(arc.state)
            gc.stroke(p, with: .color(tone.opacity(arc.state == .waiting ? 0.4 : 0.7)), style: StrokeStyle(lineWidth: max(1.2, 1.6 * s), lineCap: .round))
            if diagram.arcs.count > 1 {
                var m = Path()
                m.move(to: pt(.polar(CoreDiagram.arcRadius - 9, arc.start))); m.addLine(to: pt(.polar(CoreDiagram.arcRadius + 9, arc.start)))
                gc.stroke(m, with: .color(Palette.ink3.opacity(0.6)), style: StrokeStyle(lineWidth: max(1, 1.2 * s), lineCap: .round))
            }
        }

        // Thin spokes from the reviewers that reported into the core.
        if !badge {
            for dot in diagram.dots where dot.flow == .done || dot.flow == .warning || dot.flow == .blocking {
                var p = Path()
                p.move(to: pt(dot.at)); p.addLine(to: pt(.polar(CoreDiagram.progressRadius + 8, dot.angle)))
                gc.stroke(p, with: .color(CoreTone.color(dot.flow).opacity(light ? 0.22 : 0.16)), lineWidth: 0.8)
            }
        }

        // The glow of what is lit: ticks, reading dots and dots with a finding.
        gc.drawLayer { layer in
            layer.addFilter(.blur(radius: max(2, 3.2 * s)))
            for t in diagram.ticks where t.flow != .waiting {
                var p = Path()
                p.move(to: pt(t.inner)); p.addLine(to: pt(t.outer))
                layer.stroke(p, with: .color(CoreTone.color(t.flow).opacity(light ? 0.3 : 0.55)), style: StrokeStyle(lineWidth: max(3, 5.5 * s), lineCap: .round))
            }
            for dot in diagram.dots where dot.flow == .working || dot.flow == .blocking || dot.flow == .warning {
                let r = max(2.2, dot.radius * s * 1.15) * 1.9, c = pt(dot.at)
                layer.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(CoreTone.color(dot.flow).opacity(light ? 0.4 : 0.6)))
            }
        }

        // Ticks, one per file (or per group).
        for t in diagram.ticks {
            let tone = CoreTone.color(t.flow)
            var p = Path()
            p.move(to: pt(t.inner)); p.addLine(to: pt(t.outer))
            let width = max(1.3, (t.aggregate ? 3.0 : 2.4) * s)
            gc.stroke(p, with: .color(tone.opacity(t.flow == .waiting ? 0.42 : t.partial ? 0.6 : 1)), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }

        // Beams: short dashed lines from a reviewer dot out to the file it reads (or to the ring when the file is far).
        for b in diagram.beams {
            var p = Path()
            p.move(to: pt(b.from)); p.addLine(to: pt(b.to))
            gc.stroke(p, with: .color(Palette.claude.opacity(0.8)), style: StrokeStyle(lineWidth: 1.1, lineCap: .round, dash: [3, 3]))
        }

        // Dots.
        for dot in diagram.dots {
            let tone = CoreTone.color(dot.flow)
            let r = max(2.2, dot.radius * s * 1.15), c = pt(dot.at)
            let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            if dot.flow == .waiting { gc.fill(Path(ellipseIn: rect), with: .color(tone.opacity(0.5))) }
            else { gc.fill(Path(ellipseIn: rect), with: .color(tone)) }
            if dot.flow == .blocking, r >= 3.5 { gc.stroke(Path(ellipseIn: rect.insetBy(dx: -2, dy: -2)), with: .color(tone.opacity(0.6)), lineWidth: 1) }
        }

        // Arc labels: the name, and how many are done and what they are doing.
        let nameFont = Typo.font(.body, .semibold), detailFont = Typo.font(.label)
        for arc in diagram.arcs {
            let anchor: UnitPoint = arc.anchor < 0 ? .trailing : arc.anchor > 0 ? .leading : .center
            let at = pt(arc.labelAt)
            let tone = arc.state == .reading ? Palette.claude : arc.state == .failed ? Palette.failed : Palette.ink2
            gc.draw(Text(arc.name).font(nameFont).foregroundStyle(arc.state == .waiting ? Palette.ink2 : Palette.ink), at: CGPoint(x: at.x, y: at.y - 6), anchor: anchor)
            gc.draw(Text(arc.detail).font(detailFont).foregroundStyle(tone), at: CGPoint(x: at.x, y: at.y + 8), anchor: anchor)
        }

        drawCore(&gc)

        // Pulses on top.
        if !badge && !Motion.reduce {
            for pulse in CorePulses.active(diagram, progress: progress, now: now) {
                switch pulse.kind {
                case .verdict:
                    let r = (CoreDiagram.coreRadius + (CoreDiagram.coreRadius * 2.2) * pulse.progress) * s
                    gc.stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                              with: .color(CoreTone.core(diagram.stage).opacity(0.8 * (1 - pulse.progress))), lineWidth: 3)
                default:
                    let color = pulse.kind == .reading ? Palette.claude : Palette.done
                    for i in stride(from: 10, through: 1, by: -1) {
                        let q = pt(pulse.from.lerp(pulse.to, max(0, pulse.progress - 0.14 * Double(i) / 10)))
                        let rr = 3.0 * (1 - Double(i) / 13)
                        gc.fill(Path(ellipseIn: CGRect(x: q.x - rr, y: q.y - rr, width: rr * 2, height: rr * 2)), with: .color(color.opacity((1 - Double(i) / 11) * 0.85)))
                    }
                    let h = pt(pulse.at)
                    gc.fill(Path(ellipseIn: CGRect(x: h.x - 6, y: h.y - 6, width: 12, height: 12)), with: .color(color.opacity(0.35)))
                    gc.fill(Path(ellipseIn: CGRect(x: h.x - 2.5, y: h.y - 2.5, width: 5, height: 5)), with: .color(Palette.ink))
                }
            }
        }
        _ = stopped
    }

    /// The core's progress arc and its words.
    private func drawCore(_ gc: inout GraphicsContext) {
        let s = scale
        let ringR = CoreDiagram.progressRadius * s
        let tone = CoreTone.core(diagram.stage)
        let track = Path(ellipseIn: CGRect(x: center.x - ringR, y: center.y - ringR, width: ringR * 2, height: ringR * 2))
        gc.stroke(track, with: .color(Palette.ink3.opacity(0.25)), lineWidth: max(2, 4 * s))
        var frac = diagram.fraction
        switch diagram.stage {
        case .checking, .decided: frac = 1
        case .preparing, .failed, .cancelled, .stalled: break
        default: break
        }
        if frac > 0 {
            var p = Path()
            p.addArc(center: center, radius: ringR, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * min(frac, 0.9999)), clockwise: false)
            gc.stroke(p, with: .color(tone.opacity(0.95)), style: StrokeStyle(lineWidth: max(2, 4 * s), lineCap: .round))
        }
        if badge { return }
        let big = CoreDiagram.coreRadius * s * 2 >= 84
        let white = Color.white
        if let symbol = CoreTone.coreSymbol(diagram.stage) {
            gc.draw(Text(Image(systemName: symbol)).font(.system(size: max(18, 34 * s), weight: .bold)).foregroundStyle(white), at: CGPoint(x: center.x, y: center.y - (big ? 8 : 0)), anchor: .center)
            if big { gc.draw(Text(diagram.coreTitle).font(Typo.font(.label, .bold)).foregroundStyle(white.opacity(0.92)), at: CGPoint(x: center.x, y: center.y + 22 * min(s, 1.4) + 6), anchor: .center) }
            if big, let caption = diagram.coreCaption { gc.draw(Text(caption).font(Typo.font(.label)).foregroundStyle(white.opacity(0.85)), at: CGPoint(x: center.x, y: center.y + 22 * min(s, 1.4) + 20), anchor: .center) }
            return
        }
        if big { gc.draw(Text(diagram.coreTitle).font(Typo.font(.caption, .bold)).foregroundStyle(white.opacity(0.85)), at: CGPoint(x: center.x, y: center.y - 22 * min(s, 1.5)), anchor: .center) }
        if let figure = diagram.coreFigure {
            gc.draw(Text(figure).font(big ? Typo.font(.figureLarge, .bold, digits: true) : Typo.font(.title, .bold, digits: true)).foregroundStyle(white), at: CGPoint(x: center.x, y: center.y + (big ? 0 : -2)), anchor: .center)
        }
        if let caption = diagram.coreCaption, big {
            gc.draw(Text(caption).font(Typo.font(.label)).foregroundStyle(white.opacity(0.85)), at: CGPoint(x: center.x, y: center.y + 22 * min(s, 1.5)), anchor: .center)
        }
        if case .preparing = diagram.stage, !big {
            gc.draw(Text(diagram.coreTitle).font(Typo.font(.micro, .bold)).foregroundStyle(white), at: center, anchor: .center)
        }
    }
}
