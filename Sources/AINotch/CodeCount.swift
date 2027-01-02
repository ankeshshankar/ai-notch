import Foundation

/// The lines Claude Code wrote, and what git has of the same repositories: the
/// count behind the Code page.
struct CodeCount {
    struct Repo: Equatable {
        /// Its main folder.
        var root: String
        var wrote: LineTally
        /// Nil when git was not read, or not for this one.
        var git: LineTally?
    }
    /// Day → repository's main folder ("" outside any) → lines; and repository → day → lines.
    let lines: [String: [String: LineTally]], git: [String: [String: LineTally]]
    let now: Double
    static let weeks = 26
    /// The 30 days, today included, begin here.
    let monthStart: String

    init(lines: [String: [String: LineTally]], git: [String: [String: LineTally]], now: Double) {
        self.lines = lines; self.git = git; self.now = now
        monthStart = UsageScanner.day(of: now - 29 * 86_400)
    }

    static let about = "From the edits in Claude Code's transcripts, helpers included, by git repository; files outside a repository, and those in temporary folders, are left out. Git counts every commit in those repositories, on any branch, by anyone and any tool, once each, without lockfiles."

    /// The days of the grid, oldest first: whole weeks from a Monday, ending today.
    var days: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: now))
        let weekday = (calendar.component(.weekday, from: today) + 5) % 7 // Monday 0 … Sunday 6
        guard let start = calendar.date(byAdding: .day, value: -(Self.weeks - 1) * 7 - weekday, to: today) else { return [] }
        let count = (Self.weeks - 1) * 7 + weekday + 1
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }.map { UsageScanner.day(of: $0.timeIntervalSince1970) }
    }

    /// A day's lines in all repositories.
    func wrote(on day: String) -> LineTally { Self.inRepos(lines[day]) }
    private static func inRepos(_ repos: [String: LineTally]?) -> LineTally {
        var sum = LineTally()
        for (repo, tally) in repos ?? [:] where !repo.isEmpty { sum.add(tally) }
        return sum
    }
    /// From a day on; nil is all there is on record.
    func wrote(since day: String?) -> LineTally {
        var sum = LineTally()
        for (key, repos) in lines where day.map({ key >= $0 }) ?? true { sum.add(Self.inRepos(repos)) }
        return sum
    }
    /// From a day on, in files that are in no repository. With `wrote` it is what Usage says for the same days.
    func outside(since day: String) -> LineTally {
        lines.reduce(into: LineTally()) { sum, d in if d.key >= day, let tally = d.value[""] { sum.add(tally) } }
    }
    func committed(on day: String) -> LineTally {
        var sum = LineTally()
        for byDay in git.values { if let t = byDay[day] { sum.add(t) } }
        return sum
    }
    func committed(since day: String) -> LineTally {
        var sum = LineTally()
        for byDay in git.values { for (key, tally) in byDay where key >= day { sum.add(tally) } }
        return sum
    }
    /// The first day any edit is on record.
    var firstDay: String? { lines.filter { !$0.value.isEmpty }.keys.min() }

    /// The repositories it wrote in, the most lines first.
    func repos(since day: String) -> [Repo] { repos { $0 >= day } }
    func repos(on day: String) -> [Repo] { repos { $0 == day } }
    private func repos(_ isIn: (String) -> Bool) -> [Repo] {
        var byRepo: [String: LineTally] = [:]
        for (key, repos) in lines where isIn(key) {
            for (repo, tally) in repos where !repo.isEmpty { byRepo[repo, default: LineTally()].add(tally) }
        }
        return byRepo.map { root, wrote in
            Repo(root: root, wrote: wrote, git: git[root].map { byDay in
                var sum = LineTally()
                for (key, tally) in byDay where isIn(key) { sum.add(tally) }
                return sum
            })
        }.sorted { ($0.wrote.added, $0.wrote.removed, $1.root) > ($1.wrote.added, $1.wrote.removed, $0.root) }
    }

    /// How strong a day shows, 0 to 1 of the most: on a log scale, so a quiet day still shows.
    static func level(_ added: Int, most: Int) -> Double { added > 0 && most > 0 ? log(Double(added) + 1) / log(Double(most) + 1) : 0 }
}
