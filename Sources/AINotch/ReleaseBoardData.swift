import BoardCore
import Foundation
import NotchCore
import SwiftUI

/// What the release board draws, as plain values: built from the notch's stores while it runs, or
/// from sample data (`--release-board-preview`) so a screenshot never touches real accounts.
struct BoardSnapshot: Equatable {
    struct Agent: Equatable, Identifiable {
        var id: String
        var project: String
        var line: String
        var waiting: Bool
        var since: Double
    }
    struct Usage: Equatable {
        var cost = 0.0
        var tokens = 0
        var added = 0
        var removed = 0
        var weeklyPercent: Double?
        var weeklyResets: Double?
        var warn: Bool { (weeklyPercent ?? 0) >= 90 }
    }
    struct Health: Equatable {
        enum Level { case unknown, ok, warn, alert }
        var level = Level.unknown
        var lines: [String] = []
    }
    struct Build: Equatable, Identifiable {
        var id: String
        var title: String
        var detail: String
        var state: BuildState
        var platform: String?
        var progress: Double?
        var url: URL?
    }
    struct PR: Equatable, Identifiable {
        var id: String
        var title: String
        var repo: String
        var number: Int
        var branch: String?
        var tags: [String]
        var state: BuildState?
        var url: URL?
        var mine: Bool
    }
    struct Ticket: Equatable, Identifiable {
        var id: String
        var title: String
        var url: URL?
        var pr: String?
        var buildState: BuildState?
    }
    struct Step: Equatable { var name: String; var state: BuildState; var notRun = false }
    struct Pipeline: Equatable, Identifiable {
        var id: String
        var title: String
        var branch: String?
        var detail: String
        var state: BuildState
        var steps: [Step]
        var failure: String?
        var url: URL?
        var rerun: BoardActions.Rerun?
    }
    struct Deploy: Equatable, Identifiable {
        var id: String
        var service: String
        var version: String
        var when: Double?
        var verdict: String
    }

    var agents: [Agent] = []
    var usage = Usage()
    var health = Health()
    var easBuilds: [Build] = []
    var pipelines: [Pipeline] = []
    var deploys: [Deploy] = []
    var toReview: [PR] = []
    var mine: [PR] = []
    var tickets: [Ticket] = []
    /// A line when none of mine show and the latest are listed instead.
    var easNote: String?
    var pipelineNote: String?
    /// PR titles by number in the app's repositories, for an update named "PR #47".
    var prTitles: [Int: String] = [:]
}

/// Builds a snapshot from the live stores.
@MainActor
enum BoardAssembler {
    static func live(sessions: SessionStore, builds: BuildStore, reviews: ReviewStore, prod: ProdStore, board: ReleaseBoardStore, now: Double) -> BoardSnapshot {
        var s = BoardSnapshot()
        s.agents = sessions.sessions.filter { $0.phase != .idle }.map { session in
            let waiting = session.phase == .waiting
            let name = session.project
            let line = waiting ? (session.waitingFor.map { "Waiting: \($0)" } ?? "Waiting for you")
                : (session.current.map { "\($0.name)" } ?? "Working")
            return .init(id: session.id, project: name, line: line, waiting: waiting, since: session.waitingSince ?? session.turnStartedAt ?? session.startedAt)
        }.sorted { ($0.waiting ? 0 : 1, $0.since) < ($1.waiting ? 0 : 1, $1.since) }

        let day = UsageScanner.day(of: now)
        let tally = sessions.usage.byDay[day] ?? TokenTally()
        let lines = sessions.usage.lines[day]?.values.reduce(into: LineTally()) { $0.added += $1.added; $0.removed += $1.removed } ?? LineTally()
        let weekly = sessions.claudeLimits.map { current($0, now: now) }?.weekly
        s.usage = .init(cost: tally.cost, tokens: tally.total, added: lines.added, removed: lines.removed, weeklyPercent: weekly?.usedPercent, weeklyResets: weekly?.resetsAt)

        s.health.level = switch prod.level { case .unknown: .unknown; case .ok: .ok; case .warn: .warn; case .alert: .alert }
        s.health.lines = prod.snapshot.numbers.map { "\($0.label) \($0.valueText)" }
        s.deploys = prod.snapshot.deploys.map {
            .init(id: $0.service, service: $0.service, version: $0.version ?? "-", when: $0.changedAt, verdict: DeployVerdictText.word($0.verdict, note: $0.note))
        }

        var rows = builds.rows
        let wantsMine = builds.prefs.scope == .mine
        for source in [BuildRow.Source.eas, .bitbucket] where wantsMine && !rows.contains(where: { $0.source == source }) {
            let latest = builds.rowsAnyScope.filter { $0.source == source }.prefix(3)
            if latest.isEmpty { continue }
            rows += latest
            if source == .eas { s.easNote = "None of yours, latest shown" } else { s.pipelineNote = "None of yours, latest shown" }
        }
        for row in rows {
            switch row.source {
            case .eas:
                s.easBuilds.append(.init(id: row.id, title: row.title, detail: row.progress ?? row.detail ?? "", state: row.state, platform: row.platform, progress: nil, url: row.url))
            case .bitbucket:
                var rerun: BoardActions.Rerun?
                let parts = row.muteKey.split(separator: "/").map(String.init)
                if parts.count == 2, let branch = row.branch, row.state.isFinished {
                    let custom = row.detail.flatMap { $0.hasPrefix("custom: ") ? String($0.dropFirst(8)) : nil }
                    rerun = .init(workspace: parts[0], repo: parts[1], branch: branch, custom: custom)
                }
                s.pipelines.append(.init(id: row.id, title: row.title, branch: row.branch, detail: row.progress ?? row.detail ?? "", state: row.state,
                                         steps: row.steps.map { .init(name: $0.name, state: $0.state, notRun: $0.notRun) },
                                         failure: row.failure, url: row.url, rerun: rerun))
            }
        }

        func pr(_ p: PullRequest, mine: Bool) -> BoardSnapshot.PR {
            let found = reviews.autoReview.record(for: p)
            let state = ReviewStateVocabulary.line(record: found?.record, outdated: found?.outdated ?? false, own: p.role == .mine)
            var tags = [String]()
            if p.isDraft { tags.append("Draft") }
            tags.append(state.word)
            tags += p.needs.map(\.label)
            var seen = Set<String>(); tags = tags.filter { seen.insert($0).inserted }
            return .init(id: p.ref.key, title: p.title, repo: p.ref.repo, number: p.ref.id, branch: p.source, tags: tags, state: p.build?.state, url: p.url, mine: mine)
        }
        for p in reviews.mine + reviews.toReview where board.appRepos.contains(p.ref.repo) { s.prTitles[p.ref.id] = p.title }
        s.toReview = reviews.toReview.map { pr($0, mine: false) }
        s.mine = reviews.mine.map { pr($0, mine: true) }

        let infos = (reviews.mine + reviews.toReview).map { LinearPRInfo(key: $0.ref.key, title: $0.title, branch: $0.source) }
        s.tickets = board.linear.map { issue in
            let key = LinearMatch.pullRequest(for: issue, in: infos)
            let match = (reviews.mine + reviews.toReview).first { $0.ref.key == key?.key }
            return .init(id: issue.identifier, title: issue.title, url: URL(string: issue.url), pr: match.map { "PR #\($0.ref.id)" }, buildState: match?.build?.state)
        }
        return s
    }

    /// A claude limits value at `now` (a window that has reset reads 0).
    private static func current(_ limits: ToolLimits, now: Double) -> ToolLimits {
        func fix(_ w: LimitWindow?) -> LimitWindow? {
            guard var w else { return nil }
            if let r = w.resetsAt, r <= now { w.usedPercent = 0 }
            return w
        }
        var out = limits
        out.fiveHour = fix(limits.fiveHour)
        out.weekly = fix(limits.weekly)
        return out
    }
}

/// The mockup's sample data.
enum BoardFixture {
    static func snapshot(now: Double) -> BoardSnapshot {
        var s = BoardSnapshot()
        s.agents = [
            .init(id: "a1", project: "web-app", line: "Waiting: Bash npm run verify", waiting: true, since: now - 140),
            .init(id: "a2", project: "ai-notch", line: "Edit ReleaseBoardView.swift", waiting: false, since: now - 900),
            .init(id: "a3", project: "api-service", line: "Running tests", waiting: false, since: now - 300),
        ]
        s.usage = .init(cost: 41.80, tokens: 38_400_000, added: 2140, removed: 610, weeklyPercent: 62, weeklyResets: now + 3 * 86400)
        s.health = .init(level: .ok, lines: ["p95 212ms", "errors 0.4%"])
        s.easBuilds = [
            .init(id: "b1", title: "Mobile app 1.8.1 (215)", detail: "iOS production · building · 6m left", state: .running, platform: "ios", progress: 0.55, url: nil),
            .init(id: "b2", title: "Mobile app 1.8.1 (215)", detail: "Android production · in queue", state: .queued, platform: "android", progress: nil, url: nil),
            .init(id: "b3", title: "Mobile app 1.8.0 (214)", detail: "iOS production · 4d ago", state: .succeeded, platform: "ios", progress: nil, url: nil),
        ]
        s.toReview = [
            .init(id: "p1", title: "Billing: pay and cancel", repo: "web-app", number: 47, branch: "feat/billing", tags: ["Ready · Request changes", "Build failed"], state: .failed, url: nil, mine: false),
            .init(id: "p2", title: "Calendar: sync", repo: "api-service", number: 3468, branch: "feat/calendar", tags: ["Reviewing"], state: .running, url: nil, mine: false),
        ]
        s.mine = [
            .init(id: "p3", title: "Orders: add order flow", repo: "web-app", number: 71, branch: "feat/orders-add", tags: ["1/2 approvals"], state: .succeeded, url: nil, mine: true),
            .init(id: "p4", title: "Search v2: results", repo: "web-app", number: 69, branch: "feat/search-v2", tags: ["Needs review"], state: .running, url: nil, mine: true),
        ]
        s.tickets = [
            .init(id: "ENG-935", title: "Orders: add order flow", url: nil, pr: "PR #71", buildState: .succeeded),
            .init(id: "ENG-821", title: "Search: home and results", url: nil, pr: "PR #69", buildState: .running),
            .init(id: "ENG-938", title: "Orders: edit and remove", url: nil, pr: nil, buildState: nil),
        ]
        s.pipelines = [
            .init(id: "r1", title: "web-app #482", branch: "feat/search-v2", detail: "Static checks · ~4m left", state: .running,
                  steps: [.init(name: "Install", state: .succeeded), .init(name: "Static checks", state: .running), .init(name: "Tests", state: .queued), .init(name: "Build", state: .queued)], failure: nil, url: nil, rerun: nil),
            .init(id: "r2", title: "api-service #3521", branch: "feat/calendar", detail: "Tests failed", state: .failed,
                  steps: [.init(name: "Install", state: .succeeded), .init(name: "Lint", state: .succeeded), .init(name: "Tests", state: .failed), .init(name: "Deploy", state: .canceled, notRun: true)],
                  failure: "Tests failed: calendar.service.spec", url: nil, rerun: .init(workspace: "acme", repo: "api-service", branch: "feat/calendar")),
            .init(id: "r3", title: "web-app #480", branch: "main", detail: "6m", state: .succeeded,
                  steps: [.init(name: "Install", state: .succeeded), .init(name: "Checks", state: .succeeded), .init(name: "Export", state: .succeeded)], failure: nil, url: nil, rerun: nil),
        ]
        s.deploys = [
            .init(id: "d1", service: "api-service", version: "prod-5d3a8f1", when: now - 5 * 3600, verdict: "Healthy"),
            .init(id: "d2", service: "api-service (dev)", version: "dev-9f2c1a0", when: now - 1800, verdict: "Healthy"),
        ]
        return s
    }
}
