import BoardCore
import DashCore
import Foundation
import NotchCore

// What the Today page shows, as plain values: TodayModel reads the stores into a `TodaySnapshot`, the views draw it.
// Times are absolute (seconds since 1970), so the page counts minutes from its own clock and a snapshot that did not
// change is never drawn again.

// MARK: A chat's own word

/// What a chat's present state says about its day. The lanes come from the day's history (`SessionStore.dayHistory`);
/// this covers a chat the history does not know yet, and the moment by which the state file is ahead of it.
enum SessionHistory {
    /// Its present or last request, which is all a SessionState knows. No step has a name but the one going on.
    static func request(_ s: SessionState) -> DayRequest? {
        if s.phase != .idle {
            let start = s.turnStartedAt ?? s.startedAt
            let wait = s.phase == .waiting ? max(start, s.waitingSince ?? s.updatedAt) : nil
            var steps = [DayStep]()
            if let now = s.current, wait == nil, now.since > start {
                steps.append(DayStep(id: "before", phrase: nil, start: start, end: now.since))
                steps.append(DayStep(id: "now", phrase: TodayWords.step(s), start: now.since))
            } else { steps.append(DayStep(id: "now", phrase: wait == nil ? TodayWords.step(s) : nil, start: start, end: wait)) }
            return DayRequest(id: "live-\(s.id)", title: "This request", start: start, steps: steps, waits: wait.map { [DayWait(start: $0, reason: s.waitingFor)] } ?? [])
        }
        guard let end = s.isFailed ? s.failedAt ?? s.finishedAt : s.finishedAt else { return nil }
        let start = min(end, s.lastTurnSeconds.map { end - $0 } ?? s.turnStartedAt ?? end)
        return DayRequest(id: "last-\(s.id)", title: "Last request", start: start, end: end, outcome: s.isFailed ? .failed : .finished,
                          steps: [DayStep(id: "all", phrase: nil, start: start, end: end)])
    }

    /// A chat's stored requests with its live state laid over them: the state file is ahead of the history by a moment.
    static func overlay(_ stored: [DayRequest], _ s: SessionState) -> [DayRequest] {
        guard let live = request(s) else { return stored }
        guard var last = stored.last else { return [live] }
        var out = stored
        if s.phase == .idle {
            // The history has not closed what the state file says is over.
            if last.end == nil, let end = live.end, end >= last.start {
                last.end = end; last.outcome = live.outcome
                for i in last.steps.indices where last.steps[i].end == nil { last.steps[i].end = end }
                for i in last.waits.indices where last.waits[i].end == nil { last.waits[i].end = end }
                out[out.count - 1] = last
            }
            return out
        }
        if last.end != nil { return live.start >= (last.end ?? 0) - 1 ? out + [live] : out }
        if s.phase == .waiting, !last.waits.contains(where: { $0.end == nil }) {
            last.waits.append(DayWait(start: max(last.start, s.waitingSince ?? s.updatedAt), reason: s.waitingFor))
        } else if s.phase == .working {
            for i in last.waits.indices where last.waits[i].end == nil { last.waits[i].end = max(last.waits[i].start, s.updatedAt) }
        }
        out[out.count - 1] = last
        return out
    }
}

// MARK: Words

enum TodayWords {
    /// Why a chat waits, where it cannot be answered from here.
    static func reason(_ r: String?) -> String? {
        switch r {
        case nil, "": nil
        case "permission": "It asks for permission in its own window."
        case let r?: r.prefix(1).uppercased() + r.dropFirst()
        }
    }
    /// "4 min", "7 h 10 min", "9 days".
    static func length(_ seconds: Double) -> String {
        let m = Int(max(0, seconds) / 60)
        if m < 1 { return "under 1 min" }
        if m < 60 { return "\(m) min" }
        if m < 48 * 60 { return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min" }
        return "\(m / 1440) days"
    }
    static func ago(_ seconds: Double) -> String { seconds < 60 ? "just now" : length(seconds) + " ago" }

    static func clock(_ t: Double) -> String { ClockTime.at(t) }
    static func span(_ from: Double, _ to: Double?) -> String { ClockTime.span(from, to) }

    /// What a chat does now: its own to-do line, else the tool in plain words. Nil when nothing plain is known.
    static func step(_ s: SessionState) -> String? {
        if let doing = s.todos?.first(where: { $0.status == .inProgress })?.activeForm, !doing.isEmpty { return doing }
        guard let tool = s.current else { return nil }
        if tool.server != nil { return nil }
        switch tool.name {
        case "Bash", "BashOutput": return "Running a command"
        case "Read", "NotebookRead": return "Reading a file"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Changing a file"
        case "Grep", "Glob", "LS": return "Searching the code"
        case "WebSearch", "WebFetch": return "Searching the web"
        case "Task", "Agent": return "Waiting on a helper"
        default: return nil
        }
    }

    /// "feat/parcel-reminders" is "Parcel reminders".
    static func branch(_ branch: String) -> String? {
        let tail = branch.split(separator: "/").last.map(String.init) ?? branch
        let words = tail.split(whereSeparator: { "-_".contains($0) }).joined(separator: " ")
        guard !words.isEmpty, !["main", "master", "develop", "dev", "stage", "release"].contains(words.lowercased()) else { return nil }
        return words.prefix(1).uppercased() + words.dropFirst()
    }
    static func work(_ r: BuildRow) -> String { r.source == .eas ? r.title : r.branch.flatMap(branch) ?? r.muteName }

    /// Two words for what failed.
    static func failed(step: String?, isBuild: Bool) -> String {
        let s = (step ?? "").lowercased()
        func has(_ words: String...) -> Bool { words.contains { s.contains($0) } }
        if isBuild { return "Build failed" }
        if has("test", "jest", "e2e") { return "Tests failed" }
        if has("deploy", "release", "publish", "migrat") { return "Deploy failed" }
        if has("build", "bundle", "docker") { return "Build failed" }
        if has("lint", "check", "type", "format") { return "Checks failed" }
        return "Pipeline failed"
    }
}

// MARK: What needs me

struct TodayAlert: Equatable {
    var title: String
    var since: Double?
    /// "It began at 3:31, 3 min after the 3:28 release."
    var line: String
    /// Open alerts besides this one.
    var others: Int
    var url: URL?
    var release: URL?
}

struct TodayFailure: Equatable {
    var id: String
    var name: String
    /// "Tests failed"
    var title: String
    var line: String?
    var at: Double
    var url: URL?
    var source: LinkSource = .bitbucket
    /// The chat of the same work that an error stopped: this one item stands for both.
    var stopped: String?
    /// Its chat can take the failure, or has it; nil: not offered. The same rule as in the notch.
    var handOver: HandOver?
    /// The chat that gets it, and the failure's own mark.
    var session: String?
    var mark = ""
}

enum TodayNeed: Identifiable, Equatable {
    case production(TodayAlert)
    /// A prompt that can be answered here.
    /// `more`: prompts of the same agent that come after it; an agent is one item, whatever it asks.
    /// `helper`: the agent of the chat that asks, when it is not the chat itself.
    case ask(ApprovalCenter.Pending, chat: String, plain: String?, more: Int = 0, helper: String? = nil)
    /// A chat that waits, with no prompt to answer from here.
    case chat(session: String, name: String, reason: String?, since: Double)
    /// An agent that is quiet with nothing running.
    case stuck(AgentStop)
    /// A reminder whose time is up.
    case reminder(DueReminder)
    case failure(TodayFailure)
    /// An agent an error stopped.
    case stopped(session: String, name: String, why: String, at: Double)

    var id: String {
        switch self {
        case .production: "production"
        case .ask(let p, _, _, _, _): "ask:\(p.id)"
        case .chat(let s, _, _, let since): "chat:\(s):\(Int(since))"
        case .stuck(let s): s.id
        case .reminder(let due): due.id
        case .failure(let f): "fail:\(f.id):\(Int(f.at))"
        case .stopped(let s, _, _, let at): "stop:\(s):\(Int(at))"
        }
    }
    var tone: DKTone { switch self { case .ask, .chat, .reminder: .waiting; default: .failed } }
    var symbol: String? { switch self { case .stuck: "clock.fill"; case .reminder: "bell.fill"; default: nil } }

    static func == (a: TodayNeed, b: TodayNeed) -> Bool {
        switch (a, b) {
        case (.production(let x), .production(let y)): x == y
        case (.ask(let x, let n, let p, let i, let h), .ask(let y, let m, let q, let j, let k)): x == y && n == m && p == q && i == j && h == k
        case (.stuck(let x), .stuck(let y)): x == y
        case (.reminder(let x), .reminder(let y)): x == y
        case (.chat(let a1, let a2, let a3, let a4), .chat(let b1, let b2, let b3, let b4)): a1 == b1 && a2 == b2 && a3 == b3 && a4 == b4
        case (.failure(let x), .failure(let y)): x == y
        case (.stopped(let a1, let a2, let a3, let a4), .stopped(let b1, let b2, let b3, let b4)): a1 == b1 && a2 == b2 && a3 == b3 && a4 == b4
        default: false
        }
    }
}

// MARK: Rows

struct TodayRow: Identifiable, Equatable { var id: String; var title: String; var detail: String; var since: Double?; var url: URL? }

struct TodayLane: Identifiable, Equatable {
    var id: String
    var name: String
    var repository: String?
    var tone: DKTone
    /// What it does, when plain words are known.
    var step: String?
    /// When it began to wait, finished or failed.
    var since: Double?
    var chatStart: Double
    /// A live chat: a click can go to it.
    var isOpen: Bool
    var requests: [DayRequest]
    var isComplete = true
    /// Its agents that ask you or look stuck; `quietSince`: the chat itself does.
    var asks = 0, stuck = 0, quietSince: Double?
    /// The automatic runs that count for it: it started them, itself or through another run.
    var runs = 0

    /// The mark before the name: amber for a question, red for one that looks stuck.
    var mark: (tone: DKTone, symbol: String?) {
        if tone == .waiting || asks > 0 { return (.waiting, nil) }
        return stuck > 0 || quietSince != nil ? (.failed, "clock.fill") : (tone, nil)
    }
    /// "1 question, 1 looks stuck". Nil when none does.
    private func stops(now: Double) -> [String]? {
        if let quietSince, asks == 0 { return ["Looks stuck, quiet for \(TodayWords.length(now - quietSince))", "Looks stuck"] }
        guard asks + stuck > 0 else { return nil }
        let ask = asks == 0 ? nil : "\(asks) question\(asks == 1 ? "" : "s")", still = stuck == 0 ? nil : "\(stuck) look\(stuck == 1 ? "s" : "") stuck"
        return [[ask, still].compactMap { $0 }.joined(separator: ", ")] + [ask, still].compactMap { $0 }
    }
    /// The lane with what its agents need now, which the day's history does not know.
    func with(asking: Set<String?>, stuck stops: [AgentStop]) -> TodayLane {
        var l = self
        guard tone == .working || tone == .waiting else { return l }
        l.asks = asking.count
        l.stuck = stops.filter { $0.agent != nil }.count
        l.quietSince = stops.first { $0.agent == nil }?.since
        return l
    }

    /// "Waiting for you, 4 min", "Finished 1 min ago"; the shorter form stands in when that does not fit.
    func state(now: Double) -> [String] {
        if let stops = stops(now: now), tone == .working || stuck > 0 { return stops }
        switch tone {
        case .waiting: return since.map { ["Waiting for you, \(TodayWords.length(now - $0))", "Waiting for you"] } ?? ["Waiting for you"]
        case .working: return [step ?? "Working"]
        case .done: return since.map { ["Finished \(TodayWords.ago(now - $0))", "Finished"] } ?? ["Finished"]
        case .failed: return since.map { ["Stopped by an error, \(TodayWords.ago(now - $0))", "Stopped by an error"] } ?? ["Stopped by an error"]
        case .idle: return since.map { ["Stopped \(TodayWords.ago(now - $0))", "Stopped"] } ?? ["Stopped"]
        }
    }
    /// The last request's length, then the whole chat's.
    func length(request: Bool, now: Double) -> String { let s = seconds(request: request, now: now); return s < 60 ? "< 1 min" : TodayWords.length(s) }
    private func seconds(request: Bool, now: Double) -> Double {
        guard request else { return (tone == .working || tone == .waiting ? now : requests.last?.end ?? now) - chatStart }
        guard let r = requests.last else { return 0 }
        return (r.end ?? now) - r.start
    }

    /// Lanes from the day's history with the live chats laid over it: waiting first, then failed, working and finished.
    /// Your own chats only. An automatic run is among `sessions` while it asks you for something; the others are `folded`.
    static func make(history: [DayLane], sessions: [(state: SessionState, title: String)], folded: Set<String> = [], from: Double, now: Double) -> [TodayLane] {
        var stored = [String: DayLane](); for l in history where !folded.contains(l.id) { stored[l.id] = l }
        var out = [TodayLane]()
        for (s, title) in sessions {
            let known = stored.removeValue(forKey: s.id)
            let requests = SessionHistory.overlay(known?.requests ?? [], s).filter { ($0.end ?? now) > from }
            guard let last = requests.last else { continue }
            let tone: DKTone = s.phase == .waiting ? .waiting : s.phase == .working ? .working : s.isFailed ? .failed : last.outcome == .stopped ? .idle : .done
            let phrase = last.steps.last(where: { $0.end == nil })?.phrase
            out.append(TodayLane(id: s.id, name: title, repository: known?.repository ?? s.project, tone: tone, step: phrase ?? TodayWords.step(s),
                                 since: tone == .waiting ? s.waitingSince ?? s.updatedAt : tone == .working ? nil : last.end, chatStart: min(s.startedAt, last.start), isOpen: true,
                                 requests: requests, isComplete: known?.waitsAreComplete ?? false))
        }
        // Chats closed since: only the history has them.
        for l in stored.values where !l.isAutomatic {
            let requests = l.requests.filter { ($0.end ?? now) > from }
            guard let last = requests.last else { continue }
            let tone: DKTone = switch last.outcome { case .failed: .failed; case .finished: .done; default: .idle }
            out.append(TodayLane(id: l.id, name: l.title, repository: l.repository, tone: tone, since: last.end, chatStart: l.requests.first?.start ?? last.start, isOpen: false,
                                 requests: requests, isComplete: l.waitsAreComplete))
        }
        return out.sorted(by: before)
    }

    private static func before(_ a: TodayLane, _ b: TodayLane) -> Bool {
        func rank(_ t: DKTone) -> Int { switch t { case .waiting: 0; case .failed: 1; case .working: 2; case .done: 3; case .idle: 4 } }
        if rank(a.tone) != rank(b.tone) { return rank(a.tone) < rank(b.tone) }
        // The longest wait and the longest chat first, the newest finish first: a working row never jumps.
        switch a.tone {
        case .waiting: return (a.since ?? 0, a.id) < (b.since ?? 0, b.id)
        case .working: return (a.chatStart, a.id) < (b.chatStart, b.id)
        default: return (b.since ?? 0, a.id) < (a.since ?? 0, b.id)
        }
    }
}

struct TodayRelease: Identifiable, Equatable {
    var id: String
    var start: Double
    var end: Double?
    var tone: DKTone
    /// "Stage", or "iOS production" for an app build; "Parcel reminders failed" for a failed run of mine.
    var words: String
    /// The shorter form for a short bar.
    var short: String
    var url: URL?
    var source: LinkSource

    /// What started a Bitbucket run: "custom: deploy-stage", the first part of the row's detail.
    static func selector(_ r: BuildRow) -> String? {
        guard let d = r.detail else { return nil }
        let first = d.components(separatedBy: " \u{00B7} ").first ?? d
        return first.hasPrefix("custom:") || first == "tag" ? first : nil
    }

    /// Where a run deploys to, when its name or a finished or running step says so.
    static func place(_ r: BuildRow) -> String? {
        let ran = r.steps.filter { !$0.notRun && $0.state != .queued && $0.state != .paused }.map(\.name)
        for text in [selector(r)].compactMap({ $0 }) + ran.reversed() {
            let words = Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
            guard !words.isDisjoint(with: ["deploy", "release", "promote"]) else { continue }
            if !words.isDisjoint(with: ["prod", "production"]) { return "Production" }
            if !words.isDisjoint(with: ["stage", "staging"]) { return "Stage" }
            if !words.isDisjoint(with: ["dev", "development", "develop"]) { return "Dev" }
        }
        return nil
    }

    /// Deploys, app builds and failed runs of mine that touch the time shown.
    static func make(_ rows: [BuildRow], from: Double, now: Double) -> [TodayRelease] {
        rows.compactMap { r in
            guard (r.finishedAt ?? now) > from, r.startedAt < now, !r.isStale, r.state != .canceled else { return nil }
            // A run that never ended is not a deploy going on.
            if r.state.isActive, now - r.startedAt > 12 * 3600 { return nil }
            let place = r.source == .eas ? r.title : place(r)
            let tone: DKTone = r.state == .failed ? .failed : r.state == .succeeded ? .done : r.state == .paused ? .waiting : .working
            guard place != nil || (tone == .failed && r.isMine) else { return nil }
            let failed = TodayWords.failed(step: r.failure, isBuild: r.source == .eas)
            return TodayRelease(id: r.id, start: r.startedAt, end: r.finishedAt, tone: tone,
                                words: tone == .failed ? "\(place ?? TodayWords.work(r)) failed" : place ?? "", short: tone == .failed ? failed.replacingOccurrences(of: " failed", with: "") : place ?? "",
                                url: r.url, source: r.source == .eas ? .expo : .bitbucket)
        }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }
}

struct TodayTask: Identifiable, Equatable { var id: String; var name: String; var chat: String; var start: Double; var end: Double?; var ports: [Int] = [] }

struct TodayProduction: Equatable {
    var source: DKSource
    var alerts = 0
    var warnings = 0
    /// The server's own figures as every page judges them; `.grey`: not read.
    var server = LHue.ok
    var line: (tone: DKTone, text: String) {
        guard source.hasData else {
            if case .reading = source { return (.idle, "Reading production") }
            if case .off = source { return (.idle, "Production not set up") }
            return (.idle, "Could not load production")
        }
        let what: (DKTone, String) = alerts > 0 ? (.failed, "Production, \(alerts) \(alerts == 1 ? "alert" : "alerts") open") : server == .bad ? (.failed, "Production has a problem") : warnings > 0 ? (.waiting, "Production, \(warnings) \(warnings == 1 ? "warning" : "warnings")")
            : server == .warn ? (.waiting, "Production needs a look") : server == .grey ? (.idle, "Production, server not read") : (.done, "Production healthy")
        guard !source.isFresh, let note = source.text("production") else { return what }
        // Old good news is not good news.
        let bad = alerts > 0 || server == .bad
        return (bad ? .failed : .idle, bad ? "\(what.1). \(note)" : "Production: \(note.prefix(1).lowercased() + note.dropFirst())")
    }
    static func == (a: Self, b: Self) -> Bool { a.source == b.source && a.alerts == b.alerts && a.warnings == b.warnings && a.server == b.server }
}

// MARK: The time range

enum TodaySpan: String, CaseIterable, Hashable {
    case hour = "1 hour", four = "4 hours", day = "All day"

    /// The left edge. All day begins at 8 in the morning, or with the first chat of the day when that was earlier.
    func start(now: Double, first: Double?) -> Double {
        switch self {
        case .hour: return now - 3600
        case .four: return now - 4 * 3600
        case .day:
            let cal = Calendar.current, date = Date(timeIntervalSince1970: now), midnight = cal.startOfDay(for: date).timeIntervalSince1970
            let eight = cal.date(bySettingHour: 8, minute: 0, second: 0, of: date)?.timeIntervalSince1970 ?? midnight + 8 * 3600
            var start = eight
            if let first, first < eight { start = cal.dateInterval(of: .hour, for: Date(timeIntervalSince1970: max(first, midnight)))?.start.timeIntervalSince1970 ?? max(first, midnight) }
            return min(start, now - 3600)
        }
    }
}

// MARK: The whole page

struct TodaySnapshot: Equatable {
    var needs: [TodayNeed] = []
    /// Nil while a source it counts has never answered.
    var needsYou: Int?
    var toReview: [TodayRow] = []
    var oldIssues: [TodayRow] = []
    var waitingOnOthers: Int?
    var lanes: [TodayLane] = []
    /// Today's automatic runs that no chat of yours is known to have started; the others count on a lane.
    var automatic = 0
    var releases: [TodayRelease] = []
    var tasks: [TodayTask] = []
    var stopped: [TodayTask] = []
    var production = TodayProduction(source: .reading)
    var builds: DKSource = .reading
    var reviews: DKSource = .reading
    var issues: DKSource = .reading
    /// The first chat of the day, for the All day range.
    var firstChat: Double?
    /// False until the lanes were read once.
    var hasLanes = false
}
