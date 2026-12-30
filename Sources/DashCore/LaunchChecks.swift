import Foundation

// The ten checks every page shows, in plain words: made once from the readings and launch.json's limits, so All checks,
// Production, Releases and Today cannot disagree. The lock-screen alerts are not made here: they follow the rows of
// LaunchRules, which judge the same figures over launch.json's own minutes only.

/// Why a check has no answer.
public enum LaunchGap: Sendable, Equatable {
    /// Nothing answered yet.
    case reading
    /// A key or a sign-in is missing: Setup is the cure.
    case setup
    case failed(String)

    /// What a source's own error text means.
    public static func of(_ error: String) -> LaunchGap {
        let t = error.lowercased()
        let missing = ["needs a sign-in", "sign in again", "not connected", "not set up", "no eas project", "key rejected", "refused the api key", "refused the sign-in", "application key lacks"]
        return missing.contains(where: t.contains) ? .setup : .failed(error)
    }

    func words(_ asked: String) -> String {
        switch self {
        case .reading: return "Not read yet"
        case .setup: return "Not read. \(asked) needs its key in Setup"
        case .failed(let why):
            let t = why.lowercased()
            if t.contains("rate limit") || t.contains("hourly cap") { return "Not read. \(asked) asked us to wait" }
            if t.contains("network") || t.contains("offline") { return "Not read. The network is off" }
            return "Not read. \(asked) did not answer"
        }
    }
}

public struct LaunchCheck: Identifiable, Sendable, Equatable {
    /// In the order they are shown inside one colour. The raw values are what launch-state.json keeps.
    public enum ID: String, CaseIterable, Sendable {
        case release, errors, slowest, traffic, appErrors, appStart, appReady, signIn, push, monitors
        public var name: String {
            switch self {
            case .release: "Release"
            case .errors: "Server errors"
            case .slowest: "Slowest 5%"
            case .traffic: "Requests"
            case .appErrors: "App errors"
            case .appStart: "App start"
            case .appReady: "Ready to use"
            case .signIn: "Sign-in"
            case .push: "Push messages"
            case .monitors: "Monitors"
            }
        }
        public var isPlural: Bool { [.errors, .traffic, .appErrors, .push, .monitors].contains(self) }
        public var isServer: Bool { [.errors, .slowest, .traffic].contains(self) }
        public var source: LaunchSource {
            switch self {
            case .release: .eas
            case .errors, .slowest, .traffic: .datadog
            case .appErrors, .appStart, .appReady: .observe
            case .signIn: .posthogNew
            case .push, .monitors: .monitors
            }
        }
    }
    public var id: ID
    public var hue: LHue
    /// The current value as a sentence without its full stop: "0.1% of requests failed".
    public var value: String
    /// Both limits, the period and the source: "Needs a look above 0.5%, a problem above 2%, last hour. Datadog".
    public var limit: String
    /// Set when there was no answer.
    public var gap: LaunchGap?
    /// A server figure alone ("0.1%") and the minutes it is of, for the Production page.
    public var figure: String?
    public var minutes: Int?
    public var name: String { id.name }

    /// "Datadog", "PostHog", "Expo": whose page its row opens.
    public var asked: String { Self.asked(id.source) }
    public static func asked(_ s: LaunchSource) -> String { switch s { case .posthogNew: "PostHog"; case .eas, .observe: "Expo"; default: "Datadog" } }

    /// Worst first, then the fixed order. A check that was not read stands above a fine one.
    public static func order(_ checks: [LaunchCheck]) -> [LaunchCheck] {
        let place = Dictionary(uniqueKeysWithValues: ID.allCases.enumerated().map { ($1, $0) })
        return checks.sorted { ($0.hue, place[$0.id]!) < ($1.hue, place[$1.id]!) }
    }
    public static func worst(_ checks: [LaunchCheck]) -> LHue? { checks.map(\.hue).min() }
}

/// What the checks are made of. A nil reading has its reason in `gaps`.
public struct LaunchCheckInput: Sendable {
    /// The server over launch.json's own minutes, and over the last 15.
    public var server: APIReading?, sudden: APIReading?
    public var app: NewAppReading?, people: NewAppReading?
    public var monitors: [MonitorLite]?, monitorTotal: Int?
    /// Nil when the builds were not read, or launch.json has no date to check a release against.
    public var release: (row: LaunchRow, title: String)?
    public var hasRelease = true
    public var gaps: [LaunchSource: LaunchGap] = [:]
    public init() {}
}

public enum LaunchChecks {
    /// The short window beside launch.json's hour: a sudden outage shows on the pages while the hour's average still
    /// hides it. It can only say "a problem", from launch.json's own problem limits and smallest number of requests.
    public static let suddenMinutes = 15

    public static func make(_ i: LaunchCheckInput, _ c: LaunchConfig) -> [LaunchCheck] {
        var out: [LaunchCheck] = []
        if i.hasRelease { out.append(release(i, c)) }
        out += server(i.server, sudden: i.sudden, gap: i.gaps[.datadog], c)
        out += app(i.app, gap: i.gaps[.observe], c)
        out.append(signIn(i.people, gap: i.gaps[.posthogNew], c))
        out += monitors(i, c)
        return LaunchCheck.order(out)
    }

    private static func missing(_ id: LaunchCheck.ID, _ gap: LaunchGap?, _ limit: String) -> LaunchCheck {
        let g = gap ?? .reading
        return LaunchCheck(id: id, hue: .grey, value: g.words(LaunchCheck.asked(id.source)), limit: limit, gap: g)
    }

    // MARK: The server

    /// Each figure: the worse of launch.json's minutes against both limits, and the last 15 against the problem limit only.
    public static func server(_ r: APIReading?, sudden: APIReading?, gap: LaunchGap?, _ c: LaunchConfig) -> [LaunchCheck] {
        let long = r.map { LaunchRules.server($0, c, minutes: c.api.windowMinutes) } ?? []
        let short = c.api.windowMinutes > suddenMinutes ? sudden.map { LaunchRules.server($0, c, minutes: suddenMinutes) } ?? [] : []
        return [(ServerFigure.Kind.errors, LaunchCheck.ID.errors), (.slowest, .slowest), (.traffic, .traffic)].map { kind, id in
            let mine = long.first { $0.kind == kind }
            if kind != .traffic, mine?.hue != .bad, let now = short.first(where: { $0.kind == kind }), now.hue == .bad { return check(id, now, c) }
            guard r != nil else { return missing(id, gap, limit(kind, c, minutes: c.api.windowMinutes)) }
            guard let mine else {
                return LaunchCheck(id: id, hue: .grey, value: kind == .traffic ? "No earlier week to compare with" : "No request was timed", limit: limit(kind, c, minutes: c.api.windowMinutes))
            }
            return check(id, mine, c)
        }
    }

    private static func check(_ id: LaunchCheck.ID, _ f: ServerFigure, _ c: LaunchConfig) -> LaunchCheck {
        var out = LaunchCheck(id: id, hue: f.hue, value: "", limit: limit(f.kind, c, minutes: f.minutes))
        guard f.judged else { out.hue = .grey; out.value = "Too few requests to judge"; return out }
        let n = number(f.kind, f.value)
        out.figure = n; out.minutes = f.minutes
        out.value = f.kind == .errors ? "\(n) of requests failed" : f.kind == .slowest ? "\(n) or more" : "\(n) of the same hour last week"
        if f.kind == .traffic, f.minutes != 60 { out.value = "\(n) of the same time last week" }
        return out
    }

    private static func limit(_ kind: ServerFigure.Kind, _ c: LaunchConfig, minutes: Int) -> String {
        let l = ServerFigure.limits(kind, c), look = number(kind, l.look), problem = number(kind, l.problem)
        // The short reading has the problem limit alone, so each limit names its own minutes.
        if minutes != c.api.windowMinutes { return "A problem above \(problem), \(period(minutes)). A look above \(look), \(period(c.api.windowMinutes)). Datadog" }
        return "Needs a look \(kind == .traffic ? "below" : "above") \(look), a problem \(kind == .traffic ? "below" : "above") \(problem), \(period(minutes)). Datadog"
    }
    private static func number(_ kind: ServerFigure.Kind, _ v: Double) -> String { kind == .slowest ? ms(v) : kind == .traffic ? "\(Int(v.rounded()))%" : percent(v) }

    /// A server check that is not fine, as Production says it: "3.1% of requests failed in the last 15 minutes, a problem above 2%."
    public static func sentence(_ k: LaunchCheck, _ c: LaunchConfig) -> String? {
        guard k.id.isServer, k.hue < .grey, let minutes = k.minutes else { return nil }
        let kind: ServerFigure.Kind = k.id == .errors ? .errors : k.id == .slowest ? .slowest : .traffic
        let l = ServerFigure.limits(kind, c), n = number(kind, k.hue == .bad ? l.problem : l.look)
        let start = k.id == .errors ? k.value + " in the \(period(minutes))" : k.id == .slowest ? "The slowest 5% took \(k.value) in the \(period(minutes))" : "Requests are at \(k.value)"
        return "\(start), \(k.hue == .bad ? "a problem" : "which needs a look") \(kind == .traffic ? "below" : "above") \(n)."
    }

    /// "last hour", "last 15 minutes", "last 2 hours".
    public static func period(_ minutes: Int) -> String { minutes == 60 ? "last hour" : "last \(span(minutes, long: true))" }
    /// "1 hour", "15 min": beside a figure's name.
    public static func span(_ minutes: Int, long: Bool = false) -> String {
        if minutes % 60 == 0 { return minutes == 60 ? "1 hour" : "\(minutes / 60) hours" }
        return "\(minutes) \(long ? "minutes" : "min")"
    }

    // MARK: The app

    private static func app(_ r: NewAppReading?, gap: LaunchGap?, _ c: LaunchConfig) -> [LaunchCheck] {
        let n = c.newApp, days = n.observeDays == 1 ? "last 24 hours" : "last \(n.observeDays) days"
        func limit(_ look: String, _ problem: String) -> String { "Needs a look above \(look), a problem above \(problem), \(days). Expo Observe" }
        let errors = limit(percent(n.errorUserAmberPct), percent(n.errorUserRedPct)), start = limit(seconds(n.coldP90AmberSec), seconds(n.coldP90RedSec)), ready = limit(seconds(n.ttiP90AmberSec), seconds(n.ttiP90RedSec))
        guard let r else { return [missing(.appErrors, gap, errors), missing(.appStart, gap, start), missing(.appReady, gap, ready)] }
        let nobody = r.observeEvents == 0
        func grey(_ id: LaunchCheck.ID, _ value: String, _ limit: String) -> LaunchCheck { LaunchCheck(id: id, hue: .grey, value: nobody ? "Nobody has used this version yet" : value, limit: limit) }

        var out: [LaunchCheck] = []
        let row = LaunchRules.newStability(r, c)
        if nobody || r.errorUsers == nil { out.append(grey(.appErrors, "The errors were not in Expo's answer", errors)) }
        else if row.hue == .grey { out.append(grey(.appErrors, "Too few people to judge (\(LaunchFormat.int(r.observeUsers)))", errors)) }
        else {
            let e = r.errorUsers ?? 0, share = r.observeUsers > 0 ? Double(e) / Double(r.observeUsers) * 100 : 0
            out.append(LaunchCheck(id: .appErrors, hue: row.hue, value: e == 0 ? "No errors (\(LaunchFormat.int(r.observeUsers)) people)" : "At least \(percent(share)) of people hit an error (\(LaunchFormat.int(e)) of \(LaunchFormat.int(r.observeUsers)))", limit: errors))
        }
        func speed(_ id: LaunchCheck.ID, _ hue: LHue?, _ value: Double?, _ limit: String, _ words: (String) -> String) -> LaunchCheck {
            guard !nobody, let hue, let value else { return grey(id, "No start was timed yet", limit) }
            if r.observeEvents < n.minEvents { return grey(id, "Too few starts to judge", limit) }
            return LaunchCheck(id: id, hue: hue, value: words(seconds(value)), limit: limit)
        }
        out.append(speed(.appStart, LaunchRules.coldStart(r, c), r.coldP90, start) { "9 in 10 starts take up to \($0)" })
        out.append(speed(.appReady, LaunchRules.ready(r, c), r.ttiP90, ready) { "9 in 10 starts are ready within \($0)" })
        return out
    }

    private static func signIn(_ r: NewAppReading?, gap: LaunchGap?, _ c: LaunchConfig) -> LaunchCheck {
        let limit = "Needs a look below \(percent(c.newApp.funnelAmberPct)), a problem below \(percent(c.newApp.funnelRedPct)), last 24 hours. PostHog"
        guard let r else { return missing(.signIn, gap, limit) }
        let counts = LaunchFunnel.ordered(r.funnel), first = counts.first ?? 0, last = counts.last ?? 0
        guard first > 0 else { return LaunchCheck(id: .signIn, hue: .grey, value: "Nobody began to sign in", limit: limit) }
        let of = "(\(LaunchFormat.int(last)) of \(LaunchFormat.int(first)) people)", hue = LaunchRules.funnel(r, c).hue
        if hue == .grey { return LaunchCheck(id: .signIn, hue: .grey, value: "Too few people to judge \(of)", limit: limit) }
        return LaunchCheck(id: .signIn, hue: hue, value: "\(Int((Double(last) / Double(first) * 100).rounded()))% get in \(of)", limit: limit)
    }

    // MARK: Monitors, push and the release

    private static func monitors(_ i: LaunchCheckInput, _ c: LaunchConfig) -> [LaunchCheck] {
        let pushLimit = "Follows the push monitor. Datadog", limit = "An alert is a problem, a warning needs a look. Datadog"
        guard let list = i.monitors else { return [missing(.push, i.gaps[.monitors], pushLimit), missing(.monitors, i.gaps[.monitors], limit)] }
        let push = LaunchRules.push(list, c), row = LaunchRules.monitors(list, total: i.monitorTotal, c), tally = MonitorTally(statuses: list.map(\.status), total: i.monitorTotal)
        // A push monitor without data has not said that sending works.
        let quiet = push.hue == .ok && !list.contains { $0.name.localizedCaseInsensitiveContains(c.monitors.pushMatch) && $0.status == "OK" }
        let words = quiet ? "The push monitor has no data" : push.hue == .grey ? "No monitor follows push messages"
            : (push.hue == .ok ? "Sending works" : push.hue == .warn ? "The push monitor has a warning" : "The push monitor has an alert") + ". Delivery is not measured"
        // The search answers one page: the rest were not read, so they are not called fine.
        let unread = max(0, tally.total - list.count), fine = max(0, tally.ok - unread)
        let rest = (tally.noData == 0 ? "" : ", \(tally.noData) \(tally.noData == 1 ? "has" : "have") no data") + (unread == 0 ? "" : ", \(unread) not read")
        let value: String
        if tally.total == 0 { value = "No monitor was found" }
        else if tally.open > 0 {
            let worst = list.first { $0.status == "Alert" } ?? list.first { $0.status == "Warn" }
            let open = [tally.alert == 0 ? nil : "\(tally.alert) \(tally.alert == 1 ? "alert" : "alerts")", tally.warn == 0 ? nil : "\(tally.warn) \(tally.warn == 1 ? "warning" : "warnings")"].compactMap { $0 }.joined(separator: " and ")
            value = "\(open) in \(tally.total) monitors" + rest + (worst.map { ": \($0.name)" } ?? "")
        }
        else if fine == tally.total { value = tally.total == 1 ? "The one monitor is fine" : "All \(tally.total) monitors are fine" }
        else { value = "\(fine) of \(tally.total) monitors are fine" + rest }
        return [LaunchCheck(id: .push, hue: quiet ? .grey : push.hue, value: words, limit: pushLimit),
                LaunchCheck(id: .monitors, hue: row.hue == .ok && fine == 0 ? .grey : row.hue, value: value, limit: limit)]
    }

    private static func release(_ i: LaunchCheckInput, _ c: LaunchConfig) -> LaunchCheck {
        let limit = "Needs both phone builds and both store uploads. Expo"
        guard let r = i.release else { return missing(.release, i.gaps[.eas], limit) }
        var words = r.title.hasSuffix(".") ? String(r.title.dropLast()) : r.title
        // Built and sent, and still open: the build is not known to hold the commit launch.json asks for.
        if r.row.hue != .ok, words.hasSuffix("sent to both stores") { words += ", but \(c.buildCommit) is not found in it" }
        return LaunchCheck(id: .release, hue: r.row.hue, value: words, limit: limit)
    }

    // MARK: Numbers

    /// Two decimals at most and no idle zeros: "0.1%", "0.54%", "2%", "24%".
    public static func percent(_ v: Double) -> String { v > 0 && v < 0.01 ? "Under 0.01%" : "\(trim(v, v < 10 ? 2 : 0))%" }
    public static func seconds(_ s: Double) -> String { "\(trim(s, 2)) s" }
    static func ms(_ v: Double) -> String { v < 999.5 ? "\(Int(v.rounded())) ms" : seconds(v / 1000) }
    private static func trim(_ v: Double, _ places: Int) -> String {
        var t = String(format: "%.\(places)f", v)
        if t.contains(".") { while t.hasSuffix("0") { t.removeLast() }; if t.hasSuffix(".") { t.removeLast() } }
        return t
    }
}

// MARK: - The verdict

/// All the checks in one sentence, and what to look at.
public struct LaunchCheckVerdict: Sendable, Equatable {
    public var hue: LHue
    public var title: String, detail: String
    /// The check to open: the first that failed.
    public var first: LaunchCheck?

    public init(hue: LHue, title: String, detail: String, first: LaunchCheck? = nil) { self.hue = hue; self.title = title; self.detail = detail; self.first = first }

    /// `clock`: a time as the page writes it.
    public static func make(_ checks: [LaunchCheck], changes: [LaunchChange] = [], since: Double = 0, clock: (Double) -> String = { _ in "" }) -> LaunchCheckVerdict {
        let all = LaunchCheck.order(checks), n = all.count
        func named(_ h: LHue) -> [LaunchCheck] { all.filter { $0.hue == h } }
        let bad = named(.bad), warn = named(.warn), grey = named(.grey), fine = named(.ok).count
        func names(_ c: [LaunchCheck]) -> (text: String, many: Bool) {
            let w = c.enumerated().map { $0.offset == 0 ? $0.element.name : $0.element.name.lowercasedFirst }
            return (w.count < 2 ? w.first ?? "" : w.dropLast().joined(separator: ", ") + " and " + w.last!, w.count > 1 || c.first?.id.isPlural == true)
        }
        // Not read is not the same as read with too little to judge.
        let unknown = grey.allSatisfy { $0.gap != nil } ? "not read" : "not known"
        guard n > 0, !grey.allSatisfy({ $0.gap == .reading }) || grey.count < n else { return LaunchCheckVerdict(hue: .grey, title: "Reading the checks.", detail: "The first answers are on their way.") }
        let hue = all[0].hue
        let title: String
        switch hue {
        case .bad: let l = names(bad); title = bad.count > 3 ? "\(bad.count) of \(n) checks have a problem." : "\(l.text) \(l.many ? "have" : "has") a problem."
        case .warn: let l = names(warn); title = warn.count > 3 ? "\(warn.count) of \(n) checks need a look." : "\(l.text) \(l.many ? "need" : "needs") a look."
        case .grey: title = grey.count == n ? "No check could be read." : "No problem found, but \(grey.count) of \(n) checks \(grey.count == 1 ? "is" : "are") \(unknown)."
        case .ok: title = n == 1 ? "The one check is fine." : "All \(n) checks are fine."
        }
        var rest: [String] = []
        if hue == .bad, !warn.isEmpty { rest.append("\(warn.count) \(warn.count == 1 ? "needs" : "need") a look") }
        if hue < .grey, !grey.isEmpty { rest.append("\(grey.count) \(grey.count == 1 ? "is" : "are") \(unknown)") }
        var detail: [String] = []
        if hue < .grey, let fact = related(all.filter { $0.hue == hue }, changes, after: clock(since)) { detail.append(fact) }
        if hue == .ok { detail.append("Nothing to do.") }
        else if rest.isEmpty { if fine > 0 { detail.append(fine == 1 ? "The other check is fine." : "The other \(fine) checks are fine.") } }
        else { detail.append((fine == 0 ? rest : ["\(fine) \(fine == 1 ? "is" : "are") fine"] + rest).joined(separator: ", ") + ".") }
        return LaunchCheckVerdict(hue: hue, title: title, detail: detail.joined(separator: " "), first: hue < .grey ? all[0] : nil)
    }

    /// Something that changed since the last look and may bear on it, told as a fact, never as the cause.
    private static func related(_ checks: [LaunchCheck], _ changes: [LaunchChange], after time: String) -> String? {
        let app: Set<LaunchCheck.ID> = [.appErrors, .appStart, .appReady, .signIn]
        guard !time.isEmpty else { return nil }
        let flags = changes.filter { $0.kind == .flag }, builds = changes.filter { $0.kind == .build }
        if checks.contains(where: { app.contains($0.id) || $0.id.isServer }), !flags.isEmpty {
            return flags.count == 1 ? "\(flags[0].text) after \(time)." : "\(flags.count) flags changed after \(time)."
        }
        if checks.contains(where: { app.contains($0.id) }), !builds.isEmpty { return builds.count == 1 ? "A new app build came after \(time)." : "\(builds.count) new app builds came after \(time)." }
        return nil
    }
}
