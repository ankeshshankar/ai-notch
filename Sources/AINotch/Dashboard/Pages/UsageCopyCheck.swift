import Foundation
import NotchCore

// Part of `AINotch --usage-check`: a reply that is in more than one transcript counts once, in the file that wrote it.
// The real scanner on made-up transcripts, each scan by a scanner of its own from the ledger as the last one wrote it.
@MainActor
enum UsageCopyCheck {
    static func run(_ expect: (Bool, String) -> Void) {
        let fm = FileManager.default, base = "/private/var/tmp/ai-notch-copies-\(getpid())", model = "claude-opus-5-6"
        defer { try? fm.removeItem(atPath: base) }
        let start = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 - 86_400
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        /// Reply `id` of `n` thousand tokens, `at` seconds into yesterday.
        func reply(_ id: String, _ n: Int, _ at: Double) -> String {
            let o: [String: Any] = ["type": "assistant", "timestamp": iso.string(from: Date(timeIntervalSince1970: start + at)), "cwd": "/none", "entrypoint": "cli",
                                    "requestId": "r-" + id, "message": ["id": id, "model": model, "usage": ["output_tokens": n * 1000]]]
            return String(decoding: (try? JSONSerialization.data(withJSONObject: o)) ?? Data(), as: UTF8.self) + "\n"
        }
        var place = ""
        func path(_ file: String) -> String { place + "/home/.claude/projects/p/" + file + ".jsonl" }
        /// Added to the file in place, as Claude Code writes it.
        func add(_ file: String, _ text: String) {
            try? fm.createDirectory(atPath: (path(file) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            if !fm.fileExists(atPath: path(file)) { fm.createFile(atPath: path(file), contents: nil) }
            guard let handle = FileHandle(forWritingAtPath: path(file)) else { return }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(text.utf8))
            try? handle.close()
        }
        func scan(_ ledger: String) -> UsageSnapshot {
            UsageScanner(ledger: URL(fileURLWithPath: place + "/" + ledger), home: URL(fileURLWithPath: place + "/home"), folders: [], prices: PriceBook(rates: [:])) { _ in }.scanForCheck()
        }
        func edit(_ change: (inout [String: Any]) -> Void) {
            let url = URL(fileURLWithPath: place + "/kept")
            guard let data = try? Data(contentsOf: url), var o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            change(&o)
            try? JSONSerialization.data(withJSONObject: o).write(to: url)
        }
        func total(_ s: UsageSnapshot) -> Int { s.byDay.values.reduce(0) { $0 + $1.total } / 1000 }
        func of(_ s: UsageSnapshot, _ chat: String) -> Int { (s.sessions[chat]?.total ?? 0) / 1000 }
        /// The same costs added in another order differ in their last digits.
        func even(_ sums: [String: TokenTally]) -> [String: TokenTally] {
            sums.mapValues { var t = $0; t.cost = (t.cost * 1e9).rounded() / 1e9; return t }
        }
        /// The kept ledger, brought up to date, says what it should, in each of its sums.
        func check(_ want: Int, _ what: String, _ chats: [String: Int] = [:], full: Bool = true) {
            let s = scan("kept")
            expect(total(s) == want, "\(what): \(total(s)) of \(want)")
            let repos = s.repoCost.values.flatMap(\.values).reduce(0) { $0 + $1.total } / 1000, hours = s.byHour.values.reduce(0) { $0 + $1.total } / 1000
            expect(repos == want, "\(what), by repository: \(repos) of \(want)")
            if full { expect(hours == want, "\(what), by hour: \(hours) of \(want)") }
            for (chat, n) in chats { expect(of(s, chat) == n, "\(what), \(chat): \(of(s, chat)) of \(n)") }
            guard full else { return }
            try? fm.removeItem(atPath: place + "/new")
            let new = scan("new")
            expect(even(new.byDay) == even(s.byDay) && even(new.sessions) == even(s.sessions) && new.repoCost.mapValues(even) == s.repoCost.mapValues(even) && new.rows.count == s.rows.count, "\(what): a full scan says the same, \(total(new))")
        }

        // The file that wrote it is read first in one, last in the other.
        for (writer, copier) in [("a", "b"), ("b", "a")] {
            place = "\(base)/\(writer)"
            let shared = reply("m2", 5, 20)
            add(writer, reply("m1", 1, 10))
            add(copier, shared + reply("m3", 7, 30))
            check(13, "\(writer): the copy is read before the reply is in its own file", [copier: 12])
            add(writer, shared)
            check(13, "\(writer): then its own file has it", [writer: 6, copier: 7])
            add(writer, reply("m2", 9, 21))
            check(17, "\(writer): it grew after it was copied", [writer: 10, copier: 7])
            add("late/subagents/agent-c", shared + reply("m4", 2, 40))
            check(19, "\(writer): one more copy in a later scan", [writer: 10, copier: 7, "late": 2])

            try? fm.removeItem(atPath: path(writer))
            check(19, "\(writer): its own file is deleted", [writer: 0, copier: 7], full: false)
            check(19, "\(writer): scanned again", full: false)
            add("later", shared + reply("m5", 3, 50))
            check(22, "\(writer): a copy found after that", ["later": 3], full: false)
            edit { $0["version"] = 1 }
            check(22, "\(writer): rebuilt from an older version", [copier: 7, "late": 2, "later": 3], full: false)
            // 30 days on, only what is still in a file is kept.
            edit { o in o["archiveReplies"] = ["2020-01-01": (o["archiveReplies"] as? [String: String])?.values.first ?? ""] }
            check(22, "\(writer): a month later", full: false)
            var held: (Int, Int) = (-1, -1)
            edit { o in
                held = ((o["archiveReplies"] as? [String: String])?.count ?? -1, Data(base64Encoded: o["archiveCopied"] as? String ?? "")?.count ?? -1)
                o["version"] = 1
            }
            expect(held == (0, 6), "\(writer): one reply is still held, the others are forgotten: \(held)")
            check(22, "\(writer): and rebuilt", full: false)
            try? fm.removeItem(atPath: path(copier))
            check(22, "\(writer): the copy is deleted too", full: false)
        }

        // Forks of one subagent begin with the same line: the file made first wrote it.
        place = base + "/forks"
        let shared = reply("f1", 4, 10) + reply("f2", 6, 20)
        for (i, file) in ["agent-z", "agent-y", "agent-x"].enumerated() { add("chat/subagents/" + file, shared + reply("own\(i)", 1, 30)); usleep(20_000) }
        check(13, "forks of one subagent", ["chat": 13])
        try? fm.removeItem(atPath: path("chat/subagents/agent-x"))
        check(13, "a fork is deleted", ["chat": 12], full: false)
        // Written again without the replies it had: a file that left them to it counts them.
        try? reply("f1", 4, 10).write(toFile: path("chat/subagents/agent-z"), atomically: true, encoding: .utf8)
        check(12, "the first is written again, shorter", ["chat": 11], full: false)
    }
}
