import ReviewCore
import SwiftUI

// The live review view: a pipeline strip, one tile per reviewer, a map of the changed files, one activity lane per
// agent at work and counters for the findings. Every moving part follows real work: a ring pulses only while a
// reviewer's session is open, a square fills when a session opens that file, and a lane's bars are its tool calls. Frozen
// means nothing happened, and after a minute the view says so in words. Reduce Motion turns the pulses into
// still marks. Colour is never the only sign: every colour has a mark or a word beside it.

enum ReviewTone {
    static func severity(_ s: FindingSeverity) -> Color {
        switch s {
        case .blocking: return Palette.failed
        case .shouldFix: return Palette.waiting
        case .preExisting: return Palette.mcp
        case .nit: return Palette.ink3
        }
    }

    static func symbol(_ s: FindingSeverity) -> String {
        switch s {
        case .blocking: return "xmark.octagon.fill"
        case .shouldFix: return "exclamationmark.triangle.fill"
        case .preExisting: return "clock.arrow.circlepath"
        case .nit: return "circle.dotted"
        }
    }
}

struct LiveReviewPanel: View {
    var progress: ReviewProgress
    /// When the run began; nil when unknown.
    var since: Double?
    /// The run ended without a result (failed, stopped, timed out): the step it reached is marked.
    var stopped: Bool = false
    var compact = false
    /// A branch review: no pull request to read, so the steps use the branch wording.
    var branch = false
    /// Dev replay of a finished run: the moment it is read at.
    var fixedNow: Double? = nil
    /// The two things to do about a silent run; nil hides the buttons (an older commit's run is stopped from the header).
    var onStop: (() -> Void)? = nil
    var onRestart: (() -> Void)? = nil

    var body: some View {
        // Read every 15 s (a plain schedule, no animation): the silence only grows while nothing else changes.
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let quiet = stopped ? nil : progress.quietSeconds(now: fixedNow ?? context.date.timeIntervalSince1970, since: since)
            content(quiet: quiet)
        }
    }

    private func content(quiet: Int?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let quiet { QuietNotice(seconds: quiet, step: progress.current?.title ?? "Review", onStop: onStop, onRestart: onRestart) }
            PipelineStrip(steps: branch ? progress.steps.map(\.branchWorded) : progress.steps, stopped: stopped, quiet: quiet != nil)
            if !progress.reviewers.isEmpty, progress.steps.first(where: { $0.id == "reviewers" })?.state != .pending {
                ReviewerTiles(rows: progress.tiles, stopped: stopped)
            }
            if !progress.fileMap.isEmpty { FileMapView(cells: progress.fileMap, reported: progress.filesReported, stopped: stopped) }
            if stopped, let step = progress.current {
                Text("Stopped at: \(step.title)" + (step.id == "reviewers" ? " · \(progress.reviewersDone) of \(progress.reviewersTotal) reviewers done" : ""))
                    .font(Typo.label(.medium)).foregroundStyle(Palette.failed)
            }
            ActivityLanes(progress: progress, since: since, stopped: stopped, fixedNow: fixedNow)
            if progress.reviewersTotal > 0 { LiveFindingCounters(findings: progress.liveFindings, checked: progress.checked) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.panel))
    }
}

// MARK: Pipeline strip

struct PipelineStrip: View {
    var steps: [ReviewStepRow]
    var stopped: Bool
    /// The run is silent: the step it is on turns amber and holds still.
    var quiet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    column(step, index: index)
                }
            }
            if let detail { Text(detail).font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
        }
    }

    /// The running step's detail; the newest finished step's when it has none yet.
    private var detail: String? {
        if let step = steps.first(where: { $0.state == .current }), let fact = step.fact { return "\(step.title): \(fact)" }
        if let step = steps.last(where: { $0.state == .done && $0.fact != nil }), let fact = step.fact { return "\(step.title): \(fact)" }
        return nil
    }

    private func column(_ step: ReviewStepRow, index: Int) -> some View {
        let reached = step.state != .pending
        let tone: Color = step.state == .done ? Palette.done : stopped ? Palette.failed : quiet ? Palette.waiting : Palette.claude
        return VStack(spacing: 4) {
            ZStack {
                HStack(spacing: 0) {
                    Rectangle().fill(reached ? Palette.done.opacity(0.7) : Palette.ink3.opacity(0.3)).frame(height: 2).opacity(index == 0 ? 0 : 1)
                    Rectangle().fill(step.state == .done ? Palette.done.opacity(0.7) : Palette.ink3.opacity(0.3)).frame(height: 2).opacity(index == steps.count - 1 ? 0 : 1)
                }
                dot(step, tone: tone)
            }
            .frame(height: 20)
            Text(step.title).font(Typo.label(step.state == .current ? .semibold : .medium))
                .foregroundStyle(step.state == .pending ? Palette.ink3 : quiet && step.state == .current ? Palette.waiting : Palette.ink).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .help(step.title + ": " + (step.fact ?? (step.state == .pending ? "not started" : step.state == .current ? "in progress" : "done")))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(step.title)
        .accessibilityValue((step.state == .done ? "Done" : step.state == .current ? (stopped ? "Stopped" : "In progress") : "Not started") + (step.fact.map { ". \($0)" } ?? ""))
    }

    @ViewBuilder private func dot(_ step: ReviewStepRow, tone: Color) -> some View {
        switch step.state {
        case .done:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(tone).background(Circle().fill(Palette.panel))
        case .current:
            ZStack {
                if stopped {
                    Image(systemName: "exclamationmark.circle.fill").font(.system(size: 15)).foregroundStyle(tone)
                } else if quiet {
                    Image(systemName: "pause.circle.fill").font(.system(size: 15)).foregroundStyle(tone).background(Circle().fill(Palette.panel))
                } else {
                    Circle().fill(Palette.panel).frame(width: 18, height: 18)
                    LoopLayer(kind: .ring(lineWidth: 2), color: Palette.claudeNS, animated: !Motion.reduce).frame(width: 18, height: 18)
                    Circle().fill(tone).frame(width: 8, height: 8)
                }
            }
        case .pending:
            Circle().strokeBorder(Palette.ink3.opacity(0.6), lineWidth: 1.5).background(Circle().fill(Palette.panel)).frame(width: 11, height: 11)
        }
    }
}

// MARK: Reviewer tiles

struct ReviewerTiles: View {
    var rows: [ReviewerRowInfo]
    var stopped: Bool

    var body: some View {
        let compact = rows.count > 9
        LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 124 : 150), spacing: 6, alignment: .top)], alignment: .leading, spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in ReviewerTile(row: row, stopped: stopped, compact: compact) }
        }
    }
}

struct ReviewerTile: View {
    var row: ReviewerRowInfo
    var stopped: Bool
    var compact: Bool

    private var working: Bool { row.state == .running && !stopped }
    /// Not started, or never to start: grey.
    private var dim: Bool { row.state == .waiting || row.state == .skipped }

    private var detail: String {
        let second = row.pass > 1 ? "Second pass" : nil
        let text: String
        switch row.state {
        case .waiting: text = "Waiting"
        case .running: text = stopped ? "Stopped" : row.doing.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Working"
        case .done: text = (row.findings?.total ?? 0) == 0 ? "No findings" : "\(row.findings!.total) finding\(row.findings!.total == 1 ? "" : "s")"
        case .failed: text = "No report"
        case .skipped: text = "Not run"
        }
        switch row.state {
        case .waiting: return second.map { "\($0), waiting" } ?? text
        case .running: return second.map { "\($0): \(text.prefix(1).lowercased() + text.dropFirst())" } ?? text
        case .done: return second.map { "\($0): \(text.prefix(1).lowercased() + text.dropFirst())" } ?? text
        case .failed: return second.map { "\($0): \(text.lowercased())" } ?? text
        case .skipped: return text
        }
    }

    private var tooltip: String {
        var lines = [row.title + (row.pass > 1 ? " (second pass)" : "")]
        switch row.state {
        case .waiting: lines.append("Waiting to start")
        case .running: lines.append(row.doing.map { "Working: \($0)" } ?? "Working"); lines.append("\(row.filesRead) of \(row.filesGiven) files opened")
        case .done: lines.append("\(row.filesReported ?? 0) of \(row.filesGiven) files reported · \(row.findings?.text ?? "none")")
        case .failed: lines.append("The reviewer stopped without writing its report")
        case .skipped: lines.append("Never started: the final check began without it")
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            indicator.frame(width: 14, height: 14).padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.shortTitle).font(Typo.label(.semibold)).foregroundStyle(dim ? Palette.ink3 : Palette.ink).lineLimit(1)
                Text(detail).font(Typo.label()).foregroundStyle(row.state == .failed ? Palette.failed : working ? Palette.ink2 : Palette.ink3)
                    .lineLimit(compact ? 1 : 2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 7).padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: compact ? 34 : 40, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.card.opacity(dim ? 0.5 : 1)))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(border, lineWidth: working ? 1 : 0.5))
        .opacity(dim ? 0.6 : 1)
        .help(tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.title + (row.pass > 1 ? ", second pass" : ""))
        .accessibilityValue(detail)
    }

    private var border: Color {
        switch row.state {
        case .running: return stopped ? Palette.ink3.opacity(0.4) : Palette.claude.opacity(0.7)
        case .done: return Palette.done.opacity(0.45)
        case .failed: return Palette.failed.opacity(0.7)
        case .waiting: return Palette.ink3.opacity(0.3)
        case .skipped: return Palette.ink3.opacity(0.2)
        }
    }

    @ViewBuilder private var indicator: some View {
        switch row.state {
        case .waiting: Circle().strokeBorder(Palette.ink3.opacity(0.6), lineWidth: 1.2).frame(width: 9, height: 9).frame(width: 14, height: 14)
        case .running:
            ZStack {
                LoopLayer(kind: .ring(lineWidth: 1.8), color: stopped ? NSColor.secondaryLabelColor : Palette.claudeNS, animated: working && !Motion.reduce)
                Circle().fill(stopped ? Palette.ink3 : Palette.claude).frame(width: 4, height: 4)
            }
        case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(Palette.done)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Palette.failed)
        case .skipped: Image(systemName: "minus.circle").font(.system(size: 12)).foregroundStyle(Palette.ink3.opacity(0.7))
        }
    }
}

// MARK: File map

struct FileMapView: View {
    var cells: [ReviewFileCell]
    var reported: Int
    var stopped: Bool
    @State private var width: Double = 0
    @State private var hovered: Int?

    private var grid: ReviewFileGrid { ReviewFileGrid.layout(width: width, count: cells.count) }
    private var reading: Int { cells.filter { $0.state == .reading }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(reported) of \(cells.count) files").font(Typo.label(.semibold)).foregroundStyle(Palette.ink2)
                Text(reading > 0 && !stopped ? "checked, \(reading) being read" : "checked").font(Typo.label()).foregroundStyle(Palette.ink3)
                InfoMark(text: "One square per changed file. It fills when a reviewer opens the file, turns solid when a reviewer's report lists it, and takes a colour when a finding lands on it. Hover a square for the path and who read it.")
                Spacer(minLength: 0)
            }
            canvas
            Text(hovered.map { cells[$0].tooltip.replacingOccurrences(of: "\n", with: " · ") } ?? legendHint)
                .font(Typo.label()).foregroundStyle(Palette.ink3).lineLimit(2).truncationMode(.middle)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .topLeading)
            legend
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("File map")
        .accessibilityValue("\(reported) of \(cells.count) files checked, \(reading) being read")
    }

    private var legendHint: String { "Hover a square for its path and who read it." }

    private var canvas: some View {
        let g = grid
        return Canvas { context, _ in
            for (i, cell) in cells.enumerated() {
                let x = Double(i % max(g.columns, 1)) * (g.cell + g.gap), y = Double(i / max(g.columns, 1)) * (g.cell + g.gap)
                let rect = CGRect(x: x, y: y, width: g.cell, height: g.cell)
                let path = Path(roundedRect: rect, cornerRadius: min(3, g.cell / 4))
                context.fill(path, with: .color(fill(cell)))
                if cell.state == .reading { context.stroke(path, with: .color(Palette.claude), lineWidth: 1) }
                if let severity = cell.severity, g.cell >= 9 {
                    // A mark inside as well as the colour: bars for blocking, a dot for should-fix, nothing for the rest.
                    let c = CGPoint(x: rect.midX, y: rect.midY)
                    if severity == .blocking { context.fill(Path(CGRect(x: c.x - g.cell * 0.28, y: c.y - 1, width: g.cell * 0.56, height: 2)), with: .color(.white)) }
                    else if severity == .shouldFix { context.fill(Path(ellipseIn: CGRect(x: c.x - 1.5, y: c.y - 1.5, width: 3, height: 3)), with: .color(.white)) }
                }
            }
        }
        .frame(height: g.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { width = $0 }
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): hovered = grid.index(x: point.x, y: point.y, count: cells.count)
            case .ended: hovered = nil
            }
        }
        .help(hovered.map { cells[$0].tooltip } ?? "")
    }

    private func fill(_ cell: ReviewFileCell) -> Color {
        if let severity = cell.severity { return ReviewTone.severity(severity) }
        switch cell.state {
        case .unread: return Palette.ink3.opacity(0.22)
        case .reading: return Palette.claude.opacity(0.35)
        case .reported: return Palette.done.opacity(0.85)
        }
    }

    private var legend: some View {
        let present = FindingSeverity.allCases.reversed().filter { s in cells.contains { $0.severity == s } }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 2) {
            swatch(Palette.ink3.opacity(0.22), "Not read")
            swatch(Palette.claude.opacity(0.35), "Being read")
            swatch(Palette.done.opacity(0.85), "Checked")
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

// MARK: Activity lanes: see ActivityLanes.swift

struct LiveNoticeLine: View {
    var notice: ReviewNotice

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: notice == .closing ? "checkmark.seal" : "pause.circle").font(Typo.label(.semibold)).decorative()
            Text(notice.looksStuck ? "Looks stuck \u{00B7} " + notice.text.lowercasedFirst : notice.text).font(Typo.label(.semibold))
        }
        .foregroundStyle(notice == .closing ? Palette.done : Palette.waiting)
    }
}

// MARK: Finding counters

struct LiveFindingCounters: View {
    var findings: ReportedFindings
    var checked: Bool

    private var rows: [(FindingSeverity, Int, String)] {
        [(.blocking, findings.blocking, "blocking"), (.shouldFix, findings.shouldFix, "should fix"),
         (.preExisting, findings.preExisting, "was already there"), (.nit, findings.nits, "nit")]
    }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(rows, id: \.0) { severity, count, word in chip(severity, count, word) }
            if !checked && findings.total > 0 {
                Text("not yet checked").font(Typo.label(.medium)).foregroundStyle(Palette.waiting)
                InfoMark(text: "What the reviewers wrote so far. The final check re-opens each one in the code and drops what it cannot confirm; only what it keeps becomes a comment.")
            }
            Spacer(minLength: 0)
        }
    }

    private func chip(_ severity: FindingSeverity, _ count: Int, _ word: String) -> some View {
        let tone = count > 0 ? ReviewTone.severity(severity) : Palette.ink3
        return HStack(spacing: 3) {
            Image(systemName: ReviewTone.symbol(severity)).font(.system(size: 9)).decorative()
            Text("\(count)").font(Typo.label(.semibold)).contentTransition(.numericText())
            Text(word).font(Typo.label())
        }
        .foregroundStyle(tone)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(Capsule().fill(tone.opacity(count > 0 ? 0.14 : 0.07)))
        .opacity(count > 0 ? 1 : 0.7)
        .animation(Motion.reduce ? nil : .snappy(duration: 0.25), value: count)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(count) \(word)")
    }
}

private extension ReviewStepRow {
    /// The step with the branch review's wording (there is no pull request to read).
    var branchWorded: ReviewStepRow {
        var row = self
        switch id {
        case "reading": row.title = "Reading the diff"
        case "listing": row.title = "Mapping files"
        default: break
        }
        return row
    }
}


private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

// MARK: Quiet notice

/// The run has written nothing for ten minutes: a calm amber card with the two things to do. From thirty minutes the wording
/// is stronger. Nothing here moves. Stop and Restart are plain clicks (no default or key shortcut), and nothing restarts by itself.
struct QuietNotice: View {
    var seconds: Int
    var step: String
    var onStop: (() -> Void)?
    var onRestart: (() -> Void)?

    private var long: Bool { Double(seconds) >= ReviewNotice.longAfter }
    private var span: String { seconds >= 3600 ? "\(seconds / 3600)h \(seconds % 3600 / 60)m" : "\(max(1, seconds / 60)) min" }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: long ? "exclamationmark.triangle.fill" : "pause.circle.fill").font(.system(size: 16)).foregroundStyle(Palette.waiting).decorative()
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(long ? "Looks stuck \u{00B7} no activity for \(span)" : "No activity for \(span)").font(Typo.body(.semibold)).foregroundStyle(Palette.ink)
                    InfoMark(text: "Nothing was written to the run's files or session for this long. A very large pull request can keep one reviewer thinking for ten minutes or more, so this is a heads-up, not an error. Stop ends the run. Restart stops it and reviews the same commit again; the reports the stopped run had written are not reused. Nothing restarts by itself.")
                }
                Text("Last step: \(step)").font(Typo.label()).foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 8)
            if let onStop { Button("Stop review", action: onStop).buttonStyle(.bordered).controlSize(.small).keyboardShortcut(.none) }
            if let onRestart { Button("Restart review", action: onRestart).buttonStyle(.borderedProminent).controlSize(.small).tint(Palette.waiting).keyboardShortcut(.none).focusable(false) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.waiting.opacity(long ? 0.2 : 0.13)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.waiting.opacity(long ? 0.6 : 0.4), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}
