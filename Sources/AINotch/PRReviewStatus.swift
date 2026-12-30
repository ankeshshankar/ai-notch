import ReviewCore
import SwiftUI

// The review page while there is no finished review: not reviewed, queued, running, failed, cancelled.
// Drawn with native controls: a centred unavailable view for the quiet states, the live tables while running.

extension PRReviewDetail {
    var nativeStatus: some View {
        let found = store.record(for: pr)
        let record = found?.record
        let own = pr.role == .mine || record?.own == true
        return Group {
            if case .previousRunning(let running, let restarts) = store.queueView(for: pr) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Label(ReviewQueueRules.newCommitLine(newHead: pr.head ?? running.head, restarts: restarts),
                              systemImage: restarts ? "arrow.counterclockwise" : "arrow.turn.down.right")
                            .foregroundStyle(.yellow).fixedSize(horizontal: false, vertical: true)
                        if let live = progress.progress[pr.ref.key] {
                            LiveReviewPanel(progress: live, since: running.startedAt ?? running.queuedAt)
                        } else {
                            HStack(spacing: 8) { DashSpinner(size: 14); Text("Reading the run\u{2026}").foregroundStyle(.secondary) }
                        }
                    }
                    .padding(.horizontal, 28).padding(.vertical, 20).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if record?.phase == .reviewing, let live = progress.progress[pr.ref.key] {
                ScrollView {
                    LiveReviewPanel(progress: live, since: record?.startedAt ?? record?.queuedAt, branch: record?.branch != nil,
                                    onStop: { store.cancel(pr) }, onRestart: { store.restart(pr) })
                        .padding(.horizontal, 28).padding(.vertical, 20).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 24) {
                            quiet(record: record, own: own).frame(height: record?.phase == .reviewing || record?.phase == .failed || record?.phase == .done ? nil : 230)
                            if own, pr.ref.id > 0 {
                                PROwnOthersPanel(handoff: model.handoff(for: pr), store: store, pr: pr)
                            }
                            if record?.phase == nil || record?.phase == .cancelled || record?.phase == .queued {
                                PRChangesView(changes: model.changes[pr.id]) { model.loadChanges(pr, again: true) }
                            }
                        }
                        .padding(.horizontal, 28).padding(.vertical, 20)
                    }
                    if record?.phase == nil || record?.phase == .cancelled {
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Nothing to post yet").foregroundStyle(.secondary)
                            HStack {
                                TextField("No chat to continue. Start a review first.", text: .constant("")).textFieldStyle(.roundedBorder).disabled(true)
                                Button("Send", systemImage: "arrow.up") {}.disabled(true)
                            }
                            Text("Chat is read only: it can reword comments but never posts.").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 28).padding(.vertical, 12)
                    }
                }
            }
        }
    }

    @ViewBuilder private func quiet(record: ReviewRecord?, own: Bool) -> some View {
        switch record?.phase {
        case nil:
            ContentUnavailableView {
                Label(own ? "Not reviewed yet \u{00B7} for you only" : "Not reviewed yet", systemImage: "circle.dashed")
            } description: {
                Text(own ? "Claude reviews your own pull request as a to-do list for you. Nothing is posted."
                         : "A review reads every changed file and writes a report. Nothing is posted to Bitbucket until you confirm.")
            } actions: {
                HStack(spacing: 10) {
                    PRReviewMenuButton(title: own ? "Review my PR" : "Start review", symbol: "play.fill", pick: store.nextPick(for: pr),
                                       help: "Starts a read-only review of the latest commit.",
                                       action: { model.reReview(pr) }, onPick: { model.reReview(pr, pick: $0) })
                }
            }
        case .queued?:
            ContentUnavailableView {
                Label("Queued", systemImage: "clock")
            } description: {
                Text(store.queueView(for: pr).behindText ?? "It runs on its own and can take several minutes.")
            }
        case .reviewing?:
            ContentUnavailableView {
                Label { Text("Reviewing") } icon: { DashSpinner(size: 28) }
            } description: {
                Text("It runs on its own and can take several minutes.")
            }
        case .failed?:
            ScrollView {
                VStack(spacing: 18) {
                    ContentUnavailableView {
                        Label("Review failed", systemImage: "xmark.octagon.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.red)
                    } description: {
                        Text(record?.error ?? "It did not finish.").textSelection(.enabled)
                    }
                    if let reached = progress.progress[pr.ref.key], reached.current != nil, record?.startedAt != nil {
                        ReviewProgressPanel(progress: reached, since: nil, stopped: true)
                            .padding(.horizontal, 28).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        case .done?:
            ContentUnavailableView {
                Label("Reviewed", systemImage: "checkmark.circle")
            } description: {
                Text("The review's files are not on this Mac, so its comments cannot be shown. Re-review to get them back.")
            }
        case .cancelled?:
            ContentUnavailableView {
                Label("Review cancelled", systemImage: "slash.circle")
            } description: {
                Text("Nothing was posted. Re-review starts it again.")
            }
        }
    }
}
