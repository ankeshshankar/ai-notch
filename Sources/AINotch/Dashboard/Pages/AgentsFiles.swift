import Foundation
import NotchCore

/// What was read of the chats' logs, for as long as the app runs. The page is built anew each time it is opened (a page
/// has its name as its identity); without this it would read a chat's whole logs again at every visit.
@MainActor
enum AgentsReaders {
    static let files = AgentsFiles()
    private static var runs: [(chat: String, reader: BranchReader)] = []

    /// The reader of one chat's run. The last few are kept; a view holds on to its own, however many it shows.
    static func run(of chat: String) -> BranchReader {
        let one = runs.firstIndex { $0.chat == chat }.map { runs.remove(at: $0) } ?? (chat: chat, reader: BranchReader())
        runs.append(one)
        if runs.count > 4 { runs.removeFirst() }
        return one.reader
    }
}

/// The files a Claude Code chat changed with its edit tools, its helpers' too, read from the transcript as it grows.
/// Changes a command made (a formatter, a script) are not in there, so no line counts are given for a file: they would
/// look complete and would not be. What it does have is each edit's own lines, for "See changes".
actor AgentsFiles {
    struct File: Identifiable, Equatable, Sendable {
        var path: String
        /// The chat created it.
        var isNew: Bool
        var edits: Int
        var last: Double
        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
        /// The lines those edits added and removed. Not the file's whole change: a command may have changed it too.
        var added = 0, removed = 0
    }
    enum Answer: Equatable, Sendable { case reading, known([File]), failed, unknown }
    struct Line: Equatable, Sendable { enum Kind: Sendable { case added, removed, same, gap }; var kind: Kind; var text: String }

    private struct Spot { var log: String, at: Int, length: Int }
    private final class Chat { var read: [String: Int] = [:], files: [String: File] = [:], spots: [String: [Spot]] = [:] }
    private var chats: [String: Chat] = [:]
    /// The chats kept, the one looked at last at the end.
    private var recent: [String] = []
    /// Everything read so far, for the check that only new parts are.
    private(set) var bytesRead = 0

    static let key = Data("\"structuredPatch\":".utf8)
    /// Scratch files are not the work.
    static func isScratch(_ path: String) -> Bool { ["/tmp/", "/private/tmp/", "/private/var/folders/", "/var/folders/"].contains { path.hasPrefix($0) } }

    func files(of transcript: String) -> Answer {
        guard FileManager.default.isReadableFile(atPath: transcript) else { return .failed }
        let chat = chats[transcript] ?? Chat()
        chats[transcript] = chat
        // Few chats are looked at; keep the last ones only.
        recent.removeAll { $0 == transcript }; recent.append(transcript)
        if recent.count > 6 { chats[recent.removeFirst()] = nil }
        let helpers = URL(fileURLWithPath: String(transcript.dropLast(".jsonl".count))).appendingPathComponent("subagents", isDirectory: true)
        let more = ((try? FileManager.default.contentsOfDirectory(atPath: helpers.path)) ?? []).filter { $0.hasSuffix(".jsonl") }.map { helpers.appendingPathComponent($0).path }
        for log in [transcript] + more { read(log, into: chat) }
        return .known(chat.files.values.sorted { ($0.last, $1.path) > ($1.last, $0.path) })
    }

    /// The lines of each edit of a file, in order.
    func lines(of path: String, transcript: String, most: Int = 1200) -> [Line] {
        var out: [Line] = []
        for spot in chats[transcript]?.spots[path] ?? [] {
            guard let file = FileHandle(forReadingAtPath: spot.log) else { continue }
            defer { try? file.close() }
            guard (try? file.seek(toOffset: UInt64(spot.at))) != nil, let data = try? file.read(upToCount: spot.length), let result = Self.result(data)?.result else { continue }
            if !out.isEmpty { out.append(Line(kind: .gap, text: "")) }
            let hunks = result["structuredPatch"] as? [[String: Any]] ?? []
            if hunks.isEmpty, let content = result["content"] as? String {
                out += content.split(separator: "\n", omittingEmptySubsequences: false).prefix(most).map { Line(kind: .added, text: Redact.mask(String($0.prefix(400)))) }
            }
            for (i, hunk) in hunks.enumerated() {
                if i > 0 { out.append(Line(kind: .gap, text: "")) }
                for l in hunk["lines"] as? [String] ?? [] {
                    out.append(Line(kind: l.hasPrefix("+") ? .added : l.hasPrefix("-") ? .removed : .same, text: Redact.mask(String(l.dropFirst().prefix(400)))))
                }
            }
            if out.count >= most { return Array(out.prefix(most)) }
        }
        return out
    }

    /// Only whole lines are read, and only those with an edit's result in them are parsed.
    private func read(_ log: String, into chat: Chat) {
        let size = (try? FileManager.default.attributesOfItem(atPath: log)[.size] as? Int) ?? 0
        var from = chat.read[log] ?? 0
        if size < from { from = 0 }
        guard size > from, let data = try? Data(contentsOf: URL(fileURLWithPath: log), options: .alwaysMapped) else { return }
        bytesRead += size - from
        guard let last = data[from...].lastIndex(of: 10) else { return }
        var at = from
        while at < last, let hit = data.range(of: Self.key, in: at..<last) {
            let start = data[at..<hit.lowerBound].lastIndex(of: 10).map { $0 + 1 } ?? at
            let end = data[hit.upperBound...last].firstIndex(of: 10) ?? last
            at = end + 1
            guard end - start < 12_000_000, let (result, time) = Self.result(data[start..<end]), let path = result["filePath"] as? String, !Self.isScratch(path) else { continue }
            var file = chat.files[path] ?? File(path: path, isNew: false, edits: 0, last: 0)
            if result["type"] as? String == "create" { file.isNew = true }
            file.edits += 1; file.last = max(file.last, time)
            if let (added, removed) = UsageScanner.lineCounts(result) { file.added += added; file.removed += removed }
            chat.files[path] = file
            chat.spots[path, default: []].append(Spot(log: log, at: start, length: end - start))
        }
        chat.read[log] = last + 1
    }

    private static func result(_ line: Data) -> (result: [String: Any], time: Double)? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let result = object["toolUseResult"] as? [String: Any], result["filePath"] is String else { return nil }
        let time = (object["timestamp"] as? String).flatMap { try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) }?.timeIntervalSince1970 ?? 0
        return (result, time)
    }
}
