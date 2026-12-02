import Foundation

/// The made-up feed for `--release-board-preview` (the approved mockups' numbers). Variants through the
/// environment: `AINOTCH_PREVIEW_INCIDENT=1` (an alerting prod), `AINOTCH_PREVIEW_DEVOFF=1` (cluster off).
extension DashFeed {
    static func fixture(now: Date = Date()) -> DashFeed {
        let env = ProcessInfo.processInfo.environment
        let incident = env["AINOTCH_PREVIEW_INCIDENT"] == "1"
        let devOff = env["AINOTCH_PREVIEW_DEVOFF"] == "1"
        var f = DashFeed()
        f.fixture = true
        f.incident = incident

        func series(_ n: Int, base: Double, noise: Double, seed: UInt64, ramp: ((Int) -> Double)? = nil) -> [Reading] {
            var s = seed
            func rnd() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double((s >> 33) & 0xFFFF) / 65535.0 }
            return (0..<n).map { i in Reading(id: i, t: now.addingTimeInterval(Double(i - n) * 1800), v: max(0, base + (rnd() - 0.5) * noise + (ramp?(i) ?? 0))) }
        }
        let err = series(48, base: 0.4, noise: 0.18, seed: 3, ramp: incident ? { $0 > 37 ? Double($0 - 37) * 0.44 : 0 } : nil)
        let p95 = series(48, base: 205, noise: 36, seed: 7, ramp: incident ? { $0 > 37 ? Double($0 - 37) * 68 : 0 } : nil)
        let req = series(48, base: 1180, noise: 150, seed: 11)
        f.metrics = [
            .init(id: "5xx", label: "5xx rate", value: incident ? "4.8" : "0.4", unit: "%", data: err, limit: 2, limitLabel: "limit 2 %", domain: 0...6, bad: incident),
            .init(id: "p95", label: "p95", value: incident ? "940" : "212", unit: "ms", data: p95, limit: 400, limitLabel: "limit 400 ms", domain: 0...1100, bad: incident),
            .init(id: "req", label: "Requests", value: incident ? "1.1k" : "1.2k", unit: "/min", data: req, limit: nil, limitLabel: "", domain: 0...1500, bad: false, area: true),
        ]

        f.health = incident ? .bad : .ok
        f.healthWord = incident ? "Alerting" : "Healthy"
        f.monitorLine = incident ? "3 of 14 monitors not OK" : "14 of 14 monitors OK"
        f.healthDetail = incident ? "1 firing · 2 warning · oldest 18 min" : "No open alerts · last incident 6 days ago"
        f.alerts = incident ? [
            .init(id: "a1", name: "api-service 5xx rate above 2%", detail: "now 4.8% · firing 18 min", status: .bad),
            .init(id: "a2", name: "api-service p95 above 400 ms", detail: "now 940 ms · 14 min", status: .warn),
            .init(id: "a3", name: "Crash-free users below 99.5%", detail: "now 98.9% · 9 min", status: .warn)] : []
        f.resolved = [.init(id: "r1", name: "api-service p95 above 400 ms", detail: "9 h ago", status: .ok),
                      .init(id: "r2", name: "gateway 5xx rate above 2%", detail: "21 h ago", status: .ok)]
        f.slowest = "/v2/orders · 212 ms"
        f.timeline = incident ? [
            .init(id: "t1", symbol: "xmark.octagon.fill", text: "Alert: 5xx rate above 2%", ago: "3 min ago", status: .bad),
            .init(id: "t2", symbol: "exclamationmark.triangle.fill", text: "Alert: p95 above 400 ms", ago: "7 min ago", status: .warn),
            .init(id: "t3", symbol: "arrow.up.circle", text: "OTA published: contact picker v2", ago: "21 min ago", status: .idle),
            .init(id: "t4", symbol: "server.rack", text: "Deploy: api-service prod-7c2e19f", ago: "19 min ago", status: .idle),
            .init(id: "t5", symbol: "checkmark.circle.fill", text: "Resolved: p95 above 400 ms", ago: "9 h ago", status: .ok),
            .init(id: "t6", symbol: "arrow.up.circle", text: "OTA published: push sound fix", ago: "2 h ago", status: .idle)] : [
            .init(id: "t1", symbol: "server.rack", text: "Deploy: api-service prod-5d3a8f1 · OK", ago: "5 h ago", status: .idle),
            .init(id: "t2", symbol: "checkmark.circle.fill", text: "Resolved: p95 above 400 ms", ago: "9 h ago", status: .ok),
            .init(id: "t3", symbol: "arrow.up.circle", text: "OTA published: push sound fix", ago: "2 h ago", status: .idle),
            .init(id: "t4", symbol: "exclamationmark.triangle.fill", text: "Alert: p95 above 400 ms · 11 min", ago: "9 h ago", status: .warn),
            .init(id: "t5", symbol: "shippingbox", text: "Store: 1.8.1 (215) live", ago: "4 d ago", status: .idle),
            .init(id: "t6", symbol: "checkmark.circle.fill", text: "Resolved: gateway 5xx", ago: "21 h ago", status: .ok)]
        func mon(_ i: String, _ n: String, _ s: String, _ l: String, _ now: String, _ st: DashStatus = .ok, _ state: String = "OK") -> MonitorRow {
            .init(id: i, name: n, service: s, limit: l, now: now, status: st, state: state)
        }
        f.monitors = [
            mon("m1", "5xx rate above 2%", "api-service", "2 %", incident ? "4.8 %" : "0.4 %", incident ? .bad : .ok, incident ? "Firing" : "OK"),
            mon("m2", "p95 above 400 ms", "api-service", "400 ms", incident ? "940 ms" : "212 ms", incident ? .warn : .ok, incident ? "Warning" : "OK"),
            mon("m3", "Crash-free users below 99.5%", "app", "99.5 %", incident ? "98.9 %" : "99.9 %", incident ? .warn : .ok, incident ? "Warning" : "OK"),
            mon("m4", "5xx rate above 2%", "gateway", "2 %", "0.2 %"), mon("m5", "p95 above 600 ms", "gateway", "600 ms", "240 ms"),
            mon("m6", "Push delivery below 98%", "notify", "98 %", "99.4 %"), mon("m7", "Queue age above 2 min", "notify", "2 min", "8 s"),
            mon("m8", "Mongo connections above 80%", "database", "80 %", "41 %"), mon("m9", "Mongo replication lag above 5 s", "database", "5 s", "0.4 s"),
            mon("m10", "Pod restarts above 3 in 10 min", "cluster", "3", "0"), mon("m11", "Memory above 85%", "cluster", "85 %", "58 %"),
            mon("m12", "SMS send failures above 1%", "auth", "1 %", "0.1 %"), mon("m13", "Login errors above 3%", "auth", "3 %", "0.6 %"),
            mon("m14", "Image upload errors above 2%", "media", "2 %", "0.3 %")]
        f.cause = incident ? ("OTA update went out 3 min before the first alert",
                              "invites: contact picker v2 · 21 min ago · iOS and Android · 5xx started on /v2/orders") : nil
        f.mainVsProd = incident ? nil : ("main is 14 commits ahead of prod", "11 can ship as an OTA update · 3 need a new store build (expo-camera 17.0.1)", "api: up to date")

        f.liveStore = ("1.8.1 (215)", "4 d ago")
        f.liveUpdate = incident ? ("invites: contact picker v2", "21 min ago") : ("fix push sound on Android", "2 h ago")
        f.liveApi = incident ? ("prod-7c2e19f", "19 min ago") : ("prod-5d3a8f1", "5 h ago")
        f.adoption = incident ? (12, "of daily users run it so far · iOS and Android") : (71, "of daily users run it · iOS 74 % · Android 68 %")
        f.builds = [.init(id: "b1", platform: "iOS", version: "1.8.1 (215)", state: "Finished · submitted", status: .ok, age: "4 d ago", progress: nil),
                    .init(id: "b2", platform: "Android", version: "1.8.1 (215)", state: "Building · ~6 min left", status: .run, age: "now", progress: 0.35)]
        f.submissions = [.init(id: "s1", store: "App Store", version: "1.8.0", state: "Live", status: .ok),
                         .init(id: "s2", store: "Google Play", version: "1.8.0", state: "In review", status: .idle)]
        f.pipelines = [.init(id: "p1", name: "web-app #480", branch: "main", dur: "6 min", age: "1 h ago", status: .ok),
                       .init(id: "p2", name: "api-service #3524", branch: "main", dur: "9 min", age: "5 h ago", status: .ok)]
        f.deploy = incident ? .init(id: "d", name: "api-service prod-7c2e19f", errors: "0.4 → 4.8 %", p95: "190 → 940 ms", verdict: "Worse", status: .bad, age: "19 min ago")
                            : .init(id: "d", name: "api-service prod-5d3a8f1", errors: "0.4 → 0.4 %", p95: "180 → 184 ms", verdict: "Healthy", status: .ok, age: "5 h ago")
        func up(_ id: String, _ t: String, _ p: String, _ rt: String, _ age: String, _ latest: Bool) -> Update { .init(id: id, title: t, platforms: p, runtime: rt, age: age, latest: latest) }
        let base = [up("u1", "fix push sound on Android", "iOS · Android", "1.8.0", "2 h ago", !incident), up("u2", "invites: contact picker", "iOS · Android", "1.8.0", "1 d ago", false),
                    up("u3", "home banner copy", "iOS · Android", "1.8.0", "3 d ago", false), up("u4", "profile: phone formatting", "iOS · Android", "1.8.0", "6 d ago", false),
                    up("u5", "support: attachment preview", "iOS · Android", "1.8.0", "8 d ago", false), up("u6", "inbox: unread badge", "iOS · Android", "1.7.2", "9 d ago", false),
                    up("u7", "booking: slot picker", "iOS", "1.7.2", "11 d ago", false), up("u8", "comments: comment sheet", "iOS · Android", "1.7.2", "13 d ago", false)]
        f.updates = incident ? [up("u0", "invites: contact picker v2", "iOS · Android", "1.8.0", "21 min ago", true)] + base.dropLast() : base
        f.canRollBack = true
        f.rollbackTo = "fix push sound on Android"
        func run(_ i: String, _ p: String, _ v: String, _ d: String, _ a: String, _ s: DashStatus, _ st: String) -> BuildRun { .init(id: i, platform: p, version: v, profile: "production", duration: d, age: a, status: s, state: st) }
        f.buildHistory = [run("h1", "Android", "1.8.1 (215)", "~12 min", "now", .run, "Building"), run("h2", "iOS", "1.8.1 (215)", "14 min", "4 d ago", .ok, "Finished"),
                          run("h3", "Android", "1.8.0 (214)", "11 min", "12 d ago", .ok, "Finished"), run("h4", "iOS", "1.8.0 (214)", "15 min", "12 d ago", .ok, "Finished"),
                          run("h5", "Android", "1.7.2 (209)", "12 min", "26 d ago", .ok, "Finished"), run("h6", "iOS", "1.7.2 (209)", "13 min", "26 d ago", .bad, "Failed"),
                          run("h7", "iOS", "1.7.2 (208)", "14 min", "27 d ago", .ok, "Finished"), run("h8", "Android", "1.7.1 (205)", "11 min", "40 d ago", .ok, "Finished")]

        f.daily = "18.4k"; f.weekly = "41.2k"; f.comeBack = "38 %"
        f.dailyNote = "old 3.1k · new 15.3k"; f.weeklyNote = "old 8.0k · new 33.2k"; f.comeBackNote = "daily ÷ monthly · good above 20 %"
        f.crash = incident ? 98.9 : 99.9
        f.crashNote = incident ? "alert below 99.5 % · old app 99.3 %" : "old app 99.3 %"
        f.onLatest = [("iOS", 88), ("Android", 81)]
        f.latestLine = "1.8.1 (215) is the latest in both stores"
        func ver(_ v: String, _ a: String, _ u: Int, _ c: String, _ s: String, _ st: DashStatus) -> Version { .init(id: v, version: v, app: a, users: u, crashFree: c, state: s, status: st) }
        f.versions = [ver("1.8.1 (215)", "New app", 58, "99.9 %", "OK", .ok), ver("1.8.0 (214)", "New app", 26, "99.8 %", "OK", .ok), ver("1.7.2", "New app", 5, "99.1 %", "Watch", .warn),
                      ver("5.4.3", "Old app", 9, "99.3 %", "OK", .ok), ver("Other · 7 builds", "", 2, "–", "No data", .idle)]
        let cal = Calendar.current
        f.active = (0..<30).map { i in
            .init(id: i, day: cal.date(byAdding: .day, value: i - 29, to: now)!, old: max(2.6, 3.9 - Double(i) * 0.027 + (i % 5 == 0 ? 0.08 : 0)), new: 3.6 + Double(i) * 0.4 + (i % 7 == 0 ? -0.5 : 0))
        }
        f.newShare = "new app is 83 % of daily users"
        f.startP50 = "1.3 s"; f.startP90 = "2.9 s"
        f.slow = [.init(id: "s1", name: "Orders list", p90: 1.9, status: .warn), .init(id: "s2", name: "Bookings", p90: 1.4, status: .ok), .init(id: "s3", name: "Home", p90: 1.1, status: .ok)]
        f.slowMore = 4

        f.flags = [("app-calendar", 100), ("app-orders", 25), ("app-alerts", 0), ("app-search", 0), ("app-support", 100), ("app-comments", 100), ("app-booking", 100)]
            .map { .init(id: $0.0, key: $0.0, pct: $0.1) }
        f.changesTitle = "Changes since 1.8.1"
        f.changes = [("Orders: add order flow", "#71", "ENG-935", "New build", "app-orders"), ("Orders: edit and remove", "#73", "ENG-938", "New build", "app-orders"),
                     ("Search v2: results", "#69", "ENG-821", "New build", "app-search"), ("Alerts: confirm and send", "#39", "ENG-902", "New build", "app-alerts"),
                     ("Calendar: sync", "#3,521", "ENG-871", "API only", "none"), ("Support: attachment preview", "#66", "ENG-880", "OTA", "none"),
                     ("Inbox: unread badge", "#63", "ENG-860", "OTA", "none"), ("Home banner copy", "#72", "ENG-940", "OTA", "none"),
                     ("Profile: phone formatting", "#68", "ENG-915", "OTA", "none"), ("Booking: slot picker", "#64", "ENG-890", "OTA", "none"),
                     ("Comments: comment sheet", "#62", "ENG-884", "OTA", "app-comments"), ("Invites: contact picker v2", "#74", "ENG-944", "OTA", "none")]
            .map { .init(id: $0.1, title: $0.0, num: $0.1, ticket: $0.2, ships: $0.3, flag: $0.4) }

        f.agents = [.init(id: "g1", repo: "web-app", tool: "Claude Code", state: "Waiting for permission · 2 min", status: .warn),
                    .init(id: "g2", repo: "ai-notch", tool: "Claude Code", state: "Editing · 2 m 10 s", status: .run),
                    .init(id: "g3", repo: "api-service", tool: "Cursor", state: "Running tests · 41 s", status: .run)]
        f.sessions = [("web-app", "Claude Code", "feat/orders", "Waiting for permission: npm run verify", "4.1M", 9.80, "42 min", DashStatus.warn),
                      ("ai-notch", "Claude Code", "feat/dictation", "Editing Notch.swift", "2.3M", 5.10, "18 min", .run), ("api-service", "Cursor", "feat/messages-v2", "Running tests", "1.6M", 3.90, "9 min", .run),
                      ("web-app", "Codex", "feat/home", "Idle for 25 min", "0.9M", 2.20, "2 h", .idle), ("design-system", "Claude Code", "feat/component-review-sync", "Idle for 1 h", "0.7M", 1.60, "3 h", .idle),
                      ("profile.io", "Cursor", "main", "Idle for 2 h", "0.3M", 0.70, "5 h", .idle)]
            .enumerated().map { .init(id: "x\($0.offset)", repo: $0.element.0, tool: $0.element.1, branch: $0.element.2, state: $0.element.3, tokens: $0.element.4, cost: $0.element.5, since: $0.element.6, status: $0.element.7) }
        f.finished = [.init(id: "f1", title: "Orders: edit and remove", repo: "web-app", lines: "+212 −34 lines", ago: "1 h ago", status: .ok),
                      .init(id: "f2", title: "Notch: pet poses", repo: "ai-notch", lines: "+148 −12 lines", ago: "2 h ago", status: .ok),
                      .init(id: "f3", title: "Messages v2: thread list", repo: "api-service", lines: "+301 −58 lines", ago: "3 h ago", status: .ok)]
        f.costToday = "$41.80"; f.tokensToday = "38.4M"; f.added = 2140; f.removed = 610
        f.weeklyLimit = (62, "resets Thu 05:30 · alert at 90 %")
        f.cost14 = [22, 26, 24, 31, 28, 35, 38, 30, 34, 37, 33, 42, 36, 41.8]
        f.dayUse = f.cost14.reversed().enumerated().map { i, c in
            .init(id: "d\(i)", day: i == 0 ? "Today" : i == 1 ? "Yesterday" : "\(i) days ago", cost: c, tokens: String(format: "%.1fM", c * 0.92), added: Int(c * 51), removed: Int(c * 14))
        }
        f.byTool = [.init(id: "t1", name: "Claude Code", cost: 29.30, pct: 70), .init(id: "t2", name: "Codex", cost: 8.10, pct: 19), .init(id: "t3", name: "Cursor", cost: 4.40, pct: 11)]
        f.byModel = [.init(id: "m1", name: "Opus 5.5", cost: 31.20, pct: nil), .init(id: "m2", name: "Sonnet 5.5", cost: 7.90, pct: nil), .init(id: "m3", name: "GPT-5.5", cost: 2.70, pct: nil)]
        f.repoLines = [.init(id: "r1", repo: "web-app", added: 1310, removed: 380), .init(id: "r2", repo: "ai-notch", added: 520, removed: 140), .init(id: "r3", repo: "api-service", added: 310, removed: 90)]
        f.tokenSeries = ("Tokens per hour", "today, all agents", (8..<19).map { String(format: "%02d:00", $0) }, [0.4, 1.8, 3.1, 4.6, 3.9, 2.2, 3.4, 5.1, 4.2, 2.7, 3.6], "M")
        f.mac = ("6.9 GB free", "VPN off", false, "Bitbucket may be slow")

        f.dev.cluster = devOff ? DevClusterReading(word: .off, detail: "night shutdown · 6 h 12 m left") : DevClusterReading(word: .on, detail: "answers in 38 ms, off at 21:30 IST")
        f.dev.lastDeploy = ("dev-9f2c1a0", "30 min ago")
        f.dev.pipelines = (4, "3 passed · 1 running")
        f.dev.flags = (3, "on in dev, off in prod")
        f.dev.pipelineRows = Array(f.pipelines) + [.init(id: "dp3", name: "api-service #3523", branch: "dev", dur: "7 min", age: "2 h ago", status: .ok), .init(id: "dp4", name: "web-app #479", branch: "dev", dur: "–", age: "now", status: .run)]
        f.dev.deploys = [.init(id: "v1", name: "dev-9f2c1a0 · api-service", status: .ok, age: "30 min"), .init(id: "v2", name: "dev-71be4c2 · api-service", status: .ok, age: "4 h"),
                         .init(id: "v3", name: "dev OTA · orders v2", status: .ok, age: "6 h"), .init(id: "v4", name: "dev-0c88d3e · api-service", status: .bad, age: "1 d")]
        f.dev.p95 = p95
        f.prs = DashPRData.fixture()
        let release: [(String, String, DashStatus)] = [("a/71", "Ready", .ok), ("a/69", "Needs review", .warn), ("a/73", "Draft", .idle)]
        f.prsInRelease = release.compactMap { id, word, st in
            guard var r = f.prs.rows.first(where: { $0.id == id }) else { return nil }
            r.state = word; r.stateStatus = st
            return r
        }
        return f
    }
}
