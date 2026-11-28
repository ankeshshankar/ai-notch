import AppKit
import ReviewCore
import SwiftUI

// The circuit: the live review as a board. Pads are the changed files (grouped by chunk), chips the reviewers, the
// violet block the final check and the pad on the right the merge gate. Every mark is real run data (see
// ReviewCircuit in ReviewCore for the layout and the pulses). A pulse is a bright head on a trace for something that
// just happened; with Reduce Motion there are none and the traces only show their state. Colour is never the only
// sign: a chip says its result in words, a blocking pad says "blocking", the gate says its verdict.

/// The live visuals of a review: the circuit when the pane is wide enough, the tiles and the file map below that.
struct ReviewLiveVisuals: View {
    var progress: ReviewProgress
    var stopped: Bool
    var fixedNow: Double?
    @State private var width: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Color.clear.frame(height: 0.5).onGeometryChange(for: Double.self) { Double($0.size.width) } action: { width = $0 }
            if width > 0 {
                if let circuit = ReviewCircuit.make(progress: progress, width: width, stopped: stopped) {
                    ReviewCircuitView(circuit: circuit, progress: progress, stopped: stopped, fixedNow: fixedNow)
                } else {
                    if !progress.reviewers.isEmpty, progress.steps.first(where: { $0.id == "reviewers" })?.state != .pending {
                        ReviewerTiles(rows: progress.tiles, stopped: stopped)
                    }
                    if !progress.fileMap.isEmpty { FileMapView(cells: progress.fileMap, reported: progress.filesReported, stopped: stopped) }
                }
            }
        }
    }
}

struct ReviewCircuitView: View {
    var circuit: ReviewCircuit
    var progress: ReviewProgress
    var stopped: Bool
    var fixedNow: Double?
    @State private var hovered: Hover?
    @State private var offset: Double = 0
    @State private var visible: Double = 0

    enum Hover: Equatable { case pad(Int), chip(Int) }

    /// Tall layouts scroll inside the panel; the final check and the gate stay in the visible part.
    static let maxVisible: Double = 620

    /// The moment the board is read at: the replay's own, or with `--freeze-pulses` (dev) a moment after the newest event,
    /// so a still screenshot catches the pulses halfway along their traces.
    private var clock: Double? {
        if let fixedNow { return fixedNow }
        guard CommandLine.arguments.contains("--freeze-pulses") else { return nil }
        let newest = (progress.reviewers.map(\.lastAt) + [progress.gateAt ?? 0]).max() ?? 0
        return newest > 0 ? newest + 0.8 : nil
    }

    private var scrolls: Bool { circuit.height > Self.maxVisible }
    private var reading: Int { progress.fileMap.filter { $0.state == .reading }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(progress.filesReported) of \(progress.fileMap.count) files").font(Typo.label(.semibold)).foregroundStyle(Palette.ink2)
                Text(reading > 0 && !stopped ? "checked, \(reading) being read" : "checked").font(Typo.label()).foregroundStyle(Palette.ink3)
                InfoMark(text: "Files on the left, reviewers in the middle, then the final check and the merge gate. A file pad fills when a reviewer opens it and turns solid when a report lists it. A bright dot on a trace marks something that just happened: a reviewer's newest step, a report landing, the gate being written. Hover a pad or a chip for details.")
                Spacer(minLength: 0)
            }
            headings
            if scrolls {
                ScrollView(.vertical) { board }
                    .frame(height: Self.maxVisible)
                    .onScrollGeometryChange(for: [Double].self) { [Double($0.contentOffset.y), Double($0.containerSize.height)] } action: { _, new in
                        offset = new[0]; visible = new[1]
                    }
            } else {
                board
            }
            Text(hoverText ?? "Hover a pad for its path and who read it, or a chip for what the reviewer is doing.")
                .font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(2).truncationMode(.middle)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .topLeading)
            legend
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Review circuit")
        .accessibilityValue("\(circuit.reportsIn) of \(circuit.reviewersTotal) reports in, \(progress.filesReported) of \(progress.fileMap.count) files checked, \(circuit.checkDetail). \(circuit.gateTitle) \(circuit.gateDetail)")
    }

    // MARK: Hover

    private var hoverText: String? {
        switch hovered {
        case .pad(let i)?: return progress.fileMap[i].tooltip.replacingOccurrences(of: "\n", with: " · ")
        case .chip(let i)?: return progress.reviewers[i].chipTooltip(stopped: stopped).replacingOccurrences(of: "\n", with: " · ")
        case nil: return nil
        }
    }

    // MARK: Board

    private var headings: some View {
        Canvas { context, size in
            for (text, x) in circuit.headings {
                context.draw(Text(text).font(Typo.font(.caption, .semibold)).foregroundStyle(Palette.ink3), at: CGPoint(x: x, y: size.height / 2), anchor: .leading)
            }
        }
        .frame(width: circuit.width, height: 14, alignment: .leading)
    }

    @ViewBuilder private var board: some View {
        let moving = !Motion.reduce && clock == nil
        let start = clock ?? Date().timeIntervalSince1970
        let remaining = moving ? CircuitPulses.remaining(circuit, progress: progress, now: start) : 0
        // One frame per 50 ms for as long as a pulse is on a trace, then the timeline ends; a new poll starts a new one.
        let frames: [Date] = remaining > 0 ? stride(from: 0.0, through: remaining + 0.05, by: 0.05).map { Date(timeIntervalSince1970: start + $0) } : [Date(timeIntervalSince1970: start)]
        TimelineView(.explicit(frames)) { context in
            Canvas { gc, size in draw(gc, size: size, now: context.date.timeIntervalSince1970) }
        }
        .frame(width: circuit.width, height: circuit.height, alignment: .topLeading)
        .onContinuousHover { phase in
            switch phase {
            case .active(let p):
                let point = CircuitPoint(p.x, p.y)
                if let i = circuit.pad(at: point) { hovered = .pad(i) }
                else if let i = circuit.chip(at: point) { hovered = .chip(i) }
                else { hovered = nil }
            case .ended: hovered = nil
            }
        }
        .help(hoverText?.replacingOccurrences(of: " · ", with: "\n") ?? "")
    }

    // MARK: Colours

    private func tone(_ flow: CircuitFlow) -> Color {
        switch flow {
        case .waiting: return Palette.ink3
        case .working: return Palette.claude
        case .done: return Palette.done
        case .warning: return Palette.waiting
        case .blocking: return Palette.failed
        }
    }

    private var gateTone: Color { circuit.decided.map { PRReviewGate.style($0).color } ?? Palette.mcp }

    private func path(_ points: [CircuitPoint]) -> Path {
        var p = Path()
        guard let first = points.first else { return p }
        p.move(to: CGPoint(x: first.x, y: first.y))
        for q in points.dropFirst() { p.addLine(to: CGPoint(x: q.x, y: q.y)) }
        return p
    }

    // MARK: Drawing

    private func draw(_ gc: GraphicsContext, size: CGSize, now: Double) {
        var gc = gc
        let compact = circuit.compact
        // Faint dot grid.
        var dots = Path()
        for x in stride(from: 10.0, to: size.width, by: 28) { for y in stride(from: 10.0, to: size.height, by: 28) { dots.addEllipse(in: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)) } }
        gc.fill(dots, with: .color(Palette.ink3.opacity(0.22)))

        let gateY = circuit.sticky ? circuit.stickyMid(offset: offset, visible: visible > 0 ? visible : min(circuit.height, Self.maxVisible)) : circuit.gate.midY
        let gate = circuit.gate(centerY: gateY)

        for chunk in circuit.chunks {
            let label = chunk.shortLabel
            let wide = CGFloat(circuit.chips.first?.rect.x ?? circuit.width) - 12 - 6
            let full = wide >= CGFloat(chunk.label.count) * 5.4
            gc.draw(Text(full ? chunk.label : label).font(Typo.font(.label)).foregroundStyle(Palette.ink2), at: CGPoint(x: 6, y: chunk.top + 7), anchor: .leading)
        }

        // Traces, state by state.
        for t in circuit.traces where t.kind != .checkToGate { stroke(&gc, t) }
        let gateTrace = circuit.gateTrace(centerY: gateY)
        gc.stroke(path(gateTrace.points), with: .color(gateTone.opacity(circuit.decided == nil ? 0.45 : 0.85)),
                  style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round, dash: circuit.decided == nil ? [4, 6] : []))

        // Pulses on top of the traces.
        if !Motion.reduce {
            for pulse in CircuitPulses.active(circuit, progress: progress, now: now, gateCenterY: gateY) {
                let color = pulse.kind == .reading ? tone(.working) : pulse.kind == .report ? tone(.done) : gateTone
                for i in stride(from: 10, through: 1, by: -1) {
                    let p = CircuitPath.point(pulse.path, at: max(0, pulse.progress - 0.14 * Double(i) / 10))
                    let r = 3.0 * (1 - Double(i) / 13)
                    gc.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(color.opacity((1 - Double(i) / 11) * 0.85)))
                }
                let head = CircuitPath.point(pulse.path, at: pulse.progress)
                gc.fill(Path(ellipseIn: CGRect(x: head.x - 7, y: head.y - 7, width: 14, height: 14)), with: .color(color.opacity(0.35)))
                gc.fill(Path(ellipseIn: CGRect(x: head.x - 3, y: head.y - 3, width: 6, height: 6)), with: .color(Palette.ink))
            }
        }

        // Pads.
        for pad in circuit.pads {
            let r = CGRect(x: pad.rect.x, y: pad.rect.y, width: pad.rect.width, height: pad.rect.height)
            let c = tone(pad.flow)
            let shape = Path(roundedRect: r, cornerRadius: min(3, r.width / 4))
            if pad.flow != .waiting { gc.fill(Path(roundedRect: r.insetBy(dx: -2, dy: -2), cornerRadius: 4), with: .color(c.opacity(0.22))) }
            gc.fill(shape, with: .color(pad.flow == .waiting ? Palette.panel : c.opacity(pad.flow == .working ? 0.45 : 0.9)))
            gc.stroke(shape, with: .color(c.opacity(pad.flow == .waiting ? 0.7 : 1)), lineWidth: 1.1)
            if pad.flow == .blocking, !compact, circuit.pads.count <= 60 {
                gc.draw(Text("blocking").font(Typo.font(.caption, .semibold)).foregroundStyle(Palette.failed), at: CGPoint(x: r.maxX + 4, y: r.minY - 6), anchor: .leading)
            }
        }

        // Chips.
        for chip in circuit.chips { drawChip(&gc, chip) }

        drawCheck(&gc, gateY: gateY)
        drawGate(&gc, gate)
    }

    private func stroke(_ gc: inout GraphicsContext, _ t: CircuitTrace) {
        let c = tone(t.flow)
        let report = t.kind == .chipToCheck || t.kind == .chunkReports
        var style = StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round)
        var opacity: Double
        switch t.flow {
        case .waiting: opacity = report ? 0.35 : 0.28
        case .working: opacity = report ? 0.6 : 0.9
        case .done: opacity = 0.75
        case .warning: opacity = 0.75
        case .blocking: opacity = report ? 0.8 : 0.9
        }
        if report {
            switch t.flow {
            case .working: style.dash = [4, 6]
            case .waiting, .blocking: style.dash = [1.5, 5]
            default: break
            }
        }
        if t.kind == .padStub { style.lineWidth = 1 }
        gc.stroke(path(t.points), with: .color(c.opacity(opacity)), style: style)
    }

    private func drawChip(_ gc: inout GraphicsContext, _ chip: CircuitChip) {
        let row = progress.reviewers[chip.reviewer]
        let r = CGRect(x: chip.rect.x, y: chip.rect.y, width: chip.rect.width, height: chip.rect.height)
        let c = tone(chip.flow)
        let live = chip.flow != .waiting
        let shape = Path(roundedRect: r, cornerRadius: chip.compact ? 6 : 8)
        if live { gc.fill(Path(roundedRect: r.insetBy(dx: -2, dy: -2), cornerRadius: chip.compact ? 8 : 10), with: .color(c.opacity(chip.flow == .working ? 0.18 : 0.08))) }
        gc.fill(shape, with: .color(Palette.card))
        gc.stroke(shape, with: .color(c.opacity(live ? 0.95 : 0.4)), lineWidth: live ? 1.4 : 1)
        // Pins on both sides.
        let pins = chip.compact ? 2 : 4
        for k in 0..<pins {
            let py = r.minY + (chip.compact ? 6 : 8) + Double(k) * (chip.compact ? 8 : 9)
            for px in [r.minX - 5, r.maxX] { gc.fill(Path(CGRect(x: px, y: py, width: 5, height: 3)), with: .color(c.opacity(live ? 0.7 : 0.35))) }
        }
        let dotX = r.minX + (chip.compact ? 9 : 12), dotY = chip.compact ? r.midY : r.minY + 13
        let dot = Path(ellipseIn: CGRect(x: dotX - 3.5, y: dotY - 3.5, width: 7, height: 7))
        if chip.flow == .waiting { gc.stroke(dot, with: .color(c.opacity(0.8)), lineWidth: 1.2) } else { gc.fill(dot, with: .color(c)) }
        let title = row.chipTitle
        let textX = dotX + 8
        let ink = chip.flow == .waiting ? Palette.ink2 : Palette.ink
        if chip.compact {
            let tail = row.compactDetail(stopped: stopped)
            let room = r.maxX - 6 - textX
            let titleW = Self.width(title, Typo.nsFont(.label, .semibold))
            gc.draw(Text(title).font(Typo.font(.label, .semibold)).foregroundStyle(ink), at: CGPoint(x: textX, y: r.midY), anchor: .leading)
            if row.state == .done, row.findings?.total ?? 0 == 0 {
                gc.draw(Text(Image(systemName: "checkmark")).font(Typo.font(.caption, .bold)).foregroundStyle(Palette.done), at: CGPoint(x: r.maxX - 8, y: r.midY), anchor: .trailing)
            } else if row.state == .failed {
                gc.draw(Text(Image(systemName: "exclamationmark")).font(Typo.font(.caption, .bold)).foregroundStyle(Palette.failed), at: CGPoint(x: r.maxX - 8, y: r.midY), anchor: .trailing)
            } else if !tail.isEmpty {
                let free = room - titleW - 6
                let shown = row.state == .running ? Self.middle(tail, Typo.nsFont(.caption, .regular, mono: true), max(0, free)) : tail
                if !shown.isEmpty {
                    gc.draw(Text(shown).font(Typo.font(.caption, mono: row.state == .running)).foregroundStyle(row.state == .running ? Palette.claude : Palette.waiting),
                            at: CGPoint(x: r.maxX - 7, y: r.midY), anchor: .trailing)
                }
            }
        } else {
            gc.draw(Text(title).font(Typo.font(.subtitle, .semibold)).foregroundStyle(ink), at: CGPoint(x: textX, y: r.minY + 13), anchor: .leading)
            let detail = row.chipDetail(stopped: stopped)
            let working = row.state == .running && !stopped
            let font = Typo.nsFont(.label, .regular, mono: working && row.currentFile != nil)
            let shown = Self.middle(detail, font, r.width - 22)
            let color: Color = working ? Palette.claude : row.state == .failed ? Palette.failed : row.state == .done && (row.findings?.total ?? 0) > 0 ? Palette.waiting : Palette.ink3
            gc.draw(Text(shown).font(Typo.font(.label, mono: working && row.currentFile != nil)).foregroundStyle(color), at: CGPoint(x: r.minX + 12, y: r.minY + 30), anchor: .leading)
        }
    }

    private func drawCheck(_ gc: inout GraphicsContext, gateY: Double) {
        let p = circuit.processor
        let lit = circuit.check != .idle
        let violet = Palette.mcp
        // The block, and in a tall layout the part of it the viewer is looking at.
        let mid = circuit.sticky ? gateY : p.midY
        let r = CGRect(x: p.x, y: p.y, width: p.width, height: p.height)
        let shape = Path(roundedRect: r, cornerRadius: 14)
        if lit { gc.fill(Path(roundedRect: r.insetBy(dx: -3, dy: -3), cornerRadius: 16), with: .color(violet.opacity(0.2))) }
        gc.fill(shape, with: .color(violet.opacity(lit ? 0.14 : 0.07)))
        gc.stroke(shape, with: .color(violet.opacity(lit ? 1 : 0.5)), lineWidth: lit ? 2 : 1.4)
        for pin in circuit.pins { gc.fill(Path(CGRect(x: p.x - 8, y: pin.y - 3, width: 8, height: 6)), with: .color(violet.opacity(lit ? 0.9 : 0.5))) }
        let inner = CGRect(x: p.midX - 34, y: mid - 52, width: 68, height: 56)
        gc.stroke(Path(roundedRect: inner, cornerRadius: 8), with: .color(violet.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
        var tick = Path()
        tick.move(to: CGPoint(x: p.midX - 11, y: mid - 24)); tick.addLine(to: CGPoint(x: p.midX - 3, y: mid - 16)); tick.addLine(to: CGPoint(x: p.midX + 13, y: mid - 38))
        gc.stroke(tick, with: .color(violet.opacity(lit ? 1 : 0.45)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
        gc.draw(Text(circuit.checkTitle).font(Typo.font(.label)).foregroundStyle(Palette.ink2), at: CGPoint(x: p.midX, y: mid + 18), anchor: .center)
        gc.draw(Text(circuit.checkDetail).font(Typo.font(.label, .medium)).foregroundStyle(violet), at: CGPoint(x: p.midX, y: mid + 32), anchor: .center)
    }

    private func drawGate(_ gc: inout GraphicsContext, _ g: CircuitRect) {
        let r = CGRect(x: g.x, y: g.y, width: g.width, height: g.height)
        let shape = Path(roundedRect: r, cornerRadius: 12)
        if let decided = circuit.decided {
            let style = PRReviewGate.style(decided)
            gc.fill(Path(roundedRect: r.insetBy(dx: -3, dy: -3), cornerRadius: 14), with: .color(style.color.opacity(0.18)))
            gc.fill(shape, with: .color(style.color.opacity(0.14)))
            gc.stroke(shape, with: .color(style.color), lineWidth: 1.8)
            gc.draw(Text(Image(systemName: style.symbol)).font(Typo.font(.figure)).foregroundStyle(style.color), at: CGPoint(x: r.midX, y: r.minY + 22), anchor: .center)
            gc.draw(Text(decided.shortTitle).font(Typo.font(.label, .semibold)).foregroundStyle(Palette.ink), at: CGPoint(x: r.midX, y: r.minY + 46), anchor: .center)
        } else {
            gc.fill(shape, with: .color(Palette.panel))
            gc.stroke(shape, with: .color(Palette.ink3.opacity(0.8)), style: StrokeStyle(lineWidth: 1.4, dash: [4, 5]))
            gc.draw(Text(circuit.gateTitle).font(Typo.font(.body, .semibold)).foregroundStyle(Palette.ink2), at: CGPoint(x: r.midX, y: r.midY - 7), anchor: .center)
            gc.draw(Text(circuit.gateDetail).font(Typo.font(.label)).foregroundStyle(Palette.ink3), at: CGPoint(x: r.midX, y: r.midY + 9), anchor: .center)
        }
    }

    // MARK: Text fitting

    static func width(_ s: String, _ font: NSFont) -> Double { Double((s as NSString).size(withAttributes: [.font: font]).width) }

    /// `s` shortened in the middle with an ellipsis until it fits `maxWidth`.
    static func middle(_ s: String, _ font: NSFont, _ maxWidth: Double) -> String {
        if width(s, font) <= maxWidth { return s }
        var chars = Array(s)
        while chars.count > 4 {
            chars.remove(at: chars.count / 2)
            let text = String(chars.prefix(chars.count / 2)) + "…" + String(chars.suffix(chars.count - chars.count / 2))
            if width(text, font) <= maxWidth { return text }
        }
        return "…"
    }

    private var legend: some View {
        let present = FindingSeverity.allCases.reversed().filter { s in s >= .shouldFix && progress.fileMap.contains { $0.severity == s } }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 2) {
            swatch(Palette.ink3.opacity(0.5), "Not read")
            swatch(Palette.claude, "Being read")
            swatch(Palette.done, "Checked")
            ForEach(present, id: \.self) { swatch(ReviewTone.severity($0), $0.words.prefix(1).uppercased() + $0.words.dropFirst()) }
        }
    }

    private func swatch(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(text).font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(1)
        }
    }
}

extension Typo {
    /// The AppKit font a `Typo.font` draws with, for measuring text.
    static func nsFont(_ step: Step, _ weight: Font.Weight = .regular, mono: Bool = false) -> NSFont {
        let w: NSFont.Weight = weight == .semibold ? .semibold : weight == .bold ? .bold : weight == .medium ? .medium : .regular
        return mono ? .monospacedSystemFont(ofSize: step.rawValue, weight: w) : .systemFont(ofSize: step.rawValue, weight: w)
    }
}
