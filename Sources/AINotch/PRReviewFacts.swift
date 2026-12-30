import Foundation
import ReviewCore

// What the page and its confirm know about one pull request: the pipeline, the final check's suggestion, and everything
// that speaks against a click. Pure `ReviewCore` rules on what the app holds; nothing here reads the network.

extension PRReviewWindowModel {
    /// The pipeline as it is known now: the run the page read, the builds list for a live one, the list's own state.
    func pipeline(_ pr: PullRequest) -> PipelineFacts {
        if let again = store.reopened[pr.ref.key], again.seen == PRReviewStore.confirmed(pr) {
            // The list still shows the state from before the click: the one just read counts, without its steps.
            let state: PipelineFacts.State = switch again.now.pipeline { case .green: .passed; case .running: .running; case .notGreen: .failed; case .unknown: .unread }
            return PipelineFacts(state: state, number: pr.build?.pipeline?.number)
        }
        return OpenedRun.facts(runs.run(pr), build: pr.build, held: pr.build?.pipeline.flatMap(runs.snapshot))
    }

    func suggestion(_ pr: PullRequest, pipeline: PipelineFacts) -> ReviewSuggestion? {
        ReviewSuggestion.make(record: store.record(for: pr)?.record, currentHead: pr.head, pipeline: pipeline, cards: session(for: pr)?.cards ?? [])
    }

    /// What the confirm lists. Nil without a finished review: there is nothing to confirm then.
    func confirmFacts(_ pr: PullRequest, _ action: ReviewAction, posting: [SuggestedComment] = []) -> ConfirmFacts? {
        guard let record = store.record(for: pr)?.record, record.phase == .done else { return nil }
        let session = session(for: pr), cards = session?.cards ?? []
        return ConfirmFacts(action: action, record: record, currentHead: pr.head, pipeline: pipeline(pr), cards: cards,
                            myOpen: session?.replies.openRoots(cards: cards)?.count, posting: posting)
    }

    /// The state a send is held to: what the confirm shows now.
    func confirmed(_ pr: PullRequest) -> ReviewGate.Confirmed {
        if let again = store.reopened[pr.ref.key], again.seen == PRReviewStore.confirmed(pr) { return again.now }
        return PRReviewStore.confirmed(pr)
    }
}
