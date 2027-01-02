import Foundation

/// Which session started which. A launcher (an orchestrating session that runs a script which starts more
/// sessions) is the parent of the sessions below it. Two sources, the first one wins:
///  1. `AI_NOTCH_PARENT_SESSION`, exported by the launcher script and stored by the hook as `parentId`;
///  2. the process tree: walking up from a session's pid, the first ancestor that is another session's pid.
/// Only pids, parent pids and session ids are read; never a command line or an environment.
/// A link, once seen, is kept after the launcher's process exits (the children are then re-parented to pid 1).
public struct ParentLinks: Equatable, Sendable {
    /// How many parent hops the walk takes before it gives up.
    public static let maxHops = 8
    /// A session with no parent found is looked at again after this many seconds.
    public static let retryAfter: Double = 30

    /// child session id -> parent session id, for every link seen so far.
    public private(set) var seen: [String: String]
    private var checkedAt: [String: Double] = [:]
    /// The children whose own file named the parent, not the process tree.
    private var named: Set<String> = []

    public init(seen: [String: String] = [:]) { self.seen = seen }

    /// The launcher's id from the environment: a plain id of sane length, not the session's own.
    public static func explicit(_ value: String?, own: String) -> String? {
        guard let value else { return nil }
        let id = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.count <= 128, id != own,
              id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }) else { return nil }
        return id
    }

    /// The nearest ancestor of `pid` that is the pid of a session in `owners`, within `maxHops`.
    /// `parentOf` gives a process's parent pid (nil when unknown); the walk stops at pid 1.
    public static func ancestor(of pid: Int32, ownedBy owners: [Int32: SessionState], parentOf: (Int32) -> Int32?, own: SessionState) -> String? {
        var current = pid
        for _ in 0..<maxHops {
            guard let up = parentOf(current), up > 1, up != current else { return nil }
            // A pid that began after the child cannot be its launcher (the number was reused).
            if let owner = owners[up], owner.id != own.id, owner.startedAt <= own.startedAt { return owner.id }
            current = up
        }
        return nil
    }

    /// The sessions with `parentId` filled in: the explicit one, else one seen before, else the process tree.
    /// Links of sessions that are gone are forgotten.
    public mutating func apply(_ sessions: [SessionState], now: Double, parentOf: (Int32) -> Int32?) -> [SessionState] {
        var owners: [Int32: SessionState] = [:]
        // Two chats with one process: the one that began first is its own, the other was written down with its caller's.
        for s in sessions { if let pid = s.pid, owners[pid].map({ s.startedAt < $0.startedAt }) ?? true { owners[pid] = s } }
        let ids = Set(sessions.map(\.id))
        var out = sessions
        for i in out.indices {
            let s = out[i]
            if let explicit = s.parentId, explicit != s.id {
                seen[s.id] = explicit
                named.insert(s.id)
            } else if s.startedBy == Starter.person.rawValue || named.remove(s.id) != nil {
                // A run that you went on with by hand belongs to no other chat any more; nor does one whose file names none now.
                seen[s.id] = nil
            } else if seen[s.id] == nil, let pid = s.pid, now - (checkedAt[s.id] ?? -.infinity) >= Self.retryAfter {
                checkedAt[s.id] = now
                if let found = Self.ancestor(of: pid, ownedBy: owners, parentOf: parentOf, own: s) { seen[s.id] = found }
            }
            out[i].parentId = seen[s.id]
        }
        seen = seen.filter { ids.contains($0.key) }
        checkedAt = checkedAt.filter { ids.contains($0.key) }
        named.formIntersection(ids)
        return out
    }
}

#if canImport(Darwin)
import Darwin

public enum ProcessTree {
    /// The parent pid of `pid` (sysctl; nothing else is read), nil when the process is gone.
    public static func parent(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}
#endif
