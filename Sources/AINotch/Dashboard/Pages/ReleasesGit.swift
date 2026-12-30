import BoardCore
import Foundation

/// Reads what is on a repository's main branch and not yet out, from the copy of the code on this Mac. It only ever
/// reads: no fetch, no checkout, no lock. An answer is kept until one of its two ends moves.
actor ReleasesGit {
    struct Commit: Equatable, Sendable {
        var sha: String
        /// The pull request's title for a merge, else the commit's own.
        var title: String
        /// A merge without a title: its branch.
        var branch: String?
        var at: Double
        var isMerge: Bool
    }
    enum Answer: Equatable, Sendable {
        case known([Commit])
        case unread(String)
    }
    /// More than this between two releases is no list to read; the newest ones show.
    static let most = 300
    private var kept: [String: (key: String, answer: Answer)] = [:]

    func read(_ ranges: [ReleasesRange]) -> [String: Answer] {
        var out: [String: Answer] = [:]
        for r in ranges { out[r.repo.name] = one(r) }
        return out
    }

    private func one(_ r: ReleasesRange) -> Answer {
        guard let path = r.repo.path, FileManager.default.fileExists(atPath: path) else { return .unread("its code is not on this Mac") }
        let env = ["HOME": FileManager.default.homeDirectoryForCurrentUser.path, "PATH": "/usr/bin:/bin", "GIT_OPTIONAL_LOCKS": "0"]
        func git(_ args: [String]) -> String? {
            guard let p = runProcess("/usr/bin/git", ["-C", path] + args, environment: env, timeout: 15), p.status == 0 else { return nil }
            return String(decoding: p.output, as: UTF8.self)
        }
        func sha(_ ref: String) -> String? {
            // A ref from a service is a name to look up, never an option.
            guard !ref.isEmpty, !ref.hasPrefix("-") else { return nil }
            return git(["rev-parse", "--verify", "--quiet", ref + "^{commit}"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let from = sha(r.from) else { return .unread("the released commit is not on this Mac yet") }
        let to: String
        if let wanted = r.to { guard let s = sha(wanted) else { return .unread("the new build's commit is not on this Mac yet") }; to = s }
        else {
            guard let s = [r.repo.main, "origin/HEAD", "origin/main", "origin/master"].compactMap({ $0 }).lazy.compactMap(sha).first else { return .unread("its main branch was not found") }
            to = s
        }
        let key = "\(path)|\(from)|\(to)"
        if let last = kept[r.repo.name], last.key == key { return last.answer }
        guard let log = git(["log", "--first-parent", "-n", "\(Self.most)", "--format=%x01%H%x02%ct%x02%P%x02%s%x02%b", "\(from)..\(to)"]) else { return .unread("its history could not be read") }
        let answer = Answer.known(Self.parse(log))
        kept[r.repo.name] = (key, answer)
        return answer
    }

    /// The log's own format above: records after \u{01}, fields between \u{02}.
    static func parse(_ log: String) -> [Commit] {
        log.split(separator: "\u{01}").compactMap { record in
            let f = record.split(separator: "\u{02}", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
            guard f.count == 5, let at = Double(f[1]) else { return nil }
            let isMerge = f[2].contains(" "), subject = f[3]
            var branch = subject.range(of: #"^Merged in \S+"#, options: .regularExpression).map { String(subject[$0].dropFirst(10)) }
            if branch == nil, let r = subject.range(of: #"^Merge pull request #\d+ from \S+"#, options: .regularExpression) { branch = subject[r].split(separator: " ").last.map { $0.split(separator: "/").dropFirst().joined(separator: "/") } }
            guard isMerge || branch != nil else { return Commit(sha: f[0], title: subject, at: at, isMerge: false) }
            // Bitbucket and GitHub put the pull request's title on the first line under the merge.
            let title = f[4].split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            if let title, title.range(of: #"^(Approved-by|Co-authored-by|Signed-off-by|\*)"#, options: .regularExpression) == nil { return Commit(sha: f[0], title: title, at: at, isMerge: true) }
            return Commit(sha: f[0], title: subject, branch: branch, at: at, isMerge: true)
        }
    }
}
