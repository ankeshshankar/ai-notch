import Foundation

/// The mark a running review pass leaves in its folder (`run.pid`, `reply-run.pid` for a reply read): which process,
/// started when, from which executable, by which copy of the app. A pass whose app quit or crashed is found by it on
/// the next launch and stopped, so no run goes on spending money untracked. No AppKit, no signals here.
public struct RunMarker: Codable, Equatable, Sendable {
    public var pid: Int32
    /// The process's start time from the kernel (seconds since 1970): a reused pid has another.
    public var started: Double
    /// The executable the kernel reports for it.
    public var path: String
    /// The app's own pid when it started the pass.
    public var owner: Int32

    public init(pid: Int32, started: Double, path: String, owner: Int32) {
        self.pid = pid; self.started = started; self.path = path; self.owner = owner
    }

    public static func fileName(reply: Bool) -> String { reply ? "reply-run.pid" : "run.pid" }

    public enum Verdict: Equatable, Sendable {
        /// The pass is still running and no app tracks it: stop it.
        case stop
        /// The process is gone: the mark is just removed.
        case gone
        /// The pid now belongs to another process (other start time or executable): never touched.
        case notOurs
        /// The copy of the app that started it is still running and tracks it.
        case tracked
    }

    /// `live`: what the kernel says now about `pid` (nil: no such process). `ownerRuns`: the app that started it is still running.
    public func verdict(live: (started: Double, path: String)?, ownerRuns: Bool) -> Verdict {
        guard let live else { return .gone }
        guard abs(live.started - started) < 1, live.path == path else { return .notOurs }
        return ownerRuns ? .tracked : .stop
    }

    public static func read(_ url: URL) -> RunMarker? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(RunMarker.self, from: $0) }
    }

    public func write(to url: URL) { try? JSONEncoder().encode(self).write(to: url, options: .atomic) }
}
