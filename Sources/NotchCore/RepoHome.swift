import Foundation

/// The repository a checkout belongs to: a linked worktree's main checkout, or the folder itself. Totals kept per
/// checkout are added up under it, so one repository is one row however many worktrees it was worked in.
public enum RepoHome {
    /// Read from the checkout on disk; nil when the folder is gone.
    public static func main(of root: String) -> String? {
        guard root.hasPrefix("/"), FileManager.default.fileExists(atPath: root + "/.git"), let info = WorkTree.info(of: root) else { return nil }
        guard info.isLinked else { return info.root }
        return (info.common as NSString).lastPathComponent == ".git" ? (info.common as NSString).deletingLastPathComponent : info.common
    }

    /// The checkout a path lies in: the one `found` on disk, or a `former` one (known earlier, removed since) that
    /// is nearer to it.
    public static func checkout(of path: String, found: String?, former: Set<String>) -> String? {
        if former.isEmpty { return found }
        var dir = path
        while dir.count > max(1, found?.count ?? 0) {
            if former.contains(dir) { return dir }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return found
    }

    /// Each root's repository. `known` is what the disk says now or said before the folder went. A folder removed
    /// before it was ever noted is placed by its name beside the known checkouts ("app-login" next to "app" or
    /// "app-search"); when that fits no repository, or more than one, it keeps a row of its own.
    public static func homes(of roots: [String], known: [String: String]) -> [String: String] {
        func words(_ path: String) -> [Substring] { (path as NSString).lastPathComponent.split(separator: "-") }
        func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
        var places = known
        for home in known.values { places[home] = home }
        let checkouts = places.map { (parent: parent($0.key), words: words($0.key), home: $0.value) }
        var out: [String: String] = [:]
        for root in roots {
            if root.isEmpty { continue }
            if let home = known[root] { out[root] = home; continue }
            // A worktree kept inside its repository.
            if let range = root.range(of: "/.worktrees/") ?? root.range(of: "/.claude/worktrees/") {
                let outer = String(root[..<range.lowerBound])
                out[root] = places[outer] ?? outer
                continue
            }
            // The app's own review worktrees: "reviews/<repository>-<number>-<commit>/wt", wherever the repository is.
            let isReview = (root as NSString).lastPathComponent == "wt" && root.contains("/reviews/")
            let mine = words(isReview ? parent(root) : root), folder = parent(root)
            var best = 2, found: [(whole: Bool, home: String)] = []
            for c in checkouts where isReview || c.parent == folder {
                let shared = zip(mine, c.words).prefix { $0 == $1 }.count
                if shared < best { continue }
                if shared > best { best = shared; found = [] }
                found.append((shared == c.words.count, c.home))
            }
            let all = Set(found.map(\.home)), whole = Set(found.filter(\.whole).map(\.home))
            out[root] = all.count == 1 ? all.first! : whole.count == 1 ? whole.first! : root
        }
        return out
    }

    /// What a checkout is called in a list under its repository: "Main copy", or its folder without the words it
    /// shares with the repository's ("shop-app-dark-icons" under "shop-app": "Dark icons"). The app's own checkouts
    /// for reviews ("reviews/<repository>-<number>-<commit>/wt") are one name for each pull request.
    public static func copyName(of root: String, in home: String) -> String {
        if root == home { return "Main copy" }
        func words(_ name: String) -> [Substring] { name.split(separator: "-", omittingEmptySubsequences: false) }
        let path = root as NSString, isReview = path.lastPathComponent == "wt" && root.contains("/reviews/")
        var folder = isReview ? (path.deletingLastPathComponent as NSString).lastPathComponent : path.lastPathComponent
        if let inside = root.range(of: "/.worktrees/") ?? root.range(of: "/.claude/worktrees/") { folder = String(root[inside.upperBound...]) }
        let all = words(folder), shared = zip(all, words((home as NSString).lastPathComponent)).prefix { $0 == $1 }.count
        let own = all.dropFirst(shared)
        if isReview {
            // A branch's review has a negative number in place of the pull request's: "shop-app--7-<commit>".
            let number = own.first { Int($0) != nil }
            return own.first?.isEmpty == true || number == nil ? "Reviews of branches" : "Review of \(number!)"
        }
        let name = (own.isEmpty ? all[...] : own).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? folder : name.prefix(1).uppercased() + name.dropFirst()
    }

    /// `days` (day → checkout → value) with the checkouts of one repository added together.
    public static func fold<T>(_ days: [String: [String: T]], _ homes: [String: String], add: (inout T, T) -> Void) -> [String: [String: T]] {
        days.mapValues { repos in
            var out: [String: T] = [:]
            for (root, value) in repos {
                let home = homes[root] ?? root
                if var sum = out[home] { add(&sum, value); out[home] = sum } else { out[home] = value }
            }
            return out
        }
    }
}
