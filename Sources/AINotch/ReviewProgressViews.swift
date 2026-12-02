import ReviewCore
import SwiftUI

// The live review view, drawn with native controls: steps, findings so far, a reviewers table, a file table and the
// newest activity first. Every status has a symbol and a word. Looping marks are DashSpinner (a LoopLayer) only.

extension FindingSeverity {
    var tint: Color {
        switch self {
        case .blocking: .red
        case .shouldFix: .yellow
        case .preExisting: .orange
        case .nit: .secondary
        }
    }

    var symbol: String {
        switch self {
        case .blocking: "xmark.octagon.fill"
        case .shouldFix: "exclamationmark.triangle.fill"
        case .preExisting: "clock.arrow.circlepath"
        case .nit: "line.3.horizontal"
        }
    }
}

/// One small status mark: a check, a spinner, a clock, a cross.
private struct StateMark: View {
    var symbol: String
    var color: Color = .secondary
    var spinning = false

    var body: some View {
        if spinning { DashSpinner(size: 13).frame(width: 16) }
        else { Image(systemName: symbol).symbolRenderingMode(.hierarchical).foregroundStyle(color).frame(width: 16) }
    }
}

struct ReviewProgressPanel: View {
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

    private var showReviewers: Bool {
        !progress.reviewers.isEmpty && progress.steps.first(where: { $0.id == "reviewers" })?.state != .pending
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(alignment: .top, spacing: 48) {
                ReviewStepsList(steps: progress.steps, branch: branch, stopped: stopped, reviewersDone: progress.reviewersDone, reviewersTotal: progress.reviewersTotal)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                if progress.reviewersTotal > 0 {
                    FindingCounters(findings: progress.liveFindings, checked: progress.checked).frame(width: 340, alignment: .topLeading)
                }
            }
            if stopped, let step = progress.current {
                Label("Stopped at: \(step.title)" + (step.id == "reviewers" ? " \u{00B7} \(progress.reviewersDone) of \(progress.reviewersTotal) reviewers done" : ""),
                      systemImage: "xmark.octagon.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.red)
            }
            if showReviewers { ReviewerTable(rows: progress.tiles, stopped: stopped) }
            if !progress.fileMap.isEmpty { FileTable(cells: progress.fileMap, reported: progress.filesReported, stopped: stopped) }
            ActivityList(progress: progress, since: since, stopped: stopped, fixedNow: fixedNow)
        }
    }
}

// MARK: Steps

struct ReviewStepsList: View {
    var steps: [ReviewStepRow]
    var branch = false
    var stopped: Bool
    var reviewersDone: Int
    var reviewersTotal: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Steps").font(.headline)
                Text("\(steps.count) steps").foregroundStyle(.secondary)
            }
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                if index > 0 { Divider() }
                HStack(spacing: 8) {
                    switch step.state {
                    case .done: StateMark(symbol: "checkmark.circle.fill", color: .green)
                    case .current: stopped ? StateMark(symbol: "xmark.octagon.fill", color: .red) : StateMark(symbol: "circle.dotted", spinning: true)
                    case .pending: StateMark(symbol: "clock")
                    }
                    Text(title(step)).foregroundStyle(step.state == .pending ? .secondary : .primary)
                    Spacer(minLength: 12)
                    Text(detail(step)).num().foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
                .padding(.vertical, 3)
                .help(step.fact ?? "")
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func title(_ step: ReviewStepRow) -> String {
        guard branch else { return step.title }
        switch step.id {
        case "reading": return "Read the diff"
        case "listing": return "Map the files to reviewers"
        case "reviewers": return "Reviewers read the code"
        case "final": return "Check each finding against the code"
        case "result": return "Write the report and the merge gate"
        default: return step.title
        }
    }

    private func detail(_ step: ReviewStepRow) -> String {
        if branch, step.state == .pending {
            switch step.id {
            case "final": return "after the reviewers"
            case "result": return "last"
            default: break
            }
        }
        if branch, step.id == "reading", step.state == .done { return "done" }
        if step.id == "reviewers", step.state == .current, reviewersTotal > 0 { return "\(reviewersDone) of \(reviewersTotal) done" }
        if let fact = step.fact, step.state != .pending { return fact }
        switch step.state {
        case .pending: return "not started"
        case .current: return stopped ? "stopped" : "in progress"
        case .done: return "done"
        }
    }
}

// MARK: Findings so far

struct FindingCounters: View {
    var findings: ReportedFindings
    var checked: Bool

    private var rows: [(FindingSeverity, Int, String)] {
        [(.blocking, findings.blocking, "Blocking"), (.shouldFix, findings.shouldFix, "Should fix"),
         (.preExisting, findings.preExisting, "Was already there"), (.nit, findings.nits, "Nits")]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Findings so far").font(.headline)
                Text(checked ? "checked" : "before the check").foregroundStyle(.secondary)
                InfoMark(text: "What the reviewers wrote so far. The final check re-opens each one in the code and drops what it cannot confirm; only what it keeps becomes a comment.")
            }
            HStack(alignment: .top, spacing: 28) {
                ForEach(rows.filter { $0.1 > 0 || $0.0 != .preExisting }, id: \.0) { severity, count, word in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(count)").font(.largeTitle.weight(.regular)).num().contentTransition(.numericText())
                        Label(word, systemImage: severity.symbol).symbolRenderingMode(.hierarchical)
                            .foregroundStyle(count > 0 ? severity.tint : .secondary).font(.subheadline)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if !checked { Text("Findings are checked against the code before they reach the report.").foregroundStyle(.secondary) }
        }
    }
}

// MARK: Reviewers

struct ReviewerTable: View {
    var rows: [ReviewerRowInfo]
    var stopped: Bool

    private func stateText(_ row: ReviewerRowInfo) -> String {
        let second = row.pass > 1 ? "Second pass \u{00B7} " : ""
        switch row.state {
        case .waiting: return second + "Waiting for a free slot"
        case .running: return stopped ? second + "Stopped" : second + (row.doing.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Reading \(row.filesRead) of \(row.filesGiven) files")
        case .done: return second + "Done"
        case .failed: return second + "No report"
        case .skipped: return "Not run"
        }
    }

    private func fraction(_ row: ReviewerRowInfo) -> Double {
        switch row.state {
        case .done: 1
        case .waiting, .skipped: 0
        default: row.filesGiven > 0 ? min(1, Double(row.filesRead) / Double(row.filesGiven)) : 0
        }
    }

    private func found(_ row: ReviewerRowInfo) -> String {
        switch row.state {
        case .done: row.findings.map { $0.total == 0 ? "No findings" : $0.text } ?? "none"
        case .running: (row.findings?.total ?? 0) > 0 ? row.findings!.text + " so far" : "nothing so far"
        case .failed: "no report"
        case .skipped: "not run"
        case .waiting: "not started"
        }
    }

    private func mark(_ row: ReviewerRowInfo) -> StateMark {
        switch row.state {
        case .done: StateMark(symbol: "checkmark.circle.fill", color: .green)
        case .running: stopped ? StateMark(symbol: "xmark.octagon.fill", color: .red) : StateMark(symbol: "circle.dotted", spinning: true)
        case .waiting: StateMark(symbol: "clock")
        case .failed: StateMark(symbol: "exclamationmark.triangle.fill", color: .red)
        case .skipped: StateMark(symbol: "minus.circle")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Reviewers").font(.headline)
                Text("each reads its own part of the diff").foregroundStyle(.secondary)
            }
            Table(Array(rows.enumerated()).map { Indexed(id: $0.offset, value: $0.element) }) {
                TableColumn("Reviewer") { r in
                    HStack(spacing: 8) { mark(r.value); Text(r.value.title) }
                        .help(r.value.state == .failed ? "The reviewer stopped without writing its report" : r.value.state == .skipped ? "Never started: the final check began without it" : "")
                }
                TableColumn("State") { r in Text(stateText(r.value)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                TableColumn("Progress") { r in ProgressView(value: fraction(r.value)).progressViewStyle(.linear) }
                TableColumn("Found") { r in Text(found(r.value)).foregroundStyle(.secondary) }
            }
            .frame(height: CGFloat(rows.count) * 28 + 34)
            .scrollDisabled(true)
        }
    }
}

struct Indexed<T>: Identifiable { var id: Int; var value: T }

// MARK: Files

struct FileTable: View {
    var cells: [ReviewFileCell]
    var reported: Int
    var stopped: Bool
    private static let limit = 40

    private var shown: [Indexed<ReviewFileCell>] {
        let order: (ReviewFileCell) -> Int = { $0.state == .reading ? 0 : $0.state == .unread ? 1 : 2 }
        let sorted = cells.enumerated().sorted { order($0.element) < order($1.element) || (order($0.element) == order($1.element) && $0.offset < $1.offset) }
        return sorted.prefix(Self.limit).map { Indexed(id: $0.offset, value: $0.element) }
    }

    private func readBy(_ c: ReviewFileCell) -> String {
        let names = c.reportedBy + c.readers.filter { !c.reportedBy.contains($0) }
        return names.isEmpty ? "\u{2014}" : names.joined(separator: ", ")
    }

    var body: some View {
        let rows = shown
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("File map").font(.headline)
                Text(cells.count > rows.count ? "\(rows.count) of \(cells.count) shown" : "\(reported) of \(cells.count) checked").foregroundStyle(.secondary)
                InfoMark(text: "One row per changed file: who has opened it and whether a reviewer's report lists it. A finding on a file shows its severity.")
            }
            Table(rows) {
                TableColumn("File") { r in
                    HStack(spacing: 6) {
                        Text(r.value.path).font(.body.monospaced()).lineLimit(1).truncationMode(.middle)
                        if let s = r.value.severity { Image(systemName: s.symbol).symbolRenderingMode(.hierarchical).foregroundStyle(s.tint).help("Finding: \(s.words)") }
                    }
                }
                TableColumn("Read by") { r in Text(readBy(r.value)).foregroundStyle(.secondary).lineLimit(1) }
                TableColumn("State") { r in
                    switch r.value.state {
                    case .reported: Label("Read", systemImage: "checkmark.circle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.primary)
                    case .reading: HStack(spacing: 6) { if stopped { Image(systemName: "xmark.octagon.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.red) } else { DashSpinner(size: 12) }; Text(stopped ? "Stopped" : "Reading") }
                    case .unread: Label("Waiting", systemImage: "clock").symbolRenderingMode(.hierarchical)
                    }
                }
            }
            .frame(height: CGFloat(rows.count) * 28 + 34)
            .scrollDisabled(true)
        }
    }
}

// MARK: Activity

/// Newest first: what each reviewer's session did last, then the run itself.
struct ActivityList: View {
    var progress: ReviewProgress
    var since: Double?
    var stopped: Bool
    var fixedNow: Double?

    private var items: [(Double, String, String)] {
        var list: [(Double, String, String)] = []
        for r in progress.tiles where r.state == .running && r.lastAt > 0 {
            list.append((r.lastAt, r.shortTitle, r.doing.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Working"))
        }
        if let a = progress.activity, a.updatedAt > 0, let tool = a.tool {
            list.append((a.updatedAt, "Run", ReviewActivity.words(tool)))
        }
        return list.sorted { $0.0 > $1.0 }
    }

    var body: some View {
        let clock = fixedNow ?? Date().timeIntervalSince1970
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Activity").font(.headline)
                Text("newest first").foregroundStyle(.secondary)
                if !stopped, let notice = progress.notice(now: clock, since: since) { NoticeLine(notice: notice) }
            }
            if items.isEmpty {
                Text(stopped ? "The run stopped here." : progress.nowLine(elapsed: since.map { clock - $0 })).foregroundStyle(.secondary)
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 { Divider() }
                    HStack {
                        Text(item.1).frame(width: 140, alignment: .leading)
                        Text(item.2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(ReviewProgress.short(max(0, clock - item.0)) + " ago").num().foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

struct NoticeLine: View {
    var notice: ReviewNotice

    var body: some View {
        Label(notice.text, systemImage: notice == .closing ? "checkmark.seal.fill" : "pause.circle.fill")
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(notice == .closing ? Color.green : .yellow)
    }
}
