import BoardCore
import Foundation

// The two things the Pull requests page needs that the app did not read before: what changed in a pull request, and
// what was merged today. Both are reads only, and both are kept small:
// - Changes: two requests for a pull request's commit, once. Only for the cards in sight, one after the other.
// - Merged today: the list of my merged pull requests, at most every ten minutes while the page is open, then the merge
//   commit's date for those touched today, once per commit.
// Nothing is asked when the lane is near its hourly budget: the lists and the tests go first.

/// What a card says about the change itself.
struct PullRequestChange: Equatable, Sendable {
    var files: Int
    /// More files than were read: "300+ files".
    var more = false
    var added: Int
    var removed: Int
    /// "CameraScreen.tsx, +182 lines", and the whole path.
    var biggest: String?
    var biggestPath: String?
    /// The first sentence of its description.
    var summary: String?

    var filesText: String { more ? "\(files)+ files" : PageAge.count(files, "file") }
    var linesText: String { "+\(added) \u{2212}\(removed)" }
}

@MainActor
final class PullRequestsReader: ObservableObject {
    static let shared = PullRequestsReader()

    enum Change: Equatable { case ready(PullRequestChange), failed(at: Double, why: String) }

    /// By `key(pr)`. Missing: not read yet.
    @Published private(set) var changes: [String: Change] = [:]
    /// Mine, merged today, newest first.
    @Published private(set) var merged: [PullRequestMerge] = []
    @Published private(set) var mergedSource = DKSource.reading

    typealias Get = @Sendable (_ url: URL, _ kind: String) async -> BitbucketAnswer
    private let get: Get
    private let room: @Sendable () async -> Bool
    private let clock: () -> Double

    static let retryAfter: Double = 600
    static let mergedEvery: Double = 600
    static let maxPages = 4

    init(get: @escaping Get = { url, kind in await BitbucketClient.shared.get(url, lane: .pullRequests, kind: kind) },
         room: @escaping @Sendable () async -> Bool = { await PullRequestsReader.hasRoom() }, clock: @escaping () -> Double = { Date().timeIntervalSince1970 }) {
        self.get = get; self.room = room; self.clock = clock
    }

    /// The lane's hourly budget has room left for reads nobody waits for.
    nonisolated static func hasRoom() async -> Bool {
        let lane = BitbucketLane.pullRequests, client = BitbucketClient.shared
        let used = await client.count(lane), paused = await client.pauseUntil(lane)
        return Double(used) < lane.hourlyTarget * 0.9 && paused <= Date().timeIntervalSince1970
    }

    /// A push makes a new commit, so what was read for the old one is never shown for the new one.
    nonisolated static func key(_ pr: PullRequest) -> String { "\(pr.ref.key)@\(pr.head ?? pr.updatedOn)" }

    // MARK: Changes

    private var wanted: [PullRequest] = []
    private var worker: Task<Void, Never>?

    /// A card came into sight, or left it.
    func want(_ pr: PullRequest, _ inSight: Bool) {
        let key = Self.key(pr)
        wanted.removeAll { Self.key($0) == key }
        if inSight { wanted.append(pr); run() }
    }

    /// Once a minute while the page is open: what failed or had no room is tried again when it is time.
    func retry() { run() }

    /// "Try again" on a card: read now, not in ten minutes.
    func again(_ pr: PullRequest) {
        changes[Self.key(pr)] = nil
        want(pr, true)
    }

    private func isDue(_ pr: PullRequest) -> Bool {
        switch changes[Self.key(pr)] {
        case nil: true
        case .ready: false
        case .failed(let at, _): clock() - at >= Self.retryAfter
        }
    }

    /// One pull request at a time, so a screen of cards is a trickle and not a burst.
    private func run() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, let next = self.wanted.first(where: self.isDue), await self.room() {
                let answer = await self.read(next)
                if self.changes.count > 300 { self.changes = self.changes.filter { entry in self.wanted.contains { Self.key($0) == entry.key } } }
                self.changes[Self.key(next)] = answer
            }
            self?.worker = nil
        }
    }

    private static let statQuery = [("pagelen", "100"), ("fields", "next,values.status,values.lines_added,values.lines_removed,values.new.path,values.old.path")]

    private func read(_ pr: PullRequest) async -> Change {
        let base = "\(BitbucketConfig.apiBase)/repositories/\(pr.ref.workspace)/\(pr.ref.repo)/pullrequests/\(pr.ref.id)"
        var files: [(path: String, added: Int, removed: Int)] = []
        var url = BuildHTTP.url(base + "/diffstat", Self.statQuery), pages = 0
        while let current = url, pages < 3 {
            pages += 1
            let page: [String: Any]
            switch await object(current, "diffstat") {
            case .ok(let o): page = o
            case .no(let why): return .failed(at: clock(), why: why)
            }
            // An answer without a list is not "no files".
            guard let values = page["values"] as? [[String: Any]] else { return .failed(at: clock(), why: "Bitbucket answered in a way this version does not know") }
            for value in values {
                guard let path = (value["new"] as? [String: Any])?["path"] as? String ?? (value["old"] as? [String: Any])?["path"] as? String else { continue }
                files.append((path, value["lines_added"] as? Int ?? 0, value["lines_removed"] as? Int ?? 0))
            }
            url = (page["next"] as? String).flatMap { BuildHTTP.next($0, keeping: Self.statQuery) }
        }
        var change = Self.change(files, more: url != nil)
        // Its description is a bonus: without it the card says who wrote it and where it goes.
        if let about = BuildHTTP.url(base, [("fields", "description,summary.raw")]), case .ok(let o) = await object(about, "description") {
            change.summary = Self.firstSentence((o["summary"] as? [String: Any])?["raw"] as? String ?? o["description"] as? String)
        }
        return .ready(change)
    }

    nonisolated static func change(_ files: [(path: String, added: Int, removed: Int)], more: Bool = false) -> PullRequestChange {
        var out = PullRequestChange(files: files.count, more: more, added: files.reduce(0) { $0 + $1.added }, removed: files.reduce(0) { $0 + $1.removed })
        // A lock or a generated file is the largest one in half of all changes and says nothing.
        let own = files.filter { !isMade($0.path) }
        if let big = (own.isEmpty ? files : own).max(by: { ($0.added + $0.removed, $1.path) < ($1.added + $1.removed, $0.path) }), big.added + big.removed > 0 {
            let lines = big.added >= big.removed ? "+\(big.added)" : "\u{2212}\(big.removed)"
            out.biggest = "\((big.path as NSString).lastPathComponent), \(lines) \(max(big.added, big.removed) == 1 ? "line" : "lines")"
            out.biggestPath = big.path
        }
        return out
    }

    private nonisolated static func isMade(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        return name.hasSuffix(".lock") || name.contains("-lock.") || name == "podfile.lock" || name.contains(".generated.") || name.hasSuffix(".g.dart") || name.hasSuffix(".freezed.dart") || name.hasSuffix(".snap") || name.hasSuffix(".min.js")
    }

    /// The first sentence of prose in a description: headings, pictures, checklists' boxes and code are passed over.
    nonisolated static func firstSentence(_ text: String?) -> String? {
        guard let text else { return nil }
        var inCode = false
        for raw in text.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression).split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inCode.toggle(); continue }
            if inCode || line.hasPrefix("#") || line.hasPrefix("|") || line.hasPrefix("![") || line.hasPrefix("---") || line.hasPrefix("http") { continue }
            line = line.replacingOccurrences(of: "^([*+>-]|\\d+[.)])\\s+(\\[[ xX]\\]\\s*)?", with: "", options: .regularExpression)
                .replacingOccurrences(of: "!?\\[([^\\]]*)\\]\\([^)]*\\)(\\{[^}]*\\})?", with: "$1", options: .regularExpression)
                .replacingOccurrences(of: "[*_`]{1,3}([^*_`]+)[*_`]{1,3}", with: "$1", options: .regularExpression)
                .replacingOccurrences(of: "\\\\([^A-Za-z0-9\\s])", with: "$1", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            // A label ("Summary:") or two words are not a sentence.
            guard line.split(separator: " ").count >= 3, !line.hasSuffix(":") else { continue }
            if let end = line.range(of: "[.!?](?=\\s)", options: .regularExpression) { line = String(line[..<end.upperBound]) }
            return line
        }
        return nil
    }

    // MARK: Merged today

    private var mergedAt = -Double.infinity
    private var readingMerged = false
    private var lastGood: Double?
    /// A commit's date never changes.
    private var dates: [String: Double] = [:]

    /// Reads my merged pull requests when the last read is old enough. `again`: the user asked.
    func readMerged(workspaces: [String], me: String?, again: Bool = false) async {
        guard !readingMerged, clock() - mergedAt >= (again ? 30 : Self.mergedEvery) else { return }
        guard let me, !workspaces.isEmpty else { return }      // who I am is not known yet: still "reading"
        guard await room() else { return }
        readingMerged = true
        defer { readingMerged = false }
        mergedAt = clock()
        let start = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: clock())).timeIntervalSince1970
        var found: [PullRequestMerge] = []
        for workspace in workspaces {
            switch await mergedToday(workspace, me: me, since: start) {
            case .ok(let list): found += list
            // One list that did not come makes the count wrong, so there is none; the last good one stays.
            case .no(let why): mergedSource = .failed(reason: why, lastGood: lastGood); return
            }
        }
        merged = found.sorted { ($0.at, $0.id) > ($1.at, $1.id) }
        lastGood = clock()
        mergedSource = .fresh
    }

    /// How the merged list stands now: a good read that has grown old says so.
    func mergedState(now: Double) -> DKSource {
        if mergedSource == .fresh, let lastGood, now - lastGood > Self.mergedEvery * 3 { return .old(at: lastGood) }
        return mergedSource
    }

    private enum Answer<T> { case ok(T), no(String) }

    private func mergedToday(_ workspace: String, me: String, since start: Double) async -> Answer<[PullRequestMerge]> {
        guard let user = me.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-"))) else { return .no("Your Bitbucket user is not known") }
        let query = [("state", "MERGED"), ("sort", "-updated_on"), ("pagelen", "50"),
                     ("fields", "next,values.id,values.state,values.title,values.updated_on,values.links.html.href,values.merge_commit.hash,values.merge_commit.date,values.destination.repository.full_name")]
        var url = BuildHTTP.url("\(BitbucketConfig.apiBase)/workspaces/\(workspace)/pullrequests/\(user)", query)
        var touched: [(ref: PullRequestRef, title: String, url: URL?, hash: String?, date: Double?)] = [], pages = 0
        while let current = url {
            guard pages < Self.maxPages else { return .no("Bitbucket sent too many merged pull requests to read") }
            pages += 1
            let page: [String: Any]
            switch await object(current, "merged") {
            case .ok(let o): page = o
            case .no(let why): return .no(why)
            }
            var times: [Double] = []
            for value in page["values"] as? [[String: Any]] ?? [] {
                guard let id = value["id"] as? Int, let name = ((value["destination"] as? [String: Any])?["repository"] as? [String: Any])?["full_name"] as? String, let ref = PullRequestRef(fullName: name, id: id),
                      let updated = buildTime(value["updated_on"]) else { return .no("Bitbucket answered in a way this version does not know") }
                times.append(updated)
                guard (value["state"] as? String ?? "MERGED") == "MERGED" else { continue }
                guard updated >= start else { continue }     // merged before today, or it would have changed today
                let commit = value["merge_commit"] as? [String: Any]
                touched.append((ref, value["title"] as? String ?? "", (((value["links"] as? [String: Any])?["html"] as? [String: Any])?["href"] as? String).flatMap(URL.init(string:)), commit?["hash"] as? String, buildTime(commit?["date"])))
            }
            // Newest change first, as asked: the rest of the list is older than today. If the order was not kept, read on.
            let ordered = zip(times, times.dropFirst()).allSatisfy { $0 >= $1 }
            if ordered, let last = times.last, last < start { break }
            url = (page["next"] as? String).flatMap { BuildHTTP.next($0, keeping: query) }
        }
        var out: [PullRequestMerge] = []
        for t in touched {
            var at = t.date ?? t.hash.flatMap { dates["\(t.ref.repoKey)@\($0)"] }
            if at == nil, let hash = t.hash {
                guard dates.count < 2000, let url = BuildHTTP.url("\(BitbucketConfig.apiBase)/repositories/\(t.ref.workspace)/\(t.ref.repo)/commit/\(hash)", [("fields", "date")]) else { return .no("Too many merges to read") }
                switch await object(url, "merge date") {
                case .ok(let o): at = buildTime(o["date"])
                case .no(let why): return .no(why)
                }
                if let at { dates["\(t.ref.repoKey)@\(hash)"] = at }
            }
            guard let at else { return .no("Bitbucket did not say when a pull request was merged") }
            // A comment on last week's merge also moves it to today's list.
            if at >= start { out.append(PullRequestMerge(id: t.ref.key, title: t.title, repo: t.ref.repo, at: at, url: t.url)) }
        }
        return .ok(out)
    }

    private func object(_ url: URL, _ kind: String) async -> Answer<[String: Any]> {
        switch await get(url, kind) {
        case .response(let data, let response):
            guard response.statusCode == 200 else { return .no("Bitbucket answered \(response.statusCode)") }
            guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .no("Bitbucket answered in a way this version does not know") }
            return .ok(o)
        case .noToken: return .no("No Bitbucket token")
        case .offline: return .no("No connection")
        case .unauthorized: return .no("Bitbucket did not accept the token")
        case .rateLimited: return .no("Bitbucket asked to slow down")
        }
    }

    /// For a preview: made-up answers, no request.
    func take(changes: [String: Change] = [:], merged: [PullRequestMerge] = [], source: DKSource = .fresh) {
        self.changes = changes; self.merged = merged; mergedSource = source
    }
}
