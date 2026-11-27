import Foundation

// The "circuit" picture of a running review: one pad per changed file (grouped by chunk), one chip per reviewer, one
// final-check block and the merge-gate pad, joined by traces. This file is the pure part: where every pad, chip,
// lane and trace goes, which state each trace is in, and which pulse is on a trace right now. Everything is a
// function of a `ReviewProgress` (the folder and the session files) and a clock; nothing is random or decorative, so
// a pulse exists only for something that happened: a reviewer's newest step, its report landing, the gate written.
// Drawing lives in the app. No AppKit, no network.

public struct CircuitPoint: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

public struct CircuitRect: Sendable, Equatable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
    public func contains(_ p: CircuitPoint) -> Bool { p.x >= x && p.x <= maxX && p.y >= y && p.y <= maxY }
}

/// What a pad, chip or trace is showing.
public enum CircuitFlow: Sendable, Equatable {
    /// Not started / not read: dim.
    case waiting
    /// Being read / at work: orange.
    case working
    /// Reported / checked: green.
    case done
    /// A should-fix finding landed on the file: amber.
    case warning
    /// A blocking finding landed on the file, or the reviewer ended without a report: red.
    case blocking
}

public enum CircuitTraceKind: Sendable, Equatable {
    /// Pad to the chunk's bus.
    case padStub
    /// The chunk's vertical bus (all its pads) and its trunk to the reviewers.
    case bus
    /// Chunk trunk to one reviewer's chip.
    case busToChip
    /// One reviewer's chip towards the final check.
    case chipToCheck
    /// The chunk's reports joining (large runs): one trace per chunk into the final check.
    case chunkReports
    /// The final check to the gate.
    case checkToGate
}

public struct CircuitTrace: Sendable, Equatable {
    public var id: String
    public var kind: CircuitTraceKind
    public var flow: CircuitFlow
    public var points: [CircuitPoint]
    /// The reviewer (index into `ReviewProgress.reviewers`) this trace belongs to, if one.
    public var reviewer: Int?
    public var chunk: Int?
}

public struct CircuitPad: Sendable, Equatable {
    /// Index into `ReviewProgress.fileMap`.
    public var file: Int
    public var chunk: Int
    public var rect: CircuitRect
    public var flow: CircuitFlow
}

public struct CircuitChunk: Sendable, Equatable {
    public var chunk: Int
    public var files: Int
    public var top: Double
    public var height: Double
    /// "Chunk 3 · 8 files", and a shorter one for a narrow column.
    public var label: String
    public var shortLabel: String
    /// Where the chunk's trunk runs: the middle of its chips.
    public var hubY: Double
}

public struct CircuitChip: Sendable, Equatable {
    /// Index into `ReviewProgress.reviewers`.
    public var reviewer: Int
    public var chunk: Int
    public var rect: CircuitRect
    public var compact: Bool
    public var flow: CircuitFlow
}

public enum CircuitCheck: Sendable, Equatable {
    /// The final check has not started.
    case idle
    /// It is running.
    case running
    case done
}

public struct ReviewCircuit: Sendable, Equatable {
    /// Narrowest width the picture is laid out in; below it the view keeps the tiles and the file map.
    public static let minWidth: Double = 480
    /// More reviewers than this: compact chips, and the reports join per chunk instead of one trace each.
    public static let roomyLimit = 12

    public var width: Double
    public var height: Double
    public var compact: Bool
    public var pads: [CircuitPad] = []
    public var chunks: [CircuitChunk] = []
    public var chips: [CircuitChip] = []
    public var traces: [CircuitTrace] = []
    public var processor: CircuitRect
    /// Left-side pins of the final-check block: one per reviewer (roomy) or one per chunk (compact).
    public var pins: [CircuitPoint] = []
    /// The gate pad; its `y` is where it sits in a roomy layout, see `gate(centerY:)` for a compact one.
    public var gate: CircuitRect
    /// The final-check block and the gate follow the visible part of a tall layout.
    public var sticky: Bool
    public var headings: [(String, Double)] = []
    public var check: CircuitCheck
    public var reportsIn: Int
    public var reviewersTotal: Int
    public var decided: MergeGate?
    public var stopped: Bool

    public static func == (a: Self, b: Self) -> Bool {
        a.width == b.width && a.height == b.height && a.pads == b.pads && a.chips == b.chips && a.traces == b.traces && a.processor == b.processor
            && a.gate == b.gate && a.check == b.check && a.reportsIn == b.reportsIn && a.decided == b.decided && a.stopped == b.stopped
    }

    // MARK: Words

    public var checkTitle: String { "Re-checks every finding" }

    public var checkDetail: String {
        switch check {
        case .running: return "Checking now"
        case .done: return "Done"
        case .idle: return "\(reportsIn) of \(reviewersTotal) reports in"
        }
    }

    public var gateTitle: String { decided?.shortTitle ?? "Merge gate" }
    public var gateDetail: String { decided != nil ? "" : stopped ? "no result" : "not decided yet" }

    // MARK: The gate and the way to it

    /// The gate pad centred on `centerY` (the visible middle, for a layout that scrolls).
    public func gate(centerY: Double) -> CircuitRect {
        var r = gate
        r.y = centerY - r.height / 2
        return r
    }

    /// The trace from the final check to the gate at `centerY`.
    public func gateTrace(centerY: Double) -> CircuitTrace {
        CircuitTrace(id: "gate", kind: .checkToGate, flow: decided == nil ? .waiting : .done,
                     points: [CircuitPoint(processor.maxX, centerY), CircuitPoint(gate.x, centerY)], reviewer: nil, chunk: nil)
    }

    /// The vertical middle a sticky block takes for a visible window `[offset, offset + visible]`, kept inside the block's own range.
    public func stickyMid(offset: Double, visible: Double) -> Double {
        guard sticky else { return processor.midY }
        let half = max(gate.height, 80) / 2
        return min(max(offset + visible / 2, processor.y + half), max(processor.maxY - half, processor.y + half))
    }

    // MARK: Hit testing

    public func pad(at p: CircuitPoint) -> Int? {
        pads.first { $0.rect.x - 1 <= p.x && p.x <= $0.rect.maxX + 1 && $0.rect.y - 1 <= p.y && p.y <= $0.rect.maxY + 1 }?.file
    }

    public func chip(at p: CircuitPoint) -> Int? { chips.first { $0.rect.contains(p) }?.reviewer }

    // MARK: Pulse paths

    /// The path a pulse takes from the files' bus into a reviewer's chip.
    public func readPath(reviewer: Int) -> [CircuitPoint]? {
        guard let t = traces.first(where: { $0.kind == .busToChip && $0.reviewer == reviewer }),
              let chip = chips.first(where: { $0.reviewer == reviewer }),
              let hub = chunks.first(where: { $0.chunk == chip.chunk }),
              let first = t.points.first else { return nil }
        // The chunk's trunk comes first: from the bus to where this reviewer's branch leaves it.
        return [CircuitPoint(busX, hub.hubY)] + (first.x > busX ? [first] : []) + t.points.dropFirst()
    }

    /// The path of a landed report: from the chip into the final check (through its chunk's trunk when the reports join per chunk).
    public func reportPath(reviewer: Int) -> [CircuitPoint]? {
        guard let t = traces.first(where: { $0.kind == .chipToCheck && $0.reviewer == reviewer }) else { return nil }
        guard compact, let chip = chips.first(where: { $0.reviewer == reviewer }),
              let join = traces.first(where: { $0.kind == .chunkReports && $0.chunk == chip.chunk }) else { return t.points }
        return t.points + join.points.dropFirst()
    }

    /// The path from the final check to the gate (at `centerY` when sticky).
    public func verdictPath(centerY: Double? = nil) -> [CircuitPoint] {
        let y = centerY ?? gate.midY
        return [CircuitPoint(processor.maxX, y), CircuitPoint(gate.x, y)]
    }

    var busX: Double = 0

    // MARK: Building

    private static func rank(_ area: String) -> Int { ReviewProgress.areaOrder.firstIndex(of: area) ?? ReviewProgress.areaOrder.count }

    static func flow(_ row: ReviewerRowInfo, stopped: Bool) -> CircuitFlow {
        switch row.state {
        case .waiting: return .waiting
        case .running: return stopped ? .waiting : .working
        case .done: return .done
        case .failed: return .blocking
        }
    }

    static func padFlow(_ cell: ReviewFileCell, stopped: Bool) -> CircuitFlow {
        if let severity = cell.severity {
            if severity == .blocking { return .blocking }
            if severity == .shouldFix { return .warning }
        }
        switch cell.state {
        case .unread: return .waiting
        case .reading: return stopped ? .waiting : .working
        case .reported: return .done
        }
    }

    /// The layout for `progress` in `width` points; nil when there is nothing to draw or `width` is under `minWidth`.
    public static func make(progress: ReviewProgress, width: Double, stopped: Bool = false) -> ReviewCircuit? {
        let rows = progress.reviewers, cells = progress.fileMap
        guard width >= minWidth, !(rows.isEmpty && cells.isEmpty) else { return nil }
        let compact = rows.count > roomyLimit

        // Chunks in order, each with its files and its reviewers (area order, then pass).
        var chunkNumbers = Set<Int>()
        for c in cells { chunkNumbers.insert(c.chunk) }
        for r in rows { chunkNumbers.insert(r.chunk) }
        let order = chunkNumbers.sorted()
        var filesOf: [Int: [Int]] = [:], reviewersOf: [Int: [Int]] = [:]
        for (i, c) in cells.enumerated() { filesOf[c.chunk, default: []].append(i) }
        for (i, r) in rows.enumerated() { reviewersOf[r.chunk, default: []].append(i) }
        for k in reviewersOf.keys {
            reviewersOf[k]!.sort { a, b in
                let ra = rank(rows[a].area), rb = rank(rows[b].area)
                return ra != rb ? ra < rb : rows[a].area != rows[b].area ? rows[a].area < rows[b].area : a < b
            }
        }

        // Pad grid per chunk.
        struct Grid { var size: Double; var pitch: Double; var cols: Int; var rows: Int; var width: Double; var height: Double }
        func grid(_ n: Int) -> Grid {
            guard n > 0 else { return Grid(size: 0, pitch: 0, cols: 0, rows: 0, width: 0, height: 0) }
            var size: Double = n <= 16 ? 12 : n <= 48 ? 9 : 7
            if compact { size = min(size, 9) }
            let gap: Double = size >= 12 ? 10 : size >= 9 ? 4 : 3
            let cols = compact ? (n <= 8 ? 4 : n <= 24 ? 8 : 12) : (n <= 8 ? 2 : n <= 16 ? 4 : n <= 48 ? 8 : 12)
            let used = min(cols, n), r = (n + cols - 1) / cols
            let pitch = size + gap
            let rowPitch = compact ? size + 3 : size + 8
            _ = rowPitch
            return Grid(size: size, pitch: pitch, cols: cols, rows: r, width: Double(used) * pitch - gap, height: Double(r) * (size + (compact ? 3 : 8)) - (compact ? 3 : 8))
        }
        let grids = order.map { grid(filesOf[$0]?.count ?? 0) }
        let padsW = max(grids.map(\.width).max() ?? 0, 24)

        // Heights.
        let chipPitch: Double = compact ? 30 : 58, chipH: Double = compact ? 24 : 44
        let labelH: Double = 16, bandGap: Double = compact ? 10 : 26
        var heights: [Double] = []
        for (n, k) in order.enumerated() {
            let count = reviewersOf[k]?.count ?? 0
            let chipsH = count > 0 ? Double(count - 1) * chipPitch + chipH : 0
            let padsH = grids[n].height
            heights.append(max(chipsH, labelH + (padsH > 0 ? padsH + 4 : 0), 24))
        }
        let rawHeight = heights.reduce(0, +) + bandGap * Double(max(order.count - 1, 0))

        // Pin and lane budget (roomy): one pin per reviewer, lanes by direction.
        let pinPitch: Double = 16.5
        let pinCount = compact ? 0 : rows.count
        let procH: Double = compact ? 0 : max(170, Double(max(pinCount - 1, 0)) * pinPitch + 48)
        let lead = compact ? 0 : max(0, (procH + 8 - rawHeight) / 2)
        let height = max(rawHeight, compact ? 0 : procH + 8) + (compact ? 0 : 0)

        // Y of every band and chip.
        var tops: [Double] = []
        var y = lead
        for h in heights { tops.append(y); y += h + bandGap }
        var chipRects: [Int: CircuitRect] = [:]
        var hubs: [Int: Double] = [:]
        for (n, k) in order.enumerated() {
            let list = reviewersOf[k] ?? []
            let chipsH = list.isEmpty ? 0 : Double(list.count - 1) * chipPitch + chipH
            let start = tops[n] + (heights[n] - chipsH) / 2
            for (j, r) in list.enumerated() { chipRects[r] = CircuitRect(x: 0, y: start + Double(j) * chipPitch, width: 0, height: chipH) }
            hubs[k] = list.isEmpty ? tops[n] + heights[n] / 2 : start + chipsH / 2
        }

        // Lanes (roomy): which chips go down or up to their pin, and the lane of each.
        let centre = lead + rawHeight / 2
        let sortedChips: [Int] = order.flatMap { reviewersOf[$0] ?? [] }
        var pinY: [Int: Double] = [:]
        for (j, r) in sortedChips.enumerated() { pinY[r] = centre - Double(max(pinCount - 1, 0)) * pinPitch / 2 + Double(j) * pinPitch }
        var down: [Int] = [], up: [Int] = []
        for r in sortedChips {
            let cy = chipRects[r]!.midY, py = pinY[r] ?? cy
            if abs(cy - py) < 0.5 { continue }
            if cy < py { down.append(r) } else { up.append(r) }
        }
        var lane: [Int: Int] = [:]
        for (k, r) in down.reversed().enumerated() { lane[r] = k }
        for (k, r) in up.enumerated() { lane[r] = k }
        let laneCount = compact ? 1 : max(down.count, up.count, 1)

        // Columns. The roomy sizes first; a narrower width takes the next, tighter level, and the widest level that
        // fits is used with what is left over shared out.
        struct Level { var chipW: Double; var step: Double; var procW: Double; var gateW: Double; var gateGap: Double; var busGap: Double; var spineGap: Double }
        let levels = [Level(chipW: 150, step: 7, procW: 122, gateW: 88, gateGap: 26, busGap: 22, spineGap: 28),
                      Level(chipW: 136, step: 5, procW: 116, gateW: 84, gateGap: 18, busGap: 18, spineGap: 26),
                      Level(chipW: 124, step: 4, procW: 110, gateW: 80, gateGap: 14, busGap: 14, spineGap: 24)]
        let x0: Double = 6, rightPad: Double = 6
        func lanesWidth(_ l: Level) -> Double { compact ? 32.0 : 14 + Double(laneCount) * l.step + 4 }
        func total(_ l: Level) -> Double { x0 + padsW + l.busGap + l.spineGap + l.chipW + 6 + lanesWidth(l) + l.procW + l.gateGap + l.gateW + rightPad }
        guard let level = levels.first(where: { total($0) <= width }) else { return nil }
        let procW = level.procW, gateW = level.gateW, busGap = level.busGap, spineGap = level.spineGap, step = level.step
        var chipW = level.chipW
        var slack = width - total(level)
        // Spare width: first room for the chunk labels, then wider chips, then air before the gate.
        let padsExtra = min(slack * 0.4, 40); slack -= padsExtra
        let widen = level.chipW == 150 ? min(slack * 0.5, 40) : 0
        chipW += widen; slack -= widen
        let gateExtra = min(slack, 30)

        let busX = x0 + padsW + padsExtra + busGap
        let chipX = busX + spineGap
        let chipRight = chipX + chipW
        let lanesW = lanesWidth(level)
        let procX = chipRight + 6 + lanesW
        let gateX = procX + procW + level.gateGap + gateExtra

        var out = ReviewCircuit(width: width, height: height, compact: compact,
                                processor: CircuitRect(x: procX, y: compact ? 0 : centre - procH / 2, width: procW, height: compact ? height : procH),
                                gate: CircuitRect(x: gateX, y: centre - 32, width: gateW, height: 64), sticky: compact,
                                check: .idle, reportsIn: progress.reviewersDone, reviewersTotal: rows.count, decided: progress.gate, stopped: stopped)
        out.busX = busX
        out.headings = [("FILES", x0), ("REVIEWERS", chipX), ("FINAL CHECK", procX), ("RESULT", gateX)]
        if let final = progress.steps.first(where: { $0.id == "final" }) {
            out.check = final.state == .done ? .done : final.state == .current && !stopped ? .running : .idle
        }

        // Chunks, pads and the traces on the file side.
        for (n, k) in order.enumerated() {
            let g = grids[n], files = filesOf[k] ?? [], count = files.count
            out.chunks.append(CircuitChunk(chunk: k, files: count, top: tops[n], height: heights[n],
                                           label: "Chunk \(k) · \(count) file\(count == 1 ? "" : "s")", shortLabel: "Chunk \(k)", hubY: hubs[k]!))
            let padsTop = tops[n] + labelH + 4 + max(0, (heights[n] - labelH - 4 - g.height) / 2)
            let rowPitch = g.size + (compact ? 3 : 8)
            var minY = Double.infinity, maxY = -Double.infinity
            for (i, f) in files.enumerated() {
                let col = i % g.cols, row = i / g.cols
                let rect = CircuitRect(x: x0 + Double(col) * g.pitch, y: padsTop + Double(row) * rowPitch, width: g.size, height: g.size)
                let flow = padFlow(cells[f], stopped: stopped)
                out.pads.append(CircuitPad(file: f, chunk: k, rect: rect, flow: flow))
                minY = min(minY, rect.midY); maxY = max(maxY, rect.midY)
                // The stub reaches the next pad in its row, or the bus.
                let lastInRow = col == g.cols - 1 || i == files.count - 1
                let endX = lastInRow ? busX : rect.x + g.pitch
                out.traces.append(CircuitTrace(id: "pad-\(f)", kind: .padStub, flow: flow, points: [CircuitPoint(rect.maxX, rect.midY), CircuitPoint(endX, rect.midY)], reviewer: nil, chunk: k))
            }
            let hub = hubs[k]!
            let ys = files.isEmpty ? [hub] : [minY, maxY, hub]
            let anyReading = files.contains { cells[$0].state == .reading } && !stopped
            let allChecked = !files.isEmpty && files.allSatisfy { cells[$0].state == .reported }
            let busFlow: CircuitFlow = anyReading ? .working : allChecked ? .done : .waiting
            out.traces.append(CircuitTrace(id: "bus-\(k)", kind: .bus, flow: busFlow,
                                           points: [CircuitPoint(busX, ys.min()!), CircuitPoint(busX, ys.max()!)], reviewer: nil, chunk: k))
            let list = reviewersOf[k] ?? []
            if !list.isEmpty {
                let spineX = chipX - 14
                out.traces.append(CircuitTrace(id: "trunk-\(k)", kind: .bus, flow: busFlow, points: [CircuitPoint(busX, hub), CircuitPoint(spineX, hub)], reviewer: nil, chunk: k))
                for r in list {
                    let rect = CircuitRect(x: chipX, y: chipRects[r]!.y, width: chipW, height: chipH)
                    let f = flow(rows[r], stopped: stopped)
                    out.chips.append(CircuitChip(reviewer: r, chunk: k, rect: rect, compact: compact, flow: f))
                    out.traces.append(CircuitTrace(id: "in-\(r)", kind: .busToChip, flow: f,
                                                   points: [CircuitPoint(spineX, hub), CircuitPoint(spineX, rect.midY), CircuitPoint(chipX - 6, rect.midY)], reviewer: r, chunk: k))
                }
            }
        }

        // The traces on the report side.
        let laneStart = chipRight + 6 + 14
        if compact {
            let spineX = chipRight + 6 + 10
            for k in order {
                let list = reviewersOf[k] ?? []
                guard !list.isEmpty else { continue }
                let hub = hubs[k]!
                var flows: [CircuitFlow] = []
                for r in list {
                    let f = flow(rows[r], stopped: stopped)
                    flows.append(f)
                    let yy = chipRects[r]!.midY
                    out.traces.append(CircuitTrace(id: "out-\(r)", kind: .chipToCheck, flow: f,
                                                   points: [CircuitPoint(chipRight + 6, yy), CircuitPoint(spineX, yy)], reviewer: r, chunk: k))
                }
                let ys = list.map { chipRects[$0]!.midY } + [hub]
                let joined: CircuitFlow = flows.contains(.working) ? .working : flows.allSatisfy { $0 == .done } ? .done : flows.contains(.blocking) ? .blocking : .waiting
                if list.count > 1 {
                    out.traces.append(CircuitTrace(id: "spine-\(k)", kind: .chunkReports, flow: joined, points: [CircuitPoint(spineX, ys.min()!), CircuitPoint(spineX, ys.max()!)], reviewer: nil, chunk: k))
                }
                out.traces.append(CircuitTrace(id: "join-\(k)", kind: .chunkReports, flow: joined, points: [CircuitPoint(spineX, hub), CircuitPoint(procX - 8, hub)], reviewer: nil, chunk: k))
                out.pins.append(CircuitPoint(procX - 8, hub))
            }
        } else {
            for (j, r) in sortedChips.enumerated() {
                let yy = chipRects[r]!.midY, py = pinY[r]!
                let f = flow(rows[r], stopped: stopped)
                var pts = [CircuitPoint(chipRight + 6, yy)]
                if let l = lane[r] {
                    let lx = laneStart + Double(l) * step
                    pts += [CircuitPoint(lx, yy), CircuitPoint(lx, py)]
                }
                pts.append(CircuitPoint(procX - 8, py))
                out.traces.append(CircuitTrace(id: "out-\(r)", kind: .chipToCheck, flow: f, points: pts, reviewer: r, chunk: rows[r].chunk))
                out.pins.append(CircuitPoint(procX - 8, py))
                _ = j
            }
        }
        out.traces.append(out.gateTrace(centerY: out.sticky ? out.processor.midY : out.gate.midY))
        return out
    }
}

// MARK: Pulses

/// A bright head with a short tail on one trace.
public struct CircuitPulse: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case reading, report, verdict }
    public var kind: Kind
    public var reviewer: Int?
    public var path: [CircuitPoint]
    /// 0 at the start of the path, 1 at its end.
    public var progress: Double
}

public enum CircuitPulses {
    /// How long a pulse takes to cross its trace.
    public static let readSeconds: Double = 1.6
    public static let reportSeconds: Double = 2.4
    public static let verdictSeconds: Double = 2.6

    /// The pulses on the traces at `now`. A reviewer at work gets one for its newest step, a finished reviewer one
    /// for its report, the final check one for the gate being written; each lasts a couple of seconds from the event,
    /// so a run that ended long ago shows none. Nothing is shown for an event with no time.
    public static func active(_ circuit: ReviewCircuit, progress: ReviewProgress, now: Double, gateCenterY: Double? = nil) -> [CircuitPulse] {
        var out: [CircuitPulse] = []
        if !circuit.stopped {
            for (i, row) in progress.reviewers.enumerated() where row.lastAt > 0 {
                let age = max(0, now - row.lastAt)
                switch row.state {
                case .running where age < readSeconds:
                    if let path = circuit.readPath(reviewer: i) { out.append(CircuitPulse(kind: .reading, reviewer: i, path: path, progress: age / readSeconds)) }
                case .done where age < reportSeconds:
                    if let path = circuit.reportPath(reviewer: i) { out.append(CircuitPulse(kind: .report, reviewer: i, path: path, progress: age / reportSeconds)) }
                default: break
                }
            }
            if circuit.decided != nil, let at = progress.gateAt {
                let age = max(0, now - at)
                if age < verdictSeconds { out.append(CircuitPulse(kind: .verdict, reviewer: nil, path: circuit.verdictPath(centerY: gateCenterY), progress: age / verdictSeconds)) }
            }
        }
        return out
    }

    /// Seconds from `now` until the newest pulse is over; 0 when none is running.
    public static func remaining(_ circuit: ReviewCircuit, progress: ReviewProgress, now: Double) -> Double {
        var longest = 0.0
        for row in progress.reviewers where row.lastAt > 0 {
            let age = max(0, now - row.lastAt)
            if row.state == .running { longest = max(longest, readSeconds - age) }
            if row.state == .done { longest = max(longest, reportSeconds - age) }
        }
        if circuit.decided != nil, let at = progress.gateAt { longest = max(longest, verdictSeconds - max(0, now - at)) }
        return circuit.stopped ? 0 : max(0, longest)
    }
}

// MARK: Paths

public enum CircuitPath {
    public static func length(_ points: [CircuitPoint]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// The point `t` (0...1) of the way along the polyline.
    public static func point(_ points: [CircuitPoint], at t: Double) -> CircuitPoint {
        guard let first = points.first else { return CircuitPoint(0, 0) }
        var left = min(max(t, 0), 1) * length(points)
        for (a, b) in zip(points, points.dropFirst()) {
            let d = hypot(b.x - a.x, b.y - a.y)
            if left <= d || d == 0 && left == 0 { let f = d == 0 ? 0 : left / d; return CircuitPoint(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f) }
            left -= d
        }
        return points.last ?? first
    }
}

// MARK: Words for a chip

extension ReviewerRowInfo {
    /// "Security 2", with a "b" after a second pass: the name on the chip.
    public var chipTitle: String { shortTitle + (pass > 1 ? " " + String(UnicodeScalar(UInt8(96 + min(pass, 26)))) : "") }

    /// Under the name: the result when done, the file it is on when working, "Waiting" otherwise.
    public func chipDetail(stopped: Bool) -> String {
        switch state {
        case .waiting: return "Waiting"
        case .running:
            if stopped { return "Stopped" }
            return currentFile ?? doing.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Working"
        case .done:
            let n = findings?.total ?? 0
            return n == 0 ? "No findings" : "\(n) finding\(n == 1 ? "" : "s")"
        case .failed: return "No report"
        }
    }

    /// A short mark for a compact chip: a count, the file's name, or nothing.
    public func compactDetail(stopped: Bool) -> String {
        switch state {
        case .waiting: return ""
        case .running: return stopped ? "" : (currentFile?.components(separatedBy: "/").last ?? "")
        case .done: let n = findings?.total ?? 0; return n == 0 ? "" : "\(n)"
        case .failed: return ""
        }
    }

    /// The hover text of a chip.
    public func chipTooltip(stopped: Bool) -> String {
        var lines = [title + (pass > 1 ? " (second pass)" : "")]
        switch state {
        case .waiting: lines.append("Waiting to start")
        case .running:
            lines.append(stopped ? "Stopped" : currentFile.map { "Reading \($0)" } ?? doing.map { "Working: \($0)" } ?? "Working")
            lines.append("\(filesRead) of \(filesGiven) files opened")
        case .done: lines.append("\(filesReported ?? 0) of \(filesGiven) files reported · \(findings?.text ?? "none")")
        case .failed: lines.append("The reviewer stopped without writing its report")
        }
        return lines.joined(separator: "\n")
    }
}
