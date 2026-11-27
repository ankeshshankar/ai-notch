import AppKit
import QuartzCore
import ReviewCore
import SwiftUI

// The pipeline map: FILES → one lane per kind of reviewer (a box per agent) → FINAL CHECK → MERGE GATE, on a dot
// grid, with the counters and the clock on top. The geometry is worked out once per size (`PipelineMapGeometry`),
// drawn by SwiftUI (wires in a Canvas, boxes as views), and the motion — glow on running boxes, packets travelling
// to them, dashes flowing along live wires — runs in one layer-backed view in the render server (see
// `PipelineMotionView`): transform and opacity only, 30 fps at most, nothing while the window is hidden, nothing
// after the review or under Reduce Motion. With many agents a lane's boxes give way to a grid of small cells.

/// The colours of the pipeline, from the app's palette (light appearance keeps its darker variants).
enum PipelineTone {
    static let blue = Palette.bitbucket
    static let green = Palette.done
    static let orange = Palette.waiting
    static let red = Palette.failed
    static let purple = Palette.mcp
    static let gray = Palette.ink3

    static func phase(_ p: PipelinePhase) -> Color {
        switch p { case .done: return green; case .running: return blue; case .failed: return red; case .waiting: return gray }
    }

    static func severity(_ s: FindingSeverity?) -> Color {
        switch s { case .blocking?: return red; case .shouldFix?: return orange; case .preExisting?: return purple; default: return gray }
    }

    static func agent(_ s: DispatchState) -> PipelinePhase {
        switch s { case .done: return .done; case .running: return .running; case .failed: return .failed; case .waiting: return .waiting }
    }

    static func ns(_ color: Color) -> NSColor { NSColor(color) }
}

// MARK: Geometry

struct PipelineMapGeometry {
    enum WireStyle: Equatable { case solid(Color), dashed(Color), flowing(Color) }
    struct Wire { var points: [CGPoint]; var style: WireStyle }
    struct Box: Identifiable { var agent: PipelineAgent; var rect: CGRect; var id: String { agent.id } }
    struct LaneSpot: Identifiable { var lane: PipelineLane; var label: CGRect; var midY: CGFloat; var id: String { lane.id } }

    static let pad: CGFloat = 18
    static let header: CGFloat = 40
    static let minBox: CGFloat = 124
    static let maxBox: CGFloat = 220
    static let cell = CGSize(width: 58, height: 22)

    var size: CGSize = .zero
    var compact = false
    var labelsAbove = false
    var tall = false
    var boxes: [Box] = []
    var lanes: [LaneSpot] = []
    var files: CGRect = .zero
    var check: CGRect = .zero
    var gate: CGRect = .zero
    var wires: [Wire] = []
    /// Packet routes (one per running lane), for the motion layer.
    var packets: [[CGPoint]] = []
    /// The empty lane area before the plan is written.
    var placeholder: CGRect?

    static func make(_ p: ReviewPipeline, width: CGFloat, tall: Bool, motion: Bool) -> PipelineMapGeometry {
        var g = PipelineMapGeometry()
        g.tall = tall
        let w = max(width, 420)
        let narrow = w < 980
        let side: CGFloat = narrow ? 96 : 132
        let sideH: CGFloat = 68
        let labelW: CGFloat = narrow ? 80 : 104
        let busGap: CGFloat = 18
        let x0 = pad
        let filesRight = x0 + side
        let busL = filesRight + busGap
        let labelX = busL + 14
        // Narrow maps put each lane's name on a line above its boxes, so the boxes get the label column.
        let above = narrow
        let bx0 = above ? labelX : labelX + labelW + 8
        let labelLine: CGFloat = above ? 18 : 0
        let gateX = w - pad - side
        let checkX = gateX - (w < 980 ? 26 : 40) - side
        let busR = checkX - busGap
        let area = max(60, busR - 14 - bx0)
        let gap: CGFloat = 12
        let boxH: CGFloat = tall ? 58 : 44
        let rowGap: CGFloat = 8
        let laneGap: CGFloat = tall ? 16 : 14

        // Boxes when every lane fits in two rows of boxes at least `minBox` wide; cells otherwise.
        let most = p.lanes.map(\.agents.count).max() ?? 0
        let smallest = narrow ? 104 : minBox
        let perRow = max(1, Int((area + gap) / (smallest + gap)))
        let rowsNeeded = most == 0 ? 1 : Int(ceil(Double(most) / Double(perRow)))
        g.compact = rowsNeeded > 2
        let cellsPerRow = max(1, Int((area + 4) / (cell.width + 4)))

        var y = header + 14
        g.labelsAbove = above
        let top = y
        for lane in p.lanes {
            let n = lane.agents.count
            let labelTop = y
            y += labelLine
            var laneH: CGFloat
            if g.compact {
                let rows = max(1, Int(ceil(Double(n) / Double(cellsPerRow))))
                laneH = max(38, CGFloat(rows) * cell.height + CGFloat(rows - 1) * 4)
                let laneTop = y + (laneH - (CGFloat(rows) * cell.height + CGFloat(rows - 1) * 4)) / 2
                for (i, agent) in lane.agents.enumerated() {
                    let r = i / cellsPerRow, c = i % cellsPerRow
                    g.boxes.append(Box(agent: agent, rect: CGRect(x: bx0 + CGFloat(c) * (cell.width + 4), y: laneTop + CGFloat(r) * (cell.height + 4), width: cell.width, height: cell.height)))
                }
            } else {
                let rows = n <= perRow ? 1 : 2
                let inRow = rows == 1 ? max(n, 1) : perRow
                let boxW = min(maxBox, floor((area - CGFloat(inRow - 1) * gap) / CGFloat(inRow)))
                laneH = CGFloat(rows) * boxH + CGFloat(rows - 1) * rowGap
                for (i, agent) in lane.agents.enumerated() {
                    let r = i / inRow, c = i % inRow
                    g.boxes.append(Box(agent: agent, rect: CGRect(x: bx0 + CGFloat(c) * (boxW + gap), y: y + CGFloat(r) * (boxH + rowGap), width: boxW, height: boxH)))
                }
            }
            g.lanes.append(LaneSpot(lane: lane, label: above ? CGRect(x: labelX, y: labelTop, width: busR - 14 - labelX, height: 16) : CGRect(x: labelX, y: y + laneH / 2 - 17, width: labelW, height: 34), midY: y + laneH / 2))
            y += laneH + laneGap
        }
        if p.lanes.isEmpty {
            g.placeholder = CGRect(x: labelX, y: top, width: busR - labelX, height: 84)
            y = top + 84 + laneGap
        }
        let lanesBottom = y - laneGap
        let midY = (top + lanesBottom) / 2
        g.files = CGRect(x: x0, y: midY - sideH / 2, width: side, height: sideH)
        g.check = CGRect(x: checkX, y: midY - sideH / 2, width: side, height: sideH)
        g.gate = CGRect(x: gateX, y: midY - sideH / 2, width: side, height: sideH)
        g.size = CGSize(width: w, height: max(lanesBottom, g.files.maxY) + pad + 4)

        // Wires.
        func style(_ phase: PipelinePhase, live: Bool = true) -> WireStyle {
            switch phase {
            case .done: return .solid(PipelineTone.green)
            case .failed: return .solid(PipelineTone.red)
            case .running: return motion && live ? .flowing(PipelineTone.blue) : .dashed(PipelineTone.blue)
            case .waiting: return .dashed(PipelineTone.gray.opacity(0.7))
            }
        }
        let filesPhase = p.files.phase
        g.wires.append(Wire(points: [CGPoint(x: filesRight, y: midY), CGPoint(x: busL, y: midY)], style: style(filesPhase == .done ? .done : filesPhase)))
        if let first = g.lanes.first, let last = g.lanes.last {
            g.wires.append(Wire(points: [CGPoint(x: busL, y: min(first.midY, midY)), CGPoint(x: busL, y: max(last.midY, midY))], style: style(filesPhase == .done ? .done : filesPhase)))
            var rightTop = midY, rightBottom = midY
            for spot in g.lanes {
                let phase = spot.lane.phase
                g.wires.append(Wire(points: [CGPoint(x: busL, y: spot.midY), CGPoint(x: labelX - 4, y: spot.midY)], style: style(phase)))
                let mine = g.boxes.filter { $0.agent.area == spot.lane.area }
                // From the lane's right end to the right bus.
                let rightEnd = mine.map(\.rect.maxX).max() ?? bx0
                g.wires.append(Wire(points: [CGPoint(x: rightEnd, y: spot.midY), CGPoint(x: busR, y: spot.midY)], style: phase == .done ? .solid(PipelineTone.green) : style(phase == .running ? .waiting : phase)))
                rightTop = min(rightTop, spot.midY); rightBottom = max(rightBottom, spot.midY)
                if phase == .running {
                    var route = [CGPoint(x: filesRight, y: midY), CGPoint(x: busL, y: midY), CGPoint(x: busL, y: spot.midY), CGPoint(x: labelX - 4, y: spot.midY)]
                    if let target = mine.first(where: { $0.agent.state == .running }), !g.compact, target.rect.minX > bx0 + 1 {
                        _ = target // packets stop at the lane's label: the boxes sit on the lane, not on a wire
                    }
                    route = route.reduce(into: [CGPoint]()) { out, point in if out.last != point { out.append(point) } }
                    g.packets.append(route)
                }
            }
            let checkPhase = p.check.phase
            let rightStyle: WireStyle = checkPhase == .done ? .solid(PipelineTone.purple) : checkPhase == .running ? style(.running) : .dashed(PipelineTone.gray.opacity(0.7))
            g.wires.append(Wire(points: [CGPoint(x: busR, y: rightTop), CGPoint(x: busR, y: rightBottom)], style: rightStyle))
            g.wires.append(Wire(points: [CGPoint(x: busR, y: midY), CGPoint(x: checkX, y: midY)], style: rightStyle))
        } else {
            g.wires.append(Wire(points: [CGPoint(x: busL, y: midY), CGPoint(x: labelX - 4, y: midY)], style: .dashed(PipelineTone.gray.opacity(0.7))))
        }
        let gateStyle: WireStyle = p.gate.phase == .waiting ? .dashed(PipelineTone.gray.opacity(0.7)) : .solid(p.gate.phase == .done ? PipelineTone.green : p.gate.title == MergeGate.needsLook.shortTitle ? PipelineTone.orange : PipelineTone.red)
        g.wires.append(Wire(points: [CGPoint(x: g.check.maxX, y: midY), CGPoint(x: gateX, y: midY)], style: gateStyle))
        return g
    }
}

// MARK: The map view

struct PipelineMapView: View {
    var pipeline: ReviewPipeline
    var width: CGFloat
    var tall: Bool
    var ticker: PaneTicker?
    var stopped = false

    private var motion: Bool { !pipeline.finished && !stopped && !Motion.reduce }

    var body: some View {
        let g = PipelineMapGeometry.make(pipeline, width: width, tall: tall, motion: motion)
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                // The dot grid.
                let step: CGFloat = 18
                var dots = Path()
                var y = step / 2
                while y < size.height {
                    var x = step / 2
                    while x < size.width { dots.addEllipse(in: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)); x += step }
                    y += step
                }
                context.fill(dots, with: .color(Palette.ink.opacity(0.07)))
                for wire in g.wires {
                    var path = Path()
                    path.addLines(wire.points)
                    switch wire.style {
                    case .solid(let c): context.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    case .dashed(let c), .flowing(let c): context.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: 1.6, lineCap: .butt, dash: [5, 5]))
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .accessibilityHidden(true)

            header(g)
            sideNode("FILES", pipeline.files, rect: g.files, tint: pipeline.files.phase == .done ? PipelineTone.green : PipelineTone.blue)
            sideNode("FINAL CHECK", pipeline.check, rect: g.check, tint: PipelineTone.purple)
            sideNode("MERGE GATE", pipeline.gate, rect: g.gate, tint: gateTone(pipeline.gate) ?? PipelineTone.gray)
            ForEach(g.lanes) { spot in laneLabel(spot) }
            ForEach(g.boxes) { box in
                Group {
                    if g.compact { PipelineAgentCell(agent: box.agent, motion: motion) } else { PipelineAgentBox(agent: box.agent, tall: tall, now: ticker, finished: pipeline.finished, motion: motion) }
                }
                .frame(width: box.rect.width, height: box.rect.height)
                .offset(x: box.rect.minX, y: box.rect.minY)
            }
            if let place = g.placeholder {
                Text(pipeline.files.phase == .failed ? "The run stopped before the plan" : "Reviewers start once the files are listed")
                    .font(Typo.label(mono: true)).foregroundStyle(Palette.ink3)
                    .frame(width: place.width, height: place.height)
                    .offset(x: place.minX, y: place.minY)
            }
            if motion {
                PipelineMotion(geometry: g, pipeline: pipeline)
                    .frame(width: g.size.width, height: g.size.height)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Review pipeline")
    }

    private func header(_ g: PipelineMapGeometry) -> some View {
        let live = !pipeline.finished && !stopped
        let word = stopped ? "STOPPED" : live ? "LIVE" : "DONE"
        let tone = stopped ? PipelineTone.red : live ? PipelineTone.blue : PipelineTone.green
        var counters = ["FILES \(pipeline.filesRead)/\(pipeline.filesListed)", "AGENTS \(pipeline.agentsDone)/\(pipeline.agentsTotal)"]
        if let kept = pipeline.kept { counters.append("KEPT \(kept.kept)/\(kept.of)") } else { counters.append("FINDINGS \(pipeline.findingsCount)") }
        return HStack(spacing: 8) {
            ZStack {
                if live && !Motion.reduce {
                    LoopLayer(kind: .dot, color: PipelineTone.ns(tone)).frame(width: 7, height: 7)
                } else {
                    Circle().fill(tone).frame(width: 7, height: 7)
                }
            }
            .frame(width: 9, height: 9)
            Text(word).font(Typo.label(.bold, mono: true)).tracking(1.2).foregroundStyle(tone)
            Text("REVIEW PIPELINE").font(Typo.label(mono: true)).tracking(1.2).foregroundStyle(Palette.ink3)
            Spacer(minLength: 8)
            Text(counters.joined(separator: " · ") + " ·").font(Typo.label(mono: true, digits: true)).tracking(0.8).foregroundStyle(Palette.ink2)
                .lineLimit(1).minimumScaleFactor(0.7)
            PipelineElapsed(start: pipeline.startedAt, end: pipeline.finishedAt, ticker: live ? ticker : nil)
        }
        .padding(.horizontal, PipelineMapGeometry.pad)
        .frame(width: g.size.width, height: PipelineMapGeometry.header, alignment: .leading)
        .ax("\(word) review pipeline", value: counters.joined(separator: ", "))
    }

    private func laneLabel(_ spot: PipelineMapGeometry.LaneSpot) -> some View {
        let lane = spot.lane
        let tone = lane.phase == .waiting ? Palette.ink3 : PipelineTone.phase(lane.phase)
        let title = Text(lane.title).font(Typo.label(.bold, mono: true)).tracking(0.8).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.7)
        let count = Text("\(lane.done)/\(lane.agents.count) done").font(Typo.label(mono: true, digits: true)).foregroundStyle(tone)
        return Group {
            if spot.label.height < 20 { HStack(spacing: 8) { title; count } } else { VStack(alignment: .leading, spacing: 2) { title; count } }
        }
        .frame(width: spot.label.width, height: spot.label.height, alignment: .leading)
        .offset(x: spot.label.minX, y: spot.label.minY)
        .ax("\(lane.title.capitalized): \(lane.done) of \(lane.agents.count) done")
    }

    /// The gate's colour: green ready, orange needs a look, red not ready; nil while undecided.
    private func gateTone(_ node: PipelineNode) -> Color? {
        switch node.phase {
        case .done: return PipelineTone.green
        case .failed: return node.title == MergeGate.needsLook.shortTitle ? PipelineTone.orange : PipelineTone.red
        default: return nil
        }
    }

    private func sideNode(_ caption: String, _ node: PipelineNode, rect: CGRect, tint: Color) -> some View {
        let dashed = node.phase == .waiting
        let gate = caption == "MERGE GATE" ? gateTone(node) : nil
        let titleTone: Color = gate ?? Palette.ink
        return VStack(alignment: .leading, spacing: 3) {
            Text(caption).font(Typo.caption(mono: true)).tracking(1.2).foregroundStyle(Palette.ink3).lineLimit(1).minimumScaleFactor(0.7)
            Text(node.title).font(Typo.title(.semibold)).foregroundStyle(titleTone).lineLimit(1).minimumScaleFactor(0.7)
            Text(node.detail).font(Typo.label(mono: true)).foregroundStyle(Palette.ink3).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 12)
        .frame(width: rect.width, height: rect.height, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(node.phase == .failed && gate != nil ? (gate ?? PipelineTone.red).opacity(0.10) : Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(tint.opacity(dashed ? 0.7 : 0.9), style: StrokeStyle(lineWidth: 1.2, dash: dashed ? [4, 4] : [])))
        .offset(x: rect.minX, y: rect.minY)
        .ax("\(caption.capitalized): \(node.title)", value: node.detail)
    }
}

/// "ELAPSED 12:05": ticks once a second while the run is live and the window can be seen; still once it is over.
struct PipelineElapsed: View {
    var start: Double?
    var end: Double?
    var ticker: PaneTicker?

    var body: some View {
        if let ticker { Ticking(start: start, ticker: ticker) } else { label(end ?? Date().timeIntervalSince1970) }
    }

    private func label(_ now: Double) -> some View {
        Text("ELAPSED " + (start.map { ReviewPipeline.clock(now - $0) } ?? "—"))
            .font(Typo.label(.semibold, mono: true, digits: true)).tracking(0.8).foregroundStyle(Palette.ink)
            .fixedSize()
    }

    private struct Ticking: View {
        var start: Double?
        @ObservedObject var ticker: PaneTicker
        var body: some View {
            Text("ELAPSED " + (start.map { ReviewPipeline.clock(ticker.now - $0) } ?? "—"))
                .font(Typo.label(.semibold, mono: true, digits: true)).tracking(0.8).foregroundStyle(Palette.ink)
                .fixedSize()
        }
    }
}

// MARK: Agents

struct PipelineAgentBox: View {
    var agent: PipelineAgent
    var tall: Bool
    var now: PaneTicker?
    var finished: Bool
    var motion: Bool

    private var phase: PipelinePhase { PipelineTone.agent(agent.state) }

    var body: some View {
        let tone = PipelineTone.phase(phase)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                icon(tone)
                Text(agent.id).font(Typo.body(.bold, mono: true)).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: 4)
                if agent.state == .running && !finished {
                    Text("live").font(Typo.label(mono: true)).foregroundStyle(PipelineTone.blue)
                } else if let time = agent.runTime(now: Date().timeIntervalSince1970) {
                    Text(time).font(Typo.label(mono: true)).foregroundStyle(Palette.ink3)
                }
            }
            if agent.state == .running, let file = agent.currentFile {
                Text("▸ " + (file.components(separatedBy: "/").last ?? file)).font(Typo.label(mono: true)).foregroundStyle(PipelineTone.blue)
                    .lineLimit(1).truncationMode(.middle)
            } else {
                Text(agent.outcome).font(Typo.label(mono: true)).foregroundStyle(agent.state == .failed ? PipelineTone.red : Palette.ink2).lineLimit(1)
            }
            if tall {
                Text("\(agent.filesRead)/\(agent.filesGiven) files read").font(Typo.caption(mono: true, digits: true)).foregroundStyle(Palette.ink3).lineLimit(1)
            }
            Spacer(minLength: 0)
            strip(tone)
        }
        .padding(.horizontal, 9).padding(.top, 6).padding(.bottom, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(agent.state == .running ? PipelineTone.blue.opacity(0.10) : Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(agent.state == .waiting ? Palette.ink3.opacity(0.6) : tone.opacity(agent.state == .running ? 1 : 0.65),
                          style: StrokeStyle(lineWidth: 1.2, dash: agent.state == .waiting ? [4, 4] : [])))
        .help(tooltip)
        .ax("\(agent.id), \(agent.outcome)", value: "\(agent.filesRead) of \(agent.filesGiven) files read")
    }

    private var tooltip: String {
        var lines = ["\(agent.id): \(agent.area) reviewer, group \(agent.chunk)", "\(agent.filesRead) of \(agent.filesGiven) files read"]
        if let file = agent.currentFile { lines.append("Reading \(file)") }
        if !agent.findings.isEmpty { lines.append(agent.findings.map { "\(PipelineNames.word($0.severity)): \($0.title)" }.joined(separator: "\n")) }
        return lines.joined(separator: "\n")
    }

    @ViewBuilder private func icon(_ tone: Color) -> some View {
        switch agent.state {
        case .done: Image(systemName: "checkmark.circle.fill").font(Typo.body()).foregroundStyle(tone).decorative()
        case .failed: Image(systemName: "xmark.octagon.fill").font(Typo.body()).foregroundStyle(tone).decorative()
        case .waiting: Image(systemName: "circle.dashed").font(Typo.body()).foregroundStyle(Palette.ink3).decorative()
        case .running:
            if motion && !finished {
                LoopLayer(kind: .spinner(lineWidth: 1.6), color: PipelineTone.ns(tone)).frame(width: 10, height: 10).frame(width: 12, height: 12)
            } else {
                Image(systemName: "circle.dotted").font(Typo.body()).foregroundStyle(tone).decorative()
            }
        }
    }

    /// One segment per file given (grouped above 12), lit for each one read.
    private func strip(_ tone: Color) -> some View {
        let total = max(1, agent.filesGiven)
        let segments = min(total, 12)
        let lit = Int((Double(agent.filesRead) / Double(total) * Double(segments)).rounded(.down))
        return HStack(spacing: 3) {
            ForEach(0..<segments, id: \.self) { i in
                Capsule().fill(i < lit ? tone : Palette.track).frame(height: 3)
            }
        }
        .accessibilityHidden(true)
    }
}

/// An agent as a small cell, for runs with many agents.
struct PipelineAgentCell: View {
    var agent: PipelineAgent
    var motion: Bool

    var body: some View {
        let tone = PipelineTone.phase(PipelineTone.agent(agent.state))
        ZStack(alignment: .topTrailing) {
            Text(agent.id).font(Typo.caption(.semibold, mono: true)).foregroundStyle(agent.state == .waiting ? Palette.ink3 : Palette.ink)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let worst = agent.worst {
                Circle().fill(PipelineTone.severity(worst)).frame(width: 5, height: 5).padding(3)
            }
        }
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(agent.state == .waiting ? Palette.track : tone.opacity(0.18)))
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
            .strokeBorder(agent.state == .waiting ? Palette.ink3.opacity(0.5) : tone.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: agent.state == .waiting ? [3, 3] : [])))
        .help("\(agent.id): \(agent.outcome) · \(agent.filesRead)/\(agent.filesGiven) files read" + (agent.currentFile.map { "\nReading \($0)" } ?? ""))
        .ax("\(agent.id), \(agent.outcome)")
    }
}

// MARK: Motion

/// The map's loops, one layer-backed view over the whole map: a glow on each running box, a packet travelling to
/// each running lane, dashes flowing along live wires.
struct PipelineMotion: NSViewRepresentable {
    var geometry: PipelineMapGeometry
    var pipeline: ReviewPipeline

    func makeNSView(context: Context) -> PipelineMotionView { PipelineMotionView() }

    func updateNSView(_ view: PipelineMotionView, context: Context) {
        var glows: [CGRect] = geometry.boxes.filter { $0.agent.state == .running }.map(\.rect)
        if pipeline.check.phase == .running { glows.append(geometry.check) }
        var flows: [(CGPoint, CGPoint)] = []
        for wire in geometry.wires {
            if case .flowing = wire.style { for i in 1..<wire.points.count { flows.append((wire.points[i - 1], wire.points[i])) } }
        }
        view.update(PipelineMotionView.Plan(glows: glows, radius: geometry.compact ? 5 : 9, flows: flows, packets: geometry.packets,
                                            blue: PipelineTone.ns(PipelineTone.blue)))
    }
}

final class PipelineMotionView: NSView {
    struct Plan: Equatable {
        var glows: [CGRect]
        var radius: CGFloat
        var flows: [(CGPoint, CGPoint)]
        var packets: [[CGPoint]]
        var blue: NSColor

        static func == (a: Plan, b: Plan) -> Bool {
            a.glows == b.glows && a.radius == b.radius && a.packets == b.packets && a.blue == b.blue
                && a.flows.map(\.0) == b.flows.map(\.0) && a.flows.map(\.1) == b.flows.map(\.1)
        }
    }

    private var plan: Plan?
    private var occlusionObserver: NSObjectProtocol?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { if let token = occlusionObserver { NotificationCenter.default.removeObserver(token) } }

    func update(_ new: Plan) {
        guard new != plan else { return }
        plan = new
        rebuild()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let token = occlusionObserver { NotificationCenter.default.removeObserver(token); occlusionObserver = nil }
        guard let window else { return }
        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
        rebuild()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        rebuild()
    }

    private func resolved(_ color: NSColor) -> CGColor {
        var out = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { out = color.cgColor }
        return out
    }

    private static func loop(_ animation: CAAnimation, cycle: Double) -> CAAnimation {
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        // WindowServer's cost follows the frame rate: 30 at most.
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        animation.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: cycle)
        return animation
    }

    private func rebuild() {
        guard let root = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        defer { CATransaction.commit() }
        guard let plan, let window, window.occlusionState.contains(.visible) else { return }
        let scale = window.backingScaleFactor
        let blue = resolved(plan.blue)

        // Glow: a ring around each running box, breathing in opacity.
        for rect in plan.glows {
            let ring = CAShapeLayer()
            ring.contentsScale = scale
            ring.frame = bounds
            ring.path = CGPath(roundedRect: rect.insetBy(dx: -2.5, dy: -2.5), cornerWidth: plan.radius + 2.5, cornerHeight: plan.radius + 2.5, transform: nil)
            ring.fillColor = nil
            ring.strokeColor = blue
            ring.lineWidth = 3
            ring.shadowColor = blue
            ring.shadowRadius = 6
            ring.shadowOpacity = 0.8
            ring.shadowOffset = .zero
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.15
            pulse.toValue = 0.75
            pulse.duration = 1.4
            pulse.autoreverses = true
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ring.add(Self.loop(pulse, cycle: 2.8), forKey: "loop")
            root.addSublayer(ring)
        }

        // Flowing dashes: a dashed line one period longer than the wire, clipped to it, sliding one period.
        let period: CGFloat = 10
        for (a, b) in plan.flows {
            let horizontal = abs(a.y - b.y) < 0.5
            let length = horizontal ? abs(b.x - a.x) : abs(b.y - a.y)
            guard length > 1 else { continue }
            let clip = CALayer()
            clip.frame = horizontal ? CGRect(x: min(a.x, b.x), y: a.y - 1.5, width: length, height: 3) : CGRect(x: a.x - 1.5, y: min(a.y, b.y), width: 3, height: length)
            clip.masksToBounds = true
            let dash = CAShapeLayer()
            dash.contentsScale = scale
            let path = CGMutablePath()
            let forward = horizontal ? b.x >= a.x : b.y >= a.y
            if horizontal {
                dash.frame = CGRect(x: -period, y: 0, width: length + 2 * period, height: 3)
                path.move(to: CGPoint(x: 0, y: 1.5)); path.addLine(to: CGPoint(x: length + 2 * period, y: 1.5))
            } else {
                dash.frame = CGRect(x: 0, y: -period, width: 3, height: length + 2 * period)
                path.move(to: CGPoint(x: 1.5, y: 0)); path.addLine(to: CGPoint(x: 1.5, y: length + 2 * period))
            }
            dash.path = path
            dash.strokeColor = blue
            dash.lineWidth = 1.6
            dash.lineDashPattern = [5, 5]
            dash.fillColor = nil
            let slide = CABasicAnimation(keyPath: horizontal ? "transform.translation.x" : "transform.translation.y")
            slide.fromValue = forward ? 0 : period
            slide.toValue = forward ? period : 0
            slide.duration = 0.7
            clip.addSublayer(dash)
            dash.add(Self.loop(slide, cycle: 0.7), forKey: "loop")
            root.addSublayer(clip)
        }

        // Packets: a small bright dot travelling a lane's route, two to a route, half a cycle apart.
        for route in plan.packets where route.count >= 2 {
            var lengths: [CGFloat] = [0]
            for i in 1..<route.count { lengths.append(lengths[i - 1] + hypot(route[i].x - route[i - 1].x, route[i].y - route[i - 1].y)) }
            guard let total = lengths.last, total > 4 else { continue }
            let duration = max(1.3, min(1.5, Double(total) / 160))
            for copy in 0..<2 {
                let dot = CAShapeLayer()
                dot.contentsScale = scale
                dot.frame = CGRect(x: route[0].x - 2.6, y: route[0].y - 2.6, width: 5.2, height: 5.2)
                dot.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 5.2, height: 5.2), transform: nil)
                dot.fillColor = NSColor.white.cgColor
                dot.shadowColor = blue
                dot.shadowRadius = 4
                dot.shadowOpacity = 1
                dot.shadowOffset = .zero
                let move = CAKeyframeAnimation(keyPath: "transform")
                move.values = route.map { NSValue(caTransform3D: CATransform3DMakeTranslation($0.x - route[0].x, $0.y - route[0].y, 0)) }
                move.keyTimes = lengths.map { NSNumber(value: Double($0 / total)) }
                move.calculationMode = .linear
                move.duration = duration
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [0, 1, 1, 0]
                fade.keyTimes = [0, 0.12, 0.85, 1]
                fade.duration = duration
                let group = CAAnimationGroup()
                group.animations = [move, fade]
                group.duration = duration
                let looped = Self.loop(group, cycle: duration)
                looped.timeOffset += Double(copy) * duration / 2
                dot.add(looped, forKey: "loop")
                root.addSublayer(dot)
            }
        }
    }
}

// MARK: Clock

/// Once a second while the window can be seen; stopped while it is covered, minimised or on another Space, and
/// when no live view holds it.
@MainActor
final class PaneTicker: ObservableObject {
    @Published private(set) var now = Date().timeIntervalSince1970
    private var timer: Timer?
    private var users = 0
    private weak var window: NSWindow?
    private var observer: NSObjectProtocol?

    func retain() { users += 1; sync() }
    func release() { users = max(0, users - 1); sync() }

    func attach(_ window: NSWindow?) {
        guard window !== self.window else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        self.window = window
        if let window {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sync() }
            }
        }
        sync()
    }

    private var visible: Bool { window.map { $0.occlusionState.contains(.visible) } ?? true }

    private func sync() {
        if users > 0 && visible {
            guard timer == nil else { return }
            now = Date().timeIntervalSince1970
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.now = Date().timeIntervalSince1970 } }
            t.tolerance = 0.2
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else {
            timer?.invalidate()
            timer = nil
        }
    }
}

/// Hands the hosting window to a ticker.
struct WindowProbe: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void
    func makeNSView(context: Context) -> ProbeView { let v = ProbeView(); v.onWindow = onWindow; return v }
    func updateNSView(_ view: ProbeView, context: Context) { view.onWindow = onWindow }

    final class ProbeView: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = self.window
            DispatchQueue.main.async { [weak self] in self?.onWindow?(window) }
        }
    }
}
