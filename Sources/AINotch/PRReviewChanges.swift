import Foundation
import ReviewCore
import SwiftUI

// What a pull request changes, read from Bitbucket with the read token (never the write one):
// the changed files and the commits, shown while there is no review to read.

struct PRChangedFile: Identifiable, Equatable, Sendable {
    var path: String
    var change: String
    var added: Int
    var removed: Int
    var id: String { path }
    var lines: String { "+\(added) \u{2212}\(removed)" }
}

struct PRCommitLine: Identifiable, Equatable, Sendable {
    var hash: String
    var title: String
    var when: String
    var id: String { hash }
}

struct PRChanges: Equatable, Sendable {
    var files: [PRChangedFile]
    var commits: [PRCommitLine]
    /// False: Bitbucket did not give them, so the list says nothing (never "0 files").
    var filesRead = true
    var commitsRead = true
    /// More files than were read (300).
    var moreFiles = false
    var moreCommits = false
    var added: Int { files.reduce(0) { $0 + $1.added } }
    var removed: Int { files.reduce(0) { $0 + $1.removed } }
}

extension PRReviewAPI {
    /// A preview answers with this instead of reading Bitbucket.
    nonisolated(unsafe) static var fixtureChanges: PRChanges?

    /// At most 3 pages of 100 files and one page of 30 commits; nil when neither can be read.
    static func changes(_ ref: PullRequestRef) async -> PRChanges? {
        if let fixtureChanges { return fixtureChanges }
        guard let read = KeychainItem.read(service: BitbucketConfig.tokenService)?.secret else { return nil }
        return await changes(base: "\(BitbucketConfig.apiBase)/repositories/\(ref.workspace)/\(ref.repo)/pullrequests/\(ref.id)") { url in
            var request = URLRequest(url: url, timeoutInterval: 30)
            request.setValue("Bearer \(read)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await BuildHTTP.session.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        }
    }

    /// The same read with its requests handed in, so a check needs no network. A page that fails, or answers without a
    /// list, makes the files "not read": part of a list would look like all of it.
    static func changes(base: String, get: (URL) async -> Data?) async -> PRChanges? {
        func values(_ url: URL) async -> (values: [[String: Any]], next: String?)? {
            guard let data = await get(url), let page = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let values = page["values"] as? [[String: Any]] else { return nil }
            return (values, page["next"] as? String)
        }
        let query = [("pagelen", "100"), ("fields", "next,values.status,values.lines_added,values.lines_removed,values.new.path,values.old.path")]
        var out = PRChanges(files: [], commits: [])
        var url = BuildHTTP.url(base + "/diffstat", query)
        for _ in 0..<3 {
            guard let current = url else { break }
            guard let page = await values(current) else { out.filesRead = false; out.files = []; break }
            for value in page.values {
                let path = ((value["new"] as? [String: Any])?["path"] as? String) ?? ((value["old"] as? [String: Any])?["path"] as? String) ?? ""
                guard !path.isEmpty else { continue }
                out.files.append(PRChangedFile(path: path, change: (value["status"] as? String) ?? "modified",
                                               added: value["lines_added"] as? Int ?? 0, removed: value["lines_removed"] as? Int ?? 0))
            }
            url = page.next.flatMap { BuildHTTP.next($0, keeping: query) }
        }
        out.moreFiles = out.filesRead && url != nil
        if let commitsURL = BuildHTTP.url(base + "/commits", [("pagelen", "30"), ("fields", "next,values.hash,values.message,values.date")]),
           let page = await values(commitsURL) {
            for value in page.values {
                guard let hash = value["hash"] as? String else { continue }
                let title = ((value["message"] as? String) ?? "").split(separator: "\n").first.map(String.init) ?? ""
                out.commits.append(PRCommitLine(hash: hash, title: title, when: Self.ago(value["date"] as? String)))
            }
            out.moreCommits = page.next != nil
        } else { out.commitsRead = false }
        return out.filesRead || out.commitsRead ? out : nil
    }

    private static func ago(_ iso: String?) -> String {
        guard let iso, let date = ISO8601DateFormatter().date(from: iso) else { return "" }
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 3600 { return "\(max(1, seconds / 60)) min ago" }
        if seconds < 86_400 { return "\(seconds / 3600) h ago" }
        return "\(seconds / 86_400) d ago"
    }
}

/// The Changed files table and the Commits list under the empty page.
struct PRChangesView: View {
    var changes: PRChanges?
    var source = "Bitbucket"
    /// Reads them again; nil where there is nothing to press (a branch is read from the clone on every open).
    var again: (() -> Void)?

    var body: some View {
        if let changes, !changes.filesRead {
            HStack(spacing: 10) {
                Label("Couldn\u{2019}t read the changed files", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.secondary)
                if let again { Button("Try again", action: again) }
            }
        } else if let changes {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Changed files").font(.headline)
                        Text("\(changes.files.count) files \u{00B7} +\(changes.added) \u{2212}\(changes.removed) \u{00B7} from \(source)").foregroundStyle(.secondary).font(.callout)
                    }
                    Table(changes.files) {
                        TableColumn("File") { Text($0.path).font(.body.monospaced()).lineLimit(1).truncationMode(.head) }.width(min: 160, ideal: 520)
                        TableColumn("Change") { Text($0.change).foregroundStyle(.secondary) }.width(min: 70, ideal: 90)
                        TableColumn("Lines") { Text($0.lines).monospacedDigit() }.width(min: 110, ideal: 120)
                    }
                    .tableStyle(.inset(alternatesRowBackgrounds: true))
                    .frame(maxWidth: .infinity).frame(height: min(CGFloat(changes.files.count) * 25 + 32, 320))
                }
                if !changes.commits.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Commits").font(.headline)
                        ForEach(changes.commits) { commit in
                            HStack {
                                Text(commit.title).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(commit.hash.prefix(7) + (commit.when.isEmpty ? "" : " \u{00B7} " + commit.when)).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Divider()
                        }
                    }
                }
            }
        }
    }
}
