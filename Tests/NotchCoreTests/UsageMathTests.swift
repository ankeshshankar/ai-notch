import XCTest
@testable import NotchCore

final class UsageMathTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private func at(_ s: String) -> Double {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)!.timeIntervalSince1970
    }
    private func tally(_ tokens: Int, cost: Double = 0) -> TokenTally { TokenTally(input: tokens, cost: cost) }

    // MARK: hourly buckets

    func testHourBucketsRollOverAtMidnightAndSplitByHour() {
        var hours: [String: TokenTally] = [:], repos: [String: [String: TokenTally]] = [:]
        UsageBuckets.add(tally(10), at: at("2026-12-06T23:59:59Z"), repo: "r", byHour: &hours, byDayRepo: &repos, zone: utc)
        UsageBuckets.add(tally(20), at: at("2026-12-07T00:00:01Z"), repo: "r", byHour: &hours, byDayRepo: &repos, zone: utc)
        UsageBuckets.add(tally(5), at: at("2026-12-07T00:59:59Z"), repo: "r", byHour: &hours, byDayRepo: &repos, zone: utc)
        XCTAssertEqual(hours["2026-12-06 23"]?.input, 10)
        XCTAssertEqual(hours["2026-12-07 00"]?.input, 25)
        XCTAssertEqual(repos["2026-12-06"]?["r"]?.input, 10)
        XCTAssertEqual(repos["2026-12-07"]?["r"]?.input, 25)
        let today = UsageBuckets.hours(of: "2026-12-07", in: hours)
        XCTAssertEqual(today.count, 24); XCTAssertEqual(today[0].input, 25); XCTAssertEqual(today[23].input, 0)
    }

    func testRepeatedReplyMovesBetweenHoursWithoutDoubleCounting() {
        var hours: [String: TokenTally] = [:], repos: [String: [String: TokenTally]] = [:]
        UsageBuckets.add(tally(10), at: at("2026-12-07T10:59:58Z"), repo: "r", byHour: &hours, byDayRepo: &repos, zone: utc)
        // The same reply written again a few seconds later, in the next hour: the earlier count comes off.
        UsageBuckets.add(tally(10), at: at("2026-12-07T10:59:58Z"), repo: "r", sign: -1, byHour: &hours, byDayRepo: &repos, zone: utc)
        UsageBuckets.add(tally(12), at: at("2026-12-07T11:00:03Z"), repo: "r", byHour: &hours, byDayRepo: &repos, zone: utc)
        XCTAssertEqual(UsageBuckets.hours(of: "2026-12-07", in: hours).map(\.input).reduce(0, +), 12)
        XCTAssertEqual(hours["2026-12-07 10"]?.input, 0)
        XCTAssertEqual(repos["2026-12-07"]?["r"]?.input, 12)
    }

    func testOldHoursArePruned() {
        let kept = UsageBuckets.pruned(["2026-11-20 05": tally(1), "2026-12-01 05": tally(2), "2026-12-07 05": tally(3)], keepingSince: "2026-11-30")
        XCTAssertEqual(Set(kept.keys), ["2026-12-01 05", "2026-12-07 05"])
    }

    // MARK: per-repo attribution

    private func block(_ tool: String, _ input: [String: Any]) -> [[String: Any]] { [["type": "tool_use", "name": tool, "input": input]] }

    func testCostFollowsTheRepoTheAgentActedInBeforeEachReply() throws {
        let base = NSHomeDirectory() + "/.claude/notch/test-usage-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: base) }
        for r in ["A", "B"] { try FileManager.default.createDirectory(atPath: "\(base)/\(r)/.git", withIntermediateDirectories: true) }
        let a = WorkTree.real(base + "/A"), b = WorkTree.real(base + "/B")
        let resolve: RepoTracker.Resolve = { ActingRepo.root(of: $0) }
        var tracker = RepoTracker()
        var hours: [String: TokenTally] = [:], repos: [String: [String: TokenTally]] = [:]
        let day = "2026-12-07"
        func reply(_ cost: Double, _ time: String, cwd: String, uses: [[String: Any]] = []) {
            tracker.noteCwd(cwd, resolve: resolve)
            let repo = tracker.repo(lineCwd: cwd, resolve: resolve)
            UsageBuckets.add(tally(100, cost: cost), at: at(time), repo: repo, byHour: &hours, byDayRepo: &repos, zone: utc)
            tracker.noteToolUses(uses, lineCwd: cwd, resolve: resolve)
        }
        reply(1, "2026-12-07T09:00:00Z", cwd: a)                                              // A: start
        reply(2, "2026-12-07T09:01:00Z", cwd: a, uses: block("Read", ["file_path": b + "/x"]))  // a read in B: still A
        reply(4, "2026-12-07T09:02:00Z", cwd: a, uses: block("Edit", ["file_path": b + "/x"]))  // written in A, then edits B
        reply(8, "2026-12-07T09:03:00Z", cwd: a)                                              // now B
        reply(16, "2026-12-07T09:04:00Z", cwd: a, uses: block("Bash", ["command": "cd \(a) && ls"]))  // B, then back to A
        reply(32, "2026-12-07T09:05:00Z", cwd: a)                                             // A
        XCTAssertEqual(repos[day]?[a]?.cost, 1 + 2 + 4 + 32)
        XCTAssertEqual(repos[day]?[b]?.cost, 8 + 16)
        // Totals are unchanged by the split.
        XCTAssertEqual(repos[day]?.values.reduce(0) { $0 + $1.cost }, 63)
    }

    func testReplyBeforeAnySignalUsesTheWorkingFolderThenTheFirstOne() throws {
        let base = NSHomeDirectory() + "/.claude/notch/test-usage-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: base) }
        try FileManager.default.createDirectory(atPath: base + "/A/.git", withIntermediateDirectories: true)
        let a = WorkTree.real(base + "/A")
        let resolve: RepoTracker.Resolve = { ActingRepo.root(of: $0) }
        var t = RepoTracker()
        t.noteCwd(a + "/sub/dir", resolve: resolve)
        XCTAssertEqual(t.repo(lineCwd: a + "/sub/dir", resolve: resolve), a)
        XCTAssertEqual(t.repo(lineCwd: nil, resolve: resolve), a)
        XCTAssertEqual(RepoTracker().repo(lineCwd: "/nowhere", resolve: resolve), "")
    }

    // MARK: price table (claude-api skill table cached 2026-11-03, checked 2026-12-07)

    func testPriceTable() {
        func rate(_ m: String, prompt: Int = 0) -> [Double] { let r = Pricing.rates(m, fast: false, promptTokens: prompt)!; return [r.input, r.output, r.cacheRead] }
        XCTAssertEqual(rate("claude-fable-5-2"), [8, 40, 0.20])
        XCTAssertEqual(rate("claude-mythos-5-2"), [8, 40, 0.20])
        XCTAssertEqual(rate("claude-fable-5-1"), [10, 50, 0.25])
        XCTAssertEqual(rate("claude-opus-5-6"), [4, 20, 0.20])
        XCTAssertEqual(rate("claude-opus-5-5"), [4, 20, 0.20])
        XCTAssertEqual(rate("claude-opus-5"), [5, 25, 0.50])
        XCTAssertEqual(rate("claude-sonnet-5-6"), [2, 10, 0.10])
        XCTAssertEqual(rate("claude-sonnet-5-5"), [2, 10, 0.10])
        XCTAssertEqual(rate("claude-sonnet-5"), [2, 10, 0.20])
        XCTAssertEqual(rate("claude-haiku-5-5", prompt: 100_000), [0.1, 0.5, 0.01])
        XCTAssertEqual(rate("claude-haiku-5-5", prompt: 100_001), [0.5, 2.5, 0.05])
        XCTAssertEqual(rate("claude-haiku-4-5"), [1, 5, 0.10])
        XCTAssertNil(Pricing.rates("gpt-5", fast: false))
        XCTAssertEqual(Pricing.rates("claude-opus-5-5", fast: true)!.input, 8)
    }

    func testFiveSixReplyCost() {
        let usage: [String: Any] = ["input_tokens": 1_000, "output_tokens": 2_000, "cache_read_input_tokens": 100_000,
                                    "cache_creation_input_tokens": 10_000,
                                    "cache_creation": ["ephemeral_5m_input_tokens": 0, "ephemeral_1h_input_tokens": 10_000]]
        // 1h cache writes are 2x input.
        XCTAssertEqual(Pricing.tally(model: "claude-opus-5-6", usage: usage).cost, (1_000 * 4 + 2_000 * 20 + 100_000 * 0.20 + 10_000 * 8) / 1e6, accuracy: 1e-9)
        XCTAssertEqual(Pricing.tally(model: "claude-sonnet-5-6", usage: usage).cost, (1_000 * 2 + 2_000 * 10 + 100_000 * 0.10 + 10_000 * 4) / 1e6, accuracy: 1e-9)
    }

    func testHaikuTierIsChosenByThePromptSize() {
        let small = Pricing.tally(model: "claude-haiku-5-5", usage: ["input_tokens": 50_000, "output_tokens": 50_000])
        XCTAssertEqual(small.cost, (50_000 * 0.1 + 50_000 * 0.5) / 1e6, accuracy: 1e-9)
        // 150K prompt tokens (input + cache read) is over 100K: the long-request tier for the whole request.
        let large = Pricing.tally(model: "claude-haiku-5-5", usage: ["input_tokens": 50_000, "cache_read_input_tokens": 100_000, "output_tokens": 1_000])
        XCTAssertEqual(large.cost, (50_000 * 0.5 + 100_000 * 0.05 + 1_000 * 2.5) / 1e6, accuracy: 1e-9)
    }
}
