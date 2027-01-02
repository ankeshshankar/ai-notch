import Combine
import ReviewCore
import SwiftUI

// Reviews in the notch: the one or the few that run say so beside the menu of the opened notch ("Review 6/18"), and a
// click opens that pull request. The progress is the dashboard's own (ReviewProgressCenter), kept read here while a
// review runs, so the words stay current.

@MainActor
final class NotchReviewRuns: ObservableObject {
    struct Run: Identifiable, Equatable {
        /// The pull request's id in the dashboard's list; nil when it is not listed (no click through).
        var prID: String?
        var key: String
        var record: ReviewRecord
        var folder: URL
        var id: String { key }
    }

    static let shared = NotchReviewRuns()
    @Published private(set) var runs: [Run] = []
    private var held: Set<String> = []
    private var bag: Set<AnyCancellable> = []
    private weak var reviews: ReviewStore?

    /// Follows the review store's ledger and lists.
    func attach(_ reviews: ReviewStore) {
        guard self.reviews == nil else { return }
        self.reviews = reviews
        Publishers.CombineLatest3(reviews.autoReview.$ledger, reviews.$toReview, reviews.$mine)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _ in self?.recompute() }
            .store(in: &bag)
        recompute()
    }

    private func recompute() {
        guard let reviews else { return }
        let ledger = reviews.autoReview.ledger
        let listed = reviews.toReview + reviews.mine + PRReviewStore.branchPRs(in: ledger)
        var next: [Run] = []
        for record in ledger.records.values where record.phase == .reviewing {
            guard let ref = PullRequestRef(key: record.key) else { continue }
            next.append(Run(prID: listed.first { $0.ref.key == record.key }?.id, key: record.key, record: record, folder: PRReviewStore.folder(ref, head: record.head)))
        }
        next.sort { ($0.record.startedAt ?? $0.record.queuedAt) < ($1.record.startedAt ?? $1.record.queuedAt) }
        setRuns(next)
    }

    private func setRuns(_ next: [Run]) {
        if next != runs { runs = next }
        let center = ReviewProgressCenter.shared
        let keys = Set(next.map(\.key))
        for run in next where !held.contains(run.key) {
            guard let title = ReviewProgressCenter.title(run.record) else { continue }
            center.retain(key: run.key, folder: run.folder, kind: ReviewProgressCenter.kind(run.record), title: title,
                          since: run.record.startedAt ?? run.record.queuedAt)
            held.insert(run.key)
        }
        for key in held.subtracting(keys) { center.release(key: key); held.remove(key) }
    }

    nonisolated static let quietChipPrefix = "Review quiet"

    /// The notice's words: one review shows its reviewers done of all, several show their count.
    var chip: String? {
        guard let first = runs.first else { return nil }
        let center = ReviewProgressCenter.shared
        // Any run silent for ten minutes or more shows as one.
        let quiet = runs.compactMap { center.quietSeconds(of: $0.record) }.max()
        if let quiet { return "\(Self.quietChipPrefix) \(max(1, quiet / 60))m" }
        if runs.count > 1 { return "\(runs.count) reviews" }
        return "Review " + (ReviewProgressCenter.shared.progress[first.key]?.shortCount ?? "\u{2026}")
    }
}
