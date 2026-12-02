import AppKit
import ReviewCore
import SwiftUI

// The review header and its actions as drawn in prs-*.png: the title with the review state, one facts
// line, the reviewers, the new-commits line, then Approve / Request changes on the left and the report,
// Bitbucket and the Review menu on the right. Native controls only; nothing here sends without the
// confirm the model's overlay opens.

/// The Review button: a menu button whose main action starts the review on the pull request's model;
/// the menu starts it on another engine or model for this review only.
struct PRReviewMenuButton: View {
    var title: String
    var symbol: String
    var pick: ReviewPick
    var help: String
    var action: () -> Void
    var onPick: (ReviewPick) -> Void
    @ObservedObject private var cursor = CursorMenuState.shared

    var body: some View {
        Menu {
            Section("Claude") {
                ForEach(ReviewModel.allCases) { option in
                    Button { onPick(ReviewPick(option)) } label: {
                        Label(option.label + " \u{00B7} " + (option.forcesSubagents ? "lead and reviewers" : "lead only"), systemImage: pick == ReviewPick(option) ? "checkmark" : "")
                    }
                    .help(option.detail)
                }
            }
            Section("Cursor") {
                if let reason = cursor.availability?.reason {
                    Text(reason)
                } else if cursor.models.isEmpty {
                    Text(cursor.availability == nil || cursor.refreshing ? "Loading models\u{2026}" : "No models listed")
                } else {
                    let split = CursorModels.split(cursor.models, showNoZDR: cursor.showNoZDR)
                    ForEach(split.top) { cursorItem($0) }
                    if !split.more.isEmpty {
                        Menu("More models") { ForEach(split.more) { cursorItem($0) } }
                    }
                }
                Button("Reload models") { cursor.refresh() }.disabled(cursor.refreshing || cursor.availability != .ready)
            }
        } label: {
            Label(title + " \u{00B7} " + cursor.label(pick), systemImage: symbol)
        } primaryAction: { action() }
        .menuStyle(.button)
        .buttonStyle(.borderedProminent)
        .fixedSize()
        .help(help + " " + ReviewModel.explanation)
        .onAppear { cursor.load() }
    }

    private func cursorItem(_ model: CursorModel) -> some View {
        Button { onPick(ReviewPick(engine: .cursor, model: model.id)) } label: {
            Label(model.name + (model.zdr ? "" : " \u{00B7} no zero data retention"), systemImage: pick == ReviewPick(engine: .cursor, model: model.id) ? "checkmark" : "")
        }
    }
}

/// A re-review of this commit ended without a result: what happened, and Re-review. The earlier result stays below.
struct PRReviewAttemptNote: View {
    var attempt: ReviewRecord
    var onReReview: () -> Void

    var body: some View {
        let failed = attempt.phase == .failed
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: failed ? "exclamationmark.arrow.triangle.2.circlepath" : "slash.circle").foregroundStyle(failed ? Color.red : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(failed ? "Re-review failed" : "Re-review cancelled").font(.headline)
                if failed { Text(attempt.error ?? "It did not finish.").foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled) }
            }
            Spacer()
            Button("Re-review", action: onReReview).help("Starts the review of this commit again. The earlier result below stays until a new one is in.")
            InfoMark(text: "The earlier review of this commit is still shown, with its cards, gate and report. Nothing from the run that ended is used.")
        }
        .padding(10).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
    }
}

extension PRReviewDetail {
    var nativeHeader: some View {
        let id = pr.id
        let found = store.record(for: pr)
        let record = found?.record
        let active = record?.isActive == true
        let own = pr.role == .mine || record?.own == true
        let live = record?.phase == .reviewing ? progress.progress[pr.ref.key] : nil
        let line = ReviewStateVocabulary.line(record: record, outdated: found?.outdated ?? false, reviewersDone: live?.reviewersDone, reviewersTotal: live.map { $0.reviewers.isEmpty ? nil : $0.reviewersTotal } ?? nil, own: own)
        let rows = pr.reviewerRows
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(pr.title).dashTitle().lineLimit(2).textSelection(.enabled)
                ReviewStateLabel(line: line).font(.headline).fixedSize()
                if let posted = record?.posted { Text("\u{00B7} " + posted).foregroundStyle(.secondary) }
                Spacer(minLength: 8)
            }
            ViewThatFits(in: .horizontal) { facts(record: record, own: own, spaced: true); facts(record: record, own: own, spaced: false) }
            if pr.ref.id < 0 { PRBranchCloneLine(pr: pr) }
            if !rows.isEmpty {
                HStack(spacing: 16) {
                    Text("Reviewers").foregroundStyle(.secondary)
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        Label("\(row.name) \(row.state.label)", systemImage: Self.reviewerSymbol(row.state))
                            .symbolRenderingMode(.hierarchical)
                            .labelStyle(TintedIconLabel(color: Self.reviewerColor(row.state)))
                    }
                }
                .font(.subheadline)
            }
            if let text = model.behind[id], found?.outdated == true {
                Label(text + (record?.verdict != nil ? ". A follow-up covers just them." : ". Re-review to cover them."), systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let attempt = store.failedAttempt(for: pr), !active { PRReviewAttemptNote(attempt: attempt) { model.reReview(pr) } }
            if let record, let refused = record.refusalText {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Label(refused + (record.refusalBlocksApprove ? " Approve is off." : ""), systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    InfoMark(text: "Claude Code refused a tool call the review asked for (not in its allowed list). The verdict stands. "
                             + "Approve stays off only while the run cannot show it read every file; Approve anyway stays open and its confirm names the refusal.")
                }
                .font(.subheadline)
            }
            nativeActions(found: found, active: active, own: own)
            if let note = statusLine(found: found) {
                Text(note.text).font(.subheadline).foregroundStyle(.secondary).onTapGesture { store.clearNotice(id) }
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }

    @ViewBuilder private func facts(record: ReviewRecord?, own: Bool, spaced: Bool) -> some View {
        HStack(spacing: spaced ? 14 : 10) {
            Text(pr.ref.id < 0 ? "\(pr.ref.repo) \u{00B7} branch" : "\(pr.ref.repo) #\(pr.ref.id)").num()
            if pr.ref.id > 0 { Text(own ? "For you only" : "by \(pr.author.name)") } else { Text("For you only") }
            Text("\(pr.source ?? "\u{2014}") \u{2192} \(pr.destination ?? "\u{2014}")").font(.body.monospaced()).lineLimit(1).truncationMode(.middle)
            if pr.ref.id > 0, let pipeline = PRListRow.pipeline(pr) { StatusLabel(pipeline.0, pipeline.1) }
            if let head = pr.head { Text(String(head.prefix(7))).font(.body.monospaced()).help("Head commit") }
            if pr.ref.id < 0, let read = model.changes[pr.id] { Text("\(read.commits.count) commits \u{00B7} \(read.files.count) files \u{00B7} +\(read.added) \u{2212}\(read.removed)") }
            if let record, record.phase == .done {
                Text("Reviewed with \(record.reviewEngine == .cursor ? CursorMenuState.shared.label(record.pick) : record.reviewModel.label)")
                    .help(record.reviewEngine == .cursor ? "Run by the Cursor agent on \(record.pick.model), read only." : record.reviewModel.detail)
            }
        }
        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
    }

    private func nativeActions(found: (record: ReviewRecord, outdated: Bool)?, active: Bool, own: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                actionRow(found: found, active: active, own: own, compact: false)
                actionRow(found: found, active: active, own: own, compact: true)
            }
            if active { Text("Re-review is off while the review runs.").font(.subheadline).foregroundStyle(.secondary) }
        }
    }

    private func actionRow(found: (record: ReviewRecord, outdated: Bool)?, active: Bool, own: Bool, compact: Bool) -> some View {
        let id = pr.id
        let report = found.flatMap { store.reportURL($0.record) }
        let approve = store.gate(.approve, for: pr)
        let changes = store.gate(.requestChanges, for: pr)
        let followUp = found?.outdated == true && found?.record.verdict != nil
        let title = found == nil ? (own ? "Review my PR" : "Start review") : followUp ? "Follow-up review" : "Re-review"
        return HStack(spacing: 10) {
            if !own {
                Button("Approve") { model.overlay = .action(.approve) }.disabled(!approve.isAllowed || store.acting[id] != nil)
                    .help(approve.isAllowed ? "Approves the pull request, after a confirm." : "Off: \(Self.reason(approve))")
                Button("Request changes") { model.overlay = .action(.requestChanges) }.disabled(!changes.isAllowed || store.acting[id] != nil)
                    .help(changes.isAllowed ? "Asks the author for changes, after a confirm." : "Off: \(Self.reason(changes))")
                if !approve.isAllowed, let info = store.overrideGate(for: pr, session: session).info {
                    Button("Approve anyway") { model.overlay = .override }.disabled(store.acting[id] != nil)
                        .help("Your call over the review: every thread of yours is resolved and every card is on Skip. The confirm lists what is overridden (\(info.lines.first ?? "")).")
                }
                Divider().frame(height: 18)
            }
            Spacer(minLength: 8)
            if case .previousRunning(let running, _) = store.queueView(for: pr) {
                Button("Stop review of \(running.head.prefix(7))") { store.stopRunning(pr) }.help("Stops the review that is running now. The newest commit is then reviewed in full.")
                Button("Skip \(pr.head.map { String($0.prefix(7)) } ?? "new commit")") { store.cancel(pr) }.help("The running review goes on; the newest commit is not reviewed.")
            } else if active {
                if found?.record.phase == .queued {
                    Button("Skip new commit") { store.cancel(pr) }
                } else {
                    // Once the page shows the silent-run notice (its own Stop and Restart), the header's Stop steps aside: one Stop only.
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        if progress.quietSeconds(of: found?.record, now: context.date.timeIntervalSince1970) == nil { Button("Stop review") { store.cancel(pr) } }
                    }
                }
            }
            if store.canHardReview(pr) { Button("Hard review") { model.overlay = .hard }.help("Clears the earlier review of this pull request and reviews it again from scratch.") }
            if let report { Button("View report", systemImage: "doc.text") { NSWorkspace.shared.open(report) }.buttonStyle(.link).labelStyle(compact ? AnyLabelStyle.iconOnlyStyle : AnyLabelStyle.automaticStyle).help("View report") }
            if pr.ref.id < 0, PRBranchGit.fixtureClone != nil || PRReviewStore.repoPath(pr.ref) != nil { Button("Reveal clone", systemImage: "folder") { PRBranchReveal.reveal(pr) }.buttonStyle(.link).labelStyle(compact ? AnyLabelStyle.iconOnlyStyle : AnyLabelStyle.automaticStyle).help("Show the clone in Finder") }
            if pr.ref.id > 0 { Button("Open on Bitbucket", systemImage: "arrow.up.forward.app") { SafeLink.open(pr.url, for: .bitbucket) }.buttonStyle(.link).labelStyle(compact ? AnyLabelStyle.iconOnlyStyle : AnyLabelStyle.automaticStyle).help("Open on Bitbucket") }
            if store.failedAttempt(for: pr) == nil {
                PRReviewMenuButton(title: title, symbol: found == nil ? "play.fill" : "arrow.clockwise", pick: store.nextPick(for: pr),
                                   help: followUp ? "Reviews only the new commits against the earlier findings." : "Starts a read-only review of the latest commit.",
                                   action: { model.reReview(pr) }, onPick: { model.reReview(pr, pick: $0) })
                    .disabled(active)
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
    }

    static func reviewerSymbol(_ state: ReviewerState) -> String {
        switch state {
        case .approved: "checkmark.circle.fill"
        case .changesRequested: "xmark.circle.fill"
        case .notYet: "circle"
        }
    }

    static func reviewerColor(_ state: ReviewerState) -> Color {
        switch state {
        case .approved: .green
        case .changesRequested: .red
        case .notYet: .secondary
        }
    }
}

struct TintedIconLabel: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon.foregroundStyle(color); configuration.title }
    }
}

/// Two label styles chosen at run time, so a row can drop its words when it is narrow.
struct AnyLabelStyle: LabelStyle {
    var iconOnly: Bool
    static let iconOnlyStyle = AnyLabelStyle(iconOnly: true)
    static let automaticStyle = AnyLabelStyle(iconOnly: false)
    func makeBody(configuration: Configuration) -> some View {
        if iconOnly { configuration.icon } else { HStack(spacing: 4) { configuration.icon; configuration.title } }
    }
}
