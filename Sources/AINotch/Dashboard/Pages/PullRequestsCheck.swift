import AppKit
import DashCore
import ReviewCore
import SwiftUI

// `AINotch --pull-requests-check`: the Pull requests page's groups, words and reads on made-up data. No network (the
// reader is given canned answers) and nothing on the screen.
@MainActor
enum PullRequestsCheck {
    static func run() -> Int32 {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
        let now = 1_797_000_000.0
        groups(expect, now)
        words(expect, now)
        sources(expect, now)
        changes(expect)
        merged(expect)
        street(expect, now)
        sight(expect)
        opens(expect)
        looked(expect, now)
        print("pull requests page: \(checks - failures)/\(checks) passed")
        return failures == 0 ? 0 : 1
    }

    /// The ids of every group of the page, one entry for each time a pull request shows.
    private static func shown(_ d: PullRequestsData) -> [String] {
        d.failed.map(\.id) + d.review.map(\.id) + d.inReview.map(\.id) + d.fixing.map(\.id) + (d.requests?.rows.map(\.id) ?? []) + (d.rest?.rows.map(\.id) ?? [])
    }

    private static func groups(_ expect: (Bool, String) -> Void, _ now: Double) {
        let d = PullRequestsFixture.state("normal", now: now).data
        expect(d.failed.map(\.title) == ["Parcel reminders"] && d.failed[0].line == "The \u{201C}Unit tests\u{201D} step failed, 12 min ago.", "failed: the step and its time")
        expect(d.review.map(\.pr.title) == ["Visitor photo upload", "Retry failed payments"], "to review: the longest waiting first")
        expect(d.inReview.count == 4 && d.fixing.count == 1 && d.waiting == 5, "waiting on others is yours in review and the ones the author fixes")
        expect(d.requests?.title == "6 old review requests" && d.requests?.detail == "Over 30 days old or tests fail. Not counted." && d.requests?.rows.count == 6, "old requests: kept, with why, not counted")
        expect(d.coming.count == 3 && d.coming[0].progress == "5 files so far", "coming next")
        expect(d.rest == nil, "no box for nothing")

        // Every mix of facts: each pull request is in exactly one group, and the counts are the shared ones.
        var prs: [PullRequest] = [], id = 0
        for mine in [true, false] { for build in [BuildState.succeeded, .failed, .running, .paused, .canceled, nil] { for answer in [PRReview.none, .approved, .changesRequested] { for draft in [false, true] { for hours in [2.0, 900] { for approved in [0, 2] {
            id += 1
            prs.append(PullRequestsFixture.pr(id, "Mix \(id)", id % 2 == 0 ? "backend" : "mobile-app", mine: mine, openedHours: hours, approved: approved, build: build, answer: mine ? .none : answer, changes: mine && answer == .changesRequested && approved == 0, draft: draft, now: now))
        } } } } } }
        let counts = WorkCounts.make(sessions: [], pullRequests: prs.map(WorkPullRequest.init), runs: [], issues: [], now: now)
        let mix = PullRequestsData.make(.init(prs: prs, counts: counts, now: now)), all = shown(mix)
        expect(all.count == prs.count && Set(all) == Set(prs.map(\.id)), "\(prs.count) mixes: each in exactly one group (\(all.count) shown)")
        expect(mix.review.count == counts.toReviewCount && mix.waiting == counts.waitingOnOthers, "the page's numbers are the shared ones")
        expect(mix.failed.count + mix.review.count == counts.pullRequestsNeedingYou.count, "needs you: the failed ones and those to review")
        expect((mix.rest?.detail).map { text in ["ready to merge", "with changes asked", "drafts", "you approved. Not counted."].allSatisfy(text.contains) } ?? false, "the rest says what it holds: \(mix.rest?.detail ?? "none")")
        // Failed over seven days ago: not under Needs you, and the row says so before anything else that holds it.
        var red = [PullRequestsFixture.pr(1, "Old", "backend", mine: true, openedHours: 480, build: .failed, now: now), PullRequestsFixture.pr(2, "Old draft", "backend", mine: true, openedHours: 480, build: .failed, draft: true, now: now),
                   PullRequestsFixture.pr(3, "New", "backend", mine: true, openedHours: 480, build: .failed, now: now), PullRequestsFixture.pr(4, "No time", "backend", mine: true, openedHours: 480, build: .failed, now: now)]
        for i in [0, 1] { red[i].build?.failedAt = now - 12 * 86_400; red[i].updatedAt = now }
        red[2].build?.failedAt = now - 3600; red[3].updatedAt = 0
        let aged = PullRequestsData.make(.init(prs: red, counts: WorkCounts.make(sessions: [], pullRequests: red.map(WorkPullRequest.init), runs: [], issues: [], now: now), now: now))
        expect(aged.failed.map(\.line) == ["Tests failed, 1 h ago.", "Tests failed."], "failed: the new one, and the one without a time: \(aged.failed.map(\.line))")
        expect(Set(aged.rest?.rows.map(\.why) ?? []) == ["Tests failed 12 d ago", "Tests failed 12 d ago, your draft"], "an old failure keeps its failed mark: \(aged.rest?.rows.map(\.why) ?? [])")
        expect(aged.rest?.detail == "2 with tests that failed over 7 days ago. Not counted.", "and the box says why it is not counted: \(aged.rest?.detail ?? "none")")
        // A failed run of mine without a pull request is not a pull request.
        var lone = counts, deploy = counts.failures[0]
        deploy.id = "run"; deploy.kind = .deploy; deploy.pullRequest = nil; lone.failures.append(deploy)
        expect(PullRequestsData.make(.init(prs: prs, counts: lone, now: now)).failed.count == mix.failed.count, "a failed deploy is not on this page")

        // Search goes over every group.
        let found = PullRequestsFixture.state("normal", query: "PARCEL backend", now: now).data
        expect(found.failed.count == 1 && found.review.isEmpty && found.inReview.isEmpty && found.coming.count == 1 && found.searching, "search: every word, any case, in every group")
        expect(PullRequestsFixture.state("normal", query: "#202", now: now).data.review.count == 1, "search by number")

        // Coming next: a branch once, never one with an open pull request, never the main branch.
        func work(_ branch: String, _ title: String, ahead: Int = 0, ago: Double = 0) -> PullRequestWork { PullRequestWork(title: title, repo: "acme/backend", branch: branch, changed: 0, ahead: ahead, startedAt: now - ago) }
        let open = PullRequestsFixture.pr(9, "Open", "backend", mine: true, openedHours: 1, now: now)
        let coming = PullRequestsData.make(.init(prs: [open], work: [work("feature/9", "Has one"), work("main", "On main"), work("feature/a", "A", ahead: 1), work("feature/a", "B", ago: 5), work("feature/c", "C", ago: 9)], now: now)).coming
        expect(coming.map(\.title) == ["A", "C"] && coming.map(\.progress) == ["1 commit so far", "No changes yet"], "coming: one line per branch without a pull request")
    }

    private static func words(_ expect: (Bool, String) -> Void, _ now: Double) {
        func waits(_ approved: Int, _ of: Int, _ build: BuildState? = .succeeded, comments: Int = 0) -> String {
            PullRequestsData.waitsFor(PullRequestsFixture.pr(1, "T", "backend", mine: true, openedHours: 1, approved: approved, of: of, build: build, comments: comments, now: now))
        }
        expect(waits(1, 2) == "" && waits(0, 1) == "" && waits(1, 4) == "", "the approvals stand on the right and are not said twice")
        expect(waits(0, 0) == "Nobody is asked to review it" && waits(0, 0, .running) == "Tests are running", "no reviewers: said when it is the only thing")
        expect(waits(2, 2) == "A merge check is open" && waits(2, 2, .running) == "A merge check is open, tests are running" && waits(0, 1, nil) == "No test result", "what is open besides the approvals")
        expect(waits(0, 1, comments: 1) == "1 new comment" && waits(1, 2, .paused, comments: 3) == "Tests are paused, 3 new comments", "new comments")
        let rows = PullRequestsFixture.names.flatMap { PullRequestsFixture.state($0, now: now).data.inReview }
        expect(rows.contains { $0.why.isEmpty } && !rows.contains { $0.why.contains("approval") || $0.help.contains("\n\n") || $0.why.hasPrefix(",") }, "a row with nothing to add has one line")
        expect(!PullRequestsFixture.names.flatMap { n in PullRequestsFixture.state(n, now: now).data.inReview.map(\.why) }.contains { $0.contains("opened it") || $0.contains("reading") }, "nothing claims who opened it: Bitbucket does not say")

        var r = ReviewRecord(key: "k", head: "h", phase: .done, auto: true, queuedAt: 0)
        func ai(_ f: ReviewFindings?, outdated: Bool = false) -> String { r.findings = f; return PullRequestsData.ai(r, outdated: outdated) }
        expect(ai(ReviewFindings()) == "Read it, nothing found" && ai(ReviewFindings(blocking: 1, nits: 1)) == "Read it, 2 comments for you to check", "AI review: result")
        expect(ai(ReviewFindings(cannotVerify: 1)) == "Read it, could not check 1 thing" && ai(nil) == "Read it", "AI review: what it could not check is not nothing")
        expect(ai(ReviewFindings(), outdated: true) == "Read it, nothing found, on an older commit", "AI review: older commit")
        let phases: [(ReviewPhase, String)] = [(.queued, "Waiting to start"), (.reviewing, "Reading it now"), (.failed, "Could not finish"), (.cancelled, "Stopped")]
        for (phase, text) in phases { r.phase = phase; expect(PullRequestsData.ai(r, outdated: false) == text, "AI review: \(phase.rawValue)") }
        expect(PullRequestsFixture.state("files", now: now).data.review.allSatisfy { $0.ai == nil }, "no AI line where none was run")

        expect(PageAge.short(20) == "Now" && PageAge.short(250) == "4 min" && PageAge.short(7300) == "2 h" && PageAge.short(90_000) == "1 d" && PageAge.ago(10) == "just now", "ages")

        let long = (1...40).map { "word\($0)" }.joined(separator: " "), lines = DKFit.shorter(long)
        expect(lines.first == long && lines.last == "word1\u{2026}" && lines.dropFirst().allSatisfy { long.hasPrefix($0.dropLast() + " ") }, "a long title loses whole words, down to one")
        expect(DKFit.shorter("One, two") == ["One, two", "One\u{2026}"] && DKFit.shorter("One") == ["One"], "no comma before the dots")

        let text = "<!-- fill this in -->\n## What\n\n![shot](https://x/y.png)\nSummary:\n- [x] Lets a **guard** add a [photo](https://x). More text here.\n"
        expect(PullRequestsReader.firstSentence(text) == "Lets a guard add a photo.", "description: the first sentence of prose, got \(PullRequestsReader.firstSentence(text) ?? "nil")")
        expect(PullRequestsReader.firstSentence("## Title\n```\nlet a = b + c\n```\nfix it") == nil && PullRequestsReader.firstSentence("") == nil && PullRequestsReader.firstSentence(nil) == nil, "description: no prose, no sentence")
        expect(PullRequestsReader.firstSentence("Version 1.2.0 of the app keeps the login") == "Version 1.2.0 of the app keeps the login", "description: a version number is no full stop")

        let c = PullRequestsReader.change([("app/package-lock.json", 4000, 10), ("src/Camera.tsx", 182, 4), ("src/Old.ts", 0, 96)])
        expect(c.biggest == "Camera.tsx, +182 lines" && c.biggestPath == "src/Camera.tsx" && c.files == 3 && c.added == 4182 && c.removed == 110, "biggest change passes over a lock file, the totals do not")
        expect(PullRequestsReader.change([("a.lock", 5, 1)]).biggest == "a.lock, +5 lines" && PullRequestsReader.change([("b.ts", 0, 1)]).biggest == "b.ts, \u{2212}1 line" && PullRequestsReader.change([("logo.png", 0, 0)]).biggest == nil, "biggest change: only a lock file, a removal, a picture")
        expect(PullRequestsReader.change([("a", 1, 0)], more: true).filesText == "1+ files" && c.linesText == "+4182 \u{2212}110", "tags")
    }

    private static func sources(_ expect: (Bool, String) -> Void, _ now: Double) {
        func s(_ at: Double, _ status: SourceStatus? = nil, on: Bool = true) -> DKSource { PullRequestsState.source(isOn: on, status: status, readAt: at, now: now) }
        expect(s(now - 60) == .fresh && s(0) == .reading && s(now - 1000) == .old(at: now - 1000), "source: fresh, reading, old")
        expect(s(now - 60, SourceStatus(text: "Offline", help: "No answer")) == .failed(reason: "No answer", lastGood: now - 60), "source: failed keeps the last good time")
        expect(s(0, SourceStatus(text: "Offline", help: "")) == .failed(reason: "Offline", lastGood: nil), "source: never read")
        expect(!s(now, on: false).hasData && !s(0, SourceStatus(text: "No token", help: "Add it", isSetup: true)).hasData, "source: not set up has no data")
        for name in ["reading", "unread", "off"] { let st = PullRequestsFixture.state(name, now: now); expect(!st.source.hasData && st.source.text("pull requests") != nil, "\(name): the page has a note and no numbers") }
    }

    // MARK: Reads, on canned answers

    /// A small Bitbucket: bodies by a part of the address, and a log of what was asked.
    private final class Stub: @unchecked Sendable {
        let lock = NSLock()
        private var bodies: [(String, Any?)] = []
        private(set) var asked: [String] = []
        private(set) var together = 0
        private var running = 0
        /// Whether the hourly budget has room.
        var room = true
        func set(_ part: String, _ body: Any?) { lock.withLock { bodies.removeAll { $0.0 == part }; bodies.append((part, body)) } }
        func count(_ part: String) -> Int { lock.withLock { asked.filter { $0.contains(part) }.count } }
        func clear() { lock.withLock { asked = [] } }
        func answer(_ url: URL) async -> BitbucketAnswer {
            let text = url.absoluteString
            let body: Any? = lock.withLock {
                asked.append(text); running += 1; together = max(together, running)
                return bodies.first { text.contains($0.0) }?.1
            }
            try? await Task.sleep(for: .milliseconds(5))
            lock.withLock { running -= 1 }
            guard let body, let data = try? JSONSerialization.data(withJSONObject: body) else { return .offline }
            return .response(data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private static func settle(_ done: () -> Bool = { false }, _ seconds: Double = 2) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private static func changes(_ expect: (Bool, String) -> Void) {
        let stub = Stub(), now = 1_797_000_000.0
        nonisolated(unsafe) var clock = now
        let reader = PullRequestsReader(get: { url, _ in await stub.answer(url) }, room: { stub.room }, clock: { clock })
        func file(_ p: String, _ a: Int) -> [String: Any] { ["status": "modified", "lines_added": a, "lines_removed": 1, "new": ["path": p]] }
        func pr(_ id: Int) -> PullRequest { PullRequestsFixture.pr(id, "T", "backend", mine: false, openedHours: 1, now: now) }
        stub.set("/pullrequests/1/diffstat", ["values": [file("a.ts", 5)], "next": "https://x/second?page=2"])
        stub.set("second?page=2", ["values": [file("b.ts", 9)]])
        stub.set("/pullrequests/1?", ["summary": ["raw": "Lets a guard add a photo."]])
        stub.set("/pullrequests/2/diffstat", ["values": [file("c.ts", 3)]])
        reader.want(pr(1), true); reader.want(pr(2), true); reader.want(pr(3), true)
        settle { reader.changes.count == 3 }
        expect(reader.changes[PullRequestsReader.key(pr(1))] == .ready(PullRequestChange(files: 2, added: 14, removed: 2, biggest: "b.ts, +9 lines", biggestPath: "b.ts", summary: "Lets a guard add a photo.")), "change: every page and the description")
        expect(reader.changes[PullRequestsReader.key(pr(2))] == .ready(PullRequestChange(files: 1, added: 3, removed: 1, biggest: "c.ts, +3 lines", biggestPath: "c.ts", summary: nil)), "change: a missing description is no failure")
        expect(reader.changes[PullRequestsReader.key(pr(3))] == .failed(at: now, why: "No connection"), "change: a failed read says so")
        expect(stub.together == 1, "one request at a time, never a burst")
        stub.clear(); reader.again(pr(3)); settle { stub.count("/3/diffstat") > 0 && reader.changes[PullRequestsReader.key(pr(3))] != nil }
        expect(stub.count("/3/diffstat") == 1, "change: Try again reads it now")
        stub.set("/pullrequests/7/diffstat", ["type": "error"])
        reader.want(pr(7), true); settle { reader.changes[PullRequestsReader.key(pr(7))] != nil }; reader.want(pr(7), false)
        if case .failed? = reader.changes[PullRequestsReader.key(pr(7))] {} else { expect(false, "change: an answer without a list is not 0 files") }
        stub.clear()
        for _ in 0..<5 { for i in 1...3 { reader.want(pr(i), false); reader.want(pr(i), true) }; reader.retry() }
        settle({ false }, 0.15)
        expect(stub.asked.isEmpty, "the same commit is not asked for again")
        clock = now + PullRequestsReader.retryAfter; reader.retry(); settle { stub.count("/3/diffstat") > 0 }; settle({ false }, 0.05)
        expect(stub.asked.count == 1, "a failed read is tried again after ten minutes, and only that one")
        stub.clear()
        var pushed = pr(2); pushed.head = "new"
        reader.want(pushed, true); settle { reader.changes[PullRequestsReader.key(pushed)] != nil }
        expect(stub.count("/2/diffstat") == 1 && reader.changes[PullRequestsReader.key(pr(2))] != nil, "a push is a new commit: read once more")
        stub.clear(); stub.room = false
        reader.want(pr(4), true); settle({ false }, 0.1)
        expect(stub.asked.isEmpty && reader.changes[PullRequestsReader.key(pr(4))] == nil, "no budget: nothing is asked, and the card still says reading")
        stub.room = true; reader.retry(); settle { reader.changes[PullRequestsReader.key(pr(4))] != nil }
        expect(stub.count("/4/diffstat") == 1, "with room again it is read")
        stub.clear()
        reader.want(pr(5), true); reader.want(pr(6), true); reader.want(pr(6), false)
        settle { reader.changes[PullRequestsReader.key(pr(5))] != nil }; settle({ false }, 0.1)
        expect(stub.count("/6/") == 0, "a card that left the screen is not read")
    }

    private static func merged(_ expect: (Bool, String) -> Void) {
        let day = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        nonisolated(unsafe) var clock = day + 50_000
        let stub = Stub()
        let reader = PullRequestsReader(get: { url, _ in await stub.answer(url) }, room: { true }, clock: { clock })
        let iso = ISO8601DateFormatter()
        func t(_ s: Double) -> String { iso.string(from: Date(timeIntervalSince1970: s)) }
        func pr(_ id: Int, updated: Double, hash: String?, state: String = "MERGED") -> [String: Any] {
            var v: [String: Any] = ["id": id, "state": state, "title": "T\(id)", "updated_on": t(updated), "destination": ["repository": ["full_name": "acme/backend"]], "links": ["html": ["href": "https://bitbucket.org/acme/backend/pull-requests/\(id)"]]]
            if let hash { v["merge_commit"] = ["hash": hash] }
            return v
        }
        func read(again: Bool = false) { var done = false; Task { await reader.readMerged(workspaces: ["acme"], me: "{me}", again: again); done = true }; settle { done } }

        var early = false; Task { await reader.readMerged(workspaces: ["acme"], me: nil); early = true }; settle { early }
        expect(reader.mergedSource == .reading && stub.asked.isEmpty, "merged: my user is not known yet, so it still reads")

        stub.set("/workspaces/acme/pullrequests/", ["values": [pr(1, updated: day + 40_000, hash: "h1"), pr(2, updated: day + 30_000, hash: "h2"), pr(3, updated: day + 20_000, hash: "h3"), pr(4, updated: day - 5, hash: "h4")], "next": "https://x/next"])
        stub.set("/commit/h1", ["date": t(day + 39_000)]); stub.set("/commit/h2", ["date": t(day - 90_000)]); stub.set("/commit/h3", ["date": t(day + 10)])
        read()
        expect(reader.mergedSource == .fresh && reader.merged.map(\.title) == ["T1", "T3"], "merged: today's merges only, a late comment does not count, got \(reader.merged.map(\.title)) \(reader.mergedSource)")
        expect(stub.count("x/next") == 0 && stub.count("/commit/h4") == 0 && stub.count("state=MERGED") == 1, "merged: stops at yesterday, asks only for today's dates")
        stub.clear(); read()
        expect(stub.asked.isEmpty, "merged: not again within ten minutes")
        clock += 601; read()
        expect(stub.asked.count == 1, "merged: a commit's date is asked once, got \(stub.asked.count)")
        clock += 40; read(again: true)
        expect(stub.asked.count == 2, "merged: the refresh button reads sooner")

        // A list out of order is read to its end; a broken answer is a failure, never a zero.
        stub.set("/workspaces/acme/pullrequests/", ["values": [pr(4, updated: day - 5, hash: "h4"), pr(1, updated: day + 40_000, hash: "h1")], "next": "https://x/next"])
        stub.set("x/next", ["values": [pr(3, updated: day + 20_000, hash: "h3"), pr(5, updated: day + 1, hash: nil, state: "OPEN")]])
        clock += 601; read()
        expect(reader.merged.map(\.title) == ["T1", "T3"] && reader.mergedSource == .fresh, "merged: an unordered list is read on; one not merged is left out")
        let good = clock
        stub.set("/workspaces/acme/pullrequests/", nil); clock += 601; read()
        expect(reader.mergedSource == .failed(reason: "No connection", lastGood: good) && reader.merged.count == 2, "merged: a failed read keeps the last list and says so")
        stub.set("/workspaces/acme/pullrequests/", ["values": [["what": 1]]]); clock += 601; read()
        expect(!reader.mergedSource.isFresh, "merged: an answer in another shape is a failure")
        stub.set("/workspaces/acme/pullrequests/", ["values": [pr(9, updated: day + 40_000, hash: nil)]]); clock += 601; read()
        expect(!reader.mergedSource.isFresh, "merged: no merge time, no claim")
        stub.set("/workspaces/acme/pullrequests/", ["values": [pr(1, updated: day + 40_000, hash: "h1")], "next": "https://x/loop"])
        stub.set("x/loop", ["values": [pr(1, updated: day + 40_000, hash: "h1")], "next": "https://x/loop"])
        stub.clear(); clock += 601; read()
        expect(!reader.mergedSource.isFresh && stub.count("x/loop") < 5, "merged: a list without an end is given up")
        stub.set("/workspaces/acme/pullrequests/", ["values": [Any]()]); clock += 601; read()
        expect(reader.mergedSource == .fresh && reader.merged.isEmpty, "merged: a good empty list is empty")
        expect(reader.mergedState(now: clock + 1900) == .old(at: clock), "merged: a good list grows old")

        let list = [PullRequestMerge(id: "a", title: "A", repo: "r", at: day + 5, url: nil), PullRequestMerge(id: "y", title: "Y", repo: "r", at: day - 5, url: nil)]
        let news = [PullRequestMerge(id: "a", title: "A", repo: "r", at: day + 9, url: nil), PullRequestMerge(id: "b", title: "B", repo: "r", at: day + 8, url: nil)]
        expect(PullRequestsState.today(list, news, query: "", now: day + 100).map(\.id) == ["b", "a"], "merged: each once, today's only, newest first")
        expect(PullRequestsState.today(list, news, query: "", now: day + 90_000).isEmpty, "merged: midnight empties it")
    }

    // MARK: On the page

    /// A hundred cards: only those on the screen ask to be read, before and after scrolling.
    /// The picture: single parcels stand clear of each other, and what is to review of the one with the lantern.
    private static func street(_ expect: (Bool, String) -> Void, _ now: Double) {
        for size in [CGSize(width: 1440, height: 900), CGSize(width: 1240, height: 780), CGSize(width: 1300, height: 620), CGSize(width: 980, height: 620)] {
            for name in ["normal", "one", "twelve", "many", "long"] {
                let s = PullRequestsFixture.state(name, now: now), room = PageRoom(size), map = PullRequestsStreet(s, room: room), ids = s.data.review.map(\.id), at = "\(name), \(Int(size.width))x\(Int(size.height))"
                let gifts = map.scene.parcels.filter { ids.contains($0.id) }, floor = gifts.map(\.y).max() ?? 0, low = gifts.filter { $0.y == floor }.sorted { $0.x < $1.x }
                if low.count == gifts.count { expect(zip(low, low.dropFirst()).allSatisfy { $1.x - $0.x >= ($0.size + $1.size) * 3.4 + 5 }, "\(at): a clear gap between those to review: \(low.map { Int($0.x) })") }
                // The reach of its paw, in its own size.
                if let host = map.scene.host, let first = low.first { expect(first.x - 3.4 * first.size - (host + 8.4 * map.size.front * 1.12) >= 5, "\(at): the one with the lantern touches none") }
                let end = Double(map.column(.yours).x + map.column(.yours).width) + 5
                expect(gifts.allSatisfy { $0.x + 3.4 * $0.size <= end }, "\(at): they stay over their own list")
            }
        }
        for n in 1...12 {
            let pile = BandPile((0..<n).map { ("p\($0)", .done) }, x: 0, y: 100, room: 230, isBig: true), xs = pile.parcels.filter { $0.y == 100 }.map(\.x)
            expect(pile.parcels.count == n && pile.rest == nil && pile.parcels.allSatisfy { $0.x + 3.4 * $0.size <= 235 }, "\(n) merged: each one lies there, inside its room")
            if xs.count == n { expect(zip(xs, xs.dropFirst()).allSatisfy { $1 - $0 >= 6.8 * pile.parcels[0].size + 5 }, "\(n) merged: side by side with a gap") }
        }
        // What is free under the last line hides no words.
        expect(!PageFade.hasMore(at: 0, height: 400, content: 407, end: 14) && PageFade.hasMore(at: 0, height: 400, content: 420, end: 14) && !PageFade.hasMore(at: 10, height: 400, content: 420, end: 14) && PageFade.hasMore(at: 0, height: 400, content: 407), "a list fades only while words are under its edge")
    }

    private static func sight(_ expect: (Bool, String) -> Void) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        var seen = Set<String>(), ever = Set<String>()
        var actions = PullRequestsActions()
        actions.sight = { pr, on in if on { seen.insert(pr.id); ever.insert(pr.id) } else { seen.remove(pr.id) } }
        let size = CGSize(width: 1232, height: 848)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -30000, y: -30000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: PullRequestsBoard(state: PullRequestsFixture.state("many"), actions: actions).frame(width: size.width, height: size.height))
        window.contentView = host
        for _ in 0..<12 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
        expect(ever.count <= 6, "100 to review: only cards in sight are read, got \(ever.count)")
        func scrolls(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrolls) }
        if let list = scrolls(host).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) {
            list.contentView.scroll(to: NSPoint(x: 0, y: 3000)); list.reflectScrolledClipView(list.contentView)
            for _ in 0..<12 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
            expect(!seen.isEmpty && seen.count <= 11 && ever.count < 40, "after a scroll: those in sight now (\(seen.count)), \(ever.count) in all")
        } else { expect(false, "the list scrolls") }
        window.orderOut(nil)
        // The longest names stay inside the window's width, wide and small.
        for size in [CGSize(width: 1232, height: 848), CGSize(width: 1032, height: 748), CGSize(width: 904, height: 568)] {
            let host = NSHostingView(rootView: PullRequestsBoard(state: PullRequestsFixture.state("long"), actions: .init()).environment(\.dkSmall, size.width < DK.smallWidth).frame(width: size.width, height: size.height))
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.1)); host.layoutSubtreeIfNeeded()
            let wide = scrolls(host).filter { ($0.documentView?.frame.width ?? 0) > $0.frame.width + 1 }
            expect(!scrolls(host).isEmpty && wide.isEmpty, "long names at \(Int(size.width)): nothing wider than its panel")
        }
    }

    // MARK: Where one opens, and what was seen

    /// The app's one way to a pull request, with a browser and a dashboard that only count.
    private static func opens(_ expect: (Bool, String) -> Void) {
        let controller = PRReviewWindowController.shared, reviews = ReviewStore(), was = (controller.browse, controller.showPane)
        var sites: [String] = [], panes = 0
        controller.browse = { sites.append($0.absoluteString) }; controller.showPane = { panes += 1 }
        defer { (controller.browse, controller.showPane) = was; controller.reviews = nil }
        reviews.loadFixtures()
        controller.reviews = reviews
        // The made-up repository has no clone on any Mac.
        for id in [reviews.mine[0].id, reviews.toReview[0].id] {
            sites = []; panes = 0
            controller.openPullRequest(id: id)
            expect(sites.count == 1 && sites.first?.hasPrefix("https://bitbucket.org/") == true && sites.first?.hasSuffix(id.split(separator: "#").last.map { "/\($0)" } ?? "-") == true, "no clone: \(id) opens on Bitbucket: \(sites)")
            expect(panes == 0 && !controller.isOpening && controller.model?.notListed == nil, "no clone: \(id) opens no page that says it is gone")
        }
        // One the app does not hold any more is said to be gone, as before.
        sites = []
        controller.openPullRequest(id: "ws/app#99999")
        expect(sites.isEmpty && panes == 1 && controller.model?.notListed == "ws/app#99999", "one that is merged or declined: the page says so")
        controller.didOpen()

        let acts = PullRequestsActions(), away = PullRequestsMenu(id: "a", isMuted: false, isOnBitbucket: true, actions: acts), here = PullRequestsMenu(id: "a", isMuted: true, isOnBitbucket: false, actions: acts)
        expect(away.word == "Mute notifications" && away.note.contains("Bitbucket") && here.word == "Unmute notifications" && !here.note.contains("Bitbucket"), "a row's menu: its words, and where it opens")
        muted(expect)
    }

    /// A muted one shows it, on every kind of row and on its own page, and VoiceOver says it.
    private static func muted(_ expect: (Bool, String) -> Void) {
        let state = PullRequestsFixture.state("normal"), d = state.data, acts = PullRequestsActions(), look = PullRequestsLook()
        func menu(_ id: String, _ isMuted: Bool) -> PullRequestsMenu { PullRequestsMenu(id: id, isMuted: isMuted, isOnBitbucket: false, actions: acts) }
        func picture(_ view: some View) -> Data? {
            let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark).frame(width: 340, height: 120))
            host.frame = CGRect(x: 0, y: 0, width: 340, height: 120)
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep.tiffRepresentation
        }
        func differ(_ what: String, _ make: (Bool) -> some View) {
            let on = picture(make(true)), off = picture(make(false))
            expect(on != nil && on != off && off == picture(make(false)), "\(what): a muted one looks muted")
        }
        if let f = d.failed.first { differ("a failed row") { PullRequestsFailedRow(f: f, width: 320, isBig: true, look: look, over: { _ in }, actions: acts, menu: menu(f.id, $0)) } }
        if let r = d.review.first { differ("a row to review") { PullRequestsReviewRow(item: r, change: nil, width: 320, isBig: true, isFull: false, look: look, over: { _ in }, open: {}, again: {}, menu: menu(r.id, $0)) } }
        if let r = d.inReview.first { differ("a row that waits") { PullRequestsWaitingRow(r: r, width: 320, isBig: true, look: look, over: { _ in }, reminders: .shared, more: menu(r.id, $0), open: {}) } }
        var page = PullRequestDetailFixture.shown("muted").state
        expect(page.menu.muted == true, "the made-up pull request is muted")
        differ("its own page") { on in page.menu.muted = on; return PRDetailWords(state: page, listed: true, width: 320, isBig: true, actions: PullRequestDetailActions()) }
        expect(menu("a", true).said("T, backend. Approved.") == "T, backend. Approved. Muted" && menu("a", false).said("T.") == "T." && menu("a", true).note.contains("Muted"), "VoiceOver and the help say it")
    }

    /// New comments count as seen only where they were on show. The page itself says what that is, also when it opens on one.
    private static func looked(_ expect: (Bool, String) -> Void, _ now: Double) {
        let prs = (1...3).map { PullRequestsFixture.pr($0, "T\($0)", "backend", mine: true, openedHours: 1, comments: $0 == 3 ? 0 : 2, now: now) }, a = prs[0].id, b = prs[1].id, page = UUID(), next = UUID()
        func seen(_ steps: (inout ReviewLook) -> Void) -> [String] { var l = ReviewLook(); steps(&l); return l.turn(false) }
        expect(seen { $0.shows(.list, by: page); _ = $0.turn(true); $0.sees(a, true); $0.sees(b, true); $0.note(prs) } == [a, b], "the list: the new comments of the rows on screen")
        expect(seen { $0.shows(.list, by: page); _ = $0.turn(true); $0.sees(a, true); $0.note(prs) } == [a], "one in a folded list, or further down, was not seen")
        expect(seen { $0.shows(.list, by: page); _ = $0.turn(true); $0.sees(a, true); $0.note(prs); $0.sees(a, false); $0.sees(b, true); $0.note(prs) } == [a, b], "scrolled past one and on to the next: both were seen")
        expect(seen { $0.shows(.list, by: page); _ = $0.turn(true); $0.sees(a, true); $0.sees(a, false); $0.note(prs) }.isEmpty, "a row that left the screen before its comments came was not seen with them")
        expect(seen { _ = $0.turn(true); $0.note(prs); $0.shows(.one(b), by: page); $0.note(prs) } == [b], "one on its own page: that one's comments alone")
        expect(seen { _ = $0.turn(true); $0.shows(.one(a), by: page); $0.note(prs); $0.shows(.one(b), by: page); $0.note(prs) } == [a, b], "the next one on its page: both were seen")
        expect(seen { _ = $0.turn(true); $0.note(prs) }.isEmpty && seen { $0.shows(.list, by: page); $0.note(prs) }.isEmpty, "before the page is there, or with the window closed, nothing was seen")
        expect(seen { _ = $0.turn(true); $0.shows(.one(a), by: page); $0.shows(.one(b), by: next); $0.shows(nil, by: page); $0.note(prs) } == [b], "a page on its way out takes nothing from the next one")
        expect(seen { _ = $0.turn(true); $0.shows(.list, by: page); $0.shows(nil, by: page); $0.note(prs) }.isEmpty, "a page that is gone shows nothing")

        // The real page: opened from another tab on one pull request, then back at its list.
        NSApplication.shared.setActivationPolicy(.prohibited)
        let controller = PRReviewWindowController.shared, reviews = ReviewStore(), list = PRListSource(), pane = controller.showPane
        defer { controller.showPane = pane; controller.reviews = nil }
        controller.showPane = {}
        list.mine = prs
        controller.reviews = reviews
        controller.adopt(PRReviewWindowModel(store: reviews.autoReview, list: list, defaults: UserDefaults(suiteName: "ai-notch.pull-requests-check") ?? .standard))
        let board = ReleaseBoardStore(fixture: true), model = ReleaseBoardModel(board: board, sessions: nil, builds: nil, reviews: reviews, prod: nil, fixture: true)
        func open() -> NSWindow {
            let window = NSWindow(contentRect: CGRect(x: -30000, y: -30000, width: 1232, height: 848), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PullRequestsPage(model: model, board: board).frame(width: 1232, height: 848))
            window.orderBack(nil)
            for _ in 0..<12 { window.contentView?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
            return window
        }
        func close(_ window: NSWindow) { window.contentView = NSView(); window.orderOut(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        // Which rows the list says are on screen.
        func rows(_ name: String) -> (on: Set<String>, all: PullRequestsData) {
            let state = PullRequestsFixture.state(name, now: now)
            var on: Set<String> = []
            let window = NSWindow(contentRect: CGRect(x: -30000, y: -30000, width: 1232, height: 848), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PullRequestsBoard(state: state, actions: PullRequestsActions(sees: { if $1 { on.insert($0) } else { on.remove($0) } })).frame(width: 1232, height: 848))
            window.orderBack(nil)
            for _ in 0..<12 { window.contentView?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
            let seen = on
            close(window)
            return (seen, state.data)
        }
        let normal = rows("normal"), inLists = Set(normal.all.failed.map(\.id) + normal.all.review.map(\.id) + (normal.all.inReview + normal.all.fixing).map(\.id)), folded = Set(((normal.all.requests?.rows ?? []) + (normal.all.rest?.rows ?? [])).map(\.id))
        expect(!folded.isEmpty && normal.on.isSubset(of: inLists) && normal.on.isSuperset(of: normal.all.failed.map(\.id) + normal.all.review.map(\.id)), "the list says what is on screen, and nothing of its folded lists: \(normal.on.sorted()), folded \(folded.sorted())")
        let many = rows("many"), total = many.all.failed.count + many.all.review.count + many.all.inReview.count
        expect(!many.on.isEmpty && many.on.count * 3 < total, "a long list: the rows further down are not on screen (\(many.on.count) of \(total))")

        controller.openPullRequest(id: b)
        var window = open()
        expect(reviews.look.page == .one(b) && !controller.isOpening, "asked for one from another tab: the page opens on it, not on its list: \(String(describing: reviews.look.page))")
        controller.model?.select(a)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1)); window.contentView?.layoutSubtreeIfNeeded()
        expect(reviews.look.page == .one(a), "another one on the page: \(String(describing: reviews.look.page))")
        close(window)
        expect(reviews.look.page == nil, "the page is gone: \(String(describing: reviews.look.page))")
        window = open()
        expect(reviews.look.page == .list, "the tab itself opens the list: \(String(describing: reviews.look.page))")
        close(window)
    }
}
