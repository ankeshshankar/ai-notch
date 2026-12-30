import Foundation

// The final check's suggestion for a pull request, with one to three reasons. It only suggests: nothing here presses,
// posts or picks an action. No review, no suggestion; a review the facts have moved past says so.

public struct ReviewSuggestion: Equatable, Sendable {
    public enum Kind: Sendable, Equatable { case approve, notYet, look }
    public enum Tone: Sendable, Equatable { case bad, minor, look, note, good }
    public struct Reason: Equatable, Sendable, Identifiable {
        public var tone: Tone
        public var text: String
        public var id: String { text }
        public init(_ tone: Tone, _ text: String) { self.tone = tone; self.text = text }
    }

    public var kind: Kind
    public var reasons: [Reason]
    /// Why it no longer describes the pull request; empty when it does.
    public var outOfDate: [String]
    /// My own pull request: nobody approves their own.
    public var own: Bool

    public var title: String {
        switch (own, kind) {
        case (true, .approve): return "Suggests: ready to merge"
        case (true, .notYet): return "Suggests: not ready yet"
        case (_, .look): return "Needs your look"
        case (_, .approve): return "Suggests: approve"
        case (_, .notYet): return "Suggests: don\u{2019}t approve yet"
        }
    }

    /// Which of the two buttons is drawn as the main one. None when the suggestion is out of date or leaves it open.
    public var main: ReviewAction? {
        guard outOfDate.isEmpty, !own else { return nil }
        switch kind {
        case .approve: return .approve
        case .notYet: return .requestChanges
        case .look: return nil
        }
    }

    public static func make(record: ReviewRecord?, currentHead: String?, pipeline: PipelineFacts, cards: [SuggestedComment]) -> ReviewSuggestion? {
        guard let record, record.phase == .done, let verdict = record.verdict else { return nil }
        let gate = record.mergeGate
        let blocking = record.findings?.blocking ?? 0
        var kind: Kind
        if let gate { kind = gate.gate == .ready ? .approve : gate.gate == .notReady ? .notYet : .look }
        else { kind = verdict == .requestChanges || blocking > 0 ? .notYet : .approve }
        // A review from before the gate never saw the pipeline: with a failed one it leaves the call open.
        if gate == nil, kind == .approve, pipeline.state == .failed { kind = .look }
        return ReviewSuggestion(kind: kind, reasons: reasons(record, pipeline, cards, kind),
                                outOfDate: outOfDate(record, currentHead, pipeline), own: record.own == true)
    }

    public static let newCommits = "New commits since this review"

    static func outOfDate(_ record: ReviewRecord, _ head: String?, _ pipeline: PipelineFacts) -> [String] {
        var out: [String] = []
        let checked = record.mergeGate?.ci
        if head != nil, !ReviewGate.sameCommit(record.head, head) { out.append(ReviewSuggestion.newCommits) }
        guard let before = checked?.state else { return out }
        switch pipeline.state {
        case .passed where before != "green": out.append("The pipeline passed after this check")
        case .failed where before != "red": out.append("The pipeline failed after this check")
        case .failed:
            // It failed then too: only another step makes the check old.
            let then = Set((checked?.failed ?? []).map(\.step)), now = Set(pipeline.failedSteps.map(\.name))
            if !then.isEmpty, !now.isEmpty, then.isDisjoint(with: now) { out.append("The pipeline now fails at another step") }
        case .running where before != "running": out.append("The pipeline is running again")
        case .stopped where before == "green" || before == "running": out.append("The pipeline was stopped after this check")
        default: break
        }
        return out
    }

    static func reasons(_ record: ReviewRecord, _ pipeline: PipelineFacts, _ cards: [SuggestedComment], _ kind: Kind) -> [Reason] {
        var bad: [Reason] = [], middle: [Reason] = [], good: [Reason] = []
        let open = cards.filter { $0.severity == .blocking && $0.status != .fixed && $0.resolved != true }
        // The report may count more than the cards hold.
        let must = open.count + max(0, (record.findings?.blocking ?? 0) - cards.filter { $0.severity == .blocking }.count)
        if must > 0 {
            let first = open.first.flatMap(\.title).map { ": " + lower($0) } ?? ""
            bad.append(Reason(.bad, "\(must) thing\(must == 1 ? "" : "s") must change\(first)"))
        } else { good.append(Reason(.good, "The review found nothing that must change")) }

        switch pipeline.state {
        case .failed:
            let names = pipeline.failedSteps.map(\.name)
            var text = names.isEmpty ? "The pipeline failed" : names.count == 1 ? "\(names[0]) failed" : "\(names.count) pipeline steps failed"
            let checked = record.mergeGate?.ci.flatMap { $0.covers(pipeline) ? $0 : nil }
            let cause = checked?.judgedCause
            // The reason alone reads as if it were the cause, so what was judged comes first.
            switch cause {
            case .thisPR?: text += ", looks related"
            case .notThisPR?: text += ", looks unrelated"
            case .unknown?: text += ", cause not known"
            case nil: text += ". The check did not judge the cause"
            }
            if cause != nil, let why = checked?.causeReason { text += ": " + lower(why) }
            if cause == .notThisPR || kind != .notYet { middle.append(Reason(.minor, text)) } else { bad.append(Reason(.bad, text)) }
        case .passed:
            let n = pipeline.steps.count
            good.insert(Reason(.good, n > 1 ? "All \(n) pipeline steps passed" : "The pipeline passed"), at: 0)
        case .running: middle.append(Reason(.note, "The pipeline is still running"))
        case .stopped: middle.append(Reason(.note, "The pipeline was stopped"))
        case .none: middle.append(Reason(.note, "No pipeline has run"))
        case .unread: middle.append(Reason(.note, "The pipeline couldn\u{2019}t be read"))
        }

        if let gate = record.mergeGate {
            if let first = gate.othersOpen.first {
                middle.append(Reason(.look, gate.othersOpen.count == 1 ? "\(first.author)\u{2019}s comment is still open" : "\(gate.othersOpen.count) comments from others are still open"))
            } else if !gate.reasons.contains(where: { $0.code.hasPrefix("others-") }) { good.append(Reason(.good, "No open comments")) }
            for reason in gate.shownReasons where !covered.contains(reason.code) { middle.append(Reason(.note, reason.text)) }
        }
        return Array((bad + middle + good).prefix(3))
    }

    /// Reasons of the gate the facts above already say in better words.
    static let covered: Set<String> = ["open-blocking", "ci-red", "ci-running", "ci-none", "others-open", "others-minor"]

    /// The start of a sentence in the middle of one: "The search" becomes "the search", "API" and "VisitorList" stay.
    public static func lower(_ text: String) -> String {
        let word = text.prefix { !$0.isWhitespace }
        guard let first = word.first, first.isUppercase, !word.dropFirst().contains(where: \.isUppercase), word.count > 1 || word == "A" else { return text }
        return first.lowercased() + text.dropFirst()
    }
}
