import Foundation
import NotchCore

// What the Code page says, from plain values: the lines Claude Code wrote on each day of the last 26 weeks, in 30 days and
// since it is on record, beside what git has of the same repositories. The sums are `CodeCount`'s.

struct CodePageState: Equatable {
    enum Source { case reading, ready }
    struct Repo: Equatable, Identifiable {
        var id: String, name: String
        var wrote: LineTally
        var git: LineTally?
    }
    struct Day: Equatable, Identifiable {
        /// "2026-12-30"
        var id: String
        /// "Wed 30 Dec", and in full for VoiceOver.
        var title = "", full = ""
        var wrote = LineTally()
        /// Nil when git was not read or has nothing of that day.
        var git: LineTally?
        /// 0 to 1, as `CodeCount.level`.
        var level = 0.0
    }
    /// The weeks of a month stand together. A week belongs to the month most of its days are in.
    struct Month: Equatable, Identifiable {
        var id: Int
        var name: String
        /// Its first week and how many there are.
        var from: Int, weeks: Int
        var added: Int
    }

    var source = Source.reading
    var query = ""
    /// 26 weeks from a Monday, and today last.
    var days: [Day] = []
    var months: [Month] = []
    var month = LineTally(), ever = LineTally()
    /// The 30 days' lines in files that are in no repository, or in a temporary folder: in no other number here, but Usage
    /// counts them.
    var outside = LineTally()
    var gitMonth: LineTally?
    /// "8 Sep": the first day on record.
    var since: String?
    var repos: [Repo] = []
    /// The repositories of each day it wrote on.
    var byDay: [String: [Repo]] = [:]

    var today: Day? { days.last }
    /// The last day before today with edits.
    var lastDay: Day? { days.dropLast().last { !$0.wrote.isEmpty } }
    var isEmpty: Bool { ever.isEmpty }

    struct Input {
        var lines: [String: [String: LineTally]] = [:]
        var git: [String: [String: LineTally]] = [:]
        var isScanning = false
        var now = 0.0
        var query = ""
    }

    /// "shop-app", from its main folder.
    static func name(_ root: String) -> String { RepoName.shown(ActingRepo.name(of: root)) }

    /// A temporary folder is no repository of yours, even with git in it: its lines are outside any, and its commits are left
    /// out. Most worktrees kept in one are already counted under the repository they belong to (`RepoHome`); one whose repository
    /// can no longer be told counts as outside too.
    private static func homed(_ i: Input) -> Input {
        let temporary = Set(i.lines.values.flatMap(\.keys)).union(i.git.keys).filter { !$0.isEmpty && ActingRepo.isNoise($0) }
        guard !temporary.isEmpty else { return i }
        var out = i
        out.lines = RepoHome.fold(i.lines, Dictionary(uniqueKeysWithValues: temporary.map { ($0, "") })) { $0.add($1) }
        out.git = i.git.filter { !temporary.contains($0.key) }
        return out
    }

    static func make(_ input: Input) -> CodePageState {
        let i = homed(input)
        var out = CodePageState()
        let words = RepoName.words(i.query)
        out.query = words.isEmpty ? "" : i.query.trimmingCharacters(in: .whitespaces)
        // Looked for: the whole page counts only the repositories that match.
        var names: [String: String] = [:]
        for root in Set(i.lines.values.flatMap(\.keys)).union(i.git.keys) where !root.isEmpty { names[root] = name(root) }
        func isIn(_ root: String) -> Bool { words.isEmpty || words.allSatisfy { w in names[root]?.lowercased().contains(w) == true || (root as NSString).lastPathComponent.lowercased().contains(w) } }
        let lines = words.isEmpty ? i.lines : i.lines.mapValues { $0.filter { !$0.key.isEmpty && isIn($0.key) } }, git = words.isEmpty ? i.git : i.git.filter { isIn($0.key) }
        let count = CodeCount(lines: lines, git: git, now: i.now)
        out.source = i.isScanning && i.lines.isEmpty ? .reading : .ready
        out.month = count.wrote(since: count.monthStart); out.ever = count.wrote(since: nil)
        out.outside = count.outside(since: count.monthStart)
        out.gitMonth = git.isEmpty ? nil : count.committed(since: count.monthStart)
        func repo(_ r: CodeCount.Repo) -> Repo { Repo(id: r.root, name: names[r.root] ?? name(r.root), wrote: r.wrote, git: r.git) }
        out.repos = count.repos(since: count.monthStart).filter { !$0.wrote.isEmpty }.map(repo)
        let wrote = count.days.map { ($0, count.wrote(on: $0)) }, most = wrote.map(\.1.added).max() ?? 0
        let short = Self.format("EEE d MMM"), full = Self.format("EEEE d MMMM yyyy")
        out.days = wrote.map { day, tally in
            let date = UsageScanner.date(of: day), committed = count.committed(on: day)
            return Day(id: day, title: date.map(short.string) ?? day, full: date.map(full.string) ?? day, wrote: tally, git: committed.isEmpty ? nil : committed, level: CodeCount.level(tally.added, most: most))
        }
        for day in out.days where !day.wrote.isEmpty { out.byDay[day.id] = count.repos(on: day.id).filter { !$0.wrote.isEmpty }.map(repo) }
        if let first = count.firstDay, let date = UsageScanner.date(of: first) {
            let isThisYear = Calendar.current.isDate(date, equalTo: Date(timeIntervalSince1970: i.now), toGranularity: .year)
            out.since = Self.format(isThisYear ? "d MMM" : "d MMM yyyy").string(from: date)
        }
        out.months = Self.months(out.days)
        return out
    }

    /// The months the weeks stand in: of each week its Thursday says which.
    private static func months(_ days: [Day]) -> [Month] {
        var out: [Month] = []
        let name = format("MMM")
        for week in 0..<((days.count + 6) / 7) {
            guard let monday = UsageScanner.date(of: days[week * 7].id), let thursday = Calendar.current.date(byAdding: .day, value: 3, to: monday) else { continue }
            let c = Calendar.current.dateComponents([.year, .month], from: thursday), id = (c.year ?? 0) * 12 + (c.month ?? 0)
            let added = days[(week * 7)..<min(week * 7 + 7, days.count)].reduce(0) { $0 + $1.wrote.added }
            if out.last?.id == id { out[out.count - 1].weeks += 1; out[out.count - 1].added += added } else { out.append(Month(id: id, name: name.string(from: thursday), from: week, weeks: 1, added: added)) }
        }
        return out
    }
    private static func format(_ text: String) -> DateFormatter { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = text; return f }
}

/// The page's sentences.
struct CodeWords {
    let state: CodePageState

    /// "48.2K" in lists, where the tag and VoiceOver have the whole number.
    static func short(_ n: Int) -> String { n < 10_000 ? n.formatted() : compactTokens(n) }
    /// "+1,204 −220": the minus is as wide as the plus.
    static func sum(_ t: LineTally, isShort: Bool = false) -> String { isShort ? "+\(short(t.added)) \u{2212}\(short(t.removed))" : "+\(t.added.formatted()) \u{2212}\(t.removed.formatted())" }
    static func count(_ n: Int, _ one: String) -> String { "\(n.formatted()) \(n == 1 ? one : one + "s")" }

    var headline: String {
        if state.source == .reading { return "Reading your chats" }
        if state.isEmpty { return state.query.isEmpty ? "No code written yet" : "Nothing here matches \u{201C}\(state.query)\u{201D}" }
        return Self.count(state.month.added, "line") + " in 30 days"
    }
    var line: String {
        if state.source == .reading { return "This takes a moment the first time." }
        if state.isEmpty { return state.query.isEmpty ? "When Claude Code changes a file in a git repository, that day\u{2019}s window lights up." : "The search looks at the names of your repositories." }
        if state.month.isEmpty { return "Claude Code changed nothing\(place) in that time." }
        let wrote = "Written by Claude Code\(place), with \(Self.count(state.month.removed, "line")) taken out."
        guard let git = state.gitMonth, !git.isEmpty else { return wrote }
        return wrote + " Git has \(git.added.formatted()) new lines \(place.isEmpty ? "in the same repositories" : "there")."
    }
    /// While something is looked for, what the count is of.
    private var place: String { state.query.isEmpty ? "" : state.repos.count == 1 ? " in \(state.repos[0].name)" : " in \(state.repos.count) repositories" }
    /// Over the repositories, where no list is too long for it; nil when there is nothing to say.
    var outside: String? {
        let n = state.outside.added
        return n == 0 ? nil : (state.repos.isEmpty ? Self.count(n, "line") : "\(n.formatted()) more") + " outside any repository"
    }
    var outsideHelp: String { "Files in no git repository, such as drafts and notes, and work in temporary folders. Usage counts them too: \(Self.count(state.month.added + state.outside.added, "line")) in 30 days." }
    /// Which tools are in the count.
    static let covers = "Only Claude Code is counted, not Cursor, Codex or other tools."
    static let about = CodeCount.about + " " + UsageLines.left

    static func day(_ d: CodePageState.Day) -> String {
        let git = d.git.map { "git \(sum($0))" }
        guard !d.wrote.isEmpty else { return ["No edits", git].compactMap { $0 }.joined(separator: " \u{00B7} ") }
        return [sum(d.wrote), count(d.wrote.files, "edit"), git].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }
    /// The same for VoiceOver.
    static func spoken(_ t: LineTally, git: LineTally?) -> String {
        let wrote = t.isEmpty ? "No edits" : "\(count(t.added, "line")) written, \(t.removed.formatted()) taken out, \(count(t.files, "edit"))"
        return wrote + (git.map { ". Git: \($0.added.formatted()) in, \($0.removed.formatted()) out" } ?? "")
    }
}
