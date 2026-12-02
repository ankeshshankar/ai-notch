import AppKit
import ReviewCore
import SwiftUI

// The activity section of the live review view: one lane per agent at work, read from each agent's own session
// file. A lane's dot pulses while its agent works (a LoopLayer, so the render server runs it at 30 fps and stops it
// while the window is hidden); its bars are its own tool calls in ten-second slices, fixed to the clock, so with
// the one-second tick they scroll left as time passes; its action line types in when the step changes. Nothing
// moves on made-up data. The tick stops while the window cannot be seen. Reduce Motion keeps the bars still between
// slices, and drops the typing and the pulses. A failed run keeps its lanes as they were, greyed.

struct ActivityLanes: View {
    var progress: ReviewProgress
    var since: Double?
    var stopped: Bool
    var fixedNow: Double?
    @State private var visible = true

    /// Dev: `--lanes-info` opens the explainer, for a snapshot.
    @MainActor static var previewInfoOpen = false

    var body: some View {
        TimelineView(LiveTick(paused: stopped || fixedNow != nil || !visible)) { context in
            let clock = fixedNow ?? context.date.timeIntervalSince1970
            // A stopped run is read at its last step: its lanes freeze as they were.
            let now = stopped ? (progress.live?.lastStepAt ?? clock) : clock
            if let board = ReviewLaneBoard.make(progress, now: now, stopped: stopped) {
                LaneBoardView(board: board, now: now, notice: stopped ? nil : progress.notice(now: now, since: since), still: stopped || Motion.reduce)
            } else if !stopped {
                fallback(now: now)
            }
        }
        .background(WindowVisibilityReader(visible: $visible))
    }

    /// Without a session file: the "Now" line from the folder and the hook alone.
    private func fallback(now: Double) -> some View {
        let notice = progress.notice(now: now, since: since)
        return HStack(spacing: 6) {
            Text("Now").font(Typo.label(.semibold)).foregroundStyle(Palette.ink3)
            Text(notice == .closing ? "Every step is done; waiting for the run to close" + (since.map { " · " + ReviewProgress.clock(now - $0) } ?? "")
                 : progress.nowLine(elapsed: since.map { now - $0 })).font(Typo.label()).foregroundStyle(Palette.ink2).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let notice { LiveNoticeLine(notice: notice) }
        }
    }
}

/// One entry a second while live; a single entry while paused (hidden window, stopped run, replay).
struct LiveTick: TimelineSchedule {
    var paused: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next: Date? = startDate
        let paused = paused
        return AnyIterator {
            defer { next = paused ? nil : next?.addingTimeInterval(1) }
            return next
        }
    }
}

/// Reports whether the hosting window can be seen (not covered, not minimised, not on another Space).
struct WindowVisibilityReader: NSViewRepresentable {
    @Binding var visible: Bool

    func makeNSView(context: Context) -> VisibilityView {
        let view = VisibilityView()
        view.onChange = { value in if visible != value { visible = value } }
        return view
    }

    func updateNSView(_ view: VisibilityView, context: Context) {
        view.onChange = { value in if visible != value { visible = value } }
    }

    final class VisibilityView: NSView {
        var onChange: ((Bool) -> Void)?
        private var token: NSObjectProtocol?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token); self.token = nil }
            guard let window else { return }
            token = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }
            report()
        }

        private func report() {
            let value = window.map { $0.occlusionState.contains(.visible) } ?? false
            DispatchQueue.main.async { [weak self] in self?.onChange?(value) }
        }

        deinit { if let token { NotificationCenter.default.removeObserver(token) } }
    }
}

extension LaneKind {
    var colorNS: NSColor {
        switch self {
        case .lead: return Palette.laneLeadNS
        case .correctness: return Palette.laneCorrectnessNS
        case .perf: return Palette.lanePerfNS
        case .security: return Palette.laneSecurityNS
        case .data: return Palette.laneDataNS
        case .tests: return Palette.laneTestsNS
        case .compat: return Palette.laneCompatNS
        case .conventions: return Palette.laneConventionsNS
        case .finalCheck: return Palette.laneFinalNS
        case .other: return Palette.laneOtherNS
        }
    }

    var color: Color { Color(nsColor: colorNS) }
}

struct LaneBoardView: View {
    var board: ReviewLaneBoard
    var now: Double
    var notice: ReviewNotice?
    /// No motion: a stopped run (greyed too) or Reduce Motion.
    var still: Bool
    @State private var width: Double = 0

    private var grey: Bool { board.phase == .stopped }

    /// Tallest slice over the lanes shown, so bars compare across lanes; at least 3 so one step is not a full bar.

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            VStack(spacing: 3) {
                ForEach(board.lanes) { lane in
                    LaneRow(lane: lane, now: now, width: width, paths: board.paths, grey: grey, still: still, compact: board.compact)
                }
            }
            .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { width = $0 }
            if !board.done.isEmpty || !board.waiting.isEmpty || !board.skipped.isEmpty { footer.padding(.top, 2) }
        }
        .opacity(grey ? 0.7 : 1)
    }

    private var header: some View {
        HStack(spacing: 6) {
            ZStack {
                if grey {
                    Circle().fill(Palette.ink3).frame(width: 7, height: 7)
                } else if board.phase == .closing {
                    Circle().fill(Palette.done).frame(width: 7, height: 7)
                } else if case .quiet(let seconds)? = notice, Double(seconds) >= ReviewNotice.stuckAfter {
                    Circle().fill(Palette.waiting).frame(width: 7, height: 7)
                } else {
                    LoopLayer(kind: .dot, color: Palette.liveNS, animated: !still).frame(width: 7, height: 7)
                }
            }
            .frame(width: 12, height: 12).decorative()
            Text(grey ? "Stopped" : board.phase == .closing ? "Done" : "Live").font(Typo.label(.semibold)).foregroundStyle(grey ? Palette.ink3 : Palette.ink)
            Text(grey ? "As it stood at the end" : board.headline).font(Typo.label()).foregroundStyle(Palette.ink2).lineLimit(1)
            if case .quiet? = notice { LiveNoticeLine(notice: notice!) }
            Spacer(minLength: 6)
            Text("\(board.stepsInWindow) step\(board.stepsInWindow == 1 ? "" : "s") · 5 min").font(Typo.label(digits: true)).foregroundStyle(Palette.ink3).lineLimit(1)
            LanesInfoMark()
        }
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        PRReviewFlow(spacing: 10, rowSpacing: 3) {
            if !board.done.isEmpty {
                Text("Done").font(Typo.label(.bold)).foregroundStyle(Palette.ink3)
                ForEach(Array(board.done.enumerated()), id: \.offset) { _, item in
                    let tone = item.failed ? Palette.failed : item.findings == 0 ? Palette.done : Palette.waiting
                    HStack(spacing: 4) {
                        Circle().fill(tone).frame(width: 6, height: 6).decorative()
                        Text(item.title).font(Typo.label(.semibold)).foregroundStyle(Palette.ink2)
                        Text(item.result).font(Typo.label()).foregroundStyle(tone)
                    }
                    .fixedSize()
                    .ax(item.title, value: item.result)
                }
            }
            if !board.waiting.isEmpty {
                Text("Waiting").font(Typo.label(.bold)).foregroundStyle(Palette.ink3).padding(.leading, board.done.isEmpty ? 0 : 6)
                Text(board.waiting.joined(separator: " · ")).font(Typo.label()).foregroundStyle(Palette.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                    .ax("Waiting", value: board.waiting.joined(separator: ", "))
            }
            if !board.skipped.isEmpty {
                Text("Not run").font(Typo.label(.bold)).foregroundStyle(Palette.ink3).padding(.leading, board.done.isEmpty && board.waiting.isEmpty ? 0 : 6)
                Text(board.skipped.joined(separator: " · ") + " · \(board.ran) of \(board.total) ran").font(Typo.label()).foregroundStyle(Palette.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                    .ax("Not run", value: board.skipped.joined(separator: ", ") + ", \(board.ran) of \(board.total) ran")
            }
        }
    }
}

struct LaneRow: View {
    var lane: ReviewLane
    var now: Double
    /// The lanes' width; 0 before the first layout.
    var width: Double
    var paths: Set<String>
    var grey: Bool
    var still: Bool
    /// Many lanes: a shorter row, so the whole board stays within reach.
    var compact = false

    // Fixed columns, so the bars never run into the count: dot, name, action, then the bars fill the rest up to the count.
    private static let dotW = 14.0, nameW = 92.0, countW = 72.0, gap = 8.0, pad = 8.0
    static let height = 40.0, barsH = 28.0
    static let compactHeight = 26.0, compactBarsH = 18.0
    private var height: Double { compact ? Self.compactHeight : Self.height }
    private var barsH: Double { compact ? Self.compactBarsH : Self.barsH }

    private var rest: Double { max(0, width - 2 * Self.pad - Self.dotW - Self.nameW - Self.countW - 4 * Self.gap) }
    private var actionW: Double { min(300, max(min(200, rest * 0.5), rest * 0.3)).rounded(.down) }
    private var barsW: Double { max(0, rest - actionW) }
    /// Characters that fit the action column at the label size.
    private var budget: Int { max(12, Int(actionW / 5.9)) }

    private var tone: Color { grey ? Palette.ink3 : lane.kind.color }
    private var quiet: Int? { lane.quietFor(now: now) }
    private var pulsing: Bool { !grey && lane.pulses(now: now) }

    var body: some View {
        let line = lane.line(budget: budget, paths: paths)
        HStack(spacing: Self.gap) {
            dot.frame(width: Self.dotW, height: Self.dotW)
            Text(lane.title).font(Typo.label(.semibold)).foregroundStyle(lane.working || grey ? Palette.ink : Palette.ink2)
                .lineLimit(1).truncationMode(.middle).frame(width: Self.nameW, alignment: .leading)
            HStack(spacing: 6) {
                TypingLine(text: line, key: lane.line(budget: 400, paths: paths), animate: !still && pulsing, caret: tone,
                           color: lane.note != nil && !lane.working ? Palette.done : Palette.ink2)
                if let quiet, !grey {
                    Text(LaneText.quiet(quiet)).font(Typo.label(.semibold)).foregroundStyle(Palette.waiting).lineLimit(1).fixedSize()
                }
                Spacer(minLength: 0)
            }
            .frame(width: actionW, alignment: .leading)
            .clipped()
            LaneBars(buckets: LaneBuckets.make(lane.times, now: now, slices: LaneBuckets.slices(width: barsW)), tone: tone, glow: pulsing && !grey && !compact, still: still)
                .frame(width: barsW, height: barsH)
                .clipShape(Rectangle())
            Text("\(lane.steps) step\(lane.steps == 1 ? "" : "s")").font(Typo.label(.semibold, digits: true)).foregroundStyle(Palette.ink3)
                .lineLimit(1).frame(width: Self.countW, alignment: .trailing)
        }
        .padding(.horizontal, Self.pad)
        .frame(height: height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.lane))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lane.title)
        .accessibilityValue(lane.line(budget: 400, paths: paths) + ". \(lane.steps) steps" + (quiet.map { ". " + LaneText.quiet($0) } ?? "") + (grey ? ". Stopped" : ""))
    }

    @ViewBuilder private var dot: some View {
        ZStack {
            if pulsing {
                LoopLayer(kind: .ring(lineWidth: 1.6), color: lane.kind.colorNS, animated: !still)
            }
            Circle().fill(tone.opacity(lane.working ? 1 : 0.5)).frame(width: 6, height: 6)
        }
        .decorative()
    }
}

/// A lane's bars: oldest on the left, faint, the newest on the right; the newest slice slides in from the right edge.
struct LaneBars: View {
    var buckets: LaneBuckets
    var tone: Color
    var glow: Bool
    var still: Bool

    var body: some View {
        Canvas { context, size in
            let n = buckets.counts.count
            guard n > 1, size.width > 0 else { return }
            let phase = still ? 1 : buckets.phase
            let step = size.width / Double(n - 1)
            let barW = max(1, step * 0.66)
            // Scaled to this lane's own busiest slice, never across lanes.
            let top = buckets.scaleTop
            let minH = 3.0
            let newestLit = buckets.counts.indices.suffix(3).last { buckets.counts[$0] > 0 }
            for (i, count) in buckets.counts.enumerated() {
                let x = LaneBuckets.x(index: i, count: n, width: size.width, phase: phase)
                guard x + barW > 0, x < size.width else { continue }
                let fade = 0.6 + 0.4 * Double(i) / Double(n - 1)
                if count == 0 {
                    context.fill(Path(CGRect(x: x, y: size.height - 1.5, width: barW, height: 1.5)), with: .color(tone.opacity(0.22 * fade)))
                    continue
                }
                let h = minH + (size.height - minH) * LaneBuckets.level(count, top: top)
                let rect = CGRect(x: x, y: size.height - h, width: barW, height: h)
                let path = Path(roundedRect: rect, cornerRadius: min(2.5, barW / 2))
                if glow, i == newestLit {
                    context.drawLayer { layer in
                        layer.addFilter(.blur(radius: 4))
                        layer.fill(path, with: .color(tone.opacity(0.9)))
                    }
                }
                context.fill(path, with: .linearGradient(Gradient(colors: [tone.opacity(fade), tone.opacity(0.45 * fade)]),
                                                         startPoint: CGPoint(x: x, y: rect.minY), endPoint: CGPoint(x: x, y: size.height)))
            }
        }
        .decorative()
    }
}

/// The action line; a new step types in from where it differs from the last one.
struct TypingLine: View {
    var text: String
    /// The untruncated step: a new key types, a new width does not.
    var key: String
    var animate: Bool
    var caret: Color
    var color: Color
    @State private var shown = Int.max
    @State private var last = ""

    var body: some View {
        let visible = shown >= text.count ? text : String(text.prefix(shown))
        HStack(spacing: 1) {
            Text(visible).font(Typo.label()).foregroundStyle(color).lineLimit(1).truncationMode(.middle)
            if shown < text.count { Rectangle().fill(caret).frame(width: 1.5, height: 11).decorative() }
        }
        .task(id: key) { await type() }
    }

    private func type() async {
        defer { last = key }
        guard animate, !last.isEmpty, last != key else { shown = .max; return }
        let common = zip(last, key).prefix { $0 == $1 }.count
        let from = min(common, text.count)
        let remaining = text.count - from
        guard remaining > 0 else { shown = .max; return }
        // At most 16 frames, about half a second, whatever the length.
        let frames = min(remaining, 16)
        let per = Int((Double(remaining) / Double(frames)).rounded(.up))
        shown = from
        for i in 1...frames {
            try? await Task.sleep(nanoseconds: 32_000_000)
            if Task.isCancelled { return }
            shown = from + i * per
        }
        shown = .max
    }
}

/// The ⓘ beside the step count: what lanes, steps and bars are, in plain words. A tooltip on hover; a popover on click.
struct LanesInfoMark: View {
    @State private var open = ActivityLanes.previewInfoOpen

    static let rows: [(String, String)] = [
        ("Lead", "The main review session. It lists the files, starts the reviewers and runs the final check."),
        ("Lane", "One agent that is working now. Every working agent has one; with more than 12 they shrink."),
        ("Step", "One tool call: a read, a search or a command."),
        ("Bar", "The steps that agent made in one ten-second slice. Newest on the right; the strip covers the last 5 minutes."),
        ("Action line", "The agent's latest step."),
        ("Colours", "Lead light grey, Correctness coral, Security violet, Data blue, Tests amber, Compat teal, Conventions pink, Final check violet."),
        ("Done / Waiting / Not run", "Reviewers that have finished (clean or with findings), those not started yet, and those that never started because the final check began without them."),
        ("Data", "Each agent's own session file on this Mac, read every few seconds."),
    ]

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: "info.circle").font(Typo.label()).foregroundStyle(Palette.ink3)
        }
        .buttonStyle(.plain)
        .help(Self.rows.map { "\($0.0): \($0.1)" }.joined(separator: "\n"))
        .accessibilityLabel("More information")
        .accessibilityValue(Self.rows.map { "\($0.0): \($0.1)" }.joined(separator: " "))
        .popover(isPresented: $open, arrowEdge: .bottom) { LanesInfoCard() }
    }
}

/// The explainer's content: the popover body, and what `--lanes-info` renders to `<name>-info.png`.
struct LanesInfoCard: View {
    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 6) {
            ForEach(LanesInfoMark.rows, id: \.0) { term, text in
                GridRow {
                    Text(term).font(Typo.label(.semibold)).foregroundStyle(Palette.ink)
                    Text(text).font(Typo.label()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Wraps its children onto new lines when they do not fit: the header never clips in a narrow window.
struct PRReviewFlow: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + rowSpacing * CGFloat(max(rows.count - 1, 0))
        let width = proposal.width ?? rows.map(\.width).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for (index, size) in zip(row.indices, row.sizes) {
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + rowSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var sizes: [CGSize] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            if width.isFinite, size.width > width { size.width = width }
            let needed = (rows[rows.count - 1].indices.isEmpty ? 0 : spacing) + size.width
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + needed > width { rows.append(Row()) }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            row.sizes.append(size)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
