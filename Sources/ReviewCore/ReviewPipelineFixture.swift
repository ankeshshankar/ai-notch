import Foundation

/// Realistic runs for the pipeline view's preview and tests (dev only; invented names throughout): a review folder
/// with its ledger, lens reports, final-check files and file times, plus a main transcript and one session file per
/// reviewer with timed reads, in the shape Claude Code writes them.
public enum ReviewPipelineFixture {
    public struct Finding: Sendable {
        public var severity: String
        public var path: String
        public var line: Int
        public var title: String
        public var fix: String
        public var why: String
    }

    public struct Agent: Sendable {
        public var area: String
        public var chunk: Int
        /// Seconds after the start.
        public var start: Double
        /// Report time after the start; nil while it works (it has read up to `now`).
        public var end: Double?
        public var failed = false
        public var findings: [Finding] = []
    }

    public struct Run: Sendable {
        public var paths: [String]
        /// The group of each path, 1-based.
        public var groupOf: [Int]
        public var agents: [Agent]
        /// Seconds after the start when the ledger was written.
        public var planAt: Double = 20
        /// The final check, after the start: begin, drops, comments, gate; nil while it has not run.
        public var check: (start: Double, drops: Double, comments: Double, gate: Double)?
        public var gate = "NOT_READY"
        /// The cards the check kept (also the session's cards), and what it dropped.
        public var kept: [Card] = []
        public var drops: [(reviewer: String, path: String, line: Int, title: String, reason: String, kind: String)] = []
        /// Seconds from the start to now.
        public var elapsed: Double
    }

    public struct Card: Sendable {
        public var id: String
        public var severity: String
        public var path: String
        public var line: Int
        public var title: String
        public var body: String
        public var include: Bool
        public var suggestion: String?
    }

    public static let names = ["pipeline", "pipeline-start", "pipeline-large", "pipeline-done", "pipeline-ready"]

    // MARK: The sample pull request

    static let paths22 = [
        "src/payments/refund.service.ts", "src/payments/refund.guard.ts", "src/payments/webhook.handler.ts", "src/payments/webhook.scope.ts",
        "src/payments/receipt.render.ts", "src/payments/receipt.queue.ts", "src/payments/gateway.client.ts", "src/payments/refund.service.test.ts",
        "src/bookings/booking.model.ts", "src/bookings/booking.service.ts", "src/bookings/slots.service.ts", "src/bookings/slots.query.ts",
        "src/bookings/cancel.flow.ts", "src/bookings/booking.service.test.ts", "src/bookings/slots.service.test.ts",
        "src/shared/tenant.filter.ts", "src/shared/audit.log.ts", "src/shared/routes.ts", "src/shared/money.ts",
        "src/payments/webhook.handler.test.ts", "src/payments/receipt.render.test.ts", "src/shared/tenant.filter.test.ts",
    ]
    static let groups22 = (0..<22).map { $0 < 8 ? 1 : $0 < 15 ? 2 : 3 }

    static func f(_ severity: String, _ path: String, _ line: Int, _ title: String, fix: String, why: String) -> Finding {
        Finding(severity: severity, path: path, line: line, title: title, fix: fix, why: why)
    }

    static let refundGuard = f("BLOCKING", "src/payments/refund.service.ts", 2119, "Refund guard skips the refund for this payment when the booking already holds another refund",
                               fix: "Key the guard on the payment being settled, not on the booking.",
                               why: "settleCancelledBooking now returns early whenever booking.refundRef is set. It never checks that the stored refund belongs to this payment, so a second captured payment on the same booking is never refunded.")
    static let webhookScope = f("SHOULD-FIX", "src/payments/webhook.handler.ts", 2644, "Failed-webhook scoping is partial: a missing tenant id falls back to every tenant's queue",
                                fix: "Reject the event when the tenant id is missing instead of widening the query.",
                                why: "The retry path builds its query from event.tenantId and drops the filter when it is undefined, so one malformed event re-queues failed webhooks for every tenant.")
    static let receiptRetry = f("SHOULD-FIX", "src/payments/receipt.render.ts", 2496, "Receipt that fails to render is flagged as sent and never retried by the nightly job",
                                fix: "Set sentAt only after the render and the upload both succeed.",
                                why: "markSent runs before renderPdf resolves; when the render throws, the receipt keeps sentAt and the nightly retry query skips it.")
    static let testData = f("NIT", "src/shared/tenant.filter.test.ts", 126, "New test picks its projects by hard-coded name instead of the fixture ids",
                            fix: "Use the ids from the seeded fixture.", why: "The test breaks as soon as the sample project is renamed.")
    static let slotsTest = f("SHOULD-FIX", "src/bookings/slots.service.ts", 2263, "Slot-availability project filter has no test for the cross-project case",
                             fix: "Add a test with two projects that share a slot time.", why: "The new filter is only exercised with one project, so the case it fixes is not covered.")
    static let guardKeyed = f("SHOULD-FIX", "src/payments/refund.guard.ts", 88, "Refund guard is keyed on the booking, not on the payment being refunded",
                              fix: "Pass the payment id into the guard.", why: "Same defect as the refund service, seen from the guard's side.")
    static let auditOrder = f("NIT", "src/shared/audit.log.ts", 41, "Audit entry is written before the transaction commits, so a rollback leaves a stray entry",
                              fix: "Write the audit entry in the transaction's after-commit hook.", why: "A failed refund still shows as attempted in the audit view.")
    static let webhookTest = f("SHOULD-FIX", "src/payments/webhook.handler.test.ts", 7859, "New tenant scoping on the webhook handler is not covered for events without a tenant id",
                               fix: "Add a case with tenantId undefined.", why: "Only the happy path with a tenant id is tested.")
    static let retryCounter = f("NIT", "src/payments/receipt.queue.ts", 64, "Webhook retry counter is never reset after a success",
                                fix: "Reset attempts to 0 when the delivery succeeds.", why: "A receipt that failed twice and then succeeded starts its next failure at attempt 3.")
    static let moneyRound = f("NIT", "src/shared/money.ts", 17, "Rounding helper is applied twice on partial refunds", fix: "Round once, at the end.", why: "Off by one cent on some partial refunds.")

    static func paymentRun(elapsed: Double, finished: Bool) -> Run {
        // Start, report time (seconds after the start) and findings of each of the ten reviewers.
        let plan: [(String, Int, Double, Double, [Finding])] = [
            ("correctness", 1, 30, 290, [refundGuard, retryCounter, moneyRound]),
            ("correctness", 2, 32, 560, []),
            ("correctness", 3, 34, 610, [auditOrder, testData]),
            ("security", 1, 36, 520, [webhookTest, webhookScope]),
            ("security", 2, 38, 662, [webhookScope]),
            ("security", 3, 40, 742, [testData]),
            ("data", 1, 42, 312, [receiptRetry]),
            ("data", 2, 44, 708, [receiptRetry, guardKeyed, slotsTest, auditOrder, testData, moneyRound, retryCounter]),
            ("compat", 1, 46, 450, [slotsTest, retryCounter, moneyRound]),
            ("compat", 2, 48, 751, []),
        ]
        var run = Run(paths: paths22, groupOf: groups22, agents: [], elapsed: elapsed)
        run.agents = plan.map { area, chunk, start, end, findings in
            Agent(area: area, chunk: chunk, start: start, end: finished || end <= elapsed ? end : nil, findings: findings)
        }
        if finished {
            run.check = (760, 830, 842, 850)
            run.kept = [
                Card(id: "c1", severity: "blocking", path: refundGuard.path, line: refundGuard.line, title: "Refund guard",
                     body: "This returns early whenever the booking has any refund, so a second captured payment on the same booking is never refunded. Please key the guard on the payment being settled.", include: true,
                     suggestion: "if (booking.refundRef && booking.refundPaymentId === payment.id) return booking.refundRef;"),
                Card(id: "c2", severity: "should-fix", path: webhookScope.path, line: webhookScope.line, title: "Failed-webhook scoping",
                     body: "When an event arrives without a tenant id, the retry query drops the tenant filter and re-queues failed webhooks for every tenant. Could we reject the event instead of widening the query?", include: true),
                Card(id: "c3", severity: "should-fix", path: receiptRetry.path, line: receiptRetry.line, title: "Receipt retry",
                     body: "markSent runs before the PDF render resolves, so a receipt whose render throws keeps sentAt and the nightly retry never picks it up. Setting sentAt after the render and the upload would fix it.", include: true),
                Card(id: "c4", severity: "nit", path: testData.path, line: testData.line, title: "Test data",
                     body: "Nit: this test picks its projects by name; using the seeded fixture ids would keep it working when the sample project is renamed.", include: false),
            ]
            run.drops = [
                ("compat", slotsTest.path, slotsTest.line, slotsTest.title, "covered by an existing test", "disproved"),
                ("data", guardKeyed.path, guardKeyed.line, guardKeyed.title, "duplicate of the refund guard", "duplicate"),
                ("security", webhookTest.path, webhookTest.line, webhookTest.title, "the handler test already has this case", "disproved"),
                ("correctness", auditOrder.path, auditOrder.line, auditOrder.title, "not in this change", "out-of-scope"),
                ("correctness", retryCounter.path, retryCounter.line, retryCounter.title, "not in this change", "out-of-scope"),
            ]
        }
        return run
    }

    static func largeRun(elapsed: Double) -> Run {
        let modules = ["payments", "bookings", "shared", "accounts", "notifications", "reports", "search", "billing", "inventory", "auth", "media"]
        let names = ["service", "controller", "model", "query", "mapper", "guard", "handler", "client", "validator", "routes", "worker", "cache", "policy", "schema", "events", "test"]
        var paths: [String] = [], groups: [Int] = []
        for i in 0..<176 {
            paths.append("src/\(modules[i % modules.count])/\(names[(i / modules.count) % names.count])-\(i / (modules.count * names.count) + 1).ts")
            groups.append(i / 4 + 1)
        }
        var plan: [(String, Int)] = (1...38).map { ("correctness", $0) }
        for (area, chunks) in [("security", [3, 15, 30, 41]), ("data", [6, 20]), ("tests", [10, 33, 44]), ("compat", [18, 37]), ("conventions", [8])] {
            plan += chunks.map { (area, $0) }
        }
        var run = Run(paths: paths, groupOf: groups, agents: [], elapsed: elapsed)
        run.agents = plan.enumerated().map { n, item in
            let start = 30 + Double(n) * 2
            let end: Double? = n % 3 == 0 || n < 14 ? start + 240 + Double(n % 7) * 31 : nil
            var findings: [Finding] = []
            if n == 2 { findings = [refundGuard] }
            if n == 5 { findings = [receiptRetry, retryCounter] }
            if n == 40 { findings = [webhookScope] }
            return Agent(area: item.0, chunk: item.1, start: start, end: end.flatMap { $0 <= elapsed ? $0 : nil }, failed: n == 47, findings: findings)
        }
        return run
    }

    /// The run of `name` (`pipeline…`), or nil for a name that is not one.
    public static func run(_ name: String) -> Run? {
        switch name {
        case "pipeline": return paymentRun(elapsed: 725, finished: false)
        case "pipeline-start":
            var run = paymentRun(elapsed: 46, finished: false)
            run.agents = run.agents.map { var a = $0; a.end = nil; return a }
            return run
        case "pipeline-large": return largeRun(elapsed: 690)
        case "pipeline-done": return paymentRun(elapsed: 850, finished: true)
        case "pipeline-ready":
            var run = paymentRun(elapsed: 850, finished: true)
            run.gate = "READY"
            run.agents = run.agents.map { var a = $0; a.findings = a.findings.filter { $0.severity == "NIT" }; return a }
            run.kept = run.kept.filter { $0.severity == "nit" }.map { var c = $0; c.include = true; return c }
            run.drops = Array(run.drops.prefix(2))
            return run
        default: return nil
        }
    }

    // MARK: Writing

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static func line(_ type: String, at t: Double, content: Any, stop: String? = nil) -> String {
        var message: [String: Any] = ["role": type, "content": content]
        if let stop { message["stop_reason"] = stop }
        let object: [String: Any] = ["type": type, "timestamp": iso.string(from: Date(timeIntervalSince1970: t)), "message": message]
        return String(data: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), encoding: .utf8) ?? ""
    }

    private static func tool(_ name: String, _ input: [String: Any], at t: Double) -> String {
        line("assistant", at: t, content: [["type": "tool_use", "id": "t\(Int(t * 10))", "name": name, "input": input]], stop: "tool_use")
    }

    private static func put(_ text: String, _ name: String, _ folder: URL, at time: Double? = nil) {
        let url = folder.appendingPathComponent(name)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        if let time { try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: url.path) }
    }

    static func json(_ value: Any) -> String {
        String(data: (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data(), encoding: .utf8) ?? ""
    }

    /// The comments the session starts with (`chat.json`'s cards), for the done runs.
    public static func chatJSON(_ run: Run, sessionID: String) -> String {
        let cards: [[String: Any]] = run.kept.map { c in
            var o: [String: Any] = ["id": c.id, "severity": c.severity, "path": c.path, "line": c.line, "title": c.title, "body": c.body, "include": c.include]
            if let s = c.suggestion { o["suggestion"] = s }
            return o
        }
        return json(["version": 1, "sessionID": sessionID, "seeded": true, "cards": cards, "messages": [] as [Any]])
    }

    /// The report the session shows, with one bullet per kept finding.
    public static func reportText(_ run: Run, title: String) -> String {
        var text = "**\(title), CI passed**\n\n"
        text += run.gate == "READY" ? "This is good to merge. Only small notes are left.\n\n" : "This should not merge yet: the refund guard can skip a refund that is owed, and two should-fix findings are open.\n\n"
        let all = run.agents.flatMap(\.findings)
        for card in run.kept {
            guard let finding = all.first(where: { $0.path == card.path && $0.line == card.line }) else { continue }
            text += "**\(finding.severity)**\n- `\(finding.path):\(finding.line)` — **\(finding.title).**\n  - \(finding.why)\n  - Fix: \(finding.fix)\n\n"
        }
        return text + "VERDICT: \(run.gate == "READY" ? "APPROVE" : "REQUEST CHANGES")\n"
    }

    /// Writes `run` into `folder` and its session files into `transcriptDir`, with the start at `start`; returns the
    /// main transcript (`<transcriptDir>/<sessionName>.jsonl`, its reviewers in `<sessionName>/subagents`).
    @discardableResult
    public static func write(_ run: Run, folder: URL, transcriptDir: URL, sessionName: String = "session", start: Double) -> URL {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix("lens-") || ["ledger.json", "drops.json", "gate.json", "review.md", "brief.md", "ci.json", "pr.json"].contains(name) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fm.createDirectory(at: transcriptDir, withIntermediateDirectories: true)
        let now = start + run.elapsed
        put(#"{"title":"sample"}"#, "pr.json", folder, at: start + 5)
        put(#"{"state":"SUCCESSFUL"}"#, "ci.json", folder, at: start + 8)
        put("brief", "brief.md", folder, at: start + 12)

        let groups = run.groupOf.max() ?? 1
        if run.planAt <= run.elapsed {
            let rows: [[String: Any]] = run.paths.enumerated().map { i, path in
                let group = run.groupOf[i]
                var who: [String] = []
                for a in run.agents where a.chunk == group && !who.contains(a.area) { who.append(a.area) }
                return ["path": path, "added": 12 + i % 40, "removed": i % 9, "tags": i < 4 ? ["payments"] : [], "chunk": group, "reviewers": who, "read": false, "findings": [] as [Any]]
            }
            put(json(["head": "4f1c9ae", "base": "b7d2e10", "files": rows, "generatedSkipped": [] as [Any]]), "ledger.json", folder, at: start + run.planAt)
        }

        let sub = transcriptDir.appendingPathComponent(sessionName).appendingPathComponent("subagents", isDirectory: true)
        try? fm.removeItem(at: sub)
        try? fm.createDirectory(at: sub, withIntermediateDirectories: true)
        var main = [line("user", at: start, content: "Review pull request #214.")]
        for (n, agent) in run.agents.enumerated() where agent.start <= run.elapsed {
            let name = LensReportName(area: agent.area, chunk: agent.chunk)
            let mine = run.paths.enumerated().filter { run.groupOf[$0.offset] == agent.chunk }.map(\.element)
            let t0 = start + agent.start
            main.append(tool("Agent", ["description": "Lens \(agent.area) \(agent.chunk)"], at: t0 - 1))
            var out = [line("user", at: t0, content: "Review your files. REPORT: \(folder.path)/\(name.file) when done.")]
            // Reads spread over the pass; one at work has read as far as now goes.
            let planned = (agent.end ?? (agent.start + 700 + Double(n % 5) * 20)) - agent.start
            for (i, path) in mine.enumerated() {
                let t = t0 + planned * Double(i + 1) / Double(mine.count + 1)
                guard t <= now - 2 else { break }
                out.append(tool(i % 5 == 4 ? "Grep" : "Read", ["file_path": "/private/tmp/review-wt/\(path)", "pattern": "refund"], at: t))
            }
            if let end = agent.end {
                let t = start + end
                out.append(tool("Write", ["file_path": "\(folder.path)/\(name.file)"], at: t - 1))
                out.append(line("assistant", at: t, content: [["type": "text", "text": "done"]], stop: "end_turn"))
                var text = "AREA: \(agent.area)   CHUNK: \(agent.chunk)/\(groups)   RANGE: b7d2e10..4f1c9ae\nFILES:\n"
                for path in mine { text += "- \(path) — read — checked: the callers and the tests\n" }
                text += "FINDINGS:\n"
                for (i, finding) in agent.findings.enumerated() {
                    text += "- R\(i + 1) [\(finding.severity)] \(finding.path):\(finding.line) — \(finding.title)\n  fix: \(finding.fix)\n"
                }
                put(text + "TRACE: none\n", name.file, folder, at: t)
            } else if agent.failed {
                out.append(line("assistant", at: now - 30, content: [["type": "text", "text": "stopped"]], stop: "end_turn"))
            }
            try? (out.joined(separator: "\n") + "\n").write(to: sub.appendingPathComponent("agent-\(agent.area)-\(agent.chunk).jsonl"), atomically: true, encoding: .utf8)
        }
        if let check = run.check {
            let c0 = start + check.start
            main.append(tool("Agent", ["description": "Final check"], at: c0 - 1))
            let lines = [line("user", at: c0, content: "Re-open every finding and write the gate."),
                         tool("Write", ["file_path": "\(folder.path)/gate.json"], at: start + check.gate - 1),
                         line("assistant", at: start + check.gate, content: [["type": "text", "text": "done"]], stop: "end_turn")]
            try? (lines.joined(separator: "\n") + "\n").write(to: sub.appendingPathComponent("agent-check.jsonl"), atomically: true, encoding: .utf8)
            put(json(run.drops.enumerated().map { i, d in ["id": "D\(i + 1)", "reviewer": d.reviewer, "path": d.path, "line": d.line, "title": d.title, "reason": d.reason, "kind": d.kind] as [String: Any] }),
                "drops.json", folder, at: start + check.drops)
            put(json(run.kept.map { ["id": $0.id, "severity": $0.severity, "path": $0.path, "line": $0.line, "title": $0.title, "body": $0.body] as [String: Any] }),
                "comments.json", folder, at: start + check.comments)
            put("GATE: \(run.gate)", "review.md", folder, at: start + check.comments)
            let blocking = run.kept.filter { $0.severity == "blocking" }.count, should = run.kept.filter { $0.severity == "should-fix" }.count
            var reasons: [[String: Any]] = []
            if blocking > 0 { reasons.append(["code": "open-blocking", "text": "\(blocking) blocking finding open"]) }
            if should > 0 { reasons.append(["code": "open-should-fix", "text": "\(should) should-fix findings open"]) }
            put(json(["gate": run.gate, "pack": "generic", "reasons": reasons, "ci": ["state": "green", "head": "4f1c9ae"],
                      "coverage": ["files": run.paths.count, "read": run.paths.count, "unread": [] as [Any]], "othersOpen": [] as [Any],
                      "cannotVerify": [] as [Any], "nitsNotShown": 0, "risk": ["payments"], "deepCheck": false]), "gate.json", folder, at: start + check.gate)
            main.append(line("assistant", at: start + check.gate + 4, content: [["type": "text", "text": "done"]], stop: "end_turn"))
        } else {
            main.append(tool("Bash", ["command": "git log -1"], at: now - 3))
        }
        let transcript = transcriptDir.appendingPathComponent(sessionName + ".jsonl")
        try? (main.joined(separator: "\n") + "\n").write(to: transcript, atomically: true, encoding: .utf8)
        return transcript
    }
}
