import AppKit
import DashCore
import NotchCore
import SwiftUI

/// `AINotch --dashboard-render today <out.png> --real [--at <unix>] [--span day] [--list <file>] [--measure]`: the street
/// of a real day, drawn off the screen. Only reads: the state files, the history log and Claude Code's transcripts. No
/// socket, network or Keychain, so what needs you, reviews and releases are left out. It prints numbers only; chats'
/// titles are private and go to `--list` when asked. `--at` is an earlier moment, without the chats open now.
@MainActor
enum TodayReal {
    static func model(_ arguments: [String], span: TodaySpan, open: String?) -> TodayModel {
        let past = DashRender.option("--at", arguments).flatMap(Double.init), now = past ?? Date().timeIntervalSince1970
        var all = past == nil ? live(now) : []
        let store = DayHistoryStore(root: DayLog.root, projects: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true), writes: false)
        let before = footprint()
        let read = time { store.updateNow(all.map { DayHistoryStore.Chat($0.state, name: $0.named) }, now: now) }
        settle(&all, store, now)
        let told = all.map { DayHistoryStore.Chat($0.state, name: $0.named) }, chats = all.filter { !folds($0.state) }, folded = all.map(\.state).filter(folds)
        let held0 = footprint()
        malloc_zone_pressure_relief(nil, 0)
        print(String(format: "memory after the first read %.0f MB, given back %.0f MB", held0, held0 - footprint()))
        let again = time { store.updateNow(told, now: now + 2) }
        let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        let shown = chats.map { (state: $0.state, title: $0.title) }
        func day(_ span: TodaySpan, _ now: Double) -> TodayDay { TodayDay.read(store, chats: shown, folded: folded, rows: [], span: span, midnight: midnight, now: now) }
        print(String(format: "first read %.0f ms, next %.1f ms, memory %.0f -> %.0f MB, %d chats open, %d automatic runs", read, again, before, footprint(), chats.count, folded.count))
        let held = store.lanes(from: midnight, to: now)
        print("held: \(held.count) chats, \(held.count(where: \.isAutomatic)) of them automatic, \(held.reduce(0) { $0 + $1.requests.count }) requests, \(held.reduce(0) { $0 + $1.requests.reduce(0) { $0 + $1.steps.count } }) steps, \(held.reduce(0) { $0 + $1.requests.reduce(0) { $0 + $1.waits.count } }) waits")
        for span in TodaySpan.allCases { report(span, day(span, now), now) }
        if let path = DashRender.option("--list", arguments) { list(day(.day, now).lanes, to: path) }

        let first = day(span, now)
        var s = TodaySnapshot()
        s.lanes = first.lanes; s.firstChat = first.first; s.hasLanes = true; s.automatic = first.automatic
        s.builds = .off(reason: ""); s.reviews = .off(reason: ""); s.issues = .off(reason: "")
        let model = TodayModel(s, now: now, span: span, open: open)
        if arguments.contains("--measure") { measure(s, now: now) { day(span, $0) } }
        return model
    }

    /// Who started each chat, and without those whose process is gone: as the store does it.
    private static func settle(_ all: inout [(state: SessionState, title: String, named: String?)], _ store: DayHistoryStore, _ now: Double) {
        let origins = ChatOrigins(), known = Dictionary(all.map { ($0.state.id, $0) }, uniquingKeysWith: { $1 })
        let chats = origins.settle(all.map(\.state), isHeadless: store.isHeadless).chats, claimed = Set(chats.compactMap(\.pid))
        let over = chats.filter { origins.isOver($0, claimed: claimed, now: now) }
        print("\(all.count) files, \(all.count - chats.count) of them a second file of a run, \(over.count) without a process left")
        all = chats.filter { chat in !over.contains { $0.id == chat.id } }.map { chat in
            let was = known[chat.id]!
            return (chat, was.title == was.state.project ? chat.project : was.title, was.named)
        }
    }
    /// As the store does it (`SessionStore.isFolded`): there is no approval centre here.
    private static func folds(_ s: SessionState) -> Bool { s.isAutomatic && s.phase != .waiting }

    /// The chats open now, as the state files have them: read, never cleaned up.
    private static func live(_ now: Double) -> [(state: SessionState, title: String, named: String?)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: NotchPaths.sessions, includingPropertiesForKeys: nil)) ?? []
        let states = files.filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder.notch.decode(SessionState.self, from: Data(contentsOf: $0)) }.filter { s in
            guard s.turnStartedAt != nil || s.toolCount > 0 || s.firstPrompt != nil || s.sessionTitle != nil else { return false }
            return s.phase != .idle || s.pid.map { kill($0, 0) == 0 } ?? false || s.finishedAt.map { now - $0 < AgentGroups.readyFor } ?? false
        }
        var names: [String: ChatTitles.Found]?
        ChatTitles().refresh(states) { found in MainActor.assumeIsolated { names = found } }
        while names == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return states.map { s in
            let found = names?[s.id], name = s.kind == .cursor ? found?.cursor : s.kind == .claude ? found?.custom ?? s.sessionTitle ?? found?.ai : s.sessionTitle
            return (s, name ?? s.firstPrompt.flatMap { $0.hasPrefix("<") ? nil : $0 } ?? s.project, name)
        }
    }

    /// What the street came to, without a word of what it says.
    private static func report(_ span: TodaySpan, _ day: TodayDay, _ now: Double) {
        var s = TodaySnapshot()
        s.lanes = day.lanes; s.hasLanes = true
        var scene = StreetScene()
        let ms = time { scene = StreetScene(s, now: now, room: 3) }, requests = scene.houses.flatMap(\.requests)
        print("\(span.rawValue): \(scene.houses.count) houses, \(requests.count) requests, \(requests.reduce(0) { $0 + $1.steps.count }) windows, most in a house \(scene.houses.map { $0.requests.reduce(0) { $0 + $1.steps.count } }.max() ?? 0)" + String(format: ", made in %.2f ms", ms))
        print("  named by its folder or nothing: \(day.lanes.filter { $0.name.isEmpty || $0.name == $0.repository }.count), titles over 60 letters: \(day.lanes.filter { $0.name.count > 60 }.count), same title twice: \(day.lanes.count - Set(day.lanes.map(\.name)).count)")
    }

    private static func list(_ lanes: [TodayLane], to path: String) {
        let lines = lanes.flatMap { l in
            ["\(l.id.prefix(8)) [\(l.tone.word)] \(l.name) | \(l.repository ?? "-") | \(l.requests.count) requests, waits \(l.isComplete ? "known" : "partly known")"]
                + l.requests.map { r in "    \(TodayWords.clock(r.start))-\(r.end.map(TodayWords.clock) ?? "now") \(r.title) (\(r.steps.count) steps, \(r.steps.filter { $0.phrase != nil }.count) with words, \(r.waits.count) waits)" }
        }
        try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: URL(fileURLWithPath: path))
    }

    /// The cost of "Now" moving on: the day read again (off the main thread), then made into a street.
    private static func measure(_ start: TodaySnapshot, now: Double, day: (Double) -> TodayDay) {
        var s = start
        let reads = (1...30).map { i in time { s.lanes = day(now + Double(i) * 15).lanes } }.sorted(), made = (1...30).map { i in time { _ = StreetScene(s, now: now + Double(i) * 15, room: 3) } }.sorted()
        print(String(format: "now moves: reading the day %.1f ms (off the main thread), its street %.2f ms; memory %.0f MB", reads[15], made[15], footprint()))
    }

    private static func time(_ work: () -> Void) -> Double { let a = DispatchTime.now().uptimeNanoseconds; work(); return Double(DispatchTime.now().uptimeNanoseconds - a) / 1e6 }
    private static func footprint() -> Double { Double(ProcessList.usage(of: getpid())?.footprint ?? 0) / 1_048_576 }
}
