import Charts
import BoardCore
import SwiftUI
import BoardCore

// The Prod blocks. Every one shows production only; each reads the `DashFeed`, never a store.

private extension Text {
    func rowAge(_ width: CGFloat = 56) -> some View { foregroundStyle(.secondary).monospacedDigit().frame(width: width, alignment: .trailing) }
}

/// Asks for the production rollback. The confirm sheet is the board's own (`board.pending`); nothing
/// is sent from here.
@MainActor func askProductionRollback(_ board: ReleaseBoardStore) {
    guard let r = ProductionUpdates.rollback(board.updates, channels: board.channelBranches) else { return }
    board.ask(.rollback(r))
}

// MARK: Health, verdict

struct HealthBlock: View {
    let feed: DashFeed
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: feed.health.symbol).symbolRenderingMode(.hierarchical).font(.system(size: 40))
                .foregroundStyle(feed.health.color).contentTransition(.symbolEffect(.replace)).dashBounce(on: feed.healthWord)
            VStack(alignment: .leading, spacing: 2) {
                Text(feed.healthWord).font(.largeTitle.weight(.semibold)).contentTransition(.interpolate)
                Text(feed.monitorLine).font(.title3).monospacedDigit()
                if !feed.healthDetail.isEmpty { Text(feed.healthDetail).foregroundStyle(.secondary) }
                if let access = feed.access { Text(access).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .animation(.smooth(duration: 0.5), value: feed.healthWord)
    }
}

struct VerdictBlock: View {
    let feed: DashFeed
    @ObservedObject var board: ReleaseBoardStore
    var body: some View {
        if let cause = feed.cause {
            DashBlock("Likely cause") {
                VStack(alignment: .leading, spacing: 8) {
                    Label { Text(cause.title).font(.body.weight(.medium)) }
                        icon: { Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.yellow) }
                    Text(cause.detail).foregroundStyle(.secondary)
                    HStack {
                        if feed.canRollBack {
                            Button("Roll back…", systemImage: "arrow.uturn.backward", role: .destructive) { askProductionRollback(board) }
                                .help("Republish the previous update on channel production")
                        }
                    }.padding(.top, 2)
                }
            }
        } else if let m = feed.mainVsProd {
            DashBlock("Main vs prod") {
                VStack(alignment: .leading, spacing: 8) {
                    Label { Text(m.title).font(.body.weight(.medium)) }
                        icon: { Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.yellow) }
                    Text(m.detail).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        PaneLink(title: "See what ships", pane: .prodRelease)
                        Label(m.apiLine, systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    }.padding(.top, 2)
                }
            }
        }
    }
}

// MARK: Summaries (Prod > Overview)

struct AlertsSummary: View {
    let feed: DashFeed
    let chartHeight: CGFloat
    @EnvironmentObject private var state: DashboardState
    var body: some View {
        DashBlock("Alerts", detail: "last \(state.range.rawValue) · Datadog") { PaneLink(title: "Open Alerts", pane: .prodAlerts) } content: {
            VStack(alignment: .leading, spacing: 6) {
                if feed.alerts.isEmpty {
                    StatusLabel(.ok, "Nothing firing · \(feed.monitorLine)")
                } else {
                    DashRows(items: feed.alerts) { a in
                        HStack(alignment: .firstTextBaseline) { StatusLabel(a.status, a.name); Spacer(minLength: 8); Text(a.detail).foregroundStyle(.secondary).monospacedDigit() }
                    }
                }
                Divider()
                HStack { Text("Resolved in the range").foregroundStyle(.secondary); Spacer(); Text("\(feed.resolved.count)").monospacedDigit() }
                if let slowest = feed.slowest {
                    Divider()
                    HStack { Text("Slowest endpoint, p95").foregroundStyle(.secondary); Spacer(); Text(slowest).monospacedDigit() }
                }
                if let first = feed.metrics.first {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(first.label)").dashSub()
                        Spacer()
                        Text(first.value).font(.title2.weight(.semibold)).foregroundStyle(first.bad ? Color.red : Color.primary).dashNumeric(first.value)
                        Text(first.unit).foregroundStyle(.secondary)
                    }.monospacedDigit().padding(.top, 10)
                    AreaMetricChart(metric: first).frame(minHeight: 190, maxHeight: chartHeight)
                }
            }
        }
        .animation(.smooth, value: feed.healthWord)
    }
}

struct ShipSummary: View {
    let feed: DashFeed
    var extra = false
    var body: some View {
        DashBlock("Ship", detail: "what users run today") { PaneLink(title: "Open Ship", pane: .prodShip) } content: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Live update").dashSub()
                if let u = feed.liveUpdate {
                    HStack(alignment: .firstTextBaseline) {
                        Text(u.title).font(.body.weight(.medium)).lineLimit(2)
                        Spacer(minLength: 8)
                        Text(u.age).foregroundStyle(.secondary).monospacedDigit()
                    }
                } else { NoData(text: feed.shipNote ?? "No update published on production yet") }
                if let a = feed.adoption {
                    LabeledContent("Adoption") { PercentGauge(label: "Adoption", value: a.percent, width: 220) }
                        .help("Share of daily active users that already run this update")
                    Text(a.line).foregroundStyle(.secondary)
                }
                Text("Latest store build").dashSub().padding(.top, 10)
                if feed.builds.isEmpty { NoData(text: "No production build read") }
                DashRows(items: feed.builds) { b in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            StatusLabel(b.status, "\(b.platform) \(b.version)")
                            Spacer(minLength: 8)
                            Text(b.state).foregroundStyle(.secondary)
                            Text(b.age).rowAge()
                        }
                        if let p = b.progress { LinearBar(fraction: p).padding(.leading, 22) }
                    }
                }
                if extra {
                    Text("Recent updates").dashSub().padding(.top, 10)
                    DashRows(items: Array(feed.updates.prefix(4))) { u in
                        HStack { Text(u.title).lineLimit(1); Spacer(minLength: 8); Text(u.age).rowAge() }
                    }
                    MoreLink(count: feed.updates.count - 4, pane: .prodShip)
                    Text("Main pipelines").dashSub().padding(.top, 10)
                    DashRows(items: feed.pipelines) { p in
                        HStack { StatusLabel(p.status, p.name).lineLimit(1); Spacer(minLength: 8); Text(p.dur).foregroundStyle(.secondary).monospacedDigit(); Text(p.age).rowAge() }
                    }
                }
                if extra {
                    Text("Store submissions").dashSub().padding(.top, 10)
                    if feed.submissions.isEmpty { Text("None read").foregroundStyle(.secondary) }
                    DashRows(items: feed.submissions) { s in HStack { Text("\(s.store) \(s.version)"); Spacer(); StatusLabel(s.status, s.state) } }
                }
                Text("Production API").dashSub().padding(.top, 10)
                if let api = feed.liveApi {
                    HStack(alignment: .firstTextBaseline) {
                        if let repo = feed.liveApiRepo { Text(repo).foregroundStyle(.secondary) }
                        Text(api.version).font(.body.monospaced())
                        Spacer(minLength: 8)
                        if let d = feed.deploy { StatusLabel(d.status, d.verdict) }
                        Text(api.age).rowAge(72)
                    }
                } else { NoData(text: "No production deployment found") }
                if extra, let d = feed.deploy {
                    Text("errors \(d.errors) · p95 \(d.p95)").foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }
}

struct AppSummary: View {
    let feed: DashFeed
    let wide: Bool

    private var crashBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Crash-free users, new app").dashSub()
            if let c = feed.crash {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.1f", c)).font(.title.weight(.semibold)).foregroundStyle(c < 99.5 ? Color.yellow : Color.primary).dashNumeric(c)
                    Text("%").foregroundStyle(.secondary)
                }.monospacedDigit()
                Gauge(value: c, in: 98...100) { Text("Crash-free") } currentValueLabel: { EmptyView() } minimumValueLabel: { Text("98").font(.caption) } maximumValueLabel: { Text("100").font(.caption) }
                    .gaugeStyle(.accessoryLinear).tint(c < 99.5 ? Color.yellow : Color.green)
            } else { NoData(text: feed.liveUpdate == nil ? "No update published on production yet" : "No crash data yet") }
            Text(feed.crashNote).foregroundStyle(.secondary)
        }
    }
    private var versionBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("On the latest store version").dashSub()
            ForEach(feed.onLatest, id: \.name) { item in
                LabeledContent(item.name) { PercentGauge(label: item.name, value: item.value, width: 180) }
            }
            if feed.onLatest.isEmpty { NoData(text: feed.noNewAppUsers ? "No users on the new app yet" : "No version data yet") }
            Text(feed.latestLine).foregroundStyle(.secondary)
        }
    }
    private var usersBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Active users").dashSub()
            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 0) {
                GridRow {
                    stat("Daily", feed.daily); stat("Weekly", feed.weekly); stat("Come back", feed.comeBack)
                }
            }.monospacedDigit()
            Text(feed.newShare).foregroundStyle(.secondary)
        }
    }
    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) { Text(title).foregroundStyle(.secondary); Text(value).font(.title.weight(.semibold)).dashNumeric(value) }
    }
    private var chart: some View { ActiveUsersChart(feed: feed, height: wide ? 240 : nil) }

    var body: some View {
        DashBlock("App", detail: "\(AppBrand.current.lowercased) · last 30 days") { PaneLink(title: "Open App", pane: .prodApp) } content: {
            if wide {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 36) {
                        crashBlock.frame(maxWidth: .infinity, alignment: .topLeading)
                        versionBlock.frame(maxWidth: .infinity, alignment: .topLeading)
                        usersBlock.frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    chart
                }
            } else {
                VStack(alignment: .leading, spacing: 18) { crashBlock; versionBlock; usersBlock; chart }
            }
        }
    }
}

struct ActiveUsersChart: View {
    let feed: DashFeed
    var height: CGFloat?
    var body: some View {
        if feed.active.isEmpty {
            NoData(text: feed.appNote ?? "No active-user data")
        } else {
            Chart {
                ForEach(feed.active) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("Users", d.old)).foregroundStyle(by: .value("App", "Old app"))
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("Users", d.new)).foregroundStyle(by: .value("App", "New app"))
                }
            }
            .chartForegroundStyleScale(["Old app": Color.secondary.opacity(0.55), "New app": Color.accentColor])
            .chartLegend(position: .top, alignment: .trailing)
            .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .chartYAxis { AxisMarks(position: .leading) { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(dashAxisThousands(d)) } } } }
            .frame(minHeight: 150, maxHeight: height ?? .infinity)
            .accessibilityLabel("Active users per day, old and new app")
        }
    }
}

// MARK: Alerts pane

struct AlertsBlock: View {
    let feed: DashFeed
    var body: some View {
        DashBlock("Alerts", detail: "Datadog · production") {
            OpenInMenu(items: [("Datadog monitors", "https://app.datadoghq.com/monitors/manage")])
        } content: {
            AdaptiveColumns(minWidth: 300, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Open").dashSub()
                    if feed.alerts.isEmpty { StatusLabel(.ok, "Nothing firing · \(feed.monitorLine)").padding(.vertical, 2) }
                    DashRows(items: feed.alerts) { a in
                        HStack { StatusLabel(a.status, a.name); Spacer(); Text(a.detail).foregroundStyle(.secondary).monospacedDigit() }
                    }
                    Text("Resolved · \(feed.resolved.count)").dashSub().padding(.top, 4)
                    if feed.resolved.isEmpty { Text("None in this range").foregroundStyle(.secondary) }
                    DashRows(items: feed.resolved) { a in
                        HStack { StatusLabel(a.status, a.name); Spacer(); Text(a.detail).foregroundStyle(.secondary).monospacedDigit() }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Performance").dashSub()
                    if feed.metrics.isEmpty { NoData(text: "No metrics read") }
                    ForEach(feed.metrics) { MetricChart(metric: $0) }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Timeline").dashSub()
                    if feed.timeline.isEmpty { Text("Nothing in this range").foregroundStyle(.secondary) }
                    DashRows(items: feed.timeline) { t in
                        HStack {
                            Label { Text(t.text) } icon: { Image(systemName: t.symbol).symbolRenderingMode(.hierarchical).foregroundStyle(t.status.color) }
                            Spacer(); Text(t.ago).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            }
            Divider().padding(.vertical, 6)
            Text(feed.monitorsNote == nil ? "All monitors" : "Monitors not OK").dashSub()
            if let note = feed.monitorsNote { Text(note).foregroundStyle(.secondary) }
            if !feed.monitors.isEmpty {
                Table(feed.monitors) {
                    TableColumn("Monitor") { Text($0.name) }.width(min: 220, ideal: 320)
                    TableColumn("Service") { Text($0.service).foregroundStyle(.secondary) }.width(min: 90, ideal: 130)
                    TableColumn("Limit") { Text($0.limit).monospacedDigit().foregroundStyle(.secondary) }.width(min: 70, ideal: 90)
                    TableColumn("Now") { Text($0.now).monospacedDigit() }.width(min: 70, ideal: 90)
                    TableColumn("State") { StatusLabel($0.status, $0.state) }.width(min: 100, ideal: 120)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .frame(height: dashTableHeight(rows: feed.monitors.count))
            }
        }
    }
}

// MARK: Ship pane

struct ShipBlock: View {
    let feed: DashFeed
    @ObservedObject var board: ReleaseBoardStore

    var body: some View {
        DashBlock("Ship", detail: "production only · EAS and Bitbucket") {
            OpenInMenu(items: [("EAS", "https://expo.dev"), ("Bitbucket pipelines", "https://bitbucket.org")])
        } content: {
            AdaptiveColumns(minWidth: 360, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Builds and store").dashSub()
                    if feed.builds.isEmpty { NoData(text: "No production build read") }
                    DashRows(items: feed.builds) { b in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack { StatusLabel(b.status, "\(b.platform) \(b.version)"); Spacer(); Text(b.state).foregroundStyle(.secondary); Text(b.age).rowAge(64) }
                            if let p = b.progress { LinearBar(fraction: p).padding(.leading, 22) }
                        }
                    }
                    Text("Store submissions").dashSub().padding(.top, 6)
                    if feed.submissions.isEmpty { Text("None read").foregroundStyle(.secondary) }
                    DashRows(items: feed.submissions) { s in
                        HStack { Text("\(s.store) \(s.version)"); Spacer(); StatusLabel(s.status, s.state) }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Main pipelines and deploys").dashSub()
                    if feed.pipelines.isEmpty { Text("No main-branch pipeline read").foregroundStyle(.secondary) }
                    DashRows(items: feed.pipelines) { p in
                        HStack { StatusLabel(p.status, p.name).lineLimit(1); Spacer(); Text("\(p.branch) · \(p.dur)").foregroundStyle(.secondary); Text(p.age).rowAge(64) }
                    }
                    Text("Prod deploys").dashSub().padding(.top, 6)
                    if let d = feed.deploy {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack { StatusLabel(d.status, d.name); Spacer(); Text(d.verdict).font(.body.weight(.medium)) }
                            Text("errors \(d.errors) · p95 \(d.p95)").foregroundStyle(.secondary).monospacedDigit().padding(.leading, 22)
                        }
                    } else if let api = feed.liveApi {
                        HStack { StatusLabel(.ok, "\(feed.liveApiRepo ?? "API") \(api.version)").lineLimit(1); Spacer(minLength: 8); Text(api.age).rowAge(72) }
                    } else { Text("No production deployment found").foregroundStyle(.secondary) }
                }
            }
            Divider().padding(.vertical, 6)
            HStack { Text("Updates").dashSub(); Text("channel production").font(.subheadline.monospaced()).foregroundStyle(.tertiary) }
            if feed.updates.isEmpty {
                NoData(text: feed.shipNote ?? "No update published on production yet")
            } else {
                Table(feed.updates) {
                    TableColumn("Update") { u in
                        HStack(spacing: 6) { Text(u.title); if u.latest { Text("latest").font(.subheadline).foregroundStyle(.secondary) } }
                    }.width(min: 240, ideal: 340)
                    TableColumn("Platforms") { Text($0.platforms).foregroundStyle(.secondary) }.width(min: 110, ideal: 130)
                    TableColumn("Runtime") { Text($0.runtime).monospacedDigit().foregroundStyle(.secondary) }.width(min: 70, ideal: 80)
                    TableColumn("Age") { Text($0.age).foregroundStyle(.secondary).monospacedDigit() }.width(min: 80, ideal: 100)
                    TableColumn("") { u in
                        if u.latest && feed.canRollBack {
                            Button("Roll back…", systemImage: "arrow.uturn.backward") { askProductionRollback(board) }
                                .controlSize(.small).help("Republish the previous update on channel production")
                        }
                    }.width(min: 120, ideal: 130)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .frame(height: dashTableHeight(rows: feed.updates.count))
            }
            Divider().padding(.vertical, 6)
            Text("Build history").dashSub()
            if feed.buildHistory.isEmpty {
                Text("No production build read").foregroundStyle(.secondary)
            } else {
                Table(feed.buildHistory) {
                    TableColumn("Build") { Text("\($0.platform) \($0.version)") }.width(min: 220, ideal: 340)
                    TableColumn("Profile") { Text($0.profile).foregroundStyle(.secondary) }.width(min: 110, ideal: 130)
                    TableColumn("Took") { Text($0.duration).monospacedDigit().foregroundStyle(.secondary) }.width(min: 70, ideal: 80)
                    TableColumn("Age") { Text($0.age).monospacedDigit().foregroundStyle(.secondary) }.width(min: 80, ideal: 100)
                    TableColumn("State") { StatusLabel($0.status, $0.state) }.width(min: 120, ideal: 130)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .frame(height: dashTableHeight(rows: feed.buildHistory.count))
            }
        }
    }
}

// MARK: App pane

struct AppBlock: View {
    let feed: DashFeed
    var chartHeight: CGFloat = 300
    var body: some View {
        DashBlock("App", detail: "\(AppBrand.current.lowercased) · last 30 days · PostHog and EAS") {
            VStack(alignment: .leading, spacing: 18) {
                Grid(alignment: .leading, horizontalSpacing: 32, verticalSpacing: 2) {
                    GridRow {
                        stat("Daily active", feed.daily, feed.dailyNote)
                        stat("Weekly active", feed.weekly, feed.weeklyNote)
                        stat("Come back", feed.comeBack, feed.comeBackNote)
                        stat("Crash-free, new app", feed.crash.map { String(format: "%.1f %%", $0) } ?? "–", feed.crashNote)
                        stat("On latest version", feed.onLatest.isEmpty ? "–" : feed.onLatest.map { "\(Int($0.value)) %" }.joined(separator: " · "), feed.latestLine)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text("Active users").dashSub(); Spacer(); Text(feed.newShare).font(.subheadline).foregroundStyle(.secondary) }
                    ActiveUsersChart(feed: feed, height: chartHeight).frame(minHeight: chartHeight)
                }
                AdaptiveColumns(minWidth: 380, spacing: 28) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Versions").dashSub()
                        if feed.versions.isEmpty { Text("No version data yet").foregroundStyle(.secondary) } else {
                            Table(feed.versions) {
                                TableColumn("Version", value: \.version).width(min: 90, ideal: 100)
                                TableColumn("App", value: \.app).width(min: 90, ideal: 100)
                                TableColumn("Users") { Text("\($0.users) %").monospacedDigit() }.width(min: 50, ideal: 56)
                                TableColumn("Crash-free", value: \.crashFree).width(min: 76, ideal: 84)
                                TableColumn("State") { StatusLabel($0.status, $0.state) }.width(min: 96, ideal: 106)
                            }
                            .tableStyle(.inset(alternatesRowBackgrounds: true))
                            .frame(height: dashTableHeight(rows: feed.versions.count))
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Speed, new app").dashSub()
                        HStack(alignment: .firstTextBaseline, spacing: 24) {
                            VStack(alignment: .leading) { Text("Start p50").font(.subheadline).foregroundStyle(.secondary); Text(feed.startP50).font(.title.weight(.semibold)) }
                            VStack(alignment: .leading) { Text("Start p90").font(.subheadline).foregroundStyle(.secondary); Text(feed.startP90).font(.title.weight(.semibold)) }
                        }.monospacedDigit()
                        Text("Slowest screens, p90").font(.subheadline).foregroundStyle(.secondary).padding(.top, 4)
                        if feed.slow.isEmpty { Text("No screen data").foregroundStyle(.secondary) }
                        DashRows(items: feed.slow) { s in
                            HStack { StatusLabel(s.status, s.name); Spacer(); Text(String(format: "%.1f s", s.p90)).monospacedDigit() }
                        }
                        MoreLink(count: feed.slowMore)
                    }
                }
                if let note = feed.appNote { Text(note).foregroundStyle(.secondary) }
            }
        }
    }
    private func stat(_ title: String, _ value: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title.weight(.semibold)).dashNumeric(value)
            Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
    }
}

// MARK: Release lens pane

struct ReleaseBlock: View {
    let feed: DashFeed
    @EnvironmentObject private var state: DashboardState
    var body: some View {
        DashBlock("Release lens", detail: "what ships next \u{00B7} production release branch") {
            Button { state.pane = .workPullRequests } label: { Label("Open PRs", systemImage: "arrow.up.forward.app") }
                .help("Go to Pull requests")
        } content: {
            AdaptiveColumns(minWidth: 380, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text("Production flags").dashSub(); Text("PostHog prod").font(.subheadline).foregroundStyle(.tertiary) }
                    if feed.flags.isEmpty { Text("No flags read").foregroundStyle(.secondary) }
                    DashRows(items: feed.flags) { f in
                        HStack(spacing: 14) { Text(f.key).font(.body.monospaced()).frame(width: 250, alignment: .trailing); PercentGauge(label: "Rollout", value: f.pct, width: 150); Spacer(minLength: 0) }
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text("PRs into release").dashSub(); Text("target main").font(.subheadline).foregroundStyle(.tertiary) }
                    if feed.prsInRelease.isEmpty { Text("No open pull requests into the release branch").foregroundStyle(.secondary) } else {
                        Table(feed.prsInRelease) {
                            TableColumn("Pull request") { r in Button { PRReviewWindowController.shared.openPullRequest(id: r.id) } label: { Text(r.title).lineLimit(1) }.buttonStyle(.plain) }.width(min: 160, ideal: 240)
                            TableColumn("PR") { Text($0.num).foregroundStyle(.secondary).monospacedDigit() }.width(min: 44, ideal: 60)
                            TableColumn("Ticket") { Text($0.ticket).foregroundStyle(.secondary).monospacedDigit() }.width(min: 70, ideal: 90)
                            TableColumn("State") { StatusLabel($0.stateStatus, $0.state) }.width(min: 100, ideal: 130)
                        }
                        .tableStyle(.inset(alternatesRowBackgrounds: true))
                        .frame(height: dashTableHeight(rows: feed.prsInRelease.count))
                    }
                }
            }
            Divider().padding(.vertical, 6)
            HStack { Text(feed.changesTitle).dashSub(); Text("how each one reaches users").font(.subheadline).foregroundStyle(.tertiary) }
            if let note = feed.releaseNote { Text(note).foregroundStyle(.secondary) }
            if !feed.changes.isEmpty {
                Table(feed.changes) {
                    TableColumn(feed.changeHeaders.0) { Text($0.title) }.width(min: 220, ideal: 320)
                    TableColumn(feed.changeHeaders.1) { Text($0.num).foregroundStyle(.secondary).monospacedDigit() }.width(min: 56, ideal: 70)
                    TableColumn(feed.changeHeaders.2) { Text($0.ticket).foregroundStyle(.secondary).monospacedDigit() }.width(min: 80, ideal: 110)
                    TableColumn(feed.changeHeaders.3) { Text($0.ships) }.width(min: 90, ideal: 110)
                    TableColumn(feed.changeHeaders.4) { Text($0.flag).font(.body.monospaced()).foregroundStyle(.secondary) }.width(min: 120, ideal: 200)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .frame(height: dashTableHeight(rows: feed.changes.count))
            }
        }
    }
}
