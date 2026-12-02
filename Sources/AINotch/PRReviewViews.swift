import AppKit
import ReviewCore
import SwiftUI

// The review's state words for the notch and the self-checks.
// Everything else is in the dashboard's Pull requests pane (PRReviewWindow.swift): the actions, the chat, the comment cards, the confirms.

enum PRReviewChip {
    static func symbol(_ record: ReviewRecord) -> String {
        switch record.phase {
        case .queued: return "clock"
        case .reviewing: return "ellipsis"
        case .failed: return "exclamationmark.triangle"
        case .cancelled: return "slash.circle"
        case .done: return record.verdict == .approve ? "checkmark.seal" : "xmark.seal"
        }
    }

    static func describe(_ record: ReviewRecord, outdated: Bool, progress: ReviewProgress? = nil, queue: PRQueueView = .plain) -> (String, Color, String) {
        switch record.phase {
        case .queued:
            if case .previousRunning(let running, let restarts) = queue, let text = queue.previousCommitText {
                return (text, Color.accentColor, ReviewQueueRules.newCommitLine(newHead: record.head, restarts: restarts)
                        + " The review of \(running.head.prefix(7)) is still shown.")
            }
            return ("Queued", Color.secondary, queue.behindText ?? "Waits for the review in progress; one runs at a time.")
        case .reviewing:
            let now = Date().timeIntervalSince1970
            let suffix = progress.map { $0.suffix(elapsed: max(0, now - (record.startedAt ?? record.queuedAt))) } ?? ""
            let tail = suffix.isEmpty ? "…" : " · " + suffix
            return record.baseHead != nil ? ("Follow-up" + tail, Color.accentColor, "Claude is checking the new commits against the earlier findings (headless, read only).")
                                          : ("Reviewing" + tail, Color.accentColor, "Claude is reviewing this pull request (headless, read only).")
        case .cancelled: return ("Review cancelled", Color.secondary, "Cancelled. Use Review now to start it again.")
        case .failed: return ("Review failed", Color.red, record.error ?? "The review did not finish.")
        case .done:
            let verdict = record.verdict ?? .requestChanges
            let posted = record.posted.map { " · \($0)" } ?? ""
            let limited = record.refusalBlocksApprove ? " · limited" : ""
            // The state words are the one vocabulary; the findings count and what was posted follow.
            let state = ReviewStateVocabulary.line(record: record, outdated: outdated)
            let text = (record.baseHead != nil ? "Follow-up \u{00B7} " : "") + state.text + (record.findings.map { " \u{00B7} " + $0.text } ?? "") + limited + posted
            return (text, verdict == .approve ? Color.green : Color.yellow,
                    "Claude's verdict on the commit \(record.head.prefix(7)). Open it for the findings, the suggested comments and a chat; nothing was posted."
                    + (record.refusalText.map { " " + $0 + (record.refusalBlocksApprove ? " Approve is off; Approve anyway stays open." : "") } ?? ""))
        }
    }
}
