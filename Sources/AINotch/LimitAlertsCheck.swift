import Foundation
import NotchCore

/// `AINotch --limit-alerts-check`: every way a reading comes in, through the real account store and the real alerts, on made-up
/// accounts in a folder and settings of its own; then once more as the app connects them. What would be sent is collected, never
/// sent. Nobody is asked for a limit.
@MainActor
enum LimitAlertsCheck {
    nonisolated static func runIfAsked(_ args: [String]) {
        if args.contains("--limit-alerts-check") { exit(MainActor.assumeIsolated { run() }) }
    }

    private static func run() -> Int32 {
        var checks = 0, failures = 0
        func expect(_ ok: Bool, _ what: String) {
            checks += 1
            if !ok { failures += 1; print("FAILED: \(what)") }
        }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ai-notch-limit-alerts-\(getpid())"), suite = "ai-notch-limit-alerts-\(getpid())"
        setenv("CLAUDE_NOTCH_SESSIONS", base.appendingPathComponent("sessions").path, 1)
        setenv("CLAUDE_NOTCH_NO_PROBE", "1", 1)
        guard let defaults = UserDefaults(suiteName: suite) else { print("no settings of its own"); return 1 }
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: base) }

        let now = Date().timeIntervalSince1970, near = now + 3 * 3600, far = now + 4 * 86400
        func five(_ used: Double) -> AccountWindow { AccountWindow(id: "session", label: "5-hour", kind: .session, used: used, resetsAt: near, minutes: 300) }
        func week(_ used: Double) -> AccountWindow { AccountWindow(id: "week", label: "Week", kind: .weekly, used: used, resetsAt: far, minutes: 10080) }
        func months(_ used: Double...) -> [AccountWindow] {
            zip([("total", "Overall"), ("auto", "Cursor models"), ("api", "Other models")], used).map { AccountWindow(id: $0.0, label: $0.1, kind: .monthly, used: $1, resetsAt: far, minutes: 43200) }
        }
        func feed(_ five: Double, _ week: Double, at: Double) -> ToolLimits {
            ToolLimits(fiveHour: LimitWindow(usedPercent: five, resetsAt: near, minutes: 300), weekly: LimitWindow(usedPercent: week, resetsAt: far, minutes: 10080), plan: nil, at: at, source: "statusline")
        }
        func reading(_ windows: [AccountWindow], at: Double, _ source: AccountReading.Source = .asked) -> AccountReading { AccountReading(windows: windows, at: at, source: source, triedAt: at) }
        let claude = AIAccount.standard(.claude), codex = AIAccount.standard(.codex), cursor = AIAccount.standard(.cursor)
        func added(_ tool: AccountTool, _ name: String) -> AIAccount { AIAccount(id: tool.rawValue + "-" + name.lowercased(), tool: tool, name: name, folder: base.path + "/" + name) }
        let work = added(.claude, "Work"), team = added(.codex, "Team"), lab = added(.codex, "Lab")
        // As the version before left it: readings of a minute ago, every limit over a mark, and Claude Code's own told at 80%.
        AccountList(accounts: [work, team, lab]).save()
        AccountReadings.save([work.id: reading([week(91)], at: now - 60), team.id: reading([week(99)], at: now - 60), lab.id: reading([week(40)], at: now - 60), codex.id: reading([five(96), week(85)], at: now - 60), cursor.id: reading(months(85, 90, 97), at: now - 60)])
        defaults.set(["weekly-80-\(Int(far / 60))"], forKey: "limits.alertsSent")

        var sent: [(id: String, title: String, body: String)] = []
        /// The app, started: its store and its alerts.
        func start() -> AccountStore {
            let alerts = LimitAlerts(defaults: defaults) { sent.append(($0, $1, $2)) }, store = AccountStore(tools: [.claude, .codex, .cursor])
            store.onReadings = { alerts.check($0) }
            return store
        }
        /// What was sent since the last look.
        func news() -> [String] { defer { sent = [] }; return sent.map(\.title) }

        var store = start()
        store.tick(now: now, busy: [.claude, .codex, .cursor], feed: feed(20, 85, at: now - 30))
        expect(store.groups.count == 6, "six accounts: \(store.groups.count)")
        expect(news() == [], "the first start after the update says nothing")
        store.tick(now: now, busy: [], feed: feed(81, 85, at: now - 20))
        expect(sent.first.map { $0.body.hasPrefix("81% used. Resets ") && $0.body.contains("M") } == true, "how much and when: \(sent.first?.body ?? "-")")
        expect(news() == ["Claude Code, Main: 19% left of 5 hours"], "the status line")
        store.took(.success(reading([five(82), week(96)], at: now - 10)), for: claude)
        expect(news() == ["Claude Code, Main: 4% left of the week"], "Claude Code's answer")
        store.tick(now: now, busy: [], feed: feed(82, 96, at: now - 10))
        expect(news() == [], "the same numbers in the file it is kept in")
        store.took(.success(reading([week(96)], at: now - 10)), for: work)
        expect(sent.map(\.id) == [work.id] && news() == ["Claude Code, Work: 4% left of the week"], "a second Claude account")
        store.took(.success(reading(months(96, 97, 98), at: now - 10)), for: cursor)
        expect(sent.first?.body.hasPrefix("Also 4% left of the month. Both reset ") == true, "what passed with it: \(sent.first?.body ?? "-")")
        expect(news() == ["Cursor: 3% left for Cursor models"], "two of Cursor's limits are one notification")
        store.took(.failure(.offline), for: codex)
        store.took(logged: [codex.id: reading([five(97), week(95)], at: now + 5, .log), team.id: reading([week(99)], at: now + 5, .log)])
        expect(news() == ["Codex, Main: 5% left of the week"], "a chat's log, newer than the failed try")

        store = start()
        store.tick(now: now, busy: [], feed: feed(83, 97, at: now - 5))
        expect(news() == [], "the next start repeats nothing")
        defaults.set(false, forKey: LimitAlerts.enabledKey)
        store.took(.success(reading([five(96), week(97)], at: now + 1)), for: claude)
        expect(news() == [], "switched off")
        defaults.set(true, forKey: LimitAlerts.enabledKey)
        store.took(.success(reading([five(97), week(97)], at: now + 2)), for: claude)
        expect(news() == [], "switched on again: what passed in between is no news")

        // A mark passed while the app was closed, and the first try after that fails. The store saves beside the main thread.
        usleep(300_000)
        var readings = AccountReadings.load()
        readings[lab.id] = reading([week(96)], at: now - 50)
        AccountReadings.save(readings)
        store = start()
        store.took(.failure(.offline), for: lab)
        store.tick(now: now, busy: [], feed: feed(97, 97, at: now + 2))
        expect(store.reading(lab)?.windows.first?.used == 96 && store.reading(lab)?.failure == .offline, "it keeps the numbers from before")
        expect(news() == [], "a try that failed tells nothing of them")
        store.took(.success(reading([week(96)], at: now + 3)), for: lab)
        expect(news() == ["Codex, Lab: 4% left of the week"], "the next one that is answered does")

        // As the app puts it together when it starts: the one store that everything reads, connected by the sessions' own.
        usleep(300_000)
        defaults.removePersistentDomain(forName: suite)
        AccountReadings.save([work.id: reading([week(40)], at: now - 60)])
        let sessions = SessionStore(), app = AccountStore.shared
        func sendsWork(_ used: Double, at: Double) -> [String] {
            app.took(.success(reading([week(used)], at: at)), for: work)
            return news()
        }
        expect(sendsWork(85, at: now - 50) == [], "not connected")
        sessions.connectAccounts(alerts: LimitAlerts(defaults: defaults) { sent.append(($0, $1, $2)) })
        sessions.readLimitsForCheck()
        expect(sendsWork(85, at: now - 40) == [], "connected: the first reading is no news")
        expect(sendsWork(96, at: now - 30).first?.hasSuffix("Work: 4% left of the week") == true, "the app's own store tells the app's alerts")
        app.took(.success(reading([five(40), week(41)], at: now)), for: claude)
        expect(LimitsFile.load()?.weekly?.usedPercent == 41 && sessions.claudeLimits?.fiveHour?.usedPercent == 40, "Claude Code's answer is kept where the status line's is")
        LimitsFile.save(feed(84, 42, at: now + 1))
        sessions.readLimitsForCheck()
        expect(sessions.claudeLimits?.fiveHour?.usedPercent == 84, "the status line's file is read")
        // On a Mac without Claude Code its own account is not among them.
        let isHere = app.accounts.contains { $0.id == claude.id }
        expect(sent.map(\.id) == (isHere ? [claude.id] : []) && news().allSatisfy { $0.hasSuffix(": 16% left of 5 hours") }, "and told from there")
        // Its folder goes once the last reading is saved.
        usleep(300_000)
        print("limit alerts check: \(checks - failures)/\(checks) ok")
        return failures == 0 ? 0 : 1
    }
}
