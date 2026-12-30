import ReviewCore
import SwiftUI

// My own pull request whose pipeline failed: the sky says what failed and holds what can be done about it. "Run again" only opens Bitbucket, where one failed step can be run
// again: the app never writes to a pipeline. "Send to agent" opens the question in FailureSheet.swift.

extension PullRequestDetailState {
    struct Failed: Equatable {
        /// "Unit tests failed", "2 tests failed, 12 min ago".
        var title = "", line = ""
        /// What the suggestion's card would say besides the failed pipeline: this card stands in its place.
        var reasons: [Verdict.Line] = []
        /// The failed run on Bitbucket.
        var run: URL?
        /// What an agent would be told. Nil: no failed step is known, or an agent is at work on it.
        var brief: FailureBrief?
    }

    /// Nil: not mine, a branch, or nothing failed.
    static func failed(_ i: Input, own: Bool, _ pipeline: Pipeline) -> Failed? {
        guard own, i.pr.ref.id > 0, i.facts.state == .failed else { return nil }
        let steps = pipeline.steps.filter { $0.state == .failed }
        var out = Failed(run: pipeline.url)
        out.title = steps.isEmpty ? "The pipeline failed" : steps.count == 1 ? "\(steps[0].name) failed" : "\(steps.count) steps failed"
        // The box below names them all; here the count of the one step, or the steps.
        let what = steps.count == 1 ? steps[0].failure?.count : steps.isEmpty ? nil : steps.map(\.name).joined(separator: ", ")
        let when = pipeline.note.hasPrefix("Failed ") ? String(pipeline.note.dropFirst("Failed ".count)) : nil
        out.line = [what, when.map { what == nil ? "Failed \($0)" : $0 }].compactMap { $0 }.joined(separator: ", ")
        out.reasons = reasons(i)
        if !steps.isEmpty, i.pr.source?.isEmpty == false, i.agent?.isAtWork != true { out.brief = brief(i.pr, steps) }
        return out
    }

    /// Only what the page shows of the failed steps.
    private static func brief(_ pr: PullRequest, _ steps: [Pipeline.Step]) -> FailureBrief {
        FailureBrief(title: pr.title, commit: pr.head, steps: steps.map { s in
            .init(name: s.name, tests: s.failure?.tests ?? [], more: s.failure?.more ?? 0, lines: s.failure?.lines ?? [], over: s.failure?.over)
        })
    }

    private static func reasons(_ i: Input) -> [Verdict.Line] {
        let names = i.facts.failedSteps.map(\.name)
        let failed = names.isEmpty ? "The pipeline failed" : names.count == 1 ? "\(names[0]) failed" : "\(names.count) pipeline steps failed"
        var out = verdict(i, own: true).lines.filter { !$0.text.hasPrefix(failed) }
        if let s = i.suggestion {
            let mark: Verdict.Mark = switch s.kind { case .approve: .good; case .notYet: .bad; case .look: .look }
            out.insert(.init(mark: mark, text: "The review suggests: \(ReviewSuggestion.plain(s.title))"), at: 0)
        }
        return Array(out.prefix(4))
    }

    /// The red card stands in the suggestion's place. New commits (with "Review again") and a click's answer keep it.
    var showsVerdict: Bool { failed == nil || verdict.face == .newCommits || verdict.busy || verdict.note?.canClear == true }
}
