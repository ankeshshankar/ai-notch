import Foundation
import NotchCore

// The pipeline of a pull request as the page shows it and the confirm names it. Facts only: a cause is shown when the
// review judged one (`ReviewCI`), never worked out here. No AppKit, no network.

public struct PipelineFacts: Equatable, Sendable {
    public enum State: Sendable, Equatable, CaseIterable { case passed, failed, running, stopped, none, unread }

    public struct Step: Equatable, Sendable, Identifiable {
        public enum State: Sendable, Equatable { case passed, failed, running, waiting, stopped, notRun }
        public var id: Int
        public var name: String
        public var state: State
        public var seconds: Double?
        /// Names of the failed tests, as Bitbucket lists them.
        public var tests: [String]
        /// The short error lines of its log (hidden values already masked).
        public var lines: [String]
        /// How many tests its log says failed; nil when it does not say.
        public var failed: Int?
        /// Tests failed and the log names none: `lines` are its last ones, not an error.
        public var unnamed: Bool

        public init(id: Int, name: String, state: State, seconds: Double? = nil, tests: [String] = [], lines: [String] = [], failed: Int? = nil, unnamed: Bool = false) {
            self.id = id; self.name = name; self.state = state; self.seconds = seconds; self.tests = tests; self.lines = lines; self.failed = failed; self.unnamed = unnamed
        }

        /// How many tests failed, as far as it is known; 0 when nothing says.
        public var failedTests: Int { max(failed ?? 0, tests.count) }
    }

    public var state: State
    public var steps: [Step]
    public var number: Int?

    public init(state: State, steps: [Step] = [], number: Int? = nil) { self.state = state; self.steps = steps; self.number = number }

    public var failedSteps: [Step] { steps.filter { $0.state == .failed } }
    public var notRun: [Step] { steps.filter { $0.state == .notRun } }

    /// "with 1 failing step": what an approve button adds to its name; nil when nothing failed.
    public var failingWords: String? {
        guard state == .failed else { return nil }
        let n = failedSteps.count
        return n == 0 ? "with a failed pipeline" : "with \(n) failing step\(n == 1 ? "" : "s")"
    }
}

public extension ReviewCI {
    /// Whether what it says is about the run on screen. A run that ran again has its own cause, which nobody judged.
    func covers(_ facts: PipelineFacts) -> Bool {
        guard facts.state == .failed, state == "red" else { return false }
        if let run, let number = facts.number { return run == number }
        return true
    }

    /// The target branch's latest result; nil when it is not known.
    var targetPassed: Bool? { target?.state == "passed" ? true : target?.state == "failed" ? false : nil }

    var targetAt: Date? { target?.at.flatMap(ISODate.date) }
}
