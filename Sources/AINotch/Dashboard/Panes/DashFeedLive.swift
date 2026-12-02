import NotchCore
import BoardCore
import Foundation

/// Display text for a time that has passed: "just now", "21 min ago", "2 h ago", "3 d ago".
func dashAgo(_ time: Double, now: Double) -> String {
    let s = max(0, now - time)
    if s < 60 { return "just now" }
    if s < 3600 { return "\(Int(s / 60)) min ago" }
    if s < 86_400 { return "\(Int(s / 3600)) h ago" }
    return "\(Int(s / 86_400)) d ago"
}

func dashDuration(_ seconds: Double) -> String {
    if seconds < 90 { return "\(Int(seconds)) s" }
    return "\(Int((seconds / 60).rounded())) min"
}

extension DashRange {
    /// The Prod page reads 1 h, 24 h and 7 d; 6 h reads 24 h and crops to the last quarter.
    var prodRange: ProdRange { self == .hour ? .hour : self == .week ? .week : .day }
}

/// Builds the live feed. Prod values come only from production sources (EAS branch `production`, builds
/// of the production profile, Bitbucket pipelines on main branches, PostHog prod via the App tab store,
/// the Datadog monitors the notch is configured for). Dev appears only in `dev`.
@MainActor
extension DashFeed {
    static func live(model: ReleaseBoardModel, board: ReleaseBoardStore, range: DashRange, now: Date = Date()) -> DashFeed {
        if model.fixture { return fixture(now: now) }
        let t = now.timeIntervalSince1970
        var f = DashFeed()
        if let prod = model.prod { f.fillProd(prod, range: range, t: t) }
        f.fillShip(model: model, board: board, t: t)
        f.fillApp(model.app.data, board: board)
        f.fillRelease(board: board)
        f.prs = DashPRData.live(reviews: model.reviews, now: t)
        f.prsInRelease = DashPRData.intoRelease(f.prs, appRepos: board.appRepos)
        f.fillWork(model: model, board: board, t: t, now: now)
        return f
    }

    // MARK: Prod

    private mutating func fillProd(_ prod: ProdStore, range: DashRange, t: Double) {
        let snap = prod.snapshot
        guard case .ok = snap.access else {
            access = prod.greyReason ?? ProdSnapshot.Access.notConfigured.hint
            healthWord = "Unknown"; health = .idle; monitorLine = "Datadog is not read"
            return
        }
        let notOK = snap.monitors.count
        switch prod.level {
        case .alert: health = .bad; healthWord = "Alerting"
        case .warn: health = .warn; healthWord = "Degraded"
        case .ok: health = .ok; healthWord = "Healthy"
        case .unknown: health = .idle; healthWord = "Unknown"
        }
        monitorLine = snap.monitorTotal > 0 ? "\(snap.monitorTotal - notOK) of \(snap.monitorTotal) monitors OK" : "No monitors read yet"
        let oldest = snap.monitors.compactMap(\.triggeredAt).min()
        healthDetail = notOK == 0 ? "No open alerts" : "\(snap.alertCount) firing · \(snap.warnCount) warning" + (oldest.map { " · oldest \(dashDuration(t - $0))" } ?? "")

        alerts = snap.monitors.map { m in
            .init(id: "m\(m.id)", name: m.name, detail: (m.triggeredAt.map { "\(m.status) · \(dashDuration(t - $0))" } ?? m.status), status: m.status == "Alert" ? .bad : .warn)
        } + snap.incidents.map { i in
            .init(id: "i\(i.id)", name: i.title, detail: (i.severity.map { "\($0) · " } ?? "") + (i.createdAt.map { dashDuration(t - $0) } ?? i.state), status: .bad)
        }
        monitors = snap.monitors.map { m in
            let service = m.tags.first(where: { $0.hasPrefix("service:") }).map { String($0.dropFirst(8)) } ?? "–"
            return .init(id: "m\(m.id)", name: m.name, service: service, limit: "–", now: "–", status: m.status == "Alert" ? .bad : .warn, state: m.status == "Alert" ? "Firing" : m.status)
        }
        monitorsNote = "\(snap.monitorTotal) monitors in all; only those not OK are listed."

        let page = prod.page.data
        let keep = range == .sixHours ? 0.25 : 1.0
        let span = range.prodRange.seconds * keep
        metrics = page.series.map { s in
            let values = keep < 1 ? Array(s.values.suffix(max(2, Int(Double(s.values.count) * keep)))) : s.values
            let top = max(values.max() ?? 1, (s.amber ?? 0) * 1.4, 1) * 1.1
            let isRequests = s.label.lowercased().contains("req") || s.label.lowercased().contains("hits")
            return .init(id: s.label, label: s.label, value: s.text(values.last), unit: "", data: Reading.spread(values, over: span, now: Date(timeIntervalSince1970: t)),
                         limit: s.amber, limitLabel: s.amber.map { "limit \(ProdNumber(label: s.label, value: $0, unit: s.unit, amber: nil).valueText)" } ?? "",
                         domain: 0...top, bad: s.level(values.last) != .ok, area: isRequests)
        }
        let entries = prod.page.timeline(now: t, current: [])
        func status(_ k: ProdTimelineEntry.Kind) -> (String, DashStatus, String) {
            switch k {
            case .alert: ("xmark.octagon.fill", .bad, "Alert")
            case .warn: ("exclamationmark.triangle.fill", .warn, "Warning")
            case .recovered: ("checkmark.circle.fill", .ok, "Resolved")
            case .incidentOpened: ("xmark.octagon.fill", .bad, "Incident")
            case .incidentResolved: ("checkmark.circle.fill", .ok, "Incident resolved")
            case .deploy: ("server.rack", .idle, "Deploy")
            case .watchdog: ("eye", .warn, "Watchdog")
            }
        }
        timeline = entries.map { e in
            let (symbol, st, word) = status(e.kind)
            return .init(id: e.id, symbol: symbol, text: "\(word): \(e.title)", ago: dashAgo(e.at, now: t), status: st)
        }
        resolved = entries.filter { $0.kind == .recovered || $0.kind == .incidentResolved }.map {
            .init(id: $0.id, name: $0.title, detail: dashAgo($0.at, now: t), status: .ok)
        }
        if let report = snap.deploys.first(where: \.isWorse), let at = report.changedAt, let first = oldest, first >= at {
            cause = ("A deploy went out \(dashDuration(first - at)) before the first alert",
                     "\(report.service) \(report.version.map(DeployVerdict.name) ?? "") · \(dashAgo(at, now: t))")
        }
        if let v = snap.deploys.first?.verdict, v.state == .worse, cause == nil {
            cause = ("The latest deploy is worse than the one before", v.headline)
        }
    }

    // MARK: Ship

    private mutating func fillShip(model: ReleaseBoardModel, board: ReleaseBoardStore, t: Double) {
        let prodBuilds = board.easBuilds().filter { $0.profile == "production" }.sorted { $0.createdAt > $1.createdAt }
        func platformName(_ p: String) -> String { p.lowercased() == "ios" ? "iOS" : p.lowercased() == "android" ? "Android" : p }
        func version(_ b: EASBuild) -> String { [b.appVersion, b.buildVersion.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ") }
        func state(_ b: EASBuild) -> (String, DashStatus) {
            switch b.state {
            case .succeeded: ("Finished", .ok)
            case .failed: ("Failed", .bad)
            case .canceled: ("Canceled", .idle)
            case .queued: ("Queued", .run)
            case .running, .paused: ("Building", .run)
            }
        }
        builds = prodBuilds.prefix(2).map { b in let s = state(b); return .init(id: b.id, platform: platformName(b.platform), version: version(b), state: s.0, status: s.1, age: dashAgo(b.createdAt, now: t), progress: nil) }
        buildHistory = prodBuilds.map { b in
            let s = state(b)
            return .init(id: b.id, platform: platformName(b.platform), version: version(b), profile: "production", duration: "–", age: dashAgo(b.createdAt, now: t), status: s.1, state: s.0)
        }
        if let last = prodBuilds.first(where: { $0.state == .succeeded }) { liveStore = (version(last), dashAgo(last.createdAt, now: t)) }
        submissions = board.submissions.sorted { $0.createdAt > $1.createdAt }.map { s in
            let st: DashStatus = s.status == "FINISHED" ? .ok : s.status == "ERRORED" ? .bad : (s.status == "IN_PROGRESS" || s.status == "IN_QUEUE") ? .run : .idle
            let word = s.status == "FINISHED" ? "Submitted" : s.status.replacingOccurrences(of: "_", with: " ").capitalized
            return .init(id: s.id, store: s.platform.lowercased() == "ios" ? "App Store" : "Google Play", version: [s.version, s.buildNumber.map { "(\($0))" }].compactMap { $0 }.joined(separator: " "), state: word, status: st)
        }
        let groups = ProductionUpdates.list(board.updates, channels: board.channelBranches)
        let latest = groups.first
        updates = groups.map { g in
            .init(id: g.group, title: g.message.isEmpty ? g.group : g.message, platforms: g.platforms.map(platformName).joined(separator: " · "), runtime: g.runtimeVersion,
                  age: dashAgo(g.createdAt, now: t), latest: g.group == latest?.group)
        }
        if let latest { liveUpdate = (latest.message.isEmpty ? latest.group : latest.message, dashAgo(latest.createdAt, now: t)) }
        let rollback = ProductionUpdates.rollback(board.updates, channels: board.channelBranches)
        canRollBack = rollback != nil
        rollbackTo = rollback.flatMap { r in groups.first { $0.group == r.toGroup }?.message }
        if let insights = board.insights, insights.users > 0, let daily = model.app.data.active?.daily, daily > 0 {
            let pct = min(100, Double(insights.users) / Double(daily) * 100)
            adoption = (pct, "of daily users run it")
        }
        if board.easUpdatesState != .ok { shipNote = board.easUpdatesState.note ?? "EAS updates not read yet" }

        let main: Set<String> = ["main", "master", "production", "release"]
        let rows = (model.builds?.rowsAnyScope ?? []).filter { $0.source == .bitbucket }
        func pipeline(_ r: BuildRow) -> Pipeline {
            let st: DashStatus = r.state == .succeeded ? .ok : r.state == .failed ? .bad : r.state.isActive ? .run : .idle
            return .init(id: r.id, name: r.title, branch: r.branch ?? "–", dur: r.finishedAt.map { dashDuration($0 - r.startedAt) } ?? "running", age: dashAgo(r.startedAt, now: t), status: st)
        }
        // A pipeline cannot run for half a day (Bitbucket stops a step after at most a couple of hours): an
        // active row that old is a snapshot gone stale, not a run, so it is left out.
        pipelines = rows.filter { main.contains($0.branch ?? "") && !($0.state.isActive && t - $0.startedAt > 12 * 3600) }.prefix(6).map(pipeline)
        if let r = (model.prod?.snapshot.deploys ?? []).first {
            let parts = r.verdict?.parts.map(\.text) ?? []
            let word = DeployVerdictText.word(r.verdict, note: r.note)
            deploy = .init(id: r.service, name: "\(r.service) \(r.version.map(DeployVerdict.name) ?? "")", errors: parts.first { $0.hasPrefix("errors") }.map { String($0.dropFirst(7)) } ?? "–",
                           p95: parts.first { $0.hasPrefix("p95") }.map { String($0.dropFirst(4)) } ?? "–", verdict: word,
                           status: r.verdict?.state == .worse ? .bad : (word == "Healthy" ? .ok : .idle), age: r.changedAt.map { dashAgo($0, now: t) } ?? "")
            liveApi = (r.version.map(DeployVerdict.name) ?? "–", r.changedAt.map { dashAgo($0, now: t) } ?? "")
            liveApiRepo = r.service
        } else if let row = board.release.first(where: { $0.kind == .api && $0.tag != nil }) {
            // No Datadog service for it: the backend's production deployment from Bitbucket (the release check's marker).
            liveApi = (row.tag ?? "–", row.deployedAt.map { dashAgo($0, now: t) } ?? "")
            liveApiRepo = row.repo
        }
    }

    // MARK: App

    private mutating func fillApp(_ d: AppTabData, board: ReleaseBoardStore) {
        func k(_ n: Int) -> String { n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)" }
        if let a = d.active {
            daily = k(a.daily); weekly = k(a.weekly)
            dailyNote = "old \(k(a.dailyOld)) · new \(k(a.dailyNew))"; weeklyNote = "old \(k(a.weeklyOld)) · new \(k(a.weeklyNew))"
            comeBack = a.comeBack.map { String(format: "%.0f %%", $0) } ?? "–"; comeBackNote = "daily ÷ monthly · good above 20 %"
            if a.daily > 0 { newShare = "new app is \(Int(Double(a.dailyNew) / Double(a.daily) * 100)) % of daily users" }
        }
        crash = d.newAppCrashPercent.map { 100 - $0 }
        crashNote = crash == nil ? "Crash data comes from launches of a production update" : "from the live update's launches"
        noNewAppUsers = !d.versions.contains { $0.isNew && $0.users > 0 }
        for p in ["iOS", "Android"] { if let v = AppStats.onLatest(d.versions, platform: p, isNew: true) { onLatest.append((p, v)) } }
        let latests = ["iOS", "Android"].compactMap { AppStats.latest(d.versions, platform: $0, isNew: true) }
        latestLine = latests.isEmpty ? "" : "\(Set(latests).sorted().joined(separator: " · ")) is the latest in use"
        let usage = Dictionary(d.versions.map { ("\($0.platform)|\($0.version)", $0) }, uniquingKeysWith: { a, _ in a })
        for section in AppStats.buildSections(d.versions, keep: 3) {
            let platform = section.title.hasPrefix("iOS") ? "iOS" : "Android"
            let isNew = section.title.contains("new")
            for row in section.rows {
                let u = usage["\(platform)|\(row.label)"]
                let crashFree = u.map { String(format: "%.1f %%", $0.crashFree) } ?? "–"
                let warn = (u?.crashFree ?? 100) < 99.5
                versions.append(.init(id: "\(section.title)|\(row.label)", version: row.label, app: "\(platform) · \(isNew ? "new" : "old")", users: Int((row.share * 100).rounded()), crashFree: crashFree,
                                      state: row.tag == .old ? "Old" : warn ? "Watch" : "OK", status: row.tag == .old ? .idle : warn ? .warn : .ok))
            }
        }
        active = d.daily.enumerated().map { i, r in .init(id: i, day: UsageScanner.date(of: r.day) ?? Date(), old: Double(r.old) / 1000, new: Double(r.new) / 1000) }
        if let launch = d.speed.first(where: { $0.metric.lowercased().contains("launch") }) {
            startP50 = String(format: "%.1f s", launch.p50); startP90 = String(format: "%.1f s", launch.p90)
        }
        let routes = d.routes.sorted { $0.p90 > $1.p90 }
        slow = routes.prefix(3).map { .init(id: $0.route, name: $0.route, p90: $0.p90, status: $0.p90 > 1.5 ? .warn : .ok) }
        slowMore = max(0, routes.count - 3)
        if d.active == nil { appNote = d.posthog.note ?? "PostHog has not answered yet" }
    }

    // MARK: Release lens

    private mutating func fillRelease(board: ReleaseBoardStore) {
        flags = board.flagsProd.map { .init(id: $0.key, key: $0.key, pct: $0.active ? Double($0.percent) : 0) }
        if board.posthogState != .ok { releaseNote = board.posthogState.note ?? "PostHog flags not read yet" }
        changesTitle = "Changes since the last release"
        changeHeaders = ("Repo", "Ahead", "Last release", "Ships as", "Native files")
        changes = board.release.map { r in
            let ships: String
            switch r.verdict {
            case .noTag: ships = "No release tag"
            case .upToDate: ships = "Up to date"
            case .ota: ships = "OTA"
            case .storeBuild: ships = "New build"
            case .backend(let m): ships = m.isEmpty ? "API only" : "API · \(m.count) migrations"
            }
            return .init(id: r.repo, title: r.repo, num: "\(r.ahead) commits", ticket: r.tag ?? "–", ships: ships, flag: r.nativeFiles > 0 ? "\(r.nativeFiles)" : "none")
        }
        let eco = board.release.first { if case .storeBuild = $0.verdict { return true } else if case .ota = $0.verdict { return true } else { return false } }
        let api = board.release.first { if case .backend = $0.verdict { return true } else if case .upToDate = $0.verdict { return $0.kind == .api } else { return false } }
        if let eco, eco.ahead > 0 {
            let detail: String
            switch eco.verdict {
            case .storeBuild(let reasons, _, _): detail = "needs a new store build" + (reasons.first.map { " (\($0))" } ?? "")
            default: detail = "can ship as an OTA update"
            }
            mainVsProd = ("main is \(eco.ahead) commits ahead of prod", detail, api.map { "\($0.repo): " + ($0.ahead == 0 ? "up to date" : "\($0.ahead) ahead") } ?? "")
        }
    }

    // MARK: Work

    private mutating func fillWork(model: ReleaseBoardModel, board: ReleaseBoardStore, t: Double, now: Date) {
        let usage = model.snapshot.usage
        costToday = String(format: "$%.2f", usage.cost)
        tokensToday = usage.tokens >= 1_000_000 ? String(format: "%.1fM", Double(usage.tokens) / 1e6) : usage.tokens >= 1000 ? String(format: "%.0fk", Double(usage.tokens) / 1e3) : "\(usage.tokens)"
        added = usage.added; removed = usage.removed
        if let w = usage.weeklyPercent {
            let f = DateFormatter(); f.dateFormat = "EEE HH:mm"
            weeklyLimit = (w, (usage.weeklyResets.map { "resets \(f.string(from: Date(timeIntervalSince1970: $0))) · " } ?? "") + "alert at 90 %")
        }
        if let sessions = model.sessions {
            let snapshot = sessions.usage
            let today = UsageScanner.day(of: t)
            let days = (0..<14).map { UsageScanner.day(of: t - Double($0) * 86_400) }
            cost14 = days.reversed().map { snapshot.byDay[$0]?.cost ?? 0 }
            dayUse = days.enumerated().map { i, d in
                let lines = snapshot.lines[d]?.values.reduce(into: LineTally()) { $0.add($1) } ?? LineTally()
                let tokens = snapshot.byDay[d]?.total ?? 0
                return .init(id: d, day: i == 0 ? "Today" : i == 1 ? "Yesterday" : "\(i) days ago", cost: snapshot.byDay[d]?.cost ?? 0, tokens: String(format: "%.1fM", Double(tokens) / 1e6), added: lines.added, removed: lines.removed)
            }
            tokenSeries = ("Tokens per day", "last 14 days, all agents", days.reversed().map { String($0.suffix(5)) }, days.reversed().map { Double(snapshot.byDay[$0]?.total ?? 0) / 1e6 }, "M")
            let (sources, models) = snapshot.breakdown(sinceDay: today)
            let total = sources.map { $0.1.cost }.reduce(0, +)
            byTool = sources.sorted { $0.1.cost > $1.1.cost }.map { .init(id: $0.0, name: $0.0, cost: $0.1.cost, pct: total > 0 ? Int($0.1.cost / total * 100) : nil) }
            byModel = models.sorted { $0.1.cost > $1.1.cost }.map { .init(id: $0.0, name: modelName($0.0), cost: $0.1.cost, pct: nil) }
            repoLines = (snapshot.lines[today] ?? [:]).filter { $0.value.added + $0.value.removed > 0 }.map { .init(id: $0.key, repo: $0.key.isEmpty ? "Outside a repository" : URL(fileURLWithPath: $0.key).lastPathComponent, added: $0.value.added, removed: $0.value.removed) }.sorted { $0.added > $1.added }
            let live = sessions.sessions
            func name(_ s: SessionState) -> String { s.project }
            self.sessions = live.sorted { $0.updatedAt > $1.updatedAt }.map { s in
                let st: DashStatus = s.phase == .waiting ? .warn : s.phase == .idle ? .idle : .run
                let doing = s.phase == .waiting ? "Waiting: \(s.waitingFor ?? "for you")" : s.phase == .idle ? "Idle for \(dashDuration(t - s.updatedAt))" : (s.current?.name ?? "Working")
                let u = snapshot.sessions[s.id]
                return .init(id: s.id, repo: name(s), tool: s.entrypoint == "cursor" ? "Cursor" : "Claude Code", branch: "–", state: doing,
                             tokens: String(format: "%.1fM", Double(u?.total ?? 0) / 1e6), cost: u?.cost ?? 0, since: dashDuration(t - s.startedAt), status: st)
            }
            agents = live.filter { $0.phase != .idle }.sorted { ($0.phase == .waiting ? 0 : 1) < ($1.phase == .waiting ? 0 : 1) }.map { s in
                .init(id: s.id, repo: name(s), tool: s.entrypoint == "cursor" ? "Cursor" : "Claude Code",
                      state: s.phase == .waiting ? "Waiting: \(s.waitingFor ?? "for you") · \(dashDuration(t - (s.waitingSince ?? s.updatedAt)))" : "\(s.current?.name ?? "Working") · \(dashDuration(t - (s.turnStartedAt ?? s.startedAt)))",
                      status: s.phase == .waiting ? .warn : .run, jump: { Jump.to(s) })
            }
            let dayStart = Calendar.current.startOfDay(for: now).timeIntervalSince1970
            finished = live.filter { $0.phase == .idle && ($0.finishedAt ?? 0) >= dayStart }.sorted { ($0.finishedAt ?? 0) > ($1.finishedAt ?? 0) }.map { s in
                let u = snapshot.sessions[s.id]
                return .init(id: s.id, title: s.sessionTitle ?? s.firstPrompt.map { String($0.prefix(60)) } ?? s.project, repo: s.project, lines: String(format: "$%.2f", u?.cost ?? 0), ago: dashAgo(s.finishedAt ?? t, now: t), status: s.failure == nil ? .ok : .bad)
            }
        }
        // This Mac
        let free = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage).flatMap { $0 }
        let vpnOn = SetupWindowController.shared.vpn?.isOn ?? false
        mac = (free.map { String(format: "%.1f GB free", Double($0) / 1e9) } ?? "disk unknown", vpnOn ? "VPN on" : "VPN off", vpnOn,
               [model.builds?.health.bitbucket, model.builds?.health.eas].compactMap { $0 }.first)
        // Development: read-only facts
        dev.cluster = DevClusterReading.read(config: board.cluster, reachable: board.reachable, at: now)
        let devBranches: Set<String> = ["dev", "develop", "development"]
        let devRows = (model.builds?.rowsAnyScope ?? []).filter { $0.source == .bitbucket && devBranches.contains($0.branch ?? "") }
        dev.pipelineRows = devRows.prefix(6).map { r in
            .init(id: r.id, name: r.title, branch: r.branch ?? "–", dur: r.finishedAt.map { dashDuration($0 - r.startedAt) } ?? "running", age: dashAgo(r.startedAt, now: t), status: r.state == .succeeded ? .ok : r.state == .failed ? .bad : .run)
        }
        let passed = devRows.filter { $0.state == .succeeded }.count, running = devRows.filter { $0.state.isActive }.count
        dev.pipelines = (devRows.count, devRows.isEmpty ? "none on a dev branch" : "\(passed) passed" + (running > 0 ? " · \(running) running" : ""))
        if let last = devRows.first(where: { $0.state == .succeeded }) { dev.lastDeploy = (last.title, dashAgo(last.finishedAt ?? last.startedAt, now: t)) }
        let offInProd = board.flagsDev.filter { d in d.active && d.percent > 0 && (board.flagsProd.first { $0.key == d.key }.map { !$0.active || $0.percent == 0 } ?? true) }
        dev.flags = (offInProd.count, offInProd.isEmpty ? "none differ from prod" : "on in dev, off in prod")
    }
}

private extension ProdSnapshot.Access {
    var hint: String { "Datadog is not set up" }
}
