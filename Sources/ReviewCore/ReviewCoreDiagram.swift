import Foundation

// The "core" picture of a running review: the final check is a glowing core in the middle; a ring of dots around it is
// one dot per reviewer, grouped into arcs by reviewer kind; the outer ring is one tick per changed file (grouped when
// there are too many to draw one each). This file is the pure part: where every dot, arc, tick and label goes, which
// state each is in, which beam and pulse is on screen right now, the text of the cards beside it and which shape
// (wide, tall, compact) a pane of a given size gets. Everything is a function of a `ReviewProgress` and a clock; a
// beam or a pulse exists only for something that happened: a reviewer's newest file, a report landing, the gate
// being written. Drawing lives in the app. No AppKit, no network.
//
// Coordinates are in "unit" space: the core at (0, 0), x to the right, y down, the outer ticks at radius ~300. The
// view scales them by `CoreFit.scale` and draws text at its own sizes, so labels stay readable at any scale.

public struct CorePoint: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static func polar(_ r: Double, _ degrees: Double) -> CorePoint {
        CorePoint(r * cos(degrees * .pi / 180), r * sin(degrees * .pi / 180))
    }
    public func lerp(_ to: CorePoint, _ t: Double) -> CorePoint { CorePoint(x + (to.x - x) * t, y + (to.y - y) * t) }
}

/// What a dot or a tick is showing.
public enum CoreFlow: Sendable, Equatable {
    /// Not started / not read: grey.
    case waiting
    /// Being read / at work: orange.
    case working
    /// Reported clean / checked: green.
    case done
    /// A should-fix finding: amber.
    case warning
    /// A blocking finding, or a reviewer that ended without a report: red.
    case blocking
}

public struct CoreDot: Sendable, Equatable {
    public var reviewer: Int
    public var kind: Int
    public var angle: Double
    public var at: CorePoint
    public var radius: Double
    public var flow: CoreFlow
}

public struct CoreArc: Sendable, Equatable {
    public enum State: Sendable, Equatable { case waiting, reading, done, failed }
    public var kind: Int
    public var area: String
    public var name: String
    public var total: Int
    public var done: Int
    public var reading: Int
    public var start: Double
    public var end: Double
    public var state: State
    /// The big kinds carry their label inside the ring; the small ones outside, at the arc's middle.
    public var labelInside: Bool
    public var labelAt: CorePoint
    /// -1 text ends at `labelAt`, 0 centred, 1 starts there.
    public var anchor: Int

    public var middle: Double { (start + end) / 2 }
    /// "18 of 44 done" inside; "1/3 · reading" outside.
    public var detail: String {
        if labelInside { return "\(done) of \(total) done" }
        switch state {
        case .reading: return "\(done)/\(total) · reading"
        case .waiting: return "\(done)/\(total) · waiting"
        case .done: return "\(done)/\(total) · done"
        case .failed: return "\(done)/\(total) · failed"
        }
    }
}

public struct CoreTick: Sendable, Equatable {
    public var angle: Double
    public var flow: CoreFlow
    /// An aggregate tick whose files are only partly reported.
    public var partial: Bool
    /// The files it stands for (indexes into the file map): one, or a group of neighbours in chunk order.
    public var files: [Int]
    public var inner: CorePoint
    public var outer: CorePoint
    public var aggregate: Bool { files.count > 1 }
}

/// A dashed line from the tick of the file a reviewer is reading to the reviewer's dot.
public struct CoreBeam: Sendable, Equatable {
    public var reviewer: Int
    public var from: CorePoint
    public var to: CorePoint
}

/// What the core is saying.
public enum CoreStage: Sendable, Equatable {
    /// Reading the PR or listing its files: no reviewers yet.
    case preparing(String)
    /// Reviewers at work: "21 / 50 reports in".
    case reviewing
    /// Every report is in: the final check is running.
    case checking
    /// The gate is written.
    case decided(MergeGate)
    /// The run ended without a result.
    case failed
    case cancelled
    case stalled(Int)
}

public struct CoreDiagram: Sendable, Equatable {
    public static let tickRadius = 300.0
    public static let dotRadius = 228.0
    public static let arcRadius = 205.0
    public static let coreRadius = 62.0
    public static let progressRadius = 76.0
    /// More files than this and a tick stands for a group: below it the ring keeps at least ~8 units between ticks.
    public static let maxTicks = 240
    /// The least an arc spans, so a kind with one reviewer still has room for its dot and its label.
    public static let minSpan = 24.0
    /// Gap kept free at both ends of an arc.
    static let pad = 6.0
    static let startAngle = -188.0
    /// The widest angle between a reviewer and the tick it reads for the beam to run to the tick itself.
    static let beamReach = 12.0

    public var arcs: [CoreArc] = []
    public var dots: [CoreDot] = []
    public var ticks: [CoreTick] = []
    public var beams: [CoreBeam] = []
    public var stage: CoreStage = .preparing("Starting")
    public var reportsIn = 0
    public var reviewersTotal = 0
    public var stopped = false
    public var decided: MergeGate?

    /// The furthest an outside label sits from the middle, up or down (unit space); 0 when every label is inside.
    public var labelReach: Double { arcs.filter { !$0.labelInside }.map { abs($0.labelAt.y) }.max() ?? 0 }

    public var fraction: Double { reviewersTotal == 0 ? 0 : Double(reportsIn) / Double(reviewersTotal) }

    // MARK: Words on the core

    public var coreTitle: String {
        switch stage {
        case .preparing(let what): return what.uppercased()
        case .reviewing, .checking: return "FINAL CHECK"
        case .decided(let gate): return gate.shortTitle.uppercased()
        case .failed: return "FAILED"
        case .cancelled: return "CANCELLED"
        case .stalled: return "STALLED"
        }
    }

    /// The big line: "21 / 50", or nothing when the colour and the symbol say it.
    public var coreFigure: String? {
        switch stage {
        case .reviewing, .checking: return "\(reportsIn) / \(reviewersTotal)"
        default: return nil
        }
    }

    public var coreCaption: String? {
        switch stage {
        case .reviewing: return "reports in"
        case .checking: return "checking"
        case .stalled(let seconds): return seconds >= 3600 ? "\(seconds / 3600)h \(seconds % 3600 / 60)m" : "\(max(1, seconds / 60))m quiet"
        default: return nil
        }
    }

    public var accessibilityText: String {
        let core: String
        switch stage {
        case .preparing(let what): core = what
        case .reviewing: return "\(reportsIn) of \(reviewersTotal) reports in"
        case .checking: core = "Final check running"
        case .decided(let gate): core = gate.title
        case .failed: core = "The review failed"
        case .cancelled: core = "The review was cancelled"
        case .stalled: core = "The review has gone quiet"
        }
        return core + ", \(reportsIn) of \(reviewersTotal) reports in"
    }

    // MARK: Building

    private static func rank(_ area: String) -> Int { ReviewProgress.areaOrder.firstIndex(of: area) ?? ReviewProgress.areaOrder.count }

    static func dotFlow(_ row: ReviewerRowInfo, stopped: Bool) -> CoreFlow {
        switch row.state {
        case .waiting: return .waiting
        case .running: return stopped ? .waiting : .working
        case .failed: return .blocking
        case .done:
            if (row.findings?.blocking ?? 0) > 0 { return .blocking }
            if (row.findings?.shouldFix ?? 0) > 0 { return .warning }
            return .done
        }
    }

    static func cellFlow(_ cell: ReviewFileCell, stopped: Bool) -> CoreFlow {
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

    static func worst(_ flows: [CoreFlow]) -> CoreFlow {
        if flows.contains(.blocking) { return .blocking }
        if flows.contains(.warning) { return .warning }
        if flows.contains(.working) { return .working }
        if flows.contains(.done) { return .done }
        return .waiting
    }

    /// The picture of `progress`. `stopped` is a run that ended without a result; `quiet` the seconds with no activity
    /// when the run has gone quiet (it is then shown as stalled).
    public static func make(progress: ReviewProgress, stopped: Bool = false, cancelled: Bool = false, quiet: Int? = nil) -> CoreDiagram {
        var out = CoreDiagram()
        let rows = progress.reviewers, cells = progress.fileMap
        out.stopped = stopped || cancelled
        out.reviewersTotal = rows.count
        out.reportsIn = rows.filter { $0.state == .done }.count
        out.decided = progress.gate

        // Kinds, in the usual order; the reviewers of a kind keep the order of their chunks.
        var areas: [String] = []
        for row in rows where !areas.contains(row.area) { areas.append(row.area) }
        areas.sort { a, b in rank(a) != rank(b) ? rank(a) < rank(b) : a < b }
        let members = areas.map { area in rows.indices.filter { rows[$0].area == area } }
        let counts = members.map(\.count)
        let total = max(1, counts.reduce(0, +))
        let k = max(1, areas.count)
        let minSpan = min(Self.minSpan, 360.0 * 0.6 / Double(k))
        let free = 360.0 - minSpan * Double(k)
        var angle = startAngle
        for (index, area) in areas.enumerated() {
            let list = members[index]
            let span = minSpan + free * Double(counts[index]) / Double(total)
            let start = angle, end = angle + span
            angle = end
            let flows = list.map { dotFlow(rows[$0], stopped: out.stopped) }
            let done = list.filter { rows[$0].state == .done }.count
            let reading = list.filter { rows[$0].state == .running && !out.stopped }.count
            let state: CoreArc.State = list.contains { rows[$0].state == .failed } ? .failed : done == list.count ? .done : reading > 0 ? .reading : .waiting
            let name = area.prefix(1).uppercased() + area.dropFirst()
            let inside = span > 150
            let mid = (start + end) / 2
            // The big kind's label sits inside the ring at the top when the arc passes there (clear of the beams), else at its middle.
            let labelAngle = inside ? [-90.0, 270.0].first { $0 >= start + 30 && $0 <= end - 30 } ?? mid : mid
            let labelAt = inside ? CorePoint.polar(150, labelAngle) : CorePoint.polar(346, mid)
            let cosine = cos(mid * .pi / 180)
            let anchor = inside ? 0 : cosine > 0.25 ? 1 : cosine < -0.25 ? -1 : 0
            out.arcs.append(CoreArc(kind: index, area: area, name: name, total: list.count, done: done, reading: reading, start: start, end: end, state: state,
                                    labelInside: inside, labelAt: labelAt, anchor: anchor))
            // The dots, evenly along the arc; smaller (and in two rows when it is that tight) the more there are.
            let usable = span - 2 * pad
            let pitch = usable / Double(max(1, list.count))
            let pitchLength = dotRadius * pitch * .pi / 180
            let twoRows = pitchLength < 6.5
            let size = max(1.6, min(7, (twoRows ? pitchLength * 2 : pitchLength) * 0.34))
            for (j, reviewer) in list.enumerated() {
                let a = start + pad + (Double(j) + 0.5) * pitch
                let r = twoRows ? dotRadius + (j % 2 == 0 ? -size * 1.4 : size * 1.4) : dotRadius
                out.dots.append(CoreDot(reviewer: reviewer, kind: index, angle: a, at: .polar(r, a), radius: size, flow: flows[j]))
            }
        }

        // Ticks: one per file, or one per group when there are more than `maxTicks`. The ring follows the chunk order, from
        // where the first reviewer arc starts, so a chunk's files sit about where its reviewers are.
        if !cells.isEmpty {
            let order = cells.indices.sorted { cells[$0].chunk != cells[$1].chunk ? cells[$0].chunk < cells[$1].chunk : $0 < $1 }
            let group = max(1, (cells.count + maxTicks - 1) / maxTicks)
            let n = (cells.count + group - 1) / group
            for t in 0..<n {
                let lo = t * group, hi = min(cells.count, lo + group)
                let members = Array(order[lo..<hi])
                let flows = members.map { cellFlow(cells[$0], stopped: out.stopped) }
                let flow = worst(flows)
                let reported = flows.filter { $0 == .done || $0 == .warning || $0 == .blocking }.count
                let a = startAngle + (Double(t) + 0.5) * 360 / Double(n)
                let long = flow != .waiting
                out.ticks.append(CoreTick(angle: a, flow: flow, partial: members.count > 1 && flow == .done && reported < members.count, files: members,
                                          inner: .polar(tickRadius, a), outer: .polar(long ? 316 : 310, a)))
            }
        }

        // Beams: a short line from the dot outward. When the tick of the file being read is close to the dot the beam
        // runs to it; otherwise it is a radial stub to the outer ring and the tick is simply lit. Never a chord.
        if !out.stopped {
            for dot in out.dots {
                let row = rows[dot.reviewer]
                guard row.state == .running, let file = row.currentFile, let ci = cells.firstIndex(where: { $0.path == file }),
                      let tick = out.ticks.first(where: { $0.files.contains(ci) }) else { continue }
                let gap = abs((tick.angle - dot.angle + 540).truncatingRemainder(dividingBy: 360) - 180)
                if gap <= beamReach { out.beams.append(CoreBeam(reviewer: dot.reviewer, from: .polar(298, tick.angle), to: dot.at)) }
                else { out.beams.append(CoreBeam(reviewer: dot.reviewer, from: .polar(298, dot.angle), to: dot.at)) }
            }
        }

        // The stage.
        let step = progress.steps.first { $0.state == .current }?.id
        if cancelled { out.stage = .cancelled }
        else if stopped { out.stage = .failed }
        else if let gate = progress.gate { out.stage = .decided(gate) }
        else if let quiet { out.stage = .stalled(quiet) }
        else if rows.isEmpty { out.stage = .preparing(step == "reading" || step == nil ? "Reading the PR" : step == "listing" || step == "reviewers" ? "Listing files" : "Starting") }
        else if out.reportsIn == rows.count || step == "final" || step == "result" { out.stage = .checking }
        else { out.stage = .reviewing }
        return out
    }

    /// A finished review's diagram for the summary badge: the same rings, no motion, every reviewer at its result.
    public static func finished(progress: ReviewProgress, gate: MergeGate) -> CoreDiagram {
        var p = progress
        p.gate = gate
        return make(progress: p)
    }
}

// MARK: Pulses

/// A bright head travelling from a reviewer to the core (a report), from a file to a reviewer (a step), or a ring
/// leaving the core (the verdict).
public struct CorePulse: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case reading, report, verdict }
    public var kind: Kind
    public var reviewer: Int?
    public var from: CorePoint
    public var to: CorePoint
    /// 0 at the start of the path, 1 at its end.
    public var progress: Double
    public var at: CorePoint { from.lerp(to, min(max(progress, 0), 1)) }
}

public enum CorePulses {
    public static let readSeconds: Double = 1.6
    public static let reportSeconds: Double = 2.4
    public static let verdictSeconds: Double = 2.6

    /// The pulses at `now`. A reviewer at work with a beam gets one for its newest step, a finished reviewer one for its
    /// report, the final check one for the gate being written; each lasts a couple of seconds from the event, so a run
    /// that ended long ago shows none. Nothing is shown for an event with no time.
    public static func active(_ d: CoreDiagram, progress: ReviewProgress, now: Double) -> [CorePulse] {
        var out: [CorePulse] = []
        guard !d.stopped else { return out }
        let edge = CoreDiagram.coreRadius + 8
        for dot in d.dots {
            let row = progress.reviewers[dot.reviewer]
            guard row.lastAt > 0 else { continue }
            let age = max(0, now - row.lastAt)
            switch row.state {
            case .running where age < readSeconds:
                if let beam = d.beams.first(where: { $0.reviewer == dot.reviewer }) {
                    out.append(CorePulse(kind: .reading, reviewer: dot.reviewer, from: beam.from, to: beam.to, progress: age / readSeconds))
                }
            case .done where age < reportSeconds:
                out.append(CorePulse(kind: .report, reviewer: dot.reviewer, from: dot.at, to: CorePoint.polar(edge, dot.angle), progress: age / reportSeconds))
            default: break
            }
        }
        if d.decided != nil, let at = progress.gateAt {
            let age = max(0, now - at)
            if age < verdictSeconds { out.append(CorePulse(kind: .verdict, reviewer: nil, from: CorePoint(0, 0), to: CorePoint(CoreDiagram.coreRadius * 3.2, 0), progress: age / verdictSeconds)) }
        }
        return out
    }

    /// Seconds from `now` until the newest pulse is over; 0 when none is running.
    public static func remaining(_ d: CoreDiagram, progress: ReviewProgress, now: Double) -> Double {
        guard !d.stopped else { return 0 }
        var longest = 0.0
        for dot in d.dots {
            let row = progress.reviewers[dot.reviewer]
            guard row.lastAt > 0 else { continue }
            let age = max(0, now - row.lastAt)
            if row.state == .running, d.beams.contains(where: { $0.reviewer == dot.reviewer }) { longest = max(longest, readSeconds - age) }
            if row.state == .done { longest = max(longest, reportSeconds - age) }
        }
        if d.decided != nil, let at = progress.gateAt { longest = max(longest, verdictSeconds - max(0, now - at)) }
        return max(0, longest)
    }
}

// MARK: Fit

/// How a pane of a given size is used.
public struct CoreFit: Sendable, Equatable {
    public enum Mode: Sendable, Equatable {
        /// The diagram on the left, the three cards in a column on the right.
        case wide
        /// The diagram on top, the cards in a row under it, then the findings so far.
        case tall
        /// Too small for a drawing: tiles and a file map instead.
        case compact
    }

    public var mode: Mode
    public var scale: Double
    /// The box the diagram needs at `scale`.
    public var width: Double
    public var height: Double

    public static let minScale = 0.42
    public static let maxScale = 2.2
    /// Width of the card column beside the diagram in the wide shape, and the gap before it.
    public static let sideWidth = 250.0
    public static let gap = 16.0
    /// Text beside the rings that does not scale (the side labels).
    static let labelRoom = 84.0

    /// Half the height the diagram needs at `scale`: the ticks reach 316 units, an outside label `labelY` units plus its two lines of text.
    static func halfHeight(scale s: Double, labelY: Double) -> Double { max(322 * s, labelY * s + 18) }

    /// The scale at which the diagram fits `width` x `height` (height may be infinite: nothing limits it).
    public static func scale(width: Double, height: Double, labelY: Double = 346) -> Double {
        let byWidth = (width / 2 - labelRoom) / 346
        let byHeight = min((height / 2 - 4) / 322, (height / 2 - 22) / max(labelY, 1))
        return min(maxScale, byWidth, byHeight)
    }

    public static func size(scale s: Double, labelY: Double = 346) -> (Double, Double) { (2 * (346 * s + labelRoom), 2 * halfHeight(scale: s, labelY: labelY) + 8) }

    /// The shape for a pane of `width` x `height` points (padding already taken off).
    public static func choose(width: Double, height: Double, labelY: Double = 346) -> CoreFit {
        let wide = scale(width: width - sideWidth - gap, height: height, labelY: labelY)
        if width / max(height, 1) >= 1.0, wide >= 0.55 {
            let (w, h) = size(scale: wide, labelY: labelY)
            return CoreFit(mode: .wide, scale: wide, width: w, height: h)
        }
        let tall = scale(width: width, height: .infinity, labelY: labelY)
        guard tall >= minScale else { return CoreFit(mode: .compact, scale: 0, width: width, height: 0) }
        let (w, h) = size(scale: tall, labelY: labelY)
        return CoreFit(mode: .tall, scale: tall, width: w, height: h)
    }
}

// MARK: The cards

public struct CoreFeedItem: Sendable, Equatable {
    public var title: String
    public var detail: String
    public var flow: CoreFlow
    /// Seconds since it happened; nil when the time is not known.
    public var ago: Double?
}

public enum CoreFeed {
    /// The newest events, newest first: a reviewer opening a file, a report landing, a reviewer ending without one.
    public static func items(progress: ReviewProgress, now: Double, limit: Int = 6) -> [CoreFeedItem] {
        var out: [CoreFeedItem] = []
        let rows = progress.reviewers.enumerated().filter { $0.element.lastAt > 0 || $0.element.state == .done || $0.element.state == .failed }
        let ordered = rows.sorted { a, b in
            if a.element.lastAt != b.element.lastAt { return a.element.lastAt > b.element.lastAt }
            return a.offset > b.offset
        }
        for (_, row) in ordered.prefix(limit) {
            let flow = CoreDiagram.dotFlow(row, stopped: false)
            let detail: String
            switch row.state {
            case .running: detail = row.currentFile.map { "opened " + $0 } ?? row.doing ?? "working"
            case .done: detail = "reported · " + findingsWords(row.findings)
            case .failed: detail = "ended without a report"
            case .waiting: detail = "waiting"
            }
            out.append(CoreFeedItem(title: row.chipTitle, detail: detail, flow: flow, ago: row.lastAt > 0 ? max(0, now - row.lastAt) : nil))
        }
        return out
    }

    /// "no findings", "1 should fix", "1 blocking, 2 findings".
    public static func findingsWords(_ f: ReportedFindings?) -> String {
        guard let f, f.total > 0 else { return "no findings" }
        if f.blocking > 0 { return "\(f.blocking) blocking" + (f.total > f.blocking ? " · \(f.total) in all" : "") }
        if f.shouldFix > 0 { return "\(f.shouldFix) should fix" + (f.total > f.shouldFix ? " · \(f.total) in all" : "") }
        return "\(f.total) finding\(f.total == 1 ? "" : "s")"
    }

    /// "now", "2s", "3m", "1h".
    public static func ago(_ seconds: Double?) -> String {
        guard let seconds else { return "" }
        if seconds < 2 { return "now" }
        if seconds < 60 { return "\(Int(seconds))s" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        return "\(Int(seconds / 3600))h"
    }
}

public struct CoreStats: Sendable, Equatable {
    public var filesChecked: Int
    public var filesTotal: Int
    public var reading: Int
    public var findings: ReportedFindings

    public init(progress: ReviewProgress, stopped: Bool = false) {
        filesChecked = progress.filesReported
        filesTotal = progress.fileMap.count
        reading = stopped ? 0 : progress.reviewers.filter { $0.state == .running }.count
        findings = progress.liveFindings
    }

    /// "1 blocking · 4 should fix"; "none so far" before any.
    public var findingsLine: String {
        var parts: [String] = []
        if findings.blocking > 0 { parts.append("\(findings.blocking) blocking") }
        if findings.shouldFix > 0 { parts.append("\(findings.shouldFix) should fix") }
        let rest = findings.nits + findings.preExisting
        if rest > 0 { parts.append("\(rest) minor") }
        return parts.isEmpty ? "none" : parts.joined(separator: " · ")
    }
}

extension ReviewProgress {
    /// The findings reviewers have reported so far, worst first (then in the order their reports were read), at most `limit`.
    public func reportedFindings(limit: Int = 8) -> (shown: [ReportedFinding], more: Int) {
        let sorted = reported.enumerated().sorted { a, b in
            a.element.severity != b.element.severity ? a.element.severity > b.element.severity : a.offset < b.offset
        }.map(\.element).filter { $0.severity >= .shouldFix }
        return (Array(sorted.prefix(limit)), max(0, sorted.count - limit))
    }
}

// MARK: Words for a reviewer

extension ReviewerRowInfo {
    /// "Security 2", with a "b" after a second pass.
    public var chipTitle: String { shortTitle + (pass > 1 ? " " + String(UnicodeScalar(UInt8(96 + min(pass, 26)))) : "") }

    /// The hover text of a dot.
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
