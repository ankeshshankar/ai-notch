import NotchCore
import SwiftUI

/// `AINotch --dashboard-render agents-details <out.png>` and `production-numbers <out.png>`: the cards behind "All details"
/// on the Agents page and "All numbers" on the Production page, on made-up data.
@MainActor
enum DashCardsPicture {
    static func register() {
        DashRender.pages["agents-details"] = { _ in
            AnyView(HStack(alignment: .top, spacing: 30) {
                ChatFactsCard(name: "Booking payment fix", facts: facts(full: true)) { EmptyView() }.background(DK.popover)
                ChatFactsCard(name: "Door codes", facts: facts(full: false)) { EmptyView() }.background(DK.popover)
            }.padding(20))
        }
        DashRender.pages["production-numbers"] = { _ in AnyView(ProductionNumbers(prod: prod()).background(DK.popover).padding(20)) }
    }

    private static func facts(full: Bool) -> ChatFacts {
        let now = Date().timeIntervalSince1970
        var s = SessionState(id: "a1", cwd: "/work/acme-api", now: now - 2 * 3600)
        s.model = "claude-opus-4-7"; s.toolCount = 184
        guard full else {
            s.finishedAt = now - 1500; s.toolCount = 1
            return .make(.init(session: s, title: "Door codes", app: nil, now: now))
        }
        s.phase = .working; s.turnStartedAt = now - 540
        s.current = ToolNow(id: "t2", name: "Bash", server: nil, since: now - 130)
        s.lastTool = ToolNow(id: "t1", name: "mcp__figma__get_design", server: "figma", since: now - 190)
        s.lastTurnSeconds = 420; s.contextTokens = 156_000; s.contextWindow = 200_000; s.mcp = ["figma": 6, "linear": 2]
        s.todos = [TodoItem(content: "Find why the payment fails twice", status: .completed, activeForm: nil),
                   TodoItem(content: "Fix it and add a test", status: .inProgress, activeForm: "Fixing it and adding a test"),
                   TodoItem(content: "Run the payment tests", status: .pending, activeForm: nil)]
        var helper = AgentNow(id: "h1", type: "code-finder", startedAt: now - 200)
        helper.toolCount = 12
        s.agents = [helper]
        let git = SessionGit(branch: "fix/booking-payment", upstream: "origin/fix/booking-payment", ahead: 2, changed: 3, isRepo: true)
        var i = ChatFacts.Input(session: s, title: "Booking payment fix", app: "Cursor", now: now)
        i.usage = TokenTally(input: 42_000, output: 96_000, cacheWrite: 1_200_000, cacheRead: 18_400_000, cost: 14.2)
        i.helpers = TokenTally(input: 9000, output: 21_000, cacheWrite: 300_000, cacheRead: 2_100_000, cost: 2.6)
        i.live = LiveSpend(replies: ["r1": .init(time: now - 60, cost: 1.9)], lastReplyAt: now - 60, cacheTTL: 300)
        i.git = git
        i.work = SessionWork(dir: "/work/acme-api-payment", git: git, start: SessionGit(branch: "main", isRepo: true))
        i.ci = CIMark(state: .failed, source: .pipelines, name: "Pipeline #412", created: now - 900, at: now - 600, url: URL(string: "https://example.com/412")!)
        i.ship = .init(level: .ok, since: now - 300, what: "git push", alerting: nil)
        i.background = "1 shell, 1 server"
        return .make(i)
    }

    private static func prod() -> ProdStore {
        let now = Date().timeIntervalSince1970
        var snapshot = ProdSnapshot(access: .ok)
        snapshot.numbers = [ProdNumber(label: "errors", value: 0.4, unit: "%", amber: 1), ProdNumber(label: "p95", value: 640, unit: "ms", amber: 500), ProdNumber(label: "requests", value: 128, unit: "/s", amber: nil)]
        let new = VersionStats(hits: 9000, errors: 190, p95: 0.61, minutes: 12), old = VersionStats(hits: 8800, errors: 35, p95: 0.38, minutes: 12)
        snapshot.deploys = [DeployReport(service: "acme-api", at: now, version: "1.4.2", previous: "1.4.1", changedAt: now - 720, verdict: .make(version: "1.4.2", previous: "1.4.1", new: new, old: old),
                                         newErrors: [NewError(type: "TimeoutError", resource: "POST /bookings", count: 14)], deploys: [DeployEntry(version: "1.4.2", previous: "1.4.1", at: now - 720), DeployEntry(version: "1.4.1", previous: "1.4.0", at: now - 93_600)]),
                            DeployReport(service: "acme-worker", at: now, note: "no version tag on its traces")]
        snapshot.watchdog = [WatchdogStory(id: "w1", title: "Latency is higher on POST /bookings", service: "acme-api", at: now - 1900)]
        let prod = ProdStore(made: snapshot, snoozedFrom: nil, known: nil, now: now)
        func wave(_ base: Double, _ size: Double, _ last: Double) -> [Double] { 
            var out: [Double] = []
            for i in 0..<96 {
                let t = Double(i), slow: Double = size * sin(t / 6), fast: Double = size * 0.4 * sin(t / 2.3)
                out.append(base + slow + fast)
            }
            return out + [last]
        }
        prod.page.take(ProdPageData(range: prod.page.range, series: [ProdSeries(label: "errors", unit: "%", amber: 1, values: wave(0.3, 0.1, 0.4)), ProdSeries(label: "p95", unit: "ms", amber: 500, values: wave(380, 60, 640)),
                                                                     ProdSeries(label: "requests", unit: "/s", values: wave(110, 30, 128)), ProdSeries(label: "queue age", unit: "s", note: "needs timeseries_query")]))
        return prod
    }
}
