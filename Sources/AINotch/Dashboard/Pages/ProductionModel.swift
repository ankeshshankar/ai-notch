import BoardCore
import DashCore
import Foundation

// What the Production page shows, from plain values: the live stores and the made-up states go through the same `make`,
// so the checks read the same rules as the page. A number that was not read is nil here and a dash on the page.

/// The one monitor list with the app's one count of it (`MonitorTally`): every number about monitors comes from here.
struct ProductionMonitors: Equatable {
    var list: [ProdMonitor]
    var tally: MonitorTally

    init(_ snapshot: ProdSnapshot) { list = snapshot.allMonitors; tally = snapshot.tally }

    var alert: Int { tally.alert }
    var warn: Int { tally.warn }
    var noData: Int { tally.noData }
    var total: Int { tally.total }
    var open: Int { tally.open }
    /// The search answers one page. The tally counts the rest as OK; this page says they were not read.
    var unread: Int { max(0, total - list.count) }
    var fine: Int { max(0, tally.ok - unread) }

    /// "All 52 monitors are fine.", "50 of 52 monitors are fine, 1 has no data."
    var words: String {
        if total == 0 { return "No monitor was found." }
        if unread > 0 { return "\(fine) of the \(list.count) monitors read are fine. \(unread) more were not read." }
        if fine == total { return total == 1 ? "The one monitor is fine." : "All \(total) monitors are fine." }
        let quiet = noData == 0 ? "" : noData == 1 ? ", 1 has no data" : ", \(noData) have no data"
        return "\(fine) of \(total) monitors are fine\(quiet)."
    }
}

/// The sign-in steps of the last 24 hours, each with the people who also did every step before it (`LaunchFunnel`).
struct ProductionSignIn: Equatable {
    struct Step: Identifiable, Equatable { var id: Int; var name: String; var people: Int; var share: Double; var lost: Int }
    var steps: [Step] = []
    /// Why there are no steps, when the read itself is not the reason.
    var problem: String?
    var source = DKSource.reading

    /// `events`: launch.json's steps. `people`: the counts as they were read, nil when they never were.
    init(events: [String], people: [Int]?, source: DKSource) {
        self.source = source
        guard !events.isEmpty else { problem = "launch.json names no sign-in steps."; self.source = .fresh; return }
        guard let people else { return }
        guard people.count == events.count else { self.source = .failed(reason: "The answer does not fit the steps in launch.json.", lastGood: nil); return }
        let counts = LaunchFunnel.ordered(people)
        guard let first = counts.first, first > 0 else { problem = "Nobody began to sign in."; return }
        steps = events.indices.map { i in
            Step(id: i, name: Self.name(events[i]), people: counts[i], share: Double(counts[i]) / Double(first), lost: i == 0 ? 0 : counts[i - 1] - counts[i])
        }
    }
    init(problem: String) { self.problem = problem; source = .fresh }

    /// The share of the first step's people who did the last one.
    var getIn: Double? { steps.count > 1 ? steps.last?.share : nil }

    /// A step's plain name from its event ("onboarding_code_submitted"); an event it does not know keeps its own words.
    static func name(_ event: String) -> String {
        let words = Set(event.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        func has(_ any: String...) -> Bool { any.contains(where: words.contains) }
        let done = has("submitted", "entered", "completed", "succeeded", "verified")
        if has("phone", "number", "mobile"), done { return "Sent their number" }
        if has("code", "otp"), done { return "Entered the code" }
        if has("session", "login", "signin"), has("completed", "succeeded", "success") { return "Got in" }
        if has("onboarding", "login", "signin"), has("opened", "viewed", "started", "shown") { return "Opened sign-in" }
        return ProductionState.sentence(event.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " "))
    }
}

/// The limit of the monitor that watches the chart's own number, in the chart's percent; nil when no monitor does. The
/// app's own amber mark is not an alert and never draws the line.
enum ProductionLimit {
    private static func parts(_ query: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: #"([A-Za-z0-9_.]+)\{([^}]*)\}"#)
        return pattern.matches(in: query, range: NSRange(query.startIndex..., in: query)).compactMap { m in
            guard let a = Range(m.range(at: 1), in: query), let b = Range(m.range(at: 2), in: query) else { return nil }
            let scope = query[b].lowercased().replacingOccurrences(of: " and ", with: ",").split(whereSeparator: { $0 == "," || $0 == " " }).sorted()
            return query[a].lowercased() + "{" + scope.joined(separator: ",") + "}"
        }
    }

    /// The query measures a part of something, times 100: its limit is a percent. The limit of a change, an anomaly or
    /// an outlier counts something else.
    private static func inPercent(_ query: String) -> Bool { !isOther(query) && query.contains("/") && query.range(of: #"(\*\s*100\b|\b100\s*\*)"#, options: .regularExpression) != nil }
    private static func isOther(_ query: String) -> Bool { query.range(of: #"\b(anomalies|outliers|forecast|change|pct_change)\s*\("#, options: .regularExpression) != nil }

    /// A monitor's limit as the page writes it: "0.8%" when its unit is known, else the bare number.
    static func words(_ m: ProdMonitor) -> String? { AlertHistory.limit(inQuery: m.query).map { inPercent(m.query) ? $0 + "%" : $0 } }

    static func percent(of queries: [String], monitors: [ProdMonitor]) -> Double? {
        let wanted = Set(queries.flatMap(parts))
        guard !wanted.isEmpty else { return nil }
        let limits = monitors.compactMap { m -> Double? in
            guard wanted.isSubset(of: Set(parts(m.query))), m.query.contains("/"), !isOther(m.query),
                  m.query.range(of: #">=?\s*-?[\d.]+\s*$"#, options: .regularExpression) != nil,
                  let limit = AlertHistory.limit(inQuery: m.query).flatMap(Double.init), limit > 0 else { return nil }
            return inPercent(m.query) ? limit : limit * 100
        }
        return limits.min()          // the first one to fire
    }
}

// MARK: The page

struct ProductionState: Equatable {
    enum Health: Equatable { case fine, look, bad, unknown }
    /// Something to look at now.
    struct Card: Identifiable, Equatable {
        enum Tone: Equatable { case bad, look }
        var id: String
        var tone: Tone
        var over: String
        var title: String
        var detail: String
        var open: String
        var url: URL?
        var release: URL?
    }
    struct Group: Identifiable, Equatable {
        var id: String { name }
        var name: String
        var monitors: [ProdMonitor]
        var tone: DKTone
        var word: String
    }
    struct Figure: Equatable { var value: String?; var minutes: Int; var help: String }
    struct Past: Identifiable, Equatable { var id: String; var title: String; var at: Double; var lasted: Double?; var url: URL? }
    struct Mark: Equatable { var at: Double; var label: String; var url: URL? }
    struct Chart: Equatable {
        var title: String
        var values: [Double] = []
        var unit = "%"
        var limit: Double?
        var marks: [Mark] = []
        var from: Double = 0, to: Double = 0
        /// Some parts of the range had no answer, so a bar's time is not known.
        var gaps = false
        var source: DKSource = .reading
    }
    struct Version: Identifiable, Equatable { var id: String; var name: String; var note: String; var share: Double; var people: Int; var crashFree: Double? }
    struct Usage: Equatable {
        var versions: [Version] = []
        var span = "last 24 hours"
        var week: Int?, month: Int?, comeBack: Double?
        var crashPercent: Double?
        var slow: [RouteSpeed] = []
        var days: [DailyActive] = []
        var people: DKSource = .reading
        var screens: DKSource = .reading
    }

    var now: Double
    var range: DashRange
    var monitors: DKSource
    var health: Health
    var title: String
    var detail: String
    var count: ProductionMonitors
    var cards: [Card]
    var snoozedUntil: Double?
    var needsSetup = false
    /// Each with the minutes it is of; a figure over the last 15 says so.
    var errors: Figure, reply: Figure
    var people: Int?
    var chart: Chart
    var signIn: ProductionSignIn
    var groups: [Group]
    var past: [Past]
    var pastSource: DKSource
    /// The timeline keeps the newest entries only; an older alert of the range may be missing.
    var pastCut = false
    var usage: Usage
    var last: Mark?
    var releasesKnown = false
    var query = ""

    /// Production is not set up: nothing here can be read.
    var isOff: Bool { if case .off = monitors { health == .unknown } else { false } }
    /// The alerts can be quieted for an hour whenever production is on, whatever the page speaks of.
    var canSnooze: Bool { !isOff && snoozedUntil == nil }

    static func rangeWords(_ r: DashRange) -> String {
        switch r { case .week: "last 7 days"; case .month: "last 30 days"; case .hour: "last hour"; case .sixHours: "last 6 hours"; case .day: "last 24 hours" }
    }
    /// The verdict's figure is over its own short window; the axis is over the range.
    var longest: Double? { past.compactMap(\.lasted).max() }

    // MARK: Making it

    struct Input {
        var snapshot = ProdSnapshot()
        var grey: String?
        var snoozedUntil: Double = 0
        /// The timeline inside the range: alerts, recoveries, incidents, deploys.
        var timeline: [ProdTimelineEntry] = []
        var page = ProdPageData()
        var pageRange = ProdRange.day
        /// The server's checks, judged once for every page (`LaunchStore.checks`), and their limits. Without launch.json
        /// there are none, and the monitors alone say how production is.
        var server: [LaunchCheck] = []
        var limits: LaunchConfig?
        /// The queries behind the chart, by label.
        var queries: [String: [String]] = [:]
        var updates: [EASUpdateGroup] = []
        var app = AppTabData()
        var appDays = 1
        var signIn = ProductionSignIn(problem: "Shown once Datadog is set up.")
        var range = DashRange.day
        var query = ""
        var now: Double = 0
    }

    @MainActor static func make(_ i: Input) -> ProductionState {
        let snap = i.snapshot, now = i.now
        let count = ProductionMonitors(snap)
        let source = monitorSource(i)
        let known = source == .fresh
        let words = i.query.trimmingCharacters(in: .whitespaces).lowercased()

        // Releases: Datadog's deploys and the app's live updates.
        let deploys = i.timeline.filter { $0.kind == .deploy }.map { Mark(at: $0.at, label: sentence($0.title), url: $0.url(site: snap.site, query: snap.monitorQuery)) }
        let updates = i.updates.filter { $0.createdAt <= now }.map { Mark(at: $0.createdAt, label: "App update for \($0.runtimeVersion)", url: nil) }
        let marks = (deploys + updates).sorted { $0.at < $1.at }

        let cards = known ? makeCards(i, count, marks) : []
        let server = LaunchCheck.server(i.server)
        let said = i.limits.flatMap { c in LaunchCheck.order(i.server).lazy.compactMap { LaunchChecks.sentence($0, c) }.first }.map { [$0] } ?? []
        var health = Health.unknown, title = "Production is not known", detail = i.grey ?? snap.problem?.text ?? "Datadog has not answered yet."
        if known {
            let quiet = count.words
            if count.alert > 0 || !snap.incidents.isEmpty || server == .bad {
                health = .bad; title = "Production has a problem"
                let open = [count.open == 0 ? nil : count.open == 1 ? "1 alert is open." : "\(count.open) alerts are open.",
                            snap.incidents.isEmpty ? nil : snap.incidents.count == 1 ? "1 incident is open." : "\(snap.incidents.count) incidents are open."]
                detail = (open.compactMap { $0 } + said + [quiet]).joined(separator: " ")
            } else if count.warn > 0 || server == .warn || !cards.isEmpty {
                health = .look; title = "Production needs a look"
                detail = ([count.warn == 0 ? nil : count.warn == 1 ? "1 warning is open." : "\(count.warn) warnings are open."].compactMap { $0 } + said + [quiet]).joined(separator: " ")
            } else if count.total == 0 {
                title = "Production is not known"; detail = "No monitor was found, so nothing watches production here."
            } else if count.fine == 0 {
                title = "Production is not known"; detail = "None of the \(count.total) monitors has data."
            } else if i.limits != nil, server == .grey {
                title = "Production is not known"; detail = "\(quiet) The server's errors and reply times are not read."
            } else {
                health = .fine; title = "Production is healthy"; detail = "Nothing to do. \(quiet)"
            }
        }

        if !known, server < .grey { health = server == .bad ? .bad : .look; title = server == .bad ? "Production has a problem" : "Production needs a look"; detail = (said + ["The monitors are not read."]).joined(separator: " ") }
        func figure(_ id: LaunchCheck.ID, _ what: String) -> Figure {
            let k = i.server.first { $0.id == id }, minutes = k?.minutes ?? i.limits?.api.windowMinutes ?? 60
            return Figure(value: k?.figure, minutes: minutes, help: k.map { "\(what). \($0.figure == nil ? "\($0.value). " : "")\($0.limit)." } ?? "\(what). Its limits come from launch.json.")
        }
        let appSource = Self.source(i.app.posthog, at: i.app.updatedAt, has: i.app.active != nil, now: now)

        return ProductionState(
            now: now, range: i.range, monitors: source, health: health, title: title, detail: detail, count: count, cards: cards,
            snoozedUntil: i.snoozedUntil > now ? i.snoozedUntil : nil, needsSetup: snap.access != .ok,
            errors: figure(.errors, "The share of requests that failed"), reply: figure(.slowest, "19 in 20 requests are answered faster than this"),
            people: Self.current(appSource) ? i.app.active?.daily : nil,
            chart: makeChart(i, marks), signIn: i.signIn,
            groups: source.hasData ? makeGroups(snap.allMonitors.filter { words.isEmpty || $0.name.lowercased().contains(words) }) : [],
            past: makePast(i, open: Set(snap.allMonitors.filter { AlertHistory.isOpen(status: $0.status) }.map { "m:\($0.id)" } + snap.incidents.map { "i:\($0.id)" }))
                .filter { words.isEmpty || $0.title.lowercased().contains(words) },
            pastSource: pastSource(i), pastCut: i.timeline.count >= ProdTimeline.showMost, usage: makeUsage(i, appSource), last: marks.last,
            releasesKnown: known && i.page.notes["events"] == nil && i.page.range == i.pageRange, query: words)
    }

    /// The number's plain name. "p95" is what 95 in 100 requests stay under, so it speaks for the slowest 5%.
    static func name(_ label: String) -> String {
        switch label.lowercased() {
        case "5xx", "errors", "5xx rate": "Server errors"
        case "p95": "Slowest 5%"
        case "p50", "median": "Typical reply"
        default: label
        }
    }
    static func sentence(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    // MARK: Sources

    @MainActor static func monitorSource(_ i: Input) -> DKSource {
        let s = i.snapshot
        switch s.access {
        case .ok: break
        case .notConfigured, .noKeys: return .off(reason: i.grey ?? "Not connected")
        case .signInAgain(let why), .rejected(let why): return .failed(reason: why, lastGood: s.monitorsAt > 0 ? s.monitorsAt : nil)
        }
        if s.monitorsAt == 0 { return s.problem.map { .failed(reason: $0.text, lastGood: nil) } ?? .reading }
        if i.now - s.monitorsAt >= ProdStore.staleAfter { return s.problem.map { .failed(reason: $0.text, lastGood: s.monitorsAt) } ?? .old(at: s.monitorsAt) }
        return .fresh
    }

    /// A figure on its own may be a little old, never one whose last read failed: beside it there is no room to say so.
    private static func current(_ s: DKSource) -> Bool { switch s { case .fresh, .old: true; default: false } }

    /// The app's figures are read every half hour in the background and every 5 minutes while the page shows.
    static func source(_ s: BoardSource, at: Double, has: Bool, now: Double) -> DKSource {
        switch s {
        case .needsKey: return .off(reason: "PostHog needs its read key in Setup.")
        case .failed(let why), .signInEnded(let why), .outdated(let why): return .failed(reason: why, lastGood: has && at > 0 ? at : nil)
        case .idle, .loading, .ok:
            guard has, at > 0 else { return s == .ok ? .failed(reason: "The answer had no numbers.", lastGood: nil) : .reading }
            return now - at > 45 * 60 ? .old(at: at) : .fresh
        }
    }

    @MainActor private static func pastSource(_ i: Input) -> DKSource {
        let monitors = monitorSource(i)
        guard i.snapshot.access == .ok else { return monitors }
        if let note = i.page.notes["alerts"] { return .failed(reason: note, lastGood: i.page.remoteAt > 0 ? i.page.remoteAt : nil) }
        guard i.page.range == i.pageRange, i.page.remoteAt > 0 else { return .reading }
        return i.now - i.page.remoteAt > 900 ? .old(at: i.page.remoteAt) : .fresh
    }

    // MARK: Parts

    private static func makeCards(_ i: Input, _ count: ProductionMonitors, _ marks: [Mark]) -> [Card] {
        let snap = i.snapshot, now = i.now
        func lately(_ at: Double?) -> String { at.map { " for \(AlertHistory.duration(now - $0))" } ?? "" }
        func after(_ at: Double?) -> (String, URL?) {
            guard let at, let m = marks.last(where: { $0.at <= at && at - $0.at <= 3600 }) else { return ("", nil) }
            return ("Started \(AlertHistory.duration(at - m.at)) after \(m.label) was released.", m.url)
        }
        var out = snap.incidents.map { n -> Card in
            let (words, release) = after(n.createdAt)
            return Card(id: "i\(n.id)", tone: .bad, over: "Production\(lately(n.createdAt))", title: n.title, detail: [n.severity.map { "Incident, \($0)." } ?? "Incident.", words].filter { !$0.isEmpty }.joined(separator: " "),
                        open: "Open the incident", url: DatadogConfig.incidentURL(site: snap.site, incident: n), release: release)
        }
        for status in ["Alert", "Warn"] {
            let some = count.list.filter { $0.status == status }.sorted { ($0.triggeredAt ?? 0) > ($1.triggeredAt ?? 0) }
            out += some.map { m in
                let (words, release) = after(m.triggeredAt), service = Self.service(m)
                return Card(id: "m\(m.id)", tone: status == "Alert" ? .bad : .look, over: "Production\(lately(m.triggeredAt))", title: m.name,
                            detail: [status == "Warn" ? "A warning, not an alert yet." : "", words, service.map { "Service: \($0)." } ?? "", ProductionLimit.words(m).map { "Limit \($0)." } ?? ""].filter { !$0.isEmpty }.joined(separator: " "),
                            open: "Open the alert", url: DatadogConfig.monitorURL(site: snap.site, id: m.id), release: release)
            }
        }
        out += snap.deploys.filter(\.isWorse).map { r in
            let v = r.verdict
            return Card(id: "d\(r.service)", tone: .look, over: "Release\(lately(r.changedAt))", title: "\(sentence(r.service)) is worse since its release",
                        detail: ([v?.headline] + (v?.parts.map { Optional($0.text) } ?? [])).compactMap { $0 }.joined(separator: ", ").replacingOccurrences(of: "p95", with: "slowest 5%"),
                        open: "Open the release", url: ProdTimelineEntry(kind: .deploy, at: r.at, title: "", key: "d:\(r.service):\(r.version ?? "")").url(site: snap.site, query: snap.monitorQuery))
        }
        out += snap.watchdog.map { s in
            Card(id: "w\(s.id)", tone: .look, over: "Found by Watchdog, \(dashAgo(s.at, now: now))", title: s.title, detail: s.service.map { "Service: \($0)." } ?? "",
                 open: "Open the story", url: s.hasStoryKey ? Watchdog.storyURL(site: snap.site, id: s.id) : DatadogConfig.monitorsListURL(site: snap.site, query: snap.monitorQuery))
        }
        return out
    }

    /// The service a monitor watches: its tag, else the one named in its query, else its team.
    static func service(_ m: ProdMonitor) -> String? {
        func tag(_ n: String) -> String? { m.tags.first { $0.hasPrefix(n + ":") }.map { String($0.dropFirst(n.count + 1)) }.flatMap { $0.isEmpty || $0 == "*" ? nil : $0 } }
        return tag("service") ?? DeployHidden.services(inQuery: m.query).first { !$0.contains("*") } ?? tag("team")
    }

    static func makeGroups(_ list: [ProdMonitor]) -> [Group] {
        let by = Dictionary(grouping: list) { m in service(m).map(RepoName.shown) ?? "Other" }
        func rank(_ m: ProdMonitor) -> Int { switch m.status { case "Alert": 0; case "Warn": 1; case "No Data": 2; default: 3 } }
        return by.map { name, own -> Group in
            let sorted = own.sorted { (rank($0), $0.name) < (rank($1), $1.name) }
            let alert = own.filter { $0.status == "Alert" }.count, warn = own.filter { $0.status == "Warn" }.count, quiet = own.filter { $0.status == "No Data" }.count
            let words = [alert == 0 ? nil : "\(alert) firing", warn == 0 ? nil : warn == 1 ? "1 warning" : "\(warn) warnings", quiet == 0 ? nil : "\(quiet) without data"].compactMap { $0 }
            return Group(name: name, monitors: sorted, tone: alert > 0 ? .failed : warn > 0 ? .waiting : quiet > 0 ? .idle : .done, word: words.isEmpty ? "all fine" : words.joined(separator: ", "))
        }.sorted { a, b in
            let x = rank(a.monitors[0]), y = rank(b.monitors[0])
            if x != y { return x < y }
            if (a.name == "Other") != (b.name == "Other") { return b.name == "Other" }
            return a.monitors.count != b.monitors.count ? a.monitors.count > b.monitors.count : a.name < b.name
        }
    }

    /// Alerts that are over. One still open is a card, not history; an alert whose end was not seen says so.
    private static func makePast(_ i: Input, open: Set<String>) -> [Past] {
        let asc = i.timeline.filter { [.alert, .warn, .recovered, .incidentOpened, .incidentResolved].contains($0.kind) }.sorted { $0.at < $1.at }
        var started: [String: ProdTimelineEntry] = [:], out: [Past] = []
        func add(_ e: ProdTimelineEntry, _ lasted: Double?) {
            out.append(Past(id: e.id, title: e.title, at: e.at, lasted: lasted, url: e.url(site: i.snapshot.site, query: i.snapshot.monitorQuery)))
        }
        for e in asc {
            switch e.kind {
            case .recovered, .incidentResolved:
                if let s = started.removeValue(forKey: e.key) { add(s, e.at - s.at) } else { add(e, nil) }
            default:
                if started[e.key] == nil { started[e.key] = e }      // a warning that turned into an alert is one
            }
        }
        for s in started.values where !open.contains(s.key) { add(s, nil) }
        return out.sorted { $0.at != $1.at ? $0.at > $1.at : $0.id < $1.id }
    }

    @MainActor private static func makeChart(_ i: Input, _ marks: [Mark]) -> Chart {
        let series = i.page.series.first { $0.unit == "%" } ?? i.page.series.first
        let fresh = i.page.range == i.pageRange && i.page.seriesAt > 0
        var chart = Chart(title: "\(series.map { name($0.label) } ?? "Server errors"), \(rangeWords(i.range))", from: i.now - i.pageRange.seconds, to: i.now)
        guard i.snapshot.access == .ok else { chart.source = monitorSource(i); return chart }
        let why = i.page.notes["series"] ?? series?.note
        guard fresh, let series, !series.values.isEmpty else {
            chart.source = why.map { .failed(reason: $0, lastGood: nil) } ?? (fresh ? .failed(reason: "Datadog sent no numbers for this time.", lastGood: nil) : .reading)
            return chart
        }
        chart.values = series.values; chart.unit = series.unit; chart.to = i.page.seriesAt; chart.from = i.page.seriesAt - i.pageRange.seconds
        chart.gaps = abs(Double(series.values.count) - i.pageRange.seconds * 1000 / Double(i.pageRange.intervalMs)) > 1.5
        chart.limit = series.unit == "%" ? ProductionLimit.percent(of: i.queries[series.label] ?? [], monitors: i.snapshot.allMonitors) : nil
        chart.marks = marks.filter { $0.at >= chart.from && $0.at <= chart.to }
        chart.source = why.map { .failed(reason: $0, lastGood: i.page.seriesAt) } ?? (i.now - i.page.seriesAt > 600 ? .old(at: i.page.seriesAt) : .fresh)
        return chart
    }

    private static func makeUsage(_ i: Input, _ source: DKSource) -> Usage {
        let d = i.app
        var u = Usage(week: d.active?.weekly, month: d.active?.monthly, comeBack: d.active?.comeBack, crashPercent: d.newAppCrashPercent,
                      slow: Array(d.routes.sorted { $0.p90 > $1.p90 }.prefix(5)), days: Array(d.daily.sorted { $0.day < $1.day }.suffix(max(7, i.appDays))), people: source,
                      screens: Self.source(d.observe, at: d.updatedAt, has: !d.routes.isEmpty, now: i.now))
        u.span = i.appDays == 1 ? "last 24 hours" : "last \(i.appDays) days"
        // One row for a version, both phones together.
        let used = Dictionary(grouping: d.versions.filter { $0.users > 0 }, by: \.version)
        let total = Double(d.versions.reduce(0) { $0 + $1.users })
        guard source.hasData, total > 0 else { return u }
        let newest = ["iOS", "Android"].compactMap { p in AppStats.latest(d.versions, platform: p).map { (p, $0) } }
        func note(_ v: String) -> String {
            let on = newest.filter { $0.1 == v }.map { $0.0 == "iOS" ? "iPhone" : $0.0 }
            return on.isEmpty ? "" : on.count == newest.count ? "Newest" : "Newest on \(on[0])"
        }
        func row(_ name: String, _ note: String, _ own: [VersionUsage]) -> Version {
            let people = own.reduce(0) { $0 + $1.users }, crashed = own.reduce(0) { $0 + $1.crashUsers }
            return Version(id: name, name: name, note: note, share: Double(people) / total, people: people, crashFree: people > 0 ? 100 * (1 - Double(crashed) / Double(people)) : nil)
        }
        let order = used.sorted { a, b in
            let x = !note(a.key).isEmpty, y = !note(b.key).isEmpty
            if x != y { return x }
            let p = a.value.reduce(0) { $0 + $1.users }, q = b.value.reduce(0) { $0 + $1.users }
            return p != q ? p > q : AppStats.newer(a.key, than: b.key)
        }
        let keep = order.count <= 4 ? order.count : 3
        u.versions = order.prefix(keep).map { row($0.key, note($0.key), $0.value) }
        let rest = order.dropFirst(keep)
        if !rest.isEmpty { u.versions.append(row("Other versions", "\(rest.count) of them", rest.flatMap(\.value))) }
        return u
    }

    /// "71%", "under 1%".
    static func percent(_ share: Double) -> String { share > 0 && share < 0.005 ? "under 1%" : "\(Int((share * 100).rounded()))%" }

    /// The top of the chart: a round number over the biggest bar. The alert line is drawn when it is within sight of the
    /// bars; far above them it would flatten every bar, so the chart says where it is instead.
    static func scale(_ values: [Double], limit: Double?) -> (top: Double, line: Bool) {
        let most = values.max() ?? 0
        let line = limit.map { $0 <= max(most * 4, 1) } ?? false
        let want = max(most, line ? (limit ?? 0) * 1.2 : 0, 0.1)
        let power = pow(10, floor(log10(want)))
        let top = [1.0, 2, 4, 5, 10].map { $0 * power }.first { $0 >= want * 0.999 } ?? want
        return (top, line)
    }
}
