import ReviewCore

// The pull requests grouped by review state: the order of the ⌘K picker. State words come from ReviewStateVocabulary.

/// The groups of the list, in order. A pull request is in exactly one.
enum PRListGroup: String, CaseIterable, Identifiable {
    case pinned, needsDecision, reviewing, failed, notReviewed, mine, branches
    var id: String { rawValue }

    /// The group of one review state (not for pinned, mine or branches, which come from the list itself).
    static func of(_ kind: ReviewStateLine.Kind) -> PRListGroup {
        switch kind {
        case .ready, .needsLook, .notReady, .reviewed: .needsDecision
        case .queued, .reviewing: .reviewing
        case .failed, .cancelled: .failed
        case .notReviewed: .notReviewed
        }
    }

    /// The groups with their rows, in order, empty ones left out. `state` reads a pull request's review state.
    static func build(prs: [PullRequest], mine: [PullRequest], branches: [PullRequest], pinned: Set<String>, state: (PullRequest) -> ReviewStateLine.Kind) -> [(group: PRListGroup, rows: [PullRequest])] {
        var out: [(PRListGroup, [PullRequest])] = []
        out.append((.pinned, (prs + mine).filter { pinned.contains($0.id) }))
        let rest = prs.filter { !pinned.contains($0.id) }
        for group in [PRListGroup.needsDecision, .reviewing, .failed, .notReviewed] {
            out.append((group, rest.filter { of(state($0)) == group }))
        }
        out.append((.mine, mine.filter { !pinned.contains($0.id) }))
        out.append((.branches, branches))
        return out.filter { !$0.1.isEmpty }.map { (group: $0.0, rows: $0.1) }
    }
}
