import ReviewCore
import SwiftUI

// The one vocabulary for review state, drawn in pr-review-states-legend.png. The PR list row, the
// review header, the notch needs-you row and the release board all take their words from here, so a
// failed review reads "Review failed" everywhere.

struct ReviewStateLine: Equatable {
    enum Kind: Equatable { case notReviewed, queued, reviewing, ready, needsLook, notReady, failed, cancelled, reviewed }
    var kind: Kind
    /// The state word: "Ready to merge", "Review failed", ...
    var word: String
    /// A quiet tail: "3 of 5 reviewers", "older commit".
    var detail: String?
    var symbol: String
    var status: DashStatus

    /// Word and tail as one line, for the notch and a plain text place.
    var text: String { detail.map { word + " · " + $0 } ?? word }
}

enum ReviewStateVocabulary {
    /// - Parameters:
    ///   - record: the review of this pull request, or nil when none exists.
    ///   - outdated: new commits came after the review's commit.
    ///   - reviewersDone/reviewersTotal: the running count, when known.
    ///   - own: the user's own pull request: a to-do list, never a gate.
    static func line(record: ReviewRecord?, outdated: Bool = false, reviewersDone: Int? = nil, reviewersTotal: Int? = nil, own: Bool = false) -> ReviewStateLine {
        line(phase: record?.phase, gate: record?.phase == .done ? record?.mergeGate?.gate : nil, outdated: outdated,
             reviewersDone: reviewersDone, reviewersTotal: reviewersTotal, own: own)
    }

    /// The same, from plain values (the self-check and any caller without a record).
    static func line(phase: ReviewPhase?, gate: MergeGate?, outdated: Bool = false, reviewersDone: Int? = nil, reviewersTotal: Int? = nil, own: Bool = false) -> ReviewStateLine {
        guard let phase else { return ReviewStateLine(kind: .notReviewed, word: "Not reviewed", detail: nil, symbol: "circle.dashed", status: .idle) }
        switch phase {
        case .queued: return ReviewStateLine(kind: .queued, word: "Queued", detail: nil, symbol: "clock", status: .idle)
        case .reviewing:
            let count = reviewersTotal.map { "\(reviewersDone ?? 0) of \($0) reviewers" }
            return ReviewStateLine(kind: .reviewing, word: "Reviewing", detail: count, symbol: "circle.dotted", status: .run)
        case .failed: return ReviewStateLine(kind: .failed, word: "Review failed", detail: nil, symbol: "exclamationmark.arrow.circlepath", status: .bad)
        case .cancelled: return ReviewStateLine(kind: .cancelled, word: "Review cancelled", detail: nil, symbol: "slash.circle", status: .idle)
        case .done:
            let older = outdated ? "older commit" : nil
            if own { return ReviewStateLine(kind: .reviewed, word: "Reviewed", detail: older, symbol: "checkmark.circle", status: .idle) }
            switch gate {
            case .ready?: return ReviewStateLine(kind: .ready, word: "Ready to merge", detail: older, symbol: "checkmark.circle.fill", status: .ok)
            case .notReady?: return ReviewStateLine(kind: .notReady, word: "Not ready", detail: older, symbol: "xmark.circle.fill", status: .bad)
            case .needsLook?: return ReviewStateLine(kind: .needsLook, word: "Needs your look", detail: older, symbol: "eye.fill", status: .warn)
            case nil: return ReviewStateLine(kind: .reviewed, word: "Reviewed", detail: older, symbol: "checkmark.circle", status: .idle)
            }
        }
    }
}

/// A review state as symbol plus word (plus its quiet tail), the same on every surface that is a SwiftUI view.
struct ReviewStateLabel: View {
    var line: ReviewStateLine

    private var tint: Color { line.status == .idle ? .secondary : line.status.color }

    var body: some View {
        Label {
            HStack(spacing: 4) {
                Text(line.word)
                if let detail = line.detail {
                    Text("\u{00B7} " + detail).foregroundStyle(line.status == .warn && line.kind == .reviewing ? DashStatus.warn.color : .secondary)
                }
            }
        } icon: {
            if line.status == .run { DashSpinner(size: 12) } else { Image(systemName: line.symbol).symbolRenderingMode(.hierarchical).foregroundStyle(tint) }
        }
    }
}
