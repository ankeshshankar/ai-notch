import Foundation

// What the confirm in front of Approve and Request changes lists. Both work on a finished review of the current commit,
// whatever it suggests and whatever the pipeline did, so nothing that speaks against the click may be missing here. No AppKit, no network.

public struct ReviewCaution: Equatable, Sendable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case failedStep, notRun, pipeline, mustChange, shouldFix, openComments, unread, gate, outOfDate, against
        /// Nothing wrong: said so the confirm is never an empty question.
        case fine
    }
    public var kind: Kind
    public var text: String
    /// The short word at the end of the row ("2 tests", "Did not run").
    public var value: String
    public var id: String { text + value }
    public var isWarning: Bool { kind != .fine }

    public init(_ kind: Kind, _ text: String, _ value: String = "") { self.kind = kind; self.text = text; self.value = value }
}

public struct ConfirmFacts: Sendable {
    public var action: ReviewAction
    public var record: ReviewRecord
    public var currentHead: String?
    public var pipeline: PipelineFacts
    public var cards: [SuggestedComment]
    /// My comments still open on Bitbucket; nil when they were not read.
    public var myOpen: Int?
    /// The cards that go out with this click (a combined action).
    public var posting: [SuggestedComment]

    public init(action: ReviewAction, record: ReviewRecord, currentHead: String?, pipeline: PipelineFacts,
                cards: [SuggestedComment] = [], myOpen: Int? = 0, posting: [SuggestedComment] = []) {
        self.action = action; self.record = record; self.currentHead = currentHead; self.pipeline = pipeline
        self.cards = cards; self.myOpen = myOpen; self.posting = posting
    }

    private static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
    private static func name(_ card: SuggestedComment) -> String { (card.title?.isEmpty == false ? card.title : nil) ?? card.location ?? String(card.body.prefix(70)) }

    public var cautions: [ReviewCaution] {
        var out: [ReviewCaution] = []
        // The pipeline, step by step.
        switch pipeline.state {
        case .passed: break
        case .failed:
            if pipeline.failedSteps.isEmpty { out.append(.init(.failedStep, "The pipeline failed", "Step not known")) }
            for step in pipeline.failedSteps { out.append(.init(.failedStep, "\(step.name) failed", step.failedTests == 0 ? "" : Self.count(step.failedTests, "test"))) }
        case .running: out.append(.init(.pipeline, "The pipeline is still running"))
        case .stopped: out.append(.init(.pipeline, "The pipeline was stopped"))
        case .none: out.append(.init(.pipeline, "No pipeline has run"))
        case .unread: out.append(.init(.pipeline, "The pipeline couldn\u{2019}t be read"))
        }
        if pipeline.state == .failed || pipeline.state == .stopped, !pipeline.notRun.isEmpty {
            out.append(.init(.notRun, pipeline.notRun.map(\.name).joined(separator: ", "), "Did not run"))
        }
        // The review's findings: every must-change one by name, resolved or not.
        let blocking = cards.filter { $0.severity == .blocking && $0.status != .fixed }
        for card in blocking {
            out.append(.init(.mustChange, "Must change: \(Self.name(card))", card.resolved == true ? "You resolved it" : card.isPosted ? "Posted" : posting.contains { $0.id == card.id } ? "Posts now" : "Not posted"))
        }
        let unlisted = (record.findings?.blocking ?? 0) - cards.filter { $0.severity == .blocking }.count
        if unlisted > 0 { out.append(.init(.mustChange, "\(unlisted == 1 ? "1 thing" : "\(unlisted) things") must change", "In the report")) }
        let should = max(cards.filter { $0.severity == .shouldFix && $0.status != .fixed }.count, cards.isEmpty ? record.findings?.shouldFix ?? 0 : 0)
        if should > 0 { out.append(.init(.shouldFix, "\(should == 1 ? "1 thing" : "\(should) things") should be fixed")) }
        // Comments nobody closed.
        if let myOpen { if myOpen > 0 { out.append(.init(.openComments, "\(Self.count(myOpen, "comment")) of yours still open")) } }
        else { out.append(.init(.openComments, "Your open comments couldn\u{2019}t be read")) }
        if let gate = record.mergeGate {
            if let first = gate.othersOpen.first {
                out.append(.init(.openComments, gate.othersOpen.count == 1 ? "\(first.author)\u{2019}s comment is still open" : "\(gate.othersOpen.count) comments from others are still open"))
            }
            if gate.unreadCount > 0 { out.append(.init(.unread, "The review did not read \(Self.count(gate.unreadCount, "file"))")) }
            let said = ReviewSuggestion.covered.union(["open-should-fix"]).union(gate.unreadCount > 0 ? ["unread-files"] : [])
            for reason in gate.shownReasons where !said.contains(reason.code) { out.append(.init(.gate, reason.text)) }
        }
        if let refused = record.refusalText { out.append(.init(.unread, refused)) }
        // The suggestion itself.
        if let suggestion = ReviewSuggestion.make(record: record, currentHead: currentHead, pipeline: pipeline, cards: cards) {
            for why in suggestion.outOfDate { out.append(.init(.outOfDate, "The suggestion is out of date", why)) }
            switch (suggestion.kind, action) {
            case (.notYet, .approve): out.append(.init(.against, "The review suggests: don\u{2019}t approve yet"))
            case (.approve, .requestChanges): out.append(.init(.against, "The review suggests: approve"))
            case (.look, _): out.append(.init(.against, "The review leaves this to you"))
            default: break
            }
        }
        if !out.contains(where: { $0.kind == .mustChange }) {
            let small = cards.filter { $0.severity == .nit && $0.status != .fixed }.count
            out.append(.init(.fine, "The review found nothing that must change", small > 0 ? "\(small) small" : ""))
        }
        if pipeline.state == .passed {
            out.append(.init(.fine, pipeline.steps.count > 1 ? "All \(pipeline.steps.count) pipeline steps passed" : "The pipeline passed"))
        }
        return out
    }

    public var hasWarnings: Bool { cautions.contains(where: \.isWarning) }
}
