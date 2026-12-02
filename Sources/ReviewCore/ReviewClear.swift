import Foundation

// "Hard review": everything kept locally for one pull request is cleared (its ledger records and the folder of every
// reviewed commit), then a full review starts. What is cleared is found from the ledger's own records for that exact
// pull request key, plus any folder whose repository and number match exactly: never a glob or a prefix. A folder is
// deleted only when it is a direct child of the reviews folder. Nothing here touches Bitbucket or the lessons.

public enum ReviewClear {
    /// The folder of one commit's review, as `PRReviewStore.folder` names it.
    public static func folderName(repo: String, id: Int, head: String) -> String { "\(repo)-\(id)-\(head.prefix(12))" }

    /// The repository name and number of a key ("ws/repo#214").
    public static func repoAndID(key: String) -> (repo: String, id: Int)? {
        guard let hash = key.lastIndex(of: "#"), let id = Int(key[key.index(after: hash)...]) else { return nil }
        let name = key[..<hash]
        guard let slash = name.lastIndex(of: "/") else { return nil }
        let repo = String(name[name.index(after: slash)...])
        return repo.isEmpty ? nil : (repo, id)
    }

    /// "web-app-214-a1b2c3d4e5f6" read from the end: the commit, the number (negative for a branch), the rest is the repository.
    public static func parse(folderName name: String) -> (repo: String, id: Int, head: String)? {
        let parts = name.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, let head = parts.last, !head.isEmpty else { return nil }
        var rest = Array(parts.dropLast())
        guard let digits = rest.popLast(), !digits.isEmpty, digits.allSatisfy(\.isNumber), let magnitude = Int(digits) else { return nil }
        var negative = false
        if rest.last == "" { negative = true; rest.removeLast() }   // "repo--7-head": a branch's negative number
        let repo = rest.joined(separator: "-")
        guard !repo.isEmpty else { return nil }
        return (repo, negative ? -magnitude : magnitude, head)
    }

    public struct Plan: Equatable, Sendable {
        public var key: String
        /// The ledger's record ids (`key@head12`) of this pull request.
        public var recordIDs: [String]
        /// Folder names, direct children of the reviews folder.
        public var folders: [String]
    }

    /// What clearing `key` removes. `existingFolders` are the names found in the reviews folder (an old folder the ledger
    /// no longer lists is found by its exact repository and number). A folder another pull request's record also names
    /// (the same repository name under another workspace) is never taken.
    public static func plan(key: String, ledger: ReviewLedger, existingFolders: [String]) -> Plan {
        var names = Set<String>()
        var ids: [String] = []
        var others = Set<String>()
        for (id, record) in ledger.records {
            guard let r = repoAndID(key: record.key) else { continue }
            let name = folderName(repo: r.repo, id: r.id, head: record.head)
            if record.key == key { ids.append(id); names.insert(name) } else { others.insert(name) }
        }
        if let want = repoAndID(key: key) {
            for name in existingFolders {
                guard let p = parse(folderName: name), p.repo == want.repo, p.id == want.id else { continue }
                names.insert(name)
            }
        }
        return Plan(key: key, recordIDs: ids.sorted(), folders: names.subtracting(others).sorted())
    }

    /// The ledger without this pull request: its records, and the finished-result copies kept for them.
    public static func apply(_ plan: Plan, to ledger: inout ReviewLedger) {
        for id in plan.recordIDs { ledger.records[id] = nil }
        ledger.records = ledger.records.filter { $0.value.key != plan.key }
        ledger.lastDone = ledger.lastDone?.filter { $0.value.key != plan.key }
        if ledger.lastDone?.isEmpty == true { ledger.lastDone = nil }
    }

    /// Deletes the planned folders that are direct children of `base` (a symbolic link, a name with a separator and
    /// anything that resolves elsewhere is refused). Returns what went and what was refused.
    @discardableResult
    public static func delete(_ names: [String], in base: URL, fileManager fm: FileManager = .default) -> (removed: [String], refused: [String]) {
        let root = base.standardizedFileURL.resolvingSymlinksInPath()
        var removed: [String] = [], refused: [String] = []
        for name in names {
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { refused.append(name); continue }
            let url = base.appendingPathComponent(name, isDirectory: true)
            guard let type = (try? fm.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType else { continue }   // already gone
            guard type == .typeDirectory, url.resolvingSymlinksInPath().deletingLastPathComponent().path == root.path else { refused.append(name); continue }
            do { try fm.removeItem(at: url); removed.append(name) } catch { refused.append(name) }
        }
        return (removed, refused)
    }
}
