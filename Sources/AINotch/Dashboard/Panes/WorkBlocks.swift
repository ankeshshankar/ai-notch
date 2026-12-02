import Charts
import SwiftUI

// The Work blocks. Prod and Dev never mix: `DevArea` is the one place dev shows, read only.

private extension Text {
    func rowAge(_ width: CGFloat = 56) -> some View { foregroundStyle(.secondary).monospacedDigit().frame(width: width, alignment: .trailing) }
}

func dashMoney(_ v: Double) -> String { v.formatted(.currency(code: "USD")) }

struct AgentsBlock: View {
    let feed: DashFeed
    var body: some View {
        DashBlock("Agents", detail: "\(feed.waitingCount) waiting · \(feed.runningCount) running") {
            if feed.agents.isEmpty { Text("No agent is running").foregroundStyle(.secondary) }
            DashRows(items: feed.agents) { a in
                HStack {
                    StatusLabel(a.status, a.repo).lineLimit(1)
                    Text(a.tool).foregroundStyle(.secondary)
                    Spacer()
                    Text(a.state).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    Button { a.jump?() } label: { Image(systemName: "arrow.up.forward.app") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).disabled(a.jump == nil)
                        .help("Jump to this session").accessibilityLabel("Jump to \(a.repo)")
                }
            }
        }
    }
}

struct FinishedBlock: View {
    let feed: DashFeed
    let n: Int
    var body: some View {
        DashBlock("Finished today", detail: "newest first") {
            if feed.finished.isEmpty { Text("Nothing finished yet today").foregroundStyle(.secondary) }
            DashRows(items: Array(feed.finished.prefix(n))) { f in
                VStack(alignment: .leading, spacing: 2) {
                    HStack { StatusLabel(f.status, f.title).lineLimit(1); Spacer(minLength: 12); Text(f.ago).foregroundStyle(.secondary).monospacedDigit() }
                    Text("\(f.repo) · \(f.lines)").foregroundStyle(.secondary).monospacedDigit().padding(.leading, 22)
                }
            }
            MoreLink(count: feed.finished.count - n, pane: .workAgents)
        }
    }
}

struct TokensChart: View {
    let feed: DashFeed
    let minH: CGFloat, maxH: CGFloat
    var body: some View {
        if let s = feed.tokenSeries, !s.values.isEmpty {
            DashBlock(s.title, detail: s.detail) {
                Chart {
                    ForEach(Array(s.values.enumerated()), id: \.offset) { i, v in
                        BarMark(x: .value("Slot", s.labels.indices.contains(i) ? s.labels[i] : "\(i)"), y: .value("Tokens", v))
                            .foregroundStyle(i == s.values.count - 1 ? Color.accentColor : Color.secondary.opacity(0.5)).cornerRadius(2)
                    }
                }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { _ in AxisGridLine(); AxisValueLabel() } }
                .chartYAxis { AxisMarks(position: .leading) { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text("\(dashAxisNumber(d))\(s.unit)") } } } }
                .frame(minHeight: minH, maxHeight: maxH)
                .accessibilityLabel(s.title)
            }
        }
    }
}

struct UsageBlock: View {
    let feed: DashFeed
    var standalone = false
    var breakdown = true
    var chartHeight: CGFloat = 100
    var linked = false

    @ViewBuilder private var cols: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("By tool").dashSub()
            DashRows(items: feed.byTool) { s in HStack { Text(s.name); Spacer(); Text(dashMoney(s.cost)).monospacedDigit(); Text(s.pct.map { "\($0) %" } ?? "").foregroundStyle(.secondary).monospacedDigit().frame(width: 44, alignment: .trailing) } }
        }
        VStack(alignment: .leading, spacing: 2) {
            Text("By model").dashSub()
            DashRows(items: feed.byModel) { s in HStack { Text(s.name); Spacer(); Text(dashMoney(s.cost)).monospacedDigit() } }
        }
        VStack(alignment: .leading, spacing: 2) {
            Text("AI-written lines by repo, today").dashSub()
            DashRows(items: Array(feed.repoLines.prefix(6))) { r in
                HStack(alignment: .firstTextBaseline) {
                    Text(r.repo).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 12)
                    Text("+\(r.added.formatted())").foregroundStyle(.green).monospacedDigit()
                    Text("\u{2212}\(r.removed.formatted())").foregroundStyle(.red).monospacedDigit().frame(width: 56, alignment: .trailing)
                }
            }
            MoreLink(count: feed.repoLines.count - 6)
        }
    }

    var body: some View {
        DashBlock("AI usage", detail: "today, all tools") {
            if linked { PaneLink(title: "Open Usage", pane: .workUsage) } else { Text("Last 14 days").font(.subheadline).foregroundStyle(.secondary) }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 28) {
                    VStack(alignment: .leading, spacing: 0) { Text("Cost today").font(.subheadline).foregroundStyle(.secondary); Text(feed.costToday).font(.largeTitle.weight(.semibold)).dashNumeric(feed.costToday) }
                    VStack(alignment: .leading, spacing: 0) { Text("Tokens").font(.subheadline).foregroundStyle(.secondary); Text(feed.tokensToday).font(.title2) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("AI-written lines").font(.subheadline).foregroundStyle(.secondary)
                        HStack(spacing: 8) { Text("+\(feed.added.formatted())").foregroundStyle(.green); Text("\u{2212}\(feed.removed.formatted())").foregroundStyle(.red) }.font(.title2)
                    }
                }.monospacedDigit()
                if let w = feed.weeklyLimit {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text("Weekly limit").foregroundStyle(.secondary); Spacer(); Text("\(Int(w.percent)) %").font(.body.weight(.semibold)); Text(w.line).foregroundStyle(.secondary) }.monospacedDigit()
                        LinearBar(fraction: w.percent / 100)
                            .help("Weekly limit: \(Int(w.percent)) % used")
                    }
                }
                if feed.cost14.isEmpty { NoData(text: "No cost history yet") } else {
                    Chart {
                        ForEach(Array(feed.cost14.enumerated()), id: \.offset) { i, v in
                            BarMark(x: .value("Day", i), y: .value("Cost", v)).foregroundStyle(i == feed.cost14.count - 1 ? Color.accentColor : Color.secondary.opacity(0.5)).cornerRadius(2)
                        }
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis { AxisMarks(position: .leading) { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text("$\(Int(d))") } } } }
                    .frame(minHeight: 100, maxHeight: chartHeight)
                    .accessibilityLabel("Cost per day, last 14 days")
                    HStack { Text(Calendar.current.date(byAdding: .day, value: 1 - feed.cost14.count, to: Date())?.formatted(.dateTime.day().month(.abbreviated)) ?? ""); Spacer(); Text("Today") }.font(.caption).foregroundStyle(.secondary)
                }
                if breakdown { AdaptiveColumns(minWidth: 250, spacing: 28) { cols } }
                if standalone {
                    Divider().padding(.vertical, 6)
                    Text("By day").dashSub()
                    if !feed.dayUse.isEmpty {
                        Table(feed.dayUse) {
                            TableColumn("Day") { Text($0.day) }.width(min: 130, ideal: 200)
                            TableColumn("Cost") { Text(dashMoney($0.cost)).monospacedDigit() }.width(min: 90, ideal: 120)
                            TableColumn("Tokens") { Text($0.tokens).monospacedDigit().foregroundStyle(.secondary) }.width(min: 90, ideal: 120)
                            TableColumn("Lines added") { Text("+\($0.added.formatted())").monospacedDigit().foregroundStyle(.green) }.width(min: 100, ideal: 130)
                            TableColumn("Lines removed") { Text("\u{2212}\($0.removed.formatted())").monospacedDigit().foregroundStyle(.red) }.width(min: 100, ideal: 130)
                        }
                        .tableStyle(.inset(alternatesRowBackgrounds: true))
                        .frame(height: dashTableHeight(rows: feed.dayUse.count))
                    }
                }
            }
        }
    }
}

struct MacRow: View {
    let feed: DashFeed
    var stacked = false
    var body: some View {
        let mac = feed.mac
        if stacked {
            VStack(alignment: .leading, spacing: 6) {
                Label("This Mac", systemImage: "laptopcomputer").font(.headline)
                Label(mac.disk, systemImage: "memorychip")
                Label(mac.vpn, systemImage: "lock.shield")
                if let w = mac.warning { StatusLabel(.warn, w) }
                Text("Shown in the notch only when something is wrong.").foregroundStyle(.secondary)
            }
        } else {
            LabeledContent {
                HStack(spacing: 18) {
                    Label(mac.disk, systemImage: "memorychip")
                    Label(mac.vpn, systemImage: "lock.shield")
                    if let w = mac.warning { StatusLabel(.warn, w) }
                }
            } label: { Label("This Mac", systemImage: "laptopcomputer").font(.headline) }
            .help("Shown in the notch only when something is wrong")
        }
    }
}

/// The only place dev shows: read only, a heading and facts, nothing to click.
struct DevArea: View {
    let feed: DashFeed
    var extra = false

    var body: some View {
        let dev = feed.dev
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Development").font(.headline)
                Text("not production · read only").font(.subheadline).foregroundStyle(.secondary)
            }
            AdaptiveColumns(minWidth: 200, spacing: 28) {
                fact("Cluster") {
                    clusterLabel(dev.cluster)
                    Text(dev.cluster.detail).foregroundStyle(.secondary).monospacedDigit()
                }
                fact("Last dev deploy") {
                    if let d = dev.lastDeploy { Text(d.name).font(.body.monospaced()); Text(d.age).foregroundStyle(.secondary).monospacedDigit() }
                    else { Text("None read").foregroundStyle(.secondary) }
                }
                fact("Pipelines") { Text("\(dev.pipelines.total)").monospacedDigit(); Text(dev.pipelines.line).foregroundStyle(.secondary).monospacedDigit() }
                fact("Flags") { Text("\(dev.flags.count)").monospacedDigit(); Text(dev.flags.line).foregroundStyle(.secondary) }
            }
            if extra {
                Text("Dev pipelines").dashSub().padding(.top, 8)
                if dev.pipelineRows.isEmpty { Text("None read").foregroundStyle(.secondary) }
                DashRows(items: Array(dev.pipelineRows.prefix(4))) { p in
                    HStack { StatusLabel(p.status, p.name).lineLimit(1); Spacer(minLength: 8); Text(p.dur).foregroundStyle(.secondary).monospacedDigit(); Text(p.age).rowAge() }
                }
                MoreLink(count: dev.pipelineRows.count - 4)
                Text("Recent dev deploys").dashSub().padding(.top, 8)
                if dev.deploys.isEmpty { Text("None read").foregroundStyle(.secondary) }
                DashRows(items: dev.deploys) { d in
                    HStack { StatusLabel(d.status, d.name); Spacer(minLength: 8); Text(d.age).foregroundStyle(.secondary).monospacedDigit() }
                }
                if !dev.p95.isEmpty {
                    Text("Dev API p95").dashSub().padding(.top, 8)
                    Chart(dev.p95) { r in
                        AreaMark(x: .value("Time", r.t), y: .value("p95 ms", r.v)).foregroundStyle(Color.accentColor.opacity(0.14)).interpolationMethod(.monotone)
                        LineMark(x: .value("Time", r.t), y: .value("p95 ms", r.v)).foregroundStyle(Color.accentColor).interpolationMethod(.monotone)
                    }
                    .chartYAxis { AxisMarks(position: .leading) { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Int.self) { Text("\(d) ms") } } } }
                    .frame(minHeight: 120, maxHeight: .infinity)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func clusterLabel(_ c: DevClusterReading) -> some View {
        switch c.word {
        case .on: Label("On", systemImage: "checkmark.circle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.green)
        case .off: Label("Off", systemImage: "moon.zzz.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.secondary)
        case .unknown: Label("Unknown", systemImage: "questionmark.circle").symbolRenderingMode(.hierarchical).foregroundStyle(.secondary)
        }
    }

    private func fact<V: View>(_ title: String, @ViewBuilder _ v: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(title).font(.subheadline).foregroundStyle(.secondary); v() }
    }
}

/// The pet in the Agents header, on the notch's black, in the pose of the overall agent state:
/// waiting on you waves, a failed agent alarms, a running one focuses, else it sleeps.
struct AgentsPetSlot: View {
    let feed: DashFeed
    var body: some View {
        PetView(pose: pose, size: 104)
            .frame(width: 148, height: 122)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityLabel("Pet")
    }
    private var pose: PetPose {
        PetPose.resolve(waiting: feed.waitingCount > 0, alarm: feed.agents.contains { $0.status == .bad },
                        celebrating: false, working: feed.runningCount > 0)
    }
}

struct AgentsHeader: View {
    let feed: DashFeed
    var body: some View {
        HStack(alignment: .center, spacing: 22) {
            AgentsPetSlot(feed: feed)
            VStack(alignment: .leading, spacing: 3) {
                Text(headline).font(.largeTitle.weight(.semibold))
                Text("\(feed.runningCount) running · \(feed.finished.count) finished today · \(feed.finished.filter { $0.status == .bad }.count) failed").font(.title3).monospacedDigit()
                if let w = feed.agents.first(where: { $0.status == .warn }) { Text("\(w.repo) · \(w.state)").foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
    }
    private var headline: String {
        let n = feed.waitingCount
        return n == 0 ? "No agent is waiting" : n == 1 ? "1 agent is waiting for you" : "\(n) agents are waiting for you"
    }
}

struct SessionsBlock: View {
    let feed: DashFeed
    var body: some View {
        DashBlock("Sessions", detail: "Claude Code, Cursor, Codex") {
            if feed.sessions.isEmpty { NoData(text: "No session yet today") } else {
                Table(feed.sessions) {
                    TableColumn("Agent") { StatusLabel($0.status, $0.repo) }.width(min: 150, ideal: 190)
                    TableColumn("Tool") { Text($0.tool).foregroundStyle(.secondary) }.width(min: 90, ideal: 110)
                    TableColumn("Branch") { Text($0.branch).font(.body.monospaced()).foregroundStyle(.secondary) }.width(min: 80, ideal: 130)
                    TableColumn("Doing") { Text($0.state) }.width(min: 200, ideal: 280)
                    TableColumn("Tokens") { Text($0.tokens).monospacedDigit() }.width(min: 60, ideal: 70)
                    TableColumn("Cost") { Text(dashMoney($0.cost)).monospacedDigit() }.width(min: 60, ideal: 70)
                    TableColumn("Since") { Text($0.since).foregroundStyle(.secondary).monospacedDigit() }.width(min: 60, ideal: 70)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .frame(height: dashTableHeight(rows: feed.sessions.count))
            }
        }
    }
}
