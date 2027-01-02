import AppKit
import Foundation
import NotchCore

/// What a chat's file does not say by itself: who started a chat that began before the hook noted it, and which folder
/// Cursor's command line means. Each is worked out once; only processes' paths, parents and one flag are looked at.
@MainActor
final class ChatOrigins {
    static let cursorApp = "com.todesktop.230313mzl4w4u92"

    private var starts: [String: RunStart.Origin] = [:]
    /// The process each chat was looked at in: one opened anew is looked at again.
    private var looked: [String: Int32] = [:]
    private var folders: [String: String?] = [:]
    /// Chats that Cursor's command line runs for certain, though their files name no process.
    private(set) var commandLine: Set<String> = []

    /// The chats with what was found filled in. `twins`: second files of a Cursor run, left by Claude Code's hooks, which
    /// Cursor runs too; they are no chats, but they hold the process of the chat whose shell ran it.
    func settle(_ chats: [SessionState], isHeadless: (String) -> Bool) -> (chats: [SessionState], twins: Set<String>) {
        let ids = Set(chats.map(\.id))
        let twins = Set(chats.filter { $0.entrypoint == nil && ids.contains("cursor-" + $0.id) }.map(\.id))
        for twin in twins { take(twin: chats.first { $0.id == twin }!, in: chats) }
        var out = chats.filter { !twins.contains($0.id) }
        for i in out.indices {
            if out[i].isCursorAgent, let folder = folder(out[i].cwd) { commandLine.insert(out[i].id); out[i].cwd = folder }
            guard out[i].startedBy == nil, !out[i].id.hasPrefix("report-") else { continue }
            look(out[i], in: out)
            guard let start = starts[out[i].id] else {
                // Its transcript may tell, when nothing else does.
                if out[i].kind == .claude, isHeadless(out[i].id) { out[i].startedBy = Starter.script.rawValue }
                continue
            }
            out[i].startedBy = start.starter?.rawValue
            if out[i].parentId == nil { out[i].parentId = start.parent }
        }
        starts = starts.filter { ids.contains($0.key) }
        looked = looked.filter { ids.contains($0.key) }
        commandLine.formIntersection(ids)
        return (out, twins)
    }

    private func take(twin: SessionState, in chats: [SessionState]) {
        let id = "cursor-" + twin.id
        guard starts[id]?.starter != .chat, let pid = twin.pid, let process = ProcessTree.process(pid), RunStart.program(process.path) == .claude,
              process.start <= twin.startedAt + 2 else { return }
        commandLine.insert(id)
        starts[id] = RunStart.Origin(starter: .chat, parent: RunStart.chat(running: pid, in: chats, own: id), caller: pid)
    }

    private func look(_ chat: SessionState, in chats: [SessionState]) {
        guard let pid = chat.pid, looked[chat.id] != pid, starts[chat.id]?.starter != .person else { return }
        looked[chat.id] = pid
        let chain = RunStart.chain(from: pid, read: ProcessTree.process)
        guard let own = chain.first, !RunLife.isGone(found: own.start, began: chat.pidStartedAt, lastReport: chat.updatedAt) else { return }
        let program: RunStart.Program? = switch chat.kind { case .claude: .claude; case .cursor: .cursor; case .codex: .codex; case .gemini: .gemini; case .other: nil }
        var start = program.map { RunStart.origin(of: $0, chain: chain, own: 0, chat: chat.id, environment: [:], arguments: ProcessTree.arguments(pid) ?? [], entrypoint: chat.entrypoint) }
            ?? RunStart.origin(chain: chain, own: 0, chat: chat.id, environment: [:], isPrint: false)
        guard start.starter != nil else { return }
        if start.parent == nil, let caller = start.caller { start.parent = RunStart.chat(running: caller, in: chats, own: chat.id) }
        starts[chat.id] = start
    }

    private func folder(_ path: String) -> String? {
        if let known = folders[path] { return known }
        let found = CursorFolder.real(path)
        folders[path] = found
        return found
    }

    // MARK: A Cursor run without a process

    private var running: (at: Double, starts: [Double]) = (0, [])

    /// Whether a Cursor chat whose file names no process is over: no command-line Cursor that could be it runs. One in the
    /// Cursor app, which has no process of its own, is over when the app is gone in the middle of its turn; a quiet one is
    /// left alone. `claimed`: the processes other chats name.
    func isOver(_ chat: SessionState, claimed: Set<Int32>, now: Double) -> Bool {
        guard chat.isCursorAgent, chat.pid == nil else { return false }
        if chat.appBundleId == Self.cursorApp, !commandLine.contains(chat.id) {
            guard chat.phase != .idle || !chat.runningAgents.isEmpty, isCursorGone(now) else { return false }
        } else if !commandLine.contains(chat.id), Self.isCursorOpen() { return false }
        if now - running.at >= 1 || now < running.at {
            // A list that cannot be read says nothing.
            guard let table = Self.table() else { return false }
            running = (now, table.filter { RunStart.program($0.path) == .cursor && !claimed.contains($0.pid) }.map(\.start))
        }
        return RunLife.isOver(lastReport: chat.updatedAt, running: running.starts)
    }

    private var cursorGone: (since: Double, last: Double)?

    /// No Cursor app, by the system's list and by the processes, each time it was looked for over the last minute: one that
    /// starts again is back by then. A pause in the looking (the Mac slept) begins the minute anew.
    private func isCursorGone(_ now: Double) -> Bool {
        guard !Self.isCursorOpen(), let table = Self.table(), !table.contains(where: \.isCursorApp) else { cursorGone = nil; return false }
        let since = cursorGone.flatMap { now >= $0.last && now - $0.last <= 5 ? $0.since : nil } ?? now
        cursorGone = (since, now)
        return now - since >= Self.cursorGrace
    }

    /// All replaced in a check.
    static var cursorGrace = 60.0
    static var table: () -> [RunProcess]? = { ownProcesses() }
    static var isCursorOpen: () -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: cursorApp).isEmpty }

    /// This user's processes with their paths; the shared list has none.
    static func ownProcesses() -> [RunProcess]? {
        ProcessList.sharedTable(maxAge: 1)?.filter { $0.uid == getuid() }.map { RunProcess(pid: $0.pid, parent: $0.ppid, start: $0.start, path: ProcessList.path(of: $0.pid)) }
    }
}
