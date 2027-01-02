import Foundation
import NotchCore

// Part of `AINotch --usage-check`: the folders of added accounts count in the totals, each chat once. The real scanner
// on made-up folders, each scan by a scanner of its own from the ledger as the last one wrote it.
@MainActor
enum UsageAccountCheck {
    static func run(_ expect: (Bool, String) -> Void) {
        let fm = FileManager.default, base = "/private/var/tmp/ai-notch-accounts-\(getpid())", home = base + "/home"
        defer { try? fm.removeItem(atPath: base) }
        let start = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 - 86_400
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func line(_ o: [String: Any], _ at: Double) -> String {
            var o = o
            o["timestamp"] = iso.string(from: Date(timeIntervalSince1970: start + at))
            return String(decoding: (try? JSONSerialization.data(withJSONObject: o)) ?? Data(), as: UTF8.self) + "\n"
        }
        /// A reply of `n` thousand tokens that makes an edit of `lines` lines, and the edit's recorded patch.
        func reply(_ id: String, _ n: Int, _ at: Double, lines: Int = 0) -> String {
            let call: [[String: Any]] = lines == 0 ? [] : [["type": "tool_use", "id": "t-" + id, "name": "Edit", "input": ["file_path": "/none/a.swift", "old_string": "", "new_string": "x"]]]
            let said = line(["type": "assistant", "cwd": "/none", "entrypoint": "cli", "requestId": "r-" + id, "message": ["id": id, "model": "claude-opus-5-6", "usage": ["output_tokens": n * 1000], "content": call]], at)
            guard lines > 0 else { return said }
            return said + line(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "t-" + id, "content": "done"]]],
                                "toolUseResult": ["filePath": "/none/a.swift", "structuredPatch": [["lines": Array(repeating: "+x", count: lines)]]]], at + 1)
        }
        /// A Codex log: its thread, then a running total of thousands after each request, with the limits it was told.
        func codex(_ thread: String, _ at: Double) -> String { line(["type": "session_meta", "payload": ["id": thread]], at) + line(["type": "turn_context", "payload": ["model": "gpt-5.5"]], at) }
        func total(_ n: Int, _ at: Double, used: Double) -> String {
            line(["type": "event_msg", "payload": ["type": "token_count", "info": ["total_token_usage": ["output_tokens": n * 1000], "last_token_usage": ["output_tokens": 1000]],
                                                   "rate_limits": ["limit_id": "codex", "plan_type": "plus", "primary": ["used_percent": used, "window_minutes": 300]]]], at)
        }
        func add(_ path: String, _ text: String) {
            let path = base + "/" + path
            try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            let before = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()
            try? (before + Data(text.utf8)).write(to: URL(fileURLWithPath: path))
        }
        let work = AIAccount(id: "claude-work", tool: .claude, name: "Work", folder: base + "/claude-work")
        let team = AIAccount(id: "codex-team", tool: .codex, name: "Team", folder: base + "/codex-team")
        func scan(_ accounts: [AIAccount], _ ledger: String = "ledger") -> UsageSnapshot {
            UsageScanner(ledger: URL(fileURLWithPath: base + "/" + ledger), home: URL(fileURLWithPath: home), folders: LogFolder.added(accounts, home: home), prices: PriceBook(rates: [:])) { _ in }.scanForCheck()
        }
        func tokens(_ s: UsageSnapshot) -> Int { s.byDay.values.reduce(0) { $0 + $1.total } / 1000 }
        func lines(_ s: UsageSnapshot) -> Int { s.lines.values.flatMap(\.values).reduce(0) { $0 + $1.added } }
        /// The kept ledger says what it should, and so does one read from nothing.
        func check(_ accounts: [AIAccount], _ n: Int, _ l: Int, _ what: String, fresh: Bool = true) {
            let s = scan(accounts)
            expect(tokens(s) == n && lines(s) == l, "accounts, \(what): \(tokens(s))K tokens and \(lines(s)) lines, not \(n)K and \(l)")
            guard fresh else { return }
            try? fm.removeItem(atPath: base + "/new")
            let new = scan(accounts, "new")
            expect(tokens(new) == n && lines(new) == l, "accounts, \(what), from nothing: \(tokens(new))K tokens and \(lines(new)) lines, not \(n)K and \(l)")
        }

        add("home/.claude/projects/p/a.jsonl", reply("m1", 3, 10, lines: 4) + reply("m2", 5, 20))
        add("home/.codex/sessions/2026/12/31/rollout-x.jsonl", codex("x", 10) + total(2, 20, used: 10) + total(6, 30, used: 12))
        check([], 14, 4, "the tools' own folders")
        add("claude-work/projects/q/w.jsonl", reply("w1", 20, 10, lines: 30))
        add("codex-team/sessions/2026/12/31/rollout-t.jsonl", codex("t", 10) + total(40, 20, used: 70))
        check([], 14, 4, "a folder that was not added is not read")
        check([work], 34, 34, "a Claude Code folder added")
        check([work, team], 74, 34, "and a Codex one")
        let logged = scan([work, team]).codexLog
        expect(logged["codex"]?.windows.first?.used == 12 && logged["codex-team"]?.windows.first?.used == 70, "accounts, each Codex folder's own limits: \(logged.mapValues { $0.windows.map(\.used) })")
        add("claude-work/projects/q/w.jsonl", reply("w2", 1, 60))
        check([work, team], 75, 34, "a chat there goes on")

        // The folder was made by copying the first one: what they share counts once, what came after in either counts.
        for ext in ["claude-work/projects/p", "codex-team/sessions/2026/12/31"] { try? fm.createDirectory(atPath: base + "/" + ext, withIntermediateDirectories: true) }
        try? fm.copyItem(atPath: home + "/.claude/projects/p/a.jsonl", toPath: base + "/claude-work/projects/p/a.jsonl")
        try? fm.copyItem(atPath: home + "/.codex/sessions/2026/12/31/rollout-x.jsonl", toPath: base + "/codex-team/sessions/2026/12/31/rollout-x.jsonl")
        check([work, team], 75, 34, "copied chats")
        add("claude-work/projects/p/a.jsonl", reply("m3", 2, 70, lines: 1))
        add("codex-team/sessions/2026/12/31/rollout-x.jsonl", total(7, 70, used: 71))
        check([work, team], 78, 35, "a copy that went on")
        add("home/.claude/projects/p/a.jsonl", reply("m4", 4, 80, lines: 2))
        add("home/.codex/sessions/2026/12/31/rollout-x.jsonl", total(16, 80, used: 13))
        check([work, team], 92, 37, "and its first one too")

        // The same folder by another name counts once.
        try? fm.createSymbolicLink(atPath: base + "/linked", withDestinationPath: base + "/claude-work")
        try? fm.createSymbolicLink(atPath: base + "/own", withDestinationPath: home + "/.claude")
        check([work, team, AIAccount(id: "claude-link", tool: .claude, name: "Link", folder: base + "/linked"), AIAccount(id: "claude-own", tool: .claude, name: "Own", folder: base + "/own")], 92, 37, "two links to folders that are read")
        check([AIAccount(id: "claude-link", tool: .claude, name: "Link", folder: base + "/linked"), team], 92, 37, "the link alone")
        check([work, team], 92, 37, "the folder itself again")
        // The pace of a limit comes from its own account's folder; a copied chat is in its first one. In thousands of output tokens:
        // 12 and 23 in Claude Code's two folders, 16 and 41 in Codex's, here at a dollar each.
        let paid = UsageScanner(ledger: URL(fileURLWithPath: base + "/paid"), home: URL(fileURLWithPath: home), folders: LogFolder.added([work, team], home: home), prices: PriceBook(rates: ["gpt-5.5": PriceBook.Rate(prices: ["output": 0.001])])) { _ in }.scanForCheck()
        let parts = paid.accountCost.mapValues { $0.values.reduce(0, +) }, one = (parts["claude"] ?? 0) / 12
        func same(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-6 } ?? false }
        expect(one > 0 && same(parts["claude-work"], 23 * one) && same(parts["codex"], 16) && same(parts["codex-team"], 41) && parts.count == 4 && same(parts.values.reduce(0, +), paid.byDay.values.reduce(0) { $0 + $1.cost }), "accounts, the cost of each: \(parts)")

        // Away, removed, added again.
        try? fm.moveItem(atPath: base + "/claude-work", toPath: base + "/gone")
        check([work, team], 92, 37, "a folder that is away", fresh: false)
        try? fm.moveItem(atPath: base + "/gone", toPath: base + "/claude-work")
        check([work, team], 92, 37, "and back")
        check([team], 69, 6, "one removed")
        check([], 28, 6, "both removed")
        check([work, team], 92, 37, "both added again")
        try? fm.removeItem(atPath: base + "/claude-work/projects/q/w.jsonl")
        check([work, team], 92, 37, "a chat there was deleted", fresh: false)
        expect(Set(scan([]).codexLog.keys) == ["codex"], "accounts, a removed account's limits are forgotten")
    }
}
