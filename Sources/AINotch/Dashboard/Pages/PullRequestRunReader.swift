import Foundation
import ReviewCore

// The pipeline of the pull request that is open on the page: its steps, the names of its failed tests and the end of the
// failed step's log. Reads only, only for the opened one, once per finished run (kept in memory, never on disk). A run
// that is still going is read again every half minute while the page shows it. What can't be read or found says so.

/// One pipeline run as it was read.
struct OpenedRun: Equatable, Sendable {
    enum Answer: Equatable, Sendable {
        case reading, ready
        /// No pipeline has run for the commit.
        case none
        /// Bitbucket has a result, but the run behind it is not among the newest ones.
        case notFound
        case failed(String)
    }
    var answer = Answer.reading
    var ref: PipelineRef?
    var state: BuildState?
    var steps: [PipelineStep] = []
    /// By step id: failed test names, and the short error lines, masked.
    var tests: [String: [String]] = [:]
    var lines: [String: [String]] = [:]
    /// By step id: how many tests the log says failed, and the steps whose log names none of them.
    var failed: [String: Int] = [:]
    var unnamed: Set<String> = []
    /// The failed step's log could not be read.
    var noLog = false
    var url: URL?
    var readAt: Double = 0

    var startedAt: Double? { steps.compactMap(\.startedAt).min() }
    var endedAt: Double? { steps.compactMap(\.completedAt).max() }

    /// What a failed step's log says, masked already: only the names and the short lines that name the error are kept.
    /// The names of Bitbucket's own test report win.
    mutating func take(_ log: PRReviewCIFacts.StepLog, step id: String) {
        let found = log.failures, picked = found.lines(of: log.lines), reported = tests[id]?.isEmpty == false
        if !reported, !found.tests.isEmpty { tests[id] = Array(found.names.prefix(PRReviewCIFacts.maxTests)) }
        if !picked.isEmpty { lines[id] = picked }
        if let n = found.failed { failed[id] = n }
        if !reported, found.unnamed { unnamed.insert(id) }
    }
}

@MainActor
final class PullRequestRunReader: ObservableObject {
    static let shared = PullRequestRunReader()

    /// By "pull request@commit".
    @Published private(set) var runs: [String: OpenedRun] = [:]

    typealias Get = @Sendable (_ url: URL, _ range: String?) async -> BitbucketAnswer
    private let get: Get
    private let clock: () -> Double
    private var busy: Set<String> = []
    /// A run the builds list already holds: its uuid saves a request.
    var snapshot: (PipelineRef) -> PipelineRun? = { _ in nil }
    /// The newest finished run of a branch of that repository the builds list holds.
    var branchRun: (PullRequest) -> PipelineRun? = { _ in nil }

    static let liveEvery: Double = 30

    init(get: @escaping Get = { url, range in
        await BitbucketClient.shared.get(url, lane: .pullRequests, kind: "opened run", range: range, accept: range == nil ? "application/json" : "application/octet-stream", useCache: false)
    }, clock: @escaping () -> Double = { Date().timeIntervalSince1970 }) { self.get = get; self.clock = clock }

    nonisolated static func key(_ pr: PullRequest) -> String { "\(pr.ref.key)@\(pr.head ?? pr.updatedOn)" }

    func run(_ pr: PullRequest) -> OpenedRun? { runs[Self.key(pr)] }

    /// The page shows this pull request. `again`: the user pressed Try again.
    func open(_ pr: PullRequest, again: Bool = false) async {
        let key = Self.key(pr)
        guard pr.ref.id > 0, !busy.contains(key), again || isDue(pr) else { return }
        busy.insert(key)
        defer { busy.remove(key) }
        if runs[key] == nil || again { runs[key] = OpenedRun() }
        let read = await read(pr)
        if runs.count > 40 { runs = runs.filter { $0.key == key } }
        runs[key] = read
    }

    func isDue(_ pr: PullRequest) -> Bool {
        guard let held = runs[Self.key(pr)] else { return true }
        switch held.answer {
        case .reading: return true
        case .failed, .notFound: return false          // Try again, or a new run
        case .none: return pr.build != nil
        case .ready:
            // Another run, or this one moved on.
            if let ref = pr.build?.pipeline, ref != held.ref { return true }
            if let state = pr.build?.state, state != held.state { return clock() - held.readAt >= 5 }
            return held.state?.isActive == true && clock() - held.readAt >= Self.liveEvery
        }
    }

    /// What the last refused request said, for "Couldn't read the pipeline".
    private final class Why { var text = "No connection" }

    /// The review's own reader of steps, tests and logs (`PRReviewCIFacts`) asks through the app's client.
    private func ask(_ why: Why) -> PRReviewCIFacts.Get {
        { [get] url, range in
            switch await get(url, range == "" ? "bytes=0-" : range) {
            case .response(let data, let response):
                if response.statusCode != 200, response.statusCode != 206 { why.text = "Bitbucket answered \(response.statusCode)" }
                else { why.text = "Bitbucket answered in a way this version does not know" }
                return .init(data: data, status: response.statusCode, contentRange: response.value(forHTTPHeaderField: "Content-Range"))
            case .noToken: why.text = "No Bitbucket token"
            case .offline: why.text = "No connection"
            case .unauthorized: why.text = "Bitbucket did not accept the token"
            case .rateLimited: why.text = "Bitbucket asked to slow down"
            }
            return nil
        }
    }

    private func read(_ pr: PullRequest) async -> OpenedRun {
        var out = OpenedRun(readAt: clock())
        func done(_ answer: OpenedRun.Answer) -> OpenedRun { out.answer = answer; return out }
        let why = Why(), ask = ask(why)
        var build = pr.build
        if build == nil {
            // The list may simply not have read it yet: "no pipeline" is said only when Bitbucket says so.
            let url = BuildHTTP.url("\(BitbucketConfig.apiBase)/repositories/\(pr.ref.workspace)/\(pr.ref.repo)/pullrequests/\(pr.ref.id)/statuses", [("pagelen", "20"), ("fields", PRParse.statusFields)])
            guard let page = await PRReviewCIFacts.object(url, ask), page["values"] is [Any] else { return done(.failed(why.text)) }
            build = PRParse.build(page)
        }
        guard let build else { return done(.none) }
        out.state = build.state; out.url = build.url; out.ref = build.pipeline
        guard let ref = build.pipeline else { return done(.notFound) }
        out.url = BitbucketConfig.runURL(ref)
        let base = "\(BitbucketConfig.apiBase)/repositories/\(ref.workspace)/\(ref.repo)"
        var uuid = snapshot(ref)?.uuid
        if uuid == nil {
            guard let list = await PRReviewCIFacts.object(BuildHTTP.url(base + "/pipelines/", [("sort", "-created_on"), ("pagelen", "100"), ("fields", "values.uuid,values.build_number")]), ask) else { return done(.failed(why.text)) }
            uuid = PRParse.runUUID(list, number: ref.number)
        }
        guard let uuid else { return done(.notFound) }
        guard let steps = await PRReviewCIFacts.steps(base, run: uuid, ask) else { return done(.failed(why.text)) }
        out.steps = steps
        for step in steps.filter({ $0.state == .failed && !$0.notRun }).prefix(PRReviewCIFacts.maxSteps) {
            // No test report answers 404: then there are no names, and the log speaks.
            let names = await PRReviewCIFacts.failedTests(base, run: uuid, step: step.id, ask).map(PRReviewCIFacts.mask)
            if !names.isEmpty { out.tests[step.id] = names }
            if let log = await PRReviewCIFacts.stepLog(base, run: uuid, step: step.id, ask) {
                out.take(log, step: step.id)
            } else { out.noLog = true }
        }
        return done(.ready)
    }

    /// For a preview: a made-up answer, no request.
    func take(_ pr: PullRequest, _ run: OpenedRun) { runs[Self.key(pr)] = run }
}

extension OpenedRun {
    /// The facts the page draws and the confirm names. `held`: the run as the builds list has it, for a live one.
    static func facts(_ read: OpenedRun?, build: PRBuild?, held: PipelineRun?) -> PipelineFacts {
        let state = held?.state ?? build?.state ?? read?.state
        let steps = (held?.steps.isEmpty == false && read?.state?.isFinished != true ? held?.steps : read?.steps) ?? held?.steps ?? []
        let over = state?.isFinished == true
        let list = steps.enumerated().map { i, s -> PipelineFacts.Step in
            let went: PipelineFacts.Step.State = switch s.state {
            case .succeeded: .passed
            case .failed: .failed
            case .running: over ? .stopped : .running
            case .queued, .paused: over ? .notRun : .waiting
            case .canceled: s.startedAt == nil ? .notRun : .stopped
            }
            let seconds = s.startedAt.flatMap { a in s.completedAt.map { max(0, $0 - a) } }
            return .init(id: i, name: s.name, state: s.notRun ? .notRun : went, seconds: seconds, tests: read?.tests[s.id] ?? [], lines: read?.lines[s.id] ?? [], failed: read?.failed[s.id], unnamed: read?.unnamed.contains(s.id) == true)
        }
        let overall: PipelineFacts.State = switch state {
        case .succeeded?: .passed
        case .failed?: .failed
        case .canceled?: .stopped
        case .queued?, .running?, .paused?: .running
        case nil:
            if read?.answer == OpenedRun.Answer.none { .none } else { .unread }
        }
        return PipelineFacts(state: overall, steps: list, number: (build?.pipeline ?? read?.ref)?.number)
    }
}
