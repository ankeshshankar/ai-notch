import DashCore
import Foundation
import NotchCore

/// `AINotch --own-chats-selfcheck`: what the store, Today and Agents make of the chats in CLAUDE_NOTCH_SESSIONS, asked line
/// by line on standard input ("look", "deny <chat>", "cursor open", "cursor closed"); each answer is one line of JSON.
/// For scripts/dev/test-own-chats.py, which starts made-up agents. Nothing is scanned, asked or told.
@MainActor
enum OwnChatsCheck {
    nonisolated static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--own-chats-selfcheck") else { return }
        let environment = ProcessInfo.processInfo.environment
        guard environment["CLAUDE_NOTCH_SESSIONS"] != nil, environment["CLAUDE_NOTCH_SOCKET"] != nil else { print("needs CLAUDE_NOTCH_SESSIONS and CLAUDE_NOTCH_SOCKET"); exit(2) }
        exit(MainActor.assumeIsolated { run() })
    }

    private static func run() -> Int32 {
        let store = SessionStore(), folder = NotchPaths.sessions.path
        store.approvals.start()
        defer { store.approvals.stop() }
        ChatOrigins.isCursorOpen = { false }
        ChatOrigins.cursorGrace = 6
        // This Mac's own agents are at work meanwhile: only the made-up ones count.
        let made = (folder as NSString).deletingLastPathComponent
        ChatOrigins.table = { ChatOrigins.ownProcesses()?.filter { $0.path.hasPrefix(made) || $0.path.hasPrefix("/private" + made) } }
        func spin(_ seconds: Double) { let end = Date().addingTimeInterval(seconds); while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        while let line = readLine() {
            let words = line.split(separator: " ").map(String.init)
            switch (words.first, words.dropFirst().first) {
            case ("look", _): break
            case ("cursor", let word): ChatOrigins.isCursorOpen = { word == "open" }
            case ("deny", let chat):
                spin(0.7)
                for item in store.approvals.pending where item.request.session == chat { store.approvals.answer(item.id, .deny) }
            default: return 0
            }
            // Two seconds of the store's clock.
            for _ in 0..<8 { store.reloadForCheck(); spin(0.25) }
            answer(store)
        }
        return 0
    }

    private static func answer(_ store: SessionStore) {
        let now = Date().timeIntervalSince1970, shown = store.shown, folded = store.automatic
        let midnight = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        let chats = store.sessions.map { s -> [String: Any] in
            ["id": s.id, "by": s.startedBy ?? "", "parent": s.parentId ?? "", "phase": s.phase.rawValue, "name": store.title(of: s), "place": s.project, "folded": store.isFolded(s)]
        }
        let lanes = Dictionary(store.dayHistory.lanes(from: midnight, to: now).map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let day = TodayDay.read(store.dayHistory, chats: shown.map { ($0, store.title(of: $0)) }, folded: folded, rows: [], span: .day, midnight: midnight, now: now)
        let asking = Dictionary(store.approvals.pending.map { ($0.request.session, $0.request.since) }, uniquingKeysWith: min)
        let agents = AgentsSnapshot.live(shown, folded: folded, title: store.title(of:), lanes: lanes, tasks: .shared, asking: asking, now: now)
        let out: [String: Any] = [
            "chats": chats, "listed": store.listed.map(\.id), "shown": shown.map(\.id), "working": store.working.count, "tasks": store.runningTasks, "asking": asking.keys.sorted(),
            "tree": store.tree().counts.total,
            "houses": Dictionary(uniqueKeysWithValues: day.lanes.map { ($0.id, $0.runs) }), "others": day.automatic,
            "rows": Dictionary(uniqueKeysWithValues: agents.rows.map { ($0.id, $0.runs.map(\.id).sorted()) }), "end": agents.automatic.map(\.id).sorted(),
            "tab": AgentsSnapshot.active(shown, asking: Set(asking.keys), now: now),
            "ends": lanes.mapValues { $0.requests.last.map { $0.end == nil ? "open" : $0.outcome?.rawValue ?? "none" } ?? "" },
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]) else { return print("{}") }
        print(String(decoding: data, as: UTF8.self))
        fflush(stdout)
    }
}
