import Foundation

/// What git said about "does this build hold that commit", so git is asked once and not at every look.
/// Yes stays yes: history only grows. No is asked again after ten minutes, because a clone that was cut short can gain
/// history later; "cannot tell" (the commit is not in the clone yet) after one minute.
public struct CommitAnswers: Sendable {
    public struct Pair: Hashable, Sendable {
        public var commit: String, build: String, repo: String
        public init(commit: String, build: String, repo: String) { self.commit = commit; self.build = build; self.repo = repo }
    }
    public enum Answer: Equatable, Sendable {
        /// Git answered: yes, no, or nil when it cannot tell.
        case known(Bool?)
        /// Asked for the first time and not answered yet: never to be shown as "missing" or "not checked".
        case asking
    }

    public static let noFor: Double = 600, unknownFor: Double = 60

    private var answers: [Pair: (met: Bool?, at: Double)] = [:]
    private var asked: Set<Pair> = []

    public init() {}

    /// The answer for now, and whether git is to be asked (it is not while a question is out).
    public mutating func look(_ pair: Pair, now: Double) -> (answer: Answer, ask: Bool) {
        let last = answers[pair]
        let isDue: Bool = switch last { case nil: true; case (true?, _)?: false; case (false?, let at)?: now - at >= Self.noFor; case (nil, let at)?: now - at >= Self.unknownFor }
        let ask = isDue && asked.insert(pair).inserted
        return (last.map { .known($0.met) } ?? .asking, ask)
    }

    /// Git's answer. True when it differs from the last one, so what is shown must be worked out again.
    public mutating func take(_ pair: Pair, _ met: Bool?, now: Double) -> Bool {
        asked.remove(pair)
        let last = answers.updateValue((met, now), forKey: pair)
        return last == nil || last?.met != met
    }
}
