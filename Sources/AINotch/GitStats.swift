import Foundation

/// Lines committed to each repository per day, from `git log --numstat`, for comparing with
/// what Claude Code wrote. Lockfiles and binary files are left out: they are not written code.
/// Half a year of history in every repository takes seconds of work, and only the notch's Code panel shows it: it is
/// read when that panel opens, never on a timer.
final class GitStats: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ai-notch.git", qos: .utility)
    private let onUpdate: @Sendable ([String: [String: LineTally]]) -> Void
    private static let skipped = ["pnpm-lock.yaml", "package-lock.json", "yarn.lock", "Podfile.lock", "Cargo.lock", "Gemfile.lock", "composer.lock"]
    /// Opening the panel again sooner than this shows the last reading as it is.
    static let minGap: Double = 300
    /// The last good reading of each repository; used only on `queue`.
    private var last: [String: [String: LineTally]] = [:]

    init(onUpdate: @escaping @Sendable ([String: [String: LineTally]]) -> Void) {
        self.onUpdate = onUpdate
    }

    static func isDue(lastReadAt: Double, now: Double) -> Bool { now - lastReadAt > minGap }

    /// Reads the last `days` of history of each repository in `repos`. The last reading stays on screen meanwhile.
    func refresh(_ repos: [String], days: Int) {
        queue.async { [self] in
            // A repository git could not answer for keeps its last numbers; one whose folder is gone has none.
            last = repos.reduce(into: [:]) { result, repo in
                guard FileManager.default.fileExists(atPath: repo) else { return }
                result[repo] = Self.log(repo, days: days) ?? last[repo] ?? [:]
            }
            onUpdate(last)
        }
    }

    private static func log(_ repo: String, days: Int) -> [String: LineTally]? {
        // Author time and subject per commit: a commit rebased or cherry-picked onto another
        // branch keeps both, so each change counts once however many branches carry it.
        Git.text(repo, ["log", "--all", "--no-merges", "--since=\(days).days", "--numstat", "--format=@%at %s"], timeout: 60).map(tally)
    }

    /// Lines per day in the text `git log` printed.
    static func tally(_ history: String) -> [String: LineTally] {
        var byDay: [String: LineTally] = [:]
        var day = ""
        var seen = Set<Substring>()
        var isCopy = false
        for line in history.split(separator: "\n") {
            if line.hasPrefix("@"), let stamp = Double(line.dropFirst().prefix { $0 != " " }) {
                day = UsageScanner.day(of: stamp)
                isCopy = !seen.insert(line).inserted
                continue
            }
            let fields = line.split(separator: "\t", maxSplits: 2)
            guard !isCopy, fields.count == 3, let added = Int(fields[0]), let removed = Int(fields[1]), !day.isEmpty else { continue }
            let name = (String(fields[2]) as NSString).lastPathComponent
            if skipped.contains(name) { continue }
            byDay[day, default: LineTally()].add(LineTally(added: added, removed: removed, files: 1))
        }
        return byDay
    }
}
