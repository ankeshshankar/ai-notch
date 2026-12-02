import Foundation

/// One snapshot of everything the Lane B panes show, already in display form. The panes read only this,
/// so the same views run on live stores (`DashFeed.live`) and on the fixture of `--release-board-preview`
/// (`DashFeed.fixture`). Prod values are production only; the dev facts live in `dev` and appear on
/// Work > Overview alone.
struct DashFeed {
    struct Reading: Identifiable { let id: Int; let t: Date; let v: Double }
    struct Alert: Identifiable { let id: String; let name: String; let detail: String; let status: DashStatus }
    struct Metric: Identifiable {
        let id: String; let label: String; let value: String; let unit: String
        let data: [Reading]; let limit: Double?; let limitLabel: String; let domain: ClosedRange<Double>
        let bad: Bool; var area = false
    }
    struct TimelineItem: Identifiable { let id: String; let symbol: String; let text: String; let ago: String; let status: DashStatus }
    struct MonitorRow: Identifiable { let id: String; let name: String; let service: String; let limit: String; let now: String; let status: DashStatus; let state: String }
    struct Build: Identifiable { let id: String; let platform: String; let version: String; let state: String; let status: DashStatus; let age: String; let progress: Double? }
    struct Submission: Identifiable { let id: String; let store: String; let version: String; let state: String; let status: DashStatus }
    struct Update: Identifiable { let id: String; let title: String; let platforms: String; let runtime: String; let age: String; let latest: Bool }
    struct BuildRun: Identifiable { let id: String; let platform: String; let version: String; let profile: String; let duration: String; let age: String; let status: DashStatus; let state: String }
    struct Pipeline: Identifiable { let id: String; let name: String; let branch: String; let dur: String; let age: String; let status: DashStatus }
    struct Deploy: Identifiable { let id: String; let name: String; let errors: String; let p95: String; let verdict: String; let status: DashStatus; let age: String }
    struct Version: Identifiable { let id: String; let version: String; let app: String; let users: Int; let crashFree: String; let state: String; let status: DashStatus }
    struct DayUsers: Identifiable { let id: Int; let day: Date; let old: Double; let new: Double }
    struct Screen: Identifiable { let id: String; let name: String; let p90: Double; let status: DashStatus }
    struct Change: Identifiable { let id: String; let title: String; let num: String; let ticket: String; let ships: String; let flag: String }
    struct Flag: Identifiable { let id: String; let key: String; let pct: Double }
    struct Agent: Identifiable { let id: String; let repo: String; let tool: String; let state: String; let status: DashStatus; var jump: (@MainActor () -> Void)? = nil }
    struct Session: Identifiable { let id: String; let repo: String; let tool: String; let branch: String; let state: String; let tokens: String; let cost: Double; let since: String; let status: DashStatus }
    struct Finished: Identifiable { let id: String; let title: String; let repo: String; let lines: String; let ago: String; let status: DashStatus }
    struct DayUse: Identifiable { let id: String; let day: String; let cost: Double; let tokens: String; let added: Int; let removed: Int }
    struct Share: Identifiable { let id: String; let name: String; let cost: Double; let pct: Int? }
    struct RepoLines: Identifiable { let id: String; let repo: String; let added: Int; let removed: Int }
    struct DevDeploy: Identifiable { let id: String; let name: String; let status: DashStatus; let age: String }

    var fixture = false
    // Pull requests, from the PR lane (Work > Overview, the sidebar badge, the Release lens)
    var prs = DashPRSummary()
    var prsInRelease: [DashPRRow] = []
    var incident = false

    // Prod > Overview and Alerts
    var health: DashStatus = .idle
    var healthWord = "Unknown"
    var monitorLine = ""
    var healthDetail = ""
    var access: String?
    var alerts: [Alert] = []
    var resolved: [Alert] = []
    var metrics: [Metric] = []
    var timeline: [TimelineItem] = []
    var monitors: [MonitorRow] = []
    var monitorsNote: String?
    var cause: (title: String, detail: String)?
    var mainVsProd: (title: String, detail: String, apiLine: String)?
    var slowest: String?

    // Prod > Ship
    var liveStore: (value: String, age: String)?
    var liveUpdate: (title: String, age: String)?
    var liveApi: (version: String, age: String)?
    /// The backend that `liveApi` is about.
    var liveApiRepo: String?
    var adoption: (percent: Double, line: String)?
    var builds: [Build] = []
    var submissions: [Submission] = []
    var pipelines: [Pipeline] = []
    var deploy: Deploy?
    var updates: [Update] = []
    var canRollBack = false
    var rollbackTo: String?
    var buildHistory: [BuildRun] = []
    var shipNote: String?

    // Prod > App
    var daily = "–", weekly = "–", comeBack = "–"
    var dailyNote = "", weeklyNote = "", comeBackNote = ""
    var crash: Double?
    var crashNote = ""
    /// No version of the new app has users yet (PostHog), so there is nothing to compare.
    var noNewAppUsers = false
    var onLatest: [(name: String, value: Double)] = []
    var latestLine = ""
    var versions: [Version] = []
    var active: [DayUsers] = []
    var newShare = ""
    var startP50 = "–", startP90 = "–"
    var slow: [Screen] = []
    var slowMore = 0
    var appNote: String?

    // Prod > Release lens
    var flags: [Flag] = []
    var changes: [Change] = []
    var changesTitle = "Changes since the last release"
    var changeHeaders = ("Change", "PR", "Ticket", "Ships as", "Flag")
    var releaseNote: String?

    // Work
    var agents: [Agent] = []
    var sessions: [Session] = []
    var finished: [Finished] = []
    var costToday = "$0", tokensToday = "0", added = 0, removed = 0
    var weeklyLimit: (percent: Double, line: String)?
    var cost14: [Double] = []
    var dayUse: [DayUse] = []
    var byTool: [Share] = [], byModel: [Share] = [], repoLines: [RepoLines] = []
    var tokenSeries: (title: String, detail: String, labels: [String], values: [Double], unit: String)?
    var mac: (disk: String, vpn: String, vpnOn: Bool, warning: String?) = ("–", "VPN off", false, nil)
    var dev = Dev()

    struct Dev {
        var cluster = DevClusterReading(word: .unknown, detail: "")
        var lastDeploy: (name: String, age: String)?
        var pipelines = (total: 0, line: "none")
        var flags = (count: 0, line: "none")
        var pipelineRows: [Pipeline] = []
        var deploys: [DevDeploy] = []
        var p95: [Reading] = []
    }

    // Waiting and running counts for the Agents header.
    var waitingCount: Int { agents.filter { $0.status == .warn }.count }
    var runningCount: Int { agents.filter { $0.status == .run }.count }
}

extension DashFeed.Reading {
    /// Evenly spaced readings ending now, for a value list without times.
    static func spread(_ values: [Double], over seconds: Double, now: Date = Date()) -> [DashFeed.Reading] {
        guard values.count > 1 else { return values.enumerated().map { .init(id: $0.offset, t: now, v: $0.element) } }
        let step = seconds / Double(values.count - 1)
        return values.enumerated().map { .init(id: $0.offset, t: now.addingTimeInterval(-seconds + Double($0.offset) * step), v: $0.element) }
    }
}
