import Foundation
import ReviewCore

/// What a full review is told about a failed pipeline (`ci-facts.json`): the failed steps with their failed tests and the
/// end of their logs, and the target branch's newest result. Read here with the read token (GET only), so the reviewer
/// needs no network and never sees the token; every text is masked before it is written. Only a pipeline that failed at
/// the reviewed commit is read, and only once per review: at most about a dozen requests.
enum PRReviewCIFacts {
    struct Answer {
        var data: Data
        var status: Int
        var contentRange: String?
    }
    /// One GET: the address, and a byte range for a log.
    typealias Get = (_ url: URL, _ range: String?) async -> Answer?

    static let maxSteps = 3, maxTests = 20

    static func read(_ ref: PullRequestRef, head: String, token: String) async -> ReviewCIFacts? {
        await read(ref, head: head) { url, range in
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue(range == nil ? "application/json" : "application/octet-stream", forHTTPHeaderField: "Accept")
            if let range, !range.isEmpty { request.setValue(range, forHTTPHeaderField: "Range") }
            guard let (data, response) = try? await BuildHTTP.session.data(for: request), let http = response as? HTTPURLResponse else { return nil }
            return Answer(data: data, status: http.statusCode, contentRange: http.value(forHTTPHeaderField: "Content-Range"))
        }
    }

    /// Nil when no pipeline failed at `head`, or its steps cannot be read: the review then says the cause is unknown.
    static func read(_ ref: PullRequestRef, head: String, get: Get) async -> ReviewCIFacts? {
        let repo = BitbucketRepo(workspace: ref.workspace, repo: ref.repo)
        let base = "\(BitbucketConfig.apiBase)/repositories/\(ref.workspace)/\(ref.repo)"
        guard let statuses = await object(BuildHTTP.url("\(base)/commit/\(head)/statuses", [("pagelen", "100"), ("fields", PRParse.statusFields)]), get) else { return nil }
        let failedRuns = Set((statuses["values"] as? [[String: Any]] ?? []).filter { ($0["state"] as? String)?.uppercased() == "FAILED" }
            .compactMap { ($0["url"] as? String).flatMap(PRParse.pipelineRef) }
            .filter { $0.workspace == ref.workspace && $0.repo == ref.repo }.map(\.number)).sorted(by: >)
        guard let number = failedRuns.first,
              let list = await object(BuildHTTP.url("\(base)/pipelines/", [("sort", "-created_on"), ("pagelen", "100"), ("fields", "values.uuid,values.build_number,values.target.selector.type,values.target.selector.pattern")]), get),
              let uuid = PRParse.runUUID(list, number: number),
              let steps = await failedSteps(base, run: uuid, get), !steps.isEmpty else { return nil }
        let selector = (list["values"] as? [[String: Any]] ?? []).first { $0["uuid"] as? String == uuid }.flatMap { ($0["target"] as? [String: Any])?["selector"] as? [String: Any] }
        let kind = "\(selector?["type"] as? String ?? "default"):\(selector?["pattern"] as? String ?? "")"
        var failed: [ReviewCIFacts.Step] = []
        for step in steps.prefix(maxSteps) {
            let reported = await failedTests(base, run: uuid, step: step.id, get).map(mask), log = await stepLog(base, run: uuid, step: step.id, get)
            failed.append(.init(step: mask(step.name), tests: reported.isEmpty ? Array((log?.failures.names ?? []).prefix(maxTests)) : reported, logTail: log?.kept))
        }
        // A step past the limit is named, with its log unread.
        failed += steps.dropFirst(maxSteps).map { .init(step: mask($0.name), tests: [], logTail: nil) }
        return ReviewCIFacts(head: head, run: number, otherFailedRuns: Array(failedRuns.dropFirst()), failed: failed,
                             target: await target(ref, repo: repo, base: base, kind: kind, get))
    }

    /// The target branch's newest finished run of the same pipeline (`kind`: its selector), else of its own one. Any other
    /// custom run (an ops script) and a stopped run say nothing about the branch.
    private static func target(_ ref: PullRequestRef, repo: BitbucketRepo, base: String, kind: String, _ get: Get) async -> ReviewCIFacts.Target {
        let pr = await object(BuildHTTP.url("\(base)/pullrequests/\(ref.id)", [("fields", "destination.branch.name")]), get)
        guard let branch = ((pr?["destination"] as? [String: Any])?["branch"] as? [String: Any])?["name"] as? String else { return .init(branch: "", state: "unknown") }
        let fields = ["uuid", "build_number", "created_on", "completed_on", "state.name", "state.result.name", "target.ref_name", "target.selector.type", "target.selector.pattern"]
        let page = await object(BuildHTTP.url("\(base)/pipelines/", [("sort", "-created_on"), ("pagelen", "30"), ("target.branch", branch),
                                                                    ("fields", fields.map { "values." + $0 }.joined(separator: ","))]), get)
        let runs = (page?["values"] as? [[String: Any]] ?? []).compactMap { PipelineRun.parse($0, repo: repo) }
            .filter { $0.branch == branch && ($0.state == .succeeded || $0.state == .failed) }.sorted { $0.createdAt > $1.createdAt }
        guard let run = runs.first(where: { $0.selectorKey == kind }) ?? runs.first(where: { !$0.selectorKey.hasPrefix("custom:") }) else { return .init(branch: branch, state: "unknown") }
        var out = ReviewCIFacts.Target(branch: branch, state: run.state == .failed ? "failed" : "passed",
                                       at: Date(timeIntervalSince1970: run.completedAt ?? run.createdAt).ISO8601Format(), run: run.ref.number)
        if run.state == .failed, let steps = await failedSteps(base, run: run.uuid, get) {
            out.failedSteps = steps.map { mask($0.name) }
            if let first = steps.first { out.failedTests = await failedTests(base, run: run.uuid, step: first.id, get).map(mask) }
        }
        return out
    }

    private static func failedSteps(_ base: String, run: String, _ get: Get) async -> [PipelineStep]? {
        await steps(base, run: run, get)?.filter { $0.state == .failed && !$0.notRun }
    }

    // The pull request page reads its pipeline through these too (`PullRequestRunReader`).

    /// Every step of a run, in order; nil when they cannot be read.
    static func steps(_ base: String, run: String, _ get: Get) async -> [PipelineStep]? {
        guard let run = escaped(run), let page = await object(BuildHTTP.url("\(base)/pipelines/\(run)/steps/", [("pagelen", "100"), ("fields", PRParse.stepFields)]), get) else { return nil }
        return (page["values"] as? [[String: Any]] ?? []).compactMap(PipelineRun.parseStep)
    }

    /// The names as Bitbucket gives them: not masked yet.
    static func failedTests(_ base: String, run: String, step: String, _ get: Get) async -> [String] {
        guard let run = escaped(run), let step = escaped(step) else { return [] }
        let query = [("pagelen", "100")]
        var next = BuildHTTP.url("\(base)/pipelines/\(run)/steps/\(step)/test_reports/test_cases", query)
        var names: [String] = []
        for _ in 0..<2 {
            guard names.count < maxTests, let page = await object(next, get) else { break }
            names += BitbucketFailure.failedTestNames(in: page)
            next = (page["next"] as? String).flatMap { BuildHTTP.next($0, keeping: query) }
        }
        return Array(names.prefix(maxTests))
    }

    /// The end of a step's log, masked, and the failed tests it names.
    struct StepLog: Sendable {
        var lines: [String]
        var failures: LogFailures
        init(_ lines: [String]) { self.lines = lines; failures = LogFailures(lines) }

        /// What a review is given: the last lines, and where the failures begin before those, that part too.
        var kept: [String] {
            let all = lines.enumerated().filter { !$0.element.allSatisfy(\.isWhitespace) }, limit = ReviewCIFacts.tailLines
            let cut = { (l: String) in String(l.prefix(400)) }
            guard all.count > limit, let start = failures.start, let from = all.firstIndex(where: { $0.offset >= start }), from < all.count - limit else {
                return all.suffix(limit).map { cut($0.element) }
            }
            let end = 30, head = limit - end - 1
            return all[from..<(from + head)].map { cut($0.element) } + ["[\(all.count - end - from - head) lines left out]"] + all.suffix(end).map { cut($0.element) }
        }
    }

    static func stepLog(_ base: String, run: String, step: String, _ get: Get) async -> StepLog? {
        guard let run = escaped(run), let step = escaped(step), let url = URL(string: "\(base)/pipelines/\(run)/steps/\(step)/log") else { return nil }
        // A runner names its failed tests after everything else it prints, each with a stack: 128 KB hold about a hundred.
        var answer = await get(url, "bytes=-131072")
        if answer?.status == 416 { answer = await get(url, "") }
        guard let answer, answer.status == 200 || answer.status == 206 else { return nil }
        // Masked before it is cut, so a key that spans the cut lines is still seen whole.
        let all = PRParse.logTail(answer.data, ranged: PRParse.isPartial(status: answer.status, contentRange: answer.contentRange), lines: .max)
        return StepLog(mask(all.joined(separator: "\n")).components(separatedBy: "\n"))
    }

    static func object(_ url: URL?, _ get: Get) async -> [String: Any]? {
        guard let url, let answer = await get(url, nil), answer.status == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: answer.data)) as? [String: Any]
    }

    private static func escaped(_ id: String) -> String? { id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) }
    static func mask(_ text: String) -> String { Redact.mask(text) }
}
