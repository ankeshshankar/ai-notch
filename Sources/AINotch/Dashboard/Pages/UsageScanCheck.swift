import Foundation
import NotchCore

// Part of `AINotch --usage-check`: the real scanner on made-up transcripts in a folder of its own, and the page made from
// what it hands out. A chat over midnight, chats begun days ago, their subagents, removed worktrees, deleted transcripts.
@MainActor
enum UsageScanCheck {
    /// The folder is outside every temporary one, which are never taken for a repository.
    static func run(_ expect: (Bool, String) -> Void) {
        let fm = FileManager.default, base = "/Users/Shared/ai-notch-usage-\(getpid())", home = base + "/home", code = base + "/code"
        defer { try? fm.removeItem(atPath: base) }
        let now = Date().timeIntervalSince1970, midnight = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        let yesterday = UsageScanner.day(of: midnight - 300)
        let model = "claude-opus-5-6", c = Pricing.tally(model: model, usage: ["output_tokens": 1000]).cost
        func same(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-6 } ?? false }
        func write(_ path: String, _ text: String) {
            try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? text.write(toFile: path, atomically: true, encoding: .utf8)
        }
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func json(_ o: [String: Any]) -> String { String(decoding: (try? JSONSerialization.data(withJSONObject: o)) ?? Data(), as: UTF8.self) + "\n" }
        var count = 0
        /// A reply of `n` thousand tokens written in `folder`.
        func reply(_ n: Int, at t: Double, in folder: String) -> String {
            count += 1
            return json(["type": "assistant", "timestamp": iso.string(from: Date(timeIntervalSince1970: t)), "cwd": code + "/" + folder, "entrypoint": "cli",
                         "message": ["id": "m\(count)", "model": model, "usage": ["output_tokens": n * 1000]]])
        }
        for tree in ["pay", "old"] {
            write(code + "/shop-app/.git/worktrees/\(tree)/HEAD", "x")
            write(code + "/shop-app-\(tree)/.git", "gitdir: \(code)/shop-app/.git/worktrees/\(tree)\n")
        }
        write(code + "/tools/.git/HEAD", "x")
        let chats = home + "/.claude/projects/p/", agent = chats + "older/subagents/agent-a.jsonl"
        write(chats + "midnight.jsonl", reply(3, at: midnight - 300, in: "shop-app") + reply(5, at: midnight + 300, in: "shop-app"))
        write(chats + "older.jsonl", reply(40, at: now - 3 * 86_400, in: "shop-app-pay"))
        write(chats + "quiet.jsonl", reply(1, at: now - 2 * 86_400, in: "tools"))
        write(agent, reply(7, at: midnight + 400, in: "shop-app-old"))
        write(chats + "older/subagents/workflows/wf_1/agent-b.jsonl", reply(2, at: midnight + 500, in: "tools"))
        write(chats + "older/subagents/workflows/wf_1/journal.jsonl", json(["type": "started", "agentId": "b"]))
        write(chats + "gone.jsonl", reply(11, at: midnight + 600, in: "shop-app"))
        let stamp = iso.string(from: Date(timeIntervalSince1970: midnight + 700))
        write(home + "/.codex/sessions/2026/01/01/rollout-x.jsonl",
              json(["type": "session_meta", "timestamp": stamp, "payload": ["id": "th1"]]) + json(["type": "turn_context", "payload": ["model": "m"]])
                + json(["type": "event_msg", "timestamp": stamp, "payload": ["type": "token_count", "info": ["total_token_usage": ["output_tokens": 1000]]]]))

        let ledger = URL(fileURLWithPath: base + "/ledger.json")
        /// Each scan is by a scanner of its own, so it starts from the ledger as written.
        func scan() -> (usage: UsageSnapshot, page: UsagePageState, tokens: UsagePageState) {
            let usage = UsageScanner(ledger: ledger, home: URL(fileURLWithPath: home), folders: [], prices: PriceBook(rates: ["m": .init(prices: ["output": 0.001])])) { _ in }.scanForCheck()
            return (usage, .make(.init(usage: usage, names: ["codex-th1": "A Codex chat"], now: now)), .make(.init(usage: usage, measure: .tokens, now: now)))
        }
        func adds(_ s: UsagePageState, _ what: String) {
            expect(same(s.chats.reduce(0) { $0 + ($1.amount ?? 0) }, s.today) && same(s.today, 25 * c + 1), "\(what): the chats add up to today, \(s.today) of \(25 * c + 1)")
            expect(s.repositories.rows.allSatisfy { r in same(r.copies.reduce(0) { $0 + $1.amount }, r.amount) }, "\(what): the copies add up to their repository")
            expect(same(s.repositories.rows.reduce(0) { $0 + $1.amount }, s.repositoryTotal) && same(s.repositoryTotal + s.outside.reduce(0) { $0 + ($1.amount ?? 0) }, s.chart.total) && same(s.chart.total, 69 * c + 1), "\(what): the repositories and what is outside them add up to the total")
            let shop = s.repositories.rows.first
            expect(s.repositories.rows.map(\.name) == ["Shop app", "Tools"] && same(shop?.amount, 66 * c), "\(what): one row for each repository, \(s.repositories.rows.map(\.name))")
            expect(shop?.copies.map(\.name) == ["Pay", "Main copy", "Old"] && same(shop?.copies.first?.amount, 40 * c) && same(shop?.copies.last?.amount, 7 * c), "\(what): its working copies, \(shop?.copies.map(\.name) ?? [])")
        }
        /// The same in tokens: a thousand for each unit above, and Codex's own thousand.
        func counts(_ s: UsagePageState, _ what: String) {
            let sum = { (rows: [UsagePageState.Row]) in rows.reduce(0) { $0 + ($1.amount ?? 0) } }
            expect(same(s.today, 26_000) && same(sum(s.chats), 26_000), "\(what): the chats' tokens add up to today, \(s.today)")
            expect(same(s.chart.total, 70_000) && same(sum(s.tools), 70_000) && same(sum(s.models) + sum(s.tools.filter(\.parts.isEmpty)), 70_000) && same(s.ever, 70_000), "\(what): the tokens by tool and by model, with the deleted chats', add up to the total, \(s.chart.total)")
            expect(same(s.repositories.rows.reduce(0) { $0 + $1.amount }, 69_000) && same(s.repositories.rows.first?.amount, 66_000) && s.repositories.rows.allSatisfy { r in same(r.copies.reduce(0) { $0 + $1.amount }, r.amount) }, "\(what): and by repository and working copy")
        }
        func row(_ s: UsagePageState, _ id: String) -> Double? { s.chats.first { $0.id == id }?.amount }

        let first = scan()
        adds(first.page, "scan"); counts(first.tokens, "scan")
        expect(same(row(first.tokens, "midnight"), 5000) && same(row(first.tokens, "older"), 9000), "a chat has its own tokens of today only")
        expect(same(row(first.page, "midnight"), 5 * c) && same(first.usage.chats["midnight"]?.cost[yesterday], 3 * c), "a chat over midnight has each day's own cost")
        expect(same(row(first.page, "older"), 9 * c), "a chat begun days ago has today's cost only, its subagents' and their workflow's included")
        expect(first.page.chats.count == 4 && !first.page.chats.contains { $0.rest || $0.id == "quiet" }, "no row for a chat not used today, and nothing left over: \(first.page.chats.map(\.id))")
        expect(same(row(first.page, "codex-th1"), 1) && first.page.chats.contains { $0.name == "A Codex chat" }, "a Codex chat goes by the id its hooks give it")
        expect(first.usage.chats["older"]?.path == chats + "older.jsonl", "a chat's own transcript is known, for its name")

        // The worktree is removed, a chat and a subagent of another are deleted.
        for path in [code + "/shop-app-old", code + "/shop-app/.git/worktrees/old", chats + "gone.jsonl", agent] { try? fm.removeItem(atPath: path) }
        for what in ["after removals", "scanned again", "rebuilt"] {
            if what == "rebuilt", let data = try? Data(contentsOf: ledger), var old = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                old["version"] = 1
                try? JSONSerialization.data(withJSONObject: old).write(to: ledger)
            }
            let s = scan()
            adds(s.page, what); counts(s.tokens, what)
            expect(same(row(s.page, "older"), 2 * c) && row(s.page, "gone") == nil, "\(what): a deleted chat has no row of its own")
            let rest = s.page.chats.filter(\.rest)
            expect(rest.map(\.name) == ["Deleted chats"] && same(rest.first?.amount, 18 * c) && rest.first?.help.isEmpty == false, "\(what): what no chat is known for is one row that says so, \(rest.map(\.name))")
        }
    }
}
